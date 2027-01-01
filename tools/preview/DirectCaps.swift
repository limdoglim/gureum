import AppKit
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
/// run on the main run loop, with no exclusive access or event tap.
final class DirectCaps {
  private var manager: IOHIDManager?
  private var edges = CapsEdges<ObjectIdentifier>()
  private(set) var state = "off"
  private let listen = kIOHIDRequestTypeListenEvent

  private var activeDevice: ObjectIdentifier?
  var holdingCaps: Bool { activeDevice != nil }
  private var hold: CapsHold<FrontWindow>?
  let sender = JumpSender()
  private var remote: JumpGesture?
  private var timer: Timer?
  private var latch: CapsLatch?
  private var lastLock: Bool?
  private var writeFailed = false
  var lockStatus: String {
    if writeFailed { return "failed" }
    return latch?.state == nil ? "unavailable" : "ready"
  }
  private var wantsHold: Bool {
    Configuration.shared.object(forKey: "PreviewCapsHold") as? Bool ?? true
  }

  func cancelHold() {
    timer?.invalidate()
    timer = nil
    hold = nil
    remote = nil
    activeDevice = nil
    lastLock = latch?.state
  }

  func checkContext() {
    if let remote,
      IsSecureEventInputEnabled()
        || FrontWindow.current(for: JumpSender.viewer) != remote.window
    {
      cancelHold()
    }
    guard let pending = hold else { return }
    if IsSecureEventInputEnabled() || PreviewCaps.shared.selected != pending.destination
      || FrontWindow.current(for: pending.window.bundle) != pending.window
    {
      cancelHold()
    }
  }

  func inputBegan() -> Bool? {
    guard let pending = hold else { return nil }
    guard !IsSecureEventInputEnabled(), pending.generation == PreviewCaps.shared.generation,
      ProcessInfo.processInfo.systemUptime - pending.started < 3,
      FrontWindow.current(for: pending.window.bundle) == pending.window
    else {
      cancelHold()
      return nil
    }
    hold?.inputBegan()
    return pending.initialLock
  }

