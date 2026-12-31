import AppKit
import Carbon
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
  var senderStatus: String { direct.sender.status(direct: direct.state) }
  private var directEnabled: Bool { Configuration.shared.bool(forKey: "PreviewDirectCaps") }
  private var enabled: Bool { !directEnabled && Configuration.shared.bool(forKey: Self.preference) }

  func directStatus() -> String {
    direct.update(enabled: directEnabled)
    return direct.state
  }

  private(set) var generation: UInt64 = 0

  var selected: String? {
    TISCopyCurrentKeyboardInputSource()?.takeRetainedValue().identifier
  }

  var visibleMode: String? {
    guard !IsSecureEventInputEnabled(), let id = selected, id != Self.abc, handles(id)
    else { return nil }
    return id
  }

  private func source(_ layout: GureumInputSource) -> TISInputSource? {
    TISInputSource.sources(
      withProperties: [kTISPropertyInputSourceID as String: layout.rawValue] as NSDictionary,
      includeAllInstalled: false
    )?.first { $0.enabled && $0.identifier == layout.rawValue }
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
  }

  @objc private func preferenceChanged(_ notice: Notification) {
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
    direct.sender.invalidate()
    direct.checkContext()
  }

  @objc private func changed(_ notice: Notification) {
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
