import AppKit
import Carbon
import Combine

/// Shared by the settings window and the setup assistant. Only explicitly
/// changed keys are written, so the running input menu can edit the same suite.
@MainActor
final class Preferences: ObservableObject {
  private static let preview = "org.youknowone.Gureum.preview"
  private static let exchangeKey = "InputModeExchangeKey"
  private static let jumpKey = "PreviewJumpNative"
  private static let holdKey = "PreviewCapsHold"
  private static let protectKey = "ProtectShiftSpace"
  private static let rightKey = "RightToggleKey"
  private static let escapeKey = "ExchangeToRomanModeByEscapeKey"
  private static let windowsKey = "WindowModesEnabled"
  private static let rulesKey = "WindowModeRules"
  private static let shiftSpace = [
    "modifier": Int(NSEvent.ModifierFlags.shift.rawValue), "keyCode": kVK_Space,
  ]
  private static let supportedRules = [
    "standard", "newKorean", "enterEnglish", "enterKorean", "disabled",
  ]

  @Published private(set) var jumpNative = false
  @Published private(set) var hold = true
  @Published private(set) var space = true
  @Published private(set) var protection = true
  @Published private(set) var f18 = false
  @Published private(set) var escape = false
  @Published private(set) var windows = true
  @Published private(set) var rules: [String: String] = [:]
  @Published private(set) var customSpace = false
  @Published private(set) var customRight = false
  @Published private(set) var errorMessage: String?

  private let suite: String
  private let store: UserDefaults?
  // UserDefaults may expose a failed write from its in-process cache.
  // Keep the last confirmed list visible until the next successful sync.
  private var pendingRules: [String: String]?

  convenience init() { self.init(suite: Self.preview) }

  init(suite: String, store injected: UserDefaults? = nil) {
    self.suite = suite
    self.store = injected ?? UserDefaults(suiteName: suite)
    reload()
  }

  private func read() -> [String: Any] {
    if store?.synchronize() == true { pendingRules = nil }
    return store?.persistentDomain(forName: suite) ?? [:]
  }

  func reload() {
    let values = read()
    // An absent binding uses the preview's registered default. An empty
    // dictionary explicitly disables that default in Configuration.swift.
    let exchange = values[Self.exchangeKey] as? [String: Int]
    space = values[Self.exchangeKey] == nil || exchange == Self.shiftSpace
    customSpace = !space && exchange?.isEmpty != true
    let right = values[Self.rightKey] as? Int
    f18 = right == -18
    customRight = values[Self.rightKey] != nil && !f18 && right != 0
    jumpNative = values[Self.jumpKey] as? Bool ?? false
    hold = values[Self.holdKey] as? Bool ?? true
    protection = values[Self.protectKey] as? Bool ?? true
    escape = values[Self.escapeKey] as? Bool ?? false
    windows = values[Self.windowsKey] as? Bool ?? true
    if pendingRules == nil { rules = values[Self.rulesKey] as? [String: String] ?? [:] }
    if store == nil { errorMessage = "구름 미리보기 설정을 열 수 없습니다." }
  }

  private func save(_ value: Any, for key: String) {
    guard let store else { return }
    store.set(value, forKey: key)
    guard store.synchronize() else {
      errorMessage = "변경한 설정을 저장하지 못했습니다. 다시 시도하세요."
      if key == Self.rulesKey {
        pendingRules = value as? [String: String]
      } else {
        reload()
      }
      return
    }
    pendingRules = nil
    errorMessage = nil
    reload()
    if suite == Self.preview {
      let event = key == Self.jumpKey ? ".CapsChanged" : ".SettingsChanged"
      DistributedNotificationCenter.default().postNotificationName(
        Notification.Name(Self.preview + event), object: nil,
        userInfo: nil, deliverImmediately: true)
    }
  }

  func set(_ key: String, _ value: Bool) {
    reload()
    switch key {
    case "space" where !customSpace && value != space:
      save(value ? Self.shiftSpace : [:], for: Self.exchangeKey)
    case "jumpNative" where value != jumpNative:
      store?.removeObject(forKey: "JumpControlRequest")
      save(value, for: Self.jumpKey)
    case "hold" where value != hold:
      save(value, for: Self.holdKey)
    case "protection" where value != protection:
      save(value, for: Self.protectKey)
    case "f18" where !customRight && value != f18:
      save(value ? -18 : 0, for: Self.rightKey)
    case "escape" where value != escape:
      save(value, for: Self.escapeKey)
    case "windows" where value != windows:
      save(value, for: Self.windowsKey)
    default:
      return
    }
  }

  func setRule(_ rule: String, for bundle: String) {
    applyRule(rule, to: [bundle], matching: rules)
  }

