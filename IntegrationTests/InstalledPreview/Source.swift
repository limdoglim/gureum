import AppKit
import Carbon

// This executable runs in the ephemeral job only. The two published versions
// have the same identifiers, so never register them in the same user session.
@main
struct Source {
  static let id = "org.youknowone.inputmethod.Gureum.preview"
  static let suite = "org.youknowone.Gureum.preview"
  static let sources = [id, id + ".qwerty", id + ".han2"]

  static func find(_ name: String) -> TISInputSource? {
    TISInputSource.sources(
      withProperties: [kTISPropertyInputSourceID as String: name] as NSDictionary,
      includeAllInstalled: true)?.first
  }

  static func wait(_ seconds: Double) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
  }

  @MainActor static func main() throws {
    guard ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
      CommandLine.arguments.count == 3 else { exit(2) }
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.prohibited)
    app.finishLaunching()
    let previous = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent("original")
    switch CommandLine.arguments[1] {
    case "save":
      guard sources.allSatisfy({ find($0) == nil }),
        let original = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue().identifier,
        !original.isEmpty, UserDefaults.standard.persistentDomain(forName: suite) == nil
      else { print("requires a fresh user session"); exit(2) }
      try original.write(to: previous, atomically: true, encoding: .utf8)
      let prefs = UserDefaults(suiteName: suite)!
      prefs.set(["org.gureum.integration.SessionChat": "newKorean"], forKey: "WindowModeRules")
      _ = prefs.synchronize()
    case "install":
      let path = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Input Methods/GureumPreview.app", isDirectory: true)
      print("register", TISRegisterInputSource(path as CFURL))
      for name in sources {
        for _ in 0..<20 {
          if find(name) != nil { break }
          wait(0.1)
        }
        guard let src = find(name) else { print("unavailable", name); continue }
        if !src.enabled { print("enable", name, TISEnableInputSource(src)) }
        wait(0.25)
        print("enabled", name, find(name)?.enabled == true)
      }
      guard sources.dropFirst().allSatisfy({ find($0)?.enabled == true }) else {
        print("registration incomplete")
        exit(3)
      }
    case "restore":
      let original = try String(contentsOf: previous, encoding: .utf8)
      if let src = find(original) { print("restore", TISSelectInputSource(src)) }
      wait(0.2)
      for name in sources.reversed() {
        if let src = find(name), src.enabled { print("disable", name, TISDisableInputSource(src)) }
      }
      UserDefaults.standard.removePersistentDomain(forName: suite)
    default: exit(2)
    }
  }
}
