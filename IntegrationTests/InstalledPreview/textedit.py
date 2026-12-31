"""Adapt only event timing and dispatch in the hosted VM's private TextEdit copy."""
import os
from pathlib import Path
import sys

if os.getenv("RUNNER_ENVIRONMENT") != "github-hosted":
    raise SystemExit("requires an isolated hosted Mac")
source = Path(sys.argv[1]).read_text()
if source.count("event.postToPid(app.processIdentifier)") != 1:
    raise SystemExit("review the TextEdit delivery path first")
# Launch completion can precede publication of the first AX window on a busy VM.
# Wait only during startup, before a Session has sent any keys. Keep every
# document, focus, selection and text check in the original probe.
anchor = "    window = try element(application, kAXFocusedWindowAttribute)"
if source.count(anchor) != 1:
    raise SystemExit("review the TextEdit startup checks first")
source = source.replace(anchor, """
    let startupLimit = Date(timeIntervalSinceNow: 8)
    while true {
      if let candidate = try? element(application, kAXFocusedWindowAttribute),
        (try? read(candidate, kAXDocumentAttribute)) != nil,
        let focused = try? element(application, kAXFocusedUIElementAttribute),
        (try? read(focused, kAXRoleAttribute)) as? String == kAXTextAreaRole {
        break
      }
      guard !app.isTerminated, Date() < startupLimit else {
        throw Stop("textedit_window_not_ready")
      }
      RunLoop.main.run(until: Date().addingTimeInterval(0.10))
    }
""" + anchor)
start = source.index("  // Only predefined synthetic")
end = source.index("  private func wait(until", start)
source = source[:start] + """
  private func key(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) throws -> UInt64 {
    let env = ProcessInfo.processInfo.environment
    guard env["RUNNER_ENVIRONMENT"] == "github-hosted",
      env["GITHUB_REPOSITORY"] == "limdoglim/gureum", env["GITHUB_ACTIONS"] == "true",
      app.bundleIdentifier == editorID, app.bundleURL?.standardizedFileURL.path == editorURL.path,
      !IsSecureEventInputEnabled(), [0, 1, 11, 15, 40, 49, 56].contains(Int(code)),
      let event = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: down)
    else { throw Stop("not_disposable_textedit") }
    event.flags = flags
    try guardFocus()
    let t = DispatchTime.now().uptimeNanoseconds
    event.post(tap: .cghidEventTap)
    return t
  }

  @discardableResult
  private func stroke(_ keyCode: CGKeyCode, _ flags: CGEventFlags = []) throws -> UInt64 {
    let shift = flags.contains(.maskShift)
    if shift {
      _ = try key(56, true, .maskShift)
      try pause(20)
    }
    let downAt = try key(keyCode, true, flags)
    try pause(8)
    _ = try key(keyCode, false, flags)
    if shift {
      try pause(8)
      _ = try key(56, false, [])
    }
    return downAt
  }

""" + source[end:]
# TIS receives the changed source on this process's run loop. Sleeping on
# the main thread can return a stale mode even when the document is correct.
source = source.replace(
    "Thread.sleep(forTimeInterval: Double(min(remaining, 10_000_000)) / 1e9)",
    "RunLoop.main.run(until: Date().addingTimeInterval(Double(min(remaining, 10_000_000)) / 1e9))")
source = source.replace("    try pause(100)", "    try pause(300)")
source = source.replace("    guard correct else", """
    if gap == 200 || !correct {
      let exact = sample == direction.expected
      fputs("TextEdit control direction=\\(direction.rawValue) exact=\\(exact) mode=\\(correct)\\n", stderr)
    }
    guard correct else""")
source = source.replace("  // A slow, unscored pair", """
  RunLoop.main.run(until: Date().addingTimeInterval(1))
  // A slow, unscored pair""")
Path(sys.argv[2]).write_text(source)
