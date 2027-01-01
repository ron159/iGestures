import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSidebarMetrics {
  static let width: CGFloat = 232
  static let minimumWorkspaceWidth: CGFloat = 664
}

struct SettingsRootView: View {
  static let minimumContentSize = NSSize(width: 900, height: 600)

  static func usesSplitView(
    on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
  ) -> Bool {
    // NavigationSplitView can repeatedly invalidate window constraints on macOS 27.0.x.
    if version.majorVersion == 27 && version.minorVersion == 0 { return false }
    return version.majorVersion >= 26
  }

  let model: AppModel

  func makeHostingController(for window: NSWindow) -> NSHostingController<Self> {
    let controller = NSHostingController(rootView: self)
    // Give the split view a layout area before AppKit attaches it to the window.
    controller.view.frame = window.contentLayoutRect
    return controller
  }

  var body: some View {
    GesturesSettingsView(model: model)
      // The hosting controller derives the window minimum from these bounds.
      .frame(
        minWidth: Self.minimumContentSize.width,
        idealWidth: 1_100,
        maxWidth: .infinity,
        minHeight: Self.minimumContentSize.height,
        idealHeight: 700,
        maxHeight: .infinity
      )
      .preferredColorScheme(
        model.interfaceAppearance.preferredColorScheme
      )
  }
}

struct GeneralSettingsView: View {
  @ObservedObject var model: AppModel
  @State private var isPracticePresented = false

