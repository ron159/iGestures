import XCTest

@testable import iGestures

final class OverlayEventBufferTests: XCTestCase {
  func testAppendingToLongLuminousTrailKeepsEarlierCornerVisible() {
    let points = (0..<500).map { CGPoint(x: 2 * $0, y: $0 == 120 ? 36 : 0) }
    let corner = CGPoint(x: 240, y: 22)
    for count in [240, 241, 242, 243, 480, 500] {
      let ribbon = LuminousTrailGeometry.buildRibbon(
        from: Array(points.prefix(count)), maxRadius: 2.8)
      for layer in [ribbon.glowPath, ribbon.bodyPath, ribbon.corePath] {
        XCTAssertTrue(layer.contains(corner, using: .winding), "Lost corner at \(count) points")
      }
      XCTAssertEqual(ribbon.headPoint, points[count - 1])
    }
  }

  func testLuminousTrailKeepsTipOfStraightBacktrack() {
    let points = [0, 2, 4, 6, 8, 6, 4, 2].map { CGPoint(x: $0, y: 0) }
    let ribbon = LuminousTrailGeometry.buildRibbon(from: points, maxRadius: 2.8)

    XCTAssertTrue(ribbon.corePath.contains(CGPoint(x: 8, y: 0), using: .winding))
    XCTAssertEqual(ribbon.headPoint, points.last)
  }

  func testRibbonVelocityChangesWidthWithinBoundsWithoutMovingTheHead() {
    let points = (0...80).map { CGPoint(x: $0 * 2, y: 0) }
    let baseline = LuminousTrailGeometry.buildRibbon(from: points, maxRadius: 2.8)
    for (speed, scale): (CGFloat, CGFloat) in [(0, 1.06), (1_400, 0.84), (10_000, 0.84)] {
      let ribbon = LuminousTrailGeometry.buildRibbon(
        from: points, maxRadius: 2.8, velocities: Array(repeating: speed, count: points.count))
      XCTAssertEqual(ribbon.headPoint, baseline.headPoint)
      let ratio =
        ribbon.bodyPath.boundingBoxOfPath.height / baseline.bodyPath.boundingBoxOfPath.height
      XCTAssertEqual(ratio, scale, accuracy: 0.001)
    }
  }

  func testRibbonIgnoresIncompleteAndNonFiniteVelocityData() {
    let points = [CGPoint.zero, CGPoint(x: 20, y: 0), CGPoint(x: 20, y: 12)]
    let baseline = LuminousTrailGeometry.buildRibbon(from: points, maxRadius: 2.8)
    for velocities: [CGFloat] in [[100], [.nan, .infinity, -.infinity]] {
      let ribbon = LuminousTrailGeometry.buildRibbon(
        from: points, maxRadius: 2.8, velocities: velocities)
      XCTAssertEqual(ribbon.bodyPath.boundingBoxOfPath, baseline.bodyPath.boundingBoxOfPath)
      XCTAssertEqual(ribbon.headPoint, points.last)
    }
  }

  func testReleaseCenterlinePreservesBacktrackAndDampedCorner() {
    let points = [0, 2, 4, 6, 8, 6, 4, 2].map { CGPoint(x: $0, y: 0) }
    let centerline = LuminousTrailGeometry.centerline(from: points)
    XCTAssertEqual(centerline.currentPoint, points.last)
    XCTAssertEqual(centerline.boundingBoxOfPath.maxX, 8)
    XCTAssertTrue(LuminousTrailGeometry.centerline(from: []).isEmpty)

    let corner = (0..<260).map { CGPoint(x: 2 * $0, y: $0 == 120 ? 36 : 0) }
    for length in [240, 241, 260] {
      let ribbon = LuminousTrailGeometry.buildRibbon(
        from: Array(corner.prefix(length)), maxRadius: 2.8,
        velocities: (0..<length).map { $0.isMultiple(of: 2) ? 0 : 2_000 })
      XCTAssertTrue(ribbon.corePath.contains(CGPoint(x: 240, y: 22), using: .winding))
      XCTAssertEqual(ribbon.headPoint, corner[length - 1])
    }
  }

  func testPointsAreCoalescedUntilDisplayDrain() {
    let buffer = OverlayEventBuffer()
    buffer.show(at: point(0, 0))
    buffer.append(point(1, 1))
    buffer.append(point(2, 2))

    XCTAssertEqual(
      buffer.drain(),
      OverlayUpdateBatch(
        startPoint: point(0, 0),
        points: [point(1, 1), point(2, 2)],
        shouldHide: false
      )
    )
    XCTAssertNil(buffer.drain())
  }

