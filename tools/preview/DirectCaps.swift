import Carbon
import IOKit.hid
import IOKit.hidsystem

/// IOHID values are device-specific. Never switch on release, a held-key
/// repeat, or the tail of a press that began while secure input was on.
struct CapsEdges<Device: Hashable> {
  private var held = Set<Device>()
  mutating func remove(_ device: Device) { held.remove(device) }
  mutating func accept(
    device: Device, page: UInt32, usage: UInt32, value: Int, secure: Bool
  ) -> Bool {
    guard page == kHIDPage_KeyboardOrKeypad, usage == kHIDUsage_KeyboardCapsLock else {
      return false
    }
    if value == 0 {
      remove(device)
      return false
    }
    guard value == 1, held.insert(device).inserted else { return false }
    return !secure
  }

  static func selfTest() {
    var edges = CapsEdges<Int>()
    func press(_ key: Int, _ value: Int, _ secure: Bool = false) -> Bool {
      edges.accept(device: key, page: 7, usage: 57, value: value, secure: secure)
    }
    precondition(!edges.accept(device: 1, page: 7, usage: 4, value: 1, secure: false))
    precondition(!edges.accept(device: 1, page: 8, usage: 57, value: 1, secure: false))
    precondition(!press(1, 0) && press(1, 1) && !press(1, 1) && !press(1, 2))
    precondition(press(2, 1) && !press(1, 0) && !press(2, 1))
    edges.remove(2)
    precondition(press(2, 1))
    precondition(!press(1, 1, true) && !press(1, 1) && !press(1, 0))
    for _ in 0..<1000 { precondition(press(1, 1) && !press(1, 0)) }
    print("Caps Lock HID filter, short taps, repeat, secure input and disconnect OK")
  }
}

/// Owned by PreviewCaps.shared for the IMK process lifetime. All callbacks
/// run on the main run loop, with no exclusive access, event tap or key posting.
final class DirectCaps {
  private var manager: IOHIDManager?
  private var edges = CapsEdges<ObjectIdentifier>()
  private(set) var state = "off"
  private let listen = kIOHIDRequestTypeListenEvent

  func update(enabled: Bool, request: Bool = false) {
    guard enabled else {
      stop()
      state = "off"
      return
    }
    if request && IOHIDCheckAccess(listen) == kIOHIDAccessTypeUnknown {
      _ = IOHIDRequestAccess(listen)
    }
    guard IOHIDCheckAccess(listen) == kIOHIDAccessTypeGranted else {
      stop()
      state = "permission"
      return
    }
    if manager == nil {
      let source = IOHIDManagerCreate(kCFAllocatorDefault, 0)
      IOHIDManagerSetDeviceMatching(
        source,
        [
          kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
          kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ] as CFDictionary)
      // Filter before delivery. Even the callback only handles a Caps Lock
      // element, never a whole keyboard report or character data.
      IOHIDManagerSetInputValueMatching(
        source,
        [
          kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad,
          kIOHIDElementUsageKey: kHIDUsage_KeyboardCapsLock,
        ] as CFDictionary)
      let context = Unmanaged.passUnretained(self).toOpaque()
      IOHIDManagerRegisterInputValueCallback(
        source,
        { ctx, result, _, value in
          guard let ctx, result == kIOReturnSuccess else { return }
          let owner = Unmanaged<DirectCaps>.fromOpaque(ctx).takeUnretainedValue()
          let element = IOHIDValueGetElement(value)
          let device = IOHIDElementGetDevice(element)
          guard owner.manager != nil,
            owner.edges.accept(
              device: ObjectIdentifier(device), page: IOHIDElementGetUsagePage(element),
              usage: IOHIDElementGetUsage(element), value: IOHIDValueGetIntegerValue(value),
              secure: IsSecureEventInputEnabled())
          else { return }
          PreviewCaps.shared.directPressed()
        }, context)
      IOHIDManagerRegisterDeviceRemovalCallback(
        source,
        { ctx, _, _, device in
          guard let ctx else { return }
          let owner = Unmanaged<DirectCaps>.fromOpaque(ctx).takeUnretainedValue()
          owner.edges.remove(ObjectIdentifier(device))
        }, context)
      IOHIDManagerScheduleWithRunLoop(
        source, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
      manager = source
      guard IOHIDManagerOpen(source, 0) == kIOReturnSuccess else {
        stop()
        state = "failed"
        return
      }
    }
    if let manager, let devices = IOHIDManagerCopyDevices(manager), CFSetGetCount(devices) > 0 {
      state = "listening"
    } else {
      state = "missing"
    }
  }

  private func stop() {
    guard let source = manager else { return }
    manager = nil
    IOHIDManagerRegisterInputValueCallback(source, nil, nil)
    IOHIDManagerRegisterDeviceRemovalCallback(source, nil, nil)
    IOHIDManagerUnscheduleFromRunLoop(
      source, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    IOHIDManagerClose(source, 0)
    edges = CapsEdges()
  }
}