  var body: some View {
    Form {
      Section(String(localized: "General")) {
        Toggle(
          String(localized: "Enable gesture recognition"),
          isOn: Binding(
            get: { model.isEnabled },
            set: { _ in model.toggleEnabled() }
          )
        )

        Toggle(
          String(localized: "Show Gesture Trail"),
          isOn: Binding(
            get: { model.isOverlayEnabled },
            set: { model.setOverlayEnabled($0) }
          )
        )

        Toggle(
          String(localized: "Show Recognition Feedback"),
          isOn: Binding(
            get: { model.isFeedbackEnabled },
            set: { model.setFeedbackEnabled($0) }
          )
        )

        Picker(
          String(localized: "Recognition Sensitivity"),
          selection: Binding(
            get: { model.recognitionSensitivity },
            set: { model.setRecognitionSensitivity($0) }
          )
        ) {
          Text(String(localized: "Loose"))
            .tag(RecognitionSensitivity.loose)
          Text(String(localized: "Standard"))
            .tag(RecognitionSensitivity.standard)
          Text(String(localized: "Strict"))
            .tag(RecognitionSensitivity.strict)
        }

        HStack(alignment: .center, spacing: 12) {
          Text(String(localized: "Global Enable Shortcut"))
            .lineLimit(1)
          Spacer(minLength: 12)
          ShortcutRecorderView(
            shortcut: Binding(
              get: { model.globalToggleShortcut },
              set: { model.setGlobalToggleShortcut($0) }
            ),
            model: model
          )
          .frame(width: 120, height: 24)
        }

        if let conflict = SystemShortcutConflictDetector().conflict(
          for: model.globalToggleShortcut
        ) {
          Text(conflict.localizedDescription)
            .foregroundStyle(.orange)
        }
      }

      Section(String(localized: "Personalization")) {
        ColorPicker(
          String(localized: "Gesture Trail Color"),
          selection: Binding(
            get: { Color(nsColor: model.trailColor) },
            set: { model.setTrailColor(NSColor($0)) }
          ),
          supportsOpacity: false
        )
        .disabled(!model.isOverlayEnabled)

        Picker(
          String(localized: "Appearance"),
          selection: Binding(
            get: { model.interfaceAppearance },
            set: { model.setInterfaceAppearance($0) }
          )
        ) {
          Text(String(localized: "Follow System"))
            .tag(InterfaceAppearance.system)
          Text(String(localized: "Light"))
            .tag(InterfaceAppearance.light)
          Text(String(localized: "Dark"))
            .tag(InterfaceAppearance.dark)
        }

        ApplicationIconPicker(model: model)
      }

      Section(String(localized: "Language")) {
        Picker(
          String(localized: "Language"),
          selection: Binding(
            get: { model.interfaceLanguage },
            set: { model.setInterfaceLanguage($0) }
          )
        ) {
          Text(String(localized: "Follow System"))
            .tag(InterfaceLanguage.system)
          Text(String(localized: "English"))
            .tag(InterfaceLanguage.english)
          Text(String(localized: "Simplified Chinese"))
            .tag(InterfaceLanguage.simplifiedChinese)
        }

        if model.languageRestartRequired {
          Text(
            String(
              localized:
                "Restart iGestures to apply the language change."
            )
          )
          .foregroundStyle(.secondary)
        }
      }

      Section(String(localized: "Gesture Trigger")) {
        Text(
          String(
            localized:
              "Hold the primary trigger to draw. Add a secondary trigger for higher-priority actions."
          )
        )
        .foregroundStyle(.secondary)

        LabeledContent(String(localized: "Primary Trigger")) {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
              primaryTriggerPicker
              primaryTriggerRecorder
            }
            VStack(alignment: .trailing, spacing: 8) {
              primaryTriggerPicker
              primaryTriggerRecorder
            }
          }
        }

        LabeledContent(String(localized: "Secondary Trigger")) {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
              secondaryTriggerPicker
              secondaryTriggerRecorder
            }
            VStack(alignment: .trailing, spacing: 8) {
              secondaryTriggerPicker
              secondaryTriggerRecorder
            }
          }
        }

        LabeledContent(String(localized: "Trigger Hold Duration")) {
          triggerDurationStepper
            .help(
              String(
                localized:
                  "Tracking starts after this hold duration or enough movement. Releasing without enough movement keeps the normal click."
              )
            )
        }

        if let error = model.triggerConfigurationError {
          Label(error, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.orange)
        }
      }

      Section(String(localized: "System")) {
        Toggle(
          String(localized: "Enable Trackpad Modifier Gestures"),
          isOn: Binding(
            get: { model.isTrackpadGestureEnabled },
            set: { model.setTrackpadGestureEnabled($0) }
          )
        )

        if model.isTrackpadGestureEnabled {
          Picker(
            String(localized: "Trackpad Modifiers"),
            selection: Binding(
              get: { model.trackpadModifiers },
              set: { model.setTrackpadModifiers($0) }
            )
          ) {
            Text(String(localized: "Control + Option"))
              .tag(UInt64(0x4_0000 | 0x8_0000))
            Text(String(localized: "Command + Option"))
              .tag(UInt64(0x10_0000 | 0x8_0000))
            Text(String(localized: "Control + Command"))
              .tag(UInt64(0x4_0000 | 0x10_0000))
          }
        }

        Toggle(
          String(localized: "Haptic Feedback"),
          isOn: Binding(
            get: { model.isHapticFeedbackEnabled },
            set: { model.setHapticFeedbackEnabled($0) }
          )
        )

        Toggle(
          String(localized: "Launch at Login"),
          isOn: Binding(
            get: { model.isLaunchAtLoginEnabled },
            set: { model.setLaunchAtLoginEnabled($0) }
          )
        )
        .disabled(!model.canChangeLaunchAtLogin)

        if model.loginItemState == .requiresApproval {
          LabeledContent(String(localized: "Launch at Login")) {
            Button(String(localized: "Open System Settings")) {
              model.openLoginItemSettings()
            }
          }
          Text(
            String(
              localized:
                "Launch at login requires approval in System Settings."
            )
          )
          .foregroundStyle(.secondary)
        } else if model.loginItemState == .notFound {
          Text(
            String(
              localized:
                "macOS could not find the login item. Turn on Launch at Login to register it."
            )
          )
          .foregroundStyle(.secondary)
        }

        if let error = model.loginItemError {
          Text(error)
            .foregroundStyle(.red)
        }
      }

      Section(String(localized: "Getting Started")) {
        adaptiveControlGroup {
          Button(String(localized: "Practice Gestures")) {
            isPracticePresented = true
          }
          Button(String(localized: "Open Setup Guide")) {
            model.reopenOnboarding()
          }
        }
      }

    }
    .formStyle(.grouped)
    .modifier(AdaptiveLegacyFormPadding())
    .onAppear {
      model.refreshLoginItemStatus()
    }
    .sheet(isPresented: $isPracticePresented) {
      GesturePracticeSettingsSheet()
    }
  }

  private var primaryTriggerPicker: some View {
    Picker(
      String(localized: "Primary Trigger"),
      selection: Binding(
        get: { model.triggerButton },
        set: { model.setTriggerButton($0) }
      )
    ) {
      ForEach(GestureTriggerButton.commonPresets) { button in
        Text(button.localizedName).tag(button)
      }
      if !GestureTriggerButton.commonPresets.contains(
        model.triggerButton
      ) {
        Text(model.triggerButton.localizedName)
          .tag(model.triggerButton)
      }
    }
    .labelsHidden()
    .pickerStyle(.menu)
    .frame(width: 165, alignment: .trailing)
  }

  private var primaryTriggerRecorder: some View {
    TriggerButtonRecorderView(model: model) {
      model.setTriggerButton($0)
    }
    .frame(width: 170, alignment: .trailing)
  }

  private var secondaryTriggerPicker: some View {
    Picker(
      String(localized: "Secondary Trigger"),
      selection: Binding(
        get: { model.secondaryTriggerButton },
        set: { model.setSecondaryTriggerButton($0) }
      )
    ) {
      Text(String(localized: "Disabled"))
        .tag(GestureTriggerButton?.none)
      ForEach(availableSecondaryTriggerButtons) { button in
        Text(button.localizedName)
          .tag(GestureTriggerButton?.some(button))
      }
    }
    .labelsHidden()
    .pickerStyle(.menu)
    .frame(width: 165, alignment: .trailing)
  }

  private var secondaryTriggerRecorder: some View {
    TriggerButtonRecorderView(model: model) {
      model.setSecondaryTriggerButton($0)
    }
    .frame(width: 170, alignment: .trailing)
  }

  private var triggerDurationStepper: some View {
    Stepper(
      value: Binding(
        get: { model.triggerDuration },
        set: { model.setTriggerDuration($0) }
      ),
      in: triggerDurationRange,
      step: 0.05
    ) {
      Text(triggerDurationLabel(model.triggerDuration))
        .numericIndicator(model.triggerDuration)
    }
  }

  private var triggerDurationRange: ClosedRange<TimeInterval> {
    let minimum = GestureInputConfiguration.minimumTriggerDuration
    let maximum = GestureInputConfiguration.maximumTriggerDuration
    return minimum...maximum
  }

  private var availableSecondaryTriggerButtons: [GestureTriggerButton] {
    var buttons = GestureTriggerButton.commonPresets.filter { button in
      button != model.triggerButton
        && !model.mappings.contains {
          $0.triggerButton == button
        }
    }
    if let current = model.secondaryTriggerButton,
      !buttons.contains(current)
    {
      buttons.append(current)
    }
    return buttons
  }

  private func triggerDurationLabel(_ duration: TimeInterval) -> String {
    guard duration > 0 else {
      return String(localized: "No Delay")
    }
    return String(
      format: String(localized: "%.2f seconds"),
      duration
    )
  }

  private func adaptiveControlGroup<Content: View>(
    @ViewBuilder content: () -> Content
  ) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        content()
      }
      VStack(alignment: .trailing, spacing: 8) {
        content()
      }
    }
  }
}

