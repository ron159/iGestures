import AppKit
import QuartzCore
import os

extension CALayer {
  func centeredScaleTransform(_ scale: CGFloat) -> CATransform3D {
    let dx = (0.5 - anchorPoint.x) * bounds.width * (1 - scale)
    let dy = (0.5 - anchorPoint.y) * bounds.height * (1 - scale)
    let translated = CATransform3DTranslate(transform, dx, dy, 0)
    return CATransform3DScale(translated, scale, scale, 1)
  }
}

@MainActor
final class OverlayController {
  let eventSink: OverlayEventBuffer
  let feedbackSink: GestureFeedbackBuffer

  private static let performanceLog = OSLog(
    subsystem: "com.ron159.igestures",
    category: "Performance"
  )
  private var displayLink: CADisplayLink!
  private var screenLayout = ScreenLayout.current
  private var screenOverlays: [ScreenOverlay]
  private var trailColor = NSColor.controlAccentColor
  private let feedbackPanel: NSPanel
  private let feedbackLabel: NSTextField
  private var feedbackTask: Task<Void, Never>?
  private var feedbackPresentationGeneration = 0
  private let feedbackIconView = NSImageView()
  private var isHapticFeedbackEnabled = false
  var onInspectDiagnostic: (() -> Void)?
  private let inspectButton = NSButton(
    title: String(localized: "Inspect…"), target: nil, action: nil)
  private let previewPanel = NSPanel(
    contentRect: NSRect(x: 0, y: 0, width: 320, height: 38),
    styleMask: .borderless, backing: .buffered, defer: false
  )
  private let previewIconView = NSImageView()
  private var previewSymbolName: String?
  private let previewLabel = NSTextField(labelWithString: "")
  private var previewPoints: [GesturePoint] = []
  private var previewContext: GesturePreviewContext?
  private var previewTask: Task<Void, Never>?
  private var previewGeneration = 0
  private var lastLockedMappingID: UUID?
  private var lastSampleTime: CFTimeInterval = 0
  private var lastSamplePoint: GesturePoint?
  private var isPreviewEnabled = true
  private var isPreviewEligible = false
  private var currentPreviewMatched = false
  private var trailDismissGeneration = 0
  private var trailDismissTask: Task<Void, Never>?

