import AppKit

// This app only creates empty text views and reports its own key window.
// The two bundles are individually staged in a private temporary directory.
let application = NSApplication.shared
_ = application.setActivationPolicy(.regular)
let appURL = Bundle.main.bundleURL
let root = appURL.deletingLastPathComponent()
let name = appURL.deletingPathExtension().lastPathComponent
let request = root.appendingPathComponent(name + ".request")
let reply = root.appendingPathComponent(name + ".reply")
let windows = [40, 95].map { offset -> NSWindow in
  let window = NSWindow(
    contentRect: NSRect(x: CGFloat(offset), y: CGFloat(offset), width: 310, height: 160),
    styleMask: [.titled], backing: .buffered, defer: false)
  window.title = "Untitled"
  window.contentView = NSTextView(frame: window.contentView!.bounds)
  window.isReleasedWhenClosed = false
  return window
}
var last = ""
let end = Date().addingTimeInterval(90)
let timer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { _ in
  if Date() > end || FileManager.default.fileExists(atPath: root.appendingPathComponent("done").path) {
    application.terminate(nil)
    return
  }
  guard let text = try? String(contentsOf: request, encoding: .utf8),
    let tail = text.last, let index = tail.wholeNumberValue, windows.indices.contains(index)
  else { return }
  let w = windows[index]
  if last != text {
    last = text
    w.makeKeyAndOrderFront(nil)
    _ = w.makeFirstResponder(w.contentView)
    application.activate()
  }
  guard application.isActive, w.isKeyWindow, application.keyWindow === w,
    w.firstResponder === w.contentView, w.windowNumber > 0
  else { return }
  let response = "\(text) \(getpid()) \(w.windowNumber)"
  if (try? String(contentsOf: reply, encoding: .utf8)) != response {
    try? response.write(to: reply, atomically: true, encoding: .utf8)
  }
}
application.run()
