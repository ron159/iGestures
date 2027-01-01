import AppKit
import Foundation

enum AppUpdateState: Equatable {
  case unavailable
  case idle
  case checking
  case upToDate
  case skipped(version: String)
  case available(version: String)
  case downloading(version: String)
  case installing(version: String)
  case failed
}

enum SettingsNavigationRequest: Equatable {
  case permissions
  case mapping(UUID)
}

enum GestureHelpPage: Hashable {
  case reference, diagnostics
}

@MainActor
private final class ScriptExecutionNoticeAuthorizer {
  private let preferencesStore: AppPreferencesStore

  init(preferencesStore: AppPreferencesStore) {
    self.preferencesStore = preferencesStore
  }

  func authorize(_ script: AutomationScript) -> Bool {
    guard !preferencesStore.scriptExecutionNoticeAcknowledged else {
      return true
    }

    NSApp.activate()
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = String(
      localized: "Run Automation Scripts?"
    )
    alert.informativeText = String(
      localized:
        "Shell scripts run directly with /bin/zsh; Terminal does not open. AppleScript runs with /usr/bin/osascript and macOS may ask for Automation access to each app it controls. Scripts can modify files and system settings, so only continue with scripts you trust."
    )
    alert.addButton(withTitle: String(localized: "Continue"))
    alert.addButton(withTitle: String(localized: "Cancel"))

    guard alert.runModal() == .alertFirstButtonReturn else {
      return false
    }
    preferencesStore.setScriptExecutionNoticeAcknowledged(true)
    return true
  }
}

@MainActor
final class GestureDiagnosticsState: ObservableObject {
  @Published private(set) var records: [GestureDiagnosticRecord]

  init(records: [GestureDiagnosticRecord]) {
    self.records = records
  }

  func replaceRecords(with records: [GestureDiagnosticRecord]) {
    guard self.records != records else { return }
    self.records = records
  }
}

@MainActor
final class AppModel: ObservableObject {
  @Published var gestureHelpPage: GestureHelpPage = .reference
  var showGestureHelp: (() -> Void)?
  var showPermissionDragHelper: ((PermissionSettingsPane) -> Void)?
  @Published private(set) var isPracticingGesture = false
  @Published private(set) var isEnabled = false
  @Published private(set) var isOverlayEnabled = true
  @Published private(set) var trailColor = NSColor.controlAccentColor
  @Published private(set) var interfaceAppearance: InterfaceAppearance =
    .system
  @Published private(set) var interfaceLanguage: InterfaceLanguage =
    .system
  @Published private(set) var applicationIcon: ApplicationIconChoice =
    .systemDefault
  @Published private(set) var applicationIconError: String?
  @Published private(set) var languageRestartRequired = false
  @Published private(set) var triggerButton: GestureTriggerButton = .right
  @Published private(set) var secondaryTriggerButton: GestureTriggerButton?
  @Published private(set) var triggerConfigurationError: String?
  @Published private(set) var triggerDuration =
    GestureInputConfiguration.defaultTriggerDuration
  @Published private(set) var recognitionSensitivity: RecognitionSensitivity = .standard
  @Published private(set) var isFeedbackEnabled = true
  @Published private(set) var globalToggleShortcut =
    KeyboardShortcut(
      keyCode: 5,
      modifiers: 0x10_0000 | 0x8_0000 | 0x4_0000
    )
  @Published private(set) var isTrackpadGestureEnabled = false
  @Published private(set) var trackpadModifiers: UInt64 =
    0x8_0000 | 0x4_0000
  @Published private(set) var isHapticFeedbackEnabled = false
  @Published private(set) var isDiagnosticPersistenceEnabled = false
  @Published private(set) var diagnosticExportMessage: String?
  @Published private(set) var permissionState: PermissionState = .unknown
  @Published private(set) var permissionSettingsError: String?
  @Published private(set) var eventTapState: EventTapManagerState = .stopped
  @Published private(set) var mappingCount = 0
  @Published private(set) var mappings: [GestureMapping] = []
  @Published private(set) var mappingStoreError: String?
  @Published private(set) var isLoadingMappings = true
  @Published private(set) var userScriptLibrary: [ScriptLibraryItem] = []
  @Published private(set) var scriptLibraryError: String?
  @Published private(set) var isLoadingScriptLibrary = true
  @Published private(set) var customActionPresets: [ActionPreset] = []
  @Published private(set) var favoriteActionPresetIDs: Set<String> = []
  @Published private(set) var recentActionPresetIDs: [String] = []
  @Published private(set) var loginItemState: LoginItemState
  @Published private(set) var loginItemError: String?
  @Published private(set) var isTransferringMappings = false
  @Published private(set) var mappingTransferMessage: String?
  @Published private var pendingImport: PreparedMappingImport?
  var pendingImportPreview: MappingImportPreview? { pendingImport?.preview }
  @Published private(set) var canUndoLastImport = false
  @Published private(set) var applicationExclusions: Set<ApplicationExclusionRule> = []
  @Published private(set) var gestureApplicationGroups: [GestureApplicationGroup] = []
  @Published private(set) var managedApplicationBundleIdentifiers: [String] = []
  @Published private(set) var gestureConfigurationSets: [GestureConfigurationSet] = []
  @Published private(set) var namedGestureActions: [NamedGestureAction] = []
  @Published private(set) var currentApplicationName: String?
  @Published private(set) var currentApplicationBundleIdentifier: String?
  @Published private(set) var updateState: AppUpdateState = .unavailable
  @Published private(set) var updateMessage: String?
  @Published private(set) var updateProgress: UpdateDownloadProgress?
  @Published private(set) var settingsNavigationRequest: SettingsNavigationRequest?
  @Published var isOnboardingPresented: Bool

  private let permissionCoordinator: PermissionCoordinator
  private let preferencesStore: AppPreferencesStore
  private let applicationIconService: any ApplicationIconApplying
  private let loginItemController: LoginItemController
  private let eventTapManager: EventTapManager
  private let mappingStore: MappingStore?
  private let scriptLibraryStore: ScriptLibraryStore?
  private let overlayController: OverlayController
  private let diagnosticsBuffer: GestureDiagnosticsBuffer
  private let diagnosticLogger: DiagnosticLogger
  let diagnosticsState: GestureDiagnosticsState
  private let updateService: UpdateService?
  private let githubReleaseService: GitHubReleaseService?
  private let updateInstaller: UpdatePackageInstaller
  private let updateManifestURL: URL?
  private var availableUpdate: VerifiedUpdate?
  private var availableGitHubRelease: GitHubRelease?
  private var database = GestureDatabase.empty
  private var persistenceTask: Task<Void, Never>?
  private var scriptLibraryPersistenceTask: Task<Void, Never>?
  private var mappingWriteFailed = false
  private var scriptWriteFailed = false
  private var applicationActivationTask: Task<Void, Never>?
  private var applicationLifecycleTask: Task<Void, Never>?
  private var isReplacingMappings = false

  init(
    permissionCoordinator: PermissionCoordinator? = nil,
    preferencesStore: AppPreferencesStore? = nil,
    applicationIconService: (any ApplicationIconApplying)? = nil,
    loginItemController: LoginItemController? = nil,
    eventTapManager: EventTapManager? = nil,
    mappingStore: MappingStore? = nil,
    scriptLibraryStore: ScriptLibraryStore? = nil
  ) {
    let overlayController = OverlayController()
    self.permissionCoordinator =
      permissionCoordinator ?? PermissionCoordinator()
    let preferencesStore =
      preferencesStore ?? AppPreferencesStore()
    self.preferencesStore = preferencesStore
    let applicationIconService =
      applicationIconService ?? ApplicationIconService()
    self.applicationIconService = applicationIconService
    let bundleIdentifier =
      Bundle.main.bundleIdentifier ?? "com.ron159.igestures.dev"
    let diagnosticLogger = DiagnosticLogger.live(
      bundleIdentifier: bundleIdentifier,
      persistenceEnabled: preferencesStore.diagnosticPersistenceEnabled
    )
    self.diagnosticLogger = diagnosticLogger
    let scriptExecutionAuthorizer =
      ScriptExecutionNoticeAuthorizer(
        preferencesStore: preferencesStore
      )
    self.isEnabled = preferencesStore.recognitionEnabled
    self.isOverlayEnabled = preferencesStore.overlayEnabled
    self.trailColor =
      preferencesStore.trailColor?.nsColor
      ?? .controlAccentColor
    self.interfaceAppearance = preferencesStore.interfaceAppearance
    self.interfaceLanguage = preferencesStore.interfaceLanguage
    self.applicationIcon = preferencesStore.applicationIcon
    self.triggerButton = preferencesStore.triggerButton
    self.secondaryTriggerButton =
      preferencesStore.secondaryTriggerButton
    self.triggerDuration = preferencesStore.triggerDuration
    self.recognitionSensitivity =
      preferencesStore.recognitionSensitivity
    self.isFeedbackEnabled = preferencesStore.feedbackEnabled
    self.globalToggleShortcut =
      preferencesStore.globalToggleShortcut
    self.applicationExclusions =
      preferencesStore.applicationExclusions
    self.isTrackpadGestureEnabled =
      preferencesStore.trackpadGestureEnabled
    self.trackpadModifiers = preferencesStore.trackpadModifiers
    self.isHapticFeedbackEnabled =
      preferencesStore.hapticFeedbackEnabled
    self.isDiagnosticPersistenceEnabled =
      preferencesStore.diagnosticPersistenceEnabled
    let diagnosticRecords = preferencesStore.diagnosticRecords
    let diagnosticsBuffer = GestureDiagnosticsBuffer(
      initialRecords: diagnosticRecords
    )
    self.diagnosticsBuffer = diagnosticsBuffer
    self.diagnosticsState = GestureDiagnosticsState(
      records: diagnosticRecords
    )
    self.customActionPresets = preferencesStore.customActionPresets
    self.favoriteActionPresetIDs =
      preferencesStore.favoriteActionPresetIDs
    self.recentActionPresetIDs =
      preferencesStore.recentActionPresetIDs
    let manifestURL =
      (Bundle.main.object(
        forInfoDictionaryKey: "IGesturesUpdateManifestURL"
      ) as? String).flatMap(URL.init(string:))
    let publicKey =
      Bundle.main.object(
        forInfoDictionaryKey: "IGesturesUpdatePublicKey"
      ) as? String
    let currentVersion =
      Bundle.main.object(
        forInfoDictionaryKey: "CFBundleShortVersionString"
      ) as? String ?? "0.0"
    let updateService = publicKey.flatMap {
      UpdateService(
        currentVersion: currentVersion,
        publicKeyBase64: $0,
        skippedVersion: preferencesStore.skippedUpdateVersion
      )
    }
    let githubLatestReleaseURL = URL(
      string:
        "https://api.github.com/repos/ron159/iGestures/releases/latest"
    )
    let githubReleaseService = githubLatestReleaseURL.flatMap {
      GitHubReleaseService(
        currentVersion: currentVersion,
        latestReleaseURL: $0,
        skippedVersion: preferencesStore.skippedUpdateVersion
      )
    }
    self.updateManifestURL = manifestURL
    self.updateService = updateService
    self.githubReleaseService = githubReleaseService
    self.updateInstaller = UpdatePackageInstaller()
    let hasSignedUpdateFeed =
      updateService != nil && manifestURL != nil
    self.updateState =
      hasSignedUpdateFeed || githubReleaseService != nil
      ? .idle
      : .unavailable
    self.isOnboardingPresented =
      !preferencesStore.onboardingCompleted
    let loginItemController =
      loginItemController ?? LoginItemController()
    self.loginItemController = loginItemController
    self.loginItemState = loginItemController.state
    self.overlayController = overlayController
    self.eventTapManager =
      eventTapManager
      ?? EventTapManager(
        actionExecutor: SystemGestureActionExecutor(
          scriptExecutionAuthorizer: { script in
            scriptExecutionAuthorizer.authorize(script)
          }
        ),
        diagnosticLogger: diagnosticLogger,
        overlaySink: overlayController.eventSink,
        feedbackSink: CompositeGestureFeedbackSink([
          overlayController.feedbackSink,
          diagnosticsBuffer,
        ])
      )
    self.mappingStore =
      mappingStore
      ?? (try? MappingStore.live(
        bundleIdentifier: bundleIdentifier
      ))
    self.scriptLibraryStore =
      scriptLibraryStore
      ?? (try? ScriptLibraryStore.live(
        bundleIdentifier: bundleIdentifier
      ))
    if !applicationIconService.apply(applicationIcon) {
      applicationIcon = .systemDefault
      preferencesStore.setApplicationIcon(.systemDefault)
      applicationIconService.apply(.systemDefault)
    }
    overlayController.eventSink.setEnabled(isOverlayEnabled)
    overlayController.setTrailColor(trailColor)
    overlayController.setFeedbackEnabled(isFeedbackEnabled)
    overlayController.setHapticFeedbackEnabled(
      isHapticFeedbackEnabled
    )
    self.eventTapManager.updateInputConfiguration(
      gestureInputConfiguration
    )
    self.eventTapManager.updateRecognitionSensitivity(
      recognitionSensitivity
    )
    self.eventTapManager.configureGlobalToggle(
      shortcut: globalToggleShortcut
    ) { [weak self] in
      Task { @MainActor [weak self] in
        self?.toggleEnabled()
      }
    }
    self.eventTapManager.updateApplicationExclusions(
      applicationExclusions
    )
    refreshFrontmostApplication()
    self.eventTapManager.setStateHandler { [weak self] state in
      Task { @MainActor [weak self] in
        self?.handleEventTapState(state)
      }
    }
    diagnosticsBuffer.setHandler { [weak self] records in
      Task { @MainActor [weak self] in
        guard let self else { return }
        diagnosticsState.replaceRecords(with: records)
        preferencesStore.setDiagnosticRecords(records)
      }
    }
    overlayController.onInspectDiagnostic = { [weak self] in
      self?.gestureHelpPage = .diagnostics
      self?.showGestureHelp?()
    }
    diagnosticLogger.record(
      category: "lifecycle",
      name: "app_started",
      metadata: [
        "build": Self.applicationBuildNumber,
        "version": Self.applicationVersion,
      ]
    )
    observeApplicationActivation()
    observeApplicationLifecycle()
    IGesturesIntentBridge.shared.install(self)
    refreshPermissions()
    reloadMappings()
    reloadScriptLibrary()
    if hasSignedUpdateFeed || githubReleaseService != nil {
      checkForUpdates()
    }
  }