  /// Compare the IDs the user saw against a fresh snapshot. A single write
  /// updates only those IDs, including when multiple rules are selected.
  @discardableResult
  func applyRule(_ rule: String, to ids: Set<String>, matching snapshot: [String: String]) -> Bool {
    guard !ids.isEmpty,
      ids.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
      Self.supportedRules.contains(rule)
    else { return false }
    let retry = pendingRules
    let old = read()[Self.rulesKey]
    guard pendingRules == nil else {
      errorMessage = "이전 규칙 변경을 저장하지 못했습니다. 다시 시도하세요."
      return false
    }
    guard old == nil || old is [String: String] else {
      errorMessage = "저장된 앱별 규칙의 형식을 확인할 수 없어 변경하지 않았습니다."
      return false
    }
    let existing = old as? [String: String] ?? [:]
    let confirmedRetry =
      retry == existing
      && ids.allSatisfy {
        existing[$0] == (rule == "standard" ? nil : rule)
      }
    guard confirmedRetry || ids.allSatisfy({ existing[$0] == snapshot[$0] }) else {
      reload()
      errorMessage = "다른 창에서 규칙을 변경했습니다. 최신 목록을 확인하고 다시 시도하세요."
      return false
    }
    var next = existing
    for id in ids { next[id] = rule == "standard" ? nil : rule }
    if next == existing && !confirmedRetry {
      errorMessage = nil
      reload()
      return true
    }
    save(next, for: Self.rulesKey)
    guard errorMessage == nil else { return false }
    guard ids.allSatisfy({ rules[$0] == next[$0] }) else {
      errorMessage = "저장한 규칙을 확인하지 못했습니다. 앱 목록을 확인하고 다시 시도하세요."
      return false
    }
    return true
  }

  static func selfTest() {
    let suite = "org.gureum.preferences.test." + UUID().uuidString
    let prefs = Preferences(suite: suite)
    let db = UserDefaults(suiteName: suite)!
    defer { db.removePersistentDomain(forName: suite) }
    precondition(prefs.space && prefs.protection && prefs.windows && !prefs.f18 && !prefs.escape)
    precondition((db.persistentDomain(forName: suite) ?? [:]).isEmpty)
    precondition(!prefs.jumpNative)
    prefs.set("jumpNative", true)
    let peer = Preferences(suite: suite)
    precondition(peer.jumpNative && db.object(forKey: "JumpControlRequest") == nil)
    db.set(UUID().uuidString, forKey: "JumpControlRequest")
    peer.set("jumpNative", false)
    prefs.reload()
    precondition(!prefs.jumpNative && db.object(forKey: "JumpControlRequest") == nil)
    precondition(db.object(forKey: "PreviewDirectCaps") == nil)
    precondition(prefs.hold)
    prefs.set("hold", false)
    precondition(!prefs.hold && db.object(forKey: holdKey) as? Bool == false)
    prefs.set("space", false)
    precondition(
      !prefs.space && !prefs.customSpace && db.dictionary(forKey: exchangeKey)?.isEmpty == true)
    prefs.set("space", true)
    precondition(
      prefs.space && (db.dictionary(forKey: exchangeKey) as? [String: Int]) == shiftSpace)
    prefs.set("f18", true)
    precondition(prefs.f18 && db.integer(forKey: rightKey) == -18)
    prefs.set("f18", false)
    precondition(!prefs.f18 && db.integer(forKey: rightKey) == 0)
    prefs.set("protection", false)
    prefs.set("escape", true)
    prefs.set("windows", false)
    let fresh = Preferences(suite: suite)
    precondition(!fresh.hold && !fresh.protection && fresh.escape && !fresh.windows)
    db.set(["test.elsewhere": "newKorean"], forKey: rulesKey)
    if db.synchronize() {
      for rule in supportedRules.dropFirst() {
        prefs.setRule(rule, for: "test.editor")
        precondition(prefs.rules["test.editor"] == rule)
      }
      prefs.setRule("unknown", for: "test.editor")
      precondition(prefs.rules["test.editor"] == "disabled")
      prefs.setRule("standard", for: "test.editor")
      precondition(prefs.rules == ["test.elsewhere": "newKorean"])
    } else {
      let before = prefs.rules
      precondition(!prefs.applyRule("newKorean", to: ["test.editor"], matching: before))
      precondition(prefs.rules == before && prefs.errorMessage != nil)
    }
    let custom = ["modifier": Int(NSEvent.ModifierFlags.control.rawValue), "keyCode": kVK_Space]
    db.set(custom, forKey: exchangeKey)
    db.set(230, forKey: rightKey)
    prefs.set("space", true)
    prefs.set("f18", true)
    prefs.set("windows", true)
    fresh.reload()
    precondition(fresh.customSpace && fresh.customRight && fresh.windows)
    precondition((db.dictionary(forKey: exchangeKey) as? [String: Int]) == custom)
    precondition(db.integer(forKey: rightKey) == 230)
    // Some build sandboxes deny cfprefsd writes. The isolated suite can
    // still exercise serialization and the failure indicator in memory.
    if prefs.errorMessage != nil {
      print("Preview settings in-memory checks passed, suite disk synchronization unavailable")
    } else {
      print("Preview settings, per-app rules and custom shortcut preservation OK")
    }
  }
}
