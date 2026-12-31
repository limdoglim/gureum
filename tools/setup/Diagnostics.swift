import AppKit
import Carbon

/// A fresh snapshot each time setup regains focus. No event monitoring or
/// permission prompts. Source selection is reserved for explicit button actions.
struct Diagnostics {
  var abc = false
  var han2 = false
  var qwerty = false
  var selected = ""
  var previousF19: Bool?
  var otherF19 = false
  var capsToF19: Bool?
  var deviceSpecificCaps = false
  var perDocument: Bool?
  var previewEnabled = false
  var directEnabled = false
  var switchEnabled: Bool { directEnabled || previewEnabled }
  func capsReady(status: String) -> Bool {
    directEnabled ? status == "listening" : previewEnabled && previousF19 != true
  }
  var running = false
  var installedVersion: String?

  private static let preview = "org.youknowone.inputmethod.Gureum.preview"
  private static let roman = preview + ".qwerty"
  private static let korean = preview + ".han2"
  private static let abcID = "com.apple.keylayout.ABC"
  private typealias DictionaryValue = [String: Any]

  private static func inputID(_ source: TISInputSource) -> String? {
    guard let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
    return Unmanaged<AnyObject>.fromOpaque(id).takeUnretainedValue() as? String
  }

  private static func enabledSources() -> [TISInputSource] {
    // includeAllInstalled=false excludes disabled sources. Do not infer
    // Gureum's mode from the underlying ASCII keyboard layout (usually ABC).
    TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
  }

  static func selectQwerty() -> Bool { select(roman) }
  static func selectABC() -> Bool { select(abcID) }

  static var selectionChanged: Notification.Name {
    Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
  }

  static func currentSelection() -> String {
    guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return "" }
    return inputID(source) ?? ""
  }

  static func select(_ id: String) -> Bool {
    guard !IsSecureEventInputEnabled(),
      let source = enabledSources().first(where: { inputID($0) == id })
    else { return false }
    return TISSelectInputSource(source) == noErr
  }

  static func read() -> Diagnostics {
    var result = Diagnostics()
    let ids = Set(enabledSources().compactMap(inputID))
    result.abc = ids.contains(abcID)
    result.han2 = ids.contains(korean)
    result.qwerty = ids.contains(roman)
    result.selected = currentSelection()
    let defaults = UserDefaults.standard
    let shortcuts = defaults.persistentDomain(forName: "com.apple.symbolichotkeys")
    result.readShortcuts(shortcuts?["AppleSymbolicHotKeys"] as? DictionaryValue)
    let hit = defaults.persistentDomain(forName: "com.apple.HIToolbox")
    let props = hit?["AppleGlobalTextInputProperties"] as? DictionaryValue
    result.perDocument = (props?["TextInputGlobalPropertyPerContextInput"] as? NSNumber)?.boolValue
    let suite = defaults.persistentDomain(forName: "org.youknowone.Gureum.preview")
    result.directEnabled = (suite?["PreviewDirectCaps"] as? NSNumber)?.boolValue ?? false
    result.previewEnabled = !result.directEnabled && (suite?["PreviewCapsF19"] as? Bool ?? false)

    result.running = !NSRunningApplication.runningApplications(withBundleIdentifier: preview)
      .isEmpty
    let home = FileManager.default.homeDirectoryForCurrentUser
    let info = home.appendingPathComponent(
      "Library/Input Methods/GureumPreview.app/Contents/Info.plist")
    // Bundle(url:) can return cached metadata after the user upgrades in place.
    if let data = try? Data(contentsOf: info),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? DictionaryValue,
      plist["CFBundleIdentifier"] as? String == preview
    {
      result.installedVersion = plist["GureumPreviewVersion"] as? String
    }
    let karabiner = home.appendingPathComponent(".config/karabiner/karabiner.json")
    if let values = try? karabiner.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
      values.isRegularFile == true, let size = values.fileSize, size <= 4_194_304,
      let data = try? Data(contentsOf: karabiner)
    {
      result.readKarabiner(data)
    }
    return result
  }

  /// previousF19 is a conservative block for any enabled bare-F19 symbolic
  /// shortcut. macOS stores Fn on function keys even without a physical Fn press.
  mutating func readShortcuts(_ shortcuts: [String: Any]?) {
    previousF19 = nil
    otherF19 = false
    guard let shortcuts else { return }
    var previous = false
    for (id, item) in shortcuts {
      guard let entry = item as? DictionaryValue,
        (entry["enabled"] as? NSNumber)?.boolValue == true,
        let value = entry["value"] as? DictionaryValue,
        let params = value["parameters"] as? [NSNumber], params.count >= 3,
        params[1].intValue == kVK_F19,
        params[2].uintValue & ~NSEvent.ModifierFlags.function.rawValue == 0
      else { continue }
      if id == "60" { previous = true } else { otherF19 = true }
    }
    previousF19 = previous || otherF19
  }

  /// Inspect only the selected profile's simple rules. Device-only mappings
  /// cannot establish what the active keyboard sends, so report them separately.
  mutating func readKarabiner(_ data: Data) {
    capsToF19 = nil
    deviceSpecificCaps = false
    guard let json = try? JSONSerialization.jsonObject(with: data) as? DictionaryValue,
      let profiles = json["profiles"] as? [DictionaryValue]
    else { return }
    let active = profiles.filter { $0["selected"] as? Bool == true }
    guard active.count == 1, let profile = active.first else { return }
    func capsRules(_ entry: DictionaryValue) -> [DictionaryValue] {
      let rules = entry["simple_modifications"] as? [DictionaryValue] ?? []
      return rules.filter {
        ($0["from"] as? DictionaryValue)?["key_code"] as? String == "caps_lock"
      }
    }
    let devices = profile["devices"] as? [DictionaryValue] ?? []
    deviceSpecificCaps = devices.contains { !capsRules($0).isEmpty }
    let rules = capsRules(profile)
    guard rules.count <= 1 else { return }
    guard let rule = rules.first else {
      if !deviceSpecificCaps { capsToF19 = false }
      return
    }
    guard let to = rule["to"] as? [DictionaryValue], to.count == 1, let key = to.first else {
      return
    }
    let modifiers = key["modifiers"] as? [String] ?? []
    capsToF19 = key["key_code"] as? String == "f19" && modifiers.isEmpty
  }
}
