import AppKit
import Carbon
import ApplicationServices

// This executable runs in the ephemeral job only. The two published versions
// have the same identifiers, so never register them in the same user session.
@main
struct Source {
  static let id = "org.youknowone.inputmethod.Gureum.preview"
  static let suite = "org.youknowone.Gureum.preview"
  static let sources = [id, id + ".qwerty", id + ".han2"]
  static let abc = "com.apple.keylayout.ABC"

  static func find(_ name: String) -> TISInputSource? {
    TISInputSource.sources(
      withProperties: [kTISPropertyInputSourceID as String: name] as NSDictionary,
      includeAllInstalled: true)?.first
  }

  static func wait(_ seconds: Double) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
  }

  static func describeShortcuts() {
    // Read only. An absent preference is not proof that the default is active.
    let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys")
    let saved = domain?["AppleSymbolicHotKeys"] as? [String: Any]
    if let previous = saved?["60"] as? [String: Any],
      let policy = previous["enabled"] as? NSNumber,
      let value = previous["value"] as? [String: Any], let params = value["parameters"] as? [Int],
      params.count == 3 {
      print("system-previous binding enabled/key/modifiers", policy.boolValue, params[1], params[2])
    } else {
      print("system-previous binding not explicitly available")
    }
    var array: Unmanaged<CFArray>?
    if CopySymbolicHotKeys(&array) == noErr,
      let keys = array?.takeRetainedValue() as? [[String: Any]] {
      for (code, flags) in [(kVK_Space, controlKey), (kVK_F19, 0)] {
        let active = keys.contains { item in
          (item["kHISymbolicHotKeyCode"] as? Int) == code
            && (item["kHISymbolicHotKeyModifiers"] as? Int) == flags
            && (item["kHISymbolicHotKeyEnabled"] as? Bool) == true
        }
        print("symbolic shortcut code/carbon-modifiers/enabled", code, flags, active)
      }
    }
  }

  // Only the signed Apple UI for this specific preview in a fresh hosted test
  // account. Do not change permissions, use keystrokes, or press generic buttons.
  static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success
    else { return nil }
    return raw
  }

  @MainActor static func enableInPanel(trace: Bool) -> Bool {
    guard AXIsProcessTrusted() else { print("no UI access"); return false }
    let ws = NSWorkspace.shared
    let active = ws.frontmostApplication?.bundleIdentifier
    let settings = "com.apple.systempreferences"
    let keyboard = "com.apple.Keyboard-Settings.extension"
    guard active == settings || active == keyboard else { return false }
    let focus = value(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute)
    var focusPID: pid_t = 0
    if let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() {
      _ = AXUIElementGetPid(focus as! AXUIElement, &focusPID)
    }
    for app in ws.runningApplications {
      guard let name = app.bundleIdentifier, name == settings || name == keyboard,
        app.bundleURL?.resolvingSymlinksInPath().path.hasPrefix("/System/") == true
      else { continue }
      let appUI = AXUIElementCreateApplication(app.processIdentifier)
      AXUIElementSetMessagingTimeout(appUI, 1.0)
      var windows = value(appUI, kAXWindowsAttribute) as? [AXUIElement] ?? []
      if let win = value(appUI, kAXFocusedWindowAttribute), CFGetTypeID(win) == AXUIElementGetTypeID() {
        windows.append(win as! AXUIElement)
      }
      if app.processIdentifier == focusPID, let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() {
        for key in [kAXWindowAttribute, kAXTopLevelUIElementAttribute] {
          if let win = value(focus as! AXUIElement, key), CFGetTypeID(win) == AXUIElementGetTypeID() {
            windows.append(win as! AXUIElement)
          }
        }
      }
      if windows.isEmpty {
        windows = (value(appUI, kAXChildrenAttribute) as? [AXUIElement] ?? []).filter {
          (value($0, kAXRoleAttribute) as? String) != "AXMenuBar"
        }
      }
      if trace { print("Settings windows", name, windows.count) }
      var panels = [AXUIElement]()
      for win in windows {
        panels.append(contentsOf: value(win, "AXSheets") as? [AXUIElement] ?? [])
        panels.append(contentsOf: (value(win, kAXChildrenAttribute) as? [AXUIElement] ?? []).filter {
          (value($0, kAXRoleAttribute) as? String) == "AXSheet"
        })
      }
      if panels.isEmpty { panels = windows }
      for win in panels {
        var entries = [win]
        var labels = [String]()
        var buttons = [(String, AXUIElement)]()
        var index = 0
        while index < entries.count && index < 400 {
          let ui = entries[index]
          index += 1
          let role = value(ui, kAXRoleAttribute) as? String ?? ""
          let title = value(ui, kAXTitleAttribute) as? String ?? ""
          let desc = value(ui, kAXDescriptionAttribute) as? String ?? ""
          if role == kAXButtonRole { buttons.append((title.isEmpty ? desc : title, ui)) }
          if role == kAXStaticTextRole || role == kAXWindowRole || role == "AXSheet" || role == "AXGroup" {
            labels += [title, desc, value(ui, kAXValueAttribute) as? String ?? ""]
          }
          if let children = value(ui, kAXChildrenAttribute) as? [AXUIElement] {
            entries.append(contentsOf: children)
          }
        }
        // Match the exact request and both button titles seen in the clean VM.
        // A different requester, target, authorization type or localization stops the test.
        let prompt = "Allow “source” to enable “Gureum Preview”?"
        let warning = "The developer of the input source will be able to access anything you type with this input source."
        guard labels.contains(prompt), labels.contains(where: { $0.hasPrefix(warning) }),
          buttons.count == 2, buttons.contains(where: { $0.0 == "Don’t Allow" }),
          let allow = buttons.first(where: { $0.0 == "Allow" }) else {
          if trace { print("No matching preview prompt in", name, "controls", buttons.count) }
          continue
        }
        let status = AXUIElementPerformAction(allow.1, kAXPressAction as CFString)
        print("preview enable button", status.rawValue)
        return status == .success
      }
    }
    return false
  }

  @MainActor static func main() throws {
    let env = ProcessInfo.processInfo.environment
    guard env["RUNNER_ENVIRONMENT"] == "github-hosted", env["GITHUB_ACTIONS"] == "true",
      env["GITHUB_REPOSITORY"] == "limdoglim/gureum",
      let version = env["VERSION"],
      ["1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21"].contains(version),
      CommandLine.arguments.count == 3 else { exit(2) }
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.prohibited)
    app.finishLaunching()
    let folder = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath()
    guard folder.lastPathComponent.hasPrefix("gureum-installed."),
      folder.deletingLastPathComponent().path == URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath().path
    else { exit(2) }
    let previous = folder.appendingPathComponent("original")
    let temporaryABC = folder.appendingPathComponent("enabled-abc")
    switch CommandLine.arguments[1] {
    case "save":
      guard sources.allSatisfy({ find($0) == nil }),
        let original = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue().identifier,
        !original.isEmpty, UserDefaults.standard.persistentDomain(forName: suite) == nil
      else { print("requires a fresh user session"); exit(2) }
      try original.write(to: previous, atomically: true, encoding: .utf8)
      let prefs = UserDefaults(suiteName: suite)!
      prefs.set(["org.gureum.integration.SessionChat": "newKorean"], forKey: "WindowModeRules")
      if ["3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21"].contains(version) {
        prefs.set(true, forKey: "PreviewCapsF19")
      }
      guard prefs.synchronize() else { exit(2) }
    case "install":
      if version != "1" {
        // A US runner can start with U.S. rather than ABC. Never substitute it.
        guard let source = find(abc) else { print("ABC unavailable"); exit(3) }
        if !source.enabled {
          try Data().write(to: temporaryABC, options: .withoutOverwriting)
          print("enable ABC", TISEnableInputSource(source))
          wait(0.6)
        }
        guard find(abc)?.enabled == true else { print("ABC not enabled"); exit(3) }
      }
      let path = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Input Methods/GureumPreview.app", isDirectory: true)
      print("register", TISRegisterInputSource(path as CFURL))
      for name in sources {
        for _ in 0..<20 {
          if find(name) != nil { break }
          wait(0.1)
        }
        guard let src = find(name) else { print("unavailable", name); continue }
        if name == id {
          let open = Process()
          open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
          open.arguments = ["x-apple.systempreferences:com.apple.Keyboard-Settings.extension"]
          try open.run()
          open.waitUntilExit()
          wait(7)
          _ = enableInPanel(trace: true)
        }
        if !src.enabled { print("enable", name, TISEnableInputSource(src)) }
        if name == id {
          for trial in 0..<9 {
            wait(1.5)
            if find(name)?.enabled == true { break }
            if enableInPanel(trace: trial == 1 || trial == 5 || trial == 8) { wait(2); break }
            if trial == 4, let parent = find(name), !parent.enabled {
              print("retry enable after Settings startup", TISEnableInputSource(parent))
            }
          }
        }
        wait(0.3)
        print("enabled", name, find(name)?.enabled == true)
      }
      wait(1)
      guard sources.dropFirst().allSatisfy({ name in
        TISInputSource.sources(withProperties: [kTISPropertyInputSourceID as String: name] as NSDictionary,
          includeAllInstalled: false)?.first?.enabled == true
      }) else {
        print("registration incomplete")
        exit(3)
      }
    case "observe-rules":
      // Observe the disposable session without changing document restoration.
      let hit = UserDefaults.standard.persistentDomain(forName: "com.apple.HIToolbox")
      let props = hit?["AppleGlobalTextInputProperties"] as? [String: Any]
      let perDocument = props?["TextInputGlobalPropertyPerContextInput"] as? NSNumber
      print("document restoration", perDocument.map { String($0.boolValue) } ?? "unspecified")
      let prefs = UserDefaults.standard.persistentDomain(forName: suite)
      guard let rules = prefs?["WindowModeRules"] as? [String: String],
        rules == ["org.gureum.integration.SessionChat": "newKorean"]
      else { print("unexpected window rules in the test account"); exit(3) }
    case "check":
      if version != "1" { describeShortcuts() }
      guard sources.dropFirst().allSatisfy({ name in
        TISInputSource.sources(withProperties: [kTISPropertyInputSourceID as String: name] as NSDictionary,
          includeAllInstalled: false)?.first?.enabled == true
      }) else {
        print("registration pending in a new process")
        _ = enableInPanel(trace: true)
        wait(2)
        guard find(id)?.enabled == true else { exit(3) }
        return
      }
    case "select":
      if let source = find(id + ".qwerty") {
        print("select English", TISSelectInputSource(source))
        wait(1.2)
      }
    case "restore":
      let original = try String(contentsOf: previous, encoding: .utf8)
      if let src = find(original) { print("restore", TISSelectInputSource(src)) }
      wait(0.2)
      for name in sources.reversed() {
        if let src = find(name), src.enabled { print("disable", name, TISDisableInputSource(src)) }
      }
      if FileManager.default.fileExists(atPath: temporaryABC.path),
        let source = find(abc), source.enabled {
        print("disable test ABC", TISDisableInputSource(source))
      }
      UserDefaults.standard.removePersistentDomain(forName: suite)
    default: exit(2)
    }
  }
}
