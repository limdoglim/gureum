// Use a separate PID, one known temporary document and process-directed events only.
import AppKit
import ApplicationServices
import Carbon

private let editorID = "com.apple.TextEdit"
private let editorURL = URL(fileURLWithPath: "/System/Applications/TextEdit.app")

private func currentMode() -> String? {
  guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
    let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
  else { return nil }
  return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
}

private func enabled(_ id: String) -> Bool {
  let filter = [kTISPropertyInputSourceID: id] as CFDictionary
  guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() else {
    return false
  }
  return CFArrayGetCount(sources) > 0
}

// Preview defaults are registered inside the IME, not necessarily persisted on disk.
// An explicitly cleared or malformed shortcut must never be replaced with the default.
struct LayoutSettings {
  let match: CGEventFlags?
  let protectShiftSpace: Bool
  let usesShortcutDefault: Bool
  let layoutsMatch: Bool

  init(_ options: Options, stored: [String: Any]) {
    let edition = options.edition
    let toggle = stored["InputModeExchangeKey"] as? [String: Any]
    let useDefault = edition == .preview && stored["InputModeExchangeKey"] == nil
    let rightKey = (stored["RightToggleKey"] as? NSNumber)?.intValue ?? 0
    usesShortcutDefault = useDefault && options.shortcut == .shiftSpace
    protectShiftSpace =
      (stored["ProtectShiftSpace"] as? NSNumber)?.boolValue ?? (edition == .preview)
    match = Preflight.shortcutFlags(
      options.shortcut, rightKey: rightKey,
      code: useDefault ? kVK_Space : (toggle?["keyCode"] as? NSNumber)?.intValue,
      mods: useDefault
        ? CGEventFlags.maskShift.rawValue : (toggle?["modifier"] as? NSNumber)?.uint64Value)
    layoutsMatch =
      (stored["LastHangulInputMode"] as? String ?? edition.korean) == edition.korean
      && (stored["LastRomanInputMode"] as? String ?? edition.english) == edition.english
  }
}

struct Preflight {
  let settings: LayoutSettings
  let checks: [String: Bool]
  var flags: CGEventFlags { settings.match ?? [] }
  var ready: Bool { checks.values.allSatisfy { $0 } }

  static func shortcutFlags(
    _ shortcut: Options.Shortcut, rightKey: Int, code: Int?, mods: UInt64?
  ) -> CGEventFlags? {
    switch shortcut {
    case .shiftSpace:
      return code == kVK_Space && mods == CGEventFlags.maskShift.rawValue ? .maskShift : nil
    case .f18:
      // The optional right-Command helper emits unmodified F18 on the patched IME.
      if rightKey == -18 { return [] }
      guard code == kVK_F18 else { return nil }
      if mods == 0 { return [] }
      return mods == CGEventFlags.maskSecondaryFn.rawValue ? .maskSecondaryFn : nil
    }
  }

  init(_ options: Options) {
    let edition = options.edition
    let stored = UserDefaults.standard.persistentDomain(forName: edition.suite) ?? [:]
    settings = LayoutSettings(options, stored: stored)
    // These checks do not request TCC permission, change input sources or open TextEdit.
    checks = [
      "accessibility": AXIsProcessTrusted(),
      "post_events": CGPreflightPostEventAccess(),
      "textedit_installed": Bundle(url: editorURL)?.bundleIdentifier == editorID,
      "textedit_not_running": NSRunningApplication.runningApplications(
        withBundleIdentifier: editorID
      ).isEmpty,
      "gureum_han2_enabled": enabled(edition.korean),
      "gureum_qwerty_enabled": enabled(edition.english),
      "qwerty_selected": currentMode() == edition.english,
      "gureum_shortcut_matches": settings.match != nil,
      "last_layouts_match": settings.layoutsMatch,
    ]
  }
}

private func read(_ item: AXUIElement, _ attribute: String) throws -> CFTypeRef {
  var result: CFTypeRef?
  guard AXUIElementCopyAttributeValue(item, attribute as CFString, &result) == .success,
    let result
  else { throw Stop("accessibility_read_failed") }
  return result
}

private func element(_ item: AXUIElement, _ attribute: String) throws -> AXUIElement {
  let value = try read(item, attribute)
  guard CFGetTypeID(value) == AXUIElementGetTypeID() else { throw Stop("unexpected_element") }
  return value as! AXUIElement
}

