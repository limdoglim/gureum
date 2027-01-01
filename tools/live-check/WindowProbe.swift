// Standalone local QA app, never linked into the IME. No key injection,
// global event collection, defaults, file writes or external app inspection.
// Build via tools/live-check/build-window-probe.sh. Use separate physical or
// synthetic g, k, s and Space keystrokes in the focused trial field.
import AppKit
import Carbon

private enum Layout {
  static let base = "org.youknowone.inputmethod.Gureum.preview"
  static let en = base + ".qwerty"
  static let ko = base + ".han2"

  static func label(_ id: String?) -> String {
    switch id {
    case en: return "EN"
    case ko: return "KO"
    case base: return "Preview"
    case "com.apple.keylayout.ABC": return "ABC"
    case nil, "": return "-"
    default: return "Other"
    }
  }

  static func mode(_ source: TISInputSource) -> String {
    label(source.property(forKey: kTISPropertyInputModeID as String) as? String)
  }

  @MainActor static func current() -> TISInputSource? {
    guard !IsSecureEventInputEnabled() else { return nil }
    return TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
  }

  @MainActor static func preview(_ id: String) -> TISInputSource? {
    guard id == en || id == ko, !IsSecureEventInputEnabled() else { return nil }
    let query = [kTISPropertyInputSourceID as String: id] as NSDictionary
    return TISInputSource.sources(withProperties: query, includeAllInstalled: false)?
      .first { $0.enabled && $0.identifier == id }
  }
}

private enum Fixture {
  static let keys = [kVK_ANSI_G, kVK_ANSI_K, kVK_ANSI_S, kVK_Space]

  static func shortcut(from: String, to: String, inserted: Bool) -> String {
    if inserted { return "input inserted · Clear before g" }
    if (from == "KO" && to == "EN") || (from == "EN" && to == "KO") {
      return "switched"
    }
    return from == to && (from == "EN" || from == "KO") ? "unchanged" : "unknown"
  }

  static func classify(_ text: String, marked: Bool) -> String {
    switch (text, marked) {
    case ("ㅎ", true), ("ᄒ", true): return "Hangul ㅎ"
    case ("g", false): return "Latin g"
    case ("한 ", false): return "Hangul 한"
    case ("gks ", false): return "Latin gks"
    case ("", false): return "Empty"
    default: return "Other"
    }
  }
}

private enum Probe {
  static let query = Notification.Name("org.youknowone.Gureum.preview.ProbeQuery")
  static let reply = Notification.Name("org.youknowone.Gureum.preview.ProbeReply")
  static let trace = Notification.Name("org.youknowone.Gureum.preview.ProbeTrace")

  static func summary(_ note: Notification, nonce: String, window: Int) -> String? {
    guard note.name == reply, note.object as? String == nonce,
      let info = note.userInfo, info["window"] as? Int == window,
      let delegate = info["delegate"] as? String, ["Hangul", "Roman", "Other"].contains(delegate),
      let mode = info["mode"] as? String, ["ko", "en", "other"].contains(mode),
      let tis = info["tis"] as? String, ["ko", "en", "other"].contains(tis)
    else { return nil }
    return [delegate, mode, tis].joined(separator: "/")
  }
}

// Let AppKit and the active IME handle ordinary keyDown and composition.
// Ignore unrelated input and pasted data. Nothing is written to disk.
@MainActor private final class Field: NSTextView {
  weak var trial: Trial?
  var step = 0
  var sawMarked = false

  override func paste(_ sender: Any?) {}
  override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool
  { false }

