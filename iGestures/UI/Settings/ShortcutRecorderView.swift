import AppKit
import SwiftUI

struct ShortcutRecorderView: NSViewRepresentable {
  @Binding var shortcut: KeyboardShortcut
  let model: AppModel

  func makeNSView(context: Context) -> ShortcutRecorderControl {
    let control = ShortcutRecorderControl()
    control.shortcut = shortcut
    control.onChange = { shortcut in
      self.shortcut = shortcut
    }
    configureCapture(for: control)
    return control
  }

  func updateNSView(
    _ control: ShortcutRecorderControl,
    context: Context
  ) {
    control.shortcut = shortcut
    control.onChange = { shortcut in
      self.shortcut = shortcut
    }
    configureCapture(for: control)
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    nsView: ShortcutRecorderControl,
    context: Context
  ) -> CGSize {
    CGSize(
      width: proposal.width ?? ShortcutRecorderControl.defaultWidth,
      height: proposal.height ?? ShortcutRecorderControl.controlHeight
    )
  }

  private func configureCapture(
    for control: ShortcutRecorderControl
  ) {
    control.beginSystemCapture = { handler in
      model.beginShortcutRecording(handler)
    }
    control.endSystemCapture = { id in
      model.endShortcutRecording(id: id)
    }
  }
}

@available(macOS 26.0, *)
private final class PassthroughGlassEffectView: NSGlassEffectView {
  override func hitTest(_ point: NSPoint) -> NSView? {
    nil
  }
}

@MainActor
final class ShortcutRecorderControl: NSControl {
  static let defaultWidth: CGFloat = 120
  static let minimumWidth: CGFloat = 96
  static let controlHeight: CGFloat = 24

  var shortcut = ShortcutRecordingSession.emptyShortcut {
    didSet {
      if session?.isRecording != true {
        updateLabel()
      }
    }
  }
  var onChange: ((KeyboardShortcut) -> Void)?
  var beginSystemCapture:
    (
      (@escaping EventTapManager.ShortcutRecordingHandler) -> UUID
    )?
  var endSystemCapture: ((UUID) -> Void)?

  private let label = NonInteractiveTextField(labelWithString: "")
  private var glassViewStorage: NSView?
  private var session: ShortcutRecordingSession?
  private var systemCaptureID: UUID?
  private var captureGeneration = 0
  private var labelLeading: NSLayoutConstraint!
  private let bars = (0..<3).map { _ in CALayer() }

  override var intrinsicContentSize: NSSize {
    NSSize(width: Self.defaultWidth, height: Self.controlHeight)
  }

  override var firstBaselineOffsetFromTop: CGFloat {
    let labelHeight = label.intrinsicContentSize.height
    let topInset = max(0, (Self.controlHeight - labelHeight) / 2)
    return topInset + label.firstBaselineOffsetFromTop
  }

  override var lastBaselineOffsetFromBottom: CGFloat {
    let labelHeight = label.intrinsicContentSize.height
    let bottomInset = max(0, (Self.controlHeight - labelHeight) / 2)
    return bottomInset + label.lastBaselineOffsetFromBottom
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    let radius = Self.controlHeight / 2
    layer?.cornerRadius = radius
    layer?.cornerCurve = .continuous
    if #available(macOS 26.0, *) {
      layer?.borderWidth = 0
      let glassView = PassthroughGlassEffectView(frame: bounds)
      glassView.autoresizingMask = [.width, .height]
      glassView.cornerRadius = radius
      glassView.style = .regular
      addSubview(glassView)
      glassViewStorage = glassView
    } else {
      layer?.borderWidth = 1
    }
    for (index, bar) in bars.enumerated() {
      let height: CGFloat = index == 1 ? 11 : 7
      bar.bounds = CGRect(x: 0, y: 0, width: 2, height: height)
      bar.position = CGPoint(x: 10 + 4 * index, y: 12)
      bar.cornerRadius = 1
      bar.zPosition = 1
      bar.isHidden = true
      layer?.addSublayer(bar)
    }
    target = self
    action = #selector(beginRecording)

