// Same executable test driver for both revisions. AppKit owns all real windows,
// responders and text. We supply the system's reported source and app identity.
import AppKit
import InputMethodKit

private final class Editor {
  let view: MockInputClient
  let im: MockInputController
  let window: NSWindow
  let bundle: String

  init(_ window: NSWindow, _ bundle: String, offset: CGFloat = 0) {
    self.bundle = bundle
    self.window = window
    let field = MockInputClient(frame: NSRect(x: 5, y: offset, width: 250, height: 75))
    view = field
    window.contentView!.addSubview(field)
    im = MockInputController(probe: nil, delegate: field, client: field)
  }

  func report(_ mode: String) {
    im.setValue(mode, forTag: kTextServiceInputModePropertyTag, client: view)
  }

  func press(_ key: KeyCode, _ text: String, _ flags: NSEvent.ModifierFlags = []) {
    let event = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false,
      keyCode: UInt16(key.rawValue))!
    if !im.handle(event, client: view) {
      view.insertText(text, replacementRange: view.selectedRange())
    }
  }

  func choose(_ mode: String) {
    if im.receiver.composer.inputMode != mode { press(.space, " ", .shift) }
    precondition(im.receiver.composer.inputMode == mode)
  }

  func typeAndCheck(_ mode: String) -> Bool {
    view.string = ""
    view.setSelectedRange(NSRange(location: 0, length: 0))
    press(.ansiG, "g")
    press(.ansiK, "k")
    press(.ansiS, "s")
    im.commitComposition(view)
    let expected = mode == GureumInputSource.han2.rawValue ? "한" : "gks"
    return view.string == expected && !view.hasMarkedText() && im.receiver.composer.inputMode == mode
  }
}

func windowCases(rounds: Int) {
  let app = NSApplication.shared
  _ = app.setActivationPolicy(.accessory)
  app.finishLaunching()
  let en = GureumInputSource.qwerty.rawValue, ko = GureumInputSource.han2.rawValue
  let app1 = "test.editor", app2 = "test.chat"
  var results: [String: Int] = [:]
  var count = 0
  func check(_ name: String, _ result: Bool) {
    count += 1
    results[name, default: 0] += result ? 1 : 0
  }
  for _ in 0..<rounds {
    autoreleasepool {
      #if CANDIDATE_WINDOWS
        WindowModeSettings.enabled = true
        WindowModeSettings.setRule(.standard, for: app1)
        WindowModeSettings.setRule(.newKorean, for: app2)
      #endif
      let windows = (0..<3).map { _ in
        NSWindow(contentRect: NSRect(x: 30, y: 30, width: 270, height: 175),
                 styleMask: [.titled], backing: .buffered, defer: false)
      }
      for window in windows {
        window.title = "Untitled"
        window.isReleasedWhenClosed = false
      }
      defer { for window in windows { window.close() } }
      let a = Editor(windows[0], app1), field = Editor(windows[0], app1, offset: 86)
      let b = Editor(windows[1], app1), c = Editor(windows[2], app2)
      var old: Editor?
      func visit(_ name: String, _ editor: Editor, _ reported: String, _ expected: String,
                 late: Bool = false, unknown: Bool = false) {
        if let old { old.im.commitComposition(old.view) }
        #if CANDIDATE_WINDOWS
          if let old { WindowModes.shared.leave(old.im) }
        #endif
        editor.window.makeKeyAndOrderFront(nil)
        precondition(editor.window.makeFirstResponder(editor.view))
        precondition(editor.window.firstResponder === editor.view)
        editor.report(reported)
        #if CANDIDATE_WINDOWS
          WindowModes.shared.testWindow = unknown ? nil : FrontWindow(
            bundle: editor.bundle, pid: getpid(), id: CGWindowID(editor.window.windowNumber))
          WindowModes.shared.prepare(editor.im, client: editor.view, activation: true)
          if let old, old !== editor { WindowModes.shared.leave(old.im) }
        #endif
        if late { editor.report(reported) }
        check(name, editor.typeAndCheck(expected))
        old = editor
      }
      visit("new-from-ko", a, ko, en)
      a.choose(ko)
      visit("same-window-other-field", field, en, ko)
      field.choose(ko)
      visit("new-same-app", b, ko, en)
      b.choose(en)
      visit("return-ko", a, en, ko)
      visit("return-en", b, ko, en)
      visit("rule-new-ko", c, en, ko)
      c.choose(en)
      visit("return-cross-app", a, en, ko)
      visit("rule-return-en", c, ko, en)
      visit("late-initial-mode", b, ko, en, late: true)
      visit("already-matching", b, en, en)
      #if CANDIDATE_WINDOWS
        WindowModeSettings.setRule(.enterKorean, for: app2)
      #endif
      visit("always-ko", c, en, ko)
      c.choose(en)
      check("manual-override", c.typeAndCheck(en))
      visit("leave-other-app", b, en, en)
      visit("always-ko-again", c, en, ko)
      #if CANDIDATE_WINDOWS
        WindowModeSettings.setRule(.enterEnglish, for: app1)
      #endif
      visit("always-en", a, ko, en)
      a.choose(ko)
      visit("same-window-keep-manual", field, ko, ko)
      #if CANDIDATE_WINDOWS
        WindowModeSettings.setRule(.disabled, for: app2)
      #endif
      visit("disabled-app", c, ko, ko)
      visit("unknown-window", a, ko, ko, unknown: true)
      #if CANDIDATE_WINDOWS
        WindowModeSettings.setRule(.standard, for: app1)
      #endif
      visit("reset-rule", a, ko, en)
      #if CANDIDATE_WINDOWS
        WindowModeSettings.enabled = false
      #endif
      visit("disabled-global", a, ko, ko)
    }
  }
  for name in results.keys.sorted() { print("focus",name,results[name]!,rounds,separator:"\t") }
  print("focus-total",results.values.reduce(0,+),count,separator:"\t")
}
