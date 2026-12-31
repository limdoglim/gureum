// Validate the production lookup against this process's own NSWindows.
// Never post keys, select a system input source, or prompt for permissions.
import AppKit
import CoreGraphics

guard Array(CommandLine.arguments.dropFirst()) == ["--self-test"] else {
  print("Usage: window-check --self-test   (briefly opens three local test windows)")
  exit(2)
}

@MainActor
private func probe() -> Int32 {
  let app = NSApplication.shared
  _ = app.setActivationPolicy(.accessory)
  app.finishLaunching()
  app.activate()

  let windows = (0..<3).map { index -> NSWindow in
    let offset = CGFloat(80 + index * 30)
    let window = NSWindow(
      contentRect: NSRect(x: offset, y: offset, width: 410, height: 260),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Gureum window check"
    window.isReleasedWhenClosed = false
    return window
  }
  defer { for window in windows { window.close() } }

  @MainActor func field(_ window: NSWindow, y: CGFloat = 10) -> NSTextView {
    let view = NSTextView(frame: NSRect(x: 10, y: y, width: 390, height: 90))
    window.contentView!.addSubview(view)
    return view
  }

  let a = field(windows[0]), second = field(windows[0], y: 125)
  let b = field(windows[1]), c = field(windows[2])
  var policy = WindowModePolicy<CGWindowID>()
  var current = WindowLanguage.korean
  var passed = 0, failed = 0, keyCount = 0, visits = 0, matched = 0, unavailable = 0

  func check(_ name: String, _ valid: Bool) {
    if valid { passed += 1 } else { failed += 1 }
    print("window\t\(name)\t\(valid ? "PASS" : "FAIL")")
  }

  @MainActor func visit(_ view: NSTextView, _ label: String, _ rule: WindowModeRule,
                        _ expected: WindowLanguage) {
    guard let window = view.window else {
      check(label + "-attached", false)
      return
    }
    visits += 1
    if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
    let accepted = window.makeFirstResponder(view)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    if window.isKeyWindow && app.keyWindow === window { keyCount += 1 }
    check(label + "-responder", accepted && window.firstResponder === view)
    guard let number = CGWindowID(exactly: window.windowNumber), number != 0 else {
      check(label + "-appkit-number", false)
      return
    }

    // Allow the WindowServer's public list to catch up with makeKeyAndOrderFront.
    var found = FrontWindow.number(for: getpid())
    for _ in 0..<10 {
      if found == number { break }
      RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
      found = FrontWindow.number(for: getpid())
    }
    if let found {
      if found == number {
        matched += 1
      } else {
        print("window-cg\t\(label)\tFAIL\tunexpected window")
        failed += 1
      }
    } else {
      print("window-cg\t\(label)\tSKIP\tno eligible window for test PID")
      unavailable += 1
    }

    // Still verify AppKit and the policy if enumeration is unavailable.
    let request = policy.focus(found ?? number, app: "org.gureum.window-check", rule: rule)
    if let request { current = request }
    check(label, current == expected && (rule != .disabled || request == nil))
    policy.remember(current)
  }

  visit(a, "new-a", .standard, .english)
  current = .korean
  policy.remember(current)
  visit(second, "field-in-a", .standard, .korean)
  visit(b, "new-b", .standard, .english)
  visit(a, "restore-a", .standard, .korean)
  visit(b, "restore-b", .standard, .english)
  visit(c, "new-c-korean", .newKorean, .korean)
  current = .english
  policy.remember(current)
  visit(a, "restore-a-again", .standard, .korean)
  visit(c, "restore-c", .newKorean, .english)
  current = .korean
  policy.remember(current)
  visit(a, "enter-english", .enterEnglish, .english)
  visit(b, "enter-korean", .enterKorean, .korean)
  visit(a, "disabled", .disabled, .korean)
  policy.blur()
  // C was last left in Korean. Reusing its number after a close must start fresh.
  if let id = CGWindowID(exactly: windows[2].windowNumber) { policy.forget(id) }
  visit(c, "forgotten-c", .standard, .english)

  let cgResult = matched == visits ? "PASS" : (matched + unavailable == visits ? "SKIP" : "FAIL")
  print("window-key\t\(keyCount == visits ? "PASS" : "SKIP")\t\(keyCount)/\(visits) key windows")
  print("window-cg\t\(cgResult)\t\(matched)/\(visits) matching IDs\t\(unavailable) unavailable")
  print("window-check\t\(passed) AppKit/policy checks passed\t\(failed) failures")
  return failed == 0 ? 0 : 1
}

exit(MainActor.assumeIsolated { probe() })