private struct ApplicationIconPicker: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.appearsActive) private var appearsActive
  @Namespace private var selection
  @ObservedObject var model: AppModel

  private let columns = [
    GridItem(
      .adaptive(minimum: 82, maximum: 96),
      spacing: 12
    )
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(String(localized: "Application Icon"))

      LazyVGrid(
        columns: columns,
        alignment: .leading,
        spacing: 12
      ) {
        ForEach(ApplicationIconChoice.allCases) { icon in
          iconButton(icon)
        }
      }

      Text(
        String(
          localized:
            "Changes the icon shown in the Dock and app switcher immediately."
        )
      )
      .font(.caption)
      .foregroundStyle(.secondary)

      if let error = model.applicationIconError {
        Label(error, systemImage: "exclamationmark.triangle.fill")
          .font(.caption)
          .foregroundStyle(.red)
      }
    }
    .padding(.vertical, 4)
  }

  private func iconButton(
    _ icon: ApplicationIconChoice
  ) -> some View {
    let isSelected = model.applicationIcon == icon

    return Button {
      withAnimation(reduceMotion || !appearsActive ? nil : .snappy(duration: 0.26)) {
        model.setApplicationIcon(icon)
      }
    } label: {
      VStack(spacing: 6) {
        ZStack(alignment: .bottomTrailing) {
          Group {
            if let image = model.applicationIconImage(for: icon) {
              Image(nsImage: image)
                .resizable()
                .interpolation(.high)
            } else {
              Image(systemName: "app.dashed")
                .resizable()
                .scaledToFit()
                .padding(14)
                .foregroundStyle(.secondary)
            }
          }
          .frame(width: 64, height: 64)

          if isSelected {
            Image(systemName: "checkmark.circle.fill")
              .symbolRenderingMode(.palette)
              .foregroundStyle(.white, .tint)
              .background(Circle().fill(.background))
              .transition(reduceMotion ? .opacity : .scale(scale: 0.65).combined(with: .opacity))
              .adaptiveWindowFocusOpacity()
              .accessibilityHidden(true)
          }
        }

        Text(icon.localizedName)
          .font(.caption)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity)
      .padding(8)
      .modifier(IconChoiceTileStyle(isSelected: isSelected, selection: selection))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(icon.localizedName)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

extension ApplicationIconChoice {
  fileprivate var localizedName: String {
    switch self {
    case .systemDefault:
      String(localized: "Default")
    case .lightWave:
      String(localized: "Warm Greeting")
    case .gestureRunner:
      String(localized: "Gesture Runner")
    case .gestureThinker:
      String(localized: "Clever Gesture")
    case .purpleMouse:
      String(localized: "Purple Mouse")
    }
  }
}

struct AboutSettingsView: View {
  @ObservedObject var model: AppModel

  var body: some View {
    Form {
      Section {
        HStack(alignment: .top, spacing: 18) {
          Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityHidden(true)

          VStack(alignment: .leading, spacing: 6) {
            Text("iGestures")
              .font(.title.bold())
            Text(versionText)
              .font(.callout)
              .foregroundStyle(.secondary)
            Text(
              String(
                localized:
                  "iGestures is a native macOS mouse gesture app for turning simple gestures into shortcuts, window actions, app launches, and automations."
              )
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          }
        }
        .padding(.vertical, 8)
      }

      Section(String(localized: "Links")) {
        aboutLink(
          title: String(localized: "Official Website"),
          detail: "igestures.techkoala.net",
          systemImage: "globe",
          destination: websiteURL
        )
        aboutLink(
          title: String(localized: "GitHub"),
          detail: "github.com/ron159/iGestures",
          systemImage: "chevron.left.forwardslash.chevron.right",
          destination: githubURL
        )
      }

      Section(String(localized: "Software Update")) {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            updateButtons
          }
          VStack(alignment: .leading, spacing: 8) {
            updateButtons
          }
        }

        if case .downloading = model.updateState {
          if let fraction = model.updateProgress?.fractionCompleted {
            ProgressView(value: fraction)
              .accessibilityLabel(
                String(localized: "Downloading update")
              )
          } else {
            ProgressView()
              .controlSize(.small)
              .accessibilityLabel(
                String(localized: "Downloading update")
              )
          }
        } else if case .installing = model.updateState {
          ProgressView()
            .controlSize(.small)
            .accessibilityLabel(
              String(localized: "Installing update")
            )
        }

        if let updateMessage = model.updateMessage {
          Text(updateMessage)
            .foregroundStyle(
              model.updateState == .failed
                ? Color.red
                : Color.secondary
            )
        }
      }
    }
    .formStyle(.grouped)
    .modifier(AdaptiveLegacyFormPadding())
  }

  @ViewBuilder
  private var updateButtons: some View {
    Button(String(localized: "Check for Updates")) {
      model.checkForUpdates(manual: true)
    }
    .disabled(
      model.updateState == .checking
        || isUpdateOperationInProgress
    )

    if shouldShowUpdateActions {
      Button(String(localized: "Skip This Version")) {
        model.skipAvailableUpdate()
      }
      if model.canInstallAvailableUpdate {
        Button(String(localized: "Install and Restart")) {
          model.installAvailableUpdate()
        }
        .buttonStyle(.borderedProminent)
      } else if model.canDownloadAvailableGitHubUpdate {
        Button(String(localized: "Install and Restart")) {
          model.installAvailableGitHubUpdate()
        }
        .buttonStyle(.borderedProminent)
      } else if model.canOpenAvailableGitHubRelease {
        Button(String(localized: "View Release")) {
          model.openAvailableGitHubRelease()
        }
        .buttonStyle(.borderedProminent)
      }
    }
  }

  private func aboutLink(
    title: String,
    detail: String,
    systemImage: String,
    destination: URL
  ) -> some View {
    Link(destination: destination) {
      HStack(spacing: 12) {
        Image(systemName: systemImage)
          .font(.title3)
          .frame(width: 26)
          .foregroundStyle(.tint)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .foregroundStyle(.primary)
          Text(detail)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Image(systemName: "arrow.up.right")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var versionText: String {
    let version =
      Bundle.main.object(
        forInfoDictionaryKey: "CFBundleShortVersionString"
      ) as? String ?? "—"
    let build =
      Bundle.main.object(
        forInfoDictionaryKey: "CFBundleVersion"
      ) as? String ?? "—"
    return String(
      format: String(localized: "Version %@ (%@)"),
      version,
      build
    )
  }

  private var isUpdateOperationInProgress: Bool {
    switch model.updateState {
    case .downloading, .installing:
      true
    default:
      false
    }
  }

  private var shouldShowUpdateActions: Bool {
    guard model.hasAvailableUpdate else { return false }
    return switch model.updateState {
    case .available, .failed:
      true
    default:
      false
    }
  }

  private var websiteURL: URL {
    URL(string: "https://igestures.techkoala.net/")!
  }

  private var githubURL: URL {
    URL(string: "https://github.com/ron159/iGestures")!
  }
}

struct AdvancedSettingsView: View {
  @ObservedObject var model: AppModel
  @ObservedObject private var diagnosticsState: GestureDiagnosticsState
  @State private var isDiagnosticsExpanded = false
  @State private var isConfirmingUndo = false
  @State private var isScriptLibraryPresented = false
  @State private var isConfigurationSetsPresented = false
  @State private var isNamedActionsPresented = false

  init(model: AppModel) {
    _model = ObservedObject(wrappedValue: model)
    _diagnosticsState = ObservedObject(
      wrappedValue: model.diagnosticsState
    )
  }

  var body: some View {
    Form {
      Section(String(localized: "Configuration")) {
        LabeledContent(String(localized: "Stored Gestures")) {
          Text(
            String(
              format: String(localized: "%d gestures loaded"),
              model.mappingCount
            )
          )
          .numericIndicator(model.mappingCount)
        }

        if !model.applicationExclusions.isEmpty {
          LabeledContent(String(localized: "Excluded Applications")) {
            VStack(alignment: .trailing, spacing: 6) {
              ForEach(
                model.applicationExclusions.sorted { $0.id < $1.id }
              ) { rule in
                HStack {
                  Text(exclusionSummary(rule))
                    .font(.callout)
                  Button {
                    model.removeApplicationExclusion(rule)
                  } label: {
                    Image(systemName: "xmark.circle.fill")
                  }
                  .buttonStyle(.borderless)
                  .help(String(localized: "Remove Application"))
                  .accessibilityLabel(
                    String(
                      format: String(localized: "Remove %@"),
                      exclusionSummary(rule)
                    )
                  )
                }
              }
            }
          }
        }

        adaptiveControlGroup {
          Button(String(localized: "Import…")) {
            chooseImportFile()
          }
          Button(String(localized: "Export…")) {
            chooseExportFile()
          }
          Button(String(localized: "Undo Import")) {
            isConfirmingUndo = true
          }
          .disabled(!model.canUndoLastImport)
          .confirmationDialog(
            String(localized: "Restore the library from before the import?"),
            isPresented: $isConfirmingUndo, titleVisibility: .visible
          ) {
            Button(String(localized: "Undo Import"), role: .destructive) {
              model.undoLastImport()
            }
          } message: {
            Text(
              String(
                localized:
                  "This restores the entire library. If settings were imported, any later settings changes will also be replaced."
              ))
          }
        }
        .disabled(model.isTransferringMappings)

        if model.isTransferringMappings {
          ProgressView()
            .controlSize(.small)
        } else if let message = model.mappingTransferMessage {
          Text(message)
            .foregroundStyle(.secondary)
        }

        if let error = model.mappingStoreError {
          Label(error, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
        }
      }

      Section(String(localized: "Automation")) {
        Text(
          String(
            localized:
              "Manage reusable scripts for gesture actions in one place."
          )
        )
        .foregroundStyle(.secondary)

        Button {
          isScriptLibraryPresented = true
        } label: {
          Label(
            String(localized: "Manage Scripts…"),
            systemImage: "books.vertical"
          )
        }

        Button {
          isConfigurationSetsPresented = true
        } label: {
          Label(
            String(localized: "Manage Configuration Sets…"),
            systemImage: "square.stack.3d.up"
          )
        }

        Button {
          isNamedActionsPresented = true
        } label: {
          Label(
            String(localized: "Manage Named Actions…"),
            systemImage: "bolt.badge.clock"
          )
        }
      }

      Section {
        DisclosureGroup(
          isExpanded: $isDiagnosticsExpanded
        ) {
          VStack(alignment: .leading, spacing: 12) {
            LabeledContent(String(localized: "Gesture Engine")) {
              Text(eventTapStatus)
            }

            Toggle(
              String(localized: "Keep diagnostics after quitting"),
              isOn: Binding(
                get: { model.isDiagnosticPersistenceEnabled },
                set: { model.setDiagnosticPersistenceEnabled($0) }
              )
            )

            Text(
              String(
                localized:
                  "Diagnostic reports exclude raw gesture paths, typed text, URLs, file paths, and script content."
              )
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            Button {
              chooseDiagnosticExportFile()
            } label: {
              Label(
                String(localized: "Export Diagnostic Report…"),
                systemImage: "square.and.arrow.up"
              )
            }

            if let message = model.diagnosticExportMessage {
              Text(message)
                .foregroundStyle(.secondary)
            }

            if diagnosticsState.records.isEmpty {
              Text(String(localized: "No recent gesture diagnostics."))
                .foregroundStyle(.secondary)
            } else {
              GroupBox(String(localized: "Recent Gesture Diagnostics")) {
                VStack(alignment: .leading, spacing: 6) {
                  ForEach(diagnosticsState.records.suffix(8).reversed()) {
                    record in
                    HStack {
                      Text(record.timestamp, style: .time)
                        .numericIndicator(record.timestamp)
                        .foregroundStyle(.secondary)
                      Text(record.summary)
                      Spacer()
                      if record.detail != nil {
                        Button(String(localized: "Inspect…")) {
                          model.gestureHelpPage = .diagnostics
                          model.showGestureHelp?()
                        }
                      }
                    }
                    .accessibilityElement(children: .combine)
                  }
                  HStack {
                    Spacer()
                    Button(String(localized: "Clear Diagnostics")) {
                      model.clearDiagnostics()
                    }
                  }
                }
              }
            }
          }
          .padding(.top, 8)
        } label: {
          Label(
            String(localized: "Advanced Diagnostics"),
            systemImage: "stethoscope"
          )
        }
      }
    }
    .formStyle(.grouped)
    .modifier(AdaptiveLegacyFormPadding())
    .onAppear {
      if model.eventTapState == .failedToCreateTap {
        isDiagnosticsExpanded = true
      }
    }
    .onChange(of: model.eventTapState) {
      if model.eventTapState == .failedToCreateTap {
        isDiagnosticsExpanded = true
      }
    }
    .sheet(
      isPresented: Binding(
        get: { model.pendingImportPreview != nil },
        set: {
          if !$0 {
            model.cancelPendingImport()
          }
        }
      )
    ) {
      if let preview = model.pendingImportPreview {
        MappingImportPreviewView(
          preview: preview,
          onCancel: model.cancelPendingImport,
          onMerge: {
            model.performPendingImport(mode: .merge)
          },
          onReplace: {
            model.performPendingImport(mode: .replace)
          }
        )
      }
    }
    .sheet(isPresented: $isScriptLibraryPresented) {
      ScriptLibraryView(model: model)
        .frame(
          minWidth: 620,
          idealWidth: 760,
          maxWidth: 900,
          minHeight: 480,
          idealHeight: 620,
          maxHeight: 760
        )
    }
    .sheet(isPresented: $isConfigurationSetsPresented) {
      GestureConfigurationSetsView(model: model)
    }
    .sheet(isPresented: $isNamedActionsPresented) {
      NamedGestureActionsView(model: model)
    }
  }

  private var eventTapStatus: String {
    switch model.eventTapState {
    case .stopped:
      String(localized: "Stopped")
    case .starting:
      String(localized: "Starting")
    case .running:
      String(localized: "Running")
    case .failedToCreateTap:
      String(localized: "Unavailable")
    }
  }

  private func chooseImportFile() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json, .iGesturesPack]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.message = String(
      localized:
        "Choose an iGestures configuration or .igesturespack to import."
    )
    guard panel.runModal() == .OK, let url = panel.url else {
      return
    }
    model.prepareMappingImport(from: url)
  }

  private func chooseExportFile() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.nameFieldStringValue = "iGestures-configuration.json"
    panel.message = String(
      localized:
        "Choose where to export gestures and app settings."
    )
    guard panel.runModal() == .OK, let url = panel.url else {
      return
    }
    model.exportConfiguration(to: url)
  }

  private func chooseDiagnosticExportFile() {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    panel.nameFieldStringValue =
      "iGestures-diagnostics-\(formatter.string(from: Date())).json"
    panel.message = String(
      localized: "Choose where to export the diagnostic report."
    )
    guard panel.runModal() == .OK, let url = panel.url else {
      return
    }
    model.exportDiagnostics(to: url)
  }

  private func exclusionSummary(
    _ rule: ApplicationExclusionRule
  ) -> String {
    let applicationName =
      ApplicationMetadataCache.shared.metadata(
        for: rule.bundleIdentifier
      )?.displayName
      ?? rule.bundleIdentifier
    guard let triggerButton = rule.triggerButton else {
      return applicationName
    }
    return "\(applicationName) · \(triggerButton.localizedName)"
  }

  private func adaptiveControlGroup<Content: View>(
    @ViewBuilder content: () -> Content
  ) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        content()
      }
      VStack(alignment: .trailing, spacing: 8) {
        content()
      }
    }
  }
}

