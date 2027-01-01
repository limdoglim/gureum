import AppKit
import InputMethodKit

// Older comparison revisions have no selection-notification callback.
private protocol SelectionObserver {
  func selectionChanged(_ visible: String?)
}
extension SelectionObserver {
  func selectionChanged(_ visible: String?) {}
}
extension InputController: SelectionObserver {}

// Earlier revisions wait for the first IMK callback and do no early selection.
private protocol FocusStaging {
  func selectionNotice(_ visible: String?)
  func stageFocus(_ key: FrontWindow, from previous: String, generation: UInt64) -> Bool
}
extension FocusStaging {
  func selectionNotice(_ visible: String?) {}
  func stageFocus(_ key: FrontWindow, from previous: String, generation: UInt64) -> Bool { false }
}
extension WindowModes: FocusStaging {}

// Replace only the system selection and Caps Lock notification boundary.
final class PreviewCaps {
  static let shared = PreviewCaps()
  static let preference = "PreviewCapsF19"
  weak var awaitingSelection: InputController?
  var selected: String?
  var secure = false
  var inputSelection: (mode: String?, bypass: Bool) {
    (visibleMode, secure || (selected != nil && visibleMode == nil))
  }
  var visibleMode: String? {
    guard !secure,
      selected == GureumInputSource.han2.rawValue || selected == GureumInputSource.qwerty.rawValue
    else { return nil }
    return selected
  }
  var generation: UInt64 = 0
  var holdingCaps = false
  var denyPreselection = false
  var deferredPreselection = false
  var preselectionRequests: [String] = []
  func preselect(_ mode: String, from previous: String, window: FrontWindow) -> Bool {
    guard previous == visibleMode, window == WindowModes.shared.testWindow,
      mode == GureumInputSource.han2.rawValue || mode == GureumInputSource.qwerty.rawValue
    else { return false }
    preselectionRequests.append(mode)
    guard !denyPreselection else { return false }
    if !deferredPreselection { selected = mode }
    return true
  }

  func selectWindowMode(
    _ mode: String, from previous: String, window: FrontWindow, client: IMKTextInput
  ) {
    guard visibleMode == previous, WindowModes.shared.testWindow == window,
      let view = client as? SelectionClient
    else { return }
    view.requests.append(mode)
    if view.directSelection ?? view.followRequest { selected = mode }
  }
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
  let focusOK = focusSelectionCases()
  return focusOK && results.count == 12 && results.values.allSatisfy { $0 == 30 }
}

// Only this synthetic client can acknowledge a request synchronously. The old
// and new controllers see the same selection/callback schedule.
final class SelectionClient: MockInputClient {
  var directSelection: Bool?
  var followRequest = false
  var requests = [String]()

  override func selectMode(_ mode: String!) {
    requests.append(mode)
    if followRequest { PreviewCaps.shared.selected = mode }
  }
}

