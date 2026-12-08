import CoreGraphics
import XCTest

@testable import iGestures

final class GestureSessionTests: XCTestCase {
  func testUnconfiguredSecondaryTriggerDoesNotReserveInheritedTrigger() {
    XCTAssertFalse(
      AppModel.mappingTriggerConflictsWithSecondary(
        nil,
        secondaryTriggerButton: nil
      )
    )
    XCTAssertFalse(
      AppModel.mappingTriggerConflictsWithSecondary(
        .left,
        secondaryTriggerButton: nil
      )
    )
    XCTAssertTrue(
      AppModel.mappingTriggerConflictsWithSecondary(
        .button4,
        secondaryTriggerButton: .button4
      )
    )
  }

  func testSecondaryTriggerIsOptionalAndCannotConflict() {
    XCTAssertNil(
      GestureInputConfiguration(
        triggerButton: .right,
        secondaryTriggerButton: .right
      ).secondaryTriggerButton
    )
    XCTAssertNil(
      GestureInputConfiguration(
        secondaryTriggerButton: .trackpad
      ).secondaryTriggerButton
    )
    XCTAssertEqual(
      GestureInputConfiguration(
        triggerButton: .right,
        secondaryTriggerButton: .button4
      ).secondaryTriggerButton,
      .button4
    )
  }

  func testTriggerButtonMatchesOnlyItsMouseEvents() {
    XCTAssertEqual(
      GestureTriggerButton.left.eventPhase(
        for: .leftMouseDown,
        buttonNumber: 0
      ),
      .down
    )
    XCTAssertEqual(
      GestureTriggerButton.right.eventPhase(
        for: .rightMouseDown,
        buttonNumber: 1
      ),
      .down
    )
    XCTAssertNil(
      GestureTriggerButton.right.eventPhase(
        for: .otherMouseDown,
        buttonNumber: 2
      )
    )
    XCTAssertEqual(
      GestureTriggerButton.middle.eventPhase(
        for: .otherMouseDragged,
        buttonNumber: 2
      ),
      .dragged
    )
    XCTAssertNil(
      GestureTriggerButton.middle.eventPhase(
        for: .otherMouseDragged,
        buttonNumber: 3
      )
    )
    XCTAssertEqual(
      GestureTriggerButton(buttonNumber: 7).eventPhase(
        for: .otherMouseUp,
        buttonNumber: 7
      ),
      .up
    )
  }

  func testKeyboardTriggerUsesStableEncodedIdentifier() {
    let trigger = GestureTriggerButton.keyboard(keyCode: 49)

    XCTAssertEqual(trigger.keyboardKeyCode, 49)
    XCTAssertNil(GestureTriggerButton.right.keyboardKeyCode)
    XCTAssertNil(GestureTriggerButton.trackpad.keyboardKeyCode)
    XCTAssertNil(
      GestureTriggerButton(
        buttonNumber: 0xFFFF_0001
      ).keyboardKeyCode
    )
    XCTAssertNil(
      trigger.eventPhase(
        for: .otherMouseDown,
        buttonNumber: Int64(trigger.buttonNumber)
      )
    )
  }

  func testTriggerButtonCaptureAcceptsAnyPhysicalButton() {
    var capture = TriggerButtonCaptureState()
    capture.begin()

    XCTAssertEqual(
      capture.handleMouseDown(buttonNumber: 7),
      .captured(GestureTriggerButton(buttonNumber: 7))
    )
    XCTAssertFalse(capture.isRecording)
    XCTAssertEqual(
      capture.handleMouseDragged(buttonNumber: 7),
      .suppress
    )
    XCTAssertEqual(capture.handleMouseUp(buttonNumber: 7), .suppress)
    XCTAssertEqual(
      capture.handleMouseUp(buttonNumber: 7),
      .passThrough
    )
  }

