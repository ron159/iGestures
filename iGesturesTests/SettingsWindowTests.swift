import AppKit
import SwiftUI
import XCTest

@testable import iGestures

@MainActor
final class SettingsWindowTests: XCTestCase {
  private func withTemporaryLibrary(
    _ test: (AppModel, URL) async throws -> Void
  ) async throws {
    let suite = "iGestures.tests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    let preferences = AppPreferencesStore(userDefaults: defaults)
    preferences.setRecognitionEnabled(false)
    preferences.setOnboardingCompleted(true)
    let model = AppModel(
      preferencesStore: preferences, mappingStore: MappingStore(directoryURL: directory),
      scriptLibraryStore: ScriptLibraryStore(directoryURL: directory))
    try await waitUntilIdle(model)
    try await test(model, directory)
    await model.finishPendingWrites()
  }

  private func waitUntilIdle(_ model: AppModel) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while model.isLoadingMappings || model.isLoadingScriptLibrary || model.isTransferringMappings {
      guard ContinuousClock.now < deadline else { throw CocoaError(.fileReadUnknown) }
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  func testRecordingValidationAndQuitWaitForBothStores() async throws {
    try await withTemporaryLibrary { model, directory in
      let preset = try XCTUnwrap(GesturePresetLibrary.builtIn.first)
      var draft = GestureMappingDraft(
        name: String(repeating: "测", count: 67), templates: [preset.template], action: preset.action
      )
      XCTAssertNil(model.createMapping(draft))
      XCTAssertTrue(model.mappings.isEmpty)
      draft.name = String(repeating: "测", count: 66) + "ab"
      let savedID = await model.saveRecording(draft)
      let id = try XCTUnwrap(savedID)
      for n in 1...6 { model.renameMapping(id: id, name: "Edit \(n)") }
      let scriptID = try XCTUnwrap(model.createUserScript())
      XCTAssertTrue(model.hasPendingWrites)
      let success = await model.finishPendingWrites()
      XCTAssertTrue(success)
      XCTAssertFalse(model.hasPendingWrites)
      let mappings = try await MappingStore(directoryURL: directory).load()
      let scripts = try await ScriptLibraryStore(directoryURL: directory).load()
      XCTAssertEqual(mappings.mappings.first?.name, "Edit 6")
      XCTAssertEqual(scripts.first?.id, scriptID)
    }
  }

  func testStaleQueuedEditsReportConflictAndRefreshBeforeRetry() async throws {
    try await withTemporaryLibrary { model, directory in
      let preset = try XCTUnwrap(GesturePresetLibrary.builtIn.first)
      let savedID = await model.saveRecording(
        .init(name: "Original", templates: [preset.template], action: preset.action))
      let id = try XCTUnwrap(savedID)
      let other = MappingStore(directoryURL: directory)
      var external = try await other.load()
      external.mappings[0].name = "External"
      try await other.save(external)

      // The last edit can equal an earlier queued edit without sharing its revision.
      for name in ["A", "B", "A"] { model.renameMapping(id: id, name: name) }
      let saved = await model.finishPendingWrites()
      XCTAssertFalse(saved)
      XCTAssertEqual(
        model.mappingStoreError,
        String(
          localized: "The library changed elsewhere. Your edits were not saved. Please retry."))
      XCTAssertEqual(model.mappings, external.mappings)
      let unchanged = try await other.load()
      XCTAssertEqual(unchanged, external)

      model.renameMapping(id: id, name: "Retried")
      let retried = await model.finishPendingWrites()
      XCTAssertTrue(retried)
      XCTAssertNil(model.mappingStoreError)
      let latest = try await other.load()
      XCTAssertEqual(latest.mappings.first?.name, "Retried")
    }
  }

  func testRecordingReportsDiskFailureWithoutReturningAnID() async throws {
    try await withTemporaryLibrary { model, directory in
      let file = directory.appendingPathComponent(MappingStore.defaultFileName)
      let newer = Data(#"{"schemaVersion":99,"new":[]}"#.utf8)
      try newer.write(to: file)
      let preset = try XCTUnwrap(GesturePresetLibrary.builtIn.first)
      let id = await model.saveRecording(
        .init(name: "New", templates: [preset.template], action: preset.action))
      XCTAssertNil(id)
      XCTAssertTrue(model.mappings.isEmpty)
      XCTAssertNotNil(model.mappingStoreError)
      XCTAssertEqual(try Data(contentsOf: file), newer)
    }
  }

  func testDisplayConditionsRejectInvalidInputWithoutWideningScope() {
    let parse = GestureContextConditionEditor.parseDisplayIDs
    XCTAssertEqual(parse("123， 456,123\n789"), [123, 456, 789])
    XCTAssertEqual(parse("   \n"), [])
    for malformed in ["，", "no", "123,abc", "-1", "4294967296"] {
      XCTAssertNil(parse(malformed))
    }
    let condition = GestureContextCondition(displayIDs: parse("123，456") ?? [])
    XCTAssertFalse(condition.matches(.init(displayID: 999)))
  }

  func testInputChangesPairDeviceAndTriggerAndProtectInheritedDirectActions() async throws {
    try await withTemporaryLibrary { model, directory in
      let preset = try XCTUnwrap(GesturePresetLibrary.builtIn.first)
      let id = try XCTUnwrap(
        model.createMapping(
          .init(name: "Input", templates: [preset.template], action: preset.action)))
      model.setMappingDeviceScope(id: id, deviceScope: .trackpad)
      XCTAssertEqual(model.mappings.first?.triggerButton, .trackpad)
      XCTAssertTrue(
        model.assistanceSnapshot.hasApplicableMapping(
          for: "app", triggerButton: .trackpad, default: .right, inputDevice: .trackpad))
      model.setMappingInputVariant(id: id, inputVariant: .longPress(minimumDuration: 0.6))
      XCTAssertEqual(model.mappings.first?.inputVariant, .draw)
      XCTAssertNotNil(model.mappingStoreError)
      model.setMappingTriggerButton(id: id, triggerButton: .middle)
      XCTAssertEqual(model.mappings.first?.deviceScope, .mouse(identifier: nil))
      model.setMappingTriggerButton(id: id, triggerButton: .trackpad)
      XCTAssertEqual(model.mappings.first?.deviceScope, .trackpad)
      model.setMappingDeviceScope(id: id, deviceScope: .mouse(identifier: nil))
      XCTAssertNil(model.mappings.first?.triggerButton)
      XCTAssertTrue(
        model.assistanceSnapshot.hasApplicableMapping(
          for: "app", triggerButton: .right, default: .right))
      let direct = GestureInputVariant.longPress(minimumDuration: 0.6)
      model.setMappingInputVariant(id: id, inputVariant: direct)
      XCTAssertFalse(model.setTriggerButton(.keyboard(keyCode: 6)))
      model.setMappingTriggerButton(id: id, triggerButton: .keyboard(keyCode: 6))
      XCTAssertNil(model.mappings.first?.triggerButton)
      await model.finishPendingWrites()
      let stored = try await MappingStore(directoryURL: directory).load()
      XCTAssertEqual(stored.mappings.first?.inputVariant, direct)
      XCTAssertNotNil(
        stored.compiledSnapshot.directActionRequest(
          for: "app", triggerButton: .right, default: .right,
          context: .init(inputVariant: .longPress(minimumDuration: 0.8))))
    }
  }

  func testUnreachableLegacyTriggersRemainReadableAndRepairable() async throws {
    try await withTemporaryLibrary { _, directory in
      let store = MappingStore(directoryURL: directory)
      let preset = try XCTUnwrap(GesturePresetLibrary.builtIn.first)
      let mapping = GestureMapping(
        name: "Legacy", templates: [preset.template], action: preset.action,
        triggerButton: .keyboard(keyCode: 6), inputVariant: .longPress(minimumDuration: 0.6))
      let legacy = GestureDatabase(mappings: [mapping])
      XCTAssertThrowsError(try store.validate(legacy))
      try JSONEncoder().encode(legacy).write(to: store.fileURL)
      var loaded = try await store.load()
      XCTAssertEqual(loaded.mappings.first?.id, mapping.id)
      loaded.mappings[0].name = "Edited"
      try await store.save(loaded)
      loaded.mappings[0].triggerButton = .middle
      try await store.save(loaded)
      let repaired = try await store.load()
      XCTAssertEqual(repaired.mappings.first?.triggerButton, .middle)
    }
  }

  func testImportUsesReviewedDataAndChecksSecondaryAfterMergingSettings() async throws {
    try await withTemporaryLibrary { model, directory in
      let preset = try XCTUnwrap(GesturePresetLibrary.builtIn.first)
      let local = GestureMappingDraft(
        name: "Local", templates: [preset.template], action: preset.action, triggerButton: .middle)
      let id = await model.saveRecording(local)
      XCTAssertNotNil(id)
      let reviewed = GestureMapping(
        name: "Reviewed", templates: [preset.template], action: preset.action)
      let archive = IGesturesConfigurationArchive(
        gestureDatabase: .init(mappings: [reviewed]),
        settings: .init(recognitionEnabled: false, secondaryTriggerButton: .middle))
      let url = directory.appendingPathComponent("import.json")
      try JSONEncoder().encode(archive).write(to: url)
      model.prepareMappingImport(from: url)
      try await waitUntilIdle(model)
      XCTAssertEqual(model.pendingImportPreview?.importedMappingCount, 1)
      XCTAssertTrue(
        model.pendingImportPreview?.conflicts.contains(
          .secondaryTrigger(.middle, onMerge: true, onReplace: false)) == true)
      try JSONEncoder().encode(GestureDatabase.empty).write(to: url, options: .atomic)
      model.performPendingImport(mode: .merge)
      try await waitUntilIdle(model)
      XCTAssertEqual(model.mappings.map(\.name), ["Local", "Reviewed"])
      XCTAssertNil(model.secondaryTriggerButton)
      XCTAssertNotNil(model.triggerConfigurationError)
      XCTAssertTrue(model.canUndoLastImport)
      model.renameMapping(id: reviewed.id, name: "Changed")
      await model.finishPendingWrites()
      XCTAssertFalse(model.canUndoLastImport)
    }
  }

  func testLongImportPreviewKeepsControlsWithinSheet() {
    let scripts = (0..<50).map { AutomationScript(kind: .shell, source: "# \($0)\n# B\n# C\n# D") }
    let preview = MappingImportPreview(
      schemaVersion: 5, importedMappingCount: 50, mappingsToAdd: 50, mappingsToReplace: 0,
      actionTypes: ["script"],
      conflicts: [
        .applicationGroup("Apps"), .secondaryTrigger(.middle, onMerge: true, onReplace: false),
      ],
      scriptsRequiringConfirmation: scripts)
    let host = NSHostingController(
      rootView: MappingImportPreviewView(preview: preview, onCancel: {}, onMerge: {}, onReplace: {})
    )
    XCTAssertLessThan(host.view.fittingSize.height, 650)
    XCTAssertLessThanOrEqual(host.sizeThatFits(in: NSSize(width: 520, height: 420)).height, 420)
  }

  func testExternalLibraryEditRefreshesTheNextPreview() async throws {
    try await withTemporaryLibrary { model, directory in
      let preset = try XCTUnwrap(GesturePresetLibrary.builtIn.first)
      let incoming = GestureMapping(
        name: "Imported", templates: [preset.template], action: preset.action)
      let url = directory.appendingPathComponent("source.json")
      try JSONEncoder().encode(GestureDatabase(mappings: [incoming])).write(to: url)
      model.prepareMappingImport(from: url)
      try await waitUntilIdle(model)
      let external = GestureMapping(
        name: "External", templates: [preset.template], action: preset.action)
      let otherStore = MappingStore(directoryURL: directory)
      try await otherStore.save(.init(mappings: [external]))
      model.performPendingImport(mode: .replace)
      try await waitUntilIdle(model)
      XCTAssertNotNil(model.mappingStoreError)
      XCTAssertEqual(model.mappings.map(\.name), ["External"])
      model.prepareMappingImport(from: url)
      try await waitUntilIdle(model)
      model.performPendingImport(mode: .merge)
      try await waitUntilIdle(model)
      XCTAssertNil(model.mappingStoreError)
      XCTAssertEqual(model.mappings.map(\.name), ["External", "Imported"])
      model.undoLastImport()
      try await waitUntilIdle(model)
      XCTAssertEqual(model.mappings.map(\.name), ["External"])
    }
  }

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
