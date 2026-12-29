@preconcurrency import CoreGraphics
import Foundation
@preconcurrency import IOKit.hid
import os

public enum EventTapManagerState: Equatable, Sendable {
  case stopped
  case starting
  case running
  case failedToCreateTap
}

public final class EventTapManager: @unchecked Sendable {
  public typealias StateHandler =
    @Sendable (EventTapManagerState) -> Void
  public typealias ShortcutRecordingHandler =
    @Sendable (_ keyCode: UInt16, _ modifiers: UInt64) -> Void
  public typealias TriggerButtonRecordingHandler =
    @Sendable (GestureTriggerButton) -> Void
  public typealias GlobalToggleHandler = @Sendable () -> Void

  private let lifecycleLock = NSLock()
  private static let performanceLog = OSLog(
    subsystem: "com.ron159.igestures",
    category: "Performance"
  )
  private let frontmostAppProvider: any FrontmostAppProviding
  private let diagnosticLogger: DiagnosticLogger?
  private let actionDispatcher: ActionDispatcher
  private let overlaySink: any GestureOverlaySinking
  private let feedbackSink: any GestureFeedbackSinking
  private let normalizer: GestureNormalizer
  private var recognizer: GestureRecognizer

  private var thread: Thread?
  private var runLoop: CFRunLoop?
  private var pendingSnapshot = CompiledMappingSnapshot.empty
  private var pendingEnabled = false
  private var pendingInputConfiguration =
    GestureInputConfiguration.default
  private var pendingRecognitionConfiguration =
    GestureRecognizer.Configuration()
  private var pendingExclusionRules: Set<ApplicationExclusionRule> = []
  private var stopRequested = false
  private var stateHandler: StateHandler?
  private var shortcutCaptureState = ShortcutCaptureState()
  private var triggerButtonCaptureState = TriggerButtonCaptureState()
  private var shortcutRecording:
    (
      id: UUID, handler: ShortcutRecordingHandler
    )?
  private var triggerButtonRecording:
    (
      id: UUID, handler: TriggerButtonRecordingHandler
    )?
  private var globalToggleShortcut =
    KeyboardShortcut(
      keyCode: 5,
      modifiers:
        CGEventFlags.maskCommand.rawValue
        | CGEventFlags.maskAlternate.rawValue
        | CGEventFlags.maskControl.rawValue
    )
  private var globalToggleHandler: GlobalToggleHandler?

  // The following properties are confined to the Event Tap thread.
  private var eventTap: CFMachPort?
  private var runLoopSource: CFRunLoopSource?
  private var leftMouseTap: CFMachPort?
  private var leftMouseRunLoopSource: CFRunLoopSource?
  private var leftMouseTapEnabled = false
  private var rightMouseTap: CFMachPort?
  private var rightMouseRunLoopSource: CFRunLoopSource?
  private var rightMouseTapEnabled = false
  private var otherMouseTap: CFMachPort?
  private var otherMouseRunLoopSource: CFRunLoopSource?
  private var otherMouseTapEnabled = false
  private var scrollWheelTap: CFMachPort?
  private var scrollWheelRunLoopSource: CFRunLoopSource?
  private var scrollWheelTapEnabled = false
  private var mouseMovedTap: CFMachPort?
  private var mouseMovedRunLoopSource: CFRunLoopSource?
  private var mouseMovedTapEnabled = false
  private var session = GestureSession()
  private var pendingMouseDown: CGEvent?
  private var pendingSecondaryMouseDown: CGEvent?
  private var activeTriggerButton: GestureTriggerButton?
  private var secondaryTriggerIsDown = false
  private var secondaryTriggerIsPassingThrough = false
  private var activeSessionUsesSecondaryTrigger = false {
    didSet {
      guard activeSessionUsesSecondaryTrigger != oldValue,
        var context = activePreviewContext
      else { return }
      context.useSecondaryAction = activeSessionUsesSecondaryTrigger
      activePreviewContext = context
      overlaySink.preparePreview(context)
    }
  }
  private var mappingSnapshot = CompiledMappingSnapshot.empty
  private var isEnabled = false
  private var inputConfiguration = GestureInputConfiguration.default
  private var activeSessionSignpostID: OSSignpostID?
  private var exclusionRules: Set<ApplicationExclusionRule> = []
  private var isSuppressingEscape = false
  private var isSuppressingGlobalToggle = false
  private var suppressedMouseUpButtons: Set<GestureTriggerButton> = []
  private var repeatState: RepeatState?
  private var pendingRepeat: RepeatState?
  private var repeatGeneration: UInt64 = 0
  private var configurationGeneration: UInt64 = 0
  private var lastClick:
    (button: GestureTriggerButton, bundleID: String?, timestamp: CGEventTimestamp)?
  private var pressedButtons: Set<GestureTriggerButton> = []
  private var activeMatchContext: GestureMatchContext?
  private var activePreviewContext: GesturePreviewContext?
  private var pendingDirectInteraction: DirectInteraction?
  private let connectedDeviceLock = NSLock()
  private var connectedDeviceCache: [String] = []
  private var connectedDeviceCacheUpdatedAt: TimeInterval = 0

  public init(
    frontmostAppProvider: any FrontmostAppProviding =
      SystemFrontmostAppProvider(),
    actionExecutor: any ActionExecuting = SystemGestureActionExecutor(),
    actionResultHandler: ActionDispatcher.ResultHandler? = nil,
    diagnosticLogger: DiagnosticLogger? = nil,
    overlaySink: any GestureOverlaySinking = NoOpGestureOverlaySink(),
    feedbackSink: any GestureFeedbackSinking =
      NoOpGestureFeedbackSink(),
    normalizer: GestureNormalizer = GestureNormalizer(),
    recognizer: GestureRecognizer = GestureRecognizer()
  ) {
    self.frontmostAppProvider = frontmostAppProvider
    self.diagnosticLogger = diagnosticLogger
    self.feedbackSink = feedbackSink
    self.actionDispatcher = ActionDispatcher(
      executor: actionExecutor,
      resultHandler: { request, result in
        switch result {
        case .succeeded:
          feedbackSink.show(
            .executed(mappingName: request.mappingName)
          )
        case .failed(let failure):
          feedbackSink.show(
            .diagnostic(
              GestureDiagnosticDetail(
                reason: .actionFailed,
                suggestions: [
                  GestureSuggestion(mappingID: request.mappingID, name: request.mappingName)
                ],
                actionFailure: failure
              ))
          )
        }
        diagnosticLogger?.record(
          level: result == .succeeded ? .info : .error,
          category: "action",
          name: "finished",
          traceID: request.diagnosticTraceID,
          metadata: Self.actionResultMetadata(
            request: request,
            result: result
          )
        )
        actionResultHandler?(request, result)
      }
    )
    self.overlaySink = overlaySink
    self.normalizer = normalizer
    self.recognizer = recognizer
  }

  public func setStateHandler(_ handler: StateHandler?) {
    lifecycleLock.lock()
    stateHandler = handler
    lifecycleLock.unlock()
  }

  public func submitAction(_ request: ActionRequest) {
    dispatchAction(request)
  }

  public static func connectedInputDeviceIdentifiers() -> [String] {
    let manager = IOHIDManagerCreate(
      kCFAllocatorDefault,
      IOOptionBits(kIOHIDOptionsTypeNone)
    )
    IOHIDManagerSetDeviceMatching(manager, nil)
    guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>
    else {
      return []
    }
    return Array(
      Set(
        devices.compactMap { device in
          guard
            let vendorID = hidIntegerProperty(
              device,
              key: kIOHIDVendorIDKey as CFString
            ),
            let productID = hidIntegerProperty(
              device,
              key: kIOHIDProductIDKey as CFString
            )
          else {
            return nil
          }
          let locationID =
            hidIntegerProperty(
              device,
              key: kIOHIDLocationIDKey as CFString
            ) ?? 0
          return "\(vendorID):\(productID):\(locationID)"
        }
      )
    ).sorted()
  }

  private static func hidIntegerProperty(
    _ device: IOHIDDevice,
    key: CFString
  ) -> Int? {
    (IOHIDDeviceGetProperty(device, key) as? NSNumber)?.intValue
  }

  @discardableResult
  public func beginShortcutRecording(
    _ handler: @escaping ShortcutRecordingHandler
  ) -> UUID {
    let id = UUID()
    lifecycleLock.lock()
    triggerButtonRecording = nil
    triggerButtonCaptureState.cancel()
    shortcutCaptureState.begin()
    shortcutRecording = (id, handler)
    lifecycleLock.unlock()
    return id
  }

  public func endShortcutRecording(id: UUID) {
    lifecycleLock.lock()
    if shortcutRecording?.id == id {
      shortcutRecording = nil
      shortcutCaptureState.cancel()
    }
    lifecycleLock.unlock()
  }

  @discardableResult
  public func beginTriggerButtonRecording(
    _ handler: @escaping TriggerButtonRecordingHandler
  ) -> UUID {
    let id = UUID()
    lifecycleLock.lock()
    shortcutRecording = nil
    shortcutCaptureState.cancel()
    triggerButtonCaptureState.begin()
    triggerButtonRecording = (id, handler)
    let runLoop = self.runLoop
    lifecycleLock.unlock()
    scheduleTapSync(on: runLoop)
    return id
  }

  public func endTriggerButtonRecording(id: UUID) {
    lifecycleLock.lock()
    if triggerButtonRecording?.id == id {
      triggerButtonRecording = nil
      triggerButtonCaptureState.cancel()
    }
    let runLoop = self.runLoop
    lifecycleLock.unlock()
    scheduleTapSync(on: runLoop)
  }

  public func configureGlobalToggle(
    shortcut: KeyboardShortcut,
    handler: GlobalToggleHandler?
  ) {
    lifecycleLock.lock()
    globalToggleShortcut = shortcut
    globalToggleHandler = handler
    lifecycleLock.unlock()
  }

