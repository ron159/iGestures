import AppKit
import CoreGraphics
import SwiftUI

enum PermissionSetupGuide {
  static let usesAppPicker: Bool = {
    if #available(macOS 27.3, *) { return true }
    return false
  }()

  static var openTitle: String {
    usesAppPicker
      ? String(localized: "Open Permission Guide")
      : String(localized: "Open Floating Drag Guide")
  }
}

extension PermissionSettingsPane {
  fileprivate var systemSettingsTitle: String {
    switch self {
    case .accessibility:
      if PermissionSetupGuide.usesAppPicker {
        String(localized: "System & App Protection Override")
      } else if #available(macOS 27.0, *) {
        String(localized: "Device Control and Data Access")
      } else {
        String(localized: "Accessibility")
      }
    case .inputMonitoring:
      String(localized: "Input Monitoring")
    }
  }
}

enum SystemSettingsDockPlacement: Equatable, Sendable {
  case bottom
  case top
}

enum SystemSettingsDockGeometry {
  static let barHeight: CGFloat = 72
  static let minimumBarWidth: CGFloat = 500
  static let maximumBarWidth: CGFloat = 680
  static let edgeGap: CGFloat = 8
  static let horizontalInset: CGFloat = 8
  static let screenMargin: CGFloat = 16

  static func appKitFrame(
    fromCGWindowBounds cgBounds: CGRect,
    primaryScreenHeight: CGFloat
  ) -> NSRect {
    NSRect(
      x: cgBounds.origin.x,
      y: primaryScreenHeight - cgBounds.origin.y - cgBounds.size.height,
      width: cgBounds.size.width,
      height: cgBounds.size.height
    )
  }

  static func dockedBarFrame(
    around settingsFrame: NSRect,
    in visibleScreenFrame: NSRect,
    barHeight: CGFloat = barHeight
  ) -> (frame: NSRect, placement: SystemSettingsDockPlacement) {
    let maxAvailableWidth = max(
      320,
      visibleScreenFrame.width - (screenMargin * 2)
    )
    let preferredWidth = settingsFrame.width - (horizontalInset * 2)
    let width = min(
      max(preferredWidth, minimumBarWidth),
      min(maximumBarWidth, maxAvailableWidth)
    )
    let centeredX = settingsFrame.midX - (width / 2)
    let x = min(
      max(visibleScreenFrame.minX + screenMargin, centeredX),
      visibleScreenFrame.maxX - width - screenMargin
    )

    let bottomY = settingsFrame.minY - barHeight - edgeGap
    if bottomY >= visibleScreenFrame.minY + screenMargin {
      return (
        NSRect(x: x, y: bottomY, width: width, height: barHeight),
        .bottom
      )
    }

    let topY = settingsFrame.maxY + edgeGap
    if topY + barHeight <= visibleScreenFrame.maxY - screenMargin {
      return (
        NSRect(x: x, y: topY, width: width, height: barHeight),
        .top
      )
    }

    let fallbackY = max(
      visibleScreenFrame.minY + screenMargin,
      settingsFrame.minY + 18
    )
    return (
      NSRect(x: x, y: fallbackY, width: width, height: barHeight),
      .bottom
    )
  }
}

struct PermissionDragTracking {
  enum Update: Equatable {
    case hidden, waiting, fallback
    case dock(NSRect)
    case close
  }

  private var foundWindow = false
  private var missingCount = 0

  mutating func update(
    elapsed: Duration, isFrontmost: Bool, dragging: Bool,
    isRunning: () -> Bool, windowFrame: () -> NSRect?
  ) -> Update {
    if !foundWindow && !dragging && elapsed >= .seconds(5) { return .close }
    guard isFrontmost || dragging else {
      return foundWindow && !isRunning() ? .close : .hidden
    }
    if let frame = windowFrame() {
      foundWindow = true
      missingCount = 0
      return .dock(frame)
    }
    if foundWindow {
      missingCount += 1
      return missingCount >= 4 && !dragging ? .close : .waiting
    }
    return elapsed >= .milliseconds(700) ? .fallback : .waiting
  }
}

