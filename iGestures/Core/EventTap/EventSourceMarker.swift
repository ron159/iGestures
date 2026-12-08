@preconcurrency import CoreGraphics

public enum EventSourceMarker {
  public static let syntheticEventUserData: Int64 = 0x4D_47_56_4E_45_58_54

  public static func isSynthetic(_ userData: Int64) -> Bool {
    userData == syntheticEventUserData
  }

  public static func markSynthetic(_ event: CGEvent) {
    event.setIntegerValueField(
      .eventSourceUserData,
      value: syntheticEventUserData
    )
    guard
      event.getIntegerValueField(.eventSourceUserData)
        != syntheticEventUserData
    else {
      return
    }
    let source =
      CGEventSource(event: event)
      ?? CGEventSource(stateID: .privateState)
    source?.userData = syntheticEventUserData
    event.setSource(source)
    event.setIntegerValueField(
      .eventSourceUserData,
      value: syntheticEventUserData
    )
  }
}
