import AppKit
import Carbon

enum Setup {
  static let version = Installer.version
  static let suite = "org.youknowone.Gureum.preview"
  static let bundle = "org.youknowone.inputmethod.Gureum.preview"
  static let installed = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Input Methods/GureumPreview.app")
  static let payload = Bundle.main.bundleURL.appendingPathComponent(
    "Contents/Resources/GureumPreview.app")

  enum Step: Int, CaseIterable {
    case install, layouts, switcher, test
    var title: String { ["입력기 설치", "자판 추가", "한영 전환", "직접 입력"][rawValue] }
    var icon: String { ["arrow.down.app", "keyboard", "capslock", "text.cursor"][rawValue] }
  }

  static func next(_ d: Diagnostics, caps: Bool, status: String = "off") -> Step {
    guard d.installedVersion == version else { return .install }
    guard d.han2, d.qwerty else { return .layouts }
    if caps && (!d.capsReady(status: status) || (!d.directEnabled && d.capsToF19 != true)) {
      return .switcher
    }
    return .test
  }

  enum Access: Equatable { case normal, permission, connection, keyboard }

  static func access(_ d: Diagnostics, status: String) -> Access {
    guard d.directEnabled, d.running, d.installedVersion == version else { return .normal }
    switch status {
    case "permission": return .permission
    case "failed": return .connection
    case "missing": return .keyboard
    default: return .normal
    }
  }

  static func needsAccessWarning(_ d: Diagnostics, sameIdentity: @autoclosure () -> Bool) -> Bool {
    d.installedVersion != nil && d.directEnabled && !sameIdentity()
  }

  static func setF19(_ enabled: Bool) throws {
    let d = Diagnostics.read()
    guard d.installedVersion == version, d.han2, d.qwerty else {
      throw SetupError("구름 미리보기 최신 버전과 두 자판을 먼저 확인하세요.")
    }
    if enabled {
      guard d.previousF19 != true else {
        throw SetupError("macOS에서 F19 단축키를 먼저 해제하세요.")
      }
      if !d.previewEnabled {
        var ref: EventHotKeyRef?
        guard
          RegisterEventHotKey(
            UInt32(kVK_F19), 0, EventHotKeyID(signature: 0x4753_4350, id: 1),
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref) == noErr, let ref
        else { throw SetupError("F19를 사용하는 앱이 있습니다. 다른 단축키를 해제한 뒤 다시 시도하세요.") }
        UnregisterEventHotKey(ref)
      }
    }
    guard let prefs = UserDefaults(suiteName: suite) else {
      throw SetupError("구름 설정을 열 수 없습니다.")
    }
    if enabled {
      prefs.set(false, forKey: "PreviewDirectCaps")
      prefs.removeObject(forKey: "DirectCapsRequest")
    }
    prefs.set(enabled, forKey: "PreviewCapsF19")
    guard prefs.synchronize() else { throw SetupError("설정을 저장하지 못했습니다. 다시 확인하세요.") }
    DistributedNotificationCenter.default().postNotificationName(
      Notification.Name("org.youknowone.Gureum.preview.CapsChanged"), object: nil,
      userInfo: nil, deliverImmediately: true)
  }

  static func setDirect(_ enabled: Bool) throws {
    let d = Diagnostics.read()
    guard !enabled || (d.installedVersion == version && d.han2 && d.qwerty && d.running) else {
      throw SetupError("먼저 구름을 실행하고 두 자판을 등록하세요.")
    }
    guard let prefs = UserDefaults(suiteName: suite) else {
      throw SetupError("구름 설정을 열 수 없습니다.")
    }
    // The installed input method, never the downloader, needs permission.
    let token = enabled ? UUID().uuidString : nil
    if enabled { prefs.set(false, forKey: "PreviewCapsF19") }
    prefs.set(token, forKey: "DirectCapsRequest")
    prefs.set(enabled, forKey: "PreviewDirectCaps")
    guard prefs.synchronize() else { throw SetupError("설정을 저장하지 못했습니다. 다시 확인하세요.") }
    DistributedNotificationCenter.default().postNotificationName(
      Notification.Name(suite + ".CapsChanged"), object: token,
      userInfo: nil, deliverImmediately: true)
  }

  @available(macOS 27.3, *)
  static func requestJumpControl() throws {
    let d = Diagnostics.read()
    guard d.running, d.directEnabled, d.installedVersion == version,
      let prefs = UserDefaults(suiteName: suite), prefs.bool(forKey: "PreviewJumpNative")
    else { throw SetupError("구름을 실행하고 Caps Lock 직접 전환과 Jump 원격 전환을 켜세요.") }
    let token = UUID().uuidString
    prefs.set(token, forKey: "JumpControlRequest")
    guard prefs.synchronize() else {
      prefs.removeObject(forKey: "JumpControlRequest")
      throw SetupError("권한 요청을 저장하지 못했습니다. 다시 시도하세요.")
    }
    DistributedNotificationCenter.default().postNotificationName(
      Notification.Name(suite + ".CapsChanged"), object: token,
      userInfo: nil, deliverImmediately: true)
  }

  static func openInputMonitoring() {
    openPrivacy("Privacy_ListenEvent")
  }

