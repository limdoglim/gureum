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

  static func find(_ name: String) -> TISInputSource? {
    TISInputSource.sources(
      withProperties: [kTISPropertyInputSourceID as String: name] as NSDictionary,
      includeAllInstalled: true)?.first
  }

  static func wait(_ seconds: Double) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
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
    let system = AXUIElementCreateSystemWide()
    let focus = value(system, kAXFocusedUIElementAttribute)
    var focusPID: pid_t = 0
    if let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() {
      _ = AXUIElementGetPid(focus as! AXUIElement, &focusPID)
    }
    let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let pids = Set(visible.compactMap { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value })
    if trace { print("frontmost", active ?? "none", "AX focus", NSRunningApplication(processIdentifier: focusPID)?.bundleIdentifier ?? "none") }
    let settings = "com.apple.systempreferences"
    for app in ws.runningApplications {
      guard let name = app.bundleIdentifier, name.hasPrefix("com.apple."),
        let path = app.bundleURL?.resolvingSymlinksInPath().path,
        app.processIdentifier == focusPID || pids.contains(app.processIdentifier) || name == settings || name == active || ["notification", "keyboard", "input", "uiagent"]
          .contains(where: { name.lowercased().contains($0) }) else { continue }
      let isSettings = name == settings || name.lowercased().contains("keyboard")
      guard path.hasPrefix("/System/") || (isSettings && path == "/Applications/System Settings.app") else {
        if trace && isSettings { print("unexpected settings location", path) }
        continue
      }
      let appUI = AXUIElementCreateApplication(app.processIdentifier)
      AXUIElementSetMessagingTimeout(appUI, 1.0)
      var windows = value(appUI, kAXWindowsAttribute) as? [AXUIElement] ?? []
      if let focus = value(appUI, kAXFocusedWindowAttribute), CFGetTypeID(focus) == AXUIElementGetTypeID() {
        if !windows.contains(where: { CFEqual($0, focus) }) { windows.append(focus as! AXUIElement) }
      }
      if app.processIdentifier == focusPID, let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() {
        for key in [kAXWindowAttribute, kAXTopLevelUIElementAttribute] {
          if let win = value(focus as! AXUIElement, key), CFGetTypeID(win) == AXUIElementGetTypeID(),
            !windows.contains(where: { CFEqual($0, win) }) { windows.append(win as! AXUIElement) }
        }
      }
      if trace && (isSettings || name == active || pids.contains(app.processIdentifier)) {
        var v: CFTypeRef?
        let rc = AXUIElementCopyAttributeValue(appUI, kAXWindowsAttribute as CFString, &v)
        print("UI windows", name, windows.count, rc.rawValue)
      }
      if windows.isEmpty && (isSettings || name == active) {
        windows = (value(appUI, kAXChildrenAttribute) as? [AXUIElement] ?? []).filter {
          (value($0, kAXRoleAttribute) as? String) != "AXMenuBar"
        }
      }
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
        let text = labels.joined(separator: " ").lowercased()
        let preview = text.contains("gureum preview") || text.contains("gureumpreview") || text.contains("구름 미리보기")
        let input = text.contains("input") || text.contains("입력") || text.contains("keyboard")
        if (trace && (isSettings || name == active)) || preview {
          print("test panel", name, index, preview, input, buttons.map { $0.0 }.filter { !$0.isEmpty }.prefix(24))
          if isSettings || preview {
            let hits = labels.filter { word in
              ["gureum", "input", "keyboard", "구름", "enable"].contains { word.lowercased().contains($0) }
            }
            print("settings labels", hits.prefix(10))
          }
        }
        let enable = buttons.filter { ["Enable", "Enable Input Method", "활성화"].contains($0.0) }
        guard preview, input, enable.count == 1, buttons.count <= 10 else { continue }
        let status = AXUIElementPerformAction(enable[0].1, kAXPressAction as CFString)
        print("preview enable button", status.rawValue)
        return status == .success
      }
    }
    return false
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
        if name == id {
          let open = Process()
          open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
          open.arguments = ["x-apple.systempreferences:com.apple.Keyboard-Settings.extension"]
          try open.run()
          open.waitUntilExit()
          wait(5)
          _ = enableInPanel(trace: true)
        }
        if !src.enabled { print("enable", name, TISEnableInputSource(src)) }
        if name == id {
          for trial in 0..<6 {
            wait(1.5)
            if find(name)?.enabled == true { break }
            if enableInPanel(trace: trial == 1 || trial == 5) { wait(1); break }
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
    case "check":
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
      UserDefaults.standard.removePersistentDomain(forName: suite)
    default: exit(2)
    }
  }
}
