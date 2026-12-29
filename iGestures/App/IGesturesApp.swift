import AppIntents
import AppKit
import Combine
import SwiftUI

@main
struct IGesturesApp: App {
  #if !UI_PREVIEW
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  #endif
  @StateObject private var model: AppModel
  @StateObject private var settingsWindowController: SettingsWindowController

  init() {
    let model = AppModel()
    _model = StateObject(wrappedValue: model)
    let settingsController = SettingsWindowController(model: model)
    _settingsWindowController = StateObject(wrappedValue: settingsController)
    #if !UI_PREVIEW
      AppDelegate.configure(
        model: model,
        settingsController: settingsController
      )
    #endif
  }

  var body: some Scene {
    #if UI_PREVIEW
      WindowGroup("iGestures UI Preview", id: "ui-preview") {
        PreviewSettingsHost(model: model)
      }
      .defaultSize(width: 1_100, height: 700)
      .windowResizability(.contentMinSize)
    #else
      Settings {
        EmptyView()
      }
      .commands {
        AppSettingsCommands(
          showSettings: settingsWindowController.showSettings
        )
      }
    #endif
  }
}

extension InterfaceAppearance {
  var preferredColorScheme: ColorScheme? {
    switch self {
    case .system:
      nil
    case .light:
      .light
    case .dark:
      .dark
    }
  }
}

#if !UI_PREVIEW
  private struct AppSettingsCommands: Commands {
    let showSettings: () -> Void

    var body: some Commands {
      CommandGroup(replacing: .appSettings) {
        Button(
          String(localized: "Settings…"),
          action: showSettings
        )
        .keyboardShortcut(",", modifiers: .command)
      }
    }
  }
#endif

#if !UI_PREVIEW
  @MainActor
  private final class AppDelegate: NSObject, NSApplicationDelegate {
    private static weak var sharedInstance: AppDelegate?
    private static weak var model: AppModel?
    private static weak var settingsController: SettingsWindowController?

    private var statusBarController: StatusBarController?
    private var didFinishLaunching = false

    static func configure(
      model: AppModel,
      settingsController: SettingsWindowController
    ) {
      self.model = model
      self.settingsController = settingsController
      if let instance = sharedInstance, instance.didFinishLaunching {
        instance.installStatusBarIfNeeded()
      }
    }

    override init() {
      super.init()
      Self.sharedInstance = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
      didFinishLaunching = true
      installStatusBarIfNeeded()
      #if DEBUG
        DispatchQueue.main.async { Self.settingsController?.showSettings() }
      #endif
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
      guard let model = Self.model, model.hasPendingWrites else { return .terminateNow }
      Task { @MainActor in
        var shouldQuit = await model.finishPendingWrites()
        if !shouldQuit {
          let alert = NSAlert()
          alert.messageText = String(localized: "Some changes could not be saved.")
          alert.informativeText = String(localized: "Quit and discard the unsaved changes?")
          alert.addButton(withTitle: String(localized: "Cancel"))
          alert.addButton(withTitle: String(localized: "Quit"))
          shouldQuit = alert.runModal() == .alertSecondButtonReturn
        }
        sender.reply(toApplicationShouldTerminate: shouldQuit)
      }
      return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
      Self.model?.prepareForTermination()
    }

    func applicationShouldHandleReopen(
      _ sender: NSApplication, hasVisibleWindows flag: Bool
    ) -> Bool {
      statusBarController?.ensureVisible()
      Self.settingsController?.showSettings()
      return true
    }

    private func installStatusBarIfNeeded() {
      guard statusBarController == nil,
        let model = Self.model,
        let settingsController = Self.settingsController
      else {
        return
      }
      statusBarController = StatusBarController(
        model: model,
        showSettings: settingsController.showSettings,
        showGestureHelp: settingsController.showGestureHelp
      )
    }
  }
#endif