  public func start() {
    lifecycleLock.lock()
    guard thread == nil else {
      lifecycleLock.unlock()
      return
    }

    stopRequested = false
    let worker = Thread { [self] in
      runEventLoop()
    }
    worker.name = "com.ron159.igestures.event-tap"
    worker.qualityOfService = .userInteractive
    thread = worker
    lifecycleLock.unlock()
    storeConnectedDeviceCache(
      Self.connectedInputDeviceIdentifiers(),
      updatedAt: ProcessInfo.processInfo.systemUptime
    )
    notifyState(.starting)
    worker.start()
  }

  public func stop(
    reason: GestureCancellationReason = .applicationTerminating
  ) {
    lifecycleLock.lock()
    stopRequested = true
    let runLoop = self.runLoop
    lifecycleLock.unlock()

    guard let runLoop else { return }
    CFRunLoopPerformBlock(
      runLoop,
      CFRunLoopMode.defaultMode!.rawValue as CFTypeRef
    ) { [self] in
      let manager = self
      let result = manager.session.cancel(reason)
      manager.apply(result.commands, currentEvent: nil, proxy: nil)
      CFRunLoopStop(runLoop)
    }
    CFRunLoopWakeUp(runLoop)
  }

  public func setEnabled(_ enabled: Bool) {
    lifecycleLock.lock()
    pendingEnabled = enabled
    let runLoop = self.runLoop
    lifecycleLock.unlock()

    guard let runLoop else { return }
    CFRunLoopPerformBlock(
      runLoop,
      CFRunLoopMode.defaultMode!.rawValue as CFTypeRef
    ) { [self] in
      let manager = self
      manager.isEnabled = enabled
      if !enabled {
        let result = manager.session.cancel(.disabled)
        manager.apply(result.commands, currentEvent: nil, proxy: nil)
        manager.releasePendingSecondaryTrigger(proxy: nil)
        manager.resetTriggerState(proxy: nil)
      }
      manager.syncDynamicTaps()
    }
    CFRunLoopWakeUp(runLoop)
  }

  public func updateMappingSnapshot(
    _ snapshot: CompiledMappingSnapshot
  ) {
    lifecycleLock.lock()
    pendingSnapshot = snapshot
    let runLoop = self.runLoop
    lifecycleLock.unlock()

    guard let runLoop else { return }
    CFRunLoopPerformBlock(
      runLoop,
      CFRunLoopMode.defaultMode!.rawValue as CFTypeRef
    ) { [self] in
      let result = session.cancel(.configurationInvalid)
      apply(result.commands, currentEvent: nil, proxy: nil)
      releasePendingSecondaryTrigger(proxy: nil)
      resetTriggerState(proxy: nil)
      mappingSnapshot = snapshot
      syncDynamicTaps()
    }
    CFRunLoopWakeUp(runLoop)
  }

  public func updateInputConfiguration(
    _ configuration: GestureInputConfiguration
  ) {
    lifecycleLock.lock()
    pendingInputConfiguration = configuration
    let runLoop = self.runLoop
    lifecycleLock.unlock()

    guard let runLoop else { return }
    CFRunLoopPerformBlock(
      runLoop,
      CFRunLoopMode.defaultMode!.rawValue as CFTypeRef
    ) { [self] in
      let result = session.cancel(.configurationInvalid)
      apply(result.commands, currentEvent: nil, proxy: nil)
      releasePendingSecondaryTrigger(proxy: nil)
      resetTriggerState(proxy: nil)
      inputConfiguration = configuration
      session = GestureSession(
        configuration: .init(
          minimumTriggerDuration: configuration.triggerDuration
        )
      )
      syncDynamicTaps()
    }
    CFRunLoopWakeUp(runLoop)
  }

  public func updateRecognitionSensitivity(
    _ sensitivity: RecognitionSensitivity
  ) {
    let configuration = sensitivity.configuration
    lifecycleLock.lock()
    pendingRecognitionConfiguration = configuration
    let runLoop = self.runLoop
    lifecycleLock.unlock()

    guard let runLoop else { return }
    CFRunLoopPerformBlock(
      runLoop,
      CFRunLoopMode.defaultMode!.rawValue as CFTypeRef
    ) { [self] in
      clearRepeat()
      recognizer = GestureRecognizer(configuration: configuration)
    }
    CFRunLoopWakeUp(runLoop)
  }

  public func updateApplicationExclusions(
    _ rules: Set<ApplicationExclusionRule>
  ) {
    lifecycleLock.lock()
    pendingExclusionRules = rules
    let runLoop = self.runLoop
    lifecycleLock.unlock()

    guard let runLoop else { return }
    CFRunLoopPerformBlock(
      runLoop,
      CFRunLoopMode.defaultMode!.rawValue as CFTypeRef
    ) { [self] in
      let result = session.cancel(.configurationInvalid)
      apply(result.commands, currentEvent: nil, proxy: nil)
      releasePendingSecondaryTrigger(proxy: nil)
      resetTriggerState(proxy: nil)
      exclusionRules = rules
      syncDynamicTaps()
    }
    CFRunLoopWakeUp(runLoop)
  }

  private func runEventLoop() {
    autoreleasepool {
      guard let currentRunLoop = CFRunLoopGetCurrent() else {
        notifyState(.failedToCreateTap)
        finishEventLoop()
        return
      }
      lifecycleLock.lock()
      runLoop = currentRunLoop
      mappingSnapshot = pendingSnapshot
      isEnabled = pendingEnabled
      inputConfiguration = pendingInputConfiguration
      recognizer = GestureRecognizer(
        configuration: pendingRecognitionConfiguration
      )
      exclusionRules = pendingExclusionRules
      session = GestureSession(
        configuration: .init(
          minimumTriggerDuration: inputConfiguration.triggerDuration
        )
      )
      let shouldStop = stopRequested
      lifecycleLock.unlock()

      if shouldStop {
        finishEventLoop()
        notifyState(.stopped)
        return
      }

      let tap = createEventTap(mask: Self.keyboardEventMask)
      let leftTap = tap.flatMap { _ in createEventTap(mask: Self.leftMouseEventMask) }
      let rightTap = leftTap.flatMap { _ in createEventTap(mask: Self.rightMouseEventMask) }
      let otherTap = rightTap.flatMap { _ in createEventTap(mask: Self.otherMouseEventMask) }
      let scrollTap = otherTap.flatMap { _ in createEventTap(mask: Self.scrollWheelEventMask) }
      let moveTap = scrollTap.flatMap { _ in createEventTap(mask: Self.mouseMovedEventMask) }
      guard
        let tap,
        let leftTap,
        let rightTap,
        let otherTap,
        let scrollTap,
        let moveTap
      else {
        for partial in [tap, leftTap, rightTap, otherTap, scrollTap, moveTap].compactMap(\.self) {
          CFMachPortInvalidate(partial)
        }
        notifyState(.failedToCreateTap)
        finishEventLoop()
        return
      }

      eventTap = tap
      runLoopSource = attachTap(tap, to: currentRunLoop)
      leftMouseTap = leftTap
      leftMouseRunLoopSource = attachTap(leftTap, to: currentRunLoop)
      rightMouseTap = rightTap
      rightMouseRunLoopSource = attachTap(rightTap, to: currentRunLoop)
      otherMouseTap = otherTap
      otherMouseRunLoopSource = attachTap(otherTap, to: currentRunLoop)
      scrollWheelTap = scrollTap
      scrollWheelRunLoopSource = attachTap(scrollTap, to: currentRunLoop)
      mouseMovedTap = moveTap
      mouseMovedRunLoopSource = attachTap(moveTap, to: currentRunLoop)

      // Newly created taps start enabled in CoreGraphics.
      leftMouseTapEnabled = true
      rightMouseTapEnabled = true
      otherMouseTapEnabled = true
      scrollWheelTapEnabled = true
      mouseMovedTapEnabled = true

      CGEvent.tapEnable(tap: tap, enable: true)
      syncDynamicTaps()
      notifyState(.running)
      CFRunLoopRun()

      let result = session.cancel(.applicationTerminating)
      apply(result.commands, currentEvent: nil, proxy: nil)
      releasePendingSecondaryTrigger(proxy: nil)
      resetTriggerState(proxy: nil)
      pressedButtons.removeAll()
      detachTap(&eventTap, source: &runLoopSource, from: currentRunLoop)
      detachTap(&leftMouseTap, source: &leftMouseRunLoopSource, from: currentRunLoop)
      detachTap(&rightMouseTap, source: &rightMouseRunLoopSource, from: currentRunLoop)
      detachTap(&otherMouseTap, source: &otherMouseRunLoopSource, from: currentRunLoop)
      detachTap(&scrollWheelTap, source: &scrollWheelRunLoopSource, from: currentRunLoop)
      detachTap(&mouseMovedTap, source: &mouseMovedRunLoopSource, from: currentRunLoop)
      leftMouseTapEnabled = false
      rightMouseTapEnabled = false
      otherMouseTapEnabled = false
      scrollWheelTapEnabled = false
      mouseMovedTapEnabled = false
      finishEventLoop()
      notifyState(.stopped)
    }
  }

  private func createEventTap(mask: CGEventMask) -> CFMachPort? {
    CGEvent.tapCreate(
      tap: .cgSessionEventTap,
      place: .headInsertEventTap,
      options: .defaultTap,
      eventsOfInterest: mask,
      callback: eventTapCallback,
      userInfo: Unmanaged.passUnretained(self).toOpaque()
    )
  }

  private func attachTap(
    _ tap: CFMachPort,
    to runLoop: CFRunLoop
  ) -> CFRunLoopSource? {
    guard
      let source = CFMachPortCreateRunLoopSource(
        kCFAllocatorDefault,
        tap,
        0
      )
    else {
      return nil
    }
    CFRunLoopAddSource(runLoop, source, .commonModes)
    return source
  }

  private func detachTap(
    _ tap: inout CFMachPort?,
    source: inout CFRunLoopSource?,
    from runLoop: CFRunLoop
  ) {
    if let activeSource = source {
      CFRunLoopRemoveSource(
        runLoop,
        activeSource,
        .commonModes
      )
    }
    if let activeTap = tap {
      CFMachPortInvalidate(activeTap)
    }
    tap = nil
    source = nil
  }