private struct GesturePracticeSettingsSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var presetID = GesturePresetLibrary.builtIn[0].id
  @State private var succeeded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(String(localized: "Practice Gestures"))
        .font(.title2)
        .fontWeight(.semibold)
      Text(
        String(
          localized:
            "Practice recognition without running the configured action."
        )
      )
      .foregroundStyle(.secondary)
      Picker(String(localized: "Gesture"), selection: $presetID) {
        ForEach(GesturePresetLibrary.builtIn) { preset in
          Text(preset.name).tag(preset.id)
        }
      }
      HStack(spacing: 18) {
        GestureTemplatePreview(template: preset.template)
          .frame(width: 120, height: 120)
          .accessibilityHidden(true)
        GesturePracticePad(
          template: preset.template,
          succeeded: $succeeded
        )
        .frame(width: 340, height: 260)
      }
      Text(
        succeeded
          ? String(localized: "Practice passed.")
          : String(localized: "Draw the selected gesture to test it.")
      )
      .foregroundStyle(succeeded ? .green : .secondary)
      HStack {
        Spacer()
        Button(String(localized: "Done")) {
          dismiss()
        }
        .adaptiveGlassButtonStyle(prominent: true)
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(24)
    .frame(width: 540)
    .onChange(of: presetID) {
      succeeded = false
    }
  }

  private var preset: GesturePreset {
    GesturePresetLibrary.builtIn.first {
      $0.id == presetID
    } ?? GesturePresetLibrary.builtIn[0]
  }
}

