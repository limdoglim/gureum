import AppKit
import Carbon
import InputMethodKit
import os.log

private func capsProbe(_ message: @autoclosure () -> String) {
  #if GUREUM_CAPS_PROBE
    os_log("GureumCaps %{public}@", type: .default, message())
  #endif
}

/// Exactly one opt-in trigger (physical Caps Lock or legacy F19) shares
/// the same window checks and explicit TIS target across ABC and IMK.
final class PreviewCaps: NSObject {
  static let shared = PreviewCaps()
  static let preference = "PreviewCapsF19"
  static let abc = "com.apple.keylayout.ABC"
  private static let signature: OSType = 0x4752_4639  // GRF9
  private var held = false
  private var handler: EventHandlerRef?
  private var hotKey: EventHotKeyRef?
  private(set) var warning: String?
  private let direct = DirectCaps()
  var holdingCaps: Bool { held || direct.holdingCaps }
  private var focusEpoch: UInt64 = 0
  private var focusTimer: Timer?
  private var selectionTask: Process?
  var senderStatus: String { direct.sender.status(direct: direct.state) }
  private var directEnabled: Bool { Configuration.shared.bool(forKey: "PreviewDirectCaps") }
  private var enabled: Bool { !directEnabled && Configuration.shared.bool(forKey: Self.preference) }

  func directStatus() -> String {
    direct.update(enabled: directEnabled)
    return direct.state
  }

  private(set) var generation: UInt64 = 0
  weak var awaitingSelection: InputController?

  var selected: String? {
    TISCopyCurrentKeyboardInputSource()?.takeRetainedValue().identifier
  }

  // Use one retained source for both properties. An unavailable TIS record
  // is inconclusive, while secure input and known native sources bypass IMK.
  var inputSelection: (mode: String?, bypass: Bool) {
    guard !IsSecureEventInputEnabled() else { return (nil, true) }
    guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
    else { return (nil, false) }
    let id = source.identifier
    let mode = Self.visibleMode(
      source: id, mode: source.property(forKey: kTISPropertyInputModeID as String) as? String)
    let foreign =
      !id.isEmpty && id != GureumInputSource.han2.rawValue
      && id != GureumInputSource.qwerty.rawValue && id != Self.parent
    return (mode, foreign)
  }

  private static let parent = "org.youknowone.inputmethod.Gureum.preview"
  var visibleMode: String? { inputSelection.mode }

  static func visibleMode(source: String, mode: String?) -> String? {
    let en = GureumInputSource.qwerty.rawValue
    let ko = GureumInputSource.han2.rawValue
    if source == parent {
      return mode == ko || mode == en ? mode : nil
    }
    guard source == en || source == ko else { return nil }
    // Never infer a mode from an underlying ABC layout or a foreign IME.
    if mode == en || mode == ko, source != mode { return nil }
    return source
  }

  private func source(_ layout: GureumInputSource) -> TISInputSource? {
    TISInputSource.sources(
      withProperties: [kTISPropertyInputSourceID as String: layout.rawValue] as NSDictionary,
      includeAllInstalled: false
    )?.first { $0.enabled && $0.identifier == layout.rawValue }
  }

  // During activateServer the client is still establishing its text session.
  // Route this change through that session, not a global TIS call made inside
  // the activation callback. Actual keyDown still has the synchronous path.
  func selectActivatedMode(
    _ mode: String, from previous: String, window: FrontWindow, client: IMKTextInput
  ) {
    guard mode != previous, !holdingCaps, client.bundleIdentifier() == window.bundle,
      let layout = GureumInputSource(rawValue: mode), layout == .qwerty || layout == .han2,
      source(layout) != nil, FrontWindow.current(for: window.bundle) == window,
      visibleMode == previous
    else { return }
    client.selectMode(mode)
  }

  // IMK may first bind an editor inside its first keyDown. A selectMode
  // request to that client can be applied only after it has returned, leaving
  // half a syllable in the previous layout. Select only an enabled Preview
  // layout, rechecking both the actual source and focused window first.
  func selectWindowMode(
    _ mode: String, from previous: String, window: FrontWindow, client: IMKTextInput
  ) {
    guard client.bundleIdentifier() == window.bundle else { return }
    guard mode != previous, let layout = GureumInputSource(rawValue: mode),
      layout == .han2 || layout == .qwerty, let target = source(layout),
      FrontWindow.current(for: window.bundle) == window, visibleMode == previous
    else { return }
    _ = TISSelectInputSource(target)
  }

