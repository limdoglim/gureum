// Keyboard-path test for disposable hosted CI only. No arbitrary text or
// user-supplied key codes. Only the two signed test apps in this job directory
// can request the fixed test sequences while their exact window is front.
import AppKit
import Carbon
import Darwin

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
      let source = CGEventSource(stateID: .privateState) else { exit(10) }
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
    let rapid = ["previous-first", "f19-first"].contains(args[4])
    @discardableResult
    func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags = []) -> UInt64 {
      guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
      else { exit(13) }
      event.flags = flags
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
    case "previous", "previous-first", "f19", "f19-first":
      let pressed: UInt64
      if args[4].hasPrefix("previous") {
        // Stock macOS binding for the user's old "previous input source" action.
        key(CGKeyCode(kVK_Control), down: true, flags: .maskControl)
        pressed = key(CGKeyCode(kVK_Space), down: true, flags: .maskControl)
        key(CGKeyCode(kVK_Space), down: false, flags: .maskControl)
        key(CGKeyCode(kVK_Control), down: false)
      } else {
        // Caps Lock -> F19, without installing Karabiner in CI.
        pressed = key(CGKeyCode(kVK_F19), down: true)
        key(CGKeyCode(kVK_F19), down: false)
      }
      if rapid {
        // No round trip to the driver between switching and sending "g".
        let first = key(CGKeyCode(kVK_ANSI_G), down: true)
        key(CGKeyCode(kVK_ANSI_G), down: false)
        print("abc-gap-us", args[4], (first - pressed) / 1000)
      }
    case "first": stroke(5)
    case "finish": stroke(40); stroke(1)
    case "commit": stroke(49)
    default: exit(14)
    }
  }
}