  func testHideIsDeliveredWithLastPendingFrame() {
    let buffer = OverlayEventBuffer()
    buffer.show(at: point(0, 0))
    buffer.append(point(1, 1))
    buffer.hide()

    XCTAssertEqual(
      buffer.drain(),
      OverlayUpdateBatch(
        startPoint: point(0, 0),
        points: [point(1, 1)],
        shouldHide: true
      )
    )
  }

  func testInactiveBufferDropsStrayPoints() {
    let buffer = OverlayEventBuffer()
    buffer.append(point(1, 1))

    XCTAssertNil(buffer.drain())
  }

  func testDisablingActiveOverlayHidesAndIgnoresNewPoints() {
    let buffer = OverlayEventBuffer()
    buffer.show(at: point(0, 0))
    buffer.append(point(1, 1))

    buffer.setEnabled(false)

    XCTAssertEqual(
      buffer.drain(),
      OverlayUpdateBatch(
        startPoint: nil,
        points: [],
        shouldHide: true
      )
    )
    buffer.show(at: point(2, 2))
    buffer.append(point(3, 3))
    XCTAssertNil(buffer.drain())

    buffer.setEnabled(true)
    buffer.show(at: point(4, 4))
    XCTAssertEqual(buffer.drain()?.startPoint, point(4, 4))
  }

  func testPendingPointsStayBoundedWhenDisplayDrainIsDelayed() {
    let maximumPointCount = 8
    let buffer = OverlayEventBuffer(
      maximumPendingPointCount: maximumPointCount
    )
    buffer.show(at: point(0, 0))
    for index in 1...1_000 {
      buffer.append(point(Float(index), Float(index)))
    }

    let batch = buffer.drain()

    XCTAssertNotNil(batch)
    XCTAssertLessThanOrEqual(
      batch?.points.count ?? .max,
      maximumPointCount
    )
    XCTAssertEqual(batch?.points.first, point(1, 1))
    XCTAssertEqual(batch?.points.last, point(1_000, 1_000))
  }

  func testSecondaryScreenPointUsesItsOwnCoordinateSpace() {
    let secondaryFrame = CGRect(
      x: -1_280,
      y: 0,
      width: 1_280,
      height: 1_024
    )
    let layout = ScreenLayout(screens: [
      .init(
        displayID: 1,
        appKitFrame: CGRect(
          x: 0,
          y: 0,
          width: 1_920,
          height: 1_080
        ),
        quartzFrame: CGRect(
          x: 0,
          y: 0,
          width: 1_920,
          height: 1_080
        ),
        scale: 2
      ),
      .init(
        displayID: 2,
        appKitFrame: secondaryFrame,
        quartzFrame: CGRect(
          x: -1_280,
          y: 56,
          width: 1_280,
          height: 1_024
        ),
        scale: 1
      ),
    ])

    let localPoint = layout.localPoint(
      for: point(-1_200, 100),
      relativeTo: secondaryFrame
    )

    XCTAssertEqual(localPoint.x, 80, accuracy: 0.001)
    XCTAssertEqual(localPoint.y, 980, accuracy: 0.001)
  }

  func testDiagnosticsUseFIFOWithoutCapturingGestureContent() {
    let buffer = GestureDiagnosticsBuffer(capacity: 3)
    let recorder = DiagnosticSnapshotRecorder()
    buffer.setHandler { records in
      recorder.record(records)
    }

    buffer.show(.noMatch)
    buffer.show(.ambiguous)
    buffer.show(.executed(mappingName: "Back"))
    buffer.show(.actionFailed(mappingName: "Open"))

    let records = recorder.latest
    XCTAssertEqual(records.count, 3)
    XCTAssertEqual(
      records.map(\.outcome),
      [.ambiguous, .executed, .actionFailed]
    )
    XCTAssertEqual(records[1].mappingName, "Back")
  }

  private func point(_ x: Float, _ y: Float) -> GesturePoint {
    GesturePoint(x: x, y: y)
  }
}

private final class DiagnosticSnapshotRecorder:
  @unchecked Sendable
{
  private let lock = NSLock()
  private var records: [GestureDiagnosticRecord] = []

  var latest: [GestureDiagnosticRecord] {
    lock.lock()
    defer { lock.unlock() }
    return records
  }

  func record(_ records: [GestureDiagnosticRecord]) {
    lock.lock()
    self.records = records
    lock.unlock()
  }
}
