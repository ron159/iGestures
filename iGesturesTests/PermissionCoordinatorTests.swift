import AppKit
import XCTest

@testable import iGestures

@MainActor
final class PermissionCoordinatorTests: XCTestCase {
  func testInitialMissingPermissionNeedsUserAction() {
    let provider = PermissionProviderStub(
      diagnostics: deniedDiagnostics
    )
    let coordinator = PermissionCoordinator(provider: provider)

    XCTAssertEqual(coordinator.refresh(), .needsUserAction)
    XCTAssertEqual(provider.promptValues, [false])
    XCTAssertEqual(coordinator.preferredMissingPane, .accessibility)
  }

  func testSettingsFailuresAreReportedForAllPermissionRequests() {
    let provider = PermissionProviderStub(diagnostics: deniedDiagnostics)
    let coordinator = PermissionCoordinator(provider: provider)
    provider.canOpenSettings = false
    XCTAssertFalse(coordinator.openSystemSettings(for: .accessibility))
    for request in [
      coordinator.requestAccess, coordinator.requestAccessibilityAccess,
      coordinator.requestListenEventAccess, coordinator.requestPostEventAccess,
    ] {
      provider.canOpenSettings = true
      XCTAssertTrue(coordinator.openSystemSettings(for: .accessibility))
      provider.canOpenSettings = false
      _ = request()
      XCTAssertFalse(coordinator.didOpenSettings)
    }
  }

  func testHiddenGuideSkipsWindowEnumerationAndClosesWhenSettingsQuits() {
    var tracker = PermissionDragTracking()
    let frame = NSRect(x: 1, y: 2, width: 400, height: 600)
    var queries = 0
    func update(_ front: Bool, dragging: Bool = false, running: Bool = true)
      -> PermissionDragTracking.Update
    {
      tracker.update(
        elapsed: .seconds(2), isFrontmost: front, dragging: dragging,
        isRunning: { running },
        windowFrame: {
          queries += 1
          return frame
        })
    }
    XCTAssertEqual(update(true), .dock(frame))
    for _ in 0..<50 { XCTAssertEqual(update(false), .hidden) }
    XCTAssertEqual(queries, 1)
    XCTAssertEqual(update(false, dragging: true), .dock(frame))
    XCTAssertEqual(update(true), .dock(frame))
    XCTAssertEqual(update(false, running: false), .close)
    XCTAssertEqual(queries, 3)
  }

  func testGuideFallbackRequiresForegroundAndExpires() {
    var tracker = PermissionDragTracking()
    func update(_ ms: Int, front: Bool = true, frame: NSRect? = nil)
      -> PermissionDragTracking.Update
    {
      tracker.update(
        elapsed: .milliseconds(ms), isFrontmost: front, dragging: false,
        isRunning: { true }, windowFrame: { frame })
    }
    XCTAssertEqual(update(400), .waiting)
    XCTAssertEqual(update(800, front: false), .hidden)
    XCTAssertEqual(update(900), .fallback)
    XCTAssertEqual(update(5000), .close)
    tracker = PermissionDragTracking()
    XCTAssertEqual(update(100, frame: .zero), .dock(.zero))
    for _ in 0..<3 { XCTAssertEqual(update(5100), .waiting) }
    XCTAssertEqual(update(5200), .close)
  }

  func testPermissionPromptIsOnlyExplicitlyRequested() {
    let provider = PermissionProviderStub(
      diagnostics: deniedDiagnostics
    )
    let coordinator = PermissionCoordinator(provider: provider)

    XCTAssertEqual(coordinator.requestAccess(), .checking)
    XCTAssertEqual(provider.promptValues, [true])
    XCTAssertEqual(provider.listenRequestCount, 1)
    XCTAssertEqual(provider.postRequestCount, 1)
    XCTAssertEqual(provider.accessibilitySettingsOpenCount, 1)
    XCTAssertEqual(provider.inputMonitoringSettingsOpenCount, 0)
    XCTAssertEqual(coordinator.refresh(), .denied)
    XCTAssertEqual(provider.promptValues, [true, false])
  }

  func testRequestAccessOpensInputMonitoringWhenOnlyListenEventIsMissing() {
    let provider = PermissionProviderStub(
      diagnostics: PermissionDiagnostics(
        accessibilityTrusted: true,
        listenEventAccess: false,
        postEventAccess: true
      )
    )
    let coordinator = PermissionCoordinator(provider: provider)

    XCTAssertEqual(coordinator.requestAccess(), .checking)
    XCTAssertEqual(coordinator.preferredMissingPane, .inputMonitoring)
    XCTAssertEqual(provider.accessibilitySettingsOpenCount, 0)
    XCTAssertEqual(provider.inputMonitoringSettingsOpenCount, 1)
  }

