import CoreGraphics
import XCTest

@testable import iGestures

final class FrontmostWindowResolverTests: XCTestCase {
  func testChoosesFirstVisibleApplicationWindowContainingPoint() {
    let point = CGPoint(x: 80, y: 80)
    let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
    let windows = [
      ApplicationWindowDescriptor(
        bounds: bounds,
        layer: 10,
        ownerPID: 100
      ),
      ApplicationWindowDescriptor(
        bounds: bounds,
        alpha: 0,
        ownerPID: 200
      ),
      ApplicationWindowDescriptor(bounds: bounds, ownerPID: 300),
      ApplicationWindowDescriptor(bounds: bounds, ownerPID: 400),
    ]

    XCTAssertEqual(
      FrontmostWindowResolver.ownerPID(at: point, windows: windows),
      300
    )
  }

  func testReturnsNilWhenPointIsOutsideApplicationWindows() {
    let windows = [
      ApplicationWindowDescriptor(
        bounds: CGRect(x: 0, y: 0, width: 100, height: 100),
        ownerPID: 100
      )
    ]

    XCTAssertNil(
      FrontmostWindowResolver.ownerPID(
        at: CGPoint(x: 200, y: 200),
        windows: windows
      )
    )
  }

  func testRawWindowListMatchesDescriptorResolution() {
    let point = CGPoint(x: 80, y: 80)
    let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
    let rawList = makeRawWindowList([
      windowEntry(bounds: bounds, layer: 10, alpha: 1, ownerPID: 100),
      windowEntry(bounds: bounds, layer: 0, alpha: 0, ownerPID: 200),
      [kCGWindowLayer as String: 0, kCGWindowOwnerPID as String: 250],
      windowEntry(bounds: bounds, layer: 0, alpha: nil, ownerPID: 300),
      windowEntry(bounds: bounds, layer: 0, alpha: 1, ownerPID: 400),
    ])

    XCTAssertEqual(
      FrontmostWindowResolver.ownerPID(at: point, rawWindowList: rawList),
      300
    )
    XCTAssertNil(
      FrontmostWindowResolver.ownerPID(
        at: CGPoint(x: 400, y: 400),
        rawWindowList: rawList
      )
    )
  }

  func testRawWindowListReflectsWindowMoveReorderAndHideImmediately() {
    let probe = CGPoint(x: 150, y: 150)
    let rectA = CGRect(x: 100, y: 100, width: 200, height: 200)
    let rectB = CGRect(x: 100, y: 100, width: 200, height: 200)

    let initial = makeRawWindowList([
      windowEntry(bounds: rectA, layer: 0, alpha: 1, ownerPID: 111),
      windowEntry(bounds: rectB, layer: 0, alpha: 1, ownerPID: 222),
    ])
    XCTAssertEqual(
      FrontmostWindowResolver.ownerPID(at: probe, rawWindowList: initial),
      111
    )

    // Window 222 raised in front of window 111.
    let reordered = makeRawWindowList([
      windowEntry(bounds: rectB, layer: 0, alpha: 1, ownerPID: 222),
      windowEntry(bounds: rectA, layer: 0, alpha: 1, ownerPID: 111),
    ])
    XCTAssertEqual(
      FrontmostWindowResolver.ownerPID(at: probe, rawWindowList: reordered),
      222
    )

    // Window 222 moved away from probe; window 111 is hit again.
    let moved = makeRawWindowList([
      windowEntry(
        bounds: CGRect(x: 500, y: 500, width: 200, height: 200),
        layer: 0,
        alpha: 1,
        ownerPID: 222
      ),
      windowEntry(bounds: rectA, layer: 0, alpha: 1, ownerPID: 111),
    ])
    XCTAssertEqual(
      FrontmostWindowResolver.ownerPID(at: probe, rawWindowList: moved),
      111
    )

    // Window 111 hidden (alpha == 0); probe now misses all windows.
    let hidden = makeRawWindowList([
      windowEntry(bounds: rectA, layer: 0, alpha: 0, ownerPID: 111)
    ])
    XCTAssertNil(
      FrontmostWindowResolver.ownerPID(at: probe, rawWindowList: hidden)
    )
  }

  private func windowEntry(
    bounds: CGRect,
    layer: Int,
    alpha: Double?,
    ownerPID: pid_t
  ) -> [String: Any] {
    var entry: [String: Any] = [
      kCGWindowBounds as String: bounds.dictionaryRepresentation,
      kCGWindowLayer as String: NSNumber(value: layer),
      kCGWindowOwnerPID as String: NSNumber(value: ownerPID),
    ]
    if let alpha {
      entry[kCGWindowAlpha as String] = NSNumber(value: alpha)
    }
    return entry
  }

  private func makeRawWindowList(_ entries: [[String: Any]]) -> CFArray {
    entries as NSArray as CFArray
  }
}