  deinit {
    applicationActivationTask?.cancel()
    applicationLifecycleTask?.cancel()
    persistenceTask?.cancel()
    scriptLibraryPersistenceTask?.cancel()
  }

  private static var applicationVersion: String {
    Bundle.main.object(
      forInfoDictionaryKey: "CFBundleShortVersionString"
    ) as? String ?? "0.0"
  }

  private static var applicationBuildNumber: String {
    Bundle.main.object(
      forInfoDictionaryKey: "CFBundleVersion"
    ) as? String ?? "0"
  }

  private static var processArchitecture: String {
    #if arch(arm64)
      "arm64"
    #elseif arch(x86_64)
      "x86_64"
    #else
      "unknown"
    #endif
  }

  private var diagnosticReportContext: DiagnosticReportContext {
    let permissions = permissionCoordinator.diagnostics
    return DiagnosticReportContext(
      applicationVersion: Self.applicationVersion,
      buildNumber: Self.applicationBuildNumber,
      bundleIdentifier: Bundle.main.bundleIdentifier
        ?? "com.ron159.igestures.dev",
      operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
      architecture: Self.processArchitecture,
      eventTapState: Self.eventTapStateName(eventTapState),
      permissions: DiagnosticPermissionSummary(
        accessibility: permissions.accessibilityTrusted,
        inputMonitoring: permissions.listenEventAccess,
        eventPosting: permissions.postEventAccess
      ),
      settings: DiagnosticSettingsSummary(
        recognitionEnabled: isEnabled,
        overlayEnabled: isOverlayEnabled,
        feedbackEnabled: isFeedbackEnabled,
        hapticFeedbackEnabled: isHapticFeedbackEnabled,
        trackpadGestureEnabled: isTrackpadGestureEnabled,
        diagnosticPersistenceEnabled: isDiagnosticPersistenceEnabled,
        recognitionSensitivity: recognitionSensitivity.rawValue,
        primaryTrigger: Self.triggerName(triggerButton),
        hasSecondaryTrigger: secondaryTriggerButton != nil,
        mappingCount: mappingCount,
        applicationExclusionCount: applicationExclusions.count,
        applicationGroupCount: gestureApplicationGroups.count
      )
    )
  }

  private func recordSettingChanged(_ setting: String, value: Bool) {
    diagnosticLogger.record(
      category: "settings",
      name: "changed",
      metadata: [
        "setting": setting,
        "value": String(value),
      ]
    )
  }

  private func permissionDiagnosticMetadata(
    state: PermissionState
  ) -> [String: String] {
    let diagnostics = permissionCoordinator.diagnostics
    return [
      "accessibility": String(diagnostics.accessibilityTrusted),
      "event_posting": String(diagnostics.postEventAccess),
      "input_monitoring": String(diagnostics.listenEventAccess),
      "state": Self.permissionStateName(state),
    ]
  }