@MainActor
enum SystemSettingsWindowLocator {
  static let bundleIdentifier = "com.apple.systempreferences"

  static func currentWindowFrame() -> NSRect? {
    let runningApps = NSRunningApplication.runningApplications(
      withBundleIdentifier: bundleIdentifier
    )
    let targetPIDs = Set(runningApps.map(\.processIdentifier))
    guard !targetPIDs.isEmpty else { return nil }

    guard
      let windowList = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements],
        kCGNullWindowID
      ) as? [[String: Any]]
    else {
      return nil
    }

    let primaryScreenHeight =
      NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
      ?? NSScreen.screens.first?.frame.height
      ?? 0
    guard primaryScreenHeight > 0 else { return nil }

    var candidateFrames: [NSRect] = []
    var pickerBounds = NSRect.null
    for entry in windowList {
      guard
        let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
        targetPIDs.contains(pid),
        let layer = entry[kCGWindowLayer as String] as? Int
      else {
        continue
      }
      if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0.01 {
        continue
      }
      guard
        let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
        let cgBounds = CGRect(dictionaryRepresentation: boundsDict)
      else {
        continue
      }
      let frame = SystemSettingsDockGeometry.appKitFrame(
        fromCGWindowBounds: cgBounds,
        primaryScreenHeight: primaryScreenHeight
      )
      if PermissionSetupGuide.usesAppPicker, layer >= 0,
        frame.width >= 100, frame.height >= 50
      {
        // The picker and confirmation can extend past the main window.
        pickerBounds = pickerBounds.union(frame)
      }
      guard layer == 0, frame.width >= 360, frame.height >= 260 else { continue }
      if !PermissionSetupGuide.usesAppPicker, frame.width >= 480, frame.height >= 320 {
        return frame
      }
      candidateFrames.append(frame)
    }

    if PermissionSetupGuide.usesAppPicker, !candidateFrames.isEmpty {
      return pickerBounds
    }
    return candidateFrames.max {
      ($0.width * $0.height) < ($1.width * $1.height)
    }
  }
}

@MainActor
struct AppBundleDragPayload {
  let bundleURL: URL
  let displayName: String
  let iconImage: NSImage

  static func current(
    bundle: Bundle = .main,
    icon: NSImage? = nil
  ) -> AppBundleDragPayload {
    let url = bundle.bundleURL
    let resolvedIcon =
      icon
      ?? NSApp?.applicationIconImage
      ?? NSWorkspace.shared.icon(forFile: url.path)
    return AppBundleDragPayload(
      bundleURL: url,
      displayName: url.lastPathComponent,
      iconImage: resolvedIcon
    )
  }

  func makeDraggingItem(frame: NSRect) -> NSDraggingItem {
    let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
    let dragImage = renderedDragImage(size: frame.size)
    item.setDraggingFrame(frame, contents: dragImage)
    return item
  }

  private func renderedDragImage(size: NSSize) -> NSImage {
    let targetSize = NSSize(
      width: max(size.width, 1),
      height: max(size.height, 1)
    )
    return NSImage(size: targetSize, flipped: false) { rect in
      iconImage.draw(
        in: rect,
        from: .zero,
        operation: .sourceOver,
        fraction: 1.0
      )
      return true
    }
  }
}

@MainActor
final class DraggableAppIconNSView: NSView, NSDraggingSource {
  var payload: AppBundleDragPayload {
    didSet {
      needsDisplay = true
      updateAccessibility()
    }
  }

  var onHoverChanged: ((Bool) -> Void)?
  var onDragStateChanged: ((Bool) -> Void)?
  var onDragEnded: ((NSDragOperation) -> Void)?