  // Used without an IMK client only after the same foreground window has
  // been observed twice. No cross-process editor calls, keystrokes or AX.
  func preselect(_ mode: String, from previous: String, window: FrontWindow) -> Bool {
    let en = GureumInputSource.qwerty.rawValue
    let ko = GureumInputSource.han2.rawValue
    guard (previous == ko && mode == en) || (previous == en && mode == ko),
      selectionTask?.isRunning != true, FrontWindow.current(for: window.bundle) == window,
      visibleMode == previous, !holdingCaps
    else { return false }
    let task = Process()
    task.executableURL = Bundle.main.bundleURL.appendingPathComponent(
      "Contents/Helpers/GureumFocus")
    task.arguments = [
      String(window.pid), String(window.id), previous == en ? "en" : "ko",
      String(ProcessInfo.processInfo.systemUptime),
      String(CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)),
      String(CGEventSource.counterForEventType(.combinedSessionState, eventType: .flagsChanged)),
      String(CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)),
    ]
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    do {
      try task.run()
      selectionTask = task
      // Launch is not confirmation. The input method observes the actual TIS
      // change and can still restore synchronously if the first key wins.
      return true
    } catch { return false }
  }

  private func checkFocus() {
    guard !holdingCaps, WindowModeSettings.enabled, let previous = visibleMode,
      let app = NSWorkspace.shared.frontmostApplication,
      let bundle = app.bundleIdentifier, bundle != JumpSender.viewer,
      let key = FrontWindow.current(for: bundle), key.pid == app.processIdentifier,
      WindowModes.shared.canStage(key)
    else { return }
    let epoch = focusEpoch
    let press = generation
    // A TIS selection can call back into the input method on its main
    // dispatch queue. Don't occupy that queue while waiting for the reply.
    let confirm = Timer(timeInterval: 0.035, repeats: false) { [weak self] _ in
      guard let self, self.focusEpoch == epoch else { return }
      WindowModes.shared.stageFocus(key, from: previous, generation: press)
    }
    RunLoop.main.add(confirm, forMode: .common)
  }

  // Per-document restoration can post several notifications for one change.
  // Let them settle, then verify both the source and the window again.
  private func focusHint() {
    focusEpoch &+= 1
    let epoch = focusEpoch
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(22)) { [weak self] in
      guard let self, self.focusEpoch == epoch else { return }
      self.checkFocus()
    }
  }

  func start() {
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(focusChanged(_:)),
      name: NSWorkspace.didActivateApplicationNotification, object: nil)
    let center = DistributedNotificationCenter.default()
    for name in [
      kTISNotifySelectedKeyboardInputSourceChanged, kTISNotifyEnabledKeyboardInputSourcesChanged,
    ] {
      center.addObserver(
        self, selector: #selector(changed(_:)),
        name: Notification.Name(name! as String), object: nil,
        suspensionBehavior: .deliverImmediately)
    }
    center.addObserver(
      self, selector: #selector(preferenceChanged(_:)),
      name: Notification.Name("org.youknowone.Gureum.preview.CapsChanged"), object: nil,
      suspensionBehavior: .deliverImmediately)
    direct.update(enabled: directEnabled)
    refresh()
    // A same-app click or Cmd+` may not activate IMK or send a TIS notice.
    // Check only after navigation. No event tap, key values or window titles.
    let timer = Timer(timeInterval: 0.18, repeats: true) { [weak self] _ in
      guard let self, !IsSecureEventInputEnabled(), WindowModeSettings.enabled,
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseUp)
          < 0.28
          || CGEventSource.secondsSinceLastEventType(
            .combinedSessionState, eventType: .flagsChanged) < 0.28
      else { return }
      self.checkFocus()
    }
    timer.tolerance = 0.04
    focusTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  @objc private func preferenceChanged(_ notice: Notification) {
    focusEpoch &+= 1
    // A notification cannot set a preference or switch the input source.
    _ = Configuration.shared.synchronize()
    warning = nil
    WindowModes.shared.cancelShortcutEntry()
    // Only a fresh explicit opt-in can authorize a system permission prompt.
    let prefs = Configuration.shared
    let token = notice.object as? String
    let request =
      directEnabled && token != nil && token == prefs.string(forKey: "DirectCapsRequest")
    if request {
      prefs.removeObject(forKey: "DirectCapsRequest")
      _ = prefs.synchronize()
    }
    if let token, UUID(uuidString: token) != nil,
      token == prefs.string(forKey: "JumpControlRequest")
    {
      prefs.removeObject(forKey: "JumpControlRequest")
      if prefs.synchronize(), directEnabled, prefs.bool(forKey: "PreviewJumpNative") {
        _ = JumpControl.trusted(prompt: true)
      }
    }
    if directEnabled { unregister() }
    direct.sender.invalidate(reset: true)
    direct.cancelHold()
    direct.update(enabled: directEnabled, request: request)
    refresh()
  }

  @objc private func focusChanged(_ notice: Notification) {
    awaitingSelection?.endSelection()
    direct.sender.invalidate()
    direct.checkContext()
    focusHint()
  }

  @objc private func changed(_ notice: Notification) {
    let selection = notice.name.rawValue == kTISNotifySelectedKeyboardInputSourceChanged as String
    let press = generation
    DispatchQueue.main.async { [weak self] in
      guard let self, self.generation == press else { return }
      self.updateSource(selection: selection)
    }
  }

  private func updateSource(selection: Bool) {
    // TIS may catch up and move again before the first key or IMK report.
    // This acknowledgement must not change the hardware hold generation.
    if selection {
      awaitingSelection?.selectionChanged(visibleMode)
      WindowModes.shared.selectionNotice(visibleMode)
      focusHint()
    }
    direct.checkContext()
    refresh()
  }

  private func register() -> Bool {
    if hotKey != nil { return true }
    if handler == nil {
      let specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
        EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
      }
      let status = InstallEventHandler(
        GetApplicationEventTarget(),
        { _, event, _ in
          var key = EventHotKeyID()
          guard let event,
            GetEventParameter(
              event, EventParamName(kEventParamDirectObject),
              EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
              == noErr,
            key.signature == PreviewCaps.signature, key.id == 1
          else { return OSStatus(eventNotHandledErr) }
          let caps = PreviewCaps.shared
          if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            caps.held = false
          } else if !caps.held {
            caps.held = true
            caps.pressed()
          }
          return noErr
        }, specs.count, specs, nil, &handler)
      guard status == noErr else {
        warning = "F19 처리기를 시작할 수 없습니다"
        return false
      }
    }
    let status = RegisterEventHotKey(
      UInt32(kVK_F19), 0,
      EventHotKeyID(signature: Self.signature, id: 1), GetApplicationEventTarget(),
      OptionBits(kEventHotKeyExclusive), &hotKey)
    capsProbe("register \(status)")
    guard status == noErr, hotKey != nil else {
      warning = "F19 등록 실패 · 시스템의 이전 입력 소스 단축키를 확인하세요"
      return false
    }
    warning = nil
    return true
  }

  private func unregister() {
    if let hotKey, UnregisterEventHotKey(hotKey) == noErr {
      self.hotKey = nil
      held = false
    }
  }

  private func refresh() {
    capsProbe(
      "refresh enabled \(enabled) abc \(selected == Self.abc) layouts \(source(.han2) != nil),\(source(.qwerty) != nil)"
    )
    guard enabled, let id = selected, handles(id) else {
      unregister()
      return
    }
    guard source(.han2) != nil, source(.qwerty) != nil else {
      unregister()
      warning = "구름 미리보기 두벌식과 쿼티를 모두 추가하세요"
      return
    }
    _ = register()
  }

  private func handles(_ id: String) -> Bool {
    id == Self.abc || id == GureumInputSource.han2.rawValue
      || id == GureumInputSource.qwerty.rawValue
  }

  var lockStatus: String { direct.lockStatus }
  func inputBegan() -> Bool? { direct.inputBegan() }

  private func pressed() {
    guard hotKey != nil, enabled else { return }
    _ = switchLayout()
  }

  func directPressed() -> (FrontWindow, String, String)? {
    guard directEnabled else { return nil }
    return switchLayout()
  }

  private func switchLayout() -> (FrontWindow, String, String)? {
    capsProbe("pressed ABC \(selected == Self.abc) secure \(IsSecureEventInputEnabled())")
    guard !IsSecureEventInputEnabled(), let id = selected, handles(id),
      let korean = source(.han2), let english = source(.qwerty),
      let window = FrontWindow.current(
        for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    else { return nil }
    let target = id == korean.identifier ? english : korean
    let destination = target.identifier
    guard select(target, from: id, window: window) else { return nil }
    return (window, id, destination)
  }

  func restore(_ id: String, from: String, window: FrontWindow) -> Bool {
    guard directEnabled, handles(id), selected == from,
      let original = TISInputSource.sources(
        withProperties: [kTISPropertyInputSourceID as String: id] as NSDictionary,
        includeAllInstalled: false
      )?.first(where: { $0.enabled && $0.identifier == id }),
      FrontWindow.current(for: window.bundle) == window
    else { return false }
    return select(original, from: from, window: window)
  }

  private func select(_ target: TISInputSource, from: String, window: FrontWindow) -> Bool {
    guard !IsSecureEventInputEnabled(), selected == from else { return false }
    // IMK activation can be synchronous. Preserve this explicit choice
    // even when the window was last used in English.
    generation &+= 1
    if target.identifier == Self.abc {
      WindowModes.shared.cancelShortcutEntry()
    } else {
      WindowModes.shared.beginShortcutEntry(
        window,
        mode: target.identifier == GureumInputSource.han2.rawValue ? .korean : .english)
    }
    let status = TISSelectInputSource(target)
    capsProbe("select \(status) matched \(selected == target.identifier)")
    if status != noErr {
      WindowModes.shared.cancelShortcutEntry()
      warning = "자판 선택 실패 · 입력 소스를 확인하세요"
      NSSound.beep()
    }
    refresh()
    return status == noErr
  }
}
