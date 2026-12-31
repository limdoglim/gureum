import AppKit
import InputMethodKit

// Replace only the system selection and Caps Lock notification boundary.
final class PreviewCaps {
  static let shared = PreviewCaps()
  static let preference = "PreviewCapsF19"
  var selected: String?
  var visibleMode: String? {
    guard
      selected == GureumInputSource.han2.rawValue || selected == GureumInputSource.qwerty.rawValue
    else { return nil }
    return selected
  }
  var generation: UInt64 = 0
  var lockOverride: Bool?
  func inputBegan() -> Bool? { lockOverride }
}

func selectionCases() -> Bool {
  let caps = PreviewCaps.shared
  let modes = WindowModes.shared
  let window = FrontWindow(bundle: "test.sync", pid: getpid(), id: 1)
  let en = GureumInputSource.qwerty.rawValue
  let ko = GureumInputSource.han2.rawValue
  var results: [String: Int] = [:]
  for _ in 0..<30 {
    for scenario in [
      "same-window", "auto-off", "app-off", "late-report", "during-preedit",
      "quick-return", "external", "shift-delay", "switch-after-shift", "foreign", "lost-lock",
      "unwanted-lock",
    ] {
      autoreleasepool {
        WindowModeSettings.enabled = scenario != "auto-off"
        WindowModeSettings.setRule(
          scenario == "app-off" ? .disabled : .standard, for: window.bundle)
        modes.testWindow = window
        let v = MockInputClient(frame: NSRect(x: 0, y: 0, width: 300, height: 90))
        let im = MockInputController(probe: nil, delegate: v, client: v)
        func report(_ mode: String) {
          im.setValue(mode, forTag: kTextServiceInputModePropertyTag, client: v)
        }
        func change(_ mode: String) {
          caps.generation &+= 1
          modes.beginShortcutEntry(window, mode: mode == ko ? .korean : .english)
          caps.selected = mode
        }
        func type(_ keys: String, shift: Bool = false, locked: Bool = false) {
          for c in keys {
            let code: KeyCode = c == " " ? .space : keyMapReversed[String(c)]!.0
            let event = NSEvent.keyEvent(
              with: .keyDown, location: .zero,
              modifierFlags: shift ? .shift : (locked ? .capsLock : []),
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
              characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false,
              keyCode: UInt16(code.rawValue))!
            if !im.handle(event, client: v) {
              v.insertText(String(c), replacementRange: v.selectedRange())
            }
          }
        }
        caps.selected = en
        report(en)
        modes.prepare(im, client: v, activation: true)
        type("a")
        var expected = "a한gks"
        switch scenario {
        case "late-report":
          change(ko)
          report(ko)
          type("g")
          report(en)
          type("ks")
          change(en)
          type("gks")
        case "during-preedit":
          change(ko)
          report(ko)
          type("gks")
          change(en)
          type("gks")
        case "quick-return":
          change(ko)
          change(en)
          report(ko)
          type("gks")
          expected = "agks"
        case "external":
          caps.selected = ko
          type("gks")
          caps.selected = en
          type("gks")
        case "shift-delay":
          type(" ", shift: true)
          type("gks")
          caps.selected = ko
          report(ko)
          type(" ", shift: true)
          type("gks")
        case "switch-after-shift":
          type(" ", shift: true)
          caps.selected = ko
          change(en)
          type("gks")
          expected = "agks"
        case "lost-lock", "unwanted-lock":
          caps.lockOverride = scenario == "lost-lock"
          type("gks", locked: scenario == "unwanted-lock")
          caps.lockOverride = nil
          expected = scenario == "lost-lock" ? "aGKS" : "agks"
        case "foreign":
          caps.selected = "com.apple.keylayout.ABC"
          type("gks")
          expected = "agks"
        default:
          change(ko)
          type("gks")
          change(en)
          type("gks")
        }
        im.commitComposition(v)
        let ok = v.string == expected && !v.hasMarkedText() && im.receiver.composer.inputMode == en
        results[scenario, default: 0] += ok ? 1 : 0
      }
    }
  }
  for key in results.keys.sorted() { print("sync", key, results[key]!, "/ 30") }
  return results.count == 12 && results.values.allSatisfy { $0 == 30 }
}