  private var mouseDownEvent: NSEvent?
  private var mouseDownLocation: NSPoint = .zero
  private(set) var isDragging = false
  private weak var dragPanel: PermissionDragHelperPanel?
  private var trackingArea: NSTrackingArea?

  init(payload: AppBundleDragPayload) {
    self.payload = payload
    super.init(frame: .zero)
    updateAccessibility()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isFlipped: Bool { true }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool {
    true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea {
      removeTrackingArea(trackingArea)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
  }

  override func mouseEntered(with event: NSEvent) {
    super.mouseEntered(with: event)
    onHoverChanged?(true)
  }

  override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    onHoverChanged?(false)
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let inset: CGFloat = isDragging ? 2 : 0
    let targetRect = bounds.insetBy(dx: inset, dy: inset)
    payload.iconImage.draw(
      in: targetRect,
      from: .zero,
      operation: .sourceOver,
      fraction: isDragging ? 0.65 : 1.0,
      respectFlipped: true,
      hints: [.interpolation: NSImageInterpolation.high.rawValue]
    )
  }

  override func mouseDown(with event: NSEvent) {
    NSApp.preventWindowOrdering()
    mouseDownEvent = event
    mouseDownLocation = convert(event.locationInWindow, from: nil)
  }

  override func mouseDragged(with event: NSEvent) {
    guard !isDragging, let downEvent = mouseDownEvent else { return }
    let current = convert(event.locationInWindow, from: nil)
    let distance = hypot(
      current.x - mouseDownLocation.x,
      current.y - mouseDownLocation.y
    )
    guard distance >= 3 else { return }

    let draggingItem = makeDraggingItem()
    isDragging = true
    needsDisplay = true
    window?.invalidateCursorRects(for: self)
    NSCursor.closedHand.set()
    onDragStateChanged?(true)

    let session = beginDraggingSession(
      with: [draggingItem],
      event: downEvent,
      source: self
    )
    session.animatesToStartingPositionsOnCancelOrFail = true
    session.draggingFormation = .none
  }

  override func mouseUp(with event: NSEvent) {
    mouseDownEvent = nil
  }

  func makeDraggingItem() -> NSDraggingItem {
    let iconFrame =
      bounds.isEmpty
      ? NSRect(x: 0, y: 0, width: 64, height: 64)
      : bounds
    return payload.makeDraggingItem(frame: iconFrame)
  }

  func draggingSession(
    _ session: NSDraggingSession,
    sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    switch context {
    case .outsideApplication:
      .copy
    case .withinApplication:
      []
    @unknown default:
      .copy
    }
  }

  func draggingSession(
    _ session: NSDraggingSession,
    willBeginAt screenPoint: NSPoint
  ) {
    // Leave the entire drop area available even if System Settings moves during the drag.
    dragPanel = window as? PermissionDragHelperPanel
    dragPanel?.ignoresMouseEvents = true
    dragPanel?.alphaValue = 0
  }

  func draggingSession(
    _ session: NSDraggingSession,
    endedAt screenPoint: NSPoint,
    operation: NSDragOperation
  ) {
    dragPanel?.alphaValue = 1
    dragPanel?.ignoresMouseEvents = false
    dragPanel = nil
    isDragging = false
    mouseDownEvent = nil
    needsDisplay = true
    window?.invalidateCursorRects(for: self)
    NSCursor.arrow.set()
    onDragStateChanged?(false)
    onDragEnded?(operation)
  }

  private func updateAccessibility() {
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
    setAccessibilityLabel(
      String(
        format: String(
          localized:
            "Draggable %@ application icon. Add it in System Settings, then turn on its switch."
        ),
        payload.displayName
      )
    )
  }
}

struct DraggableAppIconRepresentable: NSViewRepresentable {
  let payload: AppBundleDragPayload
  var onHoverChanged: ((Bool) -> Void)?
  var onDragStateChanged: ((Bool) -> Void)?
  var onDragEnded: ((NSDragOperation) -> Void)?

