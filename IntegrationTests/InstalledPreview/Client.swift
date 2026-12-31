import AppKit
import Carbon

// A normal GUI client. No input engine, MockInputController, IMK server,
// or direct calls into the input method are linked.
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

  static func type(_ w: NSWindow, _ sequence: String, _ initial: String) {
    let v = w.contentView as! NSTextView
    let start = v.string.utf16.count
    let before = mode()
    request(w, "first") {
      let first = mode()
      request(w, "finish") {
        let marked = v.hasMarkedText()
        request(w, "commit") {
          report(w, v, sequence, initial, start, before, first, marked)
        }
      }
    }
  }

  static func report(
    _ w: NSWindow, _ v: NSTextView, _ sequence: String, _ initial: String,
    _ start: Int, _ before: String, _ afterFirst: String, _ marked: Bool
  ) {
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
      request(w, "toggle") {
        print("toggle document delta", view.string.utf16.count - initialLength)
        fflush(stdout)
        type(w, sequence, initial)
      }
      return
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
