// Validate the production lookup against this process's own NSWindows.
// Never post keys, select a system input source, or prompt for permissions.
import AppKit
import CoreGraphics

// Inject just the WindowServer list. No GUI session or live window access.
private func checkWindowNumbers() -> Bool {
  let pid: pid_t = 17
  func row(_ id: NSNumber?, owner: pid_t = 17, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
    var info: [String: Any] = [
      kCGWindowOwnerPID as String: owner, kCGWindowLayer as String: layer,
      kCGWindowAlpha as String: alpha,
    ]
    info[kCGWindowNumber as String] = id
    return info
  }
  func surface(_ id: NSNumber, _ x: Int, _ y: Int, _ width: Int = 551, _ height: Int = 518) -> [String: Any] {
    var info = row(id)
    info[kCGWindowBounds as String] = ["X": x, "Y": y, "Width": width, "Height": height]
    return info
  }
  let docA = surface(12, 100, 50)
  let docB = surface(13, 700, 50)
  let badgeA = surface(90, 106, 56, 66, 20)
  let badgeB = surface(91, 706, 56, 66, 20)
  let changed = surface(92, 106, 56, 66, 20)
  let other = surface(88, 200, 75, 66, 20)
  let cases: [([[String: Any]], CGWindowID?)] = [
    ([badgeA, docA, docB], 12), ([changed, docA, docB], 12),
    ([badgeB, docB, changed, docA], 13), ([docA, badgeB, docB], 12),
    ([surface(93, -594, -44, 66, 20), surface(14, -600, -50)], 14),
    ([badgeA, docB, docA], 90), ([other, docA], 88), ([badgeA], 90),
    ([surface(94, 106, 56, 64, 20), docA], 94), ([badgeA, row(99)], 90),
    ([badgeA, surface(0, 100, 50), docB], nil), ([surface(0, 106, 56, 66, 20), docA], nil),
  ]
  for (list, expected) in cases {
    guard FrontWindow.number(for: pid, in: list) == expected else { return false }
  }
  let behind = row(99)
  let invalid: [NSNumber?] = [nil, 0, -1, 1.5, NSNumber(value: UInt64(UInt32.max) + 2)]
  for number in invalid {
    guard FrontWindow.number(for: pid, in: [row(number), behind]) == nil else { return false }
  }
  let skipped = [row(0, owner: 18), row(0, layer: 1), row(0, alpha: 0)]
  return FrontWindow.number(for: pid, in: skipped + [row(12), behind]) == 12
    && FrontWindow.number(for: pid, in: [behind, row(12)]) == 99
    && FrontWindow.number(for: pid, in: skipped) == nil
    && FrontWindow.number(for: 0, in: [row(1, owner: 0)]) == nil
}

if CommandLine.arguments.count == 2, ["--id-tests", "--self-test"].contains(CommandLine.arguments[1]) {
  let valid = checkWindowNumbers()
  print("window-number-tests", valid ? "PASS" : "FAILED", separator: "\t")
  if !valid { exit(1) }
  if CommandLine.arguments[1] == "--id-tests" { exit(0) }
}

// The observer never activates itself. Only inspect the dedicated test app
// that launched this process, using the same resolver that the IME uses.
private let probeID = "org.gureum.window-check"
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--observe-parent",
  let expected = CGWindowID(CommandLine.arguments[2])
{
  let pid = getppid()
  guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == probeID else { exit(2) }
  let result = FrontWindow.current(for: probeID)
  if let result {
    guard result.pid == pid && result.id == expected else { exit(1) }
    guard FrontWindow.current(for: probeID + ".other") == nil else { exit(1) }
    exit(0)
  }
  exit(2)
}

private func observeFromChild(_ number: CGWindowID) -> Int32 {
  guard Bundle.main.bundleIdentifier == probeID else { return 2 }
  let observer = Process()
  observer.executableURL = Bundle.main.executableURL
  observer.arguments = ["--observe-parent", String(number)]
  do { try observer.run() } catch { return 1 }
  observer.waitUntilExit()
  return observer.terminationStatus
}

guard Array(CommandLine.arguments.dropFirst()) == ["--self-test"] else {
  print("Usage: window-check --id-tests (no windows) or --self-test (opens three test windows)")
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
  var crossMatched = 0, crossSkipped = 0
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
    let ids = windows.compactMap { CGWindowID(exactly: $0.windowNumber) }
    guard ids.count == windows.count, Set(ids).count == windows.count, !ids.contains(kCGNullWindowID),
      let number = CGWindowID(exactly: window.windowNumber)
    else {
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

    switch observeFromChild(number) {
    case 0: crossMatched += 1
    case 2: crossSkipped += 1
    default:
      print("window-process\t\(label)\tFAIL")
      failed += 1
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

  let processResult = crossMatched == visits ? "PASS" : (crossMatched + crossSkipped == visits ? "SKIP" : "FAIL")
  print("window-process\t\(processResult)\t\(crossMatched)/\(visits) matching frontmost app, PID and window ID\t\(crossSkipped) unavailable")
  let cgResult = matched == visits ? "PASS" : (matched + unavailable == visits ? "SKIP" : "FAIL")
  print("window-key\t\(keyCount == visits ? "PASS" : "SKIP")\t\(keyCount)/\(visits) key windows")
  print("window-cg\t\(cgResult)\t\(matched)/\(visits) matching IDs\t\(unavailable) unavailable")
  print("window-check\t\(passed) AppKit/policy checks passed\t\(failed) failures")
  return failed == 0 ? 0 : 1
}

exit(MainActor.assumeIsolated { probe() })
