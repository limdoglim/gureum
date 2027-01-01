import Foundation

enum WindowLanguage: String { case english, korean }

enum WindowModeRule: String, CaseIterable {
  case standard, newKorean, enterEnglish, enterKorean, disabled
}

/// Window history is intentionally ephemeral. Never key on a document, title or text field.
struct WindowModePolicy<Key: Hashable> {
  private struct Entry {
    let app: String
    var language: WindowLanguage
    let rule: WindowModeRule
  }
  private var entries: [Key: Entry] = [:]
  private var order: [Key] = []
  private(set) var active: Key?
  private let limit: Int

  init(limit: Int = 256) {
    self.limit = max(1, limit)
  }

  var current: WindowLanguage? {
    guard let active else { return nil }
    return entries[active]?.language
  }

  func contains(_ key: Key) -> Bool { entries[key] != nil }

  /// A second editor inside the current window is not a new window entry.
  @discardableResult
  mutating func focus(_ key: Key, app: String, rule: WindowModeRule) -> WindowLanguage? {
    guard rule != .disabled else {
      forget(key)
      blur()
      return nil
    }
    let previous = entries[key]
    let matches = previous?.app == app && previous?.rule == rule
    if key == active && matches { return nil }
    let language: WindowLanguage
    switch rule {
    case .standard, .newKorean:
      let initial: WindowLanguage = rule == .newKorean ? .korean : .english
      language = matches ? previous?.language ?? initial : initial
    case .enterEnglish: language = .english
    case .enterKorean: language = .korean
    case .disabled: return nil
    }
    order.removeAll { $0 == key }
    if order.count >= limit { entries.removeValue(forKey: order.removeFirst()) }
    order.append(key)
    entries[key] = Entry(app: app, language: language, rule: rule)
    active = key
    return language
  }

  mutating func remember(_ language: WindowLanguage) {
    if let active { entries[active]?.language = language }
  }

  mutating func blur() {
    active = nil
  }

  mutating func forget(_ key: Key) {
    entries.removeValue(forKey: key)
    order.removeAll { $0 == key }
    if active == key { blur() }
  }

  mutating func discard(where predicate: (Key, String) -> Bool) {
    for key in order where entries[key].map({ predicate(key, $0.app) }) == true {
      forget(key)
    }
  }
}