  static func openAccessibility() {
    openPrivacy("Privacy_Accessibility")
  }

  private static func openPrivacy(_ pane: String) {
    if !NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)!)
    {
      NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
  }

  // Use only macOS registration APIs. Approval and any Apple-owned dialogs stay with the user.
  static func register() throws {
    try Installer.validate(installed)
    guard TISRegisterInputSource(installed as CFURL) == noErr else {
      throw SetupError("등록을 시작하지 못했습니다. ‘키보드 설정 열기’에서 두 자판을 직접 추가해 보세요.")
    }
    for name in [bundle, bundle + ".qwerty", bundle + ".han2"] {
      let filter = [kTISPropertyInputSourceID: name] as CFDictionary
      guard
        let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
        let source = list.first
      else { throw SetupError("입력기가 아직 목록에 없습니다. 잠시 뒤 다시 시도하거나 키보드 설정에서 추가하세요.") }
      if TISEnableInputSource(source) != noErr {
        throw SetupError("시스템 설정에서 구름 미리보기 추가를 승인하고 다시 확인하세요.")
      }
    }
  }

  static func openKeyboard() {
    if !NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    {
      NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
  }

  static func exercise(_ text: String, selected: String, armed: Bool) -> Bool {
    armed && selected == bundle + ".han2" && text == "한 "
  }

  static func selfTest() {
    var d = Diagnostics()
    precondition(next(d, caps: true) == .install)
    for number in 1...19 {
      let previous = "1.13.3-preview.\(number)"
      let build = "113.3.\(number)"
      d.installedVersion = previous
      precondition(next(d, caps: true) == .install)
      precondition(Installer.accepts(previous, build: build, currentOnly: false))
      precondition(!Installer.accepts(previous, build: build, currentOnly: true))
      precondition(!Installer.accepts(previous, build: "113.3.20", currentOnly: false))
      precondition(!Installer.accepts(version, build: build, currentOnly: false))
    }
    precondition(Installer.accepts(version, build: "113.3.20", currentOnly: true))
    print("Preview 1–19 upgrade eligibility and Preview 20 payload version checks OK")
    d.installedVersion = version
    precondition(next(d, caps: true) == .layouts)
    d.han2 = true
    precondition(next(d, caps: true) == .layouts)
    d.qwerty = true
    precondition(next(d, caps: false) == .test)
    precondition(next(d, caps: true) == .switcher)
    d.readKarabiner(
      Data(
        #"{"profiles":[{"selected":true,"simple_modifications":[{"from":{"key_code":"caps_lock"},"to":[{"key_code":"f19"}]}]}]}"#
          .utf8))
    precondition(d.capsToF19 == true && !d.deviceSpecificCaps)
    var deviceOnly = d
    deviceOnly.readKarabiner(
      Data(
        #"""
        {"profiles":[
          {"selected":false,"simple_modifications":[{"from":{"key_code":"caps_lock"},"to":[{"key_code":"f19"}]}]},
          {"selected":true,"devices":[{"simple_modifications":[{"from":{"key_code":"caps_lock"},"to":[{"key_code":"f19"}]}]}]}
        ]}
        """#.utf8))
    precondition(deviceOnly.deviceSpecificCaps && deviceOnly.capsToF19 == nil)
    deviceOnly.directEnabled = true
    precondition(next(deviceOnly, caps: true, status: "listening") == .test)
    precondition(next(deviceOnly, caps: false, status: "missing") == .test)
    d.previewEnabled = true
    d.readShortcuts([
      "60": ["enabled": true, "value": ["parameters": [65535, 80, 8_388_608] as [NSNumber]]]
    ])
    precondition(d.previousF19 == true && next(d, caps: true) == .switcher)
    d.readShortcuts([
      "60": ["enabled": false, "value": ["parameters": [65535, 80, 8_388_608] as [NSNumber]]]
    ])
    precondition(d.previousF19 == false && next(d, caps: true) == .test)
    d.directEnabled = true
    d.previousF19 = true
    d.capsToF19 = nil
    d.previewEnabled = false
    for status in ["off", "permission", "failed", "missing"] {
      precondition(next(d, caps: true, status: status) == .switcher)
    }
    precondition(next(d, caps: true, status: "listening") == .test)
    precondition(access(d, status: "permission") == .normal)
    d.running = true
    precondition(access(d, status: "permission") == .permission)
    precondition(access(d, status: "missing") == .keyboard)
    precondition(access(d, status: "failed") == .connection)
    precondition(access(d, status: "listening") == .normal)
    precondition(needsAccessWarning(d, sameIdentity: false))
    precondition(!needsAccessWarning(d, sameIdentity: true))
    d.directEnabled = false
    precondition(access(d, status: "permission") == .normal)
    precondition(!needsAccessWarning(d, sameIdentity: false))
    precondition(!exercise("gks ", selected: bundle + ".han2", armed: true))
    precondition(!exercise("한 ", selected: "com.apple.keylayout.ABC", armed: true))
    precondition(!exercise("한 ", selected: bundle + ".han2", armed: false))
    precondition(exercise("한 ", selected: bundle + ".han2", armed: true))
    print("Setup flow, shortcut conflicts, mapping and input checks OK")
  }
}

struct SetupError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}