  private func scheduleTapSync(on runLoop: CFRunLoop?) {
    guard let runLoop else { return }
    CFRunLoopPerformBlock(
      runLoop,
      CFRunLoopMode.defaultMode!.rawValue as CFTypeRef
    ) { [self] in
      syncDynamicTaps()
    }
    CFRunLoopWakeUp(runLoop)
  }

  private func syncDynamicTaps(force: Bool = false) {
    lifecycleLock.lock()
    let hasMouseRecording = triggerButtonCaptureState.hasActiveMouseCapture
    lifecycleLock.unlock()

    let wantsLeft =
      hasMouseRecording
      || activeTriggerButton == .left
      || activeTriggerButton == .trackpad
      || pendingDirectInteraction?.triggerButton == .left
      || pressedButtons.contains(.left)
      || pressedButtons.contains(.trackpad)
      || suppressedMouseUpButtons.contains(.left)
      || suppressedMouseUpButtons.contains(.trackpad)
      || (secondaryTriggerIsDown && inputConfiguration.secondaryTriggerButton == .left)
      || (isEnabled
        && (inputConfiguration.isTrackpadGestureEnabled
          || inputConfiguration.triggerButton == .left
          || inputConfiguration.secondaryTriggerButton == .left
          || mappingSnapshot.usesTriggerOrChord(.left)
          || repeatState?.triggerButton == .left))

    let wantsRight =
      hasMouseRecording
      || activeTriggerButton == .right
      || pendingDirectInteraction?.triggerButton == .right
      || pressedButtons.contains(.right)
      || suppressedMouseUpButtons.contains(.right)
      || (secondaryTriggerIsDown && inputConfiguration.secondaryTriggerButton == .right)
      || (isEnabled
        && (inputConfiguration.triggerButton == .right
          || inputConfiguration.secondaryTriggerButton == .right
          || mappingSnapshot.usesTriggerOrChord(.right)
          || repeatState?.triggerButton == .right))

    let wantsOther =
      hasMouseRecording
      || activeTriggerButton.map(Self.isOtherMouseButton) == true
      || pendingDirectInteraction.map { Self.isOtherMouseButton($0.triggerButton) } == true
      || pressedButtons.contains(where: Self.isOtherMouseButton)
      || suppressedMouseUpButtons.contains(where: Self.isOtherMouseButton)
      || (secondaryTriggerIsDown
        && inputConfiguration.secondaryTriggerButton.map(Self.isOtherMouseButton) == true)
      || (isEnabled
        && (Self.isOtherMouseButton(inputConfiguration.triggerButton)
          || inputConfiguration.secondaryTriggerButton.map(Self.isOtherMouseButton) == true
          || mappingSnapshot.usesAnyOtherMouseButton
          || repeatState.map { Self.isOtherMouseButton($0.triggerButton) } == true))

    let wantsScrollWheel: Bool
    if isEnabled, let interaction = pendingDirectInteraction {
      wantsScrollWheel = mappingSnapshot.hasAnyScrollWheelDirectAction(
        for: interaction.triggerButton,
        default: inputConfiguration.triggerButton
      )
    } else {
      wantsScrollWheel = false
    }

    let wantsMouseMoved = activeTriggerButton?.keyboardKeyCode != nil

    updateTap(leftMouseTap, current: &leftMouseTapEnabled, desired: wantsLeft, force: force)
    updateTap(rightMouseTap, current: &rightMouseTapEnabled, desired: wantsRight, force: force)
    updateTap(otherMouseTap, current: &otherMouseTapEnabled, desired: wantsOther, force: force)
    updateTap(
      scrollWheelTap,
      current: &scrollWheelTapEnabled,
      desired: wantsScrollWheel,
      force: force
    )
    updateTap(
      mouseMovedTap,
      current: &mouseMovedTapEnabled,
      desired: wantsMouseMoved,
      force: force
    )
  }

  private func updateTap(
    _ tap: CFMachPort?,
    current: inout Bool,
    desired: Bool,
    force: Bool
  ) {
    guard let tap else { return }
    if current != desired {
      current = desired
      CGEvent.tapEnable(tap: tap, enable: desired)
    } else if force, desired, !CGEvent.tapIsEnabled(tap: tap) {
      CGEvent.tapEnable(tap: tap, enable: true)
    }
  }

  private func hasUnexpectedlyDisabledTap() -> Bool {
    if let eventTap, !CGEvent.tapIsEnabled(tap: eventTap) {
      return true
    }
    if leftMouseTapEnabled, let leftMouseTap, !CGEvent.tapIsEnabled(tap: leftMouseTap) {
      return true
    }
    if rightMouseTapEnabled, let rightMouseTap, !CGEvent.tapIsEnabled(tap: rightMouseTap) {
      return true
    }
    if otherMouseTapEnabled, let otherMouseTap, !CGEvent.tapIsEnabled(tap: otherMouseTap) {
      return true
    }
    if scrollWheelTapEnabled, let scrollWheelTap, !CGEvent.tapIsEnabled(tap: scrollWheelTap) {
      return true
    }
    if mouseMovedTapEnabled, let mouseMovedTap, !CGEvent.tapIsEnabled(tap: mouseMovedTap) {
      return true
    }
    return false
  }

  private static func isOtherMouseButton(_ button: GestureTriggerButton) -> Bool {
    button.keyboardKeyCode == nil
      && button != .trackpad
      && button != .left
      && button != .right
  }

  private func finishEventLoop() {
    lifecycleLock.lock()
    runLoop = nil
    thread = nil
    shortcutRecording = nil
    shortcutCaptureState.reset()
    triggerButtonRecording = nil
    triggerButtonCaptureState.reset()
    lifecycleLock.unlock()
  }

  func handle(
    proxy: CGEventTapProxy? = nil,
    type: CGEventType,
    event: CGEvent
  ) -> Unmanaged<CGEvent>? {
    if EventSourceMarker.isSynthetic(event.getIntegerValueField(.eventSourceUserData)) {
      return Unmanaged.passUnretained(event)
    }
    if type == .mouseMoved,
      activeTriggerButton?.keyboardKeyCode == nil
    {
      syncDynamicTaps()
      return Unmanaged.passUnretained(event)
    }
    defer {
      syncDynamicTaps()
    }
    if type == .keyDown || type == .keyUp {
      return handleShortcutEvent(type: type, event: event, proxy: proxy)
    }
    if type == .scrollWheel {
      return handleScrollWheel(event)
    }

    let signpostID = OSSignpostID(log: Self.performanceLog)
    os_signpost(
      .begin,
      log: Self.performanceLog,
      name: "EventTapCallback",
      signpostID: signpostID
    )
    defer {
      os_signpost(
        .end,
        log: Self.performanceLog,
        name: "EventTapCallback",
        signpostID: signpostID
      )
    }

    if type == .tapDisabledByTimeout
      || type == .tapDisabledByUserInput
    {
      if type == .tapDisabledByUserInput, !hasUnexpectedlyDisabledTap() {
        return Unmanaged.passUnretained(event)
      }
      let reason: GestureCancellationReason =
        type == .tapDisabledByTimeout
        ? .tapDisabledByTimeout
        : .tapDisabledByUserInput
      diagnosticLogger?.record(
        level: .warning,
        category: "event_tap",
        name: "disabled",
        metadata: ["reason": Self.cancellationReasonName(reason)]
      )
      let result = session.cancel(reason)
      apply(result.commands, currentEvent: nil, proxy: proxy)
      releasePendingSecondaryTrigger(proxy: proxy)
      resetTriggerState(proxy: proxy)
      pressedButtons.removeAll()
      lifecycleLock.lock()
      shortcutCaptureState.releaseSuppressedKeys()
      triggerButtonCaptureState.releaseSuppressedButton()
      lifecycleLock.unlock()
      if let eventTap, !CGEvent.tapIsEnabled(tap: eventTap) {
        CGEvent.tapEnable(tap: eventTap, enable: true)
      }
      syncDynamicTaps(force: true)
      return Unmanaged.passUnretained(event)
    }

    if handleTriggerButtonRecordingEvent(type: type, event: event) {
      return nil
    }

    guard
      let triggerEvent = triggerEvent(type: type, event: event)
    else {
      return Unmanaged.passUnretained(event)
    }
    return processTriggerEvent(
      phase: triggerEvent.phase,
      triggerButton: triggerEvent.button,
      event: event,
      proxy: proxy
    )
  }