  override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    if hasMarkedText() { sawMarked = true }
  }

  func reset() {
    inputContext?.discardMarkedText()
    string = ""
    step = 0
    sawMarked = false
  }

  override func keyDown(with event: NSEvent) {
    guard let trial, trial.ready, !event.isARepeat else { return }
    let flags = event.modifierFlags.intersection([.shift, .control, .command, .option])
    if event.keyCode == kVK_Space && flags == .shift {
      if step == 0 && string.isEmpty && !hasMarkedText() { trial.beforeShortcut() }
      super.keyDown(with: event)
      return
    }
    guard flags.isEmpty else { return }
    if step == Fixture.keys.count && event.keyCode == kVK_ANSI_G { reset() }
    guard step < Fixture.keys.count, Int(event.keyCode) == Fixture.keys[step] else { return }
    if step == 0 { trial.firstDown() }
    step += 1
    super.keyDown(with: event)
    trial.observe(step)
  }
}

@MainActor private final class Trial: NSObject, NSWindowDelegate {
  let window: NSWindow
  let field = Field(frame: .zero)
  let title = NSTextField(labelWithString: "")
  let status = NSTextField(labelWithString: "")
  let result = NSTextField(labelWithString: "")
  let imk = NSTextField(labelWithString: "")
  let layers = NSTextField(labelWithString: "")
  let notices = NSTextField(labelWithString: "")
  let bindings = NSTextField(labelWithString: "")
  let rows = (0..<7).map { _ in NSTextField(labelWithString: "") }
  let name: String
  weak var other: Trial?
  private var focusedAt = ProcessInfo.processInfo.systemUptime
  private var revision = 0
  private var first = "-"
  private let labels = ["Focus", "Live", "g down", "After g", "g +80ms", "Commit", "End +80ms"]
  private var changes: [String] = []
  private enum Phase: Int { case focus, first, commit, shortcut }
  private var pending: (nonce: String, phase: Phase, step: Int, start: TimeInterval)?
  private var replies = ["?", "?", "?", "?"]
  private var downs = ["?", "?", "?", "?"]
  private var traceSummary = ""

  private func renderTrace() {
    bindings.stringValue =
      "Bindings " + traceSummary + "   IMK downs F/S/g/end "
      + [downs[0], downs[3], downs[1], downs[2]].joined(separator: "/")
  }

  var ready: Bool {
    NSApp.isActive && window.isKeyWindow && window.firstResponder === field
      && window.windowNumber > 0
      && NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
      && !IsSecureEventInputEnabled()
  }