  func testEachPermissionOpensItsMatchingSystemSettingsPane() {
    let provider = PermissionProviderStub(
      diagnostics: deniedDiagnostics
    )
    let coordinator = PermissionCoordinator(provider: provider)

    XCTAssertEqual(
      coordinator.requestAccessibilityAccess(),
      .checking
    )
    XCTAssertEqual(provider.accessibilitySettingsOpenCount, 1)
    XCTAssertEqual(provider.inputMonitoringSettingsOpenCount, 0)

    XCTAssertEqual(
      coordinator.requestListenEventAccess(),
      .checking
    )
    XCTAssertEqual(provider.listenRequestCount, 1)
    XCTAssertEqual(provider.postRequestCount, 0)
    XCTAssertEqual(provider.accessibilitySettingsOpenCount, 1)
    XCTAssertEqual(provider.inputMonitoringSettingsOpenCount, 1)

    XCTAssertEqual(
      coordinator.requestPostEventAccess(),
      .checking
    )
    XCTAssertEqual(provider.listenRequestCount, 1)
    XCTAssertEqual(provider.postRequestCount, 1)
    XCTAssertEqual(provider.accessibilitySettingsOpenCount, 2)
    XCTAssertEqual(provider.inputMonitoringSettingsOpenCount, 1)
  }