    label.font = .systemFont(ofSize: 12, weight: .medium)
    label.alignment = .center
    label.lineBreakMode = .byTruncatingMiddle
    label.wantsLayer = true
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    labelLeading = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)
    NSLayoutConstraint.activate([
      labelLeading,
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumWidth),
      heightAnchor.constraint(equalToConstant: Self.controlHeight),
    ])
    updateAppearance()
    updateLabel()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var acceptsFirstResponder: Bool {
    true
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    true
  }

  override func mouseDown(with event: NSEvent) {
    beginRecording()
  }

  @objc private func beginRecording() {
    guard window?.makeFirstResponder(self) == true else { return }
    stopSystemCapture()
    captureGeneration &+= 1
    let started = captureGeneration
    label.layer?.removeAnimation(forKey: "shortcutCommit")
    var recording = ShortcutRecordingSession(shortcut: shortcut)
    recording.begin()
    session = recording
    systemCaptureID = beginSystemCapture? { [weak self] keyCode, modifiers in
      Task { @MainActor [weak self] in
        guard let self, captureGeneration == started else { return }
        handleKeyDown(
          keyCode: keyCode,
          modifiers: modifiers
        )
      }
    }
    label.stringValue = String(localized: "Press Shortcut…")
    updateAppearance()
  }

  override func keyDown(with event: NSEvent) {
    guard session != nil else {
      super.keyDown(with: event)
      return
    }

    handleKeyDown(
      keyCode: event.keyCode,
      modifiers: UInt64(event.modifierFlags.rawValue)
    )
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard session != nil else {
      return super.performKeyEquivalent(with: event)
    }
    handleKeyDown(
      keyCode: event.keyCode,
      modifiers: UInt64(event.modifierFlags.rawValue)
    )
    return true
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if let window {
      NSWorkspace.shared.notificationCenter.removeObserver(
        self, name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.didResignKeyNotification, object: window)
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
      cancelRecording()
    }
    if let newWindow {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(accessibilityChanged),
        name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
      )
      updateAppearance()
      for name in [NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification]
      {
        NotificationCenter.default.addObserver(
          self, selector: #selector(windowActivityChanged), name: name, object: newWindow
        )
      }
    }
    super.viewWillMove(toWindow: newWindow)
  }

  override func viewDidHide() {
    super.viewDidHide()
    cancelRecording()
  }

  @objc private func windowActivityChanged() {
    if window?.isKeyWindow != true || window?.occlusionState.contains(.visible) != true {
      cancelRecording()
    }
  }

  @objc private func accessibilityChanged() {
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      label.layer?.removeAnimation(forKey: "shortcutCommit")
    }
    updateAppearance()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateAppearance()
  }

  private func handleKeyDown(
    keyCode: UInt16,
    modifiers: UInt64
  ) {
    guard var recording = session else { return }
    let result = recording.handleKeyDown(
      keyCode: keyCode,
      modifiers: modifiers
    )
    session = recording

    switch result {
    case .recorded(let shortcut):
      commit(shortcut)
    case .cleared:
      commit(ShortcutRecordingSession.emptyShortcut)
    case .cancelled:
      cancelRecording()
    case .ignored:
      break
    }
  }

  override func resignFirstResponder() -> Bool {
    cancelRecording()
    return super.resignFirstResponder()
  }

  private func commit(_ shortcut: KeyboardShortcut) {
    if window?.isKeyWindow == true, !isHiddenOrHasHiddenAncestor {
      let change = CATransition()
      change.duration = 0.15
      change.timingFunction = CAMediaTimingFunction(name: .easeOut)
      if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        change.type = .fade
      } else {
        change.type = .push
        change.subtype = .fromTop
      }
      label.layer?.add(change, forKey: "shortcutCommit")
    }
    session = nil
    self.shortcut = shortcut
    stopSystemCapture()
    onChange?(shortcut)
    updateAppearance()
  }

  private func cancelRecording() {
    label.layer?.removeAnimation(forKey: "shortcutCommit")
    session = nil
    stopSystemCapture()
    updateLabel()
    updateAppearance()
  }

  private func stopSystemCapture() {
    guard let systemCaptureID else { return }
    self.systemCaptureID = nil
    endSystemCapture?(systemCaptureID)
  }

  private func updateLabel() {
    label.stringValue = KeyboardShortcutFormatter.string(for: shortcut)
  }

  private func updateAppearance() {
    let listening =
      session?.isRecording == true && window?.isKeyWindow == true
      && !isHiddenOrHasHiddenAncestor
    let animate = listening && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    labelLeading?.constant = listening ? 22 : 8
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.removeAnimation(forKey: "listeningBorder")
      for (index, bar) in bars.enumerated() {
        bar.removeAnimation(forKey: "listeningBar")
        bar.isHidden = !listening
        bar.backgroundColor = NSColor.controlAccentColor.cgColor
        if animate {
          let wave = CABasicAnimation(keyPath: "transform.scale.y")
          wave.fromValue = 0.55
          wave.toValue = 1.12
          wave.duration = 0.44
          wave.timeOffset = Double(index) * 0.17
          wave.autoreverses = true
          wave.repeatCount = .infinity
          wave.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          bar.add(wave, forKey: "listeningBar")
        }
      }
      if animate {
        let pulse = CABasicAnimation(keyPath: "borderColor")
        pulse.fromValue = NSColor.controlAccentColor.withAlphaComponent(0.48).cgColor
        pulse.toValue = NSColor.controlAccentColor.cgColor
        pulse.duration = 0.85
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(pulse, forKey: "listeningBorder")
      }
      if #available(macOS 26.0, *),
        let glassView = glassViewStorage as? NSGlassEffectView
      {
        layer?.borderWidth = listening ? 1.5 : 0
        layer?.borderColor = (listening ? NSColor.controlAccentColor : NSColor.clear).cgColor
        layer?.backgroundColor = (solid ? NSColor.controlBackgroundColor : NSColor.clear).cgColor
        glassView.isHidden = solid
        glassView.tintColor =
          listening && !solid
          ? NSColor.controlAccentColor.withAlphaComponent(0.14)
          : nil
      } else {
        layer?.borderColor =
          (listening ? NSColor.controlAccentColor : NSColor.separatorColor)
          .cgColor
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
      }
      label.textColor = NSColor.labelColor
    }
  }
}

private final class NonInteractiveTextField: NSTextField {
  override func hitTest(_ point: NSPoint) -> NSView? {
    nil
  }
}
