import AppKit
import Carbon

// Restrict the ingress sample to the test driver's tagged first keystroke.
// Never install a global monitor or read event.characters.
@MainActor
private final class TrialWindow: NSWindow {
  var onFirstKey: (() -> Void)?

  override func sendEvent(_ event: NSEvent) {
    if let sample = onFirstKey, event.type == .keyDown,
      event.cgEvent?.getIntegerValueField(.eventSourceUserData) == 0x47524D47,
      event.keyCode == kVK_ANSI_G, Client.isReady(self) {
      onFirstKey = nil
      sample()
    }
    super.sendEvent(event)
  }
}

// A normal GUI client. No input engine, MockInputController, IMK server,
// or direct calls into the input method are linked.
@main
@MainActor
struct Client {
  static let id = "org.youknowone.inputmethod.Gureum.preview"
  static let root = Bundle.main.bundleURL.deletingLastPathComponent()
  static let name = Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
  static let deadline = Date().addingTimeInterval(300)
  static var last = ""
  static var windows: [NSWindow] = []
  static var beforeABC: (window: Int, source: String)?

  static func file(_ suffix: String) -> URL {
    root.appendingPathComponent(name + "." + suffix)
  }

  static let abc = "com.apple.keylayout.ABC"

  static func mode(_ selected: String?) -> String {
    if selected == id + ".qwerty" { return "en" }
    if selected == id + ".han2" { return "ko" }
    if selected == abc { return "abc" }
    if selected == id { return "preview" }
    return "outside"
  }

  // Read both properties from ONE retained TIS object. A missing mode is a
  // separate observation, never inferred from the ID or underlying layout.
  struct Selection {
    let uptime = DispatchTime.now().uptimeNanoseconds
    let identifier: String?
    let source: String
    let inputMode: String

    @MainActor init() {
      let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
      source = mode(current?.identifier)
      let raw = current?.property(forKey: kTISPropertyInputModeID as String) as? String
      inputMode = raw.map { mode($0) } ?? "none"
      identifier = source == "preview" && ["ko", "en"].contains(inputMode) ? raw : current?.identifier
    }
  }

  static func context(_ view: NSTextView) -> String {
    mode(view.inputContext?.value(forKey: "selectedKeyboardInputSource") as? String)
  }

  static func isReady(_ w: NSWindow) -> Bool {
    !IsSecureEventInputEnabled() && NSApp.isActive && w.isKeyWindow && NSApp.keyWindow === w
      && w.firstResponder === w.contentView
      && NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
  }