  private func processTriggerEvent(
    phase: TriggerEventPhase,
    triggerButton: GestureTriggerButton,
    event: CGEvent,
    proxy: CGEventTapProxy?
  ) -> Unmanaged<CGEvent>? {
    if phase == .down {
      if triggerButton == .left || triggerButton == .trackpad {
        pressedButtons.remove(triggerButton == .left ? .trackpad : .left)
      }
      pressedButtons.insert(triggerButton)
    }
    defer {
      if phase == .up {
        pressedButtons.remove(triggerButton)
      }
    }
    let inputDevice: GestureInputDevice =
      triggerButton == .trackpad
      ? .trackpad
      : .mouse(identifier: nil)
    let shouldResolveWindowUnderPointer =
      phase == .down
      && triggerButton.keyboardKeyCode == nil
      && triggerButton != .trackpad
    var cachedBundleID: String??
    let resolveBundleID: () -> String? = {
      if let cachedBundleID {
        return cachedBundleID
      }
      let resolved = self.frontmostAppProvider.currentBundleID(
        at: shouldResolveWindowUnderPointer ? event.location : nil
      )
      cachedBundleID = .some(resolved)
      return resolved
    }

    if triggerButton == inputConfiguration.secondaryTriggerButton {
      return handleSecondaryTriggerEvent(
        phase: phase,
        event: event,
        resolveBundleID: resolveBundleID,
        proxy: proxy
      )
    }

    if let directDisposition = handleDirectTriggerEvent(
      phase: phase,
      triggerButton: triggerButton,
      event: event,
      resolveBundleID: resolveBundleID,
      inputDevice: inputDevice,
      proxy: proxy
    ) {
      return directDisposition == .passThrough
        ? Unmanaged.passUnretained(event)
        : nil
    }

    if phase == .up, activeTriggerButton == triggerButton, let pendingRepeat {
      if ProcessInfo.processInfo.systemUptime <= pendingRepeat.expiresAt {
        abandonSessionForRepeatedAction()
        dispatchGestureAction(
          pendingRepeat.request, trigger: triggerButton, bundleID: pendingRepeat.bundleID,
          secondary: pendingRepeat.usesSecondaryTrigger)
        return nil
      }
      clearRepeat()
    }

    if phase == .dragged, repeatState != nil {
      clearRepeat()
    }

    if phase == .up {
      if suppressedMouseUpButtons.remove(triggerButton) != nil {
        return nil
      }
    }

    if phase == .down {
      if activeTriggerButton == triggerButton {
        return nil
      }
      if activeTriggerButton != nil {
        return Unmanaged.passUnretained(event)
      }
      guard
        isEnabled,
        mappingSnapshot.hasAnyCandidateMapping(
          for: triggerButton,
          default: inputConfiguration.triggerButton
        )
      else {
        if repeatState != nil { clearRepeat() }
        return Unmanaged.passUnretained(event)
      }
    }

    if phase != .down,
      activeTriggerButton != triggerButton
    {
      return Unmanaged.passUnretained(event)
    }

    let sourceUserData = event.getIntegerValueField(
      .eventSourceUserData
    )
    let point = GesturePoint(
      x: Float(event.location.x),
      y: Float(event.location.y)
    )
    let timestamp = TimeInterval(event.timestamp) / 1_000_000_000

    let result: GestureSessionResult

    switch phase {
    case .down:
      let bundleID = resolveBundleID()
      let matchContext = makeMatchContext(
        event: event,
        inputDevice: inputDevice,
        variant: .draw
      )
      result = session.mouseDown(
        at: point,
        timestamp: timestamp,
        frontmostBundleID: bundleID,
        shouldTrack: isEnabled
          && !isExcluded(
            bundleID: bundleID,
            triggerButton: triggerButton
          )
          && mappingSnapshot.hasApplicableMapping(
            for: bundleID,
            triggerButton: triggerButton,
            default: inputConfiguration.triggerButton,
            inputDevice: inputDevice,
            context: matchContext
          ),
        triggerButton: triggerButton,
        sourceUserData: sourceUserData
      )
      if result.disposition == .suppress {
        guard let copy = event.copy() else {
          let failure = session.cancel(.configurationInvalid, at: point)
          apply(failure.commands, currentEvent: nil, proxy: proxy)
          return Unmanaged.passUnretained(event)
        }
        pendingMouseDown = copy
        activeTriggerButton = triggerButton
        activeMatchContext = matchContext
        if let state = repeatState {
          if ProcessInfo.processInfo.systemUptime <= state.expiresAt,
            state.triggerButton == triggerButton, state.bundleID == bundleID,
            let mapping = mappingSnapshot.mappings.first(where: { $0.id == state.request.mappingID }
            ),
            mapping.isEnabled, mapping.contextCondition.matches(matchContext),
            mapping.requiredChordButtons.allSatisfy(matchContext.heldButtons.contains)
          {
            if state.usesSecondaryTrigger == secondaryTriggerIsDown {
              pendingRepeat = state
            } else if !state.usesSecondaryTrigger {
              clearRepeat()
            }
          } else {
            clearRepeat()
          }
        }
        if secondaryTriggerIsDown {
          activeSessionUsesSecondaryTrigger = true
          pendingSecondaryMouseDown = nil
          secondaryTriggerIsPassingThrough = false
          if let secondaryButton =
            inputConfiguration.secondaryTriggerButton
          {
            suppressedMouseUpButtons.insert(secondaryButton)
          }
        }
        beginSessionSignpost()
      } else if repeatState != nil {
        clearRepeat()
      }
    case .dragged:
      result = session.mouseDragged(
        to: point,
        timestamp: timestamp,
        sourceUserData: sourceUserData
      )
    case .up:
      result = session.mouseUp(
        at: point,
        timestamp: timestamp,
        sourceUserData: sourceUserData
      )
    }

    apply(result.commands, currentEvent: event, proxy: proxy)
    if phase == .dragged, triggerButton.keyboardKeyCode != nil {
      return Unmanaged.passUnretained(event)
    }
    return result.disposition == .passThrough
      ? Unmanaged.passUnretained(event)
      : nil
  }

  private func handleDirectTriggerEvent(
    phase: TriggerEventPhase,
    triggerButton: GestureTriggerButton,
    event: CGEvent,
    resolveBundleID: () -> String?,
    inputDevice: GestureInputDevice,
    proxy: CGEventTapProxy?
  ) -> GestureEventDisposition? {
    guard triggerButton.supportsDirectActions else { return nil }
    if let pendingDirectInteraction,
      pendingDirectInteraction.triggerButton != triggerButton
    {
      return .passThrough
    }
    let timestamp = TimeInterval(event.timestamp) / 1_000_000_000
    switch phase {
    case .down:
      guard pendingDirectInteraction == nil else { return .suppress }
      guard
        activeTriggerButton == nil,
        isEnabled,
        mappingSnapshot.hasAnyDirectAction(
          for: triggerButton,
          default: inputConfiguration.triggerButton
        )
      else { return nil }
      let bundleID = resolveBundleID()
      let previousClick = lastClick
      lastClick = (triggerButton, bundleID, event.timestamp)
      guard !isExcluded(bundleID: bundleID, triggerButton: triggerButton) else {
        return nil
      }
      let clickCount = event.getIntegerValueField(
        .mouseEventClickState
      )
      if clickCount >= 2, let previousClick,
        previousClick.button == triggerButton, previousClick.bundleID == bundleID,
        event.timestamp >= previousClick.timestamp
      {
        let interval = TimeInterval(event.timestamp - previousClick.timestamp) / 1_000_000_000
        let context = makeMatchContext(
          event: event,
          inputDevice: inputDevice,
          variant: .doubleClick(maximumInterval: interval)
        )
        if let request = mappingSnapshot.directActionRequest(
          for: bundleID,
          triggerButton: triggerButton,
          default: inputConfiguration.triggerButton,
          context: context
        ), let mouseDown = event.copy() {
          pendingDirectInteraction = DirectInteraction(
            triggerButton: triggerButton,
            bundleID: bundleID, startedAt: timestamp,
            mouseDown: mouseDown,
            startLocation: GesturePoint(
              x: Float(event.location.x),
              y: Float(event.location.y)
            ),
            consumed: true
          )
          activeTriggerButton = triggerButton
          dispatchAction(request)
          return .suppress
        }
      }

      let longPressContext = makeMatchContext(
        event: event,
        inputDevice: inputDevice,
        variant: .longPress(minimumDuration: .greatestFiniteMagnitude)
      )
      let scrollContext = makeMatchContext(
        event: event,
        inputDevice: inputDevice,
        variant: .scrollWheel(direction: .either)
      )
      let hasDeferredDirectAction =
        mappingSnapshot.hasDirectAction(
          for: bundleID,
          triggerButton: triggerButton,
          default: inputConfiguration.triggerButton,
          context: longPressContext
        )
        || mappingSnapshot.hasDirectAction(
          for: bundleID,
          triggerButton: triggerButton,
          default: inputConfiguration.triggerButton,
          context: scrollContext
        )
      guard hasDeferredDirectAction, let mouseDown = event.copy() else {
        return nil
      }
      pendingDirectInteraction = DirectInteraction(
        triggerButton: triggerButton,
        bundleID: bundleID, startedAt: timestamp,
        mouseDown: mouseDown,
        startLocation: GesturePoint(
          x: Float(event.location.x),
          y: Float(event.location.y)
        ),
        consumed: false
      )
      activeTriggerButton = triggerButton
      return .suppress

    case .dragged:
      guard let interaction = pendingDirectInteraction else { return nil }
      let point = GesturePoint(x: Float(event.location.x), y: Float(event.location.y))
      guard !interaction.consumed,
        point.distance(to: interaction.startLocation) >= session.configuration.activationDistance
      else { return .suppress }
      pendingDirectInteraction = nil
      activeTriggerButton = nil
      let down = interaction.mouseDown
      let drawContext = makeMatchContext(event: down, inputDevice: inputDevice, variant: .draw)
      if isEnabled, !isExcluded(bundleID: interaction.bundleID, triggerButton: triggerButton),
        mappingSnapshot.hasApplicableMapping(
          for: interaction.bundleID, triggerButton: triggerButton,
          default: inputConfiguration.triggerButton, inputDevice: inputDevice, context: drawContext)
      {
        _ = session.mouseDown(
          at: interaction.startLocation, timestamp: interaction.startedAt,
          frontmostBundleID: interaction.bundleID, shouldTrack: true, triggerButton: triggerButton)
        pendingMouseDown = down
        activeTriggerButton = triggerButton
        activeMatchContext = drawContext
        beginSessionSignpost()
        return nil
      }
      postSyntheticEvent(down, proxy: proxy)
      return .passThrough

    case .up:
      guard let interaction = pendingDirectInteraction else {
        return nil
      }
      pendingDirectInteraction = nil
      activeTriggerButton = nil
      guard !interaction.consumed else { return .suppress }
      guard
        isEnabled,
        !isExcluded(bundleID: interaction.bundleID, triggerButton: triggerButton)
      else {
        replayDirectClick(interaction, mouseUpEvent: event, proxy: proxy)
        return .suppress
      }
      let bundleID = interaction.bundleID
      let duration = max(0, timestamp - interaction.startedAt)
      let context = makeMatchContext(
        event: event,
        inputDevice: inputDevice,
        variant: .longPress(minimumDuration: duration)
      )
      if let request = mappingSnapshot.directActionRequest(
        for: bundleID,
        triggerButton: triggerButton,
        default: inputConfiguration.triggerButton,
        context: context
      ) {
        dispatchAction(request)
        return .suppress
      }
      replayDirectClick(interaction, mouseUpEvent: event, proxy: proxy)
      return .suppress
    }
  }