private func focusSelectionCases() -> Bool {
  let en = GureumInputSource.qwerty.rawValue
  let ko = GureumInputSource.han2.rawValue
  let cases = [
    "ack-document-on", "ack-document-off", "ack-reverse", "ack-no-rules",
    "early-echo", "rapid-shift", "rapid-caps", "foreign-roundtrip", "secure-roundtrip",
    "restored-document", "disabled-window", "unresolved-window", "jump-return",
    "codex-new", "kakao-new", "codex-roman-return", "codex-stale-composer",
    "roman-mode", "sync-select", "late-restore", "unconfirmed-restore",
    "old-echo", "rapid-early-echo", "native-focus", "secure-focus",
    "post-commit-restore", "rapid-window", "jump-focus",
    "notification-only", "stale-roman-delegate", "stale-hangul-delegate", "restore-echo",
    "escape-roman-on", "escape-roman-off", "codex-from-abc",
    "first-bind-en", "first-bind-ko", "first-bind-denied",
    "focus-bind-en", "focus-bind-ko", "focus-override-en", "focus-override-ko",
    "stage-en", "stage-ko", "stage-return", "stage-manual", "stage-already",
    "stage-denied", "stage-secure", "stage-abc", "stage-foreign", "stage-holding",
    "stage-shortcut", "stage-generation", "stage-source", "stage-unfocused", "stage-zero",
    "stage-pid", "stage-bundle", "stage-same", "stage-jump", "stage-disabled", "stage-global-off",
    "stage-preedit", "stage-pending",
    "stage-burst", "stage-burst-once", "stage-burst-generation", "stage-burst-foreign",
    "focus-burst-en", "focus-burst-ko",
    "stage-deferred-first", "stage-deferred-confirmed", "stage-deferred-manual",
    "stage-unbound-return",
  ]
  let caps = PreviewCaps.shared
  let modes = WindowModes.shared
  var results = [String: Int]()
  for scenario in cases {
    for round in 0..<30 {
      autoreleasepool {
        let codex = "com.openai.codex"
        let kakao = "com.kakao.KakaoTalkMac"
        let app: String
        switch scenario {
        case "stage-jump": app = "com.p5sys.jump.mac.viewer"
        case "stage-ko": app = "test.korean"
        case "kakao-new": app = kakao
        default: app = scenario.hasPrefix("codex") ? codex : "test.editor"
        }
        WindowModeSettings.enabled = scenario != "ack-no-rules" && scenario != "stage-global-off"
        for id in [codex, kakao] { WindowModeSettings.setRule(.newKorean, for: id) }
        if scenario == "stage-ko" { WindowModeSettings.setRule(.newKorean, for: app) }
        WindowModeSettings.setRule(
          ["disabled-window", "stage-disabled"].contains(scenario) ? .disabled : .standard,
          for: "test.editor")
        let window = FrontWindow(bundle: app, pid: getpid(), id: 10)
        let other = FrontWindow(bundle: app, pid: getpid(), id: 11)
        let view = SelectionClient(frame: NSRect(x: 0, y: 0, width: 300, height: 90))
        let im = MockInputController(probe: nil, delegate: view, client: view)
        let composer = im.receiver.composer
        func report(_ mode: String) {
          im.setValue(mode, forTag: kTextServiceInputModePropertyTag, client: view)
        }
        func activate(_ target: FrontWindow?) {
          modes.testWindow = target
          modes.prepare(im, client: view, activation: true)
        }
        func key(_ code: KeyCode, _ value: String, _ modifiers: NSEvent.ModifierFlags = []) {
          let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
            characters: value, charactersIgnoringModifiers: value, isARepeat: false,
            keyCode: UInt16(code.rawValue))!
          if !im.handle(event, client: view) {
            view.insertText(value, replacementRange: view.selectedRange())
          }
        }
        func toggle() { key(.space, " ", .shift) }
        func matches(_ mode: String) -> Bool {
          composer.inputMode == mode
            && (mode == ko
              ? composer.delegate is HangulComposer : composer.delegate is RomanComposer)
        }
        func sample(_ phase: String) {
          guard round == 0 else { return }
          // This client only supplies synthetic per-layout IDs. No user data.
          print(
            "probe", scenario, phase, "mock-source", caps.selected ?? "nil",
            "mock-mode", caps.visibleMode ?? "nil",
            "composer", composer.inputMode, "delegate",
            String(describing: type(of: composer.delegate!)))
        }
        view.followRequest = true
        let handoff = scenario == "codex-from-abc"
        caps.selected = handoff ? "com.apple.keylayout.ABC" : en
        report(scenario == "codex-stale-composer" ? ko : en)
        activate(window)
        sample("focus")
        let initial = app == codex || app == kakao || scenario == "stage-ko" ? ko : en
        let focusOK =
          handoff
          ? caps.selected == "com.apple.keylayout.ABC" && view.requests.isEmpty
          : caps.selected == initial && matches(initial)
        if handoff { caps.selected = en }
        view.followRequest = handoff
        var expected = ko
        var boundaryOK = true
        let staging = scenario.hasPrefix("stage-")
        if staging {
          caps.preselectionRequests.removeAll()
          view.requests.removeAll()
        }
        defer {
          if staging {
            caps.denyPreselection = false
            caps.deferredPreselection = false
            caps.holdingCaps = false
            caps.secure = false
            caps.awaitingSelection = nil
            modes.cancelShortcutEntry()
          }
        }
        if initial == en {
          // Consume the first-key focus check without changing the language.
          key(.ansiA, "a")
          view.string = ""
        }
        switch scenario {
        case _ where staging:
          // Deliberately leave A's IMK client unbound while B comes to the
          // front. Only the source may change before the first key arrives.
          let origin = scenario == "stage-already" || initial == ko ? en : ko
          caps.selected = origin
          report(origin)
          modes.remember(origin, from: im)
          let preedit = scenario == "stage-preedit"
          if preedit {
            key(.ansiG, "g")
          } else {
            modes.leave(im)
          }
          var candidate = other
          var previous = origin
          let generation = caps.generation
          switch scenario {
          case _ where scenario.hasPrefix("stage-deferred-"): caps.deferredPreselection = true
          case "stage-denied": caps.denyPreselection = true
          case "stage-secure": caps.secure = true
          case "stage-abc": caps.selected = "com.apple.keylayout.ABC"
          case "stage-foreign": caps.selected = "test.other.inputmethod"
          case "stage-holding": caps.holdingCaps = true
          case "stage-pending": caps.awaitingSelection = im
          case "stage-shortcut": modes.beginShortcutEntry(other, mode: .korean)
          case "stage-generation": caps.generation &+= 1
          case "stage-source": previous = en
          case "stage-same": candidate = window
          case "stage-zero": candidate = FrontWindow(bundle: app, pid: getpid(), id: 0)
          case "stage-pid": candidate = FrontWindow(bundle: app, pid: getpid() + 1, id: 11)
          case "stage-bundle":
            candidate = FrontWindow(bundle: "test.unrelated", pid: getpid(), id: 11)
          default: break
          }
          modes.testWindow = scenario == "stage-unfocused" ? window : candidate
          let before = caps.selected
          let staged = modes.stageFocus(candidate, from: previous, generation: generation)
          sample("focus-b")
          boundaryOK =
            matches(origin) && view.requests.isEmpty
            && (preedit ? view.hasMarkedText() && view.string == "ㅎ" : view.string.isEmpty)
          switch scenario {
          case "stage-unbound-return":
            // A document may receive its first activation callback only on
            // departure, while TIS already shows the next window's mode.
            boundaryOK = boundaryOK && staged && caps.visibleMode == initial
            caps.selected = origin
            view.directSelection = true
            activate(other)
            modes.leave(im)
            caps.selected = origin
            activate(window)
            modes.leave(im)
            modes.testWindow = other
            let again = modes.stageFocus(other, from: origin, generation: generation)
            boundaryOK =
              boundaryOK && again && caps.visibleMode == initial
              && view.requests == [initial]
            view.requests.removeAll()
            expected = initial
          case _ where scenario.hasPrefix("stage-deferred-"):
            boundaryOK =
              boundaryOK && staged && caps.visibleMode == origin
              && caps.preselectionRequests == [initial]
            expected = initial
            view.directSelection = true
            if scenario != "stage-deferred-first" {
              caps.selected = initial
              modes.selectionNotice(initial)
              if scenario == "stage-deferred-manual" {
                caps.selected = origin
                expected = origin
              }
            }
          case "stage-en", "stage-ko", "stage-return", "stage-manual", "stage-already",
            "stage-burst", "stage-burst-once", "stage-burst-generation", "stage-burst-foreign":
            let requests = origin == initial ? [] : [initial]
            boundaryOK =
              boundaryOK && staged && caps.visibleMode == initial
              && caps.preselectionRequests == requests
            expected = initial
            if scenario == "stage-return" {
              modes.testWindow = window
              let returned = modes.stageFocus(window, from: initial, generation: generation)
              boundaryOK =
                boundaryOK && returned && caps.visibleMode == origin
                && caps.preselectionRequests == [initial, origin]
              expected = origin
            } else if scenario == "stage-manual" {
              caps.selected = origin
              expected = origin
            } else if scenario.hasPrefix("stage-burst") {
              caps.selected = origin
              modes.selectionNotice(origin)
              let cancel = ["stage-burst-generation", "stage-burst-foreign"].contains(scenario)
              if scenario == "stage-burst-generation" { caps.generation &+= 1 }
              if scenario == "stage-burst-foreign" { modes.selectionNotice(nil) }
              let corrected = modes.stageFocus(other, from: origin, generation: generation)
              boundaryOK =
                boundaryOK && corrected != cancel
                && caps.preselectionRequests == (cancel ? [initial] : [initial, initial])
              if cancel { expected = origin }
              if scenario == "stage-burst-once" {
                caps.selected = origin
                modes.selectionNotice(origin)
                let repeated = modes.stageFocus(other, from: origin, generation: generation)
                boundaryOK = boundaryOK && !repeated && caps.preselectionRequests.count == 2
                expected = origin
              }
            }
          default:
            // Guard checks stop here. A normal first-key restoration would
            // mask a spurious preselection or a missed boundary.
            let requests = scenario == "stage-denied" ? [initial] : []
            let ok =
              focusOK && boundaryOK && !staged && before == caps.selected
              && caps.preselectionRequests == requests
            if preedit {
              im.commitComposition(view)
              modes.leave(im)
            }
            results[scenario, default: 0] += ok ? 1 : 0
            return
          }
        case "ack-document-on", "ack-document-off", "ack-no-rules", "sync-select",
          "notification-only":
          caps.selected = ko
          report(ko)
          view.followRequest = scenario == "sync-select"
          toggle()
          caps.selected = en
          if scenario == "notification-only" {
            caps.awaitingSelection?.selectionChanged(caps.visibleMode)
          } else if !view.followRequest {
            report(en)
          }
          if scenario == "ack-document-off" { expected = en } else { caps.selected = ko }
        case "ack-reverse":
          toggle()
          caps.selected = ko
          report(ko)
          caps.selected = en
          expected = en
        case "old-echo":
          toggle()
          report(en)
        case "early-echo":
          toggle()
          report(ko)  // IMK callback precedes TIS. Keep the user's shortcut.
        case "rapid-shift", "rapid-early-echo":
          toggle()
          toggle()
          if scenario == "rapid-early-echo" { report(en) }
          caps.selected = ko
          report(ko)
          expected = en
        case "rapid-caps":
          for mode in [ko, en, ko, en, ko] {
            caps.generation &+= 1
            modes.beginShortcutEntry(window, mode: mode == ko ? .korean : .english)
            caps.selected = mode
          }
          report(en)
        case "foreign-roundtrip", "secure-roundtrip":
          caps.selected = ko
          report(ko)
          toggle()
          if scenario == "foreign-roundtrip" {
            caps.selected = "com.apple.keylayout.ABC"
          } else {
            caps.secure = true
          }
          key(.leftArrow, "")
          caps.secure = false
          caps.selected = ko
        case "native-focus", "secure-focus":
          caps.selected = ko
          report(ko)
          if scenario == "native-focus" {
            caps.selected = "com.apple.keylayout.ABC"
          } else {
            caps.secure = true
          }
          activate(other)
          key(.ansiG, "g")
          boundaryOK = view.requests.isEmpty && view.string == "g" && !view.hasMarkedText()
          im.commitComposition(view)
          view.string = ""
          caps.secure = false
          caps.selected = ko
          activate(window)
          caps.selected = ko
        case "restored-document":
          report(ko)
          activate(other)  // The automatic target is already selected.
          boundaryOK = view.requests.isEmpty
          caps.selected = ko
        case "disabled-window", "unresolved-window", "jump-return":
          caps.selected = ko
          report(ko)
          toggle()
          if scenario == "jump-return" {
            modes.leave(im)
          } else {
            modes.testWindow = scenario == "disabled-window" ? other : nil
            modes.invalidate()
          }
        case "jump-focus", "rapid-window":
          caps.selected = ko
          report(ko)
          modes.leave(im)
          if scenario == "jump-focus" {
            activate(FrontWindow(bundle: "com.p5sys.jump.mac.viewer", pid: getpid(), id: 12))
            modes.leave(im)
          } else {
            activate(other)
          }
          caps.selected = en
          report(en)
          view.followRequest = true
          activate(window)
        case "codex-roman-return":
          key(.ansiG, "g")
          im.commitComposition(view)
          view.string = ""
          view.followRequest = true
          toggle()
          activate(other)
          activate(window)
          expected = en
        case "roman-mode":
          caps.selected = ko
          report(en)
        case "escape-roman-on", "escape-roman-off":
          caps.selected = ko
          report(ko)
          view.followRequest = true
          let settings = Configuration.shared
          let original = settings.romanModeByEscapeKey
          settings.romanModeByEscapeKey = scenario == "escape-roman-on"
          key(.escape, "")
          expected = settings.romanModeByEscapeKey ? en : ko
          settings.romanModeByEscapeKey = original
        case "stale-roman-delegate":
          caps.selected = ko
          report(ko)
          composer.delegate = composer.romanComposer
        case "stale-hangul-delegate":
          composer.delegate = composer.hangulComposer
          expected = en
        case "first-bind-en", "first-bind-ko", "first-bind-denied",
          "focus-bind-en", "focus-bind-ko", "focus-override-en", "focus-override-ko",
          "focus-burst-en", "focus-burst-ko":
          // The initial focus sample above belongs to A. Measure B separately
          // before its first key, with and without an IMK activation callback.
          let korean = scenario.hasSuffix("-ko")
          let target = korean ? ko : en
          let origin = korean ? en : ko
          if korean { WindowModeSettings.setRule(.newKorean, for: app) }
          caps.selected = origin
          report(origin)
          modes.leave(im)
          modes.testWindow = other
          view.directSelection = scenario != "first-bind-denied"
          view.followRequest = false
          expected = view.directSelection == true ? target : origin
          if scenario.hasPrefix("focus-") {
            activate(other)
            boundaryOK = caps.visibleMode == target && matches(target) && view.requests == [target]
          } else {
            boundaryOK = caps.visibleMode == origin && view.requests.isEmpty
          }
          sample("focus-b")
          if scenario.hasPrefix("focus-burst") {
            caps.selected = origin
            modes.selectionNotice(origin)
            let recovered = modes.stageFocus(other, from: origin, generation: caps.generation)
            boundaryOK = boundaryOK && recovered && caps.visibleMode == target
          }
          if scenario.hasPrefix("focus-override-") {
            // A system restore and a manual choice can look identical here.
            // Do not claim a rule hit when following the newer visible source.
            caps.selected = origin
            expected = origin
          }
        case "late-restore", "unconfirmed-restore", "post-commit-restore", "restore-echo":
          caps.selected = ko
          report(ko)
          activate(other)
          sample("restoring")
          boundaryOK = matches(ko) && view.requests == [en]
          if scenario == "late-restore" {
            caps.selected = en
            report(en)
            caps.selected = ko
          }
        default: break
        }
        sample("before-g")
        key(.ansiG, "g")
        sample("first-g")
        if scenario == "restore-echo" { report(en) }
        let delayedShortcut = ["early-echo", "old-echo", "rapid-shift", "rapid-early-echo"]
          .contains(scenario)
        let firstOK =
          matches(expected) && (delayedShortcut || caps.visibleMode == expected)
          && (expected == ko ? view.hasMarkedText() && view.string == "ㅎ" : view.string == "g")
        if scenario.hasPrefix("first-bind-") || scenario.hasPrefix("focus-") {
          let requested = scenario.hasSuffix("-ko") ? ko : en
          boundaryOK = boundaryOK && view.requests == [requested]
          if scenario.hasPrefix("first-bind-") && view.directSelection == true {
            caps.selected = requested
            report(requested)
          }
        }
        if delayedShortcut {
          caps.selected = expected
          report(expected)
        }
        key(.ansiK, "k")
        key(.ansiS, "s")
        key(.space, " ")
        im.commitComposition(view)
        let outputOK = view.string == (expected == ko ? "한 " : "gks ") && !view.hasMarkedText()
        if round == 0 {
          print(
            "output", scenario,
            view.string == "한 " ? "Hangul" : (view.string == "gks " ? "Latin" : "other"))
        }
        let synced = matches(expected) && caps.visibleMode == expected
        if scenario == "post-commit-restore" {
          caps.selected = en
          report(en)
          key(.ansiG, "g")
          boundaryOK = boundaryOK && matches(en) && view.string == "한 g" && !view.hasMarkedText()
        }
        // Only a key that beats the asynchronous selection must make one
        // synchronous IMK request. Confirmed entries must not request twice.
        let fallback: [String] = scenario == "stage-deferred-first" ? [initial] : []
        let ok =
          focusOK && firstOK && outputOK && synced && boundaryOK
          && (!staging || view.requests == fallback)
          && WindowModeSettings.rule(for: codex) == .newKorean
          && WindowModeSettings.rule(for: kakao) == .newKorean
        results[scenario, default: 0] += ok ? 1 : 0
        modes.leave(im)
      }
    }
  }
  for key in cases { print("sync", key, results[key, default: 0], "/ 30") }
  return cases.allSatisfy { results[$0] == 30 }
}
