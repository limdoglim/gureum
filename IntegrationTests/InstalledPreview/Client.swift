import AppKit
import Carbon

// A normal GUI client. No input engine, MockInputController, IMK server,
// global keyboard events or direct calls into the input method are linked.
@main
@MainActor
struct Client {
  static let id = "org.youknowone.inputmethod.Gureum.preview"
  static let root = Bundle.main.bundleURL.deletingLastPathComponent()
  static let name = Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
  static let deadline = Date().addingTimeInterval(110)
  static var last = ""
  static var windows: [NSWindow] = []

  static func file(_ suffix: String) -> URL {
    root.appendingPathComponent(name + "." + suffix)
  }

  static func mode() -> String {
    let selected = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue().identifier
    if selected == id + ".qwerty" { return "en" }
    if selected == id + ".han2" { return "ko" }
    return "outside"
  }

  static func isReady(_ w: NSWindow) -> Bool {
    NSApp.isActive && w.isKeyWindow && NSApp.keyWindow === w
      && w.firstResponder === w.contentView
      && NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
  }

  static func send(_ w: NSWindow, _ code: UInt16, _ text: String, shift: Bool = false) {
    guard isReady(w) else { exit(8) }
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      let event = NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: shift ? .shift : [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
        context: nil, characters: text, charactersIgnoringModifiers: text,
        isARepeat: false, keyCode: code)!
      NSApp.sendEvent(event)
    }
  }

  static func type(_ w: NSWindow, _ sequence: String, _ initial: String) {
    let v = w.contentView as! NSTextView
    let start = v.string.utf16.count
    let before = mode()
    send(w, 5, "g")
    let afterFirst = mode()
    send(w, 40, "k")
    send(w, 1, "s")
    let marked = v.hasMarkedText()
    send(w, 49, " ")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
      let tail = (v.string as NSString).substring(from: start)
      let result = tail == "한 " ? "ko" : tail == "gks " ? "en" : "other"
      let target = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Input Methods/GureumPreview.app").standardizedFileURL.path
      let live = NSRunningApplication.runningApplications(withBundleIdentifier: id).contains {
        $0.bundleURL?.standardizedFileURL.path == target && $0.processIdentifier != getpid()
      }
      let context = (v.inputContext?.value(forKey: "selectedKeyboardInputSource") as? String) ?? ""
      let contextMode = context == id + ".qwerty" ? "en" : context == id + ".han2" ? "ko" : "other"
      let row = [
        sequence, String(getpid()), String(w.windowNumber), initial, before, afterFirst,
        result, String(marked), String(v.hasMarkedText()), mode(), String(live), String(isReady(w)), contextMode,
      ].joined(separator: " ")
      try! row.write(to: file("reply"), atomically: true, encoding: .utf8)
      poll()
    }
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
    let initial = mode()
    switch action {
    case "start", "select-ko", "select-en":
      let suffix = action == "select-ko" ? ".han2" : ".qwerty"
      let list = TISInputSource.sources(
        withProperties: [kTISPropertyInputSourceID as String: id + suffix] as NSDictionary,
        includeAllInstalled: false)
      guard let source = list?.first else { print("no enabled source"); exit(5) }
      let status = TISSelectInputSource(source)
      print("TIS selection", action, status)
      fflush(stdout)
    case "toggle":
      let view = w.contentView as! NSTextView
      let initialLength = view.string.utf16.count
      send(w, 49, " ", shift: true)
      print("toggle document delta", view.string.utf16.count - initialLength)
      fflush(stdout)
    case "visit":
      break
    default: exit(7)
    }
    let delay: Double = action == "start" ? 2 : (action == "visit" ? 0 : 0.65)
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { type(w, sequence, initial) }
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
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
      perform(w, String(request[0]), String(request[2]), 80)
    }
  }

  static func main() {
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.regular)
    windows = [40, 80].map { offset in
      let w = NSWindow(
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