  static func request(_ w: NSWindow, _ phase: String, _ resume: @escaping () -> Void) {
    guard isReady(w) else { exit(8) }
    let message = [last, String(getpid()), String(w.windowNumber), phase].joined(separator: " ")
    try! message.write(to: file("keys"), atomically: true, encoding: .utf8)
    func waitForKeys() {
      if Date() > deadline { exit(10) }
      if (try? String(contentsOf: file("ack"), encoding: .utf8)) == message {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { resume() }
      } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { waitForKeys() }
      }
    }
    waitForKeys()
  }

  static func type(_ w: NSWindow, _ sequence: String, _ focus: Selection, shortcut: String? = nil) {
    let v = w.contentView as! NSTextView
    let trial = w as! TrialWindow
    // Include any stray characters inserted by a shortcut in the measured text.
    let start = v.string.utf16.count
    var ingress: Selection?
    trial.onFirstKey = { ingress = Selection() }
    func afterFirst(_ before: Selection) {
      trial.onFirstKey = nil
      guard isReady(w), v.string.utf16.count >= start else { exit(8) }
      let first = Selection()
      let firstContext = context(v)
      let head = (v.string as NSString).substring(from: start)
      let lead: String
      if head == "g", !v.hasMarkedText() {
        lead = "en"
      } else if (head == "ㅎ" || head == "ᄒ"), v.hasMarkedText() {
        lead = "ko"
      } else {
        lead = "other"
      }
      request(w, "finish") {
        let marked = v.hasMarkedText()
        request(w, "commit") {
          report(w, v, sequence, focus, start, before, ingress, first, firstContext, lead, marked)
        }
      }
    }
    func sendFirst() {
      let before = Selection()
      request(w, "first") { afterFirst(before) }
    }
    if let shortcut {
      if shortcut.hasSuffix("-first") {
        request(w, shortcut) { afterFirst(focus) }
      } else {
        request(w, shortcut) {
          print("toggle document delta", v.string.utf16.count - start)
          fflush(stdout)
          sendFirst()
        }
      }
    } else {
      sendFirst()
    }
  }

  static func report(
    _ w: NSWindow, _ v: NSTextView, _ sequence: String, _ focus: Selection,
    _ start: Int, _ before: Selection, _ ingress: Selection?, _ first: Selection,
    _ firstContext: String, _ lead: String, _ marked: Bool
  ) {
    guard isReady(w), v.string.utf16.count >= start else { exit(8) }
    let final = Selection()
    let tail = (v.string as NSString).substring(from: start)
    let result = tail == "한 " ? "ko" : tail == "gks " ? "en" : "other"
    let target = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Input Methods/GureumPreview.app").standardizedFileURL.path
    let live = NSRunningApplication.runningApplications(withBundleIdentifier: id).contains {
      $0.bundleURL?.standardizedFileURL.path == target && $0.processIdentifier != getpid()
    }
    let elapsed = ingress.map { String(($0.uptime - focus.uptime) / 1000) } ?? "missing"
    let row = [
      sequence, String(getpid()), String(w.windowNumber), focus.source, before.source, first.source,
      result, String(marked), String(v.hasMarkedText()), final.source, String(live), String(isReady(w)),
      context(v), lead, focus.inputMode, before.inputMode, ingress?.source ?? "missing",
      ingress?.inputMode ?? "missing", first.inputMode, firstContext, final.inputMode, elapsed,
    ].joined(separator: " ")
    try! row.write(to: file("reply"), atomically: true, encoding: .utf8)
    poll()
  }

  static func perform(_ w: NSWindow, _ sequence: String, _ action: String, _ attempts: Int) {
    guard attempts > 0 else {
      print("window not ready", NSApp.isActive, w.isKeyWindow, w.firstResponder === w.contentView)
      exit(9)
    }
    guard isReady(w) else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
        perform(w, sequence, action, attempts - 1)
      }
      return
    }
    let focus = Selection()
    let initial = mode(focus.identifier)
    // A source is eligible for replay only once, in the very next step of
    // the same process and window. Never carry a prior ABC trial forward.
    let history = beforeABC
    beforeABC = nil
    switch action {
    case "start", "select-ko", "select-en", "select-abc", "replay-history":
      let target: String
      if action == "replay-history" {
        guard initial == "abc", let history, history.window == w.windowNumber else { exit(7) }
        target = history.source
      } else if action == "select-abc" {
        guard let identifier = focus.identifier, initial == "ko" || initial == "en" else { exit(7) }
        beforeABC = (w.windowNumber, identifier)
        target = abc
      } else {
        target = id + (action == "select-ko" ? ".han2" : ".qwerty")
      }
      let list = TISInputSource.sources(
        withProperties: [kTISPropertyInputSourceID as String: target] as NSDictionary,
        includeAllInstalled: false)
      guard let source = list?.first, source.enabled, source.identifier == target else {
        print("no enabled source")
        exit(5)
      }
      let status = TISSelectInputSource(source)
      print("TIS selection", action, status)
      fflush(stdout)
      guard status == noErr else { exit(6) }
    case "toggle", "system-previous", "f19", "f19-first":
      if action == "system-previous" || action == "f19-first" || initial == "abc" {
        guard initial == "abc", history?.window == w.windowNumber else { exit(7) }
      }
      type(w, sequence, focus, shortcut: action)
      return
    case "f19-switch-first", "f19-pair-first":
      guard initial == "ko" || initial == "en" else { exit(7) }
      type(w, sequence, focus, shortcut: action)
      return
    case "visit", "visit-fast":
      break
    default: exit(7)
    }
    let delay: Double = action == "start" ? 2 : (action.hasPrefix("visit") ? 0 : 0.65)
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { type(w, sequence, focus) }
  }

  static func poll() {
    if Date() >= deadline || FileManager.default.fileExists(atPath: root.appendingPathComponent("done").path) {
      NSApp.terminate(nil)
      return
    }
    guard let text = try? String(contentsOf: file("request"), encoding: .utf8), last != text else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { poll() }
      return
    }
    let request = text.split(separator: " ")
    guard request.count == 3, let index = Int(request[1]), windows.indices.contains(index) else { exit(6) }
    last = text
    let w = windows[index]
    w.makeKeyAndOrderFront(nil)
    _ = w.makeFirstResponder(w.contentView)
    NSApp.activate()
    DispatchQueue.main.asyncAfter(deadline: .now() + (request[2] == "visit-fast" ? 0 : 0.25)) {
      perform(w, String(request[0]), String(request[2]), 80)
    }
  }

  static func main() {
    guard ["SessionEditor", "SessionChat"].contains(name),
      Bundle.main.bundleIdentifier == "org.gureum.integration." + name,
      root.lastPathComponent.hasPrefix("gureum-installed."),
      root.resolvingSymlinksInPath().deletingLastPathComponent().path
        == URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath().path
    else { exit(2) }
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.regular)
    // The third editor gets no focus and no key until its first shortcut.
    let offsets = name == "SessionEditor" ? [40, 80, 120] : [40, 80]
    windows = offsets.map { offset in
      let w = TrialWindow(
        contentRect: NSRect(x: CGFloat(offset), y: CGFloat(offset), width: 420, height: 210),
        styleMask: [.titled], backing: .buffered, defer: false)
      w.title = "Untitled"
      let view = NSTextView(frame: w.contentView!.bounds)
      view.isRichText = false
      view.isAutomaticSpellingCorrectionEnabled = false
      view.isContinuousSpellCheckingEnabled = false
      view.isAutomaticTextReplacementEnabled = false
      w.contentView = view
      w.isReleasedWhenClosed = false
      return w
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { poll() }
    app.run()
  }
}
