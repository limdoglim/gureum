// Keyboard-path test for disposable hosted CI only. No arbitrary text or
// user-supplied key codes. Only the two signed test apps in this job directory
// can request the four fixed test sequences while their exact window is front.
import AppKit
import Carbon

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
    let root = URL(fileURLWithPath: args[0]).resolvingSymlinksInPath().deletingLastPathComponent()
    let bundle = root.appendingPathComponent(args[1] + ".app").path
    guard root.path.hasPrefix("/private/tmp/gureum-installed.") else { exit(11) }
    func verify() {
      guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == pid,
        front.bundleIdentifier == "org.gureum.integration." + args[1],
        front.bundleURL?.resolvingSymlinksInPath().path == bundle,
        FrontWindow.number(for: pid) == number, !IsSecureEventInputEnabled()
      else { print("test window no longer active"); exit(12) }
    }
    func key(_ code: CGKeyCode, down: Bool, shift: Bool = false) {
      guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
      else { exit(13) }
      event.flags = shift ? .maskShift : []
      verify()
      event.post(tap: .cghidEventTap)
      RunLoop.main.run(until: Date().addingTimeInterval(0.04))
    }
    func stroke(_ code: CGKeyCode, shift: Bool = false) {
      key(code, down: true, shift: shift)
      key(code, down: false, shift: shift)
    }
    switch args[4] {
    case "toggle":
      key(56, down: true, shift: true)
      stroke(49, shift: true)
      key(56, down: false)
    case "first": stroke(5)
    case "finish": stroke(40); stroke(1)
    case "commit": stroke(49)
    default: exit(14)
    }
  }
}
