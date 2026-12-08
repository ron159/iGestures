import AppKit

public protocol FrontmostAppProviding: Sendable {
  func currentBundleID(at screenPoint: CGPoint?) -> String?
}

public struct SystemFrontmostAppProvider: FrontmostAppProviding {
  public init() {}

  public func currentBundleID(at screenPoint: CGPoint?) -> String? {
    if let screenPoint,
      let ownerPID = frontmostWindowOwnerPID(at: screenPoint),
      let bundleID = NSRunningApplication(
        processIdentifier: ownerPID
      )?.bundleIdentifier
    {
      return bundleID
    }
    return NSWorkspace.shared.frontmostApplication?.bundleIdentifier
  }

  private func frontmostWindowOwnerPID(at point: CGPoint) -> pid_t? {
    guard
      let windowInfo = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements],
        kCGNullWindowID
      )
    else {
      return nil
    }
    return FrontmostWindowResolver.ownerPID(
      at: point,
      rawWindowList: windowInfo
    )
  }
}

struct ApplicationWindowDescriptor: Equatable {
  let bounds: CGRect
  let layer: Int
  let alpha: Double
  let ownerPID: pid_t

  init(
    bounds: CGRect,
    layer: Int = 0,
    alpha: Double = 1,
    ownerPID: pid_t
  ) {
    self.bounds = bounds
    self.layer = layer
    self.alpha = alpha
    self.ownerPID = ownerPID
  }

  init?(windowInfo: [String: Any]) {
    guard
      let bounds = Self.windowBounds(
        from: windowInfo[kCGWindowBounds as String]
      ),
      let layer = (windowInfo[kCGWindowLayer as String] as? NSNumber)?
        .intValue,
      let ownerPID = (windowInfo[kCGWindowOwnerPID as String] as? NSNumber)?
        .int32Value
    else {
      return nil
    }
    self.init(
      bounds: bounds,
      layer: layer,
      alpha: (windowInfo[kCGWindowAlpha as String] as? NSNumber)?
        .doubleValue ?? 1,
      ownerPID: ownerPID
    )
  }

  private static func windowBounds(from value: Any?) -> CGRect? {
    guard
      let values = value as? [String: NSNumber],
      let x = values["X"],
      let y = values["Y"],
      let width = values["Width"],
      let height = values["Height"]
    else {
      return nil
    }
    return CGRect(
      x: x.doubleValue,
      y: y.doubleValue,
      width: width.doubleValue,
      height: height.doubleValue
    )
  }
}

enum FrontmostWindowResolver {
  static func ownerPID(
    at point: CGPoint,
    windows: [ApplicationWindowDescriptor]
  ) -> pid_t? {
    windows.first {
      $0.layer == 0
        && $0.alpha > 0
        && $0.bounds.contains(point)
    }?.ownerPID
  }

  static func ownerPID(
    at point: CGPoint,
    rawWindowList: CFArray
  ) -> pid_t? {
    let boundsKey = Unmanaged.passUnretained(kCGWindowBounds).toOpaque()
    let layerKey = Unmanaged.passUnretained(kCGWindowLayer).toOpaque()
    let alphaKey = Unmanaged.passUnretained(kCGWindowAlpha).toOpaque()
    let ownerPIDKey = Unmanaged.passUnretained(kCGWindowOwnerPID).toOpaque()
    let count = CFArrayGetCount(rawWindowList)
    let dictionaryTypeID = CFDictionaryGetTypeID()
    let numberTypeID = CFNumberGetTypeID()

    for index in 0..<count {
      guard let rawEntry = CFArrayGetValueAtIndex(rawWindowList, index) else {
        continue
      }
      let entryObject = Unmanaged<CFTypeRef>.fromOpaque(rawEntry).takeUnretainedValue()
      guard CFGetTypeID(entryObject) == dictionaryTypeID else {
        continue
      }
      let dictionary = unsafeDowncast(entryObject, to: CFDictionary.self)

      guard
        let layer = intValue(
          forKey: layerKey,
          in: dictionary,
          numberTypeID: numberTypeID
        ),
        layer == 0
      else {
        continue
      }

      let alpha =
        doubleValue(
          forKey: alphaKey,
          in: dictionary,
          numberTypeID: numberTypeID
        ) ?? 1
      guard alpha > 0 else {
        continue
      }

      guard
        let rawBounds = CFDictionaryGetValue(dictionary, boundsKey)
      else {
        continue
      }
      let boundsObject = Unmanaged<CFTypeRef>.fromOpaque(rawBounds).takeUnretainedValue()
      guard CFGetTypeID(boundsObject) == dictionaryTypeID else {
        continue
      }
      let boundsDictionary = unsafeDowncast(boundsObject, to: CFDictionary.self)
      guard
        let bounds = CGRect(dictionaryRepresentation: boundsDictionary),
        bounds.contains(point)
      else {
        continue
      }

      if let ownerPID = int32Value(
        forKey: ownerPIDKey,
        in: dictionary,
        numberTypeID: numberTypeID
      ) {
        return ownerPID
      }
    }
    return nil
  }

  private static func intValue(
    forKey key: UnsafeRawPointer,
    in dictionary: CFDictionary,
    numberTypeID: CFTypeID
  ) -> Int? {
    guard let rawValue = CFDictionaryGetValue(dictionary, key) else {
      return nil
    }
    let object = Unmanaged<CFTypeRef>.fromOpaque(rawValue).takeUnretainedValue()
    guard CFGetTypeID(object) == numberTypeID else {
      return nil
    }
    var value = 0
    guard CFNumberGetValue(unsafeDowncast(object, to: CFNumber.self), .intType, &value) else {
      return nil
    }
    return value
  }

  private static func int32Value(
    forKey key: UnsafeRawPointer,
    in dictionary: CFDictionary,
    numberTypeID: CFTypeID
  ) -> pid_t? {
    guard let rawValue = CFDictionaryGetValue(dictionary, key) else {
      return nil
    }
    let object = Unmanaged<CFTypeRef>.fromOpaque(rawValue).takeUnretainedValue()
    guard CFGetTypeID(object) == numberTypeID else {
      return nil
    }
    var value: Int32 = 0
    guard CFNumberGetValue(unsafeDowncast(object, to: CFNumber.self), .sInt32Type, &value) else {
      return nil
    }
    return value
  }

  private static func doubleValue(
    forKey key: UnsafeRawPointer,
    in dictionary: CFDictionary,
    numberTypeID: CFTypeID
  ) -> Double? {
    guard let rawValue = CFDictionaryGetValue(dictionary, key) else {
      return nil
    }
    let object = Unmanaged<CFTypeRef>.fromOpaque(rawValue).takeUnretainedValue()
    guard CFGetTypeID(object) == numberTypeID else {
      return nil
    }
    var value = 0.0
    guard CFNumberGetValue(unsafeDowncast(object, to: CFNumber.self), .doubleType, &value) else {
      return nil
    }
    return value
  }
}
