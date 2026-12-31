import AppKit
import InputMethodKit

private extension WindowModeRule {
  var previewTitle: String {
    switch self {
    case .standard: return "기본값으로 재설정 · 새 창 영문, 기존 창 복원"
    case .newKorean: return "새 창 한글, 기존 창 복원"
    case .enterEnglish: return "창을 선택할 때마다 영문으로 전환"
    case .enterKorean: return "창을 선택할 때마다 한글로 전환"
    case .disabled: return "이 앱에서는 자동 전환 안 함"
    }
  }
}

// InputMethodKit dispatches menu selectors to the active input controller.
// Keep the menu in sync even if a client asks for a new copy between events.
private final class PreviewDelegate: NSObject, NSApplicationDelegate, GureumApplicationDelegate {
  // IMK can copy menu items across processes. Keep only the latest menu's
  // selections locally and send integer tags, not closures or app objects.
  private var nextTag = 0
  private var choices: [Int: (pid: pid_t, bundleID: String, rule: WindowModeRule)] = [:]

  func applyRule(_ item: NSMenuItem) {
    guard let choice = choices[item.tag],
      let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
      app.processIdentifier == choice.pid, app.bundleIdentifier == choice.bundleID
    else {
      // The menu was rebuilt, or the user switched to another application.
      NSSound.beep()
      return
    }
    choices.removeAll(keepingCapacity: true)
    WindowModeSettings.setRule(choice.rule, for: choice.bundleID)
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let config = Configuration.shared
    config.register(defaults: [
      ConfigurationName.inputModeExchangeKey: Configuration.convertShortcutToConfiguration(
        (.space, .shift)),
      ConfigurationName.rightToggleKey: 0,
      "ProtectShiftSpace": true,
      ConfigurationName.updateNotification: false,
    ])
    _ = InputMethodServer.shared
  }

  var menu: NSMenu! {
    let config = Configuration.shared
    let result = NSMenu()
    result.autoenablesItems = false
    func note(_ text: String) {
      result.addItem(withTitle: text, action: nil, keyEquivalent: "").isEnabled = false
    }
    @discardableResult
    func add(_ title: String, _ action: Selector, _ checked: Bool, enabled: Bool = true) -> NSMenuItem {
      let item = result.addItem(withTitle: title, action: action, keyEquivalent: "")
      item.isEnabled = enabled
      item.state = checked ? .on : .off
      return item
    }
    note("구름 미리보기  1.13.3-preview.2")
    result.addItem(.separator())
    let enabled = WindowModeSettings.enabled
    add("창별 한영 상태 기억 및 자동 전환", #selector(InputController.previewWindows(_:)), enabled)
    note(enabled ? "다음에 창을 선택할 때 적용됩니다" : "자동 전환이 꺼져 있어도 앱별 설정은 유지됩니다")

    // Flat menu entries also work with clients that do not relay submenus.
    result.addItem(.separator())
    choices.removeAll(keepingCapacity: true)
    if let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
      let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
      bundleID != Bundle.main.bundleIdentifier, app.processIdentifier > 0
    {
      note("현재 앱 · " + (app.localizedName ?? bundleID))
      let selected = WindowModeSettings.rule(for: bundleID)
      for rule in WindowModeRule.allCases {
        nextTag &+= 1
        choices[nextTag] = (app.processIdentifier, bundleID, rule)
        let item = add(rule.previewTitle, #selector(InputController.previewAppRule(_:)), rule == selected)
        item.tag = nextTag
      }
    } else {
      note("규칙을 설정할 앱을 선택한 뒤 메뉴를 다시 여세요")
    }
    result.addItem(.separator())
    let useSpace = config.inputModeExchangeKey != nil
    add("Shift + Space로 한영 전환", #selector(InputController.previewSpace(_:)), useSpace)
    add("Shift를 누른 채 입력한 뒤에는 공백 유지", #selector(InputController.previewProtect(_:)),
        config.protectShiftSpace, enabled: useSpace)
    add("전용 F18 (오른쪽 ⌘ 도우미)", #selector(InputController.previewF18(_:)),
        config.rightToggleKey == Configuration.dedicatedF18)
    add("Esc로 로마자 전환", #selector(InputController.previewEscape(_:)), config.romanModeByEscapeKey)
    return result
  }
}

extension InputController {
  @objc func previewWindows(_ sender: Any) {
    WindowModeSettings.enabled.toggle()
  }

  @MainActor @objc func previewAppRule(_ sender: Any) {
    // IMK sends a command dictionary. AppKit can send the item directly.
    let command = sender as? NSDictionary
    guard let item = (sender as? NSMenuItem) ?? (command?[kIMKCommandMenuItemName] as? NSMenuItem),
      let app = NSApplication.shared.delegate as? PreviewDelegate
    else { return }
    app.applyRule(item)
  }

  @objc func previewSpace(_ sender: Any) {
    let config = Configuration.shared
    config.inputModeExchangeKey = config.inputModeExchangeKey == nil ? (.space, .shift) : nil
  }

  @objc func previewProtect(_ sender: Any) {
    Configuration.shared.protectShiftSpace.toggle()
  }

  @objc func previewF18(_ sender: Any) {
    let config = Configuration.shared
    config.rightToggleKey = config.rightToggleKey == Configuration.dedicatedF18
      ? 0 : Configuration.dedicatedF18
  }

  @objc func previewEscape(_ sender: Any) {
    Configuration.shared.romanModeByEscapeKey.toggle()
  }
}

// Check the shipped binary, embedded keyboard and isolated identifiers without
// starting an IMK server, installing input sources or posting keyboard events.
if CommandLine.arguments.dropFirst().elementsEqual(["--self-test"]) {
  let id = "org.youknowone.inputmethod.Gureum.preview"
  let testSuite = "org.gureum.probe." + UUID().uuidString
  Configuration.shared = Configuration(suiteName: testSuite)!
  let composer = HangulComposer(type: .han2)
  let typed = "gks".utf8.allSatisfy { composer.inputContext.process(UInt32($0)) }
  let valid = Bundle.main.bundleIdentifier == id
    && Configuration.sharedSuiteName == "org.youknowone.Gureum.preview"
    && Configuration.shared.lastHangulInputMode == id + ".han2"
    && Configuration.shared.lastRomanInputMode == id + ".qwerty"
    && typed && composer.composedString == "한"
    && composer.inputContext.backspace() && composer.composedString == "하"
  Configuration.shared.removePersistentDomain(forName: testSuite)
  print(valid ? "Preview engine, identifiers and Backspace OK" : "Preview check failed")
  exit(valid ? 0 : 1)
}

let application = NSApplication.shared
private let delegate = PreviewDelegate()
application.delegate = delegate
withExtendedLifetime(delegate) { application.run() }