@MainActor
private final class SettingsWindowController:
  NSObject, ObservableObject, NSWindowDelegate
{
  private let model: AppModel
  private var windowController: NSWindowController?
  private var helpWindowController: NSWindowController?
  private var onboardingWindowController: NSWindowController?
  private var permissionDragHelperWindowController: NSWindowController?
  private let permissionDragHelperState = PermissionDragHelperState()
  private var permissionDragTrackingTask: Task<Void, Never>?
  private var cancellables: Set<AnyCancellable> = []

  deinit {
    permissionDragTrackingTask?.cancel()
  }

  init(model: AppModel) {
    self.model = model
    super.init()
    model.showGestureHelp = { [weak self] in self?.showGestureHelp() }
    model.showPermissionDragHelper = { [weak self] pane in
      self?.showPermissionDragHelper(for: pane)
    }
    model.$isOnboardingPresented
      .removeDuplicates()
      .receive(on: RunLoop.main)
      .sink { [weak self] isPresented in
        if isPresented {
          self?.showOnboarding()
        } else {
          self?.closeOnboarding()
        }
      }
      .store(in: &cancellables)
  }

  func showOnboarding() {
    if onboardingWindowController == nil {
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 660, height: 560),
        styleMask: [.titled, .closable],
        backing: .buffered,
        defer: false
      )
      window.title = String(localized: "Welcome to iGestures")
      if #available(macOS 26.0, *) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
      }
      window.contentViewController = NSHostingController(
        rootView: OnboardingView(model: model)
          .preferredColorScheme(model.interfaceAppearance.preferredColorScheme)
      )
      window.contentMinSize = NSSize(width: 660, height: 560)
      window.setContentSize(NSSize(width: 660, height: 560))
      window.isReleasedWhenClosed = false
      window.delegate = self
      window.center()
      onboardingWindowController = NSWindowController(window: window)
    } else if let window = onboardingWindowController?.window,
      window.contentView.map({ $0.bounds.width < 660 || $0.bounds.height < 560 }) == true
    {
      window.contentMinSize = NSSize(width: 660, height: 560)
      window.setContentSize(NSSize(width: 660, height: 560))
      window.center()
    }
    onboardingWindowController?.showWindow(nil)
    NSApp.activate(ignoringOtherApps: true)
    onboardingWindowController?.window?.makeKeyAndOrderFront(nil)
  }

  func closeOnboarding() {
    onboardingWindowController?.close()
  }

  func windowWillClose(_ notification: Notification) {
    if notification.object as? NSWindow === onboardingWindowController?.window,
      model.isOnboardingPresented
    {
      model.finishOnboarding()
    }
    if notification.object as? NSWindow
      === permissionDragHelperWindowController?.window
    {
      closePermissionDragHelper()
    }
  }

  func showPermissionDragHelper(for pane: PermissionSettingsPane) {
    permissionDragHelperState.activePane = pane
    permissionDragHelperState.autoCloseOnGrant = model.hasMissingPermissions
    permissionDragHelperState.isPresented = true

    if permissionDragHelperWindowController == nil {
      let panel = PermissionDragBarPanelFactory.makePanel(
        model: model,
        state: permissionDragHelperState,
        onClose: { [weak self] in
          self?.closePermissionDragHelper()
        }
      )
      panel.delegate = self
      permissionDragHelperWindowController = NSWindowController(window: panel)
    }

    startPermissionDragTracking()
  }

  func closePermissionDragHelper() {
    permissionDragTrackingTask?.cancel()
    permissionDragTrackingTask = nil
    permissionDragHelperState.isPresented = false
    permissionDragHelperState.isVisible = false
    permissionDragHelperState.isDraggingIcon = false
    permissionDragHelperWindowController?.window?.orderOut(nil)
  }

  private func startPermissionDragTracking() {
    permissionDragTrackingTask?.cancel()
    permissionDragTrackingTask = Task { @MainActor [weak self] in
      let openedAt = ContinuousClock.now
      var tracking = PermissionDragTracking()
      var lastFrame: NSRect?
      while !Task.isCancelled {
        guard let self,
          self.permissionDragHelperState.isPresented,
          let panel = self.permissionDragHelperWindowController?.window
        else { return }

        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let dragging = self.permissionDragHelperState.isDraggingIcon
        let update = tracking.update(
          elapsed: ContinuousClock.now - openedAt,
          isFrontmost: frontmost == SystemSettingsWindowLocator.bundleIdentifier,
          dragging: dragging,
          isRunning: {
            !NSRunningApplication.runningApplications(
              withBundleIdentifier: SystemSettingsWindowLocator.bundleIdentifier
            ).isEmpty
          }, windowFrame: { SystemSettingsWindowLocator.currentWindowFrame() })
        var interval = Duration.milliseconds(60)
        switch update {
        case .close:
          self.closePermissionDragHelper()
          return
        case .hidden:
          if panel.isVisible { panel.orderOut(nil) }
          lastFrame = nil
          interval = .milliseconds(400)
        case .waiting:
          break
        case .dock(let frame):
          if frame == lastFrame && !dragging { interval = .milliseconds(150) }
          lastFrame = frame
          self.dockPermissionDragHelper(panel, to: frame)
        case .fallback:
          if let screen = NSScreen.main ?? NSScreen.screens.first {
            self.applyFrameIfNeeded(
              SystemSettingsDockGeometry.fallbackBarFrame(in: screen.visibleFrame), to: panel)
          }
        }
        if lastFrame != nil || update == .fallback {
          self.applyAppearance(to: panel)
          if !panel.isVisible { panel.orderFrontRegardless() }
        }
        if self.permissionDragHelperState.isVisible != panel.isVisible {
          self.permissionDragHelperState.isVisible = panel.isVisible
        }
        try? await Task.sleep(for: interval)
      }
    }
  }

  private func dockPermissionDragHelper(
    _ window: NSWindow,
    to settingsFrame: NSRect
  ) {
    let center = NSPoint(x: settingsFrame.midX, y: settingsFrame.midY)
    let screen =
      NSScreen.screens.first(where: { $0.frame.contains(center) })
      ?? NSScreen.main
      ?? NSScreen.screens.first
    guard let visibleFrame = screen?.visibleFrame else { return }

    let (targetFrame, placement) = SystemSettingsDockGeometry.dockedBarFrame(
      around: settingsFrame,
      in: visibleFrame
    )
    if permissionDragHelperState.dockPlacement != placement {
      permissionDragHelperState.dockPlacement = placement
    }
    applyFrameIfNeeded(targetFrame, to: window)
  }

  private func applyFrameIfNeeded(_ target: NSRect, to window: NSWindow) {
    let current = window.frame
    let delta =
      abs(current.origin.x - target.origin.x)
      + abs(current.origin.y - target.origin.y)
      + abs(current.size.width - target.size.width)
      + abs(current.size.height - target.size.height)
    if delta > 0.5 {
      window.setFrame(target, display: true)
    }
  }

  private func applyAppearance(to window: NSWindow) {
    switch model.interfaceAppearance {
    case .system:
      window.appearance = nil
    case .light:
      window.appearance = NSAppearance(named: .aqua)
    case .dark:
      window.appearance = NSAppearance(named: .darkAqua)
    }
  }

  func showGestureHelp() {
    if helpWindowController == nil {
      let styleMask: NSWindow.StyleMask =
        if #available(macOS 26.0, *) {
          [.titled, .closable, .resizable, .fullSizeContentView]
        } else {
          [.titled, .closable, .resizable]
        }
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 610, height: 660),
        styleMask: styleMask, backing: .buffered, defer: false
      )
      window.title = String(localized: "Gesture Help")
      if #available(macOS 26.0, *) {
        window.toolbarStyle = .unified
      }
      window.contentViewController = NSHostingController(
        rootView: GestureHelpView(
          model: model, showSettings: { [weak self] in self?.showSettings() }
        )
        .preferredColorScheme(model.interfaceAppearance.preferredColorScheme)
      )
      window.isReleasedWhenClosed = false
      window.contentMinSize = NSSize(width: 530, height: 430)
      window.setFrameAutosaveName("iGestures.GestureHelpWindow")
      window.center()
      helpWindowController = NSWindowController(window: window)
    }
    helpWindowController?.showWindow(nil)
    NSApp.activate(ignoringOtherApps: true)
    helpWindowController?.window?.makeKeyAndOrderFront(nil)
  }

  func showSettings() {
    let windowController =
      windowController ?? makeWindowController()
    self.windowController = windowController
    windowController.showWindow(nil)
    windowController.window?.makeKeyAndOrderFront(nil)

    DispatchQueue.main.async {
      NSApp.activate(ignoringOtherApps: true)
      windowController.window?.makeKeyAndOrderFront(nil)
    }
  }

  private func makeWindowController() -> NSWindowController {
    let window = NSWindow(
      contentRect: NSRect(
        origin: .zero,
        size: NSSize(width: 1_100, height: 700)
      ),
      styleMask: [
        .titled,
        .closable,
        .miniaturizable,
        .resizable,
        .fullSizeContentView,
      ],
      backing: .buffered,
      defer: false
    )
    window.contentViewController = SettingsRootView(model: model)
      .makeHostingController(for: window)
    #if DEBUG
      window.title = "iGestures Debug"
    #else
      window.title = "iGestures"
    #endif
    if SettingsRootView.usesSplitView() {
      window.toolbarStyle = .unified
    } else {
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.titlebarSeparatorStyle = .none
      window.isMovableByWindowBackground = true
    }
    window.isReleasedWhenClosed = false
    window.center()
    window.setFrameAutosaveName("iGestures.SettingsWindow")
    return NSWindowController(window: window)
  }
}

