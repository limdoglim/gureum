import AppKit
import IOKit.hidsystem

/// Per IMK client. No text, polling, key replay or timers. A request is
/// superseded only when a second request arrives before its acknowledgement.
struct LayoutTransitions {
  private struct Request {
    let id: UInt64
    let mode: String
    let time: TimeInterval
  }
  private var requests: [Request] = []
  private var nextID: UInt64 = 0
  private var rightDown = false
  private var usedShift = false
  private var heldSwitch: KeyCode?
  static let acknowledgementWindow: TimeInterval = 0.15

  mutating func reset() {
    requests.removeAll()
    rightDown = false
    usedShift = false
    heldSwitch = nil
  }

  private mutating func expire(_ now: TimeInterval) {
    requests.removeAll { now - $0.time >= Self.acknowledgementWindow }
  }

  mutating func requested(_ mode: String, at now: TimeInterval) {
    expire(now)
    nextID &+= 1
    requests.append(Request(id: nextID, mode: mode, time: now))
    if requests.count > 8 { requests.removeFirst() }
  }

  /// IMK exposes the mode, not a request identifier. Never suppress an
  /// unrequested mode or cross an activation/click boundary. A pending echo
  /// may be discarded only once and only in the short overlap window.
  mutating func accepts(_ mode: String, current: String, at now: TimeInterval) -> Bool {
    expire(now)
    guard let i = requests.firstIndex(where: { $0.mode == mode }) else {
      requests.removeAll()
      return true
    }
    let request = requests.remove(at: i)
    return request.id == nextID || mode == current
  }

  mutating func flagsChanged(key: KeyCode?, flags: NSEvent.ModifierFlags, usage: Int) -> Bool {
    if !flags.contains(.shift) { usedShift = false }
    let target: (KeyCode, NSEvent.ModifierFlags, Int32, Int32)
    switch usage {
    case kHIDUsage_KeyboardRightGUI:
      target = (.rightCommand, .command, NX_DEVICERCMDKEYMASK, NX_DEVICELCMDKEYMASK)
    case kHIDUsage_KeyboardRightAlt:
      target = (.rightOption, .option, NX_DEVICERALTKEYMASK, NX_DEVICELALTKEYMASK)
    case kHIDUsage_KeyboardRightControl:
      target = (.rightControl, .control, NX_DEVICERCTLKEYMASK, NX_DEVICELCTLKEYMASK)
    default:
      rightDown = false
      return false
    }
    let hasRight = flags.rawValue & UInt(target.2) != 0
    let hasLeft = flags.rawValue & UInt(target.3) != 0
    let down = flags.contains(target.1) && (hasRight || !hasLeft)
    if !down { rightDown = false }
    guard key == target.0, down, !rightDown else { return false }
    rightDown = true
    return true
  }

  enum Action { case forward, consume, toggle, space }
  mutating func keyDown(
    _ key: KeyCode, flags: NSEvent.ModifierFlags, repeated: Bool,
    configuration: Configuration
  ) -> Action {
    let modifiers = flags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
    if !modifiers.contains(.shift) { usedShift = false }
    if repeated && heldSwitch == key { return .consume }
    if !repeated { heldSwitch = nil }
    #if GUREUM_PREVIEW
      if key == .f19 && modifiers.subtracting(.function).isEmpty
        && configuration.bool(forKey: PreviewCaps.preference)
      {
        heldSwitch = key
        return repeated ? .consume : .toggle
      }
    #endif
    if key == .f18 && configuration.rightToggleKey == Configuration.dedicatedF18
      && modifiers.subtracting(.function).isEmpty
    {
      heldSwitch = key
      return repeated ? .consume : .toggle
    }
    let exchange = configuration.inputModeExchangeKey
    if key == .space && modifiers == .shift && exchange?.0 == key && exchange?.1 == .shift
      && usedShift && configuration.protectShiftSpace
    {
      return .space
    }
    if modifiers.contains(.shift) && key != .space { usedShift = true }
    if [exchange, configuration.inputModeKoreanKey, configuration.inputModeEnglishKey]
      .contains(where: { $0?.0 == key && $0?.1 == modifiers })
    {
      heldSwitch = key
      if repeated { return .consume }
    }
    return .forward
  }
}