  private static func permissionStateName(
    _ state: PermissionState
  ) -> String {
    switch state {
    case .unknown:
      "unknown"
    case .needsUserAction:
      "needs_user_action"
    case .checking:
      "checking"
    case .granted:
      "granted"
    case .denied:
      "denied"
    case .tapCreationFailed:
      "tap_creation_failed"
    }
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

  var permissionStatusText: String {
    switch permissionState {
    case .unknown:
      String(localized: "Permission: Not checked")
    case .needsUserAction:
      String(localized: "Permission: Action required")
    case .checking:
      String(localized: "Permission: Checking")
    case .granted:
      String(localized: "Permission: Granted")
    case .denied:
      String(localized: "Permission: Denied")
    case .tapCreationFailed:
      String(localized: "Permission: Event Tap unavailable")
    }
  }

  var canRequestAccess: Bool {
    switch permissionState {
    case .needsUserAction, .denied, .tapCreationFailed:
      true
    case .unknown, .checking, .granted:
      false
    }
  }

  var permissionDiagnostics: PermissionDiagnostics {
    permissionCoordinator.diagnostics
  }

  var hasMissingPermissions: Bool {
    permissionCoordinator.preferredMissingPane != nil
  }

  var preferredMissingPermissionPane: PermissionSettingsPane {
    permissionCoordinator.preferredMissingPane ?? .accessibility
  }

  var canInstallAvailableUpdate: Bool {
    availableUpdate != nil
  }

  var canDownloadAvailableGitHubUpdate: Bool {
    availableGitHubRelease?.diskImage != nil
  }

  var canOpenAvailableGitHubRelease: Bool {
    availableGitHubRelease != nil
      && availableGitHubRelease?.diskImage == nil
  }

  var hasAvailableUpdate: Bool {
    availableUpdate != nil || availableGitHubRelease != nil
  }

  var isLaunchAtLoginEnabled: Bool {
    loginItemState == .enabled
  }

  var canChangeLaunchAtLogin: Bool {
    loginItemState != .requiresApproval
  }

  func refreshPermissions(recordDiagnostics: Bool = true) {
    let previousDiagnostics = permissionCoordinator.diagnostics
    let previousState = permissionState
    var refreshedState = permissionCoordinator.refresh()
    if refreshedState == .checking,
      eventTapState == .running
    {
      refreshedState = permissionCoordinator.recordEventTapCreation(
        succeeded: true
      )
    }
    let diagnosticsChanged =
      previousDiagnostics != permissionCoordinator.diagnostics
    if !hasMissingPermissions, permissionSettingsError != nil { permissionSettingsError = nil }
    if permissionState != refreshedState {
      permissionState = refreshedState
    } else if diagnosticsChanged {
      objectWillChange.send()
    }
    if recordDiagnostics || previousState != refreshedState || diagnosticsChanged {
      diagnosticLogger.record(
        category: "permission",
        name: "refreshed",
        metadata: permissionDiagnosticMetadata(
          state: refreshedState
        )
      )
    }
    if refreshedState == .checking || refreshedState == .granted {
      eventTapManager.start()
      eventTapManager.setEnabled(isEnabled && !isPracticingGesture)
    } else {
      eventTapManager.stop(reason: .permissionLost)
    }
  }

  func requestAccess() {
    diagnosticLogger.record(
      category: "permission",
      name: "access_requested",
      metadata: ["scope": "all"]
    )
    permissionState = permissionCoordinator.requestAccess()
    if let missingPane = permissionCoordinator.preferredMissingPane {
      finishOpeningPermissionSettings(missingPane)
    }
  }

  func requestAccessibilityAccess() {
    diagnosticLogger.record(
      category: "permission",
      name: "access_requested",
      metadata: ["scope": "accessibility"]
    )
    permissionState =
      permissionCoordinator.requestAccessibilityAccess()
    if !permissionCoordinator.diagnostics.accessibilityTrusted {
      finishOpeningPermissionSettings(.accessibility)
    }
  }

  func requestListenEventAccess() {
    diagnosticLogger.record(
      category: "permission",
      name: "access_requested",
      metadata: ["scope": "input_monitoring"]
    )
    permissionState =
      permissionCoordinator.requestListenEventAccess()
    if !permissionCoordinator.diagnostics.listenEventAccess {
      finishOpeningPermissionSettings(.inputMonitoring)
    }
  }

  func requestPostEventAccess() {
    diagnosticLogger.record(
      category: "permission",
      name: "access_requested",
      metadata: ["scope": "event_posting"]
    )
    permissionState =
      permissionCoordinator.requestPostEventAccess()
    if !permissionCoordinator.diagnostics.postEventAccess {
      finishOpeningPermissionSettings(.accessibility)
    }
  }

  @discardableResult
  func openPermissionSettings(
    _ pane: PermissionSettingsPane,
    showDragHelper: Bool = true
  ) -> Bool {
    permissionCoordinator.openSystemSettings(for: pane)
    return finishOpeningPermissionSettings(pane, showDragHelper: showDragHelper)
  }

  @discardableResult
  private func finishOpeningPermissionSettings(
    _ pane: PermissionSettingsPane, showDragHelper: Bool = true
  ) -> Bool {
    let opened = permissionCoordinator.didOpenSettings
    diagnosticLogger.record(
      level: opened ? .info : .warning,
      category: "permission",
      name: opened ? "settings_opened" : "settings_open_failed",
      metadata: [
        "pane": pane == .accessibility ? "accessibility" : "input_monitoring"
      ]
    )
    guard opened else {
      permissionSettingsError = String(
        localized: "Could not open System Settings. Open Privacy & Security manually.")
      return false
    }
    permissionSettingsError = nil
    if showDragHelper { showPermissionDragHelper?(pane) }
    return true
  }

  func revealApplicationInFinder() {
    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
  }

  func requestPermissionsSettings() {
    settingsNavigationRequest = .permissions
  }

  func consumeSettingsNavigationRequest() {
    settingsNavigationRequest = nil
  }

  func refreshLoginItemStatus() {
    let refreshedState = loginItemController.refresh()
    if loginItemState != refreshedState {
      loginItemState = refreshedState
    }
  }

  func setLaunchAtLoginEnabled(_ isEnabled: Bool) {
    do {
      loginItemState = try loginItemController.setEnabled(isEnabled)
      loginItemError = nil
    } catch {
      refreshLoginItemStatus()
      loginItemError = String(
        localized: "Launch at login could not be changed."
      )
    }
  }

  func openLoginItemSettings() {
    loginItemController.openSystemSettings()
  }

  func toggleEnabled() {
    isEnabled.toggle()
    preferencesStore.setRecognitionEnabled(isEnabled)
    eventTapManager.setEnabled(isEnabled && !isPracticingGesture)
    recordSettingChanged("recognition_enabled", value: isEnabled)
    if isEnabled,
      permissionState == .checking || permissionState == .granted
    {
      eventTapManager.start()
    }
  }

  func setRecognitionEnabled(_ enabled: Bool) {
    guard isEnabled != enabled else { return }
    toggleEnabled()
  }

  func setOverlayEnabled(_ isEnabled: Bool) {
    isOverlayEnabled = isEnabled
    preferencesStore.setOverlayEnabled(isEnabled)
    overlayController.eventSink.setEnabled(isEnabled)
    recordSettingChanged("overlay_enabled", value: isEnabled)
  }

  func setTrailColor(_ color: NSColor) {
    guard
      let color = color.usingColorSpace(.sRGB),
      let storedColor = GestureTrailColor(
        red: color.redComponent,
        green: color.greenComponent,
        blue: color.blueComponent
      )
    else {
      return
    }
    trailColor = color
    preferencesStore.setTrailColor(storedColor)
    overlayController.setTrailColor(color)
  }

  func setInterfaceAppearance(_ appearance: InterfaceAppearance) {
    interfaceAppearance = appearance
    preferencesStore.setInterfaceAppearance(appearance)
  }

  func applicationIconImage(
    for icon: ApplicationIconChoice
  ) -> NSImage? {
    applicationIconService.image(for: icon)
  }

  func setApplicationIcon(_ icon: ApplicationIconChoice) {
    guard icon != applicationIcon else {
      applicationIconError = nil
      return
    }
    guard applicationIconService.apply(icon) else {
      applicationIconError = String(
        localized: "The selected application icon could not be loaded."
      )
      return
    }
    applicationIcon = icon
    applicationIconError = nil
    preferencesStore.setApplicationIcon(icon)
    diagnosticLogger.record(
      category: "settings",
      name: "changed",
      metadata: [
        "setting": "application_icon",
        "value": icon.rawValue,
      ]
    )
  }

  func setInterfaceLanguage(_ language: InterfaceLanguage) {
    guard interfaceLanguage != language else { return }
    interfaceLanguage = language
    languageRestartRequired = true
    preferencesStore.setInterfaceLanguage(language)
  }

  func setFeedbackEnabled(_ isEnabled: Bool) {
    isFeedbackEnabled = isEnabled
    preferencesStore.setFeedbackEnabled(isEnabled)
    overlayController.setFeedbackEnabled(isEnabled)
    recordSettingChanged("feedback_enabled", value: isEnabled)
  }

  func setRecognitionSensitivity(
    _ sensitivity: RecognitionSensitivity
  ) {
    recognitionSensitivity = sensitivity
    preferencesStore.setRecognitionSensitivity(sensitivity)
    eventTapManager.updateRecognitionSensitivity(sensitivity)
    diagnosticLogger.record(
      category: "settings",
      name: "changed",
      metadata: [
        "setting": "recognition_sensitivity",
        "value": sensitivity.rawValue,
      ]
    )
  }

  func setGlobalToggleShortcut(_ shortcut: KeyboardShortcut) {
    let normalized = KeyboardShortcut(
      keyCode: shortcut.keyCode,
      modifiers: ShortcutRecordingSession.normalizedModifiers(
        shortcut.modifiers
      )
    )
    guard normalized.isValid else { return }
    globalToggleShortcut = normalized
    preferencesStore.setGlobalToggleShortcut(normalized)
    eventTapManager.configureGlobalToggle(
      shortcut: normalized
    ) { [weak self] in
      Task { @MainActor [weak self] in
        self?.toggleEnabled()
      }
    }
  }

  func setTrackpadGestureEnabled(_ enabled: Bool) {
    isTrackpadGestureEnabled = enabled
    preferencesStore.setTrackpadGestureEnabled(enabled)
    eventTapManager.updateInputConfiguration(
      gestureInputConfiguration
    )
    recordSettingChanged("trackpad_gesture_enabled", value: enabled)
  }

  func setTrackpadModifiers(_ modifiers: UInt64) {
    trackpadModifiers =
      ShortcutRecordingSession.normalizedModifiers(modifiers)
    preferencesStore.setTrackpadModifiers(trackpadModifiers)
    eventTapManager.updateInputConfiguration(
      gestureInputConfiguration
    )
  }

  func setHapticFeedbackEnabled(_ enabled: Bool) {
    isHapticFeedbackEnabled = enabled
    preferencesStore.setHapticFeedbackEnabled(enabled)
    overlayController.setHapticFeedbackEnabled(enabled)
    recordSettingChanged("haptic_feedback_enabled", value: enabled)
  }

  func setDiagnosticPersistenceEnabled(_ enabled: Bool) {
    isDiagnosticPersistenceEnabled = enabled
    preferencesStore.setDiagnosticPersistenceEnabled(enabled)
    diagnosticLogger.setPersistenceEnabled(enabled)
    recordSettingChanged("diagnostic_persistence_enabled", value: enabled)
    if enabled {
      preferencesStore.setDiagnosticRecords(diagnosticsState.records)
    }
  }

  func clearDiagnostics() {
    diagnosticsBuffer.clear()
    diagnosticLogger.clear()
    diagnosticExportMessage = nil
  }

  func exportDiagnostics(to destinationURL: URL) {
    diagnosticExportMessage = nil
    let context = diagnosticReportContext
    let diagnosticLogger = diagnosticLogger
    Task { @MainActor [weak self] in
      do {
        try await Task.detached {
          try diagnosticLogger.exportReport(
            to: destinationURL,
            context: context
          )
        }.value
        self?.diagnosticExportMessage = String(
          localized: "Diagnostic report exported successfully."
        )
        self?.diagnosticLogger.record(
          category: "diagnostics",
          name: "report_exported"
        )
      } catch {
        self?.diagnosticExportMessage = String(
          localized: "Diagnostic report could not be exported."
        )
        self?.diagnosticLogger.record(
          level: .error,
          category: "diagnostics",
          name: "report_export_failed",
          metadata: [
            "error_type": String(describing: type(of: error))
          ]
        )
      }
    }
  }

  func checkForUpdates(manual: Bool = false) {
    let canCheckSignedFeed =
      updateService != nil && updateManifestURL != nil
    guard canCheckSignedFeed || githubReleaseService != nil else {
      if manual {
        updateState = .unavailable
        updateMessage = String(
          localized:
            "Updates are published on GitHub Releases."
        )
      }
      return
    }
    updateState = .checking
    updateMessage = nil
    updateProgress = nil
    Task { @MainActor [weak self] in
      guard let self else { return }
      if let updateService, let updateManifestURL {
        let result = await updateService.check(
          manifestURL: updateManifestURL
        )
        handleUpdateCheckResult(result)
      } else if let githubReleaseService {
        let result = await githubReleaseService.check()
        handleGitHubReleaseCheckResult(result)
      }
    }
  }

  func skipAvailableUpdate() {
    guard
      let version =
        availableUpdate?.manifest.version
        ?? availableGitHubRelease?.version
    else {
      return
    }
    if let updateService {
      Task {
        await updateService.skip(version: version)
      }
    }
    if let githubReleaseService {
      Task {
        await githubReleaseService.skip(version: version)
      }
    }
    preferencesStore.setSkippedUpdateVersion(version)
    self.availableUpdate = nil
    self.availableGitHubRelease = nil
    updateState = .skipped(version: version)
    updateProgress = nil
    updateMessage = String(
      format: String(localized: "Version %@ was skipped."),
      version
    )
  }

  func installAvailableUpdate() {
    guard let availableUpdate else { return }
    let version = availableUpdate.manifest.version
    updateState = .downloading(version: version)
    updateProgress = UpdateDownloadProgress(
      receivedByteCount: 0,
      totalByteCount: nil
    )
    updateMessage = String(
      format: String(localized: "Downloading version %@…"),
      version
    )
    Task { @MainActor [weak self] in
      guard let self else { return }
      let directoryURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(
          "iGestures-update",
          isDirectory: true
        )
      let download = await updateService?.download(
        availableUpdate,
        directoryURL: directoryURL,
        progressHandler: { [weak self] progress in
          Task { @MainActor [weak self] in
            self?.applyDownloadProgress(
              progress,
              version: version
            )
          }
        }
      )
      guard case .success(let archiveURL) = download else {
        updateState = .failed
        updateProgress = nil
        updateMessage = String(
          localized:
            "The update download failed validation. The current version was not changed."
        )
        return
      }
      await installDownloadedUpdate(
        at: archiveURL,
        version: version,
        directoryURL: directoryURL
      )
    }
  }

  func openAvailableGitHubRelease() {
    guard let availableGitHubRelease else { return }
    NSWorkspace.shared.open(availableGitHubRelease.pageURL)
  }

  func installAvailableGitHubUpdate() {
    guard
      let availableGitHubRelease,
      availableGitHubRelease.diskImage != nil
    else {
      return
    }
    let version = availableGitHubRelease.version
    updateState = .downloading(version: version)
    updateProgress = UpdateDownloadProgress(
      receivedByteCount: 0,
      totalByteCount: availableGitHubRelease.diskImage?.byteCount
    )
    updateMessage = String(
      format: String(localized: "Downloading version %@…"),
      version
    )
    Task { @MainActor [weak self] in
      guard let self else { return }
      let directoryURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(
          "iGestures-github-update",
          isDirectory: true
        )
      let result = await githubReleaseService?.download(
        availableGitHubRelease,
        directoryURL: directoryURL,
        progressHandler: { [weak self] progress in
          Task { @MainActor [weak self] in
            self?.applyDownloadProgress(
              progress,
              version: version
            )
          }
        }
      )
      guard case .success(let diskImageURL) = result else {
        updateState = .failed
        updateProgress = nil
        updateMessage = String(
          localized:
            "The update download failed validation. The current version was not changed."
        )
        return
      }
      await installDownloadedUpdate(
        at: diskImageURL,
        version: version,
        directoryURL: directoryURL
      )
    }
  }

  private func applyDownloadProgress(
    _ progress: UpdateDownloadProgress,
    version: String
  ) {
    guard
      case .downloading(let activeVersion) = updateState,
      activeVersion == version,
      progress.receivedByteCount
        >= (updateProgress?.receivedByteCount ?? 0),
      updateProgress?.percentage != progress.percentage
        || updateProgress?.totalByteCount != progress.totalByteCount
    else {
      return
    }
    updateProgress = progress
    if let percentage = progress.percentage {
      updateMessage = String(
        format: String(localized: "Downloading version %@… %d%%"),
        version,
        percentage
      )
    } else {
      updateMessage = String(
        format: String(localized: "Downloading version %@…"),
        version
      )
    }
  }

  private func installDownloadedUpdate(
    at archiveURL: URL,
    version: String,
    directoryURL: URL
  ) async {
    do {
      updateState = .installing(version: version)
      updateProgress = nil
      updateMessage = String(
        format: String(localized: "Installing version %@…"),
        version
      )
      let stagedURL = try await updateInstaller.stage(
        archiveURL: archiveURL,
        in: directoryURL
      )
      let bundleIdentifier =
        Bundle.main.bundleIdentifier ?? "com.ron159.igestures.dev"
      let installedURL = try await updateInstaller.install(
        stagedApplicationURL: stagedURL,
        currentApplicationURL: Bundle.main.bundleURL,
        expectedVersion: version,
        expectedBundleIdentifier: bundleIdentifier
      )
      updateMessage = String(
        localized: "Update installed. Restarting iGestures…"
      )
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = false
      configuration.createsNewApplicationInstance = true
      NSWorkspace.shared.openApplication(
        at: installedURL,
        configuration: configuration
      ) { [weak self] _, error in
        Task { @MainActor [weak self] in
          if error == nil {
            self?.terminate()
          } else {
            self?.updateState = .failed
            self?.updateMessage = String(
              localized:
                "The update was installed but could not be restarted."
            )
          }
        }
      }
    } catch let error as UpdateInstallationError {
      updateState = .failed
      updateProgress = nil
      switch error {
      case .replacementFailed:
        updateMessage = String(
          localized:
            "iGestures could not replace the current app. Move it to Applications and try again."
        )
      case .invalidArchive, .invalidBundle, .invalidSignature,
        .identityMismatch, .versionMismatch:
        updateMessage = String(
          localized:
            "The update package was rejected. The current version remains available."
        )
      }
    } catch {
      updateState = .failed
      updateProgress = nil
      updateMessage = String(
        localized:
          "The update package was rejected. The current version remains available."
      )
    }
  }

  @discardableResult
  func setTriggerButton(
    _ triggerButton: GestureTriggerButton
  ) -> Bool {
    guard triggerButton != secondaryTriggerButton else {
      triggerConfigurationError = String(
        localized:
          "Primary and secondary triggers must be different."
      )
      return false
    }
    guard
      !mappings.contains(where: {
        $0.triggerButton == nil && !triggerButton.supports($0.inputVariant, device: $0.deviceScope)
      })
    else {
      triggerConfigurationError = String(
        localized: "Choose a compatible trigger for gestures using the global default first.")
      return false
    }
    self.triggerButton = triggerButton
    triggerConfigurationError = nil
    preferencesStore.setTriggerButton(triggerButton)
    eventTapManager.updateInputConfiguration(
      gestureInputConfiguration
    )
    return true
  }

  @discardableResult
  func setSecondaryTriggerButton(
    _ triggerButton: GestureTriggerButton?
  ) -> Bool {
    guard let triggerButton else {
      secondaryTriggerButton = nil
      triggerConfigurationError = nil
      preferencesStore.setSecondaryTriggerButton(nil)
      eventTapManager.updateInputConfiguration(
        gestureInputConfiguration
      )
      return true
    }
    guard triggerButton != .trackpad else {
      triggerConfigurationError = String(
        localized:
          "Trackpad cannot be used as the secondary trigger."
      )
      return false
    }
    guard triggerButton != self.triggerButton else {
      triggerConfigurationError = String(
        localized:
          "Primary and secondary triggers must be different."
      )
      return false
    }
    guard
      !mappings.contains(where: {
        $0.triggerButton == triggerButton
      })
    else {
      triggerConfigurationError = String(
        localized:
          "The secondary trigger is already used by a gesture."
      )
      return false
    }
    secondaryTriggerButton = triggerButton
    triggerConfigurationError = nil
    preferencesStore.setSecondaryTriggerButton(triggerButton)
    eventTapManager.updateInputConfiguration(
      gestureInputConfiguration
    )
    return true
  }

  func setTriggerDuration(_ duration: TimeInterval) {
    let configuration = GestureInputConfiguration(
      triggerButton: triggerButton,
      secondaryTriggerButton: secondaryTriggerButton,
      triggerDuration: duration,
      isTrackpadGestureEnabled: isTrackpadGestureEnabled,
      trackpadModifiers: trackpadModifiers
    )
    triggerDuration = configuration.triggerDuration
    preferencesStore.setTriggerDuration(
      configuration.triggerDuration
    )
    eventTapManager.updateInputConfiguration(configuration)
  }

  @discardableResult
  func beginTriggerButtonRecording(
    _ handler:
      @escaping EventTapManager.TriggerButtonRecordingHandler
  ) -> UUID {
    eventTapManager.beginTriggerButtonRecording(handler)
  }

  func endTriggerButtonRecording(id: UUID) {
    eventTapManager.endTriggerButtonRecording(id: id)
  }

  @discardableResult
  func beginShortcutRecording(
    _ handler: @escaping EventTapManager.ShortcutRecordingHandler
  ) -> UUID {
    eventTapManager.beginShortcutRecording(handler)
  }

  func endShortcutRecording(id: UUID) {
    eventTapManager.endShortcutRecording(id: id)
  }

  func terminate() {
    // AppKit runs a nested event loop for .terminateLater. Start it outside
    // the main dispatch queue so queued saves can resume on the main actor.
    RunLoop.main.perform {
      MainActor.assumeIsolated { NSApplication.shared.terminate(nil) }
    }
  }

  func prepareForTermination() {
    eventTapManager.stop()
    diagnosticLogger.flush()
  }

  var hasPendingWrites: Bool {
    persistenceTask != nil || scriptLibraryPersistenceTask != nil
  }

  @discardableResult
  func finishPendingWrites() async -> Bool {
    // A save may be queued while either actor is still writing.
    while hasPendingWrites {
      let mappings = persistenceTask
      let scripts = scriptLibraryPersistenceTask
      await mappings?.value
      await scripts?.value
      if mappings == persistenceTask { persistenceTask = nil }
      if scripts == scriptLibraryPersistenceTask { scriptLibraryPersistenceTask = nil }
    }
    return !mappingWriteFailed && !scriptWriteFailed
  }

  func finishOnboarding() {
    preferencesStore.setOnboardingCompleted(true)
    isOnboardingPresented = false
  }

  func reopenOnboarding() {
    isOnboardingPresented = true
  }

  var isCurrentApplicationExcluded: Bool {
    guard let bundleIdentifier = currentApplicationBundleIdentifier
    else {
      return false
    }
    return applicationExclusions.contains {
      $0.bundleIdentifier == bundleIdentifier
        && $0.triggerButton == nil
    }
  }

  func setCurrentApplicationExcluded(
    _ excluded: Bool,
    triggerButton: GestureTriggerButton? = nil
  ) {
    guard let bundleIdentifier = currentApplicationBundleIdentifier
    else {
      return
    }
    let rule = ApplicationExclusionRule(
      bundleIdentifier: bundleIdentifier,
      triggerButton: triggerButton
    )
    if excluded {
      applicationExclusions.insert(rule)
    } else {
      applicationExclusions.remove(rule)
    }
    preferencesStore.setApplicationExclusions(applicationExclusions)
    eventTapManager.updateApplicationExclusions(applicationExclusions)
  }

  func removeApplicationExclusion(
    _ rule: ApplicationExclusionRule
  ) {
    applicationExclusions.remove(rule)
    preferencesStore.setApplicationExclusions(applicationExclusions)
    eventTapManager.updateApplicationExclusions(applicationExclusions)
  }

  func reloadMappings() {
    isLoadingMappings = true
    guard let mappingStore else {
      diagnosticLogger.record(
        level: .error,
        category: "storage",
        name: "mapping_load_failed",
        metadata: ["reason": "store_unavailable"]
      )
      isLoadingMappings = false
      mappingStoreError = String(
        localized: "Gesture storage is unavailable."
      )
      publishSnapshot(.empty)
      return
    }

    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let loadedDatabase = try await mappingStore.load()
        let migratedDatabase = migrateLegacySidebarConfiguration(
          in: loadedDatabase
        )
        if migratedDatabase == loadedDatabase {
          install(loadedDatabase)
        } else {
          apply(migratedDatabase)
        }
        canUndoLastImport = await mappingStore.canUndoLastImport()
        isLoadingMappings = false
        diagnosticLogger.record(
          category: "storage",
          name: "mappings_loaded",
          metadata: ["mapping_count": String(mappingCount)]
        )
      } catch {
        database = .empty
        mappings = []
        gestureApplicationGroups = []
        managedApplicationBundleIdentifiers = []
        mappingCount = 0
        isLoadingMappings = false
        if case MappingStoreError.unsupportedSchema = error {
          mappingStoreError = String(
            localized: "This gesture library needs a newer version of iGestures.")
        } else {
          mappingStoreError = String(localized: "Gesture data could not be loaded.")
        }
        diagnosticLogger.record(
          level: .error,
          category: "storage",
          name: "mapping_load_failed",
          metadata: [
            "error_type": String(describing: type(of: error))
          ]
        )
        publishSnapshot(.empty)
      }
    }
  }

  @discardableResult
  func createMapping(_ draft: GestureMappingDraft) -> UUID? {
    guard
      !Self.mappingTriggerConflictsWithSecondary(
        draft.triggerButton,
        secondaryTriggerButton: secondaryTriggerButton
      )
    else {
      triggerConfigurationError = String(
        localized:
          "This input is reserved as the secondary trigger."
      )
      return nil
    }
    guard let draft = mappingDraftSynchronizingApplicationGroup(draft) else {
      mappingStoreError = String(
        localized: "Gesture changes could not be saved."
      )
      return nil
    }
    triggerConfigurationError = nil
    var library = GestureLibrary(database: database)
    let id = library.create(draft)
    return apply(library.database) ? id : nil
  }

  func saveRecording(_ draft: GestureMappingDraft, replacing id: UUID? = nil) async -> UUID? {
    let savedID: UUID
    if let id {
      guard updateMapping(id: id, with: draft) else { return nil }
      savedID = id
    } else {
      guard let id = createMapping(draft) else { return nil }
      savedID = id
    }
    await persistenceTask?.value
    guard !mappingWriteFailed, mappings.contains(where: { $0.id == savedID }) else { return nil }
    return savedID
  }

  func setGesturePracticeActive(_ active: Bool) {
    isPracticingGesture = active
    eventTapManager.setEnabled(isEnabled && !active)
  }

  private(set) var assistanceSnapshot = CompiledMappingSnapshot.empty
  private(set) var mappingRevision: UInt64 = 0

  private func publishSnapshot(_ snapshot: CompiledMappingSnapshot) {
    assistanceSnapshot = snapshot
    mappingRevision &+= 1
    eventTapManager.updateMappingSnapshot(snapshot)
  }

  func requestMappingSettings(_ id: UUID) {
    settingsNavigationRequest = .mapping(id)
  }

  func addGestureSample(_ points: [GesturePoint], mappingID: UUID) async throws {
    guard let index = database.mappings.firstIndex(where: { $0.id == mappingID }) else {
      throw GestureAssistance.SampleError.invalidStroke
    }
    let templates = try GestureAssistance.addingSample(
      points, to: database.mappings[index], mappings: database.mappings,
      defaultTrigger: triggerButton,
      recognizer: GestureRecognizer(configuration: recognitionSensitivity.configuration)
    )
    var updated = database
    updated.mappings[index].templates = templates
    apply(updated)
    await persistenceTask?.value
    guard mappingStoreError == nil,
      database.mappings.first(where: { $0.id == mappingID })?.templates == templates
    else { throw CocoaError(.fileWriteUnknown) }
  }

  @discardableResult
  func updateMapping(
    id: UUID,
    with draft: GestureMappingDraft
  ) -> Bool {
    guard
      !Self.mappingTriggerConflictsWithSecondary(
        draft.triggerButton,
        secondaryTriggerButton: secondaryTriggerButton
      )
    else {
      triggerConfigurationError = String(
        localized:
          "This input is reserved as the secondary trigger."
      )
      return false
    }
    guard let draft = mappingDraftSynchronizingApplicationGroup(draft) else {
      mappingStoreError = String(
        localized: "Gesture changes could not be saved."
      )
      return false
    }
    triggerConfigurationError = nil
    return mutateLibrary {
      try $0.update(id: id, with: draft)
    }
  }

  func renameMapping(id: UUID, name: String) {
    mutateLibrary {
      try $0.rename(id: id, to: name)
    }
  }

  func setMappingEnabled(id: UUID, isEnabled: Bool) {
    mutateLibrary {
      try $0.setEnabled(id: id, isEnabled)
    }
  }

  func setMappingShortcut(
    id: UUID,
    shortcut: KeyboardShortcut
  ) {
    mutateLibrary {
      try $0.setShortcut(id: id, shortcut)
    }
  }

  func setMappingAction(
    id: UUID,
    action: GestureAction
  ) {
    mutateLibrary {
      try $0.setAction(id: id, action)
    }
  }

  func setMappingSecondaryAction(
    id: UUID,
    action: GestureAction?
  ) {
    mutateLibrary {
      try $0.setSecondaryAction(id: id, action)
    }
  }

  func setMappingAppScope(id: UUID, appScope: AppScope) {
    mutateLibrary {
      try $0.setApplicationGroup(id: id, nil)
      try $0.setAppScope(id: id, appScope)
    }
  }

  func setMappingTriggerButton(
    id: UUID,
    triggerButton: GestureTriggerButton?
  ) {
    guard
      !Self.mappingTriggerConflictsWithSecondary(
        triggerButton,
        secondaryTriggerButton: secondaryTriggerButton
      )
    else {
      triggerConfigurationError = String(
        localized:
          "This input is reserved as the secondary trigger."
      )
      return
    }
    triggerConfigurationError = nil
    mutateLibrary {
      try $0.setTriggerButton(id: id, triggerButton, defaultTrigger: self.triggerButton)
    }
  }

  func setMappingCategory(id: UUID, category: String?) {
    mutateLibrary {
      try $0.setCategory(id: id, category)
    }
  }

  func setMappingRepeatModeEnabled(id: UUID, enabled: Bool) {
    mutateLibrary {
      try $0.setRepeatModeEnabled(id: id, enabled)
    }
  }

  func setMappingDeviceScope(
    id: UUID,
    deviceScope: InputDeviceScope
  ) {
    mutateLibrary {
      try $0.setDeviceScope(id: id, deviceScope)
    }
  }

  func setMappingConfigurationSet(
    id: UUID,
    configurationSetID: UUID?
  ) {
    mutateLibrary {
      try $0.setConfigurationSet(id: id, configurationSetID)
    }
  }

  func setMappingRequiredChordButtons(
    id: UUID,
    buttons: [GestureTriggerButton]
  ) {
    mutateLibrary {
      try $0.setRequiredChordButtons(id: id, buttons)
    }
  }

  func setMappingInputVariant(
    id: UUID,
    inputVariant: GestureInputVariant
  ) {
    mutateLibrary {
      try $0.setInputVariant(id: id, inputVariant)
    }
  }

  func setMappingContextCondition(
    id: UUID,
    condition: GestureContextCondition
  ) {
    mutateLibrary {
      try $0.setContextCondition(id: id, condition)
    }
  }

  @discardableResult
  func addGestureConfigurationSet(_ name: String) -> UUID? {
    let normalized = name.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    guard !normalized.isEmpty else { return nil }
    var updated = database
    let item = GestureConfigurationSet(name: normalized)
    updated.configurationSets.append(item)
    apply(updated)
    return database.configurationSets.contains { $0.id == item.id }
      ? item.id
      : nil
  }

  func updateGestureConfigurationSet(
    id: UUID,
    name: String? = nil,
    isEnabled: Bool? = nil
  ) {
    guard
      let index = database.configurationSets.firstIndex(where: {
        $0.id == id
      })
    else {
      return
    }
    var updated = database
    if let name {
      updated.configurationSets[index].name = name.trimmingCharacters(
        in: .whitespacesAndNewlines
      )
    }
    if let isEnabled {
      updated.configurationSets[index].isEnabled = isEnabled
    }
    apply(updated)
  }

  @discardableResult
  func activateGestureConfigurationSet(named name: String) -> Bool {
    guard
      let selectedID = database.configurationSets.first(where: {
        $0.name.compare(
          name,
          options: [.caseInsensitive, .diacriticInsensitive]
        ) == .orderedSame
      })?.id
    else {
      return false
    }
    var updated = database
    for index in updated.configurationSets.indices {
      updated.configurationSets[index].isEnabled =
        updated.configurationSets[index].id == selectedID
    }
    apply(updated)
    return database.configurationSets.first { $0.id == selectedID }?
      .isEnabled == true
  }

  func deleteGestureConfigurationSet(id: UUID) {
    var updated = database
    updated.configurationSets.removeAll { $0.id == id }
    for index in updated.mappings.indices
    where updated.mappings[index].configurationSetID == id {
      updated.mappings[index].configurationSetID = nil
    }
    apply(updated)
  }

  @discardableResult
  func addNamedGestureAction(
    name: String,
    action: GestureAction,
    allowsAppIntent: Bool = false
  ) -> UUID? {
    let normalized = name.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    guard !normalized.isEmpty, action.performsAction else { return nil }
    var updated = database
    let item = NamedGestureAction(
      name: normalized,
      action: action,
      allowsAppIntent: allowsAppIntent
    )
    updated.namedActions.append(item)
    apply(updated)
    return database.namedActions.contains { $0.id == item.id }
      ? item.id
      : nil
  }

  func updateNamedGestureAction(
    id: UUID,
    name: String,
    action: GestureAction,
    isEnabled: Bool,
    allowsAppIntent: Bool
  ) {
    guard
      let index = database.namedActions.firstIndex(where: {
        $0.id == id
      })
    else {
      return
    }
    var updated = database
    updated.namedActions[index].name = name.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    updated.namedActions[index].action = action
    updated.namedActions[index].isEnabled = isEnabled
    updated.namedActions[index].allowsAppIntent =
      isEnabled && allowsAppIntent
    apply(updated)
  }

  func deleteNamedGestureAction(id: UUID) {
    guard !databaseReferencesNamedAction(id) else {
      mappingStoreError = String(
        localized: "This named action is still used by a gesture."
      )
      return
    }
    var updated = database
    updated.namedActions.removeAll { $0.id == id }
    apply(updated)
  }

  @discardableResult
  func runSafeNamedGestureAction(named name: String) -> Bool {
    guard let item = assistanceSnapshot.namedAction(named: name),
      item.isEnabled,
      item.allowsAppIntent,
      item.action.isSafeForAppIntent
    else {
      return false
    }
    eventTapManager.submitAction(
      ActionRequest(
        mappingID: item.id,
        mappingName: item.name,
        action: item.action
      )
    )
    return true
  }

  @discardableResult
  func addGestureApplicationGroup(_ name: String) -> UUID? {
    let normalized = name.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    guard !normalized.isEmpty else { return nil }
    if let existing = database.applicationGroups.first(where: {
      $0.name.compare(
        normalized,
        options: [.caseInsensitive, .diacriticInsensitive]
      ) == .orderedSame
    }) {
      return existing.id
    }
    var updated = database
    let group = GestureApplicationGroup(name: normalized)
    updated.applicationGroups.append(group)
    apply(updated)
    return group.id
  }

  func deleteGestureApplicationGroup(id: UUID) {
    guard
      let group = database.applicationGroups.first(where: {
        $0.id == id
      })
    else {
      return
    }
    let hasGroupMappings = database.mappings.contains {
      $0.applicationGroupID == id
    }
    guard !group.bundleIdentifiers.isEmpty || !hasGroupMappings else {
      return
    }
    var updated = database
    updated.applicationGroups.removeAll { $0.id == id }
    for index in updated.mappings.indices
    where updated.mappings[index].applicationGroupID == id {
      updated.mappings[index].applicationGroupID = nil
      updated.mappings[index].appScope = .only(
        group.bundleIdentifiers
      )
    }
    updated.managedApplicationBundleIdentifiers =
      normalizedBundleIdentifiers(
        updated.managedApplicationBundleIdentifiers
          + group.bundleIdentifiers
      )
    apply(updated)
  }

  func addManagedApplication(
    _ bundleIdentifier: String,
    toGroupID groupID: UUID? = nil
  ) {
    let normalized = bundleIdentifier.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    guard !normalized.isEmpty else { return }
    var updated = database
    updated.managedApplicationBundleIdentifiers =
      normalizedBundleIdentifiers(
        updated.managedApplicationBundleIdentifiers + [normalized]
      )
    moveApplication(
      normalized,
      toGroupID: groupID,
      in: &updated
    )
    apply(updated)
  }

  func moveManagedApplication(
    _ bundleIdentifier: String,
    toGroupID groupID: UUID?
  ) {
    var updated = database
    updated.managedApplicationBundleIdentifiers =
      normalizedBundleIdentifiers(
        updated.managedApplicationBundleIdentifiers
          + [bundleIdentifier]
      )
    moveApplication(
      bundleIdentifier,
      toGroupID: groupID,
      in: &updated
    )
    apply(updated)
  }

  func removeManagedApplication(_ bundleIdentifier: String) {
    var updated = database
    updated.managedApplicationBundleIdentifiers.removeAll {
      $0 == bundleIdentifier
    }
    moveApplication(
      bundleIdentifier,
      toGroupID: nil,
      in: &updated
    )
    apply(updated)
  }

  func setMappingsEnabled(ids: Set<UUID>, isEnabled: Bool) {
    mutateLibrary { library in
      for id in ids {
        try library.setEnabled(id: id, isEnabled)
      }
    }
  }

  func deleteMapping(id: UUID) {
    mutateLibrary {
      try $0.delete(id: id)
    }
  }

  func deleteMappings(ids: Set<UUID>) {
    mutateLibrary {
      try $0.delete(ids: ids)
    }
  }

  func moveMappings(
    ids: Set<UUID>,
    toApplicationGroupID groupID: UUID
  ) {
    guard !ids.isEmpty,
      let group = database.applicationGroups.first(where: {
        $0.id == groupID
      })
    else {
      return
    }
    mutateLibrary {
      try $0.setTarget(
        ids: ids,
        appScope: .only(group.bundleIdentifiers),
        applicationGroupID: group.id
      )
    }
  }

  func moveMappings(
    ids: Set<UUID>,
    toApplicationBundleIdentifier bundleIdentifier: String
  ) {
    guard !ids.isEmpty else { return }
    let normalized = bundleIdentifier.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    guard !normalized.isEmpty else { return }
    var updated = database
    updated.managedApplicationBundleIdentifiers =
      normalizedBundleIdentifiers(
        updated.managedApplicationBundleIdentifiers + [normalized]
      )
    var library = GestureLibrary(database: updated)
    do {
      try library.setTarget(
        ids: ids,
        appScope: .only([normalized]),
        applicationGroupID: nil
      )
      apply(library.database)
    } catch {
      mappingStoreError = String(
        localized: "Gesture changes could not be saved."
      )
    }
  }

  func moveMapping(from sourceIndex: Int, to destinationIndex: Int) {
    mutateLibrary {
      try $0.move(from: sourceIndex, to: destinationIndex)
    }
  }

  func duplicateMapping(id: UUID) {
    guard let mapping = mappings.first(where: { $0.id == id }) else {
      return
    }
    _ = createMapping(
      GestureMappingDraft(
        name: String(
          format: String(localized: "%@ Copy"),
          mapping.name
        ),
        templates: mapping.templates,
        action: mapping.action,
        secondaryAction: mapping.secondaryAction,
        appScope: mapping.appScope,
        triggerButton: mapping.triggerButton,
        category: mapping.category,
        applicationGroupID: mapping.applicationGroupID,
        repeatModeEnabled: mapping.repeatModeEnabled,
        deviceScope: mapping.deviceScope,
        configurationSetID: mapping.configurationSetID,
        requiredChordButtons: mapping.requiredChordButtons,
        inputVariant: mapping.inputVariant,
        contextCondition: mapping.contextCondition,
        isEnabled: false
      )
    )
  }

  func installPresets(_ presets: [GesturePreset]) {
    guard !presets.isEmpty else { return }
    var library = GestureLibrary(database: database)
    let existingIDs = Set(library.database.mappings.map(\.id))
    for preset in presets where !existingIDs.contains(preset.id) {
      library.create(preset.draft, id: preset.id)
    }
    apply(library.database)
  }

  var allActionPresets: [ActionPreset] {
    ActionPresetLibrary.builtIn + customActionPresets
  }

  @discardableResult
  func createCustomActionPreset(
    name: String,
    category: ActionPresetCategory,
    action: GestureAction
  ) -> String? {
    let normalizedName = name.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    let preset = ActionPreset(
      id: "user.\(UUID().uuidString.lowercased())",
      name: normalizedName,
      category: category,
      action: action,
      keywords: ["custom"],
      isUserDefined: true
    )
    guard preset.isValid, customActionPresets.count < 100 else {
      return nil
    }
    customActionPresets.append(preset)
    preferencesStore.setCustomActionPresets(customActionPresets)
    return preset.id
  }

  func deleteCustomActionPreset(id: String) {
    let previousCount = customActionPresets.count
    customActionPresets.removeAll { $0.id == id }
    guard customActionPresets.count != previousCount else { return }
    favoriteActionPresetIDs.remove(id)
    recentActionPresetIDs.removeAll { $0 == id }
    preferencesStore.setCustomActionPresets(customActionPresets)
    preferencesStore.setFavoriteActionPresetIDs(
      favoriteActionPresetIDs
    )
    preferencesStore.setRecentActionPresetIDs(
      recentActionPresetIDs
    )
  }

  func toggleFavoriteActionPreset(id: String) {
    if favoriteActionPresetIDs.contains(id) {
      favoriteActionPresetIDs.remove(id)
    } else {
      favoriteActionPresetIDs.insert(id)
    }
    preferencesStore.setFavoriteActionPresetIDs(
      favoriteActionPresetIDs
    )
  }

  func recordActionPresetUse(id: String) {
    recentActionPresetIDs.removeAll { $0 == id }
    recentActionPresetIDs.insert(id, at: 0)
    recentActionPresetIDs = Array(
      recentActionPresetIDs.prefix(12)
    )
    preferencesStore.setRecentActionPresetIDs(
      recentActionPresetIDs
    )
  }

  @discardableResult
  func createUserScript(
    copying template: ScriptLibraryItem? = nil
  ) -> UUID? {
    let item = ScriptLibraryItem(
      name:
        template.map {
          String(
            format: String(localized: "%@ Copy"),
            $0.name
          )
        } ?? String(localized: "New Script"),
      summary: template?.summary ?? "",
      category: template?.category ?? .productivity,
      script:
        template?.script
        ?? AutomationScript(
          kind: .appleScript,
          source: "-- Enter AppleScript here"
        )
    )
    var updated = userScriptLibrary
    updated.append(item)
    guard applyScriptLibrary(updated) else { return nil }
    return item.id
  }

  func updateUserScript(_ item: ScriptLibraryItem) {
    var updated = userScriptLibrary
    if let index = updated.firstIndex(where: {
      $0.id == item.id
    }) {
      updated[index] = item
    } else {
      updated.append(item)
    }
    _ = applyScriptLibrary(updated)
  }

  func deleteUserScript(id: UUID) {
    var updated = userScriptLibrary
    updated.removeAll { $0.id == id }
    guard updated.count != userScriptLibrary.count else { return }
    _ = applyScriptLibrary(updated)
  }

  func reloadScriptLibrary() {
    isLoadingScriptLibrary = true
    guard let scriptLibraryStore else {
      diagnosticLogger.record(
        level: .error,
        category: "storage",
        name: "script_library_load_failed",
        metadata: ["reason": "store_unavailable"]
      )
      isLoadingScriptLibrary = false
      scriptLibraryError = String(
        localized: "Script library storage is unavailable."
      )
      return
    }

    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        userScriptLibrary = try await scriptLibraryStore.load()
        scriptLibraryError = nil
        diagnosticLogger.record(
          category: "storage",
          name: "script_library_loaded",
          metadata: ["item_count": String(userScriptLibrary.count)]
        )
      } catch {
        userScriptLibrary = []
        if case ScriptLibraryStoreError.unsupportedSchema = error {
          scriptLibraryError = String(
            localized: "This script library needs a newer version of iGestures.")
        } else {
          scriptLibraryError = String(localized: "The script library could not be loaded.")
        }
        diagnosticLogger.record(
          level: .error,
          category: "storage",
          name: "script_library_load_failed",
          metadata: [
            "error_type": String(describing: type(of: error))
          ]
        )
      }
      isLoadingScriptLibrary = false
    }
  }

  func prepareMappingImport(from sourceURL: URL) {
    guard !isTransferringMappings else { return }
    guard let mappingStore else {
      mappingStoreError = String(
        localized: "Gesture storage is unavailable."
      )
      return
    }

    isTransferringMappings = true
    mappingTransferMessage = nil
    let previousTask = persistenceTask
    Task { @MainActor [weak self] in
      await previousTask?.value
      guard let self else { return }
      do {
        pendingImport = try await mappingStore.prepareImport(
          from: sourceURL, secondaryTrigger: secondaryTriggerButton)
      } catch MappingStoreError.incompatibleTrigger {
        mappingStoreError = Self.incompatibleTriggerMessage
      } catch {
        mappingStoreError = String(
          localized: "Gesture data could not be imported."
        )
      }
      isTransferringMappings = false
    }
  }

  func performPendingImport(mode: MappingImportMode) {
    guard !isTransferringMappings, let mappingStore, let prepared = pendingImport else {
      return
    }
    pendingImport = nil
    isTransferringMappings = true
    isReplacingMappings = true
    let previousTask = persistenceTask
    persistenceTask = Task { @MainActor [weak self] in
      await previousTask?.value
      guard let self else { return }
      defer {
        isTransferringMappings = false
        isReplacingMappings = false
      }
      do {
        let imported = try await mappingStore.importConfiguration(
          prepared, mode: mode,
          currentSettings: preferencesStore.configurationSnapshot(
            launchAtLoginEnabled: isLaunchAtLoginEnabled
          )
        )
        install(imported.gestureDatabase, settings: imported.settings)
        mappingWriteFailed = false
        canUndoLastImport = true
        let added =
          mode == .merge ? prepared.preview.mappingsToAdd : prepared.preview.importedMappingCount
        if imported.settings == nil {
          mappingTransferMessage = String(
            format: String(
              localized: "Import complete: %d mappings added."
            ),
            added
          )
        } else {
          mappingTransferMessage = String(
            format: String(
              localized:
                "Import complete: %d mappings added and app settings applied."
            ),
            added
          )
        }
      } catch MappingStoreError.importPreviewOutdated {
        await refreshAfterMappingConflict(mappingStore)
        mappingStoreError = String(
          localized: "The gesture library changed. Preview the import again.")
      } catch MappingStoreError.incompatibleTrigger {
        mappingStoreError = Self.incompatibleTriggerMessage
      } catch {
        mappingStoreError = String(
          localized: "Gesture data could not be imported."
        )
      }
    }
  }

  func cancelPendingImport() {
    pendingImport = nil
  }

  private func refreshAfterMappingConflict(_ store: MappingStore) async {
    let current: GestureDatabase
    do {
      current = try await store.load()
    } catch {
      current = await store.currentDatabase()
    }
    if current != database { install(current) }
    canUndoLastImport = await store.canUndoLastImport()
  }

  func undoLastImport() {
    guard let mappingStore, canUndoLastImport, !isTransferringMappings else { return }
    isTransferringMappings = true
    isReplacingMappings = true
    let previousTask = persistenceTask
    persistenceTask = Task { @MainActor [weak self] in
      await previousTask?.value
      guard let self else { return }
      defer {
        isTransferringMappings = false
        isReplacingMappings = false
      }
      guard canUndoLastImport else { return }
      do {
        let restored = try await mappingStore.undoConfigurationImport()
        install(restored.gestureDatabase, settings: restored.settings)
        mappingWriteFailed = false
        canUndoLastImport = false
        mappingTransferMessage = String(
          localized: "The last import was undone."
        )
      } catch MappingStoreError.importPreviewOutdated {
        await refreshAfterMappingConflict(mappingStore)
        mappingStoreError = String(localized: "The last import could not be undone.")
      } catch {
        mappingStoreError = String(
          localized: "The last import could not be undone."
        )
      }
    }
  }

  func exportConfiguration(to destinationURL: URL) {
    guard let mappingStore else {
      mappingStoreError = String(
        localized: "Gesture storage is unavailable."
      )
      return
    }

    isTransferringMappings = true
    mappingTransferMessage = nil
    let pendingSave = persistenceTask
    Task { @MainActor [weak self] in
      await pendingSave?.value
      guard let self else { return }
      do {
        try await mappingStore.exportConfiguration(
          settings: preferencesStore.configurationSnapshot(
            launchAtLoginEnabled: isLaunchAtLoginEnabled
          ),
          to: destinationURL
        )
        mappingStoreError = nil
        mappingTransferMessage = String(
          localized: "Configuration exported successfully."
        )
      } catch {
        mappingStoreError = String(
          localized: "Configuration could not be exported."
        )
      }
      isTransferringMappings = false
    }
  }

  func exportGesturePack(
    name: String,
    mappingIDs: Set<UUID>,
    to destinationURL: URL
  ) {
    guard let mappingStore else {
      mappingStoreError = String(
        localized: "Gesture storage is unavailable."
      )
      return
    }
    isTransferringMappings = true
    mappingTransferMessage = nil
    let pendingSave = persistenceTask
    Task { @MainActor [weak self] in
      await pendingSave?.value
      guard let self else { return }
      do {
        try await mappingStore.exportGesturePack(
          name: name,
          mappingIDs: mappingIDs,
          to: destinationURL
        )
        mappingStoreError = nil
        mappingTransferMessage = String(
          localized: "Gesture pack exported successfully."
        )
      } catch {
        mappingStoreError = String(
          localized: "Gesture pack could not be exported."
        )
      }
      isTransferringMappings = false
    }
  }

  private func applyImportedSettings(_ snapshot: AppSettingsSnapshot) {
    let previousLanguage = interfaceLanguage
    preferencesStore.applyConfigurationSnapshot(snapshot)

    isEnabled = preferencesStore.recognitionEnabled
    isOverlayEnabled = preferencesStore.overlayEnabled
    trailColor =
      preferencesStore.trailColor?.nsColor
      ?? .controlAccentColor
    interfaceAppearance = preferencesStore.interfaceAppearance
    interfaceLanguage = preferencesStore.interfaceLanguage
    languageRestartRequired =
      languageRestartRequired || previousLanguage != interfaceLanguage
    triggerButton = preferencesStore.triggerButton
    secondaryTriggerButton = preferencesStore.secondaryTriggerButton
    triggerDuration = preferencesStore.triggerDuration
    recognitionSensitivity = preferencesStore.recognitionSensitivity
    isFeedbackEnabled = preferencesStore.feedbackEnabled
    globalToggleShortcut = preferencesStore.globalToggleShortcut
    applicationExclusions = preferencesStore.applicationExclusions
    isTrackpadGestureEnabled = preferencesStore.trackpadGestureEnabled
    trackpadModifiers = preferencesStore.trackpadModifiers
    isHapticFeedbackEnabled = preferencesStore.hapticFeedbackEnabled
    isDiagnosticPersistenceEnabled =
      preferencesStore.diagnosticPersistenceEnabled
    diagnosticLogger.setPersistenceEnabled(
      isDiagnosticPersistenceEnabled
    )
    customActionPresets = preferencesStore.customActionPresets
    favoriteActionPresetIDs = preferencesStore.favoriteActionPresetIDs
    recentActionPresetIDs = preferencesStore.recentActionPresetIDs
    triggerConfigurationError = nil
    reconcileSecondaryTriggerConflict()

    eventTapManager.setEnabled(isEnabled && !isPracticingGesture)
    overlayController.eventSink.setEnabled(isOverlayEnabled)
    overlayController.setTrailColor(trailColor)
    overlayController.setFeedbackEnabled(isFeedbackEnabled)
    overlayController.setHapticFeedbackEnabled(
      isHapticFeedbackEnabled
    )
    eventTapManager.updateInputConfiguration(
      gestureInputConfiguration
    )
    eventTapManager.updateRecognitionSensitivity(
      recognitionSensitivity
    )
    eventTapManager.configureGlobalToggle(
      shortcut: globalToggleShortcut
    ) { [weak self] in
      Task { @MainActor [weak self] in
        self?.toggleEnabled()
      }
    }
    eventTapManager.updateApplicationExclusions(
      applicationExclusions
    )

    if let launchAtLoginEnabled = snapshot.launchAtLoginEnabled,
      launchAtLoginEnabled != isLaunchAtLoginEnabled,
      canChangeLaunchAtLogin
    {
      setLaunchAtLoginEnabled(launchAtLoginEnabled)
    }
  }

  @discardableResult
  private func mutateLibrary(
    _ mutation: (inout GestureLibrary) throws -> Void
  ) -> Bool {
    var library = GestureLibrary(database: database)
    do {
      try mutation(&library)
      return apply(library.database)
    } catch {
      mappingStoreError = String(
        localized: "Gesture changes could not be saved."
      )
      return false
    }
  }

  nonisolated static func mappingTriggerConflictsWithSecondary(
    _ triggerButton: GestureTriggerButton?,
    secondaryTriggerButton: GestureTriggerButton?
  ) -> Bool {
    guard let secondaryTriggerButton else { return false }
    return triggerButton == secondaryTriggerButton
  }

  private func mappingDraftSynchronizingApplicationGroup(
    _ draft: GestureMappingDraft
  ) -> GestureMappingDraft? {
    guard let groupID = draft.applicationGroupID else { return draft }
    guard
      let group = database.applicationGroups.first(where: {
        $0.id == groupID
      })
    else {
      return nil
    }
    var synchronized = draft
    synchronized.appScope = .only(group.bundleIdentifiers)
    return synchronized
  }

  private func moveApplication(
    _ bundleIdentifier: String,
    toGroupID groupID: UUID?,
    in database: inout GestureDatabase
  ) {
    let normalized = bundleIdentifier.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    guard !normalized.isEmpty else { return }

    for index in database.applicationGroups.indices {
      database.applicationGroups[index].bundleIdentifiers.removeAll {
        $0 == normalized
      }
    }
    if let groupID,
      let index = database.applicationGroups.firstIndex(where: {
        $0.id == groupID
      })
    {
      database.applicationGroups[index].bundleIdentifiers =
        normalizedBundleIdentifiers(
          database.applicationGroups[index].bundleIdentifiers
            + [normalized]
        )
    }
    synchronizeGroupScopes(in: &database)
  }

  private func synchronizeGroupScopes(
    in database: inout GestureDatabase
  ) {
    let groupsByID = Dictionary(
      uniqueKeysWithValues: database.applicationGroups.map {
        ($0.id, $0)
      }
    )
    for index in database.mappings.indices {
      guard
        let groupID = database.mappings[index].applicationGroupID,
        let group = groupsByID[groupID]
      else {
        continue
      }
      database.mappings[index].appScope = .only(
        group.bundleIdentifiers
      )
    }
  }

  private func normalizedBundleIdentifiers(
    _ bundleIdentifiers: [String]
  ) -> [String] {
    Array(
      Set(
        bundleIdentifiers.map {
          $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
      )
    ).sorted()
  }

  private func migrateLegacySidebarConfiguration(
    in loadedDatabase: GestureDatabase
  ) -> GestureDatabase {
    let legacyGroupNames = preferencesStore.gestureSidebarGroups
    let legacyApplications =
      preferencesStore.gestureSidebarApplications
    guard
      loadedDatabase.applicationGroups.isEmpty,
      !legacyGroupNames.isEmpty || !legacyApplications.isEmpty
    else {
      return loadedDatabase
    }

    var migrated = loadedDatabase
    migrated.managedApplicationBundleIdentifiers =
      normalizedBundleIdentifiers(legacyApplications)
    for name in legacyGroupNames {
      let normalizedName = name.trimmingCharacters(
        in: .whitespacesAndNewlines
      )
      guard !normalizedName.isEmpty else { continue }
      let group = GestureApplicationGroup(name: normalizedName)
      migrated.applicationGroups.append(group)
      for index in migrated.mappings.indices
      where migrated.mappings[index].category == normalizedName {
        migrated.mappings[index].applicationGroupID = group.id
        migrated.mappings[index].appScope = .only([])
        migrated.mappings[index].category = nil
      }
    }
    preferencesStore.clearGestureSidebarConfiguration()
    return migrated
  }

  static var incompatibleTriggerMessage: String {
    String(localized: "The selected trigger, input device and activation variant are incompatible.")
  }

  @discardableResult
  private func apply(_ updatedDatabase: GestureDatabase) -> Bool {
    guard !isReplacingMappings else { return false }
    guard let mappingStore else {
      diagnosticLogger.record(
        level: .error,
        category: "storage",
        name: "mapping_save_failed",
        metadata: ["reason": "store_unavailable"]
      )
      mappingStoreError = String(
        localized: "Gesture storage is unavailable."
      )
      return false
    }
    do {
      try mappingStore.validate(
        updatedDatabase, defaultTrigger: triggerButton, preserving: database)
    } catch MappingStoreError.incompatibleTrigger {
      mappingStoreError = Self.incompatibleTriggerMessage
      return false
    } catch {
      diagnosticLogger.record(
        level: .error,
        category: "storage",
        name: "mapping_save_failed",
        metadata: ["reason": "validation_failed"]
      )
      mappingStoreError = String(
        localized: "Gesture changes could not be saved."
      )
      return false
    }

    install(updatedDatabase)

    let revision = mappingRevision
    let previousTask = persistenceTask
    persistenceTask = Task { @MainActor [weak self] in
      await previousTask?.value
      do {
        try await mappingStore.save(updatedDatabase)
        self?.mappingWriteFailed = false
        self?.canUndoLastImport = false
        self?.diagnosticLogger.record(
          category: "storage",
          name: "mappings_saved",
          metadata: [
            "mapping_count": String(updatedDatabase.mappings.count)
          ]
        )
      } catch {
        guard let self, mappingRevision == revision else { return }
        if case MappingStoreError.saveConflict = error {
          // Only the last queued edit can advance the store's baseline.
          let wasReplacing = isReplacingMappings
          isReplacingMappings = true
          defer { isReplacingMappings = wasReplacing }
          await refreshAfterMappingConflict(mappingStore)
          mappingStoreError = String(
            localized: "The library changed elsewhere. Your edits were not saved. Please retry.")
        } else {
          let persistedDatabase = await mappingStore.currentDatabase()
          guard mappingRevision == revision else { return }
          install(persistedDatabase)
          mappingStoreError = String(localized: "Gesture changes could not be saved.")
        }
        mappingWriteFailed = true
        diagnosticLogger.record(
          level: .error,
          category: "storage",
          name: "mapping_save_failed",
          metadata: [
            "error_type": String(describing: type(of: error))
          ]
        )
      }
    }
    return true
  }

  @discardableResult
  private func applyScriptLibrary(
    _ updatedItems: [ScriptLibraryItem]
  ) -> Bool {
    guard let scriptLibraryStore else {
      scriptLibraryError = String(
        localized: "Script library storage is unavailable."
      )
      return false
    }
    do {
      try scriptLibraryStore.validate(updatedItems)
    } catch {
      scriptLibraryError = String(
        localized: "Script library changes could not be saved."
      )
      return false
    }

    userScriptLibrary = updatedItems
    scriptLibraryError = nil
    let previousTask = scriptLibraryPersistenceTask
    scriptLibraryPersistenceTask = Task { @MainActor [weak self] in
      await previousTask?.value
      do {
        try await scriptLibraryStore.save(updatedItems)
        self?.scriptWriteFailed = false
        self?.diagnosticLogger.record(
          category: "storage",
          name: "script_library_saved",
          metadata: ["item_count": String(updatedItems.count)]
        )
      } catch {
        guard let self, userScriptLibrary == updatedItems else {
          return
        }
        let persistedItems = await scriptLibraryStore.currentItems()
        guard userScriptLibrary == updatedItems else { return }
        scriptWriteFailed = true
        userScriptLibrary = persistedItems
        scriptLibraryError = String(
          localized: "Script library changes could not be saved."
        )
        diagnosticLogger.record(
          level: .error,
          category: "storage",
          name: "script_library_save_failed",
          metadata: [
            "error_type": String(describing: type(of: error))
          ]
        )
      }
    }
    return true
  }

  private func install(_ loadedDatabase: GestureDatabase, settings: AppSettingsSnapshot? = nil) {
    database = loadedDatabase
    mappings = loadedDatabase.mappings
    gestureApplicationGroups = loadedDatabase.applicationGroups
    managedApplicationBundleIdentifiers =
      loadedDatabase.managedApplicationBundleIdentifiers
    gestureConfigurationSets = loadedDatabase.configurationSets
    namedGestureActions = loadedDatabase.namedActions
    mappingCount = mappings.count
    mappingStoreError = nil
    if let settings {
      applyImportedSettings(settings)
    } else {
      reconcileSecondaryTriggerConflict()
    }
    publishSnapshot(loadedDatabase.compiledSnapshot)
  }

  private func handleEventTapState(_ state: EventTapManagerState) {
    eventTapState = state
    switch state {
    case .running:
      permissionState = permissionCoordinator.recordEventTapCreation(
        succeeded: true
      )
      eventTapManager.setEnabled(isEnabled && !isPracticingGesture)
    case .failedToCreateTap:
      permissionState = permissionCoordinator.recordEventTapCreation(
        succeeded: false
      )
    case .stopped, .starting:
      break
    }
    diagnosticLogger.record(
      level: state == .failedToCreateTap ? .error : .info,
      category: "permission",
      name: "event_tap_state_applied",
      metadata: permissionDiagnosticMetadata(
        state: permissionState
      )
    )
  }

  private func handleUpdateCheckResult(_ result: UpdateCheckResult) {
    availableGitHubRelease = nil
    updateProgress = nil
    switch result {
    case .upToDate:
      availableUpdate = nil
      updateState = .upToDate
      updateMessage = String(localized: "iGestures is up to date.")
    case .skipped(let version):
      availableUpdate = nil
      updateState = .skipped(version: version)
      updateMessage = String(
        format: String(localized: "Version %@ is currently skipped."),
        version
      )
    case .available(let update):
      availableUpdate = update
      updateState = .available(
        version: update.manifest.version
      )
      updateMessage = String(
        format: String(localized: "Version %@ is available."),
        update.manifest.version
      )
    case .rejected:
      availableUpdate = nil
      updateState = .failed
      updateMessage = String(
        localized:
          "The update check was rejected or could not be completed."
      )
    }
  }

  private func handleGitHubReleaseCheckResult(
    _ result: GitHubReleaseCheckResult
  ) {
    availableUpdate = nil
    updateProgress = nil
    switch result {
    case .upToDate:
      availableGitHubRelease = nil
      updateState = .upToDate
      updateMessage = String(localized: "iGestures is up to date.")
    case .skipped(let version):
      availableGitHubRelease = nil
      updateState = .skipped(version: version)
      updateMessage = String(
        format: String(localized: "Version %@ is currently skipped."),
        version
      )
    case .available(let release):
      availableGitHubRelease = release
      updateState = .available(version: release.version)
      updateMessage = String(
        format: String(localized: "Version %@ is available."),
        release.version
      )
    case .rejected:
      availableGitHubRelease = nil
      updateState = .failed
      updateMessage = String(
        localized:
          "The update check was rejected or could not be completed."
      )
    }
  }

  private func observeApplicationActivation() {
    applicationActivationTask = Task { @MainActor [weak self] in
      for await notification in NSWorkspace.shared.notificationCenter.notifications(
        named: NSWorkspace.didActivateApplicationNotification
      ) {
        guard !Task.isCancelled, let self else { return }
        if let application = notification.userInfo?[
          NSWorkspace.applicationUserInfoKey
        ] as? NSRunningApplication {
          updateFrontmostApplication(application)
        } else {
          refreshFrontmostApplication()
        }
      }
    }
  }

  private func observeApplicationLifecycle() {
    applicationLifecycleTask = Task { @MainActor [weak self] in
      for await _ in NotificationCenter.default.notifications(
        named: NSApplication.didBecomeActiveNotification
      ) {
        guard !Task.isCancelled, let self else { return }
        refreshPermissions()
        refreshLoginItemStatus()
      }
    }
  }

  private func refreshFrontmostApplication() {
    guard let application = NSWorkspace.shared.frontmostApplication
    else {
      return
    }
    updateFrontmostApplication(application)
  }

  private func databaseReferencesNamedAction(_ id: UUID) -> Bool {
    database.mappings.contains {
      action($0.action, referencesNamedAction: id)
        || $0.secondaryAction.map {
          action($0, referencesNamedAction: id)
        } == true
    }
      || database.namedActions.contains {
        $0.id != id && action($0.action, referencesNamedAction: id)
      }
  }

  private func action(
    _ action: GestureAction,
    referencesNamedAction id: UUID
  ) -> Bool {
    switch action {
    case .namedAction(let referencedID):
      return referencedID == id
    case .sequence(let sequence):
      if sequence.steps.contains(where: {
        self.action($0.action, referencesNamedAction: id)
      }) {
        return true
      }
      guard case .fallback(let fallback) = sequence.failurePolicy else {
        return false
      }
      return self.action(fallback, referencesNamedAction: id)
    default:
      return false
    }
  }

  private func updateFrontmostApplication(
    _ application: NSRunningApplication
  ) {
    guard
      application.bundleIdentifier != Bundle.main.bundleIdentifier
    else {
      return
    }
    if currentApplicationName != application.localizedName {
      currentApplicationName = application.localizedName
    }
    if currentApplicationBundleIdentifier != application.bundleIdentifier {
      currentApplicationBundleIdentifier = application.bundleIdentifier
    }
  }

  private var gestureInputConfiguration: GestureInputConfiguration {
    GestureInputConfiguration(
      triggerButton: triggerButton,
      secondaryTriggerButton: secondaryTriggerButton,
      triggerDuration: triggerDuration,
      isTrackpadGestureEnabled: isTrackpadGestureEnabled,
      trackpadModifiers: trackpadModifiers
    )
  }

  private func reconcileSecondaryTriggerConflict() {
    guard
      let secondaryTriggerButton,
      mappings.contains(where: {
        $0.triggerButton == secondaryTriggerButton
      })
    else {
      return
    }
    self.secondaryTriggerButton = nil
    preferencesStore.setSecondaryTriggerButton(nil)
    triggerConfigurationError = String(
      localized:
        "The saved secondary trigger conflicted with a gesture and was disabled."
    )
    eventTapManager.updateInputConfiguration(
      gestureInputConfiguration
    )
  }
}

extension GestureTrailColor {
  fileprivate var nsColor: NSColor {
    NSColor(
      srgbRed: red,
      green: green,
      blue: blue,
      alpha: 1
    )
  }
}