#if UI_PREVIEW
  private struct PreviewSettingsHost: View {
    @ObservedObject var model: AppModel
    @State private var didPrepareSampleGestures = false

    var body: some View {
      SettingsRootView(model: model)
        .onChange(
          of: model.isLoadingMappings,
          initial: true
        ) {
          prepareSampleGesturesIfNeeded()
        }
    }

    private func prepareSampleGesturesIfNeeded() {
      guard !model.isLoadingMappings,
        !didPrepareSampleGestures
      else {
        return
      }

      didPrepareSampleGestures = true
      if model.mappings.isEmpty {
        model.installPresets(GesturePresetLibrary.builtIn)
      }
    }
  }
#endif

@MainActor
private func isGestureRecognitionActive(_ model: AppModel) -> Bool {
  model.isEnabled
    && !model.isPracticingGesture
    && model.permissionState == .granted
    && model.eventTapState == .running
}

@MainActor
private func gestureRecognitionStatus(_ model: AppModel) -> String {
  if model.isPracticingGesture {
    return String(localized: "Live gestures are paused while practicing.")
  }
  guard model.isEnabled else {
    return String(localized: "Gesture recognition is disabled.")
  }
  if model.permissionState == .tapCreationFailed {
    return String(localized: "Gesture recognition is unavailable.")
  }
  guard model.permissionState == .granted else {
    return String(localized: "Gesture recognition needs permission.")
  }
  switch model.eventTapState {
  case .running:
    return String(localized: "Gesture recognition is enabled.")
  case .starting:
    return String(localized: "Gesture recognition is starting.")
  case .stopped, .failedToCreateTap:
    return String(localized: "Gesture recognition is unavailable.")
  }
}

private enum MenuBarTemplateImage {
  static let icon = make()