  init(
    eventSink: OverlayEventBuffer = OverlayEventBuffer(),
    feedbackSink: GestureFeedbackBuffer = GestureFeedbackBuffer()
  ) {
    self.eventSink = eventSink
    self.feedbackSink = feedbackSink
    self.screenOverlays = screenLayout.screens.map {
      ScreenOverlay(screen: $0)
    }
    self.feedbackLabel = NSTextField(labelWithString: "")
    self.feedbackPanel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 58),
      styleMask: .borderless,
      backing: .buffered,
      defer: false
    )
    configureDisplayLink(isPaused: true)
    configureFeedbackPanel()
    configurePreviewPanel()

    eventSink.setWakeHandler { [weak self] in
      Task { @MainActor [weak self] in
        self?.processPendingUpdate()
      }
    }
    feedbackSink.setHandler { [weak self] feedback in
      Task { @MainActor [weak self] in
        self?.showFeedback(feedback)
      }
    }
  }

  private func configurePreviewPanel() {
    previewPanel.isOpaque = false
    previewPanel.hasShadow = true
    previewPanel.ignoresMouseEvents = true
    previewPanel.hidesOnDeactivate = false
    previewPanel.isReleasedWhenClosed = false
    previewPanel.level = .statusBar
    previewPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    previewLabel.font = .systemFont(ofSize: 13, weight: .medium)
    previewLabel.lineBreakMode = .byTruncatingMiddle

    previewIconView.symbolConfiguration = NSImage.SymbolConfiguration(
      pointSize: 13, weight: .semibold)
    previewIconView.contentTintColor = .controlAccentColor
    previewIconView.frame = NSRect(x: 14, y: 10, width: 18, height: 18)
    previewLabel.frame = NSRect(x: 38, y: 9, width: 268, height: 20)
    previewLabel.autoresizingMask = [.width]
    let container = panelContent(for: previewPanel, cornerRadius: 19)
    container.addSubview(previewIconView)
    container.addSubview(previewLabel)
    previewIconView.wantsLayer = true
    previewLabel.wantsLayer = true
  }

  private func panelContent(for panel: NSPanel, cornerRadius: CGFloat) -> NSView {
    panel.backgroundColor = .clear
    let content = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
    content.autoresizingMask = [.width, .height]
    if #available(macOS 26.0, *) {
      let glass = NSGlassEffectView(frame: content.bounds)
      glass.style = .regular
      glass.cornerRadius = cornerRadius
      glass.contentView = content
      panel.contentView = glass
    } else {
      panel.contentView = content
      content.wantsLayer = true
      content.layer?.cornerCurve = .continuous
      content.layer?.cornerRadius = cornerRadius
      content.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }
    panel.contentView?.wantsLayer = true
    return content
  }

  private func configureFeedbackPanel() {
    feedbackPanel.isOpaque = false
    feedbackPanel.hasShadow = true
    feedbackPanel.ignoresMouseEvents = true
    feedbackPanel.hidesOnDeactivate = false
    feedbackPanel.isReleasedWhenClosed = false
    feedbackPanel.level = .statusBar
    feedbackPanel.collectionBehavior = [
      .canJoinAllSpaces,
      .fullScreenAuxiliary,
      .stationary,
      .ignoresCycle,
    ]
    feedbackLabel.font = .systemFont(ofSize: 14, weight: .medium)
    inspectButton.target = self
    inspectButton.action = #selector(inspectDiagnostic)
    inspectButton.bezelStyle = .rounded
    inspectButton.isHidden = true

    let container = panelContent(for: feedbackPanel, cornerRadius: 29)
    feedbackIconView.symbolConfiguration = NSImage.SymbolConfiguration(
      pointSize: 16, weight: .semibold)
    container.addSubview(feedbackIconView)
    container.addSubview(feedbackLabel)
    container.addSubview(inspectButton)
    feedbackIconView.wantsLayer = true
  }

  private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  private func present(_ panel: NSPanel, scale: CGFloat, rise: CGFloat, duration: TimeInterval) {
    let target = panel.frame
    if !reduceMotion {
      panel.setFrameOrigin(CGPoint(x: target.minX, y: target.minY - rise))
      if let layer = panel.contentView?.layer {
        let zoom = CABasicAnimation(keyPath: "transform")
        zoom.fromValue = layer.centeredScaleTransform(scale)
        zoom.toValue = layer.transform
        zoom.duration = duration
        zoom.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(zoom, forKey: "hudScale")
      }
    }
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      if !reduceMotion && rise > 0 {
        panel.animator().setFrame(target, display: true)
      }
      panel.animator().alphaValue = 1
    }
  }

  private func feedbackOutcome(_ feedback: GestureFeedback) -> GestureDiagnosticRecord.Outcome {
    switch feedback {
    case .executed: .executed
    case .noMatch: .noMatch
    case .ambiguous: .ambiguous
    case .actionFailed: .actionFailed
    case .cancelled: .cancelled
    case .diagnostic(let detail): detail.outcome
    }
  }

  private func animateFeedbackIcon(_ outcome: GestureDiagnosticRecord.Outcome) {
    guard !reduceMotion, let layer = feedbackIconView.layer else { return }
    let animation: CAKeyframeAnimation
    switch outcome {
    case .executed:
      animation = CAKeyframeAnimation(keyPath: "transform")
      let resting = NSValue(caTransform3D: layer.transform)
      let enlarged = NSValue(caTransform3D: layer.centeredScaleTransform(1.16))
      animation.values = [resting, enlarged, resting]
      animation.duration = 0.18
    case .noMatch, .ambiguous, .actionFailed:
      animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
      animation.values = [0, -3, 3, -2, 2, 0]
      animation.duration = 0.26
    case .cancelled:
      return
    }
    animation.calculationMode = .cubic
    layer.add(animation, forKey: "feedbackIcon")
  }

  private func showFeedback(_ feedback: GestureFeedback) {
    guard isPreviewEnabled else { return }
    feedbackTask?.cancel()
    feedbackPresentationGeneration += 1
    let generation = feedbackPresentationGeneration
    let hasDetail: Bool
    if case .diagnostic = feedback { hasDetail = true } else { hasDetail = false }

    let width: CGFloat = hasDetail ? 452 : 332
    let height: CGFloat = hasDetail ? 74 : 58
    feedbackPanel.setContentSize(NSSize(width: width, height: height))
    feedbackPanel.ignoresMouseEvents = !hasDetail
    feedbackLabel.maximumNumberOfLines = 3
    feedbackLabel.lineBreakMode = .byWordWrapping
    feedbackLabel.stringValue = feedbackText(feedback)

    let outcome = feedbackOutcome(feedback)
    let radius: CGFloat = hasDetail ? 22 : 29
    if #available(macOS 26.0, *), let glass = feedbackPanel.contentView as? NSGlassEffectView {
      glass.cornerRadius = radius
      glass.tintColor =
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        ? nil : feedbackTintColor(outcome)
    } else {
      feedbackPanel.contentView?.layer?.cornerRadius = radius
    }
    feedbackIconView.layer?.removeAnimation(forKey: "feedbackIcon")
    let style = feedbackSymbolStyle(outcome)
    feedbackIconView.image = NSImage(
      systemSymbolName: style.symbolName, accessibilityDescription: nil)
    feedbackIconView.contentTintColor = style.color
    feedbackIconView.frame = NSRect(x: 18, y: (height - 20) / 2, width: 20, height: 20)
    let labelHeight: CGFloat = hasDetail ? 46 : 24
    feedbackLabel.frame = NSRect(
      x: 46, y: (height - labelHeight) / 2,
      width: width - (hasDetail ? 154 : 64), height: labelHeight
    )
    inspectButton.frame = NSRect(x: width - 102, y: (height - 30) / 2, width: 88, height: 30)
    inspectButton.isHidden = !hasDetail

    let mouseLocation = NSEvent.mouseLocation
    let screen =
      NSScreen.screens.first {
        $0.frame.contains(mouseLocation)
      } ?? NSScreen.main
    if let screen {
      let frame = feedbackPanel.frame
      feedbackPanel.setFrameOrigin(
        CGPoint(
          x: screen.visibleFrame.midX - (frame.width / 2),
          y: screen.visibleFrame.minY + 48
        )
      )
    }

    present(feedbackPanel, scale: 0.96, rise: 6, duration: 0.20)
    animateFeedbackIcon(outcome)

    if isHapticFeedbackEnabled {
      NSHapticFeedbackManager.defaultPerformer.perform(
        hapticPattern(feedback),
        performanceTime: .now
      )
    }
    feedbackTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(hasDetail ? 6 : 1.4))
      guard !Task.isCancelled, let self, generation == self.feedbackPresentationGeneration else {
        return
      }
      self.dismissFeedbackPanel(generation: generation)
    }
  }

  private func dismissFeedbackPanel(generation: Int? = nil) {
    if feedbackPanel.isVisible {
      let activeGeneration = generation ?? feedbackPresentationGeneration
      NSAnimationContext.runAnimationGroup(
        { context in
          context.duration = 0.16
          context.timingFunction = CAMediaTimingFunction(name: .easeIn)
          if !reduceMotion {
            feedbackPanel.animator().setFrame(
              feedbackPanel.frame.offsetBy(dx: 0, dy: -3), display: true)
          }
          feedbackPanel.animator().alphaValue = 0
        },
        completionHandler: { [weak self] in
          Task { @MainActor [weak self] in
            guard let self, activeGeneration == self.feedbackPresentationGeneration else { return }
            self.hideFeedback()
          }
        }
      )
    } else {
      hideFeedback()
    }
  }

  @objc private func inspectDiagnostic() {
    feedbackTask?.cancel()
    feedbackPresentationGeneration += 1
    hideFeedback()
    onInspectDiagnostic?()
  }

  private func hideFeedback() {
    feedbackIconView.layer?.removeAnimation(forKey: "feedbackIcon")
    feedbackPanel.contentView?.layer?.removeAnimation(forKey: "hudScale")
    feedbackPanel.orderOut(nil)
    feedbackPanel.alphaValue = 1
  }

  func setHapticFeedbackEnabled(_ enabled: Bool) {
    isHapticFeedbackEnabled = enabled
  }

  func setFeedbackEnabled(_ enabled: Bool) {
    feedbackSink.setEnabled(enabled)
    isPreviewEnabled = enabled
    if !enabled {
      clearPreview()
      feedbackTask?.cancel()
      feedbackPresentationGeneration += 1
      hideFeedback()
    }
  }

  private func clearPreview() {
    previewGeneration += 1
    lastLockedMappingID = nil
    previewTask?.cancel()
    previewTask = nil
    hidePreview()
    previewPoints.removeAll(keepingCapacity: true)
    previewContext = nil
    isPreviewEligible = false
    currentPreviewMatched = false
  }

  private func schedulePreview() {
    guard isPreviewEnabled, isPreviewEligible, previewTask == nil, previewContext != nil else {
      return
    }
    let generation = previewGeneration
    previewTask = Task { @MainActor [weak self] in
      // Coalesce mouse events and keep recognition off the Event Tap and drawing threads.
      try? await Task.sleep(for: .milliseconds(120))
      guard !Task.isCancelled, let self, generation == previewGeneration,
        let context = previewContext
      else { return }
      let points = previewPoints
      let match = await Task.detached(priority: .utility) { context.match(points) }.value
      guard !Task.isCancelled, generation == previewGeneration else { return }
      previewTask = nil
      if let match, previewContext?.matchContext == context.matchContext,
        previewContext?.useSecondaryAction == context.useSecondaryAction
      {
        currentPreviewMatched = true
        let switched = lastLockedMappingID != match.mappingID
        if switched {
          lastLockedMappingID = match.mappingID
          for overlay in screenOverlays {
            overlay.pathView.pulseMatch()
          }
        }
        showPreview(match, context: context, switched: switched)
      } else {
        currentPreviewMatched = false
        hidePreview()
      }
      if previewPoints != points || previewContext?.matchContext != context.matchContext
        || previewContext?.useSecondaryAction != context.useSecondaryAction
      {
        schedulePreview()
      }
    }
  }

  private func hidePreview() {
    previewPanel.orderOut(nil)
    previewPanel.alphaValue = 1
    previewPanel.contentView?.layer?.removeAnimation(forKey: "hudScale")
    previewIconView.layer?.removeAnimation(forKey: "previewChange")
    previewLabel.layer?.removeAnimation(forKey: "previewChange")
  }

  private func showPreview(
    _ match: GestureSuggestion, context: GesturePreviewContext, switched: Bool
  ) {
    let location = NSEvent.mouseLocation
    guard let bounds = NSScreen.screens.first(where: { $0.frame.contains(location) })?.visibleFrame
    else { return }
    let visible = previewPanel.isVisible
    let mapping = context.mappings.first { $0.id == match.mappingID }
    let symbol =
      mapping.map { mapping in
        previewSymbol(
          for: (context.useSecondaryAction ? mapping.secondaryAction : nil) ?? mapping.action)
      } ?? "hand.draw.fill"
    let title = String(format: String(localized: "On release: %@"), match.name)
    let changes = switched || title != previewLabel.stringValue || symbol != previewSymbolName
    if visible && changes {
      let fade = CATransition()
      fade.type = .fade
      fade.duration = 0.15
      previewIconView.layer?.add(fade, forKey: "previewChange")
      previewLabel.layer?.add(fade, forKey: "previewChange")
    }
    if changes {
      previewSymbolName = symbol
      previewIconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
      previewLabel.stringValue = title
    }

    let width = min(340, max(148, ceil(previewLabel.intrinsicContentSize.width) + 56))
    let frame = NSRect(
      x: max(bounds.minX, min(location.x + 20, bounds.maxX - width)),
      y: max(bounds.minY, min(location.y - 55, bounds.maxY - 38)),
      width: width, height: 38
    )
    if visible && changes && !reduceMotion {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.15
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        previewPanel.animator().setFrame(frame, display: true)
      }
    } else {
      previewPanel.setFrame(frame, display: true)
      if !visible {
        present(previewPanel, scale: 0.95, rise: 0, duration: 0.14)
      }
    }
  }

  private func previewSymbol(for action: GestureAction) -> String {
    switch action {
    case .window, .customWindow: "macwindow"
    case .keyboardShortcut: "command"
    case .openURL: "globe"
    case .openPath: "folder"
    case .launchApplication: "app.badge"
    case .system: "gearshape"
    case .typeText: "text.cursor"
    case .applicationMenu: "menubar.rectangle"
    case .appleShortcut, .namedAction, .sequence: "bolt.circle"
    case .script: "terminal"
    case .none: "hand.draw.fill"
    }
  }

  private func feedbackSymbolStyle(
    _ outcome: GestureDiagnosticRecord.Outcome
  ) -> (symbolName: String, color: NSColor) {
    switch outcome {
    case .executed:
      ("checkmark.circle.fill", .systemGreen)
    case .noMatch, .ambiguous:
      ("questionmark.circle.fill", .systemOrange)
    case .actionFailed:
      ("exclamationmark.triangle.fill", .systemRed)
    case .cancelled:
      ("xmark.circle.fill", .secondaryLabelColor)
    }
  }

  private func feedbackTintColor(_ outcome: GestureDiagnosticRecord.Outcome) -> NSColor? {
    switch outcome {
    case .executed:
      NSColor.systemGreen.withAlphaComponent(0.08)
    case .noMatch, .ambiguous:
      NSColor.systemOrange.withAlphaComponent(0.10)
    case .actionFailed:
      NSColor.systemRed.withAlphaComponent(0.10)
    case .cancelled:
      nil
    }
  }

  func setTrailColor(_ color: NSColor) {
    trailColor = color
    for overlay in screenOverlays {
      overlay.pathView.setStrokeColor(color)
    }
  }

  private func hapticPattern(
    _ feedback: GestureFeedback
  ) -> NSHapticFeedbackManager.FeedbackPattern {
    switch feedback {
    case .executed:
      .alignment
    case .noMatch, .ambiguous, .actionFailed, .cancelled, .diagnostic:
      .generic
    }
  }

  private func feedbackText(_ feedback: GestureFeedback) -> String {
    switch feedback {
    case .executed(let mappingName):
      String(
        format: String(localized: "Executed: %@"),
        mappingName
      )
    case .noMatch:
      String(localized: "Gesture not recognized. Try a clearer stroke.")
    case .ambiguous:
      String(
        localized:
          "Gesture is ambiguous. Adjust or retrain similar gestures."
      )
    case .actionFailed(let mappingName):
      String(
        format: String(
          localized: "“%@” matched, but its action failed."
        ),
        mappingName
      )
    case .cancelled:
      String(localized: "Gesture cancelled.")
    case .diagnostic(let detail):
      detail.summary
    }
  }

  @objc
  private func displayLinkDidFire(_ displayLink: CADisplayLink) {
    processPendingUpdate()
  }

  private func processPendingUpdate() {
    guard let update = eventSink.drain() else { return }
    let signpostID = OSSignpostID(log: Self.performanceLog)
    os_signpost(
      .begin,
      log: Self.performanceLog,
      name: "OverlayUpdate",
      signpostID: signpostID
    )
    defer {
      os_signpost(
        .end,
        log: Self.performanceLog,
        name: "OverlayUpdate",
        signpostID: signpostID
      )
    }

    if let startPoint = update.startPoint {
      // A queued wake may arrive after a coalesced hide. Only an actual start
      // should restart frame polling.
      displayLink.isPaused = false
      trailDismissGeneration += 1
      trailDismissTask?.cancel()
      trailDismissTask = nil
      clearPreview()
      previewPoints = [startPoint]
      lastSamplePoint = startPoint
      lastSampleTime = CACurrentMediaTime()
      isPreviewEligible = true
      updateScreenOverlays(for: .current)
      for overlay in screenOverlays {
        overlay.pathView.begin(
          at: screenLayout.localPoint(
            for: startPoint,
            relativeTo: overlay.screen.appKitFrame
          ),
          scale: overlay.screen.scale
        )
        overlay.panel.orderFrontRegardless()
      }
    }
    if !update.points.isEmpty {
      if isPreviewEligible && previewPoints.count + update.points.count <= 4_096 {
        previewPoints.append(contentsOf: update.points)
      } else {
        clearPreview()
      }
      // The input buffer coalesces coordinates without timestamps. Distribute the
      // elapsed frame interval over this batch, once for all connected displays.
      let now = CACurrentMediaTime()
      let interval = max(now - lastSampleTime, 1.0 / 240) / Double(update.points.count)
      lastSampleTime = now
      let speeds = update.points.map { point -> CGFloat in
        defer { lastSamplePoint = point }
        return CGFloat(point.distance(to: lastSamplePoint ?? point)) / interval
      }
      for overlay in screenOverlays {
        overlay.pathView.append(
          update.points.map {
            screenLayout.localPoint(
              for: $0,
              relativeTo: overlay.screen.appKitFrame
            )
          },
          velocities: speeds
        )
      }
    }
    if update.shouldHide {
      lastSamplePoint = nil
      let matchedOnRelease =
        currentPreviewMatched
        || (isPreviewEligible
          && previewPoints.count >= 2
          && (previewContext?.match(previewPoints) != nil))
      clearPreview()
      let shouldAnimateDismiss: Bool
      if #available(macOS 26.0, *) {
        shouldAnimateDismiss =
          !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
          && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
          && screenOverlays.contains { $0.pathView.hasVisibleStroke }
      } else {
        shouldAnimateDismiss = false
      }

      if shouldAnimateDismiss {
        trailDismissGeneration += 1
        let generation = trailDismissGeneration
        trailDismissTask?.cancel()
        for overlay in screenOverlays {
          overlay.pathView.playReleaseAnimation(matched: matchedOnRelease)
        }
        trailDismissTask = Task { @MainActor [weak self] in
          try? await Task.sleep(for: .milliseconds(matchedOnRelease ? 250 : 140))
          guard !Task.isCancelled, let self, generation == trailDismissGeneration else { return }
          trailDismissTask = nil
          for overlay in screenOverlays {
            overlay.pathView.clear()
            overlay.pathView.resetPresentation()
            overlay.panel.orderOut(nil)
          }
        }
      } else {
        trailDismissGeneration += 1
        trailDismissTask?.cancel()
        trailDismissTask = nil
        for overlay in screenOverlays {
          overlay.pathView.clear()
          overlay.pathView.resetPresentation()
          overlay.panel.orderOut(nil)
        }
      }
      displayLink.isPaused = true
    } else {
      previewContext = update.previewContext
      schedulePreview()
    }
  }

  private func updateScreenOverlays(for layout: ScreenLayout) {
    guard layout != screenLayout else { return }
    let wasPaused = displayLink.isPaused
    displayLink.invalidate()
    for overlay in screenOverlays {
      overlay.panel.orderOut(nil)
    }
    screenLayout = layout
    screenOverlays = layout.screens.map {
      ScreenOverlay(screen: $0, trailColor: trailColor)
    }
    configureDisplayLink(isPaused: wasPaused)
  }

  private func configureDisplayLink(isPaused: Bool) {
    guard let panel = screenOverlays.first?.panel else {
      preconditionFailure("A screen overlay is required")
    }
    displayLink = panel.displayLink(
      target: self,
      selector: #selector(displayLinkDidFire)
    )
    displayLink.add(to: .main, forMode: .common)
    displayLink.isPaused = isPaused
  }
}