  private func handleScrollWheel(
    _ event: CGEvent
  ) -> Unmanaged<CGEvent>? {
    let sourceUserData = event.getIntegerValueField(
      .eventSourceUserData
    )
    guard !EventSourceMarker.isSynthetic(sourceUserData),
      isEnabled,
      var interaction = pendingDirectInteraction
    else {
      return Unmanaged.passUnretained(event)
    }
    let delta = event.getDoubleValueField(
      .scrollWheelEventDeltaAxis1
    )
    guard delta != 0 else {
      return Unmanaged.passUnretained(event)
    }
    guard
      mappingSnapshot.hasAnyScrollWheelDirectAction(
        for: interaction.triggerButton,
        default: inputConfiguration.triggerButton
      )
    else {
      return Unmanaged.passUnretained(event)
    }
    let inputDevice: GestureInputDevice = .mouse(identifier: nil)
    let direction: GestureScrollDirection = delta > 0 ? .up : .down
    let bundleID = frontmostAppProvider.currentBundleID(at: event.location)
    guard !isExcluded(bundleID: bundleID, triggerButton: interaction.triggerButton),
      !isExcluded(bundleID: interaction.bundleID, triggerButton: interaction.triggerButton)
    else { return Unmanaged.passUnretained(event) }
    let context = makeMatchContext(
      event: event,
      inputDevice: inputDevice,
      variant: .scrollWheel(direction: direction)
    )
    guard
      let request = mappingSnapshot.directActionRequest(
        for: bundleID,
        triggerButton: interaction.triggerButton,
        default: inputConfiguration.triggerButton,
        context: context
      )
    else {
      return Unmanaged.passUnretained(event)
    }
    interaction.consumed = true
    pendingDirectInteraction = interaction
    dispatchAction(request)
    return nil
  }

  private func makeMatchContext(
    event: CGEvent,
    inputDevice: GestureInputDevice,
    variant: GestureInputVariant
  ) -> GestureMatchContext {
    let connectedDeviceIdentifiers = cachedConnectedDeviceIdentifiers()
    return GestureMatchContext(
      inputDevice: inputDevice,
      modifierFlags: event.flags.rawValue,
      displayID: Self.displayID(at: event.location),
      connectedDeviceIdentifiers: connectedDeviceIdentifiers,
      heldButtons: pressedButtons,
      inputVariant: variant
    )
  }

  private func cachedConnectedDeviceIdentifiers() -> [String] {
    let now = ProcessInfo.processInfo.systemUptime
    connectedDeviceLock.lock()
    let identifiers = connectedDeviceCache
    let shouldRefresh = now - connectedDeviceCacheUpdatedAt >= 2
    if shouldRefresh {
      connectedDeviceCacheUpdatedAt = now
    }
    connectedDeviceLock.unlock()
    if shouldRefresh {
      Task.detached(priority: .utility) { [weak self] in
        self?.storeConnectedDeviceCache(
          Self.connectedInputDeviceIdentifiers(),
          updatedAt: ProcessInfo.processInfo.systemUptime
        )
      }
    }
    return identifiers
  }

  private func storeConnectedDeviceCache(
    _ identifiers: [String],
    updatedAt: TimeInterval
  ) {
    connectedDeviceLock.lock()
    connectedDeviceCache = identifiers
    connectedDeviceCacheUpdatedAt = updatedAt
    connectedDeviceLock.unlock()
  }

  private static func displayID(at point: CGPoint) -> UInt32? {
    var displayID: CGDirectDisplayID = 0
    var count: UInt32 = 0
    guard
      CGGetDisplaysWithPoint(point, 1, &displayID, &count) == .success,
      count == 1
    else {
      return nil
    }
    return displayID
  }

  private func replayDirectClick(
    _ interaction: DirectInteraction,
    mouseUpEvent: CGEvent,
    proxy: CGEventTapProxy?
  ) {
    guard let replayDown = interaction.mouseDown.copy(),
      let replayUp = mouseUpEvent.copy()
    else {
      return
    }
    for replayEvent in [replayDown, replayUp] {
      postSyntheticEvent(replayEvent, proxy: proxy)
    }
  }

  private func postSyntheticEvent(
    _ event: CGEvent,
    proxy: CGEventTapProxy?
  ) {
    EventSourceMarker.markSynthetic(event)
    if let proxy {
      event.tapPostEvent(proxy)
    } else if eventTap != nil {
      event.post(tap: .cgSessionEventTap)
    }
  }

  private func handleShortcutEvent(
    type: CGEventType,
    event: CGEvent,
    proxy: CGEventTapProxy?
  ) -> Unmanaged<CGEvent>? {
    let sourceUserData = event.getIntegerValueField(
      .eventSourceUserData
    )
    guard !EventSourceMarker.isSynthetic(sourceUserData) else {
      return Unmanaged.passUnretained(event)
    }

    if handleTriggerButtonRecordingEvent(type: type, event: event) {
      return nil
    }

    let keyCode = UInt16(
      event.getIntegerValueField(.keyboardEventKeycode)
    )
    if handleEscape(
      type: type,
      keyCode: keyCode
    ) {
      return nil
    }

    let result: ShortcutCaptureResult
    var handler: ShortcutRecordingHandler?
    var toggleHandler: GlobalToggleHandler?
    var didSuppressGlobalToggle = false

    lifecycleLock.lock()
    switch type {
    case .keyDown:
      result = shortcutCaptureState.handleKeyDown(
        keyCode: keyCode,
        modifiers: event.flags.rawValue
      )
      if case .captured = result {
        handler = shortcutRecording?.handler
        shortcutRecording = nil
      }
    case .keyUp:
      result = shortcutCaptureState.handleKeyUp(keyCode: keyCode)
    default:
      result = .passThrough
    }
    if result == .passThrough {
      switch type {
      case .keyDown:
        let modifiers =
          ShortcutRecordingSession.normalizedModifiers(
            event.flags.rawValue
          )
        if keyCode == globalToggleShortcut.keyCode,
          modifiers == globalToggleShortcut.modifiers
        {
          isSuppressingGlobalToggle = true
          toggleHandler = globalToggleHandler
          didSuppressGlobalToggle = true
        }
      case .keyUp:
        if isSuppressingGlobalToggle,
          keyCode == globalToggleShortcut.keyCode
        {
          isSuppressingGlobalToggle = false
          didSuppressGlobalToggle = true
        }
      default:
        break
      }
    }
    lifecycleLock.unlock()

    if case .captured(let keyCode, let modifiers) = result {
      handler?(keyCode, modifiers)
    }
    toggleHandler?()
    if didSuppressGlobalToggle {
      return nil
    }
    guard result == .passThrough else {
      return nil
    }
    if let triggerEvent = keyboardTriggerEvent(
      type: type,
      keyCode: keyCode
    ) {
      return processTriggerEvent(
        phase: triggerEvent.phase,
        triggerButton: triggerEvent.button,
        event: event,
        proxy: proxy
      )
    }
    return Unmanaged.passUnretained(event)
  }

  private func handleEscape(
    type: CGEventType,
    keyCode: UInt16
  ) -> Bool {
    guard keyCode == 53 else { return false }
    if type == .keyUp, isSuppressingEscape {
      isSuppressingEscape = false
      return true
    }
    guard type == .keyDown else {
      return false
    }
    lifecycleLock.lock()
    let isRecording = shortcutRecording != nil
    lifecycleLock.unlock()
    guard !isRecording else { return false }

    if session.state != .idle {
      if let activeTriggerButton {
        suppressedMouseUpButtons.insert(activeTriggerButton)
      }
      if activeSessionUsesSecondaryTrigger,
        let secondaryButton = inputConfiguration.secondaryTriggerButton
      {
        suppressedMouseUpButtons.insert(secondaryButton)
      }
      isSuppressingEscape = true
      let result = session.abandon()
      apply(result.commands, currentEvent: nil, proxy: nil)
      pendingMouseDown = nil
      activeTriggerButton = nil
      activeSessionUsesSecondaryTrigger = false
      clearRepeat()
      endSessionSignpost()
      feedbackSink.show(.cancelled)
      return true
    }
    let state = repeatState
    clearRepeat()
    if let state, ProcessInfo.processInfo.systemUptime <= state.expiresAt {
      isSuppressingEscape = true
      feedbackSink.show(.cancelled)
      return true
    }
    return false
  }

  private func handleTriggerButtonRecordingEvent(
    type: CGEventType,
    event: CGEvent
  ) -> Bool {
    guard
      !EventSourceMarker.isSynthetic(
        event.getIntegerValueField(.eventSourceUserData)
      )
    else {
      return false
    }
    let result: TriggerButtonCaptureResult
    var handler: TriggerButtonRecordingHandler?

    lifecycleLock.lock()
    switch type {
    case .leftMouseDown, .rightMouseDown, .otherMouseDown:
      result = triggerButtonCaptureState.handleMouseDown(
        buttonNumber: event.getIntegerValueField(
          .mouseEventButtonNumber
        )
      )
      if case .captured = result {
        handler = triggerButtonRecording?.handler
        triggerButtonRecording = nil
      }
    case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
      result = triggerButtonCaptureState.handleMouseDragged(
        buttonNumber: event.getIntegerValueField(
          .mouseEventButtonNumber
        )
      )
    case .leftMouseUp, .rightMouseUp, .otherMouseUp:
      result = triggerButtonCaptureState.handleMouseUp(
        buttonNumber: event.getIntegerValueField(
          .mouseEventButtonNumber
        )
      )
    case .keyDown:
      result = triggerButtonCaptureState.handleKeyDown(
        keyCode: UInt16(
          event.getIntegerValueField(.keyboardEventKeycode)
        )
      )
      if case .captured = result {
        handler = triggerButtonRecording?.handler
        triggerButtonRecording = nil
      }
    case .keyUp:
      result = triggerButtonCaptureState.handleKeyUp(
        keyCode: UInt16(
          event.getIntegerValueField(.keyboardEventKeycode)
        )
      )
    default:
      result = .passThrough
    }
    lifecycleLock.unlock()

    if case .captured(let triggerButton) = result {
      handler?(triggerButton)
    }
    return result != .passThrough
  }