private func rangeValue(_ offset: Int, _ length: Int) throws -> AXValue {
  var range = CFRange(location: offset, length: length)
  guard let value = AXValueCreate(.cfRange, &range) else { throw Stop("range_failed") }
  return value
}

private func openEditor(_ document: URL) throws -> NSRunningApplication {
  let config = NSWorkspace.OpenConfiguration()
  config.createsNewApplicationInstance = true
  config.allowsRunningApplicationSubstitution = false
  config.addsToRecentItems = false
  config.arguments = ["-ApplePersistenceIgnoreState", "YES"]
  let semaphore = DispatchSemaphore(value: 0)
  var opened: NSRunningApplication?
  NSWorkspace.shared.open([document], withApplicationAt: editorURL, configuration: config) {
    app, error in
    if error == nil { opened = app }
    semaphore.signal()
  }
  let deadline = Date(timeIntervalSinceNow: 12)
  while semaphore.wait(timeout: .now()) != .success {
    guard Date() < deadline else { throw Stop("launch_timeout") }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
  }
  guard let app = opened, app.bundleIdentifier == editorID, app.processIdentifier > 1,
    app.bundleURL?.resolvingSymlinksInPath() == editorURL.resolvingSymlinksInPath()
  else { throw Stop("unexpected_application") }
  RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
  return app
}

private final class Session {
  private let edition: Edition
  private let app: NSRunningApplication
  private let application: AXUIElement
  private let system = AXUIElementCreateSystemWide()
  private let document: URL
  private let window: AXUIElement
  private let field: AXUIElement
  private let eventSource: CGEventSource
  private let toggleCode: CGKeyCode
  private let toggleFlags: CGEventFlags
  private var offset: Int

  init(_ options: Options, flags: CGEventFlags) throws {
    edition = options.edition
    guard let source = CGEventSource(stateID: .privateState) else {
      throw Stop("event_source_failed")
    }
    eventSource = source
    toggleCode = CGKeyCode(options.shortcut == .shiftSpace ? kVK_Space : kVK_F18)
    toggleFlags = flags
    let id = UUID().uuidString
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gureum-check-" + id)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    let file = folder.appendingPathComponent("Gureum-" + id + ".txt")
    let marker = "GUREUM TEST " + id + "\n"
    try Data(marker.utf8).write(to: file, options: .withoutOverwriting)
    document = file.resolvingSymlinksInPath()
    offset = marker.utf16.count
    app = try openEditor(file)
    application = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(application, 0.3)
    AXUIElementSetMessagingTimeout(system, 0.3)
    window = try element(application, kAXFocusedWindowAttribute)
    field = try element(application, kAXFocusedUIElementAttribute)
    AXUIElementSetMessagingTimeout(window, 0.3)
    AXUIElementSetMessagingTimeout(field, 0.3)
    try guardFocus()
    guard currentMode() == edition.english, try count() == offset,
      try substring(0, offset) == marker
    else { throw Stop("initial_document_or_mode_mismatch") }
    try guardFocus()
    guard
      AXUIElementSetAttributeValue(
        field, kAXSelectedTextRangeAttribute as CFString,
        try rangeValue(offset, 0)) == .success
    else { throw Stop("cannot_place_caret") }
  }

  // Fail closed. Never send to the frontmost app, to an existing TextEdit PID or via a global tap.
  private func guardFocus() throws {
    var front: pid_t = 0
    guard !app.isTerminated,
      AXUIElementGetPid(try element(system, kAXFocusedApplicationAttribute), &front) == .success,
      front == app.processIdentifier,
      let windows = try read(application, kAXWindowsAttribute) as? [AXUIElement],
      windows.count == 1, CFEqual(windows[0], window),
      CFEqual(try element(application, kAXFocusedWindowAttribute), window),
      let path = try read(window, kAXDocumentAttribute) as? String,
      let url = URL(string: path), url.isFileURL, url.resolvingSymlinksInPath() == document,
      CFEqual(try element(application, kAXFocusedUIElementAttribute), field),
      CFEqual(try element(field, kAXWindowAttribute), window),
      (try read(field, kAXRoleAttribute) as? String) == kAXTextAreaRole
    else { throw Stop("lost_focus_or_document") }
  }

  private func count() throws -> Int {
    guard let number = try read(field, kAXNumberOfCharactersAttribute) as? NSNumber else {
      throw Stop("no_character_count")
    }
    return number.intValue
  }

