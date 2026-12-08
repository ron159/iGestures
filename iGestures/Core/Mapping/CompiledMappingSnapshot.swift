import Foundation

public struct CompiledMappingSnapshot: Sendable {
  public static let empty = CompiledMappingSnapshot(mappings: [])

  public let mappings: [GestureMapping]
  public let namedActions: [NamedGestureAction]
  private let inheritedTriggerMappings: [GestureMapping]
  private let mappingsByTrigger: [GestureTriggerButton: [GestureMapping]]
  private let validDrawnInheritedMappings: [GestureMapping]
  private let validDrawnMappingsByTrigger: [GestureTriggerButton: [GestureMapping]]
  private let validDirectInheritedMappings: [GestureMapping]
  private let validDirectMappingsByTrigger: [GestureTriggerButton: [GestureMapping]]
  private let validSecondaryGestureMappings: [GestureMapping]
  private let activeTriggersAndChords: Set<GestureTriggerButton>
  private let hasOtherMouseTriggerOrChord: Bool
  private let hasInheritedScrollWheelDirectAction: Bool
  private let scrollWheelDirectTriggers: Set<GestureTriggerButton>

  public init(mappings: [GestureMapping]) {
    self.init(mappings: mappings, namedActions: [])
  }

  public init(database: GestureDatabase) {
    let namedActionsByID = Dictionary(
      uniqueKeysWithValues: database.namedActions.map { ($0.id, $0) }
    )
    let enabledConfigurationSetIDs = Set(
      database.configurationSets.filter(\.isEnabled).map(\.id)
    )
    let activeMappings = database.mappings.filter { mapping in
      guard let configurationSetID = mapping.configurationSetID else {
        return true
      }
      return enabledConfigurationSetIDs.contains(configurationSetID)
    }
    let compiledMappings = activeMappings.map { mapping in
      var compiled = mapping
      compiled.action =
        Self.expand(
          mapping.action,
          namedActionsByID: namedActionsByID,
          resolving: []
        ) ?? .none
      compiled.secondaryAction = mapping.secondaryAction.flatMap {
        Self.expand(
          $0,
          namedActionsByID: namedActionsByID,
          resolving: []
        )
      }
      return compiled
    }
    let compiledNamedActions = database.namedActions.map { namedAction in
      var compiled = namedAction
      compiled.action =
        namedAction.isEnabled
        ? Self.expand(
          namedAction.action,
          namedActionsByID: namedActionsByID,
          resolving: []
        ) ?? .none
        : .none
      return compiled
    }
    self.init(
      mappings: compiledMappings,
      namedActions: compiledNamedActions
    )
  }

  private init(
    mappings: [GestureMapping],
    namedActions: [NamedGestureAction]
  ) {
    self.mappings = mappings
    self.namedActions = namedActions
    inheritedTriggerMappings = mappings.filter {
      $0.triggerButton == nil
    }
    mappingsByTrigger = Dictionary(
      grouping: mappings.compactMap { mapping in
        mapping.triggerButton.map { ($0, mapping) }
      },
      by: \.0
    )
    .mapValues { $0.map(\.1) }

    var drawnInherited: [GestureMapping] = []
    var drawnByTrigger: [GestureTriggerButton: [GestureMapping]] = [:]
    var directInherited: [GestureMapping] = []
    var directByTrigger: [GestureTriggerButton: [GestureMapping]] = [:]
    var secondaryMappings: [GestureMapping] = []
    var triggersAndChords: Set<GestureTriggerButton> = []
    var otherMouseUsed = false
    var inheritedScrollWheel = false
    var scrollWheelTriggers: Set<GestureTriggerButton> = []

    for mapping in mappings {
      guard mapping.isEnabled && mapping.action.isValid else {
        continue
      }
      for chordButton in mapping.requiredChordButtons {
        triggersAndChords.insert(chordButton)
        if Self.isOtherMouseButton(chordButton) {
          otherMouseUsed = true
        }
      }
      if let trigger = mapping.triggerButton {
        triggersAndChords.insert(trigger)
        if Self.isOtherMouseButton(trigger) {
          otherMouseUsed = true
        }
      }
      if mapping.inputVariant.requiresDrawnGesture {
        guard !mapping.templates.isEmpty else {
          continue
        }
        if let trigger = mapping.triggerButton {
          drawnByTrigger[trigger, default: []].append(mapping)
        } else {
          drawnInherited.append(mapping)
        }
        if mapping.secondaryAction?.isValid ?? true {
          secondaryMappings.append(mapping)
        }
      } else {
        if let trigger = mapping.triggerButton {
          directByTrigger[trigger, default: []].append(mapping)
          if case .scrollWheel = mapping.inputVariant {
            scrollWheelTriggers.insert(trigger)
          }
        } else {
          directInherited.append(mapping)
          if case .scrollWheel = mapping.inputVariant {
            inheritedScrollWheel = true
          }
        }
      }
    }

    validDrawnInheritedMappings = drawnInherited
    validDrawnMappingsByTrigger = drawnByTrigger
    validDirectInheritedMappings = directInherited
    validDirectMappingsByTrigger = directByTrigger
    validSecondaryGestureMappings = secondaryMappings
    activeTriggersAndChords = triggersAndChords
    hasOtherMouseTriggerOrChord = otherMouseUsed
    hasInheritedScrollWheelDirectAction = inheritedScrollWheel
    scrollWheelDirectTriggers = scrollWheelTriggers
  }

