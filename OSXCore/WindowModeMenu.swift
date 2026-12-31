import AppKit
import InputMethodKit

extension WindowModeRule {
  fileprivate var previewTitle: String {
    switch self {
    case .standard: return "기본값으로 재설정 · 새 창 영문, 기존 창 복원"
    case .newKorean: return "새 창 한글, 기존 창 복원"
    case .enterEnglish: return "창을 선택할 때마다 영문으로 전환"
    case .enterKorean: return "창을 선택할 때마다 한글로 전환"
    case .disabled: return "이 앱에서는 자동 전환 안 함"
    }
  }
}

/// A menu can be copied over IMK. Use item tags, never a process object or a
/// closure from the client. Revalidate both the menu generation and the app.
final class WindowModeMenu {
  private var nextTag = 0
  private var choices: [Int: (pid: pid_t, bundle: String, rule: WindowModeRule)] = [:]

  func install(on menu: NSMenu, pid: pid_t?, bundle: String?, name: String?) {
    func note(_ text: String) {
      menu.addItem(withTitle: text, action: nil, keyEquivalent: "").isEnabled = false
    }
    menu.addItem(.separator())
    let toggle = menu.addItem(
      withTitle: "창별 한영 상태 기억 및 자동 전환",
      action: #selector(InputController.toggleWindowModes(_:)), keyEquivalent: "")
    toggle.state = WindowModeSettings.enabled ? .on : .off
    note(WindowModeSettings.enabled ? "다음에 창을 선택할 때 적용됩니다" : "자동 전환이 꺼져 있어도 앱별 설정은 유지됩니다")
    choices.removeAll(keepingCapacity: true)
    guard let pid, pid > 0, let bundle, !bundle.isEmpty, bundle != Bundle.main.bundleIdentifier
    else {
      note("규칙을 설정할 앱을 선택한 뒤 메뉴를 다시 여세요")
      return
    }
    note("현재 앱 · " + (name ?? bundle))
    let selected = WindowModeSettings.rule(for: bundle)
    for rule in WindowModeRule.allCases {
      nextTag &+= 1
      choices[nextTag] = (pid, bundle, rule)
      let item = menu.addItem(
        withTitle: rule.previewTitle, action: #selector(InputController.chooseWindowRule(_:)),
        keyEquivalent: "")
      item.tag = nextTag
      item.state = rule == selected ? .on : .off
    }
  }

  func apply(_ sender: Any, pid: pid_t?, bundle: String?) -> Bool {
    let command = sender as? NSDictionary
    guard let item = (sender as? NSMenuItem) ?? (command?[kIMKCommandMenuItemName] as? NSMenuItem),
      let choice = choices[item.tag], choice.pid == pid, choice.bundle == bundle
    else { return false }
    choices.removeAll(keepingCapacity: true)
    WindowModeSettings.setRule(choice.rule, for: choice.bundle)
    return true
  }
}
