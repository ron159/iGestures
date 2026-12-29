import SwiftUI

struct GestureRecorderSheet: View {
  private enum Page {
    case recorder
    case scope
    case action
  }

  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.appearsActive) private var appearsActive
  @State private var rejectionGeneration = 0

  @ObservedObject var model: AppModel
  @State private var draft: GestureMappingDraft
  @State private var isSaving = false
  @State private var saveError: String?
  @State private var page: Page = .recorder
  @State private var isAdvancedOptionsExpanded = false
  @State private var training: GestureTrainingSession
  @State private var points: [GesturePoint] = []
  @State private var feedback: String
  @State private var triggerConflictMessage: String?

  private let existingMappings: [GestureMapping]
  private let applicationGroupName: String?
  private let applicationName: String?
  private let isEditing: Bool
  private let originalGesture: [GesturePoint]
  let onSave: (GestureMappingDraft) async -> Bool

  init(
    model: AppModel,
    existingMappings: [GestureMapping],
    editingMapping: GestureMapping? = nil,
    initialAppScope: AppScope = .all,
    initialCategory: String? = nil,
    initialApplicationGroupID: UUID? = nil,
    applicationGroupName: String? = nil,
    applicationName: String? = nil,
    onSave: @escaping (GestureMappingDraft) async -> Bool
  ) {
    self.model = model
    self.existingMappings = existingMappings
    self.applicationGroupName = applicationGroupName
    self.applicationName = applicationName
    self.isEditing = editingMapping != nil
    self.originalGesture =
      editingMapping?.templates.first?.points ?? []
    self.onSave = onSave
    let initial =
      editingMapping.map(GestureMappingDraft.init(mapping:))
      ?? GestureMappingDraft(
        name: String(localized: "New Gesture"), templates: [],
        action: .keyboardShortcut(ShortcutRecordingSession.emptyShortcut),
        appScope: initialAppScope, category: initialCategory,
        applicationGroupID: initialApplicationGroupID)
    _draft = State(initialValue: initial)
    _training = State(
      initialValue: GestureTrainingSession(
        existingMappings: existingMappings,
        editingMappingID: editingMapping?.id,
        appScope: initial.appScope,
        applicationGroupID: initial.applicationGroupID,
        triggerButton: initial.triggerButton,
        defaultTriggerButton: model.triggerButton,
        deviceScope: initial.deviceScope
      )
    )
    _feedback = State(
      initialValue: String(
        localized: "Draw the same gesture three times."
      )
    )
  }

  var body: some View {
    switch page {
    case .recorder:
      recorder
    case .scope:
      AppScopeEditor(
        scope: draft.appScope,
        onClose: { page = .recorder },
        onSave: updateScope
      )
    case .action:
      GestureActionEditorSheet(
        action:
          draft.action.performsAction ? draft.action : .window(.leftHalf),
        model: model,
        onClose: { page = .recorder },
        onSave: { draft.action = $0 }
      )
    }
  }

  private var recorder: some View {
    Group {
      if LiquidGlassStyle.isAvailable {
        recorderScrollContent
          .safeAreaInset(edge: .bottom, spacing: 0) {
            AdaptiveGlassGroup(spacing: 8) {
              footer
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
            }
          }
      } else {
        VStack(spacing: 0) {
          recorderScrollContent
          Divider()
          footer
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
      }
    }
    .disabled(isSaving)
    .interactiveDismissDisabled(isSaving)
    .alert(
      saveError ?? "",
      isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })
    ) {}
    .frame(
      minWidth: 560,
      idealWidth: 640,
      maxWidth: 760,
      minHeight: 480,
      idealHeight: 700,
      maxHeight: 820
    )
  }

  private var recorderScrollContent: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Text(
            isEditing
              ? String(localized: "Record Gesture Again")
              : String(localized: "Record Gesture")
          )
          .font(.title2)
          .fontWeight(.semibold)
          Spacer()
          phaseLabel
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .adaptiveGlassCapsule()
        }

        if !originalGesture.isEmpty {
          Label(
            String(localized: "Original Gesture"),
            systemImage: "scribble"
          )
          .font(.headline)
        }

        GestureDrawingPad(
          points: $points,
          guidePoints: originalGesture
        ) {
          handleStroke($0)
        }
        .frame(height: 300)

        Text(feedback)
          .numericIndicator(training.phase)
          .foregroundStyle(feedbackColor)
          .frame(maxWidth: .infinity, alignment: .leading)

        TextField(String(localized: "Gesture Name"), text: $draft.name)
        if isNameTooLong {
          Text(String(localized: "The gesture name is too long. Use at most 200 UTF-8 bytes."))
            .font(.callout)
            .foregroundStyle(.red)
        }

        GroupBox(String(localized: "Action")) {
          HStack(spacing: 12) {
            Image(systemName: "bolt.circle")
              .font(.title3)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
            Text(GestureActionSummary.text(for: draft.action))
              .frame(maxWidth: .infinity, alignment: .leading)
            Button(
              draft.action.performsAction
                ? String(localized: "Edit")
                : String(localized: "Set Action")
            ) {
              page = .action
            }
            .adaptiveGlassButtonStyle()
          }
          .padding(.vertical, 6)
        }

        VStack(alignment: .leading, spacing: 0) {
          Button {
            withAnimation(reduceMotion || !appearsActive ? nil : .easeInOut(duration: 0.12)) {
              isAdvancedOptionsExpanded.toggle()
            }
          } label: {
            HStack(spacing: 8) {
              Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .rotationEffect(
                  .degrees(isAdvancedOptionsExpanded ? 90 : 0)
                )
                .frame(width: 12, height: 18)
                .accessibilityHidden(true)
              Text(String(localized: "Advanced Options"))
                .fontWeight(.medium)
              Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          if isAdvancedOptionsExpanded {
            advancedOptions
              .padding(.top, 12)
          }
        }

        if !inputIsCompatible {
          Text(AppModel.incompatibleTriggerMessage)
            .font(.caption)
            .foregroundStyle(.orange)
        } else if (draft.triggerButton ?? model.triggerButton) == .trackpad,
          !model.isTrackpadGestureEnabled
        {
          Text(String(localized: "Enable trackpad gestures in Settings to use this trigger."))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if let triggerConflictMessage {
          Label(
            triggerConflictMessage,
            systemImage: "exclamationmark.triangle.fill"
          )
          .font(.caption)
          .foregroundStyle(.orange)
        }

        if let conflict = shortcutConflict {
          Label(
            conflict.localizedDescription,
            systemImage: "exclamationmark.triangle.fill"
          )
          .foregroundStyle(.orange)
        }
      }
      .padding(24)
    }
  }

  private func updateScope(_ scope: AppScope) {
    draft.appScope = scope
    training.setAppScope(scope)
    points.removeAll(keepingCapacity: true)
    feedback = String(
      localized: "Draw the same gesture three times."
    )
  }

  private var advancedOptions: some View {
    Grid(
      alignment: .leading,
      horizontalSpacing: 12,
      verticalSpacing: 12
    ) {
      GridRow {
        Text(String(localized: "Application Scope"))
          .foregroundStyle(.secondary)
        Group {
          if let applicationGroupName {
            Label(applicationGroupName, systemImage: "folder")
          } else if let applicationName {
            Label(applicationName, systemImage: "app")
          } else {
            Button {
              page = .scope
            } label: {
              Text(scopeSummary)
                .lineLimit(1)
                .frame(
                  width: SettingsAlignedControlMetrics.labelWidth,
                  alignment: .leading
                )
            }
            .buttonStyle(.bordered)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      GridRow {
        Text(String(localized: "Gesture Trigger"))
          .foregroundStyle(.secondary)
        HStack(spacing: 8) {
          triggerButtonMenu

          TriggerButtonRecorderView(model: model) { button in
            selectTriggerButton(button)
          }
          .frame(width: 170, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      GridRow {
        Text(String(localized: "Input Device"))
          .foregroundStyle(.secondary)
        deviceScopeMenu
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private var triggerButtonMenu: some View {
    SettingsAlignedSelectionMenu(
      title: triggerButtonSummary,
      selection: draft.triggerButton,
      options: triggerButtonOptions,
      onSelect: selectTriggerButton
    )
  }

  private var deviceScopeMenu: some View {
    SettingsAlignedSelectionMenu(
      title: deviceScopeSummary,
      selection: draft.deviceScope,
      options: deviceScopeOptions,
      onSelect: selectDeviceScope
    )
  }

  private var triggerButtonOptions:
    [(
      title: String,
      value: GestureTriggerButton?
    )]
  {
    var options: [(title: String, value: GestureTriggerButton?)] = [
      (
        String(localized: "Use Global Default"),
        nil
      )
    ]
    options.append(
      contentsOf: GestureTriggerButton.commonPresets.filter {
        $0 != model.secondaryTriggerButton
      }.map { button in
        (triggerButtonName(button), button)
      }
    )
    options.append(
      (
        String(localized: "Trackpad Modifier Gesture"),
        .trackpad
      )
    )
    if let customButton = draft.triggerButton,
      customButton != .trackpad,
      !GestureTriggerButton.commonPresets.contains(customButton)
    {
      options.append((triggerButtonName(customButton), customButton))
    }
    return options
  }

  private var deviceScopeOptions:
    [(
      title: String,
      value: InputDeviceScope
    )]
  {
    var options: [(title: String, value: InputDeviceScope)] = [
      (String(localized: "Any Device"), .any),
      (String(localized: "Mouse"), .mouse(identifier: nil)),
      (String(localized: "Trackpad"), .trackpad),
    ]
    if case .mouse(let identifier?) = draft.deviceScope {
      options.append((identifier, .mouse(identifier: identifier)))
    }
    return options
  }

  private var footer: some View {
    HStack {
      Button(String(localized: "Start Over")) {
        training.reset()
        points.removeAll(keepingCapacity: true)
        feedback = String(
          localized: "Draw the same gesture three times."
        )
      }
      .adaptiveGlassButtonStyle()

      Spacer()

      Button(String(localized: "Cancel")) {
        dismiss()
      }
      .adaptiveGlassButtonStyle()

      Button(String(localized: "Save Gesture")) {
        var recording = draft
        recording.name = trimmedName
        recording.templates = training.templates
        isSaving = true
        Task { @MainActor in
          defer { isSaving = false }
          if await onSave(recording) {
            dismiss()
          } else {
            saveError =
              model.triggerConfigurationError ?? model.mappingStoreError
              ?? String(localized: "Gesture changes could not be saved.")
          }
        }
      }
      .adaptiveGlassButtonStyle(prominent: true)
      .keyboardShortcut(.defaultAction)
      .disabled(!canSave)
    }
  }

  private var phaseLabel: some View {
    let completed: Int
    let label: String
    switch training.phase {
    case .collecting(let count):
      completed = count
      label = String(format: String(localized: "Sample %d of 3"), count + 1)
    case .testing(let count):
      completed = count + 3
      label = String(format: String(localized: "Test %d of 2"), count + 1)
    case .readyToSave:
      completed = 5
      label = String(localized: "Ready")
    }

    return HStack(spacing: 0) {
      if training.phase == .readyToSave {
        Label(label, systemImage: "checkmark.circle.fill")
          .foregroundStyle(.green)
          .transition(reduceMotion ? .opacity : .scale(scale: 0.88).combined(with: .opacity))
      } else {
        ForEach(0..<5, id: \.self) { index in
          if index == 3 {
            Divider().frame(height: 12).padding(.horizontal, 7)
          } else if index > 0 {
            Rectangle()
              .fill(index <= completed ? Color.accentColor : Color.secondary.opacity(0.35))
              .frame(width: 10, height: 1)
          }
          trainingNode(index, completed: completed)
        }
      }
    }
    .frame(height: 16)
    .animation(appearsActive && !reduceMotion ? .snappy(duration: 0.24) : nil, value: completed)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
  }

  @ViewBuilder
  private func trainingNode(_ index: Int, completed: Int) -> some View {
    let active = index == completed
    let node = Circle()
      .fill(index < completed ? Color.accentColor : .clear)
      .strokeBorder(
        index <= completed ? Color.accentColor : Color.secondary.opacity(0.5),
        lineWidth: active ? 2 : 1
      )
      .frame(width: 9, height: 9)
    if active && appearsActive {
      let reduceMotion = self.reduceMotion
      node.keyframeAnimator(initialValue: CGFloat.zero, trigger: rejectionGeneration) {
        content, t in
        content
          .overlay(Circle().fill(Color.orange.opacity(t > 0 ? 1 - t * t : 0)))
          .offset(x: reduceMotion ? 0 : 3 * sin(t * 4 * .pi))
      } keyframes: { _ in
        LinearKeyframe(1, duration: 0.30)
        MoveKeyframe(0)
      }
    } else {
      node
    }
  }

  private var trimmedName: String {
    draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isNameTooLong: Bool {
    trimmedName.utf8.count > MappingStoreLimits().maximumNameLength
  }

  private var inputIsCompatible: Bool {
    (draft.triggerButton ?? model.triggerButton).supports(
      draft.inputVariant, device: draft.deviceScope)
  }

  private var canSave: Bool {
    training.phase == .readyToSave
      && inputIsCompatible
      && !trimmedName.isEmpty && !isNameTooLong
      && draft.action.isValid
      && (draft.secondaryAction?.isValid ?? true)
  }

  private var shortcutConflict: SystemShortcutConflict? {
    guard case .keyboardShortcut(let shortcut) = draft.action else {
      return nil
    }
    return SystemShortcutConflictDetector().conflict(for: shortcut)
  }

  private var scopeSummary: String {
    switch draft.appScope {
    case .all:
      String(localized: "All Apps")
    case .only(let bundleIDs):
      String(
        format: String(localized: "Only %d Apps"),
        bundleIDs.count
      )
    case .allExcept(let bundleIDs):
      String(
        format: String(localized: "Except %d Apps"),
        bundleIDs.count
      )
    }
  }

  private var triggerButtonSummary: String {
    draft.triggerButton.map(triggerButtonName)
      ?? String(localized: "Use Global Default")
  }

  private var deviceScopeSummary: String {
    switch draft.deviceScope {
    case .any:
      String(localized: "Any Device")
    case .mouse(let identifier):
      identifier ?? String(localized: "Mouse")
    case .trackpad:
      String(localized: "Trackpad")
    }
  }

  private func triggerButtonName(
    _ button: GestureTriggerButton
  ) -> String {
    if button == .trackpad {
      return String(localized: "Trackpad Modifier Gesture")
    }
    return button.localizedName
  }

  private var feedbackColor: Color {
    training.phase == .readyToSave ? .green : .secondary
  }

  private func selectTriggerButton(
    _ button: GestureTriggerButton?
  ) {
    guard
      !AppModel.mappingTriggerConflictsWithSecondary(
        button,
        secondaryTriggerButton: model.secondaryTriggerButton
      )
    else {
      triggerConflictMessage = String(
        localized:
          "This input is reserved as the secondary trigger."
      )
      return
    }
    triggerConflictMessage = nil
    draft.triggerButton = button
    draft.deviceScope = draft.deviceScope.selectingTrigger(button ?? model.triggerButton)
    training.setDeviceScope(draft.deviceScope)
    training.setTriggerButton(button)
    points.removeAll(keepingCapacity: true)
    feedback = String(
      localized: "Draw the same gesture three times."
    )
  }

  private func selectDeviceScope(_ scope: InputDeviceScope) {
    draft.deviceScope = scope
    training.setDeviceScope(scope)
    draft.triggerButton = scope.pairedTrigger(draft.triggerButton)
    training.setTriggerButton(draft.triggerButton)
  }

  private func handleStroke(_ stroke: [GesturePoint]) {
    let result: GestureTrainingResult
    switch training.phase {
    case .collecting:
      result = training.recordSample(stroke)
    case .testing:
      result = training.recordTest(stroke)
    case .readyToSave:
      return
    }
    switch result {
    case .sampleRejected, .testRejected:
      rejectionGeneration += 1
    default:
      break
    }
    feedback = feedbackText(for: result)
  }

  private func feedbackText(
    for result: GestureTrainingResult
  ) -> String {
    switch result {
    case .sampleAccepted(let count, let required):
      return String(
        format: String(localized: "%d of %d samples recorded."),
        count,
        required
      )
    case .readyForTesting:
      return String(
        localized:
          "Samples recorded. Draw the gesture twice more to test it."
      )
    case .testAccepted(let count, let required):
      return String(
        format: String(localized: "%d of %d tests passed."),
        count,
        required
      )
    case .readyToSave:
      return String(
        localized: "Gesture verified. Choose an action and save."
      )
    case .sampleRejected(.conflicts(let mappingID, _)):
      let name =
        existingMappings.first(where: { $0.id == mappingID })?.name
        ?? String(localized: "another gesture")
      return String(
        format: String(localized: "Too similar to “%@”. Try again."),
        name
      )
    case .sampleRejected(.inconsistent):
      return String(
        localized:
          "That stroke differs from the earlier samples. Try again."
      )
    case .sampleRejected(.invalidStroke):
      return String(
        localized: "The stroke is too short or incomplete. Try again."
      )
    case .testRejected:
      return String(
        localized: "The test did not match. Draw the gesture again."
      )
    case .invalidPhase:
      return String(localized: "Start over and record the gesture again.")
    }
  }
}

enum PrecisionDotGrid {
  static func draw(in context: inout GraphicsContext, size: CGSize, cursor: GesturePoint?) {
    var grid = Path()
    for x in stride(from: 24.0, to: size.width - 16, by: 24) {
      for y in stride(from: 24.0, to: size.height - 16, by: 24) {
        if let cursor {
          let dx = x - CGFloat(cursor.x)
          let dy = y - CGFloat(cursor.y)
          let proximity = 1 - (dx * dx + dy * dy) / (70 * 70)
          if proximity > 0 {
            let radius = 0.75 + 0.55 * proximity
            let dot = CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
            context.fill(
              Path(ellipseIn: dot), with: .color(.primary.opacity(0.07 + 0.10 * proximity)))
            continue
          }
        }
        grid.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
      }
    }
    context.fill(grid, with: .color(.primary.opacity(0.07)))
  }
}

struct GestureDrawingPad: View {
  @Binding var points: [GesturePoint]
  let guidePoints: [GesturePoint]
  let onComplete: ([GesturePoint]) -> Void

  @State private var isDrawing = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.appearsActive) private var appearsActive
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var body: some View {
    let useLuminous = LiquidGlassStyle.isAvailable && !reduceTransparency
    Canvas { context, size in
      let isGlass = LiquidGlassStyle.isAvailable
      let bounds = Path(
        roundedRect: CGRect(origin: .zero, size: size),
        cornerRadius: isGlass ? 16 : 10, style: .continuous
      )
      context.fill(
        bounds,
        with: .color(isGlass ? .primary.opacity(0.035) : .black.opacity(0.04))
      )
      PrecisionDotGrid.draw(
        in: &context, size: size,
        cursor: isDrawing && appearsActive && !reduceMotion ? points.last : nil
      )
      context.stroke(
        bounds,
        with: .color(
          isGlass ? .primary.opacity(0.10) : .secondary.opacity(0.35)
        ),
        lineWidth: 1
      )

      let scaledGuide = scaledGuidePoints(in: size)
      if let firstGuidePoint = scaledGuide.first {
        var guidePath = Path()
        guidePath.move(to: firstGuidePoint)
        for point in scaledGuide.dropFirst() {
          guidePath.addLine(to: point)
        }
        context.stroke(
          guidePath,
          with: .color(.secondary.opacity(0.65)),
          style: StrokeStyle(
            lineWidth: 3,
            lineCap: .round,
            lineJoin: .round,
            dash: [7, 5]
          )
        )
      }

      guard let first = points.first else { return }
      if useLuminous {
        let cgPoints = points.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        LuminousCanvasTrail.draw(
          in: &context,
          points: cgPoints,
          color: .accentColor,
          maxRadius: 2.5,
          glowBlurRadius: 5.5,
          showsMarkers: false,
          showsLiveHead: isDrawing
        )
        return
      }
      var path = Path()
      path.move(
        to: CGPoint(x: CGFloat(first.x), y: CGFloat(first.y))
      )
      for point in points.dropFirst() {
        path.addLine(
          to: CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        )
      }
      context.stroke(
        path,
        with: .color(.accentColor),
        style: StrokeStyle(
          lineWidth: 4,
          lineCap: .round,
          lineJoin: .round
        )
      )
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(String(localized: "Gesture drawing area"))
    .accessibilityHint(
      String(localized: "Draw a gesture in this area.")
    )
    .overlay {
      if points.isEmpty && guidePoints.isEmpty {
        let prompt = Label(
          String(localized: "Draw here"),
          systemImage: "cursorarrow.motionlines"
        )
        .foregroundStyle(.secondary)
        if LiquidGlassStyle.isAvailable {
          prompt
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .adaptiveGlassCapsule()
        } else {
          prompt
        }
      }
    }
    .overlay(alignment: .bottomLeading) {
      if points.isEmpty && !guidePoints.isEmpty {
        Text(String(localized: "Draw over the original gesture"))
          .font(.callout)
          .foregroundStyle(.secondary)
          .padding(10)
      }
    }
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged { value in
          if !isDrawing {
            isDrawing = true
            points.removeAll(keepingCapacity: true)
          }
          points.append(
            GesturePoint(
              x: Float(value.location.x),
              y: Float(value.location.y)
            )
          )
        }
        .onEnded { value in
          points.append(
            GesturePoint(
              x: Float(value.location.x),
              y: Float(value.location.y)
            )
          )
          isDrawing = false
          onComplete(points)
        }
    )
    .onChange(of: appearsActive) { if !appearsActive { isDrawing = false } }
    .onDisappear { isDrawing = false }
  }

  private func scaledGuidePoints(in size: CGSize) -> [CGPoint] {
    guard !guidePoints.isEmpty else { return [] }
    let minX = guidePoints.map(\.x).min() ?? 0
    let maxX = guidePoints.map(\.x).max() ?? 0
    let minY = guidePoints.map(\.y).min() ?? 0
    let maxY = guidePoints.map(\.y).max() ?? 0
    let width = max(CGFloat(maxX - minX), 0.001)
    let height = max(CGFloat(maxY - minY), 0.001)
    let horizontalScale = max(1, size.width - 56) / width
    let verticalScale = max(1, size.height - 56) / height
    let scale = min(horizontalScale, verticalScale)
    let centerX = CGFloat(minX + maxX) / 2
    let centerY = CGFloat(minY + maxY) / 2

    return guidePoints.map {
      CGPoint(
        x: size.width / 2 + (CGFloat($0.x) - centerX) * scale,
        y: size.height / 2 + (CGFloat($0.y) - centerY) * scale
      )
    }
  }
}
