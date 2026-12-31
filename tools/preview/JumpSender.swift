import AppKit
import Carbon
import IOKit.hid
import os

/// A remote toggle cannot be rolled back safely. Decide once, on release
/// when long press is enabled. The latch always belongs to the local Mac.
struct JumpGesture {
  enum Action: Equatable {
    case toggle
    case lock(Bool)
  }
  let window: FrontWindow
  let started: TimeInterval
  let inputCount: UInt32
  let allowHold: Bool
  let initialLock: Bool?

  func resolve(
    now: TimeInterval, release: Bool, count: UInt32, current: FrontWindow?, secure: Bool
  ) -> Action? {
    let age = now - started
    guard !secure, age >= 0, age < 3, current == window, window.bundle == JumpSender.viewer
    else { return nil }
    if !allowHold { return .toggle }
    if age >= CapsHold<FrontWindow>.threshold {
      guard count == inputCount, let initialLock else { return nil }
      return .lock(!initialLock)
    }
    return release ? .toggle : nil
  }
}

final class JumpSender {
  static let viewer = "com.p5sys.jump.mac.viewer"
  private let work = DispatchQueue(label: "org.youknowone.Gureum.preview.jump", qos: .userInitiated)
  private let epoch = OSAllocatedUnfairLock(initialState: UInt64(0))
  private var failed = false
  private var enabled: Bool { Configuration.shared.bool(forKey: "PreviewJumpNative") }

  func status(direct: String) -> String {
    guard enabled else { return "off" }
    if direct == "off" { return "directOff" }
    if direct != "listening" || !JumpControl.trusted() { return "permission" }
    return failed ? "failed" : "ready"
  }

  func invalidate(reset: Bool = false) {
    epoch.withLock { $0 &+= 1 }
    if reset { failed = false }
  }

  static var unmodified: Bool {
    CGEventSource.flagsState(.hidSystemState)
      .intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn])
      .isEmpty
  }

  /// Fail closed inside Jump. A failed send must never switch the local IME.
  var ownsPress: Bool {
    enabled && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.viewer
  }

  func begin(start: TimeInterval, count: UInt32, hold: Bool, initial: Bool?) -> JumpGesture? {
    guard ownsPress, Self.unmodified, !IsSecureEventInputEnabled(),
      let window = FrontWindow.current(for: Self.viewer)
    else { return nil }
    return JumpGesture(
      window: window, started: start, inputCount: count, allowHold: hold, initialLock: initial)
  }

  func send(_ gesture: JumpGesture) {
    let generation = epoch.withLock { $0 }
    let deadline = ProcessInfo.processInfo.systemUptime + 0.4
    work.async { [weak self] in
      guard let self else { return }
      func valid() -> Bool {
        self.epoch.withLock { $0 == generation }
          && ProcessInfo.processInfo.systemUptime <= deadline
          && Self.unmodified && !IsSecureEventInputEnabled()
          && IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
      }
      guard valid(), let app = NSRunningApplication(processIdentifier: gesture.window.pid) else {
        return
      }
      // There is no acknowledgement. Retrying could undo a successful switch.
      let ok = JumpControl.deliver(to: app, window: gesture.window, stillValid: valid)
      DispatchQueue.main.async {
        if self.epoch.withLock({ $0 == generation }) { self.failed = !ok }
      }
    }
  }

  static func selfTest() {
    let window = FrontWindow(bundle: viewer, pid: 12, id: 10)
    let other = FrontWindow(bundle: viewer, pid: 12, id: 11)
    let outside = FrontWindow(bundle: "com.example.editor", pid: 12, id: 10)
    var tests = 0
    for hold in [true, false] {
      for initial: Bool? in [true, false, nil] {
        for ms in [-1, 0, 40, 499, 500, 501, 2500, 3000] {
          let gesture = JumpGesture(
            window: window, started: 0, inputCount: 9, allowHold: hold, initialLock: initial)
          for end in [true, false] {
            func result(
              _ current: FrontWindow?, typing: Bool = false,
              secure: Bool = false
            ) -> JumpGesture.Action? {
              tests += 1
              return gesture.resolve(
                now: Double(ms) / 1000, release: end, count: typing ? 10 : 9,
                current: current, secure: secure)
            }
            let expected: JumpGesture.Action?
            if ms < 0 || ms >= 3000 {
              expected = nil
            } else if !hold {
              expected = .toggle
            } else if ms >= 500 {
              expected = initial.map { .lock(!$0) }
            } else {
              expected = end ? .toggle : nil
            }
            precondition(result(window) == expected)
            precondition(result(window, typing: true) == (hold && ms >= 500 ? nil : expected))
            precondition(result(window, secure: true) == nil)
            precondition(result(other) == nil && result(outside) == nil && result(nil) == nil)
          }
        }
      }
    }
    print("Jump tap, local hold, focus, secure input, typing and timeout tests OK (\(tests))")
  }
}
