// Run only on a disposable hosted Mac. No key events, preference writes or
// permission prompts. Only the four exact navigation buttons can be pressed.
import AppKit
import ApplicationServices

@main
@MainActor
enum SettingsCheck {
  private static let id = "org.youknowone.Gureum.preview.settings"
  private static let url = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(
      "Library/Input Methods/GureumPreview.app/Contents/Helpers/GureumSettings.app")
  private static let pages = [
    ("설정 도우미", "구름 시작하기"),
    ("한영 전환", "재생 아이콘을 눌러 동작을 살펴보세요."),
    ("창과 앱", "앱별 규칙"),
    ("입력 테스트", "기능을 직접 사용해 보고, 전환된 자판과 입력 결과를 함께 확인하세요."),
  ]

  struct Failure: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
  }

  private static func matches(_ app: NSRunningApplication) -> Bool {
    !app.isTerminated && app.processIdentifier > 1 && app.bundleIdentifier == id
      && app.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
      && app.executableURL?.resolvingSymlinksInPath().path
        == url.appendingPathComponent("Contents/MacOS/GureumSettings").resolvingSymlinksInPath()
        .path
  }

  private static func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  private static func belongs(_ element: AXUIElement, to app: NSRunningApplication) -> Bool {
    var pid: pid_t = 0
    return AXUIElementGetPid(element, &pid) == .success && pid == app.processIdentifier
  }

  private static func labels(_ element: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap {
      read(element, $0) as? String
    }
  }

  private static func left(_ element: AXUIElement) -> CGFloat? {
    guard let raw = read(element, kAXPositionAttribute), CFGetTypeID(raw) == AXValueGetTypeID()
    else { return nil }
    var point = CGPoint.zero
    guard AXValueGetValue(raw as! AXValue, .cgPoint, &point) else { return nil }
    return point.x
  }

  private static func sidebar(_ button: AXUIElement, window: AXUIElement, title: String) -> Bool {
    guard pages.contains(where: { $0.0 == title }),
      read(button, kAXRoleAttribute) as? String == kAXButtonRole,
      labels(button).contains(title), read(button, kAXEnabledAttribute) as? Bool == true
    else { return false }
    if read(button, kAXIdentifierAttribute) as? String == "gureum.sidebar." + title { return true }
    // Some SwiftUI versions omit identifiers. Reject same-named actions in the content pane.
    guard let x = left(button), let origin = left(window) else { return false }
    return x >= origin && x < origin + 185
  }

  private static func window(_ app: NSRunningApplication, _ ax: AXUIElement) -> AXUIElement? {
    guard matches(app),
      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
      let all = read(ax, kAXWindowsAttribute) as? [AXUIElement], all.count == 1,
      let win = all.first, belongs(win, to: app),
      let focused = read(ax, kAXFocusedWindowAttribute), CFEqual(win, focused),
      read(win, kAXTitleAttribute) as? String == "구름 미리보기",
      (read(win, "AXSheets") as? [AXUIElement] ?? []).isEmpty
    else { return nil }
    return win
  }

  // Mount a page by its unique body text, never by a heading also present in the sidebar.
  private static func check(
    _ app: NSRunningApplication, _ ax: AXUIElement, page: (String, String), next: String?
  ) async throws {
    let deadline = Date().addingTimeInterval(12)
    var status = "waiting for the focused 구름 미리보기 window"
    while Date() < deadline {
      guard matches(app) else { throw Failure("settings process exited or changed") }
      if let win = window(app, ax) {
        var queue = [win]
        var buttons: [String: [AXUIElement]] = [:]
        var mounted = false
        var i = 0
        while i < queue.count && i < 350 {
          let item = queue[i]
          i += 1
          guard belongs(item, to: app) else { continue }
          let role = read(item, kAXRoleAttribute) as? String
          if role == kAXStaticTextRole {
            if labels(item).contains(where: { $0.contains(page.1) }) { mounted = true }
          } else if role == kAXButtonRole {
            for (title, _) in pages where sidebar(item, window: win, title: title) {
              buttons[title, default: []].append(item)
            }
          }
          if let children = read(item, kAXChildrenAttribute) as? [AXUIElement] {
            queue.append(contentsOf: children)
          }
        }
        let missing = pages.map { $0.0 }.filter { buttons[$0]?.count != 1 }
        status =
          "expected exactly one sidebar button for \(missing), expected body '\(page.1)' found=\(mounted)"
        if mounted && missing.isEmpty {
          print("settings-page PASS", page.0)
          guard let next else { return }
          guard let button = buttons[next]?.first, belongs(button, to: app),
            sidebar(button, window: win, title: next),
            let focused = window(app, ax), CFEqual(win, focused),
            AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
          else { throw Failure("could not navigate to " + next) }
          return
        }
      }
      try await Task.sleep(nanoseconds: 150_000_000)
    }
    throw Failure(page.0 + " " + status)
  }

  private static func run() async throws {
    let env = ProcessInfo.processInfo.environment
    guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
      env["GITHUB_REPOSITORY"] == "limdoglim/gureum",
      let version = env["VERSION"],
      ["3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21"].contains(version)
    else { throw Failure("requires a disposable hosted Mac with a supported settings bundle") }
    guard AXIsProcessTrusted() else {
      throw Failure("AX access unavailable, no permission requested")
    }
    guard let bundle = Bundle(url: url), bundle.bundleIdentifier == id,
      bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "113.3.\(version)",
      NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    else { throw Failure("expected a fresh installed settings app") }
    let config = NSWorkspace.OpenConfiguration()
    config.arguments = ["keys"]
    config.activates = true
    config.addsToRecentItems = false
    config.createsNewApplicationInstance = true
    config.allowsRunningApplicationSubstitution = false
    let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    guard matches(app) else { throw Failure("unexpected launched application") }
    var failure: Error?
    do {
      let ax = AXUIElementCreateApplication(app.processIdentifier)
      AXUIElementSetMessagingTimeout(ax, 0.6)
      try await check(app, ax, page: pages[1], next: pages[0].0)
      for (index, page) in pages.enumerated() {
        let next = index + 1 < pages.count ? pages[index + 1].0 : nil
        try await check(app, ax, page: page, next: next)
      }
    } catch { failure = error }
    if matches(app) {
      _ = app.terminate()
      for _ in 0..<40 {
        if app.isTerminated { break }
        try await Task.sleep(nanoseconds: 100_000_000)
      }
    }
    guard app.isTerminated else { throw Failure("settings app did not close") }
    if let failure { throw failure }
    print("settings-navigation PASS 4/4")
  }

  static func main() async {
    do { try await run() } catch {
      print(
        "settings-navigation FAILED",
        (error as? Failure)?.reason ?? "settings launch or wait failed")
      exit(1)
    }
  }
}