  init(_ name: String, origin: NSPoint, width: CGFloat, original: String) {
    self.name = name
    let height = 556.0
    window = NSWindow(
      contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    super.init()
    window.title = "WindowProbe " + name
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.delegate = self
    let content = window.contentView!
    let inner = width - 32
    func label(
      _ text: String, _ top: CGFloat, size: CGFloat = 12,
      mono: Bool = false, control target: NSTextField? = nil
    ) {
      let control = target ?? NSTextField(labelWithString: "")
      control.frame = NSRect(x: 16, y: height - top - 23, width: inner, height: 23)
      control.font =
        mono
        ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        : NSFont.systemFont(ofSize: size, weight: .medium)
      control.stringValue = text
      control.lineBreakMode = .byTruncatingTail
      content.addSubview(control)
    }
    func button(_ text: String, _ action: Selector, _ x: CGFloat, _ width: CGFloat, _ top: CGFloat)
    {
      let button = NSButton(title: text, target: self, action: action)
      button.frame = NSRect(x: x, y: height - top - 32, width: width, height: 32)
      button.setAccessibilityIdentifier(name + "." + text)
      button.setAccessibilityLabel(text)
      content.addSubview(button)
    }
    label("", 12, size: 15, control: title)
    label("g → k → s → Space     •     Shift + Space switches the active IME", 41)
    field.frame = NSRect(x: 16, y: height - 118, width: inner, height: 48)
    field.isRichText = false
    field.allowsUndo = false
    field.isAutomaticTextReplacementEnabled = false
    field.isAutomaticSpellingCorrectionEnabled = false
    field.isContinuousSpellCheckingEnabled = false
    field.isAutomaticTextCompletionEnabled = false
    field.isVerticallyResizable = false
    field.font = .systemFont(ofSize: 23)
    field.textContainerInset = NSSize(width: 8, height: 6)
    field.setAccessibilityLabel("Trial " + name)
    field.setAccessibilityIdentifier("Trial" + name)
    field.unregisterDraggedTypes()
    field.trial = self
    content.addSubview(field)
    window.initialFirstResponder = field
    let cell = inner / 4
    button("Preview EN", #selector(selectEN), 13, cell, 125)
    button("Preview KO", #selector(selectKO), 13 + cell, cell, 125)
    button("Clear", #selector(clearTrial), 13 + 2 * cell, cell, 125)
    button("Focus " + (name == "A" ? "B" : "A"), #selector(switchWindow), 13 + 3 * cell, cell, 125)
    label("Event     TIS      Mode     Context  Ready  Mark  Δms", 169, mono: true)
    for i in rows.indices {
      label(labels[i] + "    —", 194 + 24 * CGFloat(i), mono: true, control: rows[i])
      rows[i].setAccessibilityIdentifier(name + "." + labels[i])
    }
    label("First —     Marked —     Result —", 366, size: 13, control: result)
    label("Only g, k, s, Space and Shift + Space. Clear to retry.", 398, control: status)
    label("IMK delegate / mode / TIS @ms    •    ? means no matching reply", 424, size: 11)
    label("", 445, size: 10, mono: true, control: imk)
    imk.setAccessibilityIdentifier(name + ".IMK")
    renderReplies()
    label("", 463, size: 10, mono: true, control: layers)
    label("", 481, size: 10, mono: true, control: notices)
    label("", 497, size: 10, mono: true, control: bindings)
    label("Original source " + original, 512)
    button("Activate trial", #selector(activateTrial), width - 320, 145, 498)
    button("Restore & Quit", #selector(quit), width - 173, 160, 498)
    title.stringValue = name
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(receive(_:)),
      name: Probe.reply, object: nil, suspensionBehavior: .deliverImmediately)
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(receive(_:)),
      name: Probe.trace, object: nil, suspensionBehavior: .deliverImmediately)
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(selectionChanged(_:)),
      name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
      object: nil, suspensionBehavior: .deliverImmediately)
  }

  // Notification delivery can lag the source change. Only sample our own
  // foreground trial, never the notification payload or another app's source.
  @objc private func selectionChanged(_ note: Notification) {
    guard ready, let source = Layout.current() else { return }
    let elapsed = Int((ProcessInfo.processInfo.systemUptime - focusedAt) * 1000)
    changes.append(Layout.label(source.identifier) + "@\(elapsed)")
    changes = Array(changes.suffix(4))
    notices.stringValue = "TIS notices ms " + changes.joined(separator: "  ")
  }

  private func renderReplies() {
    imk.stringValue = "Focus " + replies[0] + "    g " + replies[1] + "    Space " + replies[2]
  }

  private func request(_ phase: Phase) {
    pending = nil
    replies[phase.rawValue] = "?"
    downs[phase.rawValue] = "?"
    renderTrace()
    renderReplies()
    guard ready else { return }
    let nonce = UUID().uuidString
    pending = (nonce, phase, field.step, ProcessInfo.processInfo.systemUptime)
    // Post outside keyDown, without waiting for the input method. Older
    // versions have no responder. Missing replies remain explicitly unknown.
    for delay in (phase == .focus ? [0, 70, 230, 500] : [0, 70, 230]) {
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
        guard let self, self.ready, self.pending?.nonce == nonce,
          self.pending?.step == self.field.step
        else { return }
        let info = ["pid": Int(getpid()), "window": self.window.windowNumber]
        DistributedNotificationCenter.default().postNotificationName(
          Probe.query, object: nonce, userInfo: info, deliverImmediately: true)
      }
    }
  }

  @objc private func receive(_ note: Notification) {
    if note.name == Probe.trace, let pending, ready, pending.step == field.step,
      note.object as? String == pending.nonce,
      note.userInfo?["window"] as? Int == window.windowNumber,
      let trace = note.userInfo?["trace"] as? String, trace.count <= 36,
      trace.allSatisfy({ "SAFBMRKENXVD ".contains($0) })
    {
      traceSummary = trace
      if let count = note.userInfo?["downs"] as? Int, count >= 0 {
        downs[pending.phase.rawValue] = String(count)
      }
      renderTrace()
      return
    }
    guard let pending, ready, pending.step == field.step,
      let value = Probe.summary(note, nonce: pending.nonce, window: window.windowNumber)
    else { return }
    self.pending = nil
    let elapsed = Int((ProcessInfo.processInfo.systemUptime - pending.start) * 1000)
    replies[pending.phase.rawValue] = value + "@\(elapsed)"
    if pending.phase == .shortcut { status.stringValue += " · " + value }
    renderReplies()
  }

  func snapshot(_ index: Int) {
    let state = ready
    if index == 1 {
      title.stringValue =
        "Window \(name)  #\(window.windowNumber)  ·  "
        + (state
          ? "Ready"
          : IsSecureEventInputEnabled()
            ? "Secure Input"
            : !NSApp.isActive ? "Background" : !window.isKeyWindow ? "Not key" : "Inactive")
    }
    let source = state ? Layout.current() : nil
    if index == 1 { layers.stringValue = "" }
    if index == 1, let source, [Layout.en, Layout.ko].contains(source.identifier) {
      title.stringValue += "  ·  " + source.localizedName
      // Diagnose only our own visible, normal-level surfaces. A window
      // sharing overlay can have a different number than its parent.
      let list =
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
      let own = list.filter { row in
        row[kCGWindowOwnerPID as String] as? Int == Int(getpid())
          && row[kCGWindowLayer as String] as? Int == 0
      }
      let front = FrontWindow.number(for: getpid(), in: own)
      layers.stringValue =
        "CG "
        + own.prefix(5).map { row -> String in
          let n = row[kCGWindowNumber as String] as? Int ?? 0
          let bounds = row[kCGWindowBounds as String] as? [String: Any]
          let w = (bounds?["Width"] as? NSNumber)?.intValue ?? 0
          let h = (bounds?["Height"] as? NSNumber)?.intValue ?? 0
          return "#\(n) \(w)x\(h)"
        }.joined(separator: "  ")
      title.stringValue +=
        front == CGWindowID(exactly: window.windowNumber) ? "  ·  CG OK" : "  ·  CG mismatch"
    }
    let context =
      state ? field.inputContext?.value(forKey: "selectedKeyboardInputSource") as? String : nil
    let elapsed = Int((ProcessInfo.processInfo.systemUptime - focusedAt) * 1000)
    let fields = [
      labels[index], Layout.label(source?.identifier), source.map(Layout.mode) ?? "-",
      Layout.label(context), state ? "yes" : "no", state && field.hasMarkedText() ? "yes" : "no",
    ]
    let line = zip(fields, [10, 9, 9, 9, 7, 6]).map {
      $0.padding(toLength: $1, withPad: " ", startingAt: 0)
    }.joined()
    rows[index].stringValue = line + (state ? String(elapsed) : "-")
  }

  func focus() {
    guard window.isKeyWindow else { return }
    _ = window.makeFirstResponder(field)
    revision += 1
    focusedAt = ProcessInfo.processInfo.systemUptime
    changes.removeAll()
    notices.stringValue = "TIS notices ms —"
    traceSummary = ""
    downs = ["?", "?", "?", "?"]
    snapshot(0)
    snapshot(1)
    request(.focus)
  }

  func windowDidBecomeKey(_ notification: Notification) { focus() }
  func windowDidResignKey(_ notification: Notification) { pending = nil }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    quit()
    return false
  }

  // A background launch can give the field AX focus without a key window.
  // Only request activation of our own app, on an explicit tester action.
  @objc func activateTrial() {
    guard !IsSecureEventInputEnabled() else { return }
    window.makeKeyAndOrderFront(nil)
    let requested = NSRunningApplication.current.activate(options: [.activateAllWindows])
    focus()
    if !ready {
      status.stringValue =
        requested
        ? "Click this field to finish activation" : "Click the trial window to activate it"
    }
  }

  @objc func switchWindow() { other?.window.makeKeyAndOrderFront(nil) }

  @objc func clearTrial() {
    _ = window.makeFirstResponder(field)
    guard ready else { return }
    revision += 1
    field.reset()
    pending = nil
    replies[1] = "?"
    replies[2] = "?"
    downs[1] = "?"
    downs[2] = "?"
    downs[3] = "?"
    renderTrace()
    renderReplies()
    first = "-"
    for i in 2..<rows.count { rows[i].stringValue = labels[i] + "    —" }
    result.stringValue = "First —     Marked —     Result —"
    status.stringValue = "Ready for g, k, s and Space"
    snapshot(1)
  }

  @objc func selectEN() { select(Layout.en) }
  @objc func selectKO() { select(Layout.ko) }

  func select(_ id: String) {
    _ = window.makeFirstResponder(field)
    guard ready, let source = Layout.preview(id), !field.hasMarkedText() else {
      status.stringValue = "Preview unavailable, secure input or marked text. Clear to retry."
      return
    }
    let result = TISSelectInputSource(source)
    status.stringValue = "Requested \(Layout.label(id)) · OSStatus \(result) · Check Live"
    snapshot(1)
  }

  @objc func quit() { NSApp.terminate(nil) }

  // A shortcut may reach the text view as a literal space before the IME
  // binds. Never silently clear the evidence or count it as a clean trial.
  func beforeShortcut() {
    let from = Layout.label(Layout.current()?.identifier)
    revision += 1
    let current = revision
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
      guard let self, self.ready, self.revision == current, self.field.step == 0 else { return }
      let to = Layout.label(Layout.current()?.identifier)
      let result = Fixture.shortcut(
        from: from, to: to, inserted: !self.field.string.isEmpty || self.field.hasMarkedText())
      self.status.stringValue = "Shift + Space @250ms · \(from) → \(to) · \(result)"
      self.request(.shortcut)
    }
  }

  func firstDown() {
    revision += 1
    pending = nil
    replies[1] = "?"
    replies[2] = "?"
    renderReplies()
    for i in 3..<rows.count { rows[i].stringValue = labels[i] + "    —" }
    first = "-"
    snapshot(2)
  }

  func observe(_ step: Int) {
    guard ready else { return }
    let current = revision
    func sample(delayed: Bool) {
      guard self.ready, self.revision == current, self.field.step == step else { return }
      let kind = Fixture.classify(self.field.string, marked: self.field.hasMarkedText())
      if step == 1 {
        if !delayed { self.first = kind }
        self.snapshot(delayed ? 4 : 3)
      } else if step == Fixture.keys.count {
        self.snapshot(delayed ? 6 : 5)
      }
      if delayed {
        let row = self.rows[step == 1 ? 4 : 6]
        row.stringValue += "  " + kind
        return
      }
      let marked = self.field.sawMarked ? "yes" : "no"
      let outcome = step == Fixture.keys.count ? kind : "…"
      self.result.stringValue = "First \(self.first)     Marked \(marked)     Result \(outcome)"
      self.status.stringValue =
        step == Fixture.keys.count ? "Complete · g starts the next trial" : "Key \(step) of 4"
    }
    sample(delayed: false)
    if step == 1 { request(.first) }
    if step == Fixture.keys.count { request(.commit) }
    // Catch a delayed IMK commit only while the same trial still owns focus.
    if step == 1 || step == Fixture.keys.count {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { sample(delayed: true) }
    }
  }
}

@main @MainActor private final class WindowProbe: NSObject, NSApplicationDelegate {
  let original: TISInputSource
  var trials: [Trial] = []