  private static func make() -> NSImage {
    let image =
      NSImage(named: "MenuBarHamsterTemplate")
      ?? NSImage(
        systemSymbolName: "pawprint.fill",
        accessibilityDescription: nil
      )
      ?? NSImage(size: NSSize(width: 22, height: 18))
    image.size = NSSize(width: 22, height: 18)
    image.isTemplate = true
    return image
  }
}

@MainActor
final class IGesturesIntentBridge {
  static let shared = IGesturesIntentBridge()

  private weak var model: AppModel?

  private init() {}

  func install(_ model: AppModel) {
    self.model = model
  }

  func setRecognitionEnabled(_ enabled: Bool) -> Bool {
    guard let model else { return false }
    model.setRecognitionEnabled(enabled)
    return model.isEnabled == enabled
  }

  func activateConfigurationSet(named name: String) -> Bool {
    model?.activateGestureConfigurationSet(named: name) == true
  }

  func runNamedAction(named name: String) -> Bool {
    model?.runSafeNamedGestureAction(named: name) == true
  }
}

private enum IGesturesIntentError: LocalizedError {
  case appUnavailable
  case configurationSetNotFound
  case namedActionNotAllowed

  var errorDescription: String? {
    switch self {
    case .appUnavailable:
      String(localized: "iGestures is not ready.")
    case .configurationSetNotFound:
      String(localized: "The configuration set was not found.")
    case .namedActionNotAllowed:
      String(
        localized:
          "The named action was not found or is not allowed for App Intents."
      )
    }
  }
}

struct SetGestureRecognitionIntent: AppIntent {
  static let title: LocalizedStringResource =
    "Set Gesture Recognition"
  static let description = IntentDescription(
    "Enable or disable iGestures recognition."
  )

  @Parameter(title: "Enabled")
  var enabled: Bool

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard IGesturesIntentBridge.shared.setRecognitionEnabled(enabled)
    else {
      throw IGesturesIntentError.appUnavailable
    }
    return .result(
      dialog:
        enabled
        ? "Gesture recognition is enabled."
        : "Gesture recognition is disabled."
    )
  }
}

struct SwitchGestureConfigurationSetIntent: AppIntent {
  static let title: LocalizedStringResource =
    "Switch Gesture Configuration"
  static let description = IntentDescription(
    "Activate one named iGestures configuration set."
  )

  @Parameter(title: "Configuration Set")
  var configurationSetName: String

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard
      IGesturesIntentBridge.shared.activateConfigurationSet(
        named: configurationSetName
      )
    else {
      throw IGesturesIntentError.configurationSetNotFound
    }
    return .result(dialog: "Gesture configuration switched.")
  }
}

struct RunSafeNamedGestureActionIntent: AppIntent {
  static let title: LocalizedStringResource = "Run Named Gesture Action"
  static let description = IntentDescription(
    "Run an iGestures named action that was explicitly allowed for App Intents."
  )

  @Parameter(title: "Named Action")
  var actionName: String

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard IGesturesIntentBridge.shared.runNamedAction(named: actionName)
    else {
      throw IGesturesIntentError.namedActionNotAllowed
    }
    return .result(dialog: "Named gesture action started.")
  }
}

struct IGesturesAppShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: SetGestureRecognitionIntent(),
      phrases: ["Set gesture recognition in \(.applicationName)"],
      shortTitle: "Gesture Recognition",
      systemImageName: "hand.draw"
    )
    AppShortcut(
      intent: SwitchGestureConfigurationSetIntent(),
      phrases: ["Switch gesture configuration in \(.applicationName)"],
      shortTitle: "Switch Configuration",
      systemImageName: "square.stack.3d.up"
    )
    AppShortcut(
      intent: RunSafeNamedGestureActionIntent(),
      phrases: ["Run a named gesture action in \(.applicationName)"],
      shortTitle: "Run Named Action",
      systemImageName: "bolt.shield"
    )
  }
}

