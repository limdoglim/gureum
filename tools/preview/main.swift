import AppKit
import InputMethodKit

// InputMethodKit dispatches menu selectors to the active input controller.
// Keep the menu in sync even if a client asks for a new copy between events.
private final class PreviewDelegate: NSObject, NSApplicationDelegate, GureumApplicationDelegate {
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
    PreviewCaps.shared.start()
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
    note("구름 미리보기  1.13.3-preview.3")
    result.addItem(.separator())
    let useSpace = config.inputModeExchangeKey != nil
    add("Shift + Space로 한영 전환", #selector(InputController.previewSpace(_:)), useSpace)
    add("Shift를 누른 채 입력한 뒤에는 공백 유지", #selector(InputController.previewProtect(_:)),
        config.protectShiftSpace, enabled: useSpace)
    let caps = PreviewCaps.shared
    add("Caps Lock → F19로 한영 전환 (ABC → 두벌식)", #selector(InputController.previewF19(_:)), caps.enabled)
    if let warning = caps.warning { note(warning) }
    add("전용 F18 (오른쪽 ⌘ 도우미)", #selector(InputController.previewF18(_:)),
        config.rightToggleKey == Configuration.dedicatedF18)
    add("Esc로 로마자 전환", #selector(InputController.previewEscape(_:)), config.romanModeByEscapeKey)
    return result
  }
}

extension InputController {
  @objc func previewSpace(_ sender: Any) {
    let config = Configuration.shared
    config.inputModeExchangeKey = config.inputModeExchangeKey == nil ? (.space, .shift) : nil
  }

  @objc func previewProtect(_ sender: Any) {
    Configuration.shared.protectShiftSpace.toggle()
  }

  @objc func previewF19(_ sender: Any) {
    PreviewCaps.shared.toggle()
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