@MainActor
private final class ScreenOverlay {
  let screen: ScreenLayout.Screen
  let panel: NSPanel
  let pathView: GesturePathView

  init(
    screen: ScreenLayout.Screen,
    trailColor: NSColor = .controlAccentColor
  ) {
    self.screen = screen
    self.pathView = GesturePathView(
      frame: NSRect(origin: .zero, size: screen.appKitFrame.size),
      trailColor: trailColor
    )
    self.panel = NSPanel(
      contentRect: screen.appKitFrame,
      styleMask: .borderless,
      backing: .buffered,
      defer: false
    )

    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.level = .statusBar
    panel.collectionBehavior = [
      .canJoinAllSpaces,
      .fullScreenAuxiliary,
      .stationary,
      .ignoresCycle,
    ]
    pathView.autoresizingMask = [.width, .height]
    panel.contentView = pathView
  }
}

struct ScreenLayout: Equatable {
  struct Screen {
    let displayID: CGDirectDisplayID
    let appKitFrame: CGRect
    let quartzFrame: CGRect
    let scale: CGFloat
  }

  let screens: [Screen]

  static var current: ScreenLayout {
    let screens = NSScreen.screens.compactMap { screen -> Screen? in
      guard
        let number = screen.deviceDescription[
          NSDeviceDescriptionKey("NSScreenNumber")
        ] as? NSNumber
      else {
        return nil
      }
      return Screen(
        displayID: CGDirectDisplayID(number.uint32Value),
        appKitFrame: screen.frame,
        quartzFrame: CGDisplayBounds(
          CGDirectDisplayID(number.uint32Value)
        ),
        scale: screen.backingScaleFactor
      )
    }
    if !screens.isEmpty {
      return ScreenLayout(screens: screens)
    }

    let fallbackFrame =
      NSScreen.main?.frame
      ?? CGRect(x: 0, y: 0, width: 1, height: 1)
    return ScreenLayout(screens: [
      Screen(
        displayID: 0,
        appKitFrame: fallbackFrame,
        quartzFrame: CGRect(
          x: fallbackFrame.minX,
          y: 0,
          width: fallbackFrame.width,
          height: fallbackFrame.height
        ),
        scale: NSScreen.main?.backingScaleFactor ?? 2
      )
    ])
  }