  func testTriggerButtonCaptureAcceptsKeyboardKeyAndSuppressesKeyUp() {
    var capture = TriggerButtonCaptureState()
    capture.begin()

    XCTAssertEqual(
      capture.handleKeyDown(keyCode: 49),
      .captured(.keyboard(keyCode: 49))
    )
    XCTAssertFalse(capture.isRecording)
    XCTAssertEqual(capture.handleKeyDown(keyCode: 49), .suppress)
    XCTAssertEqual(capture.handleKeyUp(keyCode: 49), .suppress)
    XCTAssertEqual(capture.handleKeyUp(keyCode: 49), .passThrough)
  }

  func testTriggerButtonCaptureKeepsEscapeAvailableForCancellation() {
    var capture = TriggerButtonCaptureState()
    capture.begin()

    XCTAssertEqual(capture.handleKeyDown(keyCode: 53), .passThrough)
    XCTAssertTrue(capture.isRecording)
  }

  func testDisabledSessionPassesEveryEventThrough() {
    var session = GestureSession()

    XCTAssertEqual(
      session.mouseDown(
        at: point(0, 0),
        timestamp: 0,
        frontmostBundleID: "com.apple.finder",
        shouldTrack: false
      ),
      .passThrough
    )
    XCTAssertEqual(
      session.mouseDragged(to: point(100, 0), timestamp: 0.1),
      .passThrough
    )
    XCTAssertEqual(
      session.mouseUp(at: point(100, 0), timestamp: 0.2),
      .passThrough
    )
    XCTAssertEqual(session.state, .idle)
  }

  func testOrdinaryRightClickIsReplayed() {
    var session = GestureSession()

    XCTAssertEqual(
      session.mouseDown(
        at: point(10, 20),
        timestamp: 1,
        frontmostBundleID: "com.apple.finder",
        shouldTrack: true
      ).disposition,
      .suppress
    )
    let result = session.mouseUp(
      at: point(12, 21),
      timestamp: 1.1
    )

    XCTAssertEqual(result.disposition, .suppress)
    XCTAssertEqual(
      result.commands,
      [.replayPendingClick(mouseUpLocation: point(12, 21))]
    )
    XCTAssertEqual(session.state, .idle)
  }

  func testStationaryClickIsReplayedRegardlessOfHoldDuration() {
    for triggerDuration in [0.0, 0.15, 0.3] {
      for clickDuration in [0.1, 0.2, 0.4, 2.0] {
        var session = GestureSession(
          configuration: .init(minimumTriggerDuration: triggerDuration)
        )
        _ = session.mouseDown(
          at: point(10, 20),
          timestamp: 0,
          frontmostBundleID: "com.apple.Safari",
          shouldTrack: true
        )

        let result = session.mouseUp(
          at: point(10, 20),
          timestamp: clickDuration
        )

        XCTAssertEqual(result.disposition, .suppress)
        XCTAssertEqual(
          result.commands,
          [.replayPendingClick(mouseUpLocation: point(10, 20))],
          "triggerDuration=\(triggerDuration), clickDuration=\(clickDuration)"
        )
        XCTAssertEqual(session.state, .idle)
      }
    }
  }

  func testSlowClickWithSmallReleaseMovementIsReplayed() {
    var session = GestureSession()
    _ = session.mouseDown(
      at: point(10, 20),
      timestamp: 0,
      frontmostBundleID: "com.apple.Safari",
      shouldTrack: true
    )

    let result = session.mouseUp(at: point(12, 21), timestamp: 0.4)

    XCTAssertEqual(
      result.commands,
      [.replayPendingClick(mouseUpLocation: point(12, 21))]
    )
    XCTAssertEqual(session.state, .idle)
  }