private struct GestureConfigurationSetsView: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var model: AppModel
  @State private var isAdding = false
  @State private var newName = ""

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(String(localized: "Configuration Sets"))
          .font(.title2.bold())
        Spacer()
        Button {
          newName = ""
          isAdding = true
        } label: {
          Label(String(localized: "Add"), systemImage: "plus")
        }
        .adaptiveGlassButtonStyle()
      }
      .padding(20)

      if !LiquidGlassStyle.isAvailable {
        Divider()
      }

      if model.gestureConfigurationSets.isEmpty {
        ContentUnavailableView(
          String(localized: "No Configuration Sets"),
          systemImage: "square.stack.3d.up",
          description: Text(
            String(
              localized:
                "Create named sets such as Work, Home, or Presentation, then assign gestures to them."
            )
          )
        )
      } else {
        List {
          ForEach(model.gestureConfigurationSets) { item in
            HStack(spacing: 12) {
              Toggle(
                "",
                isOn: Binding(
                  get: { item.isEnabled },
                  set: {
                    model.updateGestureConfigurationSet(
                      id: item.id,
                      isEnabled: $0
                    )
                  }
                )
              )
              .labelsHidden()

              TextField(
                String(localized: "Configuration Set Name"),
                text: Binding(
                  get: { item.name },
                  set: {
                    model.updateGestureConfigurationSet(
                      id: item.id,
                      name: $0
                    )
                  }
                )
              )

              Button(String(localized: "Activate")) {
                _ = model.activateGestureConfigurationSet(
                  named: item.name
                )
              }

              Button(role: .destructive) {
                model.deleteGestureConfigurationSet(id: item.id)
              } label: {
                Image(systemName: "trash")
              }
              .buttonStyle(.borderless)
            }
          }
        }
      }

      if !LiquidGlassStyle.isAvailable {
        Divider()
      }
      HStack {
        Text(
          String(
            localized:
              "Activating a set enables it and disables the other named sets. Unassigned gestures stay active."
          )
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        Spacer()
        Button(String(localized: "Done")) {
          dismiss()
        }
        .adaptiveGlassButtonStyle(prominent: true)
        .keyboardShortcut(.defaultAction)
      }
      .padding(20)
    }
    .frame(width: 680, height: 480)
    .alert(
      String(localized: "New Configuration Set"),
      isPresented: $isAdding
    ) {
      TextField(
        String(localized: "Configuration Set Name"),
        text: $newName
      )
      Button(String(localized: "Cancel"), role: .cancel) {}
      Button(String(localized: "Add")) {
        _ = model.addGestureConfigurationSet(newName)
      }
      .disabled(
        newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      )
    }
  }
}

