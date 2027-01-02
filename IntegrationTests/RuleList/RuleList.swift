import AppKit
import SwiftUI

// This target has no installer, input engine, permissions or production suite.
enum Setup { static func openKeyboard() {} }

private final class FixtureStore: UserDefaults {
  let file: URL
  var domain: [String: Any] = [:]
  var writes = 0
  var syncResults = [Bool]()

  init(_ file: URL) {
    self.file = file
    if let bytes = try? Data(contentsOf: file) {
      domain =
        try! PropertyListSerialization.propertyList(from: bytes, format: nil) as! [String: Any]
    }
    super.init(suiteName: "org.gureum.qa." + UUID().uuidString)!
  }

  override func persistentDomain(forName domainName: String) -> [String: Any]? { domain }
  override func set(_ value: Any?, forKey key: String) {
    precondition(["WindowModeRules", "WindowModesEnabled"].contains(key))
    domain[key] = value
    writes += 1
  }
  override func synchronize() -> Bool {
    if !syncResults.isEmpty && !syncResults.removeFirst() { return false }
    let data = try! PropertyListSerialization.data(
      fromPropertyList: domain, format: .binary, options: 0)
    try! data.write(to: file, options: .atomic)
    return true
  }
}

@main @MainActor
private final class RuleListQA: NSObject, NSApplicationDelegate {
  static let suite = "org.gureum.qa.RuleList"
  static let a = "org.test.notes.personal"
  static let b = "org.test.notes.work"
  static let missing = "org.test.retired"
  static let closed = "org.test.closed"
  static let codex = "com.openai.codex"
  static let kakao = "com.kakao.KakaoTalkMac"
  static let rulesKey = "WindowModeRules"
  static let temp = Bundle.main.bundleURL.deletingLastPathComponent()
  static var initial: [String: String] {
    var rules = [
      a: "newKorean", b: "enterEnglish", missing: "disabled", closed: "enterKorean",
      codex: "newKorean", kakao: "newKorean", "org.test.default": "standard",
      "org.test.future": "futureRule",
    ]
    for n in 1...92 {
      rules["org.test.editor.\(n)"] =
        ["newKorean", "enterEnglish", "enterKorean", "disabled"][n % 4]
    }
    return rules
  }

  static var apps: [RuleApp] {
    let names = [
      a: "Notes", b: "Notes", missing: "앱을 찾을 수 없음", closed: "닫힌 편집기",
      codex: "Codex", kakao: "카카오톡", "org.test.default": "미리보기", "org.test.future": "추가 규칙",
    ]
    let text = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
    let notes = URL(fileURLWithPath: "/System/Applications/Notes.app")
    var data = initial.keys.map { id in
      RuleApp(
        id: id, name: names[id] ?? "Editor",
        url: id == missing ? nil : (id == a || id == b ? notes : text),
        running: [a, b, codex, kakao].contains(id),
        category: id == missing
          ? .missing : id.hasPrefix("org.test.editor.") ? .development : .office)
    }
    data.append(RuleApp(id: "org.test.running", name: "실행 중 편집기", url: text, running: true))
    return data
  }

  static func expected() -> [String: String] {
    var rules = initial
    rules[a] = "disabled"
    rules[b] = nil
    rules[missing] = nil
    rules[closed] = "newKorean"
    rules["org.test.running"] = "enterKorean"
    rules["org.test.editor.4"] = "enterEnglish"
    rules["org.test.editor.6"] = "enterEnglish"
    return rules
  }

  static func verify(_ store: FixtureStore, _ prefs: Preferences) {
    precondition(prefs.rules == expected() && prefs.rules.count == 99)
    precondition(prefs.rules[codex] == "newKorean" && prefs.rules[kakao] == "newKorean")
    precondition(store.domain["Unrelated"] as? Int == 42 && prefs.windows && prefs.jumpNative)
    precondition(
      prefs.rules["org.test.default"] == "standard"
        && prefs.rules["org.test.future"] == "futureRule")
  }