  func makeNSView(context: Context) -> DraggableAppIconNSView {
    let view = DraggableAppIconNSView(payload: payload)
    view.onHoverChanged = onHoverChanged
    view.onDragStateChanged = onDragStateChanged
    view.onDragEnded = onDragEnded
    return view
  }

  func updateNSView(_ nsView: DraggableAppIconNSView, context: Context) {
    nsView.payload = payload
    nsView.onHoverChanged = onHoverChanged
    nsView.onDragStateChanged = onDragStateChanged
    nsView.onDragEnded = onDragEnded
  }
}

@MainActor
final class PermissionDragHelperState: ObservableObject {
  @Published var activePane: PermissionSettingsPane
  @Published var isPresented = false
  @Published var isVisible = false
  @Published var autoCloseOnGrant = true
  @Published var dockPlacement: SystemSettingsDockPlacement = .bottom
  @Published var isDraggingIcon = false

  init(activePane: PermissionSettingsPane = .accessibility) {
    self.activePane = activePane
  }
}

final class PermissionDragHelperPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

struct DraggableAppIconWell: View {
  let payload: AppBundleDragPayload
  var iconSize: CGFloat = 56
  var paddingAmount: CGFloat = 10
  var showsBundleBadge: Bool = true
  var onDragStateChanged: ((Bool) -> Void)?
  var onDragEnded: ((NSDragOperation) -> Void)?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovering = false
  @State private var isDragging = false