  private static let secondsPerTick: TimeInterval = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return Double(info.numer) / Double(info.denom) / 1_000_000_000
  }()

  private static func instant(_ value: IOHIDValue) -> TimeInterval {
    Double(IOHIDValueGetTimeStamp(value)) * secondsPerTick
  }

  private func pressed(_ device: ObjectIdentifier, value: IOHIDValue) {
    if activeDevice != nil { cancelHold() }
    let count = CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
    let start = Self.instant(value)
    let age = ProcessInfo.processInfo.systemUptime - start
    guard age >= -0.01, age < 1 else { return }
    // The OS may have just changed the latch before our raw HID callback.
    let current = latch?.state
    let nearFlagChange =
      CGEventSource.secondsSinceLastEventType(
        .combinedSessionState, eventType: .flagsChanged) < 0.10
    let initial = nearFlagChange ? (lastLock ?? current) : current
    if sender.ownsPress {
      guard
        let gesture = sender.begin(start: start, count: count, hold: wantsHold, initial: initial)
      else { return }
      if !gesture.allowHold {
        sender.send(gesture)
        return
      }
      activeDevice = device
      remote = gesture
      scheduleHold(value, start: start)
      return
    }
    let caps = PreviewCaps.shared
    guard let (window, original, destination) = caps.directPressed(),
      let initial
    else { return }
    activeDevice = device
    hold = CapsHold(
      window: window, original: original, destination: destination,
      generation: caps.generation, inputCount: count, started: start, initialLock: initial,
      longPress: wantsHold)
    if wantsHold { scheduleHold(value, start: start) }
  }

  private func scheduleHold(_ value: IOHIDValue, start: TimeInterval) {
    let deadline = start + CapsHold<FrontWindow>.threshold
    let next = Timer(
      fire: Date(timeIntervalSinceNow: max(0, deadline - ProcessInfo.processInfo.systemUptime)),
      interval: 0, repeats: false
    ) { [weak self] fired in
      guard let self, self.timer === fired else { return }
      self.checkContext()
      guard self.timer === fired else { return }
      // A queued key-up can still be waiting behind a slow input-source change.
      // If the physical state cannot be checked, rely on the hardware release time.
      let element = IOHIDValueGetElement(value)
      var live = Unmanaged.passUnretained(value)
      guard !IsSecureEventInputEnabled(),
        IOHIDDeviceGetValue(IOHIDElementGetDevice(element), element, &live) == kIOReturnSuccess,
        IOHIDValueGetIntegerValue(live.takeUnretainedValue()) == 1,
        IOHIDValueGetTimeStamp(value) == IOHIDValueGetTimeStamp(live.takeUnretainedValue())
      else { return }
      self.resolve(release: false, instant: ProcessInfo.processInfo.systemUptime)
    }
    timer = next
    RunLoop.main.add(next, forMode: .common)
  }

  private func resolve(release: Bool, instant: TimeInterval) {
    if let remote {
      if !release && instant - remote.started < CapsHold<FrontWindow>.threshold { return }
      defer { cancelHold() }
      guard IOHIDCheckAccess(listen) == kIOHIDAccessTypeGranted, sender.ownsPress,
        JumpSender.unmodified
      else { return }
      switch remote.resolve(
        now: instant, release: release,
        count: CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown),
        current: FrontWindow.current(for: JumpSender.viewer), secure: IsSecureEventInputEnabled())
      {
      case .toggle: sender.send(remote)
      case .lock(let desired): writeFailed = latch?.apply(desired) != true
      case nil: break
      }
      return
    }
    guard var pending = hold, !IsSecureEventInputEnabled(),
      IOHIDCheckAccess(listen) == kIOHIDAccessTypeGranted
    else {
      cancelHold()
      return
    }
    let caps = PreviewCaps.shared
    let target = pending.destination
    let window = pending.window
    if !wantsHold { pending.inputBegan() }
    let desired = pending.resolve(
      now: instant,
      secure: IsSecureEventInputEnabled(), current: FrontWindow.current(for: window.bundle),
      selected: caps.selected, generation: caps.generation,
      inputCount: CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown),
      release: release
    ) { caps.restore($0, from: target, window: window) }
    if let desired, !IsSecureEventInputEnabled() {
      writeFailed = latch?.apply(desired) != true
    }
    if release || pending.toggled || pending.cancelled {
      cancelHold()
    } else {
      hold = pending
    }
  }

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
      latch = CapsLatch()
      lastLock = latch?.state
      writeFailed = false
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
          let device = ObjectIdentifier(IOHIDElementGetDevice(element))
          let page = IOHIDElementGetUsagePage(element)
          let usage = IOHIDElementGetUsage(element)
          let raw = IOHIDValueGetIntegerValue(value)
          guard owner.manager != nil, page == kHIDPage_KeyboardOrKeypad,
            usage == kHIDUsage_KeyboardCapsLock
          else { return }
          if owner.edges.accept(
            device: device, page: page, usage: usage,
            value: raw, secure: IsSecureEventInputEnabled())
          {
            owner.pressed(device, value: value)
          } else if raw == 0 {
            if owner.activeDevice == device {
              owner.resolve(release: true, instant: DirectCaps.instant(value))
            }
            if owner.activeDevice == nil { owner.lastLock = owner.latch?.state }
          }
        }, context)
      IOHIDManagerRegisterDeviceRemovalCallback(
        source,
        { ctx, _, _, device in
          guard let ctx else { return }
          let owner = Unmanaged<DirectCaps>.fromOpaque(ctx).takeUnretainedValue()
          owner.edges.remove(ObjectIdentifier(device))
          if owner.activeDevice == ObjectIdentifier(device) { owner.cancelHold() }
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
    sender.invalidate()
    cancelHold()
    latch = nil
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