private struct OnboardingView: View {
  @ObservedObject var model: AppModel

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.appearsActive) private var appearsActive
  @State private var step = 0
  @State private var forward = true
  @State private var selectedPresetIDs = Set(
    GesturePresetLibrary.builtIn.prefix(3).map(\.id)
  )
  @State private var practiceSucceeded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        Text(String(localized: "Welcome to iGestures"))
          .font(.largeTitle)
          .fontWeight(.bold)
        Spacer()
        if LiquidGlassStyle.isAvailable {
          HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { index in
              Capsule()
                .fill(index == step ? Color.accentColor : Color.secondary.opacity(0.28))
                .frame(width: index == step ? 22 : 8, height: 6)
                .animation(
                  appearsActive && !reduceMotion ? .easeInOut(duration: 0.2) : nil, value: step)
            }
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(
            String(
              format: String(localized: "Step %d of %d"),
              step + 1,
              4
            )
          )
        } else {
          Text(
            String(
              format: String(localized: "Step %d of %d"),
              step + 1,
              4
            )
          )
          .foregroundStyle(.secondary)
          .numericIndicator(step)
        }
      }

      ZStack {
        stepContent
          .id(step)
          .transition(stepTransition)
      }
      .animation(appearsActive ? .easeInOut(duration: 0.22) : nil, value: step)
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      if !LiquidGlassStyle.isAvailable {
        Divider()
      }

      HStack {
        Button(String(localized: "Skip Setup")) {
          complete()
        }
        .adaptiveGlassButtonStyle()
        Spacer()
        if step > 0 {
          Button(String(localized: "Back")) {
            forward = false
            step -= 1
          }
          .adaptiveGlassButtonStyle()
        }
        if step < 3 {
          Button(String(localized: "Continue")) {
            forward = true
            step += 1
          }
          .adaptiveGlassButtonStyle(prominent: true)
          .keyboardShortcut(.defaultAction)
          .disabled(step == 2 && selectedPresetIDs.isEmpty)
        } else {
          Button(String(localized: "Finish")) {
            model.installPresets(selectedPresets)
            complete()
          }
          .adaptiveGlassButtonStyle(prominent: true)
          .keyboardShortcut(.defaultAction)
        }
      }
    }
    .padding(28)
    .padding(.top, LiquidGlassStyle.isAvailable ? 8 : 0)
    .frame(
      minWidth: 660,
      idealWidth: 660,
      maxWidth: .infinity,
      minHeight: 560,
      idealHeight: 560,
      maxHeight: .infinity
    )
    .onAppear {
      step = 0
    }
    .onChange(of: model.isOnboardingPresented) {
      if model.isOnboardingPresented {
        step = 0
      }
    }
    .onChange(of: selectedPresetIDs) {
      practiceSucceeded = false
    }
  }

  @ViewBuilder
  private var stepContent: some View {
    switch step {
    case 0: permissionStep
    case 1: triggerStep
    case 2: presetStep
    default: practiceStep
    }
  }

  private var stepTransition: AnyTransition {
    guard appearsActive, !reduceMotion else { return .opacity }
    let offset: CGFloat = forward ? 16 : -16
    return .asymmetric(
      insertion: .offset(x: offset).combined(with: .opacity),
      removal: .offset(x: -offset).combined(with: .opacity)
    )
  }

  private var permissionStep: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(
        String(localized: "Required Permissions"),
        systemImage: "hand.raised.fill"
      )
      .font(.title2)
      .accessibilityAddTraits(.isHeader)

      Text(
        String(
          localized:
            "iGestures observes the configured mouse button and posts only the action you choose. Gesture paths stay on this Mac."
        )
      )

      HStack {
        Button(
          model.canRequestAccess
            ? String(localized: "Grant Access")
            : String(localized: "Open System Settings")
        ) {
          if model.canRequestAccess {
            model.requestAccess()
          } else {
            model.openPermissionSettings(
              model.preferredMissingPermissionPane,
              showDragHelper: true
            )
          }
        }
        .disabled(!model.hasMissingPermissions)
        Text(model.permissionStatusText)
          .foregroundStyle(.secondary)
      }
      if let message = model.permissionSettingsError {
        Text(message).font(.caption).foregroundStyle(.orange)
      }

      Group {
        VStack(alignment: .leading, spacing: 8) {
          onboardingPermissionRow(
            String(localized: "Read Mouse Input"),
            isGranted: model.permissionDiagnostics.listenEventAccess
          )
          onboardingPermissionRow(
            String(localized: "Send Shortcuts and Clicks"),
            isGranted: model.permissionDiagnostics.postEventAccess
          )
          onboardingPermissionRow(
            String(localized: "Accessibility Control"),
            isGranted: model.permissionDiagnostics.accessibilityTrusted
          )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .modifier(OnboardingChecklistCardModifier())

      if model.hasMissingPermissions {
        PermissionDragQuickCard(model: model, compact: true)
      }
    }
  }

  private var triggerStep: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label(
        String(localized: "Choose a Trigger Button"),
        systemImage: "computermouse"
      )
      .font(.title2)
      .accessibilityAddTraits(.isHeader)

      Text(
        String(
          localized:
            "Hold this button and draw. A normal click is replayed when no gesture starts."
        )
      )

      Picker(
        String(localized: "Gesture Trigger"),
        selection: Binding(
          get: { model.triggerButton },
          set: { model.setTriggerButton($0) }
        )
      ) {
        ForEach(GestureTriggerButton.commonPresets) { button in
          Text(onboardingTriggerLabel(button)).tag(button)
        }
        if !GestureTriggerButton.commonPresets.contains(
          model.triggerButton
        ) {
          Text(onboardingTriggerLabel(model.triggerButton))
            .tag(model.triggerButton)
        }
      }
      .pickerStyle(.radioGroup)

      TriggerButtonRecorderView(model: model) {
        model.setTriggerButton($0)
      }
    }
  }

  private var presetStep: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(
        String(localized: "Choose Starter Gestures"),
        systemImage: "square.grid.2x2"
      )
      .font(.title2)
      .accessibilityAddTraits(.isHeader)

      Text(
        String(
          localized:
            "These are copied into your library and can be disabled, duplicated, or changed later."
        )
      )
      .foregroundStyle(.secondary)

      List(GesturePresetLibrary.builtIn) { preset in
        Toggle(
          isOn: Binding(
            get: { selectedPresetIDs.contains(preset.id) },
            set: {
              if $0 {
                selectedPresetIDs.insert(preset.id)
              } else {
                selectedPresetIDs.remove(preset.id)
              }
            }
          )
        ) {
          HStack {
            GestureTemplatePreview(template: preset.template)
              .frame(width: 48, height: 36)
              .accessibilityHidden(true)
            VStack(alignment: .leading) {
              Text(preset.name)
              Text(GestureActionSummary.text(for: preset.action))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
        }
      }
      .listStyle(.inset)

      if selectedPresetIDs.isEmpty {
        Label(
          String(
            localized:
              "Select at least one starter gesture to continue."
          ),
          systemImage: "exclamationmark.triangle.fill"
        )
        .font(.caption)
        .foregroundStyle(.orange)
      }
    }
  }

  private var practiceStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label(
        String(localized: "Practice"),
        systemImage: "checkmark.circle"
      )
      .font(.title2)
      .accessibilityAddTraits(.isHeader)

      Text(
        String(
          localized:
            "Practice is optional. You can finish setup now or try the gesture first."
        )
      )
      .foregroundStyle(.secondary)

      Text(
        String(
          format: String(
            localized: "Draw “%@” in the practice area."
          ),
          practicePreset.name
        )
      )

      HStack(spacing: 18) {
        GestureTemplatePreview(template: practicePreset.template)
          .frame(width: 110, height: 110)
          .accessibilityHidden(true)
        GesturePracticePad(
          template: practicePreset.template,
          succeeded: $practiceSucceeded
        )
        .frame(height: 250)
      }
    }
  }

  private var selectedPresets: [GesturePreset] {
    GesturePresetLibrary.builtIn.filter {
      selectedPresetIDs.contains($0.id)
    }
  }

  private var practicePreset: GesturePreset {
    selectedPresets.first
      ?? GesturePresetLibrary.builtIn[0]
  }

  private func complete() {
    model.finishOnboarding()
  }

  private func onboardingTriggerLabel(
    _ button: GestureTriggerButton
  ) -> String {
    button.localizedName
  }

  private func onboardingPermissionRow(
    _ title: String,
    isGranted: Bool
  ) -> some View {
    Label {
      Text(title)
    } icon: {
      Image(systemName: isGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
        .permissionSymbol(granted: isGranted)
    }
    .foregroundStyle(isGranted ? .green : .orange)
    .accessibilityValue(isGranted ? String(localized: "Granted") : String(localized: "Missing"))
  }
}