  private func apply(
    _ commands: [GestureSessionCommand],
    currentEvent: CGEvent?,
    proxy: CGEventTapProxy?
  ) {
    if commands.contains(where: {
      if case .didFailOpen = $0 {
        return true
      }
      return false
    }), let activeTriggerButton {
      suppressedMouseUpButtons.insert(activeTriggerButton)
    }
    for command in commands {
      switch command {
      case .showOverlay(let point):
        if let trigger = activeTriggerButton {
          let context = GesturePreviewContext(
            mappings: mappingSnapshot.mappings(
              for: trigger, default: inputConfiguration.triggerButton),
            bundleID: session.trackedApplicationBundleID,
            matchContext: activeMatchContext ?? GestureMatchContext(),
            useSecondaryAction: activeSessionUsesSecondaryTrigger,
            configuration: recognizer.configuration
          )
          activePreviewContext = context
          overlaySink.preparePreview(context)
        }
        overlaySink.show(at: point)
      case .appendOverlayPoint(let point):
        if var context = activePreviewContext {
          let updatedMatchContext = activeMatchContext ?? context.matchContext
          if context.matchContext != updatedMatchContext
            || context.useSecondaryAction != activeSessionUsesSecondaryTrigger
          {
            context.matchContext = updatedMatchContext
            context.useSecondaryAction = activeSessionUsesSecondaryTrigger
            activePreviewContext = context
            overlaySink.preparePreview(context)
          }
        }
        overlaySink.append(point)
      case .hideOverlay:
        activePreviewContext = nil
        overlaySink.hide()
      case .replayPendingClick(let location):
        replayClick(
          mouseUpLocation: location,
          currentEvent: currentEvent,
          proxy: proxy
        )
        activeTriggerButton = nil
        activeMatchContext = nil
        activeSessionUsesSecondaryTrigger = false
        endSessionSignpost()
      case .recognize(let candidate):
        let recognizedCandidate =
          candidate
          .usingMatchContext(
            activeMatchContext ?? candidate.matchContext
          )
          .usingSecondaryTrigger(activeSessionUsesSecondaryTrigger)
        pendingMouseDown = nil
        activeTriggerButton = nil
        activeMatchContext = nil
        activeSessionUsesSecondaryTrigger = false
        endSessionSignpost()
        enqueueRecognition(recognizedCandidate)
      case .didFailOpen(let reason):
        diagnosticLogger?.record(
          level: .warning,
          category: "gesture",
          name: "cancelled",
          traceID: UUID(),
          metadata: ["reason": Self.cancellationReasonName(reason)]
        )
        feedbackSink.show(.cancelled)
        activeTriggerButton = nil
        activeMatchContext = nil
        activeSessionUsesSecondaryTrigger = false
        endSessionSignpost()
      }
    }
  }

  private func replayClick(
    mouseUpLocation: GesturePoint,
    currentEvent: CGEvent?,
    proxy: CGEventTapProxy?
  ) {
    guard let mouseDown = pendingMouseDown else { return }
    pendingMouseDown = nil

    let triggerButton =
      activeTriggerButton ?? inputConfiguration.triggerButton
    let triggerUp: CGEvent?
    if let keyboardKeyCode = triggerButton.keyboardKeyCode {
      if let currentEvent, currentEvent.type == .keyUp {
        triggerUp = currentEvent.copy()
      } else {
        triggerUp = CGEvent(
          keyboardEventSource: nil,
          virtualKey: CGKeyCode(keyboardKeyCode),
          keyDown: false
        )
      }
    } else if let currentEvent,
      triggerEvent(
        type: currentEvent.type,
        event: currentEvent
      )?.phase == .up
    {
      triggerUp = currentEvent.copy()
    } else {
      triggerUp = CGEvent(
        mouseEventSource: nil,
        mouseType: triggerButton.mouseUpEventType,
        mouseCursorPosition: CGPoint(
          x: CGFloat(mouseUpLocation.x),
          y: CGFloat(mouseUpLocation.y)
        ),
        mouseButton:
          CGMouseButton(
            rawValue: triggerButton.buttonNumber
          ) ?? .right
      )
    }

    guard let replayDown = mouseDown.copy(),
      let replayUp = triggerUp
    else {
      return
    }
    for replayEvent in [replayDown, replayUp] {
      postSyntheticEvent(replayEvent, proxy: proxy)
    }
  }

  private func enqueueRecognition(_ candidate: GestureCandidate) {
    guard let runLoop else { return }
    let snapshot = mappingSnapshot
    let generation = configurationGeneration
    CFRunLoopPerformBlock(
      runLoop,
      CFRunLoopMode.defaultMode!.rawValue as CFTypeRef
    ) { [self] in
      guard isEnabled, generation == configurationGeneration else { return }
      clearRepeat()
      let traceID = UUID()
      diagnosticLogger?.record(
        category: "gesture",
        name: "completed",
        traceID: traceID,
        metadata: [
          "duration_ms": String(
            format: "%.0f",
            candidate.duration * 1_000
          ),
          "input_device": Self.inputDeviceName(candidate.inputDevice),
          "point_count": String(candidate.points.count),
          "secondary_action": String(candidate.usesSecondaryTrigger),
          "trigger": Self.triggerName(candidate.triggerButton),
        ]
      )
      let signpostID = OSSignpostID(log: Self.performanceLog)
      os_signpost(
        .begin,
        log: Self.performanceLog,
        name: "GestureProcessing",
        signpostID: signpostID
      )
      defer {
        os_signpost(
          .end,
          log: Self.performanceLog,
          name: "GestureProcessing",
          signpostID: signpostID
        )
      }

      let normalizationID = OSSignpostID(log: Self.performanceLog)
      os_signpost(
        .begin,
        log: Self.performanceLog,
        name: "Normalization",
        signpostID: normalizationID
      )
      let gesture = try? normalizer.normalize(candidate.points)
      os_signpost(
        .end,
        log: Self.performanceLog,
        name: "Normalization",
        signpostID: normalizationID
      )
      guard let gesture else {
        diagnosticLogger?.record(
          level: .warning,
          category: "recognition",
          name: "normalization_failed",
          traceID: traceID
        )
        showRecognitionDiagnostic(candidate, snapshot: snapshot)
        return
      }

      let recognitionID = OSSignpostID(log: Self.performanceLog)
      os_signpost(
        .begin,
        log: Self.performanceLog,
        name: "Recognition",
        signpostID: recognitionID
      )
      let decision = recognizer.recognize(
        gesture,
        mappings: snapshot.mappings(
          for: candidate.triggerButton,
          default: inputConfiguration.triggerButton
        ),
        frontmostBundleID: candidate.frontmostBundleID,
        inputDevice: candidate.inputDevice,
        matchContext: candidate.matchContext,
        useSecondaryAction: candidate.usesSecondaryTrigger
      )
      os_signpost(
        .end,
        log: Self.performanceLog,
        name: "Recognition",
        signpostID: recognitionID
      )
      switch decision {
      case .noMatch:
        diagnosticLogger?.record(
          category: "recognition",
          name: "no_match",
          traceID: traceID
        )
        showRecognitionDiagnostic(candidate, snapshot: snapshot)
        return
      case .ambiguous(let bestDistance, let secondDistance):
        diagnosticLogger?.record(
          level: .warning,
          category: "recognition",
          name: "ambiguous",
          traceID: traceID,
          metadata: [
            "best_distance": String(format: "%.4f", bestDistance),
            "second_distance": String(
              format: "%.4f",
              secondDistance
            ),
          ]
        )
        showRecognitionDiagnostic(candidate, snapshot: snapshot)
        return
      case .matched:
        break
      }
      guard case .matched(let match) = decision else { return }
      diagnosticLogger?.record(
        category: "recognition",
        name: "matched",
        traceID: traceID,
        metadata: [
          "action_kind": Self.actionKind(match.action),
          "distance": String(format: "%.4f", match.distance),
          "mapping_id": match.mappingID.uuidString,
        ]
      )
      guard match.action.performsAction else {
        diagnosticLogger?.record(
          category: "action",
          name: "skipped",
          traceID: traceID,
          metadata: ["reason": "no_action"]
        )
        return
      }
      let request = ActionRequest(
        mappingID: match.request.mappingID,
        mappingName: match.request.mappingName,
        action: match.request.action,
        repeatModeEnabled: match.request.repeatModeEnabled,
        diagnosticTraceID: traceID
      )
      let actionID = OSSignpostID(log: Self.performanceLog)
      os_signpost(
        .begin,
        log: Self.performanceLog,
        name: "ActionDispatch",
        signpostID: actionID
      )
      dispatchGestureAction(
        request, trigger: candidate.triggerButton,
        bundleID: candidate.frontmostBundleID, secondary: candidate.usesSecondaryTrigger)
      os_signpost(
        .end,
        log: Self.performanceLog,
        name: "ActionDispatch",
        signpostID: actionID
      )
    }
    CFRunLoopWakeUp(runLoop)
  }

  private func showRecognitionDiagnostic(
    _ candidate: GestureCandidate, snapshot: CompiledMappingSnapshot
  ) {
    feedbackSink.show(
      .diagnostic(
        GestureAssistance.diagnose(
          candidate.points, snapshot: snapshot, bundleID: candidate.frontmostBundleID,
          trigger: candidate.triggerButton, defaultTrigger: inputConfiguration.triggerButton,
          context: candidate.matchContext, recognizer: recognizer,
          useSecondaryAction: candidate.usesSecondaryTrigger
        )))
  }