  init(original: TISInputSource) { self.original = original }

  static func main() {
    if CommandLine.arguments.dropFirst().first == "--self-test" {
      precondition(Layout.label(Layout.ko) == "KO" && Layout.label(Layout.en) == "EN")
      precondition(Layout.label("com.apple.keylayout.ABC") == "ABC")
      precondition(Layout.label("unknown") == "Other" && Layout.label(nil) == "-")
      precondition(Fixture.classify("ㅎ", marked: true) == "Hangul ㅎ")
      precondition(Fixture.classify("g", marked: false) == "Latin g")
      precondition(Fixture.classify("한 ", marked: false) == "Hangul 한")
      precondition(Fixture.classify("gks ", marked: false) == "Latin gks")
      precondition(Fixture.classify("gks ", marked: true) == "Other")
      precondition(Fixture.shortcut(from: "KO", to: "EN", inserted: false) == "switched")
      precondition(Fixture.shortcut(from: "EN", to: "KO", inserted: false) == "switched")
      precondition(Fixture.shortcut(from: "EN", to: "EN", inserted: false) == "unchanged")
      precondition(Fixture.shortcut(from: "-", to: "-", inserted: false) == "unknown")
      for target in ["EN", "KO"] {
        precondition(Fixture.shortcut(from: "EN", to: target, inserted: true).hasPrefix("input"))
      }
      let valid = Notification(
        name: Probe.reply, object: "sample",
        userInfo: ["delegate": "Hangul", "mode": "ko", "tis": "ko", "window": 23])
      precondition(Probe.summary(valid, nonce: "sample", window: 23) == "Hangul/ko/ko")
      precondition(Probe.summary(valid, nonce: "old", window: 23) == nil)
      precondition(Probe.summary(valid, nonce: "sample", window: 24) == nil)
      let bad = Notification(
        name: Probe.reply, object: "sample",
        userInfo: ["delegate": "unexpected", "mode": "ko", "tis": "ko", "window": 23])
      precondition(Probe.summary(bad, nonce: "sample", window: 23) == nil)
      print("WindowProbe classification checks passed")
      return
    }
    let app = NSApplication.shared
    guard let saved = Layout.current() else { return }
    let probe = WindowProbe(original: saved)
    app.delegate = probe
    _ = app.setActivationPolicy(.regular)
    withExtendedLifetime(probe) { app.run() }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    guard let frame = NSScreen.main?.visibleFrame else {
      NSApp.terminate(nil)
      return
    }
    let menu = NSMenu()
    let main = menu.addItem(withTitle: "WindowProbe", action: nil, keyEquivalent: "")
    let submenu = NSMenu()
    submenu.addItem(
      withTitle: "Restore & Quit", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    main.submenu = submenu
    NSApp.mainMenu = menu
    let width = min(550, floor((frame.width - 36) / 2))
    let anchor = NSPoint(x: frame.midX - width - 6, y: frame.midY - 290)
    for (index, name) in ["A", "B"].enumerated() {
      let origin = NSPoint(x: anchor.x + CGFloat(index) * (width + 12), y: anchor.y)
      let trial = Trial(
        name, origin: origin, width: width, original: Layout.label(original.identifier))
      trials.append(trial)
    }
    trials[0].other = trials[1]
    trials[1].other = trials[0]
    trials[1].window.orderFront(nil)
    trials[0].window.makeKeyAndOrderFront(nil)
    NSApp.activate()
    Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { for trial in self?.trials ?? [] { trial.snapshot(1) } }
    }
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    trials.first { $0.window.isKeyWindow }?.focus()
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    // Never change another active app's source or replace a foreign IME.
    guard sender.isActive, let current = Layout.current(),
      [Layout.base, Layout.en, Layout.ko].contains(current.identifier),
      current.identifier != original.identifier || Layout.mode(current) != Layout.mode(original)
    else { return .terminateNow }
    guard original.enabled, TISSelectInputSource(original) == noErr else {
      for trial in trials {
        trial.status.stringValue = "Restore failed. Choose the original source in the menu."
      }
      return .terminateCancel
    }
    return .terminateNow
  }
}