private struct NamedGestureActionsView: View {
  private struct EditorItem: Identifiable {
    let id: UUID
  }

  @Environment(\.dismiss) private var dismiss
  @ObservedObject var model: AppModel
  @State private var editorItem: EditorItem?

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(String(localized: "Named Actions"))
          .font(.title2.bold())
        Spacer()
        Button {
          let number = model.namedGestureActions.count + 1
          if let id = model.addNamedGestureAction(
            name: String(
              format: String(localized: "Named Action %d"),
              number
            ),
            action: .window(.leftHalf)
          ) {
            editorItem = EditorItem(id: id)
          }
        } label: {
          Label(String(localized: "Add"), systemImage: "plus")
        }
        .adaptiveGlassButtonStyle()
      }
      .padding(20)

      if !LiquidGlassStyle.isAvailable {
        Divider()
      }

      if model.namedGestureActions.isEmpty {
        ContentUnavailableView(
          String(localized: "No Named Actions"),
          systemImage: "bolt.badge.clock",
          description: Text(
            String(
              localized:
                "Create one reusable action, then reference it from multiple gestures."
            )
          )
        )
      } else {
        List {
          ForEach(model.namedGestureActions) { item in
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 12) {
                Toggle(
                  String(localized: "Enabled"),
                  isOn: Binding(
                    get: { item.isEnabled },
                    set: { update(item, isEnabled: $0) }
                  )
                )
                .toggleStyle(.switch)

                TextField(
                  String(localized: "Named Action"),
                  text: Binding(
                    get: { item.name },
                    set: {
                      update(item, name: $0)
                    }
                  )
                )
                Text(GestureActionSummary.text(for: item.action))
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                Button(String(localized: "Edit Action")) {
                  editorItem = EditorItem(id: item.id)
                }
                Button(role: .destructive) {
                  model.deleteNamedGestureAction(id: item.id)
                } label: {
                  Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
              }

              Toggle(
                String(localized: "Allow this safe action in App Intents"),
                isOn: Binding(
                  get: { item.allowsAppIntent },
                  set: { update(item, allowsAppIntent: $0) }
                )
              )
              .disabled(!item.isEnabled || !item.action.isSafeForAppIntent)
              .help(
                String(
                  localized:
                    "Scripts, typed text, file paths, keyboard injection, application menus, and Apple Shortcuts are never exposed."
                )
              )
            }
            .padding(.vertical, 4)
          }
        }
      }

      if !LiquidGlassStyle.isAvailable {
        Divider()
      }
      HStack {
        Text(
          String(
            localized:
              "Named actions are expanded into the immutable recognition snapshot. Cycles are rejected."
          )
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        Spacer()
        Button(String(localized: "Done")) {
          dismiss()
        }
        .adaptiveGlassButtonStyle(prominent: true)
        .keyboardShortcut(.defaultAction)
      }
      .padding(20)
    }
    .frame(width: 760, height: 520)
    .sheet(item: $editorItem) { editorItem in
      if let item = model.namedGestureActions.first(where: {
        $0.id == editorItem.id
      }) {
        GestureActionEditorSheet(
          action: item.action,
          model: model,
          onClose: { self.editorItem = nil }
        ) {
          update(item, action: $0)
        }
      }
    }
  }

  private func update(
    _ item: NamedGestureAction,
    name: String? = nil,
    action: GestureAction? = nil,
    isEnabled: Bool? = nil,
    allowsAppIntent: Bool? = nil
  ) {
    let updatedAction = action ?? item.action
    let updatedIsEnabled = isEnabled ?? item.isEnabled
    model.updateNamedGestureAction(
      id: item.id,
      name: name ?? item.name,
      action: updatedAction,
      isEnabled: updatedIsEnabled,
      allowsAppIntent:
        updatedIsEnabled
        && (allowsAppIntent ?? item.allowsAppIntent)
        && updatedAction.isSafeForAppIntent
    )
  }
}

struct MappingImportPreviewView: View {
  @Environment(\.dismiss) private var dismiss
  let preview: MappingImportPreview
  let onCancel: () -> Void
  let onMerge: () -> Void
  let onReplace: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(String(localized: "Import Preview"))
        .font(.title2)
        .fontWeight(.semibold)