struct GesturePracticePad: View {
  let template: GestureTemplate
  @Binding var succeeded: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.appearsActive) private var appearsActive
  @State private var isDrawing = false
  @State private var points: [GesturePoint] = []
  @State private var message = String(
    localized: "Draw here without executing an action."
  )
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var body: some View {
    let useLuminous = LiquidGlassStyle.isAvailable && !reduceTransparency
    let cornerRadius: CGFloat = LiquidGlassStyle.isAvailable ? 16 : 10
    Canvas { context, size in
      let bounds = Path(
        roundedRect: CGRect(origin: .zero, size: size),
        cornerRadius: cornerRadius,
        style: .continuous
      )
      context.fill(
        bounds,
        with: .color(
          LiquidGlassStyle.isAvailable
            ? Color.primary.opacity(0.04)
            : Color.secondary.opacity(0.08)
        )
      )
      if LiquidGlassStyle.isAvailable {
        context.stroke(
          bounds,
          with: .color(Color.primary.opacity(0.1)),
          lineWidth: 1
        )
      }
      PrecisionDotGrid.draw(
        in: &context, size: size,
        cursor: isDrawing && appearsActive && !reduceMotion ? points.last : nil
      )
      guard let first = points.first else { return }
      let strokeColor: Color = succeeded ? .green : .accentColor
      if useLuminous {
        let cgPoints = points.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        LuminousCanvasTrail.draw(
          in: &context,
          points: cgPoints,
          color: strokeColor,
          maxRadius: 2.5,
          glowBlurRadius: 5.5,
          showsMarkers: false,
          showsLiveHead: isDrawing
        )
        return
      }
      var path = Path()
      path.move(to: CGPoint(x: CGFloat(first.x), y: CGFloat(first.y)))
      for point in points.dropFirst() {
        path.addLine(
          to: CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        )
      }
      context.stroke(
        path,
        with: .color(strokeColor),
        style: StrokeStyle(
          lineWidth: 4,
          lineCap: .round,
          lineJoin: .round
        )
      )
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(String(localized: "Gesture practice area"))
    .accessibilityHint(
      String(localized: "Draw the previewed gesture in this area.")
    )
    .accessibilityValue(message)
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged {
          if !isDrawing {
            points.removeAll(keepingCapacity: true)
            isDrawing = true
            if succeeded {
              succeeded = false
              message = String(localized: "Draw here without executing an action.")
            }
          }
          points.append(
            GesturePoint(
              x: Float($0.location.x),
              y: Float($0.location.y)
            )
          )
        }
        .onEnded { _ in
          isDrawing = false
          validate()
        }
    )
    .onChange(of: appearsActive) { if !appearsActive { isDrawing = false } }
    .onDisappear { isDrawing = false }
    .onChange(of: template) {
      points.removeAll(keepingCapacity: true)
      succeeded = false
      message = String(localized: "Draw here without executing an action.")
    }
    .overlay(alignment: .bottom) {
      if LiquidGlassStyle.isAvailable {
        HStack(spacing: 5) {
          if succeeded {
            Image(systemName: "checkmark.circle.fill")
              .transition(reduceMotion ? .opacity : .scale(scale: 0.65).combined(with: .opacity))
          }
          Text(message).contentTransition(.opacity)
        }
        .font(.callout)
        .foregroundStyle(succeeded ? .green : .secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .adaptiveGlassCapsule(tint: succeeded ? .green.opacity(0.08) : nil)
        .animation(appearsActive && !reduceMotion ? .snappy(duration: 0.24) : nil, value: succeeded)
        .accessibilityHidden(true)
        .padding(10)
      } else {
        Text(message)
          .font(.callout)
          .padding(8)
      }
    }
  }

  private func validate() {
    defer {
      if !succeeded {
        points.removeAll(keepingCapacity: true)
      }
    }
    guard let candidate = try? GestureNormalizer().normalize(points)
    else {
      message = String(localized: "Try a longer, clearer stroke.")
      return
    }
    let distance = GestureRecognizer().distance(
      from: candidate,
      to: template
    )
    succeeded =
      distance
      <= GestureRecognizer().configuration.acceptanceThreshold
    message =
      succeeded
      ? String(localized: "Practice passed.")
      : String(localized: "Not quite. Follow the preview and try again.")
  }
}