  static func == (lhs: ScreenLayout, rhs: ScreenLayout) -> Bool {
    guard lhs.screens.count == rhs.screens.count else {
      return false
    }
    return zip(lhs.screens, rhs.screens).allSatisfy {
      $0.displayID == $1.displayID
        && $0.appKitFrame == $1.appKitFrame
        && $0.quartzFrame == $1.quartzFrame
        && $0.scale == $1.scale
    }
  }

  func localPoint(
    for point: GesturePoint,
    relativeTo frame: CGRect
  ) -> CGPoint {
    let quartzPoint = CGPoint(
      x: CGFloat(point.x),
      y: CGFloat(point.y)
    )
    let screen =
      screens.first(where: {
        $0.quartzFrame.contains(quartzPoint)
      }) ?? screens.min {
        distance(from: quartzPoint, to: $0.quartzFrame)
          < distance(from: quartzPoint, to: $1.quartzFrame)
      }!
    let appKitPoint = CGPoint(
      x: screen.appKitFrame.minX
        + quartzPoint.x
        - screen.quartzFrame.minX,
      y: screen.appKitFrame.maxY
        - quartzPoint.y
        + screen.quartzFrame.minY
    )
    return CGPoint(
      x: appKitPoint.x - frame.minX,
      y: appKitPoint.y - frame.minY
    )
  }