      ScrollView {
        details.frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(minHeight: 130, idealHeight: 340, maxHeight: 400)

      Text(
        String(
          localized:
            "Merge keeps your existing gestures. Replace All replaces your library. You can undo the import until you edit the library."
        )
      )
      .foregroundStyle(.secondary)

      HStack {
        Spacer()
        Button(String(localized: "Cancel")) {
          onCancel()
          dismiss()
        }
        .adaptiveGlassButtonStyle()
        Button(String(localized: "Replace All"), role: .destructive) {
          onReplace()
          dismiss()
        }
        .adaptiveGlassButtonStyle()
        Button(String(localized: "Merge")) {
          onMerge()
          dismiss()
        }
        .adaptiveGlassButtonStyle(prominent: true)
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(24)
    .frame(width: 520)
  }

  private var conflictingGroups: [String] {
    preview.conflicts.compactMap {
      guard case .applicationGroup(let name) = $0 else { return nil }
      return name
    }
  }

  private var secondaryConflictMessage: String? {
    for case .secondaryTrigger(let trigger, let merge, let replace) in preview.conflicts {
      let format: String
      if merge && replace {
        format = String(
          localized: "Both options will disable the conflicting secondary trigger (%@).")
      } else if merge {
        format = String(localized: "Merging will disable the conflicting secondary trigger (%@).")
      } else {
        format = String(
          localized: "Replacing all will disable the conflicting secondary trigger (%@).")
      }
      return String(format: format, trigger.localizedName)
    }
    return nil
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: 16) {
      Grid(alignment: .leading, horizontalSpacing: 20) {
        if let packName = preview.packName {
          GridRow {
            Text(String(localized: "Gesture Pack"))
            Text(packName)
          }
        }
        GridRow {
          Text(String(localized: "Schema"))
          Text("\(preview.schemaVersion)")
        }
        GridRow {
          Text(String(localized: "Mappings"))
          Text("\(preview.importedMappingCount)")
        }
        GridRow {
          Text(String(localized: "App Settings"))
          Text(
            preview.includesSettings
              ? String(localized: "Included")
              : String(localized: "Not Included")
          )
        }
        GridRow {
          Text(String(localized: "New Mappings on Merge"))
          Text("\(preview.mappingsToAdd)")
            .numericIndicator(preview.mappingsToAdd)
        }
        GridRow {
          Text(String(localized: "Configuration Sets"))
          Text("\(preview.importedConfigurationSetCount)")
            .numericIndicator(preview.importedConfigurationSetCount)
        }
        GridRow {
          Text(String(localized: "Named Actions"))
          Text("\(preview.importedNamedActionCount)")
            .numericIndicator(preview.importedNamedActionCount)
        }
        GridRow {
          Text(String(localized: "Action Types"))
          Text(preview.actionTypes.joined(separator: ", "))
        }
        GridRow {
          Text(String(localized: "Conflicts"))
          Text("\(preview.conflicts.count)")
            .numericIndicator(preview.conflicts.count)
            .foregroundStyle(
              preview.conflicts.isEmpty
                ? Color.secondary
                : Color.orange
            )
        }
      }

      if !preview.conflicts.isEmpty {
        Text(
          String(
            localized:
              "Merge keeps existing mappings when stable IDs collide. Similar imported gestures are added and shown for review."
          )
        )
        .font(.callout)
        .foregroundStyle(.secondary)
      }

      if !conflictingGroups.isEmpty {
        Text(
          String(
            format: String(
              localized:
                "On merge, gestures keep their original app lists instead of joining conflicting groups: %@"
            ), conflictingGroups.joined(separator: ", "))
        )
        .foregroundStyle(.orange)
      }
      if preview.conflicts.contains(where: { conflict in
        switch conflict {
        case .changedConfigurationSetID, .changedNamedActionID: true
        default: false
        }
      }) {
        Text(
          String(
            localized:
              "On merge, new gestures use separate copies of conflicting configuration sets and named actions."
          )
        )
        .foregroundStyle(.orange)
      }
      if let secondaryConflictMessage {
        Text(secondaryConflictMessage)
          .foregroundStyle(.orange)
      }

      if preview.includesSettings {
        Text(
          String(
            localized:
              "App settings in this file are applied in both merge and replace modes."
          )
        )
        .font(.callout)
        .foregroundStyle(.secondary)
      }

      if !preview.scriptsRequiringConfirmation.isEmpty {
        GroupBox(String(localized: "Scripts Require Review")) {
          LazyVStack(alignment: .leading, spacing: 8) {
            Text(
              String(
                localized:
                  "Imported scripts remain disabled until you review and confirm them."
              )
            )
            .foregroundStyle(.orange)
            ForEach(
              Array(
                preview.scriptsRequiringConfirmation.enumerated()
              ),
              id: \.offset
            ) { _, script in
              Text(script.source)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(4)
                .textSelection(.enabled)
            }
          }
        }
      }
    }
  }
}

struct TriggerButtonRecorderView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.appearsActive) private var appearsActive
  @State private var pointerInside = false
  @State private var generation = 0
  @ObservedObject var model: AppModel
  let onRecord: (GestureTriggerButton) -> Void
  @State private var recordingID: UUID?

  var body: some View {
    let recording = recordingID != nil
    Button {
      if recording { cancelRecording() } else { beginRecording() }
    } label: {
      Label {
        Text(
          recording ? String(localized: "Press a Trigger…") : String(localized: "Record Trigger…")
        )
      } icon: {
        if recording && appearsActive {
          listeningIndicator.accessibilityHidden(true)
        } else {
          Image(systemName: "record.circle")
        }
      }
      .foregroundStyle(recording ? Color.accentColor : .primary)
    }
    .tint(recording && !reduceTransparency ? Color.accentColor.opacity(0.14) : nil)
    .disabled(model.eventTapState != .running)
    .onHover { pointerInside = $0 }
    .onChange(of: appearsActive) { if !appearsActive { cancelRecording() } }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification))
    { _ in
      cancelRecording()
    }
    .onChange(of: model.eventTapState) {
      if model.eventTapState != .running { cancelRecording() }
    }
    .help(
      recordingID == nil
        ? String(localized: "Record a mouse button or keyboard key.")
        : String(
          localized:
            "Press a mouse button or keyboard key to use it as the trigger."
        )
    )
    .onDisappear {
      cancelRecording()
    }
  }

  @ViewBuilder
  private var listeningIndicator: some View {
    if reduceMotion {
      Image(systemName: "record.circle.fill")
    } else {
      TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
        let phase = timeline.date.timeIntervalSinceReferenceDate * 7
        HStack(spacing: 2) {
          ForEach(0..<3, id: \.self) { index in
            Capsule()
              .fill(Color.accentColor)
              .frame(width: 2, height: 8 + 3 * sin(phase + Double(index) * 1.7))
          }
        }
        .frame(width: 14, height: 14)
      }
    }
  }

  private func beginRecording() {
    guard recordingID == nil, model.eventTapState == .running else { return }
    generation &+= 1
    let started = generation
    recordingID = model.beginTriggerButtonRecording { button in
      Task { @MainActor in
        guard generation == started, recordingID != nil else { return }
        // The tap consumes mouse-down before the button can receive a second click.
        let cancel = button == .left && pointerInside
        cancelRecording()
        if !cancel { onRecord(button) }
      }
    }
  }

  private func cancelRecording() {
    guard let recordingID else { return }
    model.endTriggerButtonRecording(id: recordingID)
    self.recordingID = nil
  }
}

struct PermissionsSettingsView: View {
  @ObservedObject var model: AppModel