  static func testGroups(_ store: FixtureStore, _ prefs: Preferences, _ catalog: [String: RuleApp])
  {
    let rows = SavedRule.rows(initial, apps: catalog, search: "", filter: nil, ascending: true)
    for mode in RuleGrouping.allCases {
      let grouped = RuleSection.sections(rows, by: mode)
      let keys = grouped.flatMap(\.families).flatMap(\.rows).map(\.id)
      precondition(keys.count == initial.count && Set(keys) == Set(initial.keys))
    }
    let groups = RuleSection.sections(rows, by: .category)
    let editors = groups.first { $0.id == RuleCategory.development.rawValue }!
    precondition(editors.families.count == 1 && editors.rows.count == 92)
    precondition(editors.families[0].summary == "동작 혼합")
    let all = RuleDraft(apps: rows.map(\.app), snapshot: initial)
    precondition(all.suggested == all.ids.subtracting(["org.test.future"]))
    let filtered = SavedRule.rows(
      initial, apps: catalog, search: "개발", filter: .newKorean, ascending: false)
    let partial = RuleSection.sections(filtered, by: .category)
    precondition(partial.count == 1 && partial[0].rows.count == 23)
    let draft = RuleDraft(apps: partial[0].rows.map(\.app), snapshot: initial)
    let exception = filtered[0].id
    let chosen = draft.limiting(to: draft.ids.subtracting([exception]).union([a]))
    precondition(
      chosen.ids.count == 22 && !chosen.ids.contains(a) && !chosen.ids.contains(exception))
    var live = catalog
    for i in 1...45 {
      let id = "org.qa.fresh.\(i)"
      live[id] = RuleApp(
        id: id, name: i == 1 ? " EDITOR " : "Editor", url: nil, running: true,
        category: .development)
    }
    let menu = RuleSection.available(live, saved: initial)
    let dev = menu.first { $0.id == RuleCategory.development.rawValue }!
    precondition(dev.families.count == 1 && dev.rows.count == 45)
    precondition(menu.flatMap(\.rows).allSatisfy { initial[$0.id] == nil })
    precondition(
      RuleCategory.classify(id: "com.apple.Safari", category: nil, located: true) == .web)
    precondition(
      RuleCategory.classify(id: "com.apple.Safari.copy", category: nil, located: true) == .other)
    precondition(RuleCategory.classify(id: kakao, category: nil, located: false) == .missing)
    precondition(
      RuleCategory.classify(
        id: "org.test", category: "public.app-category.developer-tools", located: true)
        == .development)
    precondition(store.writes == 0)
    precondition(prefs.applyRule("enterKorean", to: chosen.ids, matching: chosen.snapshot))
    precondition(store.writes == 1 && prefs.rules.count == 100)
    for (id, raw) in initial {
      precondition(prefs.rules[id] == (chosen.ids.contains(id) ? "enterKorean" : raw))
    }
    precondition(!prefs.applyRule("standard", to: draft.ids, matching: draft.snapshot))
    precondition(store.writes == 1)
    precondition(prefs.applyRule("standard", to: chosen.ids, matching: prefs.rules))
    precondition(prefs.rules == initial.filter { !chosen.ids.contains($0.key) })
    precondition(prefs.applyRule("newKorean", to: chosen.ids, matching: prefs.rules))
    precondition(prefs.rules == initial && store.writes == 3)
    print(
      "PASS 92 same-name saved IDs and 45 running, 3 grouping modes, 23 matched, 1 exception, 22 changed/reset, stale edit rejected"
    )
  }