  private func distance(
    from point: CGPoint,
    to rect: CGRect
  ) -> CGFloat {
    let xDistance = max(
      0,
      max(rect.minX - point.x, point.x - rect.maxX)
    )
    let yDistance = max(
      0,
      max(rect.minY - point.y, point.y - rect.maxY)
    )
    return hypot(xDistance, yDistance)
  }
}

private final class GesturePathView: NSView {
  private let glowLayer = CAShapeLayer()
  private let shapeLayer = CAShapeLayer()
  private let coreLayer = CAShapeLayer()
  private let headOrbLayer = CAShapeLayer()
  private var points: [CGPoint] = []
  private var velocities: [CGFloat] = []
  private var fallbackPath = CGMutablePath()
  private var trailColor: NSColor

  var hasVisibleStroke: Bool {
    !points.isEmpty
  }

  private var usesLuminousTrail: Bool {
    if #available(macOS 26.0, *) {
      return !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }
    return false
  }

  init(frame frameRect: NSRect, trailColor: NSColor) {
    self.trailColor = trailColor
    super.init(frame: frameRect)
    wantsLayer = true

    glowLayer.fillRule = .nonZero
    glowLayer.strokeColor = NSColor.clear.cgColor
    glowLayer.shadowOffset = .zero
    glowLayer.shadowRadius = 8.5
    glowLayer.shadowOpacity = 1
    glowLayer.isHidden = !usesLuminousTrail

    shapeLayer.fillRule = .nonZero
    shapeLayer.lineCap = .round
    shapeLayer.lineJoin = .round
    shapeLayer.lineWidth = 4

    coreLayer.fillRule = .nonZero
    coreLayer.strokeColor = NSColor.clear.cgColor
    coreLayer.isHidden = !usesLuminousTrail

    let headRect = CGRect(x: -2.4, y: -2.4, width: 4.8, height: 4.8)
    let headPath = CGPath(ellipseIn: headRect, transform: nil)
    headOrbLayer.bounds = headRect
    headOrbLayer.path = headPath
    headOrbLayer.shadowPath = headPath
    headOrbLayer.shadowOffset = .zero
    headOrbLayer.shadowRadius = 7.5
    headOrbLayer.shadowOpacity = 1
    headOrbLayer.isHidden = true

    setStrokeColor(trailColor)
    layer?.addSublayer(glowLayer)
    layer?.addSublayer(shapeLayer)
    layer?.addSublayer(coreLayer)
    layer?.addSublayer(headOrbLayer)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is unavailable")
  }

  override func layout() {
    super.layout()
    glowLayer.frame = bounds
    shapeLayer.frame = bounds
    coreLayer.frame = bounds
  }

  func begin(at point: CGPoint, scale: CGFloat) {
    resetPresentation()
    points = [point]
    velocities = [0]
    fallbackPath = CGMutablePath()
    fallbackPath.move(to: point)

    let luminous = usesLuminousTrail
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    glowLayer.isHidden = !luminous
    glowLayer.contentsScale = scale
    shapeLayer.contentsScale = scale
    coreLayer.isHidden = !luminous
    coreLayer.contentsScale = scale
    headOrbLayer.contentsScale = scale
    if luminous {
      headOrbLayer.position = point
      headOrbLayer.isHidden = false
    } else {
      headOrbLayer.isHidden = true
    }
    CATransaction.commit()

    applyColors()
    commitPath()
  }

  func append(_ newPoints: [CGPoint], velocities speeds: [CGFloat]) {
    guard !newPoints.isEmpty else { return }
    if points.count == 1, let first = speeds.first { velocities[0] = first }
    velocities.append(contentsOf: speeds)
    for point in newPoints {
      points.append(point)
      fallbackPath.addLine(to: point)
    }
    commitPath()
  }

  func clear() {
    points.removeAll(keepingCapacity: true)
    velocities.removeAll(keepingCapacity: true)
    fallbackPath = CGMutablePath()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    headOrbLayer.isHidden = true
    glowLayer.path = nil
    glowLayer.shadowPath = nil
    shapeLayer.path = nil
    coreLayer.path = nil
    CATransaction.commit()
  }

  func resetPresentation() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for sublayer in [glowLayer, shapeLayer, coreLayer, headOrbLayer] {
      sublayer.removeAllAnimations()
      sublayer.mask = nil
      sublayer.opacity = 1
    }
    glowLayer.shadowRadius = 8.5
    headOrbLayer.transform = CATransform3DIdentity
    CATransaction.commit()
  }

  func pulseMatch() {
    guard usesLuminousTrail, !headOrbLayer.isHidden,
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    else { return }
    let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
    pulse.values = [1, 1.32, 1]
    pulse.duration = 0.08
    let lift = CAKeyframeAnimation(keyPath: "shadowRadius")
    lift.values = [7.5, 10, 7.5]
    lift.duration = pulse.duration
    headOrbLayer.add(pulse, forKey: "matchPulse")
    headOrbLayer.add(lift, forKey: "matchLift")
  }

  func playReleaseAnimation(matched: Bool) {
    guard usesLuminousTrail, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      return
    }

    let duration: CFTimeInterval = matched ? 0.24 : 0.13
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for sublayer in [glowLayer, shapeLayer, coreLayer, headOrbLayer] {
      sublayer.removeAllAnimations()
      sublayer.opacity = 0
    }
    CATransaction.commit()

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if matched {
      let centerline = LuminousTrailGeometry.centerline(from: points)
      let sweep = CABasicAnimation(keyPath: "strokeStart")
      sweep.fromValue = 0
      sweep.toValue = 1
      sweep.duration = 0.23
      sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      for ribbon in [shapeLayer, coreLayer, glowLayer] {
        let mask = CAShapeLayer()
        mask.frame = ribbon.bounds
        mask.contentsScale = ribbon.contentsScale
        mask.path = centerline
        mask.strokeColor = NSColor.white.cgColor
        mask.fillColor = nil
        mask.lineCap = .round
        mask.lineJoin = .round
        mask.lineWidth = ribbon === glowLayer ? 48 : 8
        mask.strokeStart = 1
        ribbon.mask = mask
        mask.add(sweep, forKey: "tailSweep")
      }
      let fadeKeyTimes: [NSNumber] = [0.0, 0.55, 1.0]

      let ribbonFade = CAKeyframeAnimation(keyPath: "opacity")
      ribbonFade.values = [1.0, 1.0, 0.0]
      ribbonFade.keyTimes = fadeKeyTimes
      ribbonFade.duration = duration
      ribbonFade.timingFunctions = [
        CAMediaTimingFunction(name: .easeOut),
        CAMediaTimingFunction(name: .easeIn),
      ]
      shapeLayer.add(ribbonFade, forKey: "luminousReleaseFade")
      coreLayer.add(ribbonFade, forKey: "luminousReleaseFade")
      glowLayer.add(ribbonFade, forKey: "luminousReleaseFade")

      let bloomRadius = CABasicAnimation(keyPath: "shadowRadius")
      bloomRadius.fromValue = 8.5
      bloomRadius.toValue = 17.0
      bloomRadius.duration = duration
      bloomRadius.timingFunction = CAMediaTimingFunction(name: .easeOut)
      glowLayer.add(bloomRadius, forKey: "luminousReleaseBloom")

      let headScale = CAKeyframeAnimation(keyPath: "transform.scale")
      headScale.values = [1.0, 1.55, 0.55]
      headScale.keyTimes = fadeKeyTimes
      headScale.duration = duration
      headScale.timingFunctions = [
        CAMediaTimingFunction(name: .easeOut),
        CAMediaTimingFunction(name: .easeIn),
      ]
      headOrbLayer.add(headScale, forKey: "luminousReleaseHeadScale")
      headOrbLayer.add(ribbonFade, forKey: "luminousReleaseFade")
    } else {
      let softFade = CABasicAnimation(keyPath: "opacity")
      softFade.fromValue = 1.0
      softFade.toValue = 0.0
      softFade.duration = duration
      softFade.timingFunction = CAMediaTimingFunction(name: .easeOut)
      for sublayer in [glowLayer, shapeLayer, coreLayer, headOrbLayer] {
        sublayer.add(softFade, forKey: "luminousSoftFade")
      }
    }
    CATransaction.commit()
  }

  func setStrokeColor(_ color: NSColor) {
    trailColor = color
    applyColors()
  }

  private func applyColors() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    if usesLuminousTrail {
      glowLayer.fillColor = trailColor.withAlphaComponent(0.28).cgColor
      glowLayer.shadowColor = trailColor.withAlphaComponent(0.95).cgColor
      glowLayer.shadowOpacity = 1
      shapeLayer.fillColor = trailColor.withAlphaComponent(0.95).cgColor
      shapeLayer.strokeColor = NSColor.clear.cgColor
      coreLayer.fillColor = NSColor.white.withAlphaComponent(0.92).cgColor
      headOrbLayer.fillColor = NSColor.white.withAlphaComponent(0.96).cgColor
      headOrbLayer.shadowColor = trailColor.withAlphaComponent(0.95).cgColor
    } else {
      shapeLayer.fillColor = NSColor.clear.cgColor
      shapeLayer.strokeColor = trailColor.withAlphaComponent(reduceTransparency ? 1 : 0.9).cgColor
      glowLayer.fillColor = NSColor.clear.cgColor
      glowLayer.shadowOpacity = 0
    }
    CATransaction.commit()
  }

  private func commitPath() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let luminous = usesLuminousTrail
    if glowLayer.isHidden == luminous {
      glowLayer.isHidden = !luminous
      coreLayer.isHidden = !luminous
      applyColors()
    }
    if luminous {
      let ribbon = LuminousTrailGeometry.buildRibbon(
        from: points, maxRadius: 2.8, velocities: velocities
      )
      shapeLayer.path = ribbon.bodyPath
      glowLayer.path = ribbon.glowPath
      glowLayer.shadowPath = ribbon.glowPath
      coreLayer.path = ribbon.corePath
      if let head = ribbon.headPoint {
        headOrbLayer.position = head
        headOrbLayer.isHidden = false
      } else {
        headOrbLayer.isHidden = true
      }
    } else {
      let pathCopy = fallbackPath.copy()
      shapeLayer.path = pathCopy
      glowLayer.path = nil
      glowLayer.shadowPath = nil
      coreLayer.path = nil
      headOrbLayer.isHidden = true
    }
    CATransaction.commit()
  }
}