  func testHoldPreviewWithSmallMovementReplaysClickAndHidesOverlay() {
    var session = GestureSession()
    _ = session.mouseDown(
      at: point(10, 20),
      timestamp: 0,
      frontmostBundleID: "com.apple.Safari",
      shouldTrack: true
    )
    _ = session.mouseDragged(to: point(12, 20), timestamp: 0.2)
    XCTAssertEqual(session.state, .tracking)

    let result = session.mouseUp(at: point(12, 21), timestamp: 0.4)

    XCTAssertEqual(result.disposition, .suppress)
    XCTAssertEqual(
      result.commands,
      [.hideOverlay, .replayPendingClick(mouseUpLocation: point(12, 21))]
    )
    XCTAssertEqual(session.state, .idle)
    XCTAssertEqual(
      session.mouseUp(at: point(12, 21), timestamp: 0.5),
      .passThrough
    )
  }

  func testFastGestureAtMovementThresholdIsRecognized() {
    var session = GestureSession()
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 0,
      frontmostBundleID: "com.apple.Safari",
      shouldTrack: true
    )
    _ = session.mouseDragged(to: point(24, 0), timestamp: 0.05)

    let result = session.mouseUp(at: point(24, 0), timestamp: 0.1)

    guard case .recognize(let candidate) = result.commands.last else {
      return XCTFail("Expected a fast gesture to be recognized")
    }
    XCTAssertNoThrow(try GestureNormalizer().normalize(candidate.points))
    XCTAssertEqual(session.state, .idle)
  }

  func testCrossingDeadZoneStartsTracking() {
    var session = GestureSession(
      configuration: .init(activationDistance: 20)
    )
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 0,
      frontmostBundleID: "com.apple.finder",
      shouldTrack: true
    )

    let result = session.mouseDragged(
      to: point(25, 0),
      timestamp: 0.1
    )

    XCTAssertEqual(session.state, .tracking)
    XCTAssertEqual(
      result.commands,
      [
        .showOverlay(at: point(0, 0)),
        .appendOverlayPoint(point(25, 0)),
      ]
    )
  }

  func testGestureStaysPendingUntilEitherActivationThresholdIsReached() {
    var session = GestureSession(
      configuration: .init(
        activationDistance: 20,
        minimumTriggerDuration: 0.2
      )
    )
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 0,
      frontmostBundleID: "com.apple.finder",
      shouldTrack: true
    )

    let earlyDrag = session.mouseDragged(
      to: point(10, 0),
      timestamp: 0.1
    )
    let earlyUp = session.mouseUp(
      at: point(12, 0),
      timestamp: 0.15
    )

    XCTAssertEqual(session.state, .idle)
    XCTAssertTrue(earlyDrag.commands.isEmpty)
    XCTAssertEqual(
      earlyUp.commands,
      [.replayPendingClick(mouseUpLocation: point(12, 0))]
    )
  }

  func testHoldDurationActivatesBeforeMovementThreshold() {
    var session = GestureSession(
      configuration: .init(
        activationDistance: 20,
        minimumTriggerDuration: 0.2
      )
    )
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 0,
      frontmostBundleID: "com.apple.finder",
      shouldTrack: true
    )
    _ = session.mouseDragged(
      to: point(10, 0),
      timestamp: 0.1
    )

    let result = session.mouseDragged(
      to: point(11, 0),
      timestamp: 0.2
    )

    XCTAssertEqual(session.state, .tracking)
    XCTAssertEqual(
      result.commands,
      [
        .showOverlay(at: point(0, 0)),
        .appendOverlayPoint(point(10, 0)),
        .appendOverlayPoint(point(11, 0)),
      ]
    )
  }

  func testMovementThresholdActivatesBeforeHoldDuration() {
    var session = GestureSession(
      configuration: .init(
        activationDistance: 20,
        minimumTriggerDuration: 0.2
      )
    )
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 0,
      frontmostBundleID: "com.apple.finder",
      shouldTrack: true
    )

    let result = session.mouseDragged(
      to: point(25, 0),
      timestamp: 0.1
    )

    XCTAssertEqual(session.state, .tracking)
    XCTAssertEqual(
      result.commands,
      [
        .showOverlay(at: point(0, 0)),
        .appendOverlayPoint(point(25, 0)),
      ]
    )
  }

  func testMouseUpFinishesOnlyOnce() {
    var session = GestureSession(
      configuration: .init(activationDistance: 20)
    )
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 0,
      frontmostBundleID: "com.apple.finder",
      shouldTrack: true
    )
    _ = session.mouseDragged(
      to: point(30, 0),
      timestamp: 0.1
    )

    let first = session.mouseUp(
      at: point(40, 0),
      timestamp: 0.2
    )
    let second = session.mouseUp(
      at: point(40, 0),
      timestamp: 0.3
    )

    XCTAssertEqual(first.commands.first, .hideOverlay)
    guard case .recognize = first.commands.last else {
      return XCTFail("Expected a recognition command")
    }
    XCTAssertEqual(second, .passThrough)
    XCTAssertEqual(session.state, .idle)
  }

  func testTapDisabledFailsOpenAndResets() {
    var session = GestureSession(
      configuration: .init(activationDistance: 20)
    )
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 0,
      frontmostBundleID: "com.apple.finder",
      shouldTrack: true
    )
    _ = session.mouseDragged(
      to: point(30, 0),
      timestamp: 0.1
    )

    let result = session.cancel(
      .tapDisabledByTimeout,
      at: point(30, 0)
    )

    XCTAssertEqual(
      result.commands,
      [
        .replayPendingClick(mouseUpLocation: point(30, 0)),
        .hideOverlay,
        .didFailOpen(.tapDisabledByTimeout),
      ]
    )
    XCTAssertEqual(session.state, .idle)
  }

  func testDurationLimitFailsOpenAndResets() {
    var session = GestureSession(
      configuration: .init(maximumDuration: 0.1)
    )
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 1,
      frontmostBundleID: "com.apple.finder",
      shouldTrack: true
    )

    let result = session.mouseDragged(
      to: point(30, 0),
      timestamp: 1.2
    )

    XCTAssertEqual(result.disposition, .suppress)
    XCTAssertEqual(
      result.commands,
      [
        .replayPendingClick(mouseUpLocation: point(30, 0)),
        .didFailOpen(.durationExceeded),
      ]
    )
    XCTAssertEqual(session.state, .idle)
  }

  func testSyntheticEventsPassThroughWithoutChangingState() {
    var session = GestureSession()
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 0,
      frontmostBundleID: "com.apple.finder",
      shouldTrack: true
    )

    let result = session.mouseUp(
      at: point(0, 0),
      timestamp: 0.1,
      sourceUserData: EventSourceMarker.syntheticEventUserData
    )

    XCTAssertEqual(result, .passThrough)
    XCTAssertEqual(session.state, .pendingClick)
  }

  func testPointBufferRemainsBounded() {
    var session = GestureSession(
      configuration: .init(
        activationDistance: 1,
        minimumSampleDistance: 0,
        maximumPointCount: 8
      )
    )
    _ = session.mouseDown(
      at: point(0, 0),
      timestamp: 0,
      frontmostBundleID: nil,
      shouldTrack: true
    )
    for index in 1...100 {
      _ = session.mouseDragged(
        to: point(Float(index), 0),
        timestamp: Double(index) * 0.01
      )
    }

    let result = session.mouseUp(
      at: point(101, 0),
      timestamp: 1.1
    )
    guard case .recognize(let candidate) = result.commands.last else {
      return XCTFail("Expected a recognition command")
    }
    XCTAssertLessThanOrEqual(candidate.points.count, 8)
  }

  private func point(_ x: Float, _ y: Float) -> GesturePoint {
    GesturePoint(x: x, y: y)
  }

  func testEventSourceMarkerMarksCopiedForeignEventAsSynthetic() throws {
    let original = try XCTUnwrap(
      CGEvent(
        mouseEventSource: nil,
        mouseType: .rightMouseDown,
        mouseCursorPosition: CGPoint(x: 120, y: 140),
        mouseButton: .right
      )
    )
    original.setIntegerValueField(.eventSourceUserData, value: 0x64)
    original.setIntegerValueField(.eventSourceUnixProcessID, value: 99_999)

    let copied = try XCTUnwrap(original.copy())
    EventSourceMarker.markSynthetic(copied)

    XCTAssertTrue(
      EventSourceMarker.isSynthetic(
        copied.getIntegerValueField(.eventSourceUserData)
      )
    )
  }

  func testEventTapManagerQueriesOnlyOnRelevantTriggerDownAndRespectsWindowChanges() throws {
    let normalizer = GestureNormalizer()
    let lineRight = try normalizer.normalize(
      (0..<64).map { GesturePoint(x: Float($0) * 4, y: 0) }
    )
    let shortcut = KeyboardShortcut(keyCode: 1, modifiers: 1 << 20)
    let safariMapping = GestureMapping(
      name: "Safari Right",
      templates: [lineRight],
      action: .keyboardShortcut(shortcut),
      appScope: .only(["com.apple.Safari"])
    )
    let snapshot = CompiledMappingSnapshot(mappings: [safariMapping])

    let provider = CountingTestFrontmostAppProvider(bundleID: "com.apple.Safari")
    let manager = EventTapManager(frontmostAppProvider: provider)
    manager.configureForTesting(
      enabled: false,
      snapshot: snapshot,
      inputConfiguration: GestureInputConfiguration(
        triggerButton: .right,
        triggerDuration: 0
      )
    )

    // Disabled state must never query window list or frontmost app.
    let disabledRightDown = try makeMouseEvent(
      .rightMouseDown, button: .right, at: CGPoint(x: 50, y: 50))
    let disabledRightUp = try makeMouseEvent(
      .rightMouseUp, button: .right, at: CGPoint(x: 50, y: 50))
    XCTAssertNotNil(manager.handle(type: .rightMouseDown, event: disabledRightDown))
    XCTAssertNotNil(manager.handle(type: .rightMouseUp, event: disabledRightUp))
    XCTAssertEqual(provider.pointQueryCount, 0)
    XCTAssertEqual(provider.nilPointQueryCount, 0)

    // Enable recognition with default .right trigger.
    manager.configureForTesting(
      enabled: true,
      snapshot: snapshot,
      inputConfiguration: GestureInputConfiguration(
        triggerButton: .right,
        triggerDuration: 0
      )
    )

    // Ordinary left click/drag/up and mouseMoved must not query at all.
    let leftDown = try makeMouseEvent(.leftMouseDown, button: .left, at: CGPoint(x: 80, y: 80))
    let leftDrag = try makeMouseEvent(.leftMouseDragged, button: .left, at: CGPoint(x: 120, y: 80))
    let leftUp = try makeMouseEvent(.leftMouseUp, button: .left, at: CGPoint(x: 120, y: 80))
    let move = try makeMouseEvent(.mouseMoved, button: .left, at: CGPoint(x: 140, y: 80))
    XCTAssertNotNil(manager.handle(type: .leftMouseDown, event: leftDown))
    XCTAssertNotNil(manager.handle(type: .leftMouseDragged, event: leftDrag))
    XCTAssertNotNil(manager.handle(type: .leftMouseUp, event: leftUp))
    XCTAssertNotNil(manager.handle(type: .mouseMoved, event: move))
    XCTAssertEqual(provider.pointQueryCount, 0)
    XCTAssertEqual(provider.nilPointQueryCount, 0)

    // Real gesture entry on .right over Safari: exactly 1 point query on down, 0 on drags/up.
    let gestureDown = try makeMouseEvent(
      .rightMouseDown, button: .right, at: CGPoint(x: 100, y: 100))
    XCTAssertNil(manager.handle(type: .rightMouseDown, event: gestureDown))
    for step in 1...15 {
      let drag = try makeMouseEvent(
        .rightMouseDragged,
        button: .right,
        at: CGPoint(x: 100 + CGFloat(step * 10), y: 100)
      )
      XCTAssertNil(manager.handle(type: .rightMouseDragged, event: drag))
    }
    let gestureUp = try makeMouseEvent(.rightMouseUp, button: .right, at: CGPoint(x: 250, y: 100))
    XCTAssertNil(manager.handle(type: .rightMouseUp, event: gestureUp))
    XCTAssertEqual(provider.pointQueryCount, 1)
    XCTAssertEqual(provider.nilPointQueryCount, 0)

    // After window/app changes to Finder, Safari-only mapping must not suppress right click.
    provider.setBundleID("com.apple.finder")
    let finderDown = try makeMouseEvent(
      .rightMouseDown, button: .right, at: CGPoint(x: 100, y: 100))
    let finderUp = try makeMouseEvent(.rightMouseUp, button: .right, at: CGPoint(x: 100, y: 100))
    XCTAssertNotNil(manager.handle(type: .rightMouseDown, event: finderDown))
    XCTAssertNotNil(manager.handle(type: .rightMouseUp, event: finderUp))
    XCTAssertEqual(provider.pointQueryCount, 2)
    XCTAssertEqual(provider.nilPointQueryCount, 0)
  }

  func testEventTapManagerSkipsScrollWheelQueryWithoutScrollMapping() throws {
    let shortcut = KeyboardShortcut(keyCode: 1, modifiers: 1 << 20)
    let longPressMapping = GestureMapping(
      name: "Long Press",
      templates: [],
      action: .keyboardShortcut(shortcut),
      inputVariant: .longPress(minimumDuration: 0.4)
    )
    let snapshot = CompiledMappingSnapshot(mappings: [longPressMapping])
    let provider = CountingTestFrontmostAppProvider(bundleID: "com.apple.Safari")
    let manager = EventTapManager(frontmostAppProvider: provider)
    manager.configureForTesting(
      enabled: true,
      snapshot: snapshot,
      inputConfiguration: GestureInputConfiguration(triggerButton: .right)
    )

    // Hold right button -> enters pendingDirectInteraction (1 query on down).
    let down = try makeMouseEvent(.rightMouseDown, button: .right, at: CGPoint(x: 100, y: 100))
    XCTAssertNil(manager.handle(type: .rightMouseDown, event: down))
    XCTAssertEqual(provider.pointQueryCount, 1)

    // Scroll wheel while holding a long-press-only button must not query window list.
    let scroll = try XCTUnwrap(
      CGEvent(
        scrollWheelEvent2Source: nil,
        units: .line,
        wheelCount: 1,
        wheel1: 3,
        wheel2: 0,
        wheel3: 0
      )
    )
    XCTAssertNotNil(manager.handle(type: .scrollWheel, event: scroll))
    XCTAssertEqual(provider.pointQueryCount, 1)
    XCTAssertEqual(provider.nilPointQueryCount, 0)
  }

  private func makeMouseEvent(
    _ type: CGEventType,
    button: CGMouseButton,
    at location: CGPoint
  ) throws -> CGEvent {
    try XCTUnwrap(
      CGEvent(
        mouseEventSource: nil,
        mouseType: type,
        mouseCursorPosition: location,
        mouseButton: button
      )
    )
  }
}

private final class CountingTestFrontmostAppProvider:
  FrontmostAppProviding, @unchecked Sendable
{
  private let lock = NSLock()
  private var bundleID: String?
  private var _pointQueryCount = 0
  private var _nilPointQueryCount = 0

  init(bundleID: String?) {
    self.bundleID = bundleID
  }

  var pointQueryCount: Int {
    lock.withLock { _pointQueryCount }
  }

  var nilPointQueryCount: Int {
    lock.withLock { _nilPointQueryCount }
  }

  func setBundleID(_ bundleID: String?) {
    lock.withLock {
      self.bundleID = bundleID
    }
  }

  func currentBundleID(at screenPoint: CGPoint?) -> String? {
    lock.withLock {
      if screenPoint != nil {
        _pointQueryCount += 1
      } else {
        _nilPointQueryCount += 1
      }
      return bundleID
    }
  }
}