  var body: some View {
    Form {
      Section {
        Label {
          Text(permissionOverview).numericIndicator(missingPermissionCount)
        } icon: {
          Image(
            systemName: missingPermissionCount == 0
              ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
          )
          .permissionSymbol(granted: missingPermissionCount == 0)
        }
        .font(.headline)
        .foregroundStyle(
          missingPermissionCount == 0 ? Color.green : Color.orange
        )
      }

      if missingPermissionCount > 0
        || model.eventTapState == .failedToCreateTap
      {
        Section(
          PermissionSetupGuide.usesAppPicker
            ? String(localized: "Permission Setup") : String(localized: "Quick Drag Setup")
        ) {
          PermissionDragQuickCard(model: model, showsContainer: false)
        }
      }

      if let message = model.permissionSettingsError {
        Label(message, systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
      }

      Section(String(localized: "Required Permissions")) {
        permissionRow(
          title: String(localized: "Read Mouse Input"),
          description: String(
            localized: "Detects the trigger button and gesture path."
          ),
          systemImage: "computermouse",
          isGranted: model.permissionDiagnostics.listenEventAccess,
          action: model.requestListenEventAccess
        )

        permissionRow(
          title: String(localized: "Send Shortcuts and Clicks"),
          description: String(
            localized:
              "Replays normal clicks and sends configured shortcuts."
          ),
          systemImage: "keyboard",
          isGranted: model.permissionDiagnostics.postEventAccess,
          action: model.requestPostEventAccess
        )

        permissionRow(
          title: String(localized: "Accessibility Control"),
          description: String(
            localized:
              "Allows iGestures to run supported app and system actions."
          ),
          systemImage: "hand.raised",
          isGranted: model.permissionDiagnostics.accessibilityTrusted,
          action: model.requestAccessibilityAccess
        )
      }

      Section {
        LabeledContent(String(localized: "Gesture Engine")) {
          Text(eventTapStatus)
        }

        if model.eventTapState == .failedToCreateTap {
          Label(
            String(localized: "Gesture recognition is unavailable."),
            systemImage: "exclamationmark.triangle.fill"
          )
          .foregroundStyle(.orange)
        }

        HStack(spacing: 8) {
          Button(String(localized: "Check Again")) {
            model.refreshPermissions()
          }
          Button(PermissionSetupGuide.openTitle) {
            model.openPermissionSettings(
              model.preferredMissingPermissionPane,
              showDragHelper: true
            )
          }
        }

        Text(
          String(
            localized:
              "Permissions are checked again when you return from System Settings."
          )
        )
        .font(.caption)
        .foregroundStyle(.secondary)

        Text(
          String(
            localized:
              "iGestures needs permission to observe mouse gestures and post the configured shortcut."
          )
        )
        .foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
    .modifier(AdaptiveLegacyFormPadding())
    .onAppear {
      model.refreshPermissions()
    }
  }

  private var missingPermissionCount: Int {
    let diagnostics = model.permissionDiagnostics
    return [
      diagnostics.accessibilityTrusted,
      diagnostics.listenEventAccess,
      diagnostics.postEventAccess,
    ].filter { !$0 }.count
  }

  private var permissionOverview: String {
    guard missingPermissionCount > 0 else {
      return String(localized: "All required permissions are granted.")
    }
    return String(
      format: String(localized: "Permissions needing attention: %d"),
      missingPermissionCount
    )
  }

  private var eventTapStatus: String {
    switch model.eventTapState {
    case .stopped:
      String(localized: "Stopped")
    case .starting:
      String(localized: "Starting")
    case .running:
      String(localized: "Running")
    case .failedToCreateTap:
      String(localized: "Unavailable")
    }
  }

  private func diagnosticLabel(isGranted: Bool) -> some View {
    Label {
      Text(isGranted ? String(localized: "Granted") : String(localized: "Missing"))
    } icon: {
      Image(systemName: isGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
        .permissionSymbol(granted: isGranted)
    }
    .foregroundStyle(isGranted ? .green : .orange)
  }

  private func permissionRow(
    title: String,
    description: String,
    systemImage: String,
    isGranted: Bool,
    action: @escaping () -> Void
  ) -> some View {
    HStack(alignment: .center, spacing: 12) {
      Image(systemName: systemImage)
        .font(.title3)
        .frame(width: 28)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .fontWeight(.medium)
        Text(description)
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Spacer(minLength: 16)

      ViewThatFits(in: .horizontal) {
        HStack(spacing: 10) {
          diagnosticLabel(isGranted: isGranted)
          if !isGranted {
            permissionButton(title: title, action: action)
          }
        }
        VStack(alignment: .trailing, spacing: 6) {
          diagnosticLabel(isGranted: isGranted)
          if !isGranted {
            permissionButton(title: title, action: action)
          }
        }
      }
    }
  }

  private func permissionButton(
    title: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(permissionActionTitle, action: action)
      .accessibilityLabel(
        String(
          format: permissionActionAccessibilityFormat,
          title
        )
      )
  }

  private var permissionActionTitle: String {
    shouldOpenSettingsForPermission
      ? String(localized: "Open System Settings")
      : String(localized: "Grant Access")
  }

  private var permissionActionAccessibilityFormat: String {
    shouldOpenSettingsForPermission
      ? String(localized: "Open settings for %@")
      : String(localized: "Grant access for %@")
  }

  private var shouldOpenSettingsForPermission: Bool {
    switch model.permissionState {
    case .checking, .denied, .tapCreationFailed:
      true
    case .unknown, .needsUserAction, .granted:
      false
    }
  }

}

private struct AdaptiveLegacyFormPadding: ViewModifier {
  func body(content: Content) -> some View {
    if LiquidGlassStyle.isAvailable {
      content
    } else {
      content.padding()
    }
  }
}

private struct IconChoiceTileStyle: ViewModifier {
  let isSelected: Bool
  let selection: Namespace.ID

  func body(content: Content) -> some View {
    let tile = RoundedRectangle(
      cornerRadius: LiquidGlassStyle.isAvailable ? 14 : 10, style: .continuous
    )
    content
      .background {
        tile.fill(Color.primary.opacity(0.035))
          .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        if isSelected {
          tile.fill(Color.accentColor.opacity(0.14))
            .strokeBorder(Color.accentColor, lineWidth: 1.5)
            .adaptiveWindowFocusOpacity(inactive: 0.45)
            .matchedGeometryEffect(id: "selection", in: selection)
        }
      }
      .contentShape(tile)
  }
}