  var body: some View {
    let cornerRadius: CGFloat = LiquidGlassStyle.isAvailable ? 14 : 10
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

    VStack(spacing: 6) {
      ZStack(alignment: .bottomTrailing) {
        DraggableAppIconRepresentable(
          payload: payload,
          onHoverChanged: { isHovering = $0 },
          onDragStateChanged: { dragging in
            isDragging = dragging
            onDragStateChanged?(dragging)
          },
          onDragEnded: onDragEnded
        )
        .frame(width: iconSize, height: iconSize)
        .scaleEffect(isHovering && !isDragging && !reduceMotion ? 1.05 : 1.0)
        .animation(
          reduceMotion ? nil : .snappy(duration: 0.18),
          value: isHovering
        )

        Image(
          systemName: isDragging
            ? "hand.draw.fill" : "arrow.up.forward.app.fill"
        )
        .font(.system(size: iconSize >= 52 ? 11 : 10, weight: .semibold))
        .foregroundStyle(.white)
        .padding(iconSize >= 52 ? 4 : 3)
        .background(Circle().fill(Color.accentColor))
        .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
        .offset(x: 3, y: 3)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
      .padding(paddingAmount)
      .background {
        shape
          .fill(
            isHovering || isDragging
              ? Color.accentColor.opacity(0.12)
              : Color.primary.opacity(0.04)
          )
        shape
          .strokeBorder(
            isHovering || isDragging
              ? Color.accentColor.opacity(0.68)
              : Color.primary.opacity(0.14),
            style: StrokeStyle(
              lineWidth: isHovering || isDragging ? 1.5 : 1,
              dash: [4, 3]
            )
          )
      }
      .animation(
        reduceMotion ? nil : .easeInOut(duration: 0.16),
        value: isHovering || isDragging
      )

      if showsBundleBadge {
        Text(payload.displayName)
          .font(.caption2.weight(.medium))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .help(
      String(
        localized:
          "Drag this icon directly into macOS System Settings to add iGestures."
      )
    )
  }
}

struct PermissionDragQuickCard: View {
  @ObservedObject var model: AppModel
  var compact: Bool = false
  var showsContainer: Bool = true

  @State private var postDragRefreshTask: Task<Void, Never>?

  var body: some View {
    let cornerRadius: CGFloat = LiquidGlassStyle.isAvailable ? 14 : 10
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

    HStack(alignment: .center, spacing: compact ? 14 : 16) {
      if PermissionSetupGuide.usesAppPicker {
        Image(nsImage: dragPayload.iconImage)
          .resizable()
          .frame(width: compact ? 42 : 52, height: compact ? 42 : 52)
          .accessibilityHidden(true)
      } else {
        DraggableAppIconWell(
          payload: dragPayload,
          iconSize: compact ? 48 : 56,
          showsBundleBadge: !compact
        ) { _ in
          schedulePostDragRefresh()
        }
      }

      VStack(alignment: .leading, spacing: compact ? 6 : 8) {
        Text(String(localized: "Add iGestures to the Permission List"))
          .font(compact ? .callout.weight(.semibold) : .headline)

        Text(setupInstructions)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)

        if PermissionSetupGuide.usesAppPicker {
          Text(String(localized: "In the file chooser, press ⇧⌘G and paste the copied app path."))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            actionButtons
          }
          VStack(alignment: .leading, spacing: 6) {
            actionButtons
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(showsContainer ? (compact ? 12 : 14) : 4)
    .background {
      if showsContainer {
        shape.fill(Color.primary.opacity(0.035))
        shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
      }
    }
    .onDisappear {
      postDragRefreshTask?.cancel()
    }
  }

  @ViewBuilder
  private var actionButtons: some View {
    Button {
      model.openPermissionSettings(
        model.preferredMissingPermissionPane,
        showDragHelper: true
      )
    } label: {
      Label(
        PermissionSetupGuide.openTitle,
        systemImage: "macwindow.on.rectangle"
      )
    }
    .controlSize(.small)
    .adaptiveGlassButtonStyle(prominent: true)

    if PermissionSetupGuide.usesAppPicker {
      CopyPermissionAppPathButton()
        .controlSize(.small)
        .adaptiveGlassButtonStyle()
    }

    Button {
      model.revealApplicationInFinder()
    } label: {
      Label(
        String(localized: "Show in Finder"),
        systemImage: "folder"
      )
    }
    .controlSize(.small)
    .adaptiveGlassButtonStyle()
  }

  private var setupInstructions: String {
    if PermissionSetupGuide.usesAppPicker {
      return String(
        format: String(
          localized:
            "In System Settings, click + and select %@ under Recently Requested or Choose App. Follow the system prompts. If the app is already listed, check its switch."
        ),
        dragPayload.displayName
      )
    }
    return String(
      localized:
        "Drag the icon into the permission list in System Settings. If it doesn't appear, click + and select the current app. Turn on its switch once it is listed."
    )
  }

  private var dragPayload: AppBundleDragPayload {
    AppBundleDragPayload.current(
      icon: model.applicationIconImage(for: model.applicationIcon)
    )
  }

  private func schedulePostDragRefresh() {
    postDragRefreshTask?.cancel()
    postDragRefreshTask = Task { @MainActor in
      model.refreshPermissions(recordDiagnostics: false)
      try? await Task.sleep(for: .milliseconds(350))
      guard !Task.isCancelled else { return }
      model.refreshPermissions(recordDiagnostics: false)
      try? await Task.sleep(for: .milliseconds(700))
      guard !Task.isCancelled else { return }
      model.refreshPermissions(recordDiagnostics: false)
    }
  }
}

private struct CopyPermissionAppPathButton: View {
  var iconOnly = false

  @State private var copied = false

  private var title: String {
    copied ? String(localized: "App Path Copied") : String(localized: "Copy App Path")
  }

  var body: some View {
    Button {
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      copied = pasteboard.setString(Bundle.main.bundleURL.path, forType: .string)
    } label: {
      let symbol = copied ? "checkmark" : "document.on.document"
      if iconOnly {
        Image(systemName: symbol)
          .font(.callout)
          .frame(width: 24, height: 24)
      } else {
        Label(title, systemImage: symbol)
      }
    }
    .help(title)
    .accessibilityLabel(title)
    .task(id: copied) {
      guard copied else { return }
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { copied = false }
    }
  }
}

struct PermissionDragHelperView: View {
  @ObservedObject var model: AppModel
  @ObservedObject var state: PermissionDragHelperState
  let onClose: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var didAutoCloseSchedule = false
  @State private var postDragRefreshTask: Task<Void, Never>?

  var body: some View {
    Group {
      if !model.hasMissingPermissions && state.autoCloseOnGrant {
        grantedStrip
      } else if PermissionSetupGuide.usesAppPicker {
        pickerStrip
      } else {
        dragStrip
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(
      maxWidth: .infinity,
      minHeight: SystemSettingsDockGeometry.barHeight,
      maxHeight: SystemSettingsDockGeometry.barHeight
    )
    .preferredColorScheme(model.interfaceAppearance.preferredColorScheme)
    .task(id: state.isVisible) {
      guard state.isVisible else {
        postDragRefreshTask?.cancel()
        didAutoCloseSchedule = false
        return
      }
      didAutoCloseSchedule = false
      await pollPermissionsUntilGranted()
    }
    .onChange(of: model.permissionDiagnostics) { _, diagnostics in
      guard state.isVisible else { return }
      handleDiagnosticsChanged(diagnostics)
    }
    .onDisappear {
      postDragRefreshTask?.cancel()
    }
  }

  private var pickerStrip: some View {
    HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text(
          String(
            format: String(localized: "+ Choose %@"),
            Bundle.main.bundleURL.lastPathComponent
          )
        )
        .font(.callout.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)

        Text(String(localized: "Confirm or check the switch."))
          .font(.caption2)
          .foregroundStyle(.secondary)

        Text(String(localized: "File chooser: ⇧⌘G, then paste."))
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      VStack(alignment: .leading, spacing: 0) { paneButtons }
        .fixedSize(horizontal: true, vertical: false)

      utilityButtons
    }
  }

  private var dragStrip: some View {
    let payload = dragPayload
    let title = String(format: String(localized: "Drag %@"), payload.displayName)
    let subtitle = String(localized: "Or use +. Turn on the switch.")

    return HStack(spacing: 8) {
      DraggableAppIconWell(
        payload: payload,
        iconSize: 42,
        paddingAmount: 5,
        showsBundleBadge: false,
        onDragStateChanged: { state.isDraggingIcon = $0 }
      ) { _ in
        schedulePostDragRefresh()
      }

      instructions(title: title, subtitle: subtitle)
        .help(title + "\n" + subtitle)
        .frame(maxWidth: .infinity, alignment: .leading)

      panePills

      utilityButtons
    }
  }

  private var utilityButtons: some View {
    HStack(spacing: 4) {
      if PermissionSetupGuide.usesAppPicker {
        CopyPermissionAppPathButton(iconOnly: true)
      }
      Button {
        model.revealApplicationInFinder()
      } label: {
        Image(systemName: "folder")
          .font(.callout)
          .frame(width: 24, height: 24)
      }
      .help(String(localized: "Show in Finder"))
      .accessibilityLabel(String(localized: "Show in Finder"))

      Button {
        onClose()
      } label: {
        Image(systemName: "xmark")
          .font(.caption.weight(.semibold))
          .frame(width: 24, height: 24)
      }
      .help(String(localized: "Close"))
      .accessibilityLabel(String(localized: "Close"))
    }
    .buttonStyle(.borderless)
    .foregroundStyle(.secondary)
  }

  private func instructions(title: String, subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 5) {
        Image(
          systemName: state.dockPlacement == .bottom
            ? "arrow.up.circle.fill" : "arrow.down.circle.fill"
        )
        .font(.callout)
        .foregroundStyle(Color.accentColor)
        .accessibilityHidden(true)

        Text(title)
          .font(.callout.weight(.semibold))
          .lineLimit(2)
          .minimumScaleFactor(0.88)
      }

      Text(subtitle)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.88)
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  private var panePills: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 4) { paneButtons }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .fixedSize(horizontal: true, vertical: false)
      VStack(alignment: .leading, spacing: 0) { paneButtons }
        .fixedSize(horizontal: true, vertical: false)
    }
  }

  @ViewBuilder private var paneButtons: some View {
    panePillButton(
      pane: .accessibility,
      title: PermissionSettingsPane.accessibility.systemSettingsTitle,
      isGranted: isAccessibilityPaneGranted
    )
    panePillButton(
      pane: .inputMonitoring,
      title: PermissionSettingsPane.inputMonitoring.systemSettingsTitle,
      isGranted: isInputMonitoringPaneGranted
    )
  }

  private func panePillButton(
    pane: PermissionSettingsPane,
    title: String,
    isGranted: Bool
  ) -> some View {
    let isSelected = state.activePane == pane
    return Button {
      if model.openPermissionSettings(pane, showDragHelper: false) {
        state.activePane = pane
      } else {
        onClose()
      }
    } label: {
      HStack(spacing: 4) {
        Image(
          systemName: isGranted ? "checkmark.circle.fill" : "circle.fill"
        )
        .font(.system(size: isGranted ? 10 : 6))
        .foregroundStyle(isGranted ? .green : .orange)
        .permissionSymbol(granted: isGranted)

        Text(title)
          .font(.caption.weight(isSelected ? .semibold : .regular))
          .lineLimit(1)
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 5)
      .background {
        if isSelected {
          Capsule().fill(Color.accentColor.opacity(0.16))
        }
      }
      .foregroundStyle(isSelected ? .primary : .secondary)
    }
    .buttonStyle(.plain)
    .help(title)
  }

  private var grantedStrip: some View {
    HStack(spacing: 12) {
      Image(systemName: "checkmark.shield.fill")
        .font(.title2)
        .foregroundStyle(.green)
        .transition(
          reduceMotion
            ? .opacity : .scale(scale: 0.75).combined(with: .opacity)
        )
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 2) {
        Text(String(localized: "Permissions Ready"))
          .font(.callout.weight(.semibold))
        Text(String(localized: "All required permissions are granted."))
          .font(.caption2)
          .foregroundStyle(.secondary)
      }

      Spacer()

      Button(String(localized: "Done")) {
        onClose()
      }
      .controlSize(.small)
      .adaptiveGlassButtonStyle(prominent: true)
    }
  }

  private var dragPayload: AppBundleDragPayload {
    AppBundleDragPayload.current(
      icon: model.applicationIconImage(for: model.applicationIcon)
    )
  }

  private var isAccessibilityPaneGranted: Bool {
    model.permissionDiagnostics.accessibilityTrusted
      && model.permissionDiagnostics.postEventAccess
  }

  private var isInputMonitoringPaneGranted: Bool {
    model.permissionDiagnostics.listenEventAccess
  }

  private func pollPermissionsUntilGranted() async {
    while !Task.isCancelled {
      model.refreshPermissions(recordDiagnostics: false)
      if !model.hasMissingPermissions && state.autoCloseOnGrant {
        scheduleAutoCloseIfNeeded()
        return
      }
      try? await Task.sleep(for: .milliseconds(800))
    }
  }

  private func handleDiagnosticsChanged(
    _ diagnostics: PermissionDiagnostics
  ) {
    if !model.hasMissingPermissions {
      if state.autoCloseOnGrant {
        scheduleAutoCloseIfNeeded()
      }
      return
    }
    if !PermissionSetupGuide.usesAppPicker, state.activePane == .accessibility,
      diagnostics.accessibilityTrusted && diagnostics.postEventAccess,
      !diagnostics.listenEventAccess
    {
      if model.openPermissionSettings(.inputMonitoring, showDragHelper: false) {
        state.activePane = .inputMonitoring
      } else {
        onClose()
      }
    }
  }

  private func schedulePostDragRefresh() {
    postDragRefreshTask?.cancel()
    postDragRefreshTask = Task { @MainActor in
      model.refreshPermissions(recordDiagnostics: false)
      try? await Task.sleep(for: .milliseconds(350))
      guard !Task.isCancelled else { return }
      model.refreshPermissions(recordDiagnostics: false)
      try? await Task.sleep(for: .milliseconds(700))
      guard !Task.isCancelled else { return }
      model.refreshPermissions(recordDiagnostics: false)
    }
  }

  private func scheduleAutoCloseIfNeeded() {
    guard !didAutoCloseSchedule else { return }
    didAutoCloseSchedule = true
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(1_500))
      guard !Task.isCancelled, state.isVisible, !model.hasMissingPermissions
      else {
        return
      }
      onClose()
      if !PermissionSetupGuide.usesAppPicker {
        NSApp.activate(ignoringOtherApps: true)
      }
    }
  }
}

