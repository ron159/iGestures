import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation

public enum PermissionState: Equatable, Sendable {
  case unknown
  case needsUserAction
  case checking
  case granted
  case denied
  case tapCreationFailed
}

public struct PermissionDiagnostics: Equatable, Sendable {
  public let accessibilityTrusted: Bool
  public let listenEventAccess: Bool
  public let postEventAccess: Bool

  public init(
    accessibilityTrusted: Bool,
    listenEventAccess: Bool,
    postEventAccess: Bool
  ) {
    self.accessibilityTrusted = accessibilityTrusted
    self.listenEventAccess = listenEventAccess
    self.postEventAccess = postEventAccess
  }
}

public enum PermissionSettingsPane: Equatable, Hashable, CaseIterable, Sendable {
  case accessibility
  case inputMonitoring

  public var settingsURL: URL {
    switch self {
    case .accessibility:
      URL(
        string:
          "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
      )!
    case .inputMonitoring:
      URL(
        string:
          "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
      )!
    }
  }
}

@MainActor
public protocol PermissionProviding {
  func diagnostics(promptForAccessibility: Bool) -> PermissionDiagnostics
  func requestListenEventAccess() -> Bool
  func requestPostEventAccess() -> Bool
  func openAccessibilitySettings() -> Bool
  func openInputMonitoringSettings() -> Bool
}

extension PermissionProviding {
  public func openSystemSettings(for pane: PermissionSettingsPane) -> Bool {
    switch pane {
    case .accessibility:
      openAccessibilitySettings()
    case .inputMonitoring:
      openInputMonitoringSettings()
    }
  }
}

@MainActor
public struct SystemPermissionProvider: PermissionProviding {
  public init() {}

  public func diagnostics(
    promptForAccessibility: Bool
  ) -> PermissionDiagnostics {
    let accessibilityTrusted: Bool
    if promptForAccessibility {
      let options =
        [
          kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
        ] as CFDictionary
      accessibilityTrusted = AXIsProcessTrustedWithOptions(options)
    } else {
      accessibilityTrusted = AXIsProcessTrusted()
    }

    return PermissionDiagnostics(
      accessibilityTrusted: accessibilityTrusted,
      listenEventAccess: CGPreflightListenEventAccess(),
      postEventAccess: CGPreflightPostEventAccess()
    )
  }

  public func requestListenEventAccess() -> Bool {
    CGRequestListenEventAccess()
  }

  public func requestPostEventAccess() -> Bool {
    CGRequestPostEventAccess()
  }

  public func openAccessibilitySettings() -> Bool {
    NSWorkspace.shared.open(PermissionSettingsPane.accessibility.settingsURL)
  }

  public func openInputMonitoringSettings() -> Bool {
    NSWorkspace.shared.open(PermissionSettingsPane.inputMonitoring.settingsURL)
  }
}

@MainActor
public final class PermissionCoordinator {
  public private(set) var state: PermissionState = .unknown
  public private(set) var diagnostics = PermissionDiagnostics(
    accessibilityTrusted: false,
    listenEventAccess: false,
    postEventAccess: false
  )

  private let provider: any PermissionProviding
  private var hasRequestedAccess = false
  private(set) var didOpenSettings = false

  public init(provider: (any PermissionProviding)? = nil) {
    self.provider = provider ?? SystemPermissionProvider()
  }

  @discardableResult
  public func refresh() -> PermissionState {
    diagnostics = provider.diagnostics(promptForAccessibility: false)
    if hasAllRequiredAccess {
      state = .checking
    } else {
      state = hasRequestedAccess ? .denied : .needsUserAction
    }
    return state
  }

  public var preferredMissingPane: PermissionSettingsPane? {
    if !diagnostics.accessibilityTrusted || !diagnostics.postEventAccess {
      return .accessibility
    }
    if !diagnostics.listenEventAccess {
      return .inputMonitoring
    }
    return nil
  }

  @discardableResult
  public func openSystemSettings(for pane: PermissionSettingsPane) -> Bool {
    didOpenSettings = provider.openSystemSettings(for: pane)
    return didOpenSettings
  }

  @discardableResult
  public func requestAccess() -> PermissionState {
    hasRequestedAccess = true
    let current = provider.diagnostics(promptForAccessibility: true)
    let listenEventAccess =
      current.listenEventAccess
      || provider.requestListenEventAccess()
    let postEventAccess =
      current.postEventAccess
      || provider.requestPostEventAccess()
    diagnostics = PermissionDiagnostics(
      accessibilityTrusted: current.accessibilityTrusted,
      listenEventAccess: listenEventAccess,
      postEventAccess: postEventAccess
    )
    if let missingPane = preferredMissingPane {
      openSystemSettings(for: missingPane)
    }
    state = .checking
    return state
  }

  @discardableResult
  public func requestAccessibilityAccess() -> PermissionState {
    hasRequestedAccess = true
    diagnostics = provider.diagnostics(promptForAccessibility: true)
    if !diagnostics.accessibilityTrusted {
      openSystemSettings(for: .accessibility)
    }
    state = .checking
    return state
  }

  @discardableResult
  public func requestListenEventAccess() -> PermissionState {
    hasRequestedAccess = true
    let current = provider.diagnostics(promptForAccessibility: false)
    let listenEventAccess =
      current.listenEventAccess
      || provider.requestListenEventAccess()
    diagnostics = PermissionDiagnostics(
      accessibilityTrusted: current.accessibilityTrusted,
      listenEventAccess: listenEventAccess,
      postEventAccess: current.postEventAccess
    )
    if !listenEventAccess {
      openSystemSettings(for: .inputMonitoring)
    }
    state = .checking
    return state
  }

  @discardableResult
  public func requestPostEventAccess() -> PermissionState {
    hasRequestedAccess = true
    let current = provider.diagnostics(promptForAccessibility: false)
    let postEventAccess =
      current.postEventAccess
      || provider.requestPostEventAccess()
    diagnostics = PermissionDiagnostics(
      accessibilityTrusted: current.accessibilityTrusted,
      listenEventAccess: current.listenEventAccess,
      postEventAccess: postEventAccess
    )
    if !postEventAccess {
      openSystemSettings(for: .accessibility)
    }
    state = .checking
    return state
  }

  @discardableResult
  public func recordEventTapCreation(succeeded: Bool) -> PermissionState {
    state = succeeded ? .granted : .tapCreationFailed
    return state
  }

  private var hasAllRequiredAccess: Bool {
    diagnostics.accessibilityTrusted
      && diagnostics.listenEventAccess
      && diagnostics.postEventAccess
  }
}
