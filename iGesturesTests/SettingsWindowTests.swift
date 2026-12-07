import AppKit
import SwiftUI
import XCTest

@testable import iGestures

@MainActor
final class SettingsWindowTests: XCTestCase {
  func testSplitViewAvailabilityAcrossMacOSVersions() {
    let cases = [
      (14, 0, 0, false), (15, 7, 0, false), (26, 0, 0, true), (26, 7, 2, true),
      (27, 0, 0, false), (27, 0, 1, false), (27, 0, 9, false),
      (27, 1, 0, true), (27, 2, 0, true), (28, 0, 0, true),
    ]
    for (major, minor, patch, expected) in cases {
      let version = OperatingSystemVersion(
        majorVersion: major, minorVersion: minor, patchVersion: patch)
      XCTAssertEqual(
        SettingsRootView.usesSplitView(on: version), expected, "macOS \(major).\(minor).\(patch)")
    }
  }

  private func settingsContent() throws -> SettingsRootView {
    let appMenu = try XCTUnwrap(NSApp.mainMenu?.item(at: 0)?.submenu)
    let settings = try XCTUnwrap(appMenu.items.firstIndex { $0.keyEquivalent == "," })
    appMenu.performActionForItem(at: settings)
    return try XCTUnwrap(
      NSApp.windows.compactMap {
        $0.contentViewController as? NSHostingController<SettingsRootView>
      }
      .first?.rootView
    )
  }

  func testSettingsHostStartsWithWindowLayoutFrameBeforeAttachment() throws {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1_080, height: 720),
      styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false
    )
    let expectedFrame = window.contentLayoutRect
    let controller = try settingsContent().makeHostingController(for: window)

    XCTAssertNil(controller.view.window)
    XCTAssertEqual(controller.view.frame, expectedFrame)
  }

  func testMountingSettingsContentDoesNotResizeItsWindow() throws {
    let rootView = try settingsContent()
    // Mount during an undersized layout pass, with content-driven sizing disabled.
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false
    )
    let content = try XCTUnwrap(window.contentView)
    let originalFrame = window.frame
    let originalMinimum = window.contentMinSize
    let hostingView = NSHostingView(rootView: rootView)
    hostingView.sizingOptions = []
    hostingView.frame = content.bounds
    content.addSubview(hostingView)
    hostingView.layoutSubtreeIfNeeded()

    XCTAssertEqual(window.contentMinSize, originalMinimum)
    XCTAssertEqual(window.frame.size, originalFrame.size)
  }
}
