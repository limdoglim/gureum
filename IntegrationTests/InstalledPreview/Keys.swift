// Keyboard-path test for disposable hosted CI only. No arbitrary text or
// user-supplied key codes. Only the two signed test apps in this job directory
// can request the fixed test sequences while their exact window is front.
import AppKit
import Carbon
import Darwin
import IOKit.hidsystem

@main
struct Keys {
  @MainActor static func main() {
    let env = ProcessInfo.processInfo.environment
    let args = CommandLine.arguments
    guard args.count == 5, env["GITHUB_ACTIONS"] == "true",
      env["RUNNER_ENVIRONMENT"] == "github-hosted", env["GITHUB_REPOSITORY"] == "limdoglim/gureum",
      ["SessionEditor", "SessionChat"].contains(args[1]),
      let pid = pid_t(args[2]), let number = CGWindowID(args[3]),
      CGPreflightPostEventAccess(), !IsSecureEventInputEnabled(),
      let source = CGEventSource(stateID: .hidSystemState) else { exit(10) }
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.prohibited)
    app.finishLaunching()
    func canonical(_ path: String) -> String {
      guard let result = realpath(path, nil) else { exit(11) }
      defer { free(result) }
      return String(cString: result)
    }
    let root = (canonical(args[0]) as NSString).deletingLastPathComponent
    let parent = (root as NSString).deletingLastPathComponent
    guard parent == canonical("/tmp"), (root as NSString).lastPathComponent.hasPrefix("gureum-installed.")
    else { print("invalid temporary test root"); exit(11) }
    let bundle = root + "/" + args[1] + ".app"
    func verify() {
      guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == pid,
        front.bundleIdentifier == "org.gureum.integration." + args[1],
        let url = front.bundleURL, canonical(url.path) == bundle,
        FrontWindow.number(for: pid) == number, !IsSecureEventInputEnabled()
      else { print("test window no longer active"); exit(12) }
    }
    let rapid = ["f19-first", "f19-switch-first", "f19-pair-first"].contains(args[4])
    @discardableResult
    func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags = []) -> UInt64 {
      guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
      else { exit(13) }
      event.flags = flags
      // TrialWindow only samples TIS for this tagged synthetic event.
      if down && code == kVK_ANSI_G { event.setIntegerValueField(.eventSourceUserData, value: 0x47524D47) }
      verify()
      let stamp = DispatchTime.now().uptimeNanoseconds
      event.post(tap: .cghidEventTap)
      RunLoop.main.run(until: Date().addingTimeInterval(rapid ? 0.008 : 0.04))
      return stamp
    }
    func stroke(_ code: CGKeyCode, flags: CGEventFlags = []) {
      key(code, down: true, flags: flags)
      key(code, down: false, flags: flags)
    }
    switch args[4] {
    case "toggle":
      key(56, down: true, flags: .maskShift)
      stroke(49, flags: .maskShift)
      key(56, down: false)
    case "system-previous":
      // Secondary probe only. The runner may not bind Ctrl+Space at all.
      let control = CGEventFlags.maskControl.union(
        CGEventFlags(rawValue: UInt64(NX_DEVICELCTLKEYMASK)))
      key(CGKeyCode(kVK_Control), down: true, flags: control)
      stroke(CGKeyCode(kVK_Space), flags: control)
      key(CGKeyCode(kVK_Control), down: false)
    case "f19", "f19-first", "f19-switch-first", "f19-pair-first":
      // Same Caps Lock -> F19 output in both versions. No Karabiner in CI.
      let previous = args[4] == "f19-pair-first"
        ? key(CGKeyCode(kVK_F19), down: true, flags: .maskSecondaryFn) : nil
      if previous != nil { key(CGKeyCode(kVK_F19), down: false, flags: .maskSecondaryFn) }
      let pressed = key(CGKeyCode(kVK_F19), down: true, flags: .maskSecondaryFn)
      key(CGKeyCode(kVK_F19), down: false, flags: .maskSecondaryFn)
      if rapid {
        // No round trip to the driver between switching and sending "g".
        let first = key(CGKeyCode(kVK_ANSI_G), down: true)
        key(CGKeyCode(kVK_ANSI_G), down: false)
        if let previous { print("inter-f19-us", (pressed - previous) / 1000) }
        print("f19-first-gap-us", args[4], (first - pressed) / 1000)
      }
    case "first": stroke(CGKeyCode(kVK_ANSI_G))
    case "finish": stroke(40); stroke(1)
    case "commit": stroke(49)
    default: exit(14)
    }
  }
}