  private static func isOtherMouseButton(_ button: GestureTriggerButton) -> Bool {
    button.keyboardKeyCode == nil
      && button != .trackpad
      && button != .left
      && button != .right
  }

  func hasExplicitTrigger(_ button: GestureTriggerButton) -> Bool {
    mappingsByTrigger[button] != nil
  }

  var hasAnySecondaryGestureCandidate: Bool {
    !validSecondaryGestureMappings.isEmpty
  }

  func hasAnyCandidateMapping(
    for triggerButton: GestureTriggerButton,
    default defaultTriggerButton: GestureTriggerButton
  ) -> Bool {
    if !(validDrawnMappingsByTrigger[triggerButton]?.isEmpty ?? true)
      || !(validDirectMappingsByTrigger[triggerButton]?.isEmpty ?? true)
    {
      return true
    }
    if triggerButton == defaultTriggerButton {
      return !validDrawnInheritedMappings.isEmpty
        || !validDirectInheritedMappings.isEmpty
    }
    return false
  }

  func hasAnyDirectAction(
    for triggerButton: GestureTriggerButton,
    default defaultTriggerButton: GestureTriggerButton
  ) -> Bool {
    if !(validDirectMappingsByTrigger[triggerButton]?.isEmpty ?? true) {
      return true
    }
    return triggerButton == defaultTriggerButton
      && !validDirectInheritedMappings.isEmpty
  }

  func hasAnyScrollWheelDirectAction(
    for triggerButton: GestureTriggerButton,
    default defaultTriggerButton: GestureTriggerButton
  ) -> Bool {
    if scrollWheelDirectTriggers.contains(triggerButton) {
      return true
    }
    return triggerButton == defaultTriggerButton
      && hasInheritedScrollWheelDirectAction
  }

  func usesTriggerOrChord(_ button: GestureTriggerButton) -> Bool {
    activeTriggersAndChords.contains(button)
  }

  var usesAnyOtherMouseButton: Bool {
    hasOtherMouseTriggerOrChord
  }

  public func mappings(
    for triggerButton: GestureTriggerButton,
    default defaultTriggerButton: GestureTriggerButton,
    context: GestureMatchContext? = nil
  ) -> [GestureMapping] {
    var result = mappingsByTrigger[triggerButton] ?? []
    if triggerButton == defaultTriggerButton {
      result.append(contentsOf: inheritedTriggerMappings)
    }
    guard let context else { return result }
    return result.filter { mapping in
      mapping.contextCondition.matches(context)
        && mapping.deviceScope.includes(context.inputDevice)
        && Set(mapping.requiredChordButtons).isSubset(
          of: context.heldButtons
        )
        && Self.variant(mapping.inputVariant, matches: context.inputVariant)
    }
  }

  public func hasApplicableMapping(
    for bundleID: String?,
    triggerButton: GestureTriggerButton,
    default defaultTriggerButton: GestureTriggerButton,
    inputDevice: GestureInputDevice = .mouse(identifier: nil),
    context: GestureMatchContext? = nil
  ) -> Bool {
    let context = context ?? GestureMatchContext(inputDevice: inputDevice)
    let matches: (GestureMapping) -> Bool = { mapping in
      mapping.appScope.includes(bundleID: bundleID)
        && mapping.contextCondition.matches(context)
        && mapping.deviceScope.includes(context.inputDevice)
        && Self.variant(mapping.inputVariant, matches: context.inputVariant)
        && mapping.requiredChordButtons.allSatisfy(context.heldButtons.contains)
    }
    if let explicit = validDrawnMappingsByTrigger[triggerButton],
      explicit.contains(where: matches)
    {
      return true
    }
    if triggerButton == defaultTriggerButton {
      return validDrawnInheritedMappings.contains(where: matches)
    }
    return false
  }

  public func hasApplicableMapping(for bundleID: String?) -> Bool {
    hasApplicableMapping(
      for: bundleID,
      triggerButton: .right,
      default: .right
    )
  }