  func testExplicitSystemSettingsPaneOpeningAndURLs() {
    let provider = PermissionProviderStub(
      diagnostics: deniedDiagnostics
    )
    let coordinator = PermissionCoordinator(provider: provider)

    XCTAssertEqual(
      PermissionSettingsPane.accessibility.settingsURL.absoluteString,
      "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )
    XCTAssertEqual(
      PermissionSettingsPane.inputMonitoring.settingsURL.absoluteString,
      "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    )

    XCTAssertTrue(coordinator.openSystemSettings(for: .accessibility))
    XCTAssertTrue(coordinator.openSystemSettings(for: .inputMonitoring))
    XCTAssertEqual(provider.accessibilitySettingsOpenCount, 1)
    XCTAssertEqual(provider.inputMonitoringSettingsOpenCount, 1)
  }

  func testGrantedEventPermissionsDoNotOpenSystemSettings() {
    let provider = PermissionProviderStub(
      diagnostics: grantedDiagnostics
    )
    let coordinator = PermissionCoordinator(provider: provider)

    XCTAssertEqual(coordinator.requestAccess(), .checking)
    XCTAssertNil(coordinator.preferredMissingPane)
    XCTAssertEqual(provider.listenRequestCount, 0)
    XCTAssertEqual(provider.postRequestCount, 0)
    XCTAssertEqual(provider.accessibilitySettingsOpenCount, 0)
    XCTAssertEqual(provider.inputMonitoringSettingsOpenCount, 0)
  }

  func testTrustedPermissionWaitsForEventTapCreation() {
    let provider = PermissionProviderStub(
      diagnostics: grantedDiagnostics
    )
    let coordinator = PermissionCoordinator(provider: provider)

    XCTAssertEqual(coordinator.refresh(), .checking)
    XCTAssertEqual(
      coordinator.recordEventTapCreation(succeeded: true),
      .granted
    )
  }

  func testRefreshDetectsPermissionsGrantedInSettingsWithoutRequestingAgain() {
    let provider = PermissionProviderStub(diagnostics: deniedDiagnostics)
    let coordinator = PermissionCoordinator(provider: provider)
    XCTAssertTrue(coordinator.openSystemSettings(for: .accessibility))
    XCTAssertEqual(coordinator.refresh(), .needsUserAction)

    provider.value = PermissionDiagnostics(
      accessibilityTrusted: true,
      listenEventAccess: false,
      postEventAccess: true
    )
    XCTAssertEqual(coordinator.refresh(), .needsUserAction)
    XCTAssertEqual(coordinator.preferredMissingPane, .inputMonitoring)

    provider.value = grantedDiagnostics
    XCTAssertEqual(coordinator.refresh(), .checking)
    XCTAssertNil(coordinator.preferredMissingPane)
    XCTAssertEqual(provider.promptValues, [false, false, false])
    XCTAssertEqual(provider.listenRequestCount, 0)
    XCTAssertEqual(provider.postRequestCount, 0)
    XCTAssertEqual(coordinator.recordEventTapCreation(succeeded: true), .granted)
  }

  func testEventTapFailureIsReportedSeparately() {
    let provider = PermissionProviderStub(
      diagnostics: grantedDiagnostics
    )
    let coordinator = PermissionCoordinator(provider: provider)

    _ = coordinator.refresh()
    XCTAssertEqual(
      coordinator.recordEventTapCreation(succeeded: false),
      .tapCreationFailed
    )
  }

  func testDraggableAppIconProvidesFileURLAndSupportsBackgroundDrag() throws {
    let bundleURL = URL(fileURLWithPath: "/Applications/iGestures Debug.app")
    let icon = NSImage(size: NSSize(width: 64, height: 64))
    let payload = AppBundleDragPayload(
      bundleURL: bundleURL,
      displayName: bundleURL.lastPathComponent,
      iconImage: icon
    )
    let view = DraggableAppIconNSView(payload: payload)
    view.frame = NSRect(x: 0, y: 0, width: 64, height: 64)

    XCTAssertTrue(view.acceptsFirstMouse(for: nil))
    let item = view.makeDraggingItem()
    let writer = try XCTUnwrap(item.item as? NSPasteboardWriting)
    let fileURLString = try XCTUnwrap(
      writer.pasteboardPropertyList(forType: .fileURL) as? String
    )
    XCTAssertEqual(URL(string: fileURLString), bundleURL)
    XCTAssertEqual(item.draggingFrame, NSRect(x: 0, y: 0, width: 64, height: 64))
  }

  func testAppKitCanNotifyIconOfDragStartAndEnd() {
    let bundleURL = URL(fileURLWithPath: "/Applications/iGestures.app")
    let view = DraggableAppIconNSView(
      payload: AppBundleDragPayload(
        bundleURL: bundleURL,
        displayName: bundleURL.lastPathComponent,
        iconImage: NSImage(size: NSSize(width: 64, height: 64))
      )
    )

    XCTAssertTrue(view.responds(to: #selector(NSDraggingSource.draggingSession(_:willBeginAt:))))
    XCTAssertTrue(
      view.responds(to: #selector(NSDraggingSource.draggingSession(_:endedAt:operation:))))
  }

  func testSystemSettingsDockGeometryAttachesToBottomAndFlipsToTop() {
    let primaryHeight: CGFloat = 1_080
    let converted = SystemSettingsDockGeometry.appKitFrame(
      fromCGWindowBounds: CGRect(x: 300, y: 120, width: 715, height: 600),
      primaryScreenHeight: primaryHeight
    )
    XCTAssertEqual(converted, NSRect(x: 300, y: 360, width: 715, height: 600))

    let visibleScreen = NSRect(x: 0, y: 40, width: 1_920, height: 1_010)
    let bottomDock = SystemSettingsDockGeometry.dockedBarFrame(
      around: converted,
      in: visibleScreen
    )
    XCTAssertEqual(bottomDock.placement, .bottom)
    XCTAssertEqual(bottomDock.frame.height, SystemSettingsDockGeometry.barHeight)
    XCTAssertEqual(
      bottomDock.frame.maxY,
      converted.minY - SystemSettingsDockGeometry.edgeGap
    )
    XCTAssertEqual(bottomDock.frame.midX, converted.midX, accuracy: 0.5)

    // When System Settings sits flush against the bottom edge, dock neatly on top instead.
    let lowSettings = NSRect(x: 300, y: 50, width: 715, height: 600)
    let topDock = SystemSettingsDockGeometry.dockedBarFrame(
      around: lowSettings,
      in: visibleScreen
    )
    XCTAssertEqual(topDock.placement, .top)
    XCTAssertEqual(
      topDock.frame.minY,
      lowSettings.maxY + SystemSettingsDockGeometry.edgeGap
    )
  }

  func testDockCanOverlapSettingsWhenItFillsTheVisibleScreen() {
    let visibleScreen = NSRect(x: 0, y: 40, width: 1_440, height: 850)
    let settingsFrame = NSRect(x: 300, y: 40, width: 715, height: 850)
    let dock = SystemSettingsDockGeometry.dockedBarFrame(
      around: settingsFrame,
      in: visibleScreen
    )

    XCTAssertEqual(dock.placement, .bottom)
    XCTAssertTrue(visibleScreen.contains(dock.frame))
    XCTAssertTrue(settingsFrame.intersects(dock.frame))
  }

  private var deniedDiagnostics: PermissionDiagnostics {
    PermissionDiagnostics(
      accessibilityTrusted: false,
      listenEventAccess: false,
      postEventAccess: false
    )
  }

  private var grantedDiagnostics: PermissionDiagnostics {
    PermissionDiagnostics(
      accessibilityTrusted: true,
      listenEventAccess: true,
      postEventAccess: true
    )
  }
}

@MainActor
private final class PermissionProviderStub: PermissionProviding {
  var value: PermissionDiagnostics
  var canOpenSettings = true
  private(set) var promptValues: [Bool] = []
  private(set) var listenRequestCount = 0
  private(set) var postRequestCount = 0
  private(set) var accessibilitySettingsOpenCount = 0
  private(set) var inputMonitoringSettingsOpenCount = 0

  init(diagnostics: PermissionDiagnostics) {
    value = diagnostics
  }

  func diagnostics(
    promptForAccessibility: Bool
  ) -> PermissionDiagnostics {
    promptValues.append(promptForAccessibility)
    return value
  }

  func requestListenEventAccess() -> Bool {
    listenRequestCount += 1
    return value.listenEventAccess
  }

  func requestPostEventAccess() -> Bool {
    postRequestCount += 1
    return value.postEventAccess
  }

  func openAccessibilitySettings() -> Bool {
    accessibilitySettingsOpenCount += 1
    return canOpenSettings
  }

  func openInputMonitoringSettings() -> Bool {
    inputMonitoringSettingsOpenCount += 1
    return canOpenSettings
  }
}
