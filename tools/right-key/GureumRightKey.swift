// Optional foreground key adapter. The IME owns composition and mode changes.
import AppKit
import ApplicationServices
import Carbon
import IOKit.hidsystem

private let right = CGEventFlags(rawValue: UInt64(NX_DEVICERCMDKEYMASK))
private let left = CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK))
private let marker: Int64 = 0x475552465F463138

// Never queue a character or a deferred toggle. Once a press has been claimed,
// finish suppressing its modifier even if the input source changes mid-press.
private struct RightCommand {
  private var claimed = false

  // nil consumes an event. Otherwise forward the original, changing only its flags.
  mutating func filter(
    _ type: CGEventType, code: Int64, flags: CGEventFlags, repeated: Bool = false,
    post: () -> Bool
  ) -> CGEventFlags? {
    let isRight = type == .flagsChanged && code == kVK_RightCommand
    if !flags.contains(right) {
      let consumedUp = claimed && isRight
      claimed = false  // Also recover if a release was missed while input was secure.
      return consumedUp ? nil : flags
    }
    if isRight {
      if claimed { return nil }
      guard !repeated, flags.contains(.maskCommand), post() else { return flags }
      claimed = true
      return nil
    }
    guard claimed else { return flags }
    var result = flags.subtracting(right)
    if !flags.contains(left) { result.remove(.maskCommand) }
    return result
  }
}

private enum Scope {
  case normal, preview

  var suite: String {
    self == .preview ? "org.youknowone.Gureum.preview" : "org.youknowone.Gureum"
  }

  func f18Enabled(_ stored: [String: Any]?) -> Bool {
    (stored?["RightToggleKey"] as? Int) == -18
  }

  func includes(_ source: String) -> Bool {
    let base = "org.youknowone.inputmethod.Gureum."
    switch self {
    case .normal:
      return source.hasPrefix(base) && !source.hasPrefix(base + "preview")
    case .preview:
      return source == base + "preview.han2" || source == base + "preview.qwerty"
    }
  }
}

private func isEligible(source: String, target: Int64, before: pid_t, after: pid_t,
                        scope: Scope = .normal) -> Bool {
  scope.includes(source) && before > 0 && after == before &&
    (target == 0 || target == Int64(before))
}

private func makePulse() -> [CGEvent]? {
  guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: true),
        let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: false)
  else { return nil }
  for event in [down, up] {
    event.flags = []
    event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
    event.setIntegerValueField(.eventSourceUserData, value: marker)
  }
  return [down, up]
}

private func postToggle(_ proxy: CGEventTapProxy, target: Int64, scope: Scope) -> Bool {
  // Query TIS only for a new right Command press, never for ordinary typing.
  guard let before = NSWorkspace.shared.frontmostApplication?.processIdentifier,
        AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
        let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID),
        scope.f18Enabled(UserDefaults.standard.persistentDomain(forName: scope.suite)),
        let pulse = makePulse(),
        let after = NSWorkspace.shared.frontmostApplication?.processIdentifier
  else { return false }
  let id = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
  guard isEligible(source: id, target: target, before: before, after: after, scope: scope) else {
    return false
  }
  // Post downstream in this callback, before the next physical character.
  for event in pulse { event.tapPostEvent(proxy) }
  return true
}

private final class Session {
  let scope: Scope
  var key = RightCommand()

  init(_ scope: Scope) { self.scope = scope }

  func run() -> Int32 {
    guard AXIsProcessTrusted() else {
      fputs("Accessibility permission is required. Nothing was changed.\n", stderr)
      return 1
    }
    let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) {
      $0 | (CGEventMask(1) << $1.rawValue)
    }
    guard let tap = CGEvent.tapCreate(
      tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
      eventsOfInterest: mask, callback: { proxy, type, event, context in
        let original = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
          // Never override a user-initiated stop or resume from a partial stroke.
          CFRunLoopStop(CFRunLoopGetCurrent())
          return original
        }
        guard let context, event.getIntegerValueField(.eventSourceUserData) != marker,
              event.getIntegerValueField(.eventSourceUnixProcessID) == 0 else { return original }
        let session = Unmanaged<Session>.fromOpaque(context).takeUnretainedValue()
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        guard let flags = session.key.filter(type, code: code, flags: event.flags, repeated: repeated,
          post: {
            postToggle(proxy, target: event.getIntegerValueField(.eventTargetUnixProcessID),
                       scope: session.scope)
          })
        else { return nil }
        if flags != event.flags { event.flags = flags }
        return original
      }, userInfo: Unmanaged.passUnretained(self).toOpaque()
    ), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
      fputs("Could not create the keyboard event tap.\n", stderr)
      return 1
    }
    let loop = CFRunLoopGetCurrent()
    CFRunLoopAddSource(loop, source, .commonModes)
    defer {
      CFMachPortInvalidate(tap)
      CFRunLoopRemoveSource(loop, source, .commonModes)
    }
    let name = scope == .preview ? "Gureum Preview" : "Gureum"
    print("Right Command → F18 while using \(name). Press Control-C to stop.")
    withExtendedLifetime(self) { CFRunLoopRun() }
    fputs("Keyboard tap stopped. Release the keys before restarting.\n", stderr)
    return 1
  }
}

