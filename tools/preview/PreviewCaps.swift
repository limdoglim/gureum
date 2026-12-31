import AppKit
import Carbon
import os.log

private func capsProbe(_ message: @autoclosure () -> String) {
  #if GUREUM_CAPS_PROBE
    os_log("GureumCaps %{public}@", type: .default, message())
  #endif
}

/// Karabiner maps Caps Lock to F19. Claim just this key on ABC; the IMK
/// client processes the same key locally once a Gureum layout is active.
final class PreviewCaps: NSObject {
  static let shared = PreviewCaps()
  static let preference = "PreviewCapsF19"
  static let abc = "com.apple.keylayout.ABC"
  private static let signature: OSType = 0x4752_4639  // GRF9
  private var handler: EventHandlerRef?
  private var hotKey: EventHotKeyRef?
  private(set) var warning: String?
  var enabled: Bool { Configuration.shared.bool(forKey: Self.preference) }

  private var selected: String? {
    TISCopyCurrentKeyboardInputSource()?.takeRetainedValue().identifier
  }

  private func source(_ layout: GureumInputSource) -> TISInputSource? {
    TISInputSource.sources(
      withProperties: [kTISPropertyInputSourceID as String: layout.rawValue] as NSDictionary,
      includeAllInstalled: false
    )?.first { $0.enabled && $0.identifier == layout.rawValue }
  }

  func start() {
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
    refresh()
  }

  @objc private func preferenceChanged(_ notice: Notification) {
    // A notification cannot set a preference or switch the input source.
    _ = Configuration.shared.synchronize()
    if !enabled { WindowModes.shared.cancelABCEntry() }
    refresh()
  }

  @objc private func changed(_ notice: Notification) {
    refresh()
  }

  private func register() -> Bool {
    if hotKey != nil { return true }
    if handler == nil {
      var spec = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard),
        eventKind: UInt32(kEventHotKeyPressed))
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
          PreviewCaps.shared.pressed()
          return noErr
        }, 1, &spec, nil, &handler)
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
    if let hotKey, UnregisterEventHotKey(hotKey) == noErr { self.hotKey = nil }
  }

  func toggle() {
    if enabled {
      Configuration.shared.set(false, forKey: Self.preference)
      warning = nil
      unregister()
      WindowModes.shared.cancelABCEntry()
      return
    }
    guard source(.han2) != nil, source(.qwerty) != nil else {
      warning = "구름 미리보기 두벌식과 쿼티를 모두 추가하세요"
      NSSound.beep()
      return
    }
    // Test exclusivity while the user is still in the input menu. Never
    // modify the system binding or another application's preferences.
    guard register() else {
      NSSound.beep()
      return
    }
    Configuration.shared.set(true, forKey: Self.preference)
    refresh()
  }

  private func refresh() {
    capsProbe("refresh enabled \(enabled) abc \(selected == Self.abc) layouts \(source(.han2) != nil),\(source(.qwerty) != nil)")
    guard enabled, selected == Self.abc else {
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

  private func pressed() {
    capsProbe("pressed ABC \(selected == Self.abc) secure \(IsSecureEventInputEnabled())")
    guard hotKey != nil, enabled, !IsSecureEventInputEnabled(), selected == Self.abc,
      let target = source(.han2), source(.qwerty) != nil,
      let bundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
      let window = FrontWindow.current(for: bundle),
      !IsSecureEventInputEnabled(), selected == Self.abc
    else { return }
    // IMK activation can be synchronous. Preserve this explicit choice
    // even when the window was last used in English.
    WindowModes.shared.beginABCEntry(window)
    let status = TISSelectInputSource(target)
    capsProbe("select \(status) matched \(selected == target.identifier)")
    if status != noErr {
      WindowModes.shared.cancelABCEntry()
      warning = "두벌식 선택 실패 · 입력 소스를 확인하세요"
      NSSound.beep()
    }
    refresh()
  }
}