  private func substring(_ start: Int, _ length: Int) throws -> String {
    if length == 0 { return "" }
    var result: CFTypeRef?
    guard
      AXUIElementCopyParameterizedAttributeValue(
        field, kAXStringForRangeParameterizedAttribute as CFString,
        try rangeValue(start, length), &result
      ) == .success, let value = result as? String
    else { throw Stop("range_read_failed") }
    return value
  }

  private func ensureCaret() throws {
    try guardFocus()
    let selection = try read(field, kAXSelectedTextRangeAttribute)
    var caret = CFRange()
    guard CFGetTypeID(selection) == AXValueGetTypeID(),
      AXValueGetValue(selection as! AXValue, .cfRange, &caret),
      caret.location == offset, caret.length == 0, try count() == offset
    else { throw Stop("unexpected_caret_or_late_edit") }
  }

  // Only predefined synthetic key codes are passed here. Check the target again even for key-up.
  @discardableResult
  private func stroke(_ key: CGKeyCode, _ flags: CGEventFlags = []) throws -> UInt64 {
    var downAt: UInt64 = 0
    for down in [true, false] {
      guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: key, keyDown: down)
      else { throw Stop("event_creation_failed") }
      event.flags = flags
      try guardFocus()
      if down { downAt = DispatchTime.now().uptimeNanoseconds }
      event.postToPid(app.processIdentifier)
    }
    return downAt
  }

  private func wait(until target: UInt64) throws {
    while true {
      let now = DispatchTime.now().uptimeNanoseconds
      if now >= target { return }
      let remaining = target - now
      Thread.sleep(forTimeInterval: Double(min(remaining, 10_000_000)) / 1e9)
      if remaining > 10_000_000 { try guardFocus() }
    }
  }

  private func pause(_ ms: Int) throws {
    try wait(until: DispatchTime.now().uptimeNanoseconds + UInt64(ms) * 1_000_000)
  }

  func sample(_ direction: Direction, gap: Int, bucket: inout Bucket) throws {
    let toKO = direction == .enToKo
    try ensureCaret()
    guard currentMode() == (toKO ? edition.english : edition.korean) else {
      throw Stop("wrong_start_mode")
    }
    if !toKO {
      // Leave 간 marked to test committing the final syllable while switching.
      for key in [kVK_ANSI_R, kVK_ANSI_K, kVK_ANSI_S] {
        try stroke(CGKeyCode(key))
        try pause(15)
      }
    }
    let toggleAt = try stroke(toggleCode, toggleFlags)
    try wait(until: toggleAt + UInt64(gap) * 1_000_000)
    let firstAt = try stroke(CGKeyCode(toKO ? kVK_ANSI_R : kVK_ANSI_A))
    let remaining = toKO ? [kVK_ANSI_K, kVK_ANSI_S, kVK_Space] : [kVK_ANSI_B, kVK_Space]
    for key in remaining {
      try pause(15)
      try stroke(CGKeyCode(key))
    }
    try pause(100)
    try guardFocus()
    let end = try count()
    guard end >= offset, end - offset <= 16 else { throw Stop("unexpected_edit_size") }
    let sample = try substring(offset, end - offset)
    let correct = currentMode() == (toKO ? edition.korean : edition.english)
    bucket.record(text: sample, elapsedUS: Int((firstAt - toggleAt) / 1000), correctMode: correct)
    offset = end
    guard correct else { throw Stop("wrong_final_mode") }
    try ensureCaret()
  }
}

func measure(_ options: Options, flags: CGEventFlags, results: inout [Bucket]) throws {
  let session = try Session(options, flags: flags)
  // A slow, unscored pair checks that this OS delivers PID-directed key events through the IME.
  for direction in Direction.allCases {
    var probe = Bucket(direction: direction, requestedGap: 200)
    try session.sample(direction, gap: 200, bucket: &probe)
    guard probe.counts["exact"] == 1 else { throw Stop("slow_probe_failed") }
  }
  for gap in options.gaps {
    let start = results.count
    results.append(contentsOf: Direction.allCases.map { Bucket(direction: $0, requestedGap: gap) })
    for _ in 0..<options.trials {
      try autoreleasepool {
        for (i, direction) in Direction.allCases.enumerated() {
          try session.sample(direction, gap: gap, bucket: &results[start + i])
        }
      }
    }
  }
}
