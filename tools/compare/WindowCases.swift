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
    let frame = NSRect(x: 5, y: offset, width: 250, height: 75)
    #if GUREUM_PREVIEW
      let field = SelectionClient(frame: frame)
      field.followRequest = true
    #else
      let field = MockInputClient(frame: frame)
    #endif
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

  func releaseCommand() {
    let event = NSEvent.keyEvent(
      with: .flagsChanged, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
      keyCode: UInt16(KeyCode.command.rawValue))!
    _ = im.handle(event, client: view)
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

enum WindowCaseResult: Int32 {
  case passed = 0, failed = 1, invalidIDs = 2
}

// Validate the whole set before binding even the first editor. A zero or
// duplicate ID would alias two documents in the same application's history.
private func validatedIDs(_ numbers: [Int]) -> [CGWindowID]? {
  let ids = numbers.compactMap { CGWindowID(exactly: $0) }
  guard ids.count == numbers.count, !ids.contains(kCGNullWindowID),
    Set(ids).count == numbers.count
  else { return nil }
  return ids
}

func windowCases(rounds: Int, syntheticIDs: Bool = false) -> WindowCaseResult {
  let app = NSApplication.shared
  _ = app.setActivationPolicy(.accessory)
  app.finishLaunching()
  precondition(validatedIDs([1, 2, 3]) == [1, 2, 3])
  for invalid in [[0, 0, 0], [1, 0, 3], [1, 2, 1], [1, -1, 2], [1, Int.max, 2]] {
    precondition(validatedIDs(invalid) == nil)
  }
  let en = GureumInputSource.qwerty.rawValue, ko = GureumInputSource.han2.rawValue
  let app1 = "test.editor", app2 = "test.chat"
  var results: [String: Int] = [:]
  var count = 0
  func check(_ name: String, _ result: Bool) {
    count += 1
    results[name, default: 0] += result ? 1 : 0
  }
  for round in 0..<rounds {
    let valid = autoreleasepool { () -> Bool in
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
      let source = syntheticIDs ? "synthetic" : "native"
      let numbers = syntheticIDs
        ? windows.indices.map { round * windows.count + $0 + 1 }
        : windows.map { $0.windowNumber }
      guard let ids = validatedIDs(numbers) else {
        print("window-ids", source, "FAILED", "round", round + 1, "ids", numbers,
              "expected distinct positive CGWindowIDs", separator: "\t")
        return false
      }
      if round == 0 {
        print("window-ids", source, "ids", ids, "distinct", ids.count, separator: "\t")
        #if CANDIDATE_WINDOWS
          menuAndMemoryChecks()
        #endif
      }
      #if CANDIDATE_WINDOWS
        func windowID(_ window: NSWindow) -> CGWindowID {
          ids[windows.firstIndex { $0 === window }!]
        }
      #endif
      let a = Editor(windows[0], app1), field = Editor(windows[0], app1, offset: 86)
      let b = Editor(windows[1], app1), c = Editor(windows[2], app2)
      var old: Editor?
      func visit(_ name: String, _ editor: Editor, _ reported: String, _ expected: String,
                 late: Bool = false, unknown: Bool = false) {
        if let old { old.im.commitComposition(old.view) }
        #if CANDIDATE_WINDOWS
          if let old { WindowModes.shared.leave(old.im) }
        #endif
        if !syntheticIDs { editor.window.makeKeyAndOrderFront(nil) }
        precondition(editor.window.makeFirstResponder(editor.view))
        precondition(editor.window.firstResponder === editor.view)
        #if GUREUM_PREVIEW
          PreviewCaps.shared.selected = reported
        #endif
        editor.report(reported)
        #if CANDIDATE_WINDOWS
          WindowModes.shared.testWindow = unknown ? nil : FrontWindow(
            bundle: editor.bundle, pid: getpid(), id: windowID(editor.window))
          WindowModes.shared.prepare(editor.im, client: editor.view, activation: true)
          if let old, old !== editor { WindowModes.shared.leave(old.im) }
        #endif
        if late {
          editor.releaseCommand()
          editor.report(reported)
        }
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
      #if CANDIDATE_WINDOWS
        if round == 0 {
          WindowModeSettings.enabled = true
          WindowModes.shared.testWindow = nil
          #if GUREUM_PREVIEW
            PreviewCaps.shared.selected = en
          #endif
          a.report(en)
          a.choose(ko)
          WindowModes.shared.testWindow = FrontWindow(
            bundle: app1, pid: getpid(), id: windowID(a.window))
          Thread.sleep(forTimeInterval: 0.17)
          precondition(a.typeAndCheck(ko))
          print("retry-check\tPASS\tmanual selection before window identification")
        }
      #endif
      if !syntheticIDs && windows.map({ $0.windowNumber }) != numbers {
        print("window-ids", source, "FAILED", "round", round + 1, "IDs changed", separator: "\t")
        return false
      }
      return true
    }
    if !valid { return .invalidIDs }
  }
  for name in results.keys.sorted() { print("focus",name,results[name]!,rounds,separator:"\t") }
  let correct = results.values.reduce(0, +)
  print("focus-total", correct, count, separator: "\t")
  return results.count == 20 && count == 20 * rounds && correct == count ? .passed : .failed
}

#if CANDIDATE_WINDOWS
  private func menuAndMemoryChecks() {
    let bundle = "test.menu"
    let pid = getpid()
    let choices = WindowModeMenu()
    func items() -> [NSMenuItem] {
      let menu = NSMenu()
      menu.autoenablesItems = false
      choices.install(on: menu, pid: pid, bundle: bundle, name: "Test")
      return menu.items.filter { $0.action == #selector(InputController.chooseWindowRule(_:)) }
    }
    let first = items()
    precondition(first.count == 5 && first[0].state == .on)
    precondition(!choices.apply(first[1], pid: pid + 1, bundle: bundle))
    precondition(!choices.apply(first[1], pid: pid, bundle: "test.other"))
    let next = items()
    precondition(!choices.apply(first[1], pid: pid, bundle: bundle))
    let copied = next[1].copy() as! NSMenuItem
    let command = [kIMKCommandMenuItemName as String: copied] as NSDictionary
    precondition(choices.apply(command, pid: pid, bundle: bundle))
    precondition(WindowModeSettings.rule(for: bundle) == .newKorean)
    precondition(WindowModeSettings.rule(for: "test.other") == .standard)
    precondition(!choices.apply(command, pid: pid, bundle: bundle))
    WindowModeSettings.enabled = false
    precondition(items()[1].state == .on)
    WindowModeSettings.enabled = true
    precondition(choices.apply(items()[0], pid: pid, bundle: bundle))
    precondition(WindowModeSettings.rule(for: bundle) == .standard)
    print("menu-check\tPASS\tcopy, stale menu, process, app, toggle and reset")
    var policy = WindowModePolicy<Int>(limit: 2)
    precondition(policy.focus(1, app: "a", rule: .standard) == .english)
    policy.remember(.korean)
    _ = policy.focus(2, app: "a", rule: .standard)
    _ = policy.focus(3, app: "b", rule: .standard)
    precondition(policy.focus(1, app: "a", rule: .standard) == .english)
    policy.remember(.korean)
    policy.discard { _, app in app == "a" }
    precondition(policy.active == nil)
    precondition(policy.focus(1, app: "a", rule: .standard) == .english)
    policy.remember(.korean)
    precondition(policy.focus(1, app: "b", rule: .standard) == .english)
    print("memory-check\tPASS\teviction, process exit and recycled ID")
  }
#endif
