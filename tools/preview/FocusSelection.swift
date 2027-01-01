import AppKit
import Carbon

// One request, then exit. Calling TISSelectInputSource from inside the
// input-method server can leave AppKit waiting for the same server to reply.
// No NSApplication, persistent service, keyboard tap or external IPC endpoint.
@main
enum FocusSelection {
  static let base = "org.youknowone.inputmethod.Gureum.preview"
  static let en = base + ".qwerty"
  static let ko = base + ".han2"

  struct Request {
    let owner: pid_t
    let window: CGWindowID
    let previous: String
    let start: TimeInterval
    let input: UInt32
    let flags: UInt32
    let clicks: UInt32

    init?(_ args: [String]) {
      guard args.count == 7, let pid = pid_t(args[0]), pid > 0,
        let id = CGWindowID(args[1]), id > 0, ["en", "ko"].contains(args[2]),
        let time = TimeInterval(args[3]), time.isFinite, time >= 0,
        let keys = UInt32(args[4]), let modifiers = UInt32(args[5]),
        let mouse = UInt32(args[6])
      else { return nil }
      owner = pid
      window = id
      previous = args[2] == "en" ? en : ko
      start = time
      input = keys
      flags = modifiers
      clicks = mouse
    }

    func valid(now: TimeInterval, keys: UInt32, modifiers: UInt32, mouse: UInt32) -> Bool {
      (0..<0.18).contains(now - start) && input == keys && flags == modifiers && clicks == mouse
    }

    func apply() -> Bool {
      let parent = getppid()
      guard parent > 1, !IsSecureEventInputEnabled(),
        NSRunningApplication(processIdentifier: parent)?.bundleIdentifier
          == "org.youknowone.inputmethod.Gureum.preview",
        let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == owner,
        let bundle = app.bundleIdentifier, bundle != "com.p5sys.jump.mac.viewer"
      else { return false }
      let target = previous == en ? ko : en
      let query = [kTISPropertyInputSourceID as String: target] as NSDictionary
      guard
        let source = TISInputSource.sources(withProperties: query, includeAllInstalled: false)?
          .first(where: { $0.enabled && $0.identifier == target }),
        let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
        current.identifier == previous,
        current.property(forKey: kTISPropertyInputModeID as String) as? String == previous,
        FrontWindow.current(for: bundle) == FrontWindow(bundle: bundle, pid: owner, id: window),
        getppid() == parent, !IsSecureEventInputEnabled(),
        valid(
          now: ProcessInfo.processInfo.systemUptime,
          keys: CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown),
          modifiers: CGEventSource.counterForEventType(
            .combinedSessionState, eventType: .flagsChanged),
          mouse: CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
        )
      else { return false }
      return TISSelectInputSource(source) == noErr
    }
  }

  static func main() {
    let args = Array(CommandLine.arguments.dropFirst())
    if args == ["--self-test"] {
      let valid = ["42", "15", "ko", "10", "3", "2", "1"]
      let request = Request(valid)!
      precondition(request.previous == ko)
      for (i, value) in ["0", "0", "abc", "nan", "-1", "a", ""].enumerated() {
        var bad = valid
        bad[i] = value
        precondition(Request(bad) == nil)
      }
      for t in [9.99, 10.0, 10.15, 10.20] {
        for k: UInt32 in [3, 4] {
          for f: UInt32 in [2, 3] {
            for m: UInt32 in [1, 2] {
              precondition(
                request.valid(now: t, keys: k, modifiers: f, mouse: m)
                  == (t >= 10 && t < 10.18 && k == 3 && f == 2 && m == 1))
            }
          }
        }
      }
      print("Focus selection request, expiry, key, flag and mouse guards OK")
      return
    }
    guard let request = Request(args), request.apply() else { exit(1) }
    // Allow the client to finish the asynchronous TSM handoff before
    // tearing down the requesting process. Never issue a second selection.
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12))
  }
}