  public func directActionRequest(
    for bundleID: String?,
    triggerButton: GestureTriggerButton,
    default defaultTriggerButton: GestureTriggerButton,
    context: GestureMatchContext
  ) -> ActionRequest? {
    let recognizer = GestureRecognizer()
    var best: GestureMapping?
    var bestSpecificity = Int.min

    let consider: (GestureMapping) -> Void = { mapping in
      guard
        mapping.appScope.includes(bundleID: bundleID),
        mapping.contextCondition.matches(context),
        mapping.deviceScope.includes(context.inputDevice),
        Self.variant(mapping.inputVariant, matches: context.inputVariant),
        mapping.requiredChordButtons.allSatisfy(context.heldButtons.contains)
      else {
        return
      }
      let specificity = recognizer.specificity(
        of: mapping,
        for: bundleID,
        inputDevice: context.inputDevice
      )
      guard let currentBest = best else {
        best = mapping
        bestSpecificity = specificity
        return
      }
      if specificity > bestSpecificity
        || (specificity == bestSpecificity && mapping.priority < currentBest.priority)
      {
        best = mapping
        bestSpecificity = specificity
      }
    }

    if let explicit = validDirectMappingsByTrigger[triggerButton] {
      for mapping in explicit {
        consider(mapping)
      }
    }
    if triggerButton == defaultTriggerButton {
      for mapping in validDirectInheritedMappings {
        consider(mapping)
      }
    }

    return best.map {
      ActionRequest(
        mappingID: $0.id,
        mappingName: $0.name,
        action: $0.action,
        repeatModeEnabled: $0.repeatModeEnabled
      )
    }
  }

  public func hasDirectAction(
    for bundleID: String?,
    triggerButton: GestureTriggerButton,
    default defaultTriggerButton: GestureTriggerButton,
    context: GestureMatchContext
  ) -> Bool {
    let matches: (GestureMapping) -> Bool = { mapping in
      mapping.appScope.includes(bundleID: bundleID)
        && mapping.contextCondition.matches(context)
        && mapping.deviceScope.includes(context.inputDevice)
        && Self.sameVariantFamily(mapping.inputVariant, context.inputVariant)
        && mapping.requiredChordButtons.allSatisfy(context.heldButtons.contains)
    }
    if let explicit = validDirectMappingsByTrigger[triggerButton],
      explicit.contains(where: matches)
    {
      return true
    }
    if triggerButton == defaultTriggerButton {
      return validDirectInheritedMappings.contains(where: matches)
    }
    return false
  }

  public func hasApplicableSecondaryGesture(
    for bundleID: String?,
    inputDevice: GestureInputDevice = .mouse(identifier: nil)
  ) -> Bool {
    validSecondaryGestureMappings.contains {
      $0.appScope.includes(bundleID: bundleID)
        && $0.deviceScope.includes(inputDevice)
    }
  }

  public func namedAction(named name: String) -> NamedGestureAction? {
    namedActions.first {
      $0.name.compare(
        name,
        options: [.caseInsensitive, .diacriticInsensitive]
      ) == .orderedSame
    }
  }

  private static func variant(
    _ expected: GestureInputVariant,
    matches actual: GestureInputVariant
  ) -> Bool {
    switch (expected, actual) {
    case (.draw, .draw):
      return true
    case (
      .doubleClick(let maximumInterval),
      .doubleClick(let actualInterval)
    ):
      return actualInterval <= maximumInterval
    case (
      .longPress(let minimumDuration),
      .longPress(let actualDuration)
    ):
      return actualDuration >= minimumDuration
    case (
      .scrollWheel(let expectedDirection),
      .scrollWheel(let actualDirection)
    ):
      return expectedDirection == .either
        || expectedDirection == actualDirection
    default:
      return false
    }
  }

  private static func sameVariantFamily(
    _ left: GestureInputVariant,
    _ right: GestureInputVariant
  ) -> Bool {
    switch (left, right) {
    case (.draw, .draw), (.doubleClick, .doubleClick),
      (.longPress, .longPress), (.scrollWheel, .scrollWheel):
      return true
    default:
      return false
    }
  }

  private static func expand(
    _ action: GestureAction,
    namedActionsByID: [UUID: NamedGestureAction],
    resolving: Set<UUID>
  ) -> GestureAction? {
    switch action {
    case .namedAction(let id):
      guard !resolving.contains(id),
        let namedAction = namedActionsByID[id],
        namedAction.isEnabled
      else {
        return nil
      }
      var nextResolving = resolving
      nextResolving.insert(id)
      return expand(
        namedAction.action,
        namedActionsByID: namedActionsByID,
        resolving: nextResolving
      )
    case .sequence(var sequence):
      var steps: [GestureActionStep] = []
      steps.reserveCapacity(sequence.steps.count)
      for step in sequence.steps {
        guard
          let expanded = expand(
            step.action,
            namedActionsByID: namedActionsByID,
            resolving: resolving
          )
        else {
          return nil
        }
        steps.append(
          GestureActionStep(
            action: expanded,
            delayAfter: step.delayAfter
          )
        )
      }
      sequence.steps = steps
      if case .fallback(let fallback) = sequence.failurePolicy {
        guard
          let expandedFallback = expand(
            fallback,
            namedActionsByID: namedActionsByID,
            resolving: resolving
          )
        else {
          return nil
        }
        sequence.failurePolicy = .fallback(expandedFallback)
      }
      return .sequence(sequence)
    default:
      return action
    }
  }
}