@MainActor
enum PermissionDragBarPanelFactory {
  static func makePanel(
    model: AppModel,
    state: PermissionDragHelperState,
    onClose: @escaping () -> Void
  ) -> PermissionDragHelperPanel {
    let initialSize = NSSize(
      width: 580,
      height: SystemSettingsDockGeometry.barHeight
    )
    let panel = PermissionDragHelperPanel(
      contentRect: NSRect(origin: .zero, size: initialSize),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.isFloatingPanel = !PermissionSetupGuide.usesAppPicker
    panel.level = PermissionSetupGuide.usesAppPicker ? .normal : .floating
    panel.hidesOnDeactivate = false
    panel.isMovableByWindowBackground = false
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [
      .canJoinAllSpaces,
      .fullScreenAuxiliary,
      .transient,
    ]

    let hostingView = NSHostingView(
      rootView: PermissionDragHelperView(
        model: model,
        state: state,
        onClose: onClose
      )
    )
    hostingView.sizingOptions = []
    hostingView.frame = NSRect(origin: .zero, size: initialSize)
    hostingView.autoresizingMask = [.width, .height]

    let cornerRadius: CGFloat = LiquidGlassStyle.isAvailable ? 20 : 14
    let reduceTransparency =
      NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

    if #available(macOS 26.0, *), !reduceTransparency {
      let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: initialSize))
      glass.style = .regular
      glass.cornerRadius = cornerRadius
      glass.contentView = hostingView
      panel.contentView = glass
    } else if !reduceTransparency {
      let visualEffect = NSVisualEffectView(
        frame: NSRect(origin: .zero, size: initialSize)
      )
      visualEffect.material = .hudWindow
      visualEffect.blendingMode = .behindWindow
      visualEffect.state = .active
      visualEffect.wantsLayer = true
      visualEffect.layer?.cornerCurve = .continuous
      visualEffect.layer?.cornerRadius = cornerRadius
      visualEffect.layer?.masksToBounds = true
      visualEffect.layer?.borderWidth = 1
      visualEffect.layer?.borderColor =
        NSColor.labelColor.withAlphaComponent(0.12).cgColor
      visualEffect.addSubview(hostingView)
      panel.contentView = visualEffect
    } else {
      let solid = NSView(frame: NSRect(origin: .zero, size: initialSize))
      solid.wantsLayer = true
      solid.layer?.cornerCurve = .continuous
      solid.layer?.cornerRadius = cornerRadius
      solid.layer?.masksToBounds = true
      solid.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
      solid.layer?.borderWidth = 1
      solid.layer?.borderColor =
        NSColor.labelColor.withAlphaComponent(0.18).cgColor
      solid.addSubview(hostingView)
      panel.contentView = solid
    }

    return panel
  }
}