// Exercises the same filter without opening a tap, asking for permission,
// inspecting foreground applications or posting any events.
private func selfTest() -> Int32 {
  var count = 0
  var failures = 0
  func check(_ ok: Bool, _ label: String) {
    count += 1
    if !ok { print("FAIL \(label)"); failures += 1 }
  }
  var key = RightCommand()
  let r = Int64(kVK_RightCommand), l = Int64(kVK_Command), a = Int64(kVK_ANSI_A)
  let rightOnly: CGEventFlags = [right, .maskCommand]
  let leftOnly: CGEventFlags = [left, .maskCommand]
  let both = rightOnly.union(leftOnly)
  var pulses = 0
  func post() -> Bool { pulses += 1; return true }
  check(key.filter(.flagsChanged, code: l, flags: leftOnly, post: post) == leftOnly, "left")
  check(key.filter(.flagsChanged, code: r, flags: .maskCommand, post: post) == .maskCommand,
        "unknown side")
  check(key.filter(.flagsChanged, code: r, flags: rightOnly, post: { false }) == rightOnly,
        "post failed")
  check(key.filter(.keyDown, code: a, flags: rightOnly, post: post) == rightOnly, "fail open")
  check(key.filter(.flagsChanged, code: r, flags: [], post: post) == [], "unclaimed up")
  check(key.filter(.flagsChanged, code: r, flags: rightOnly, post: post) == nil, "claim")
  check(key.filter(.flagsChanged, code: r, flags: rightOnly, post: post) == nil, "duplicate")
  check(key.filter(.flagsChanged, code: r, flags: rightOnly, repeated: true, post: post) == nil,
        "repeat")
  check(key.filter(.keyDown, code: a, flags: rightOnly, post: post) == [], "no command on A")
  check(key.filter(.keyUp, code: a, flags: rightOnly, post: post) == [], "no command on A up")
  check(key.filter(.keyDown, code: a, flags: rightOnly.union(.maskShift), repeated: true,
                   post: post) == .maskShift, "shift and repeat")
  check(key.filter(.flagsChanged, code: l, flags: both, post: post) == leftOnly, "left down")
  check(key.filter(.keyDown, code: a, flags: both, post: post) == leftOnly, "left shortcut")
  check(key.filter(.flagsChanged, code: r, flags: leftOnly, post: post) == nil, "claimed up")
  check(key.filter(.keyUp, code: a, flags: leftOnly, post: post) == leftOnly, "left survives")
  check(pulses == 1, "exactly one pulse")
  check(key.filter(.flagsChanged, code: r, flags: rightOnly, post: post) == nil, "next press")
  check(key.filter(.keyDown, code: a, flags: [], post: post) == [], "missed release")
  check(key.filter(.flagsChanged, code: r, flags: rightOnly, post: post) == nil && pulses == 3,
        "recovery")
  let id = "org.youknowone.inputmethod.Gureum.han2"
  check(isEligible(source: id, target: 0, before: 12, after: 12), "session target")
  check(isEligible(source: id, target: 12, before: 12, after: 12), "known target")
  check(!isEligible(source: id, target: 30, before: 12, after: 12), "foreign target")
  check(!isEligible(source: id, target: 0, before: 12, after: 13), "focus changed")
  check(!isEligible(source: "com.apple.keylayout.ABC", target: 0, before: 12, after: 12), "ABC")
  let preview = "org.youknowone.inputmethod.Gureum.preview."
  check(!Scope.preview.includes(id), "preview ignores normal input method")
  check(!Scope.normal.includes(preview + "han2"), "normal mode ignores preview input method")
  check(Scope.preview.includes(preview + "han2"), "preview Korean")
  check(Scope.preview.includes(preview + "qwerty"), "preview Roman")
  check(!Scope.preview.includes(preview + "han2classic"), "unknown preview mode")
  check(!Scope.preview.f18Enabled(nil), "absent preferences pass through")
  check(!Scope.preview.f18Enabled(["RightToggleKey": 0]), "disabled preference")
  check(Scope.preview.f18Enabled(["RightToggleKey": -18]), "dedicated F18")
  guard let pair = makePulse(), pair.count == 2 else { print("FAIL create F18"); return 1 }
  check(pair[0].type == .keyDown && pair[1].type == .keyUp, "F18 down then up")
  check(pair.allSatisfy {
    $0.getIntegerValueField(.keyboardEventKeycode) == kVK_F18 && $0.flags.isEmpty &&
      $0.getIntegerValueField(.eventSourceUserData) == marker &&
      $0.getIntegerValueField(.keyboardEventAutorepeat) == 0
  }, "F18 fields")
  print("Right Command adapter: \(count - failures)/\(count) passed")
  return failures == 0 ? 0 : 1
}

switch Array(CommandLine.arguments.dropFirst()) {
case ["--self-test"]: exit(selfTest())
case ["--run"]: exit(Session(.normal).run())
case ["--run-preview"]: exit(Session(.preview).run())
default:
  print("Usage: GureumRightKey --self-test | --run-preview | --run")
  print("Select the dedicated F18 option first. Use --run-preview for Gureum Preview only.")
  exit(CommandLine.arguments.count == 1 ? 0 : 2)
}