private struct OnboardingChecklistCardModifier: ViewModifier {
  func body(content: Content) -> some View {
    if LiquidGlassStyle.isAvailable {
      content
        .padding(14)
        .adaptiveGlassCard(cornerRadius: 14)
    } else {
      content
    }
  }
}

#if !UI_PREVIEW
  @MainActor
  private final class StatusBarController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let showSettings: () -> Void
    private let showGestureHelp: () -> Void
    private let statusItem = NSStatusBar.system.statusItem(
      withLength: NSStatusItem.variableLength
    )
    private let menu = NSMenu()
    private var pulseGeneration = 0
    private var temporarilyLayerBacked = false
    private var cancellables: Set<AnyCancellable> = []

    init(
      model: AppModel,
      showSettings: @escaping () -> Void,
      showGestureHelp: @escaping () -> Void
    ) {
      self.model = model
      self.showSettings = showSettings
      self.showGestureHelp = showGestureHelp
      super.init()

      menu.autoenablesItems = false
      menu.delegate = self
      statusItem.menu = menu
      statusItem.isVisible = true

      configureButton()
      observeState()
      updateButton()
    }

    func ensureVisible() {
      statusItem.isVisible = true
      updateButton()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
      menu.removeAllItems()
      applyAppearance(to: menu)

      let statusItemHeader = NSMenuItem(
        title: gestureRecognitionStatus(model),
        action: nil,
        keyEquivalent: ""
      )
      statusItemHeader.isEnabled = false
      menu.addItem(statusItemHeader)

      menu.addItem(.separator())

      menu.addItem(
        makeActionItem(
          title: model.isEnabled
            ? String(localized: "Disable")
            : String(localized: "Enable"),
          systemImage: model.isEnabled ? "pause.circle" : "play.circle"
        ) { [model] in
          model.toggleEnabled()
        }
      )

      if let applicationName = model.currentApplicationName {
        menu.addItem(
          makeActionItem(
            title: model.isCurrentApplicationExcluded
              ? String(
                format: String(localized: "Enable in %@"),
                applicationName
              )
              : String(
                format: String(localized: "Exclude %@"),
                applicationName
              ),
            systemImage: model.isCurrentApplicationExcluded
              ? "checkmark.circle"
              : "nosign"
          ) { [model] in
            model.setCurrentApplicationExcluded(
              !model.isCurrentApplicationExcluded
            )
          }
        )

        let triggerSubmenuItem = NSMenuItem(
          title: String(localized: "Exclude Current App for Trigger"),
          action: nil,
          keyEquivalent: ""
        )
        if LiquidGlassStyle.isAvailable {
          triggerSubmenuItem.image = NSImage(
            systemSymbolName: "computermouse",
            accessibilityDescription: nil
          )
        }
        let triggerSubmenu = NSMenu()
        triggerSubmenu.autoenablesItems = false
        for button in GestureTriggerButton.commonPresets {
          triggerSubmenu.addItem(
            makeActionItem(title: button.localizedName) { [model] in
              model.setCurrentApplicationExcluded(
                true,
                triggerButton: button
              )
            }
          )
        }
        triggerSubmenuItem.submenu = triggerSubmenu
        menu.addItem(triggerSubmenuItem)
      }

      menu.addItem(.separator())

      let permissionHeader = NSMenuItem(
        title: model.permissionStatusText,
        action: nil,
        keyEquivalent: ""
      )
      permissionHeader.isEnabled = false
      menu.addItem(permissionHeader)

      menu.addItem(
        makeActionItem(
          title: String(localized: "Current App Gestures…"),
          systemImage: "hand.draw"
        ) { [model, showGestureHelp] in
          model.gestureHelpPage = .reference
          showGestureHelp()
        }
      )

      menu.addItem(
        makeActionItem(
          title: String(localized: "Diagnose Last Gesture…"),
          systemImage: "stethoscope"
        ) { [model, showGestureHelp] in
          model.gestureHelpPage = .diagnostics
          showGestureHelp()
        }
      )

      if model.permissionState != .granted
        || model.eventTapState == .failedToCreateTap
      {
        menu.addItem(
          makeActionItem(
            title: String(localized: "Review Permissions…"),
            systemImage: "exclamationmark.shield"
          ) { [model, showSettings] in
            model.requestPermissionsSettings()
            showSettings()
          }
        )
      }

      menu.addItem(
        makeActionItem(
          title: String(localized: "Settings…"),
          systemImage: "gearshape",
          keyEquivalent: ","
        ) { [showSettings] in
          showSettings()
        }
      )

      menu.addItem(.separator())

      menu.addItem(
        makeActionItem(
          title: String(localized: "Quit"),
          systemImage: "power",
          keyEquivalent: "q"
        ) { [model] in
          model.terminate()
        }
      )
    }

    private func configureButton() {
      guard let button = statusItem.button else { return }
      button.image = MenuBarTemplateImage.icon
      #if DEBUG
        button.imagePosition = .imageLeading
        button.title = "DEV"
        button.font = .monospacedSystemFont(ofSize: 9.5, weight: .bold)
        button.setAccessibilityLabel("iGestures Debug")
      #else
        button.imagePosition = .imageOnly
        button.title = ""
        button.setAccessibilityLabel("iGestures")
      #endif
    }

    private func observeState() {
      model.diagnosticsState.$records
        .map(\.last)
        .removeDuplicates { $0?.id == $1?.id }
        .dropFirst()
        .sink { [weak self] record in
          if record?.outcome == .executed { self?.confirmExecution() }
        }
        .store(in: &cancellables)

      Publishers.Merge4(
        model.$isEnabled.map { _ in () },
        model.$isPracticingGesture.map { _ in () },
        model.$permissionState.map { _ in () },
        model.$eventTapState.map { _ in () }
      )
      .receive(on: RunLoop.main)
      .sink { [weak self] _ in
        self?.updateButton()
      }
      .store(in: &cancellables)
    }

    private func confirmExecution() {
      guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
        statusItem.isVisible, let button = statusItem.button,
        !button.isHiddenOrHasHiddenAncestor, button.window?.isVisible == true
      else { return }

      if button.layer == nil && !button.wantsLayer {
        button.wantsLayer = true
        temporarilyLayerBacked = true
      }
      guard let layer = button.layer else {
        if temporarilyLayerBacked { button.wantsLayer = false }
        temporarilyLayerBacked = false
        return
      }
      pulseGeneration &+= 1
      let generation = pulseGeneration
      // Explicit animations leave AppKit's original opacity and transform untouched.
      let flash = CAKeyframeAnimation(keyPath: "opacity")
      flash.values = [layer.opacity, layer.opacity * 0.68, layer.opacity]
      flash.duration = 0.18
      let scale = CAKeyframeAnimation(keyPath: "transform")
      let resting = NSValue(caTransform3D: layer.transform)
      let enlarged = NSValue(caTransform3D: layer.centeredScaleTransform(1.08))
      scale.values = [resting, enlarged, resting]
      scale.duration = flash.duration
      CATransaction.begin()
      CATransaction.setCompletionBlock { [weak self, weak button] in
        Task { @MainActor in
          guard let self, self.pulseGeneration == generation, self.temporarilyLayerBacked else {
            return
          }
          button?.wantsLayer = false
          self.temporarilyLayerBacked = false
        }
      }
      layer.add(flash, forKey: "executionFlash")
      layer.add(scale, forKey: "executionScale")
      CATransaction.commit()
    }

    private func updateButton() {
      statusItem.isVisible = true
      guard let button = statusItem.button else { return }
      let status = gestureRecognitionStatus(model)
      button.appearsDisabled = !isGestureRecognitionActive(model)
      #if DEBUG
        button.toolTip = "iGestures Debug — \(status)"
      #else
        button.toolTip = status
      #endif
      button.setAccessibilityValue(status)
    }

    private func applyAppearance(to menu: NSMenu) {
      switch model.interfaceAppearance {
      case .system:
        menu.appearance = nil
      case .light:
        menu.appearance = NSAppearance(named: .aqua)
      case .dark:
        menu.appearance = NSAppearance(named: .darkAqua)
      }
    }

    private func makeActionItem(
      title: String,
      systemImage: String? = nil,
      keyEquivalent: String = "",
      handler: @escaping () -> Void
    ) -> NSMenuItem {
      let target = MenuActionTarget(handler)
      let item = NSMenuItem(
        title: title,
        action: #selector(MenuActionTarget.invoke(_:)),
        keyEquivalent: keyEquivalent
      )
      item.target = target
      item.representedObject = target
      if LiquidGlassStyle.isAvailable, let systemImage {
        item.image = NSImage(
          systemSymbolName: systemImage,
          accessibilityDescription: nil
        )
      }
      return item
    }
  }

  @MainActor
  private final class MenuActionTarget: NSObject {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
      self.handler = handler
    }

    @objc func invoke(_ sender: Any?) {
      handler()
    }
  }
#endif