  private func abandonSessionForRepeatedAction() {
    if activeSessionUsesSecondaryTrigger,
      let secondaryButton = inputConfiguration.secondaryTriggerButton
    {
      suppressedMouseUpButtons.insert(secondaryButton)
    }
    let result = session.abandon()
    apply(result.commands, currentEvent: nil, proxy: nil)
    pendingMouseDown = nil
    activeMatchContext = nil
    activeTriggerButton = nil
    activeSessionUsesSecondaryTrigger = false
    endSessionSignpost()
  }

  private func handleSecondaryTriggerEvent(
    phase: TriggerEventPhase,
    event: CGEvent,
    resolveBundleID: () -> String?,
    proxy: CGEventTapProxy?
  ) -> Unmanaged<CGEvent>? {
    let sourceUserData = event.getIntegerValueField(
      .eventSourceUserData
    )
    guard !EventSourceMarker.isSynthetic(sourceUserData) else {
      return Unmanaged.passUnretained(event)
    }

    switch phase {
    case .down:
      if secondaryTriggerIsDown {
        return nil
      }
      secondaryTriggerIsDown = true
      if activeTriggerButton != nil {
        activeSessionUsesSecondaryTrigger = true
        if let state = repeatState,
          state.usesSecondaryTrigger,
          state.triggerButton == activeTriggerButton,
          ProcessInfo.processInfo.systemUptime <= state.expiresAt,
          state.bundleID == resolveBundleID()
        {
          pendingRepeat = state
        } else {
          clearRepeat()
        }
        if let secondaryButton =
          inputConfiguration.secondaryTriggerButton
        {
          suppressedMouseUpButtons.insert(secondaryButton)
        }
        return nil
      }
      guard
        isEnabled,
        mappingSnapshot.hasAnySecondaryGestureCandidate
      else {
        secondaryTriggerIsDown = false
        return Unmanaged.passUnretained(event)
      }
      let bundleID = resolveBundleID()
      guard
        !isExcluded(
          bundleID: bundleID,
          triggerButton:
            inputConfiguration.secondaryTriggerButton ?? .right
        ),
        mappingSnapshot.hasApplicableSecondaryGesture(
          for: bundleID
        ),
        let copy = event.copy()
      else {
        secondaryTriggerIsDown = false
        return Unmanaged.passUnretained(event)
      }
      pendingSecondaryMouseDown = copy
      secondaryTriggerIsPassingThrough = false
      return nil
    case .dragged:
      if activeTriggerButton != nil,
        activeSessionUsesSecondaryTrigger
      {
        let point = GesturePoint(
          x: Float(event.location.x),
          y: Float(event.location.y)
        )
        let timestamp =
          TimeInterval(event.timestamp) / 1_000_000_000
        let result = session.mouseDragged(
          to: point,
          timestamp: timestamp,
          sourceUserData: sourceUserData
        )
        apply(result.commands, currentEvent: event, proxy: proxy)
        return result.disposition == .passThrough
          ? Unmanaged.passUnretained(event)
          : nil
      }
      if pendingSecondaryMouseDown != nil {
        replayPendingSecondaryMouseDown(proxy: proxy)
        secondaryTriggerIsPassingThrough = true
      }
      return Unmanaged.passUnretained(event)
    case .up:
      secondaryTriggerIsDown = false
      if secondaryTriggerIsPassingThrough {
        secondaryTriggerIsPassingThrough = false
        return Unmanaged.passUnretained(event)
      }
      if let secondaryButton =
        inputConfiguration.secondaryTriggerButton,
        suppressedMouseUpButtons.remove(secondaryButton) != nil
      {
        pendingSecondaryMouseDown = nil
        return nil
      }
      if pendingSecondaryMouseDown != nil {
        replaySecondaryClick(mouseUpEvent: event, proxy: proxy)
        return nil
      }
      if activeSessionUsesSecondaryTrigger {
        return nil
      }
      return Unmanaged.passUnretained(event)
    }
  }

  private func replayPendingSecondaryMouseDown(
    proxy: CGEventTapProxy?
  ) {
    guard let mouseDown = pendingSecondaryMouseDown else { return }
    pendingSecondaryMouseDown = nil
    guard let replayDown = mouseDown.copy() else { return }
    postSyntheticEvent(replayDown, proxy: proxy)
  }

  private func replaySecondaryClick(
    mouseUpEvent: CGEvent,
    proxy: CGEventTapProxy?
  ) {
    guard let mouseDown = pendingSecondaryMouseDown else { return }
    pendingSecondaryMouseDown = nil
    guard
      let replayDown = mouseDown.copy(),
      let replayUp = mouseUpEvent.copy()
    else {
      return
    }
    for replayEvent in [replayDown, replayUp] {
      postSyntheticEvent(replayEvent, proxy: proxy)
    }
  }

  private func releasePendingSecondaryTrigger(
    proxy: CGEventTapProxy?
  ) {
    if pendingSecondaryMouseDown != nil {
      replayPendingSecondaryMouseDown(proxy: proxy)
    }
    secondaryTriggerIsDown = false
    secondaryTriggerIsPassingThrough = false
    activeSessionUsesSecondaryTrigger = false
  }

  private func resetTriggerState(
    proxy: CGEventTapProxy?
  ) {
    configurationGeneration &+= 1
    lastClick = nil
    clearRepeat()
    guard let interaction = pendingDirectInteraction else { return }
    pendingDirectInteraction = nil
    activeTriggerButton = nil
    activeMatchContext = nil
    if !interaction.consumed,
      let mouseUp = CGEvent(
        mouseEventSource: nil,
        mouseType: interaction.triggerButton.mouseUpEventType,
        mouseCursorPosition: CGPoint(
          x: CGFloat(interaction.startLocation.x),
          y: CGFloat(interaction.startLocation.y)
        ),
        mouseButton:
          CGMouseButton(
            rawValue: interaction.triggerButton.buttonNumber
          ) ?? .right
      )
    {
      replayDirectClick(interaction, mouseUpEvent: mouseUp, proxy: proxy)
    }
  }

  private func clearRepeat() {
    repeatGeneration &+= 1
    repeatState = nil
    pendingRepeat = nil
  }