  static func test(_ store: FixtureStore, _ prefs: Preferences) {
    let map = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
    func rows(_ query: String = "", _ rule: RuleBehavior? = nil, _ asc: Bool = true) -> [SavedRule]
    {
      SavedRule.rows(prefs.rules, apps: map, search: query, filter: rule, ascending: asc)
    }
    precondition(
      rows().count == 100 && rows().map(\.id) == Array(rows("", nil, false).map(\.id).reversed()))
    precondition(rows("notes").map(\.id) == [a, b] && rows("NOTES.WORK").map(\.id) == [b])
    precondition(rows("닫힌").first?.app.running == false && rows("retired").first?.app.url == nil)
    precondition(rows("notes", .newKorean).map(\.id) == [a])
    precondition(rows("카카오").map(\.id) == [kakao] && rows(" none! ").isEmpty)
    for rule in RuleBehavior.allCases {
      precondition(rows("", rule).count == initial.values.filter { $0 == rule.rawValue }.count)
    }
    precondition(store.writes == 0 && prefs.rules == initial)
    testGroups(store, prefs, map)
    func edit(_ id: String, _ value: String) {
      let before = prefs.rules
      precondition(prefs.applyRule(value, to: [id], matching: before))
      let changed = Set(before.keys).union(prefs.rules.keys).filter {
        before[$0] != prefs.rules[$0]
      }
      precondition(changed == [id])
    }
    edit(a, "disabled")
    let beforeReset = prefs.rules
    store.syncResults = [true, false, false, true]
    for _ in 0..<2 {
      precondition(!prefs.applyRule("standard", to: [b], matching: beforeReset))
      precondition(prefs.rules == beforeReset && prefs.errorMessage != nil)
      let disk = FixtureStore(store.file)
      precondition(disk.domain[rulesKey] as? [String: String] == beforeReset)
    }
    edit(b, "standard")
    precondition(prefs.errorMessage == nil)
    edit(missing, "enterKorean")
    edit(missing, "standard")
    edit(closed, "newKorean")
    edit("org.test.running", "enterKorean")
    let old = store.writes
    let group: Set<String> = ["org.test.editor.4", "org.test.editor.6"]
    let before = prefs.rules
    precondition(prefs.applyRule("enterEnglish", to: group, matching: before))
    precondition(store.writes == old + 1)
    precondition(!prefs.applyRule("disabled", to: group, matching: before))
    precondition(!prefs.applyRule("bogus", to: [a], matching: prefs.rules))
    precondition(store.writes == old + 1)
    verify(store, prefs)
    print(
      "PASS 100 saved IDs, duplicate names, retired/closed apps, read-only search/filter/sort, single reset, add, batch, stale snapshot, sync retry, preservation"
    )
  }

  var window: NSWindow?
  var prefs: Preferences!
  static func main() {
    guard Bundle.main.bundleIdentifier == suite, temp.lastPathComponent.hasPrefix("gureum-rules."),
      temp.resolvingSymlinksInPath().deletingLastPathComponent().path
        == URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath().path
    else { exit(2) }
    let mode = CommandLine.arguments.dropFirst().first ?? "ui"
    let db = FixtureStore(temp.appendingPathComponent(mode == "ui" ? "demo.plist" : "test.plist"))
    if db.domain.isEmpty {
      db.domain = [rulesKey: initial, "PreviewJumpNative": true, "Unrelated": 42]
    }
    let prefs = Preferences(suite: suite, store: db)
    if mode == "test" {
      test(db, prefs)
      return
    }
    if mode == "verify" {
      verify(db, prefs)
      print("PASS new process, same saved rules and preferences")
      return
    }
    precondition(mode == "ui")
    let app = NSApplication.shared
    let delegate = RuleListQA()
    delegate.prefs = prefs
    app.delegate = delegate
    _ = app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
  }

  func applicationDidFinishLaunching(_ note: Notification) {
    let host = NSHostingController(
      rootView:
        AppRuleList(
          prefs: prefs, target: .constant(""), ready: true, perDocument: true, fixture: Self.apps
        )
        .padding(22).frame(minWidth: 578, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor)))
    let win = NSWindow(contentViewController: host)
    win.title = "앱별 규칙 · 테스트 전용"
    win.styleMask = [.titled, .closable, .resizable]
    win.isReleasedWhenClosed = false
    win.setContentSize(NSSize(width: 579, height: 560))
    win.center()
    window = win
    win.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