  private func dispatchGestureAction(
    _ request: ActionRequest, trigger: GestureTriggerButton, bundleID: String?, secondary: Bool
  ) {
    clearRepeat()
    guard request.repeatModeEnabled else {
      dispatchAction(request)
      return
    }
    let generation = repeatGeneration
    Task { [weak self, actionDispatcher] in
      guard await actionDispatcher.submit(request) == .succeeded, let self,
        let loop = lifecycleLock.withLock({ self.runLoop })
      else { return }
      let expiresAt = ProcessInfo.processInfo.systemUptime + 2
      // All repeat state belongs to the event tap thread. An older completion
      // must not restore a mapping after cancellation or a settings change.
      CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode!.rawValue) { [weak self] in
        guard let self, isEnabled, generation == repeatGeneration else { return }
        repeatState = RepeatState(
          request: request, triggerButton: trigger, bundleID: bundleID,
          usesSecondaryTrigger: secondary, expiresAt: expiresAt)
      }
      CFRunLoopWakeUp(loop)
    }
  }

  private func dispatchAction(_ request: ActionRequest) {
    Task { [actionDispatcher] in
      await actionDispatcher.submit(request)
    }
  }

  private func beginSessionSignpost() {
    guard activeSessionSignpostID == nil else { return }
    let signpostID = OSSignpostID(log: Self.performanceLog)
    activeSessionSignpostID = signpostID
    os_signpost(
      .begin,
      log: Self.performanceLog,
      name: "GestureSession",
      signpostID: signpostID
    )
  }

  private func endSessionSignpost() {
    guard let signpostID = activeSessionSignpostID else { return }
    activeSessionSignpostID = nil
    os_signpost(
      .end,
      log: Self.performanceLog,
      name: "GestureSession",
      signpostID: signpostID
    )
  }

  private func notifyState(_ state: EventTapManagerState) {
    diagnosticLogger?.record(
      level: state == .failedToCreateTap ? .error : .info,
      category: "event_tap",
      name: "state_changed",
      metadata: ["state": Self.eventTapStateName(state)]
    )
    lifecycleLock.lock()
    let handler = stateHandler
    lifecycleLock.unlock()
    handler?(state)
  }

  private static func eventTapStateName(
    _ state: EventTapManagerState
  ) -> String {
    switch state {
    case .stopped:
      "stopped"
    case .starting:
      "starting"
    case .running:
      "running"
    case .failedToCreateTap:
      "failed_to_create"
    }
  }

  private static func cancellationReasonName(
    _ reason: GestureCancellationReason
  ) -> String {
    switch reason {
    case .disabled:
      "disabled"
    case .tapDisabledByTimeout:
      "tap_disabled_by_timeout"
    case .tapDisabledByUserInput:
      "tap_disabled_by_user_input"
    case .permissionLost:
      "permission_lost"
    case .configurationInvalid:
      "configuration_invalid"
    case .applicationTerminating:
      "application_terminating"
    case .sessionInconsistent:
      "session_inconsistent"
    case .durationExceeded:
      "duration_exceeded"
    case .userCancelled:
      "user_cancelled"
    }
  }

  private static func triggerName(
    _ trigger: GestureTriggerButton
  ) -> String {
    if trigger == .trackpad {
      return "trackpad"
    }
    if trigger.keyboardKeyCode != nil {
      return "keyboard"
    }
    switch trigger.buttonNumber {
    case 0:
      return "left_mouse"
    case 1:
      return "right_mouse"
    case 2:
      return "middle_mouse"
    default:
      return "other_mouse"
    }
  }

  private static func inputDeviceName(
    _ inputDevice: GestureInputDevice
  ) -> String {
    switch inputDevice {
    case .mouse:
      "mouse"
    case .trackpad:
      "trackpad"
    }
  }

  private static func actionKind(_ action: GestureAction) -> String {
    switch action {
    case .none:
      "none"
    case .keyboardShortcut:
      "keyboard_shortcut"
    case .openURL:
      "open_url"
    case .openPath:
      "open_path"
    case .launchApplication:
      "launch_application"
    case .system:
      "system"
    case .window:
      "window"
    case .customWindow:
      "custom_window"
    case .typeText:
      "type_text"
    case .applicationMenu:
      "application_menu"
    case .appleShortcut:
      "apple_shortcut"
    case .namedAction:
      "named_action"
    case .sequence:
      "sequence"
    case .script:
      "script"
    }
  }

  private static func actionResultMetadata(
    request: ActionRequest,
    result: ActionExecutionResult
  ) -> [String: String] {
    var metadata = [
      "action_kind": actionKind(request.action),
      "mapping_id": request.mappingID.uuidString,
    ]
    switch result {
    case .succeeded:
      metadata["result"] = "succeeded"
    case .failed(let failure):
      metadata["result"] = "failed"
      metadata["failure"] = actionFailureName(failure)
      if case .processFailed(let exitCode) = failure {
        metadata["exit_code"] = String(exitCode)
      }
    }
    return metadata
  }

  private static func actionFailureName(
    _ failure: ActionExecutionFailure
  ) -> String {
    switch failure {
    case .invalidAction:
      "invalid_action"
    case .targetNotFound:
      "target_not_found"
    case .launchFailed:
      "launch_failed"
    case .processFailed:
      "process_failed"
    case .timedOut:
      "timed_out"
    case .outputLimitExceeded:
      "output_limit_exceeded"
    case .notConfirmed:
      "not_confirmed"
    }
  }

  private func triggerEvent(
    type: CGEventType,
    event: CGEvent
  ) -> (button: GestureTriggerButton, phase: TriggerEventPhase)? {
    if type == .mouseMoved,
      let activeTriggerButton,
      activeTriggerButton.keyboardKeyCode != nil
    {
      return (activeTriggerButton, .dragged)
    }

    let number = event.getIntegerValueField(
      .mouseEventButtonNumber
    )
    guard number >= 0, UInt64(number) <= UInt64(UInt32.max) else {
      return nil
    }
    // Control/Option may change between the press and its release.
    let isTrackpadTrigger =
      number == 0
      && (type == .leftMouseDown
        ? inputConfiguration.isTrackpadGestureEnabled
          && ShortcutRecordingSession.normalizedModifiers(event.flags.rawValue)
            == inputConfiguration.trackpadModifiers
        : pressedButtons.contains(.trackpad) || activeTriggerButton == .trackpad)
    let button =
      isTrackpadTrigger
      ? GestureTriggerButton.trackpad
      : GestureTriggerButton(buttonNumber: UInt32(number))
    guard
      let phase = button.eventPhase(
        for: type,
        buttonNumber: number
      )
    else {
      return nil
    }
    return (button, phase)
  }

  private func keyboardTriggerEvent(
    type: CGEventType,
    keyCode: UInt16
  ) -> (button: GestureTriggerButton, phase: TriggerEventPhase)? {
    let button = GestureTriggerButton.keyboard(keyCode: keyCode)
    guard
      button == inputConfiguration.triggerButton
        || button == inputConfiguration.secondaryTriggerButton
        || activeTriggerButton == button || mappingSnapshot.hasExplicitTrigger(button)
    else {
      return nil
    }
    switch type {
    case .keyDown:
      return (button, .down)
    case .keyUp:
      return (button, .up)
    default:
      return nil
    }
  }

  private func isExcluded(
    bundleID: String?,
    triggerButton: GestureTriggerButton
  ) -> Bool {
    guard let bundleID else { return false }
    return exclusionRules.contains {
      $0.bundleIdentifier == bundleID
        && ($0.triggerButton == nil
          || $0.triggerButton == triggerButton)
    }
  }

  private static func eventMask(for types: [CGEventType]) -> CGEventMask {
    types.reduce(0) { mask, type in
      mask | (1 << type.rawValue)
    }
  }

  private static let keyboardEventMask = eventMask(for: [
    .keyDown,
    .keyUp,
  ])

  private static let leftMouseEventMask = eventMask(for: [
    .leftMouseDown,
    .leftMouseDragged,
    .leftMouseUp,
  ])

  private static let rightMouseEventMask = eventMask(for: [
    .rightMouseDown,
    .rightMouseDragged,
    .rightMouseUp,
  ])

  private static let otherMouseEventMask = eventMask(for: [
    .otherMouseDown,
    .otherMouseDragged,
    .otherMouseUp,
  ])

  private static let scrollWheelEventMask = eventMask(for: [
    .scrollWheel
  ])

  private static let mouseMovedEventMask = eventMask(for: [
    .mouseMoved
  ])

  func configureForTesting(
    enabled: Bool,
    snapshot: CompiledMappingSnapshot,
    inputConfiguration: GestureInputConfiguration = .default,
    exclusionRules: Set<ApplicationExclusionRule> = [],
    processRecognition: Bool = false
  ) {
    runLoop = processRecognition ? CFRunLoopGetCurrent() : nil
    isEnabled = enabled
    mappingSnapshot = snapshot
    self.inputConfiguration = inputConfiguration
    self.exclusionRules = exclusionRules
    session = GestureSession(
      configuration: .init(
        minimumTriggerDuration: inputConfiguration.triggerDuration
      )
    )
  }
}

private struct RepeatState {
  let request: ActionRequest
  let triggerButton: GestureTriggerButton
  let bundleID: String?
  let usesSecondaryTrigger: Bool
  let expiresAt: TimeInterval
}

private struct DirectInteraction {
  let triggerButton: GestureTriggerButton
  let bundleID: String?
  let startedAt: TimeInterval
  let mouseDown: CGEvent
  let startLocation: GesturePoint
  var consumed: Bool
}

enum TriggerEventPhase: Equatable {
  case down
  case dragged
  case up
}

extension GestureTriggerButton {
  fileprivate var mouseUpEventType: CGEventType {
    if self == .trackpad {
      return .leftMouseUp
    }
    return switch buttonNumber {
    case 0:
      .leftMouseUp
    case 1:
      .rightMouseUp
    default:
      .otherMouseUp
    }
  }

  func eventPhase(
    for type: CGEventType,
    buttonNumber eventButtonNumber: Int64
  ) -> TriggerEventPhase? {
    guard keyboardKeyCode == nil else {
      return nil
    }
    if self == .trackpad {
      switch type {
      case .leftMouseDown:
        return .down
      case .leftMouseDragged:
        return .dragged
      case .leftMouseUp:
        return .up
      default:
        return nil
      }
    }
    switch buttonNumber {
    case 0:
      switch type {
      case .leftMouseDown:
        return .down
      case .leftMouseDragged:
        return .dragged
      case .leftMouseUp:
        return .up
      default:
        return nil
      }
    case 1:
      switch type {
      case .rightMouseDown:
        return .down
      case .rightMouseDragged:
        return .dragged
      case .rightMouseUp:
        return .up
      default:
        return nil
      }
    default:
      guard eventButtonNumber == Int64(buttonNumber) else {
        return nil
      }
      switch type {
      case .otherMouseDown:
        return .down
      case .otherMouseDragged:
        return .dragged
      case .otherMouseUp:
        return .up
      default:
        return nil
      }
    }
  }
}

enum TriggerButtonCaptureResult: Equatable {
  case passThrough
  case suppress
  case captured(GestureTriggerButton)
}

struct TriggerButtonCaptureState {
  private(set) var isRecording = false
  private var suppressedButtonNumber: Int64?
  private var suppressedKeyCode: UInt16?

  var hasActiveMouseCapture: Bool {
    isRecording || suppressedButtonNumber != nil
  }

  mutating func begin() {
    isRecording = true
  }

  mutating func cancel() {
    isRecording = false
  }

  mutating func releaseSuppressedButton() {
    suppressedButtonNumber = nil
    suppressedKeyCode = nil
  }

  mutating func reset() {
    isRecording = false
    releaseSuppressedButton()
  }

  mutating func handleMouseDown(
    buttonNumber: Int64
  ) -> TriggerButtonCaptureResult {
    if suppressedButtonNumber == buttonNumber {
      return .suppress
    }
    guard
      isRecording,
      buttonNumber >= 0,
      UInt64(buttonNumber) <= UInt64(UInt32.max)
    else {
      return .passThrough
    }

    isRecording = false
    suppressedButtonNumber = buttonNumber
    return .captured(
      GestureTriggerButton(buttonNumber: UInt32(buttonNumber))
    )
  }

  mutating func handleMouseDragged(
    buttonNumber: Int64
  ) -> TriggerButtonCaptureResult {
    suppressedButtonNumber == buttonNumber
      ? .suppress
      : .passThrough
  }

  mutating func handleMouseUp(
    buttonNumber: Int64
  ) -> TriggerButtonCaptureResult {
    guard suppressedButtonNumber == buttonNumber else {
      return .passThrough
    }
    suppressedButtonNumber = nil
    return .suppress
  }

  mutating func handleKeyDown(
    keyCode: UInt16
  ) -> TriggerButtonCaptureResult {
    if suppressedKeyCode == keyCode {
      return .suppress
    }
    guard isRecording, keyCode != 53 else {
      return .passThrough
    }

    isRecording = false
    suppressedKeyCode = keyCode
    return .captured(.keyboard(keyCode: keyCode))
  }

  mutating func handleKeyUp(
    keyCode: UInt16
  ) -> TriggerButtonCaptureResult {
    guard suppressedKeyCode == keyCode else {
      return .passThrough
    }
    suppressedKeyCode = nil
    return .suppress
  }
}

private func eventTapCallback(
  proxy: CGEventTapProxy,
  type: CGEventType,
  event: CGEvent,
  userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
  guard let userInfo else {
    return Unmanaged.passUnretained(event)
  }
  let manager = Unmanaged<EventTapManager>
    .fromOpaque(userInfo)
    .takeUnretainedValue()
  return manager.handle(proxy: proxy, type: type, event: event)
}
