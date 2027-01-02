import AppKit
import InputMethodKit

// Keep these in the executable even if its bundle has already been replaced.
private let previewVersion = "1.13.3-preview.21"
private let previewBuild = "113.3.21"

// InputMethodKit dispatches menu selectors to the active input controller.
// Keep the menu in sync even if a client asks for a new copy between events.
private final class PreviewDelegate: NSObject, NSApplicationDelegate, GureumApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    let config = Configuration.shared
    config.register(defaults: [
      ConfigurationName.inputModeExchangeKey: Configuration.convertShortcutToConfiguration(
        (.space, .shift)),
      ConfigurationName.rightToggleKey: 0,
      "ProtectShiftSpace": true,
      ConfigurationName.updateNotification: false,
    ])
    _ = InputMethodServer.shared
    previewWindows = WindowModeSettings.enabled
    previewRules = config.dictionary(forKey: "WindowModeRules") as? [String: String] ?? [:]
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(settingsChanged(_:)),
      name: Notification.Name("org.youknowone.Gureum.preview.SettingsChanged"),
      object: nil, suspensionBehavior: .deliverImmediately)
    PreviewCaps.shared.start()
    #if GUREUM_WINDOW_PROBE
      DistributedNotificationCenter.default().addObserver(
        self, selector: #selector(replyToProbe(_:)),
        name: Notification.Name("org.youknowone.Gureum.preview.ProbeQuery"),
        object: nil, suspensionBehavior: .deliverImmediately)
    #endif
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(replyIfReady(_:)),
      name: Notification.Name("org.youknowone.Gureum.preview.CheckReady"),
      object: nil, suspensionBehavior: .deliverImmediately)
  }

  #if GUREUM_WINDOW_PROBE
    @objc private func replyToProbe(_ note: Notification) {
      guard let nonce = note.object as? String, UUID(uuidString: nonce) != nil,
        let pid = note.userInfo?["pid"] as? Int, let process = pid_t(exactly: pid), process > 0,
        let number = note.userInfo?["window"] as? Int, let id = CGWindowID(exactly: number), id > 0
      else { return }
      let key = FrontWindow(bundle: "org.gureum.qa.WindowProbe", pid: process, id: id)
      if let count = WindowModes.shared.trialCount(key) {
        let trace = WindowModes.shared.trialSummary(key) ?? ""
        DistributedNotificationCenter.default().postNotificationName(
          Notification.Name("org.youknowone.Gureum.preview.ProbeTrace"), object: nonce,
          userInfo: ["window": number, "trace": trace, "downs": count], deliverImmediately: true)
      }
      guard let composer = WindowModes.shared.probe(key) else { return }
      func mode(_ id: String?) -> String {
        if id == GureumInputSource.han2.rawValue { return "ko" }
        if id == GureumInputSource.qwerty.rawValue { return "en" }
        return "other"
      }
      let delegate =
        composer.delegate is HangulComposer
        ? "Hangul" : (composer.delegate is RomanComposer ? "Roman" : "Other")
      DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("org.youknowone.Gureum.preview.ProbeReply"), object: nonce,
        userInfo: [
          "window": number, "mode": mode(composer.inputMode), "delegate": delegate,
          "tis": mode(PreviewCaps.shared.visibleMode),
        ], deliverImmediately: true)
    }
  #endif

  // The value is built into this executable. A replaced app's Info.plist
  // can already show the new version while the previous IMK is still live.
  @objc private func replyIfReady(_ note: Notification) {
    guard let nonce = note.object as? String, UUID(uuidString: nonce) != nil else { return }
    DistributedNotificationCenter.default().postNotificationName(
      Notification.Name("org.youknowone.Gureum.preview.Ready"), object: nonce,
      userInfo: [
        "pid": ProcessInfo.processInfo.processIdentifier, "version": previewVersion,
        "directCaps": PreviewCaps.shared.directStatus(),
        "capsLatch": PreviewCaps.shared.lockStatus,
        "jumpSender": PreviewCaps.shared.senderStatus,
      ],
      deliverImmediately: true)
  }

  private var previewWindows = true
  private var previewRules: [String: String] = [:]

  @objc private func settingsChanged(_ note: Notification) {
    let config = Configuration.shared
    _ = config.synchronize()
    let rules = config.dictionary(forKey: "WindowModeRules") as? [String: String] ?? [:]
    if previewWindows != WindowModeSettings.enabled {
      WindowModes.shared.reset()
    } else {
      for key in Set(rules.keys).union(previewRules.keys) where rules[key] != previewRules[key] {
        WindowModes.shared.reset(app: key)
      }
    }
    previewWindows = WindowModeSettings.enabled
    previewRules = rules
  }

  var menu: NSMenu! {
    let result = NSMenu()
    result.autoenablesItems = false
    result.addItem(
      withTitle: "환경설정…", action: #selector(InputController.previewSettings(_:)), keyEquivalent: "")
    result.addItem(
      withTitle: "현재 앱의 한영 설정…", action: #selector(InputController.previewApp(_:)),
      keyEquivalent: "")
    result.addItem(.separator())
    result.addItem(
      withTitle: "설정 도우미…", action: #selector(InputController.previewGuide(_:)), keyEquivalent: "")
    if let warning = PreviewCaps.shared.warning {
      result.addItem(withTitle: warning, action: nil, keyEquivalent: "").isEnabled = false
    }
    return result
  }
}

extension InputController {
  @objc func previewSettings(_ sender: Any) { showPreferences("keys") }
  @objc func previewGuide(_ sender: Any) { showPreferences("guide") }
  @objc func previewApp(_ sender: Any) {
    showPreferences("apps", target: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")
  }

  private func showPreferences(_ page: String, target: String = "") {
    // Reuse the new integrated window if it is already open. An old
    // downloaded assistant cannot take over the new settings menu.
    if let open = NSRunningApplication.runningApplications(
      withBundleIdentifier: "org.youknowone.Gureum.preview.setup"
    ).first(where: { app in
      guard let url = app.bundleURL, let bundle = Bundle(url: url) else { return false }
      return bundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String == "Gureum"
        && bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == previewBuild
    }) {
      open.activate(options: [.activateAllWindows])
      DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("org.youknowone.Gureum.preview.Navigate"),
        object: page == "apps" ? "apps/" + target : page, userInfo: nil, deliverImmediately: true)
      return
    }
    let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/GureumSettings.app")
    let config = NSWorkspace.OpenConfiguration()
    config.arguments = [page, target]
    let running = !NSRunningApplication.runningApplications(
      withBundleIdentifier: "org.youknowone.Gureum.preview.settings"
    ).isEmpty
    NSWorkspace.shared.openApplication(at: url, configuration: config) { app, _ in
      guard app != nil else {
        DispatchQueue.main.async { NSSound.beep() }
        return
      }
      if running {
        DistributedNotificationCenter.default().postNotificationName(
          Notification.Name("org.youknowone.Gureum.preview.Navigate"),
          object: page == "apps" ? "apps/" + target : page,
          userInfo: nil, deliverImmediately: true)
      }
    }
  }
}

// Check the shipped binary, embedded keyboard and isolated identifiers without
// starting an IMK server, installing input sources or posting keyboard events.
if CommandLine.arguments.dropFirst().elementsEqual(["--self-test"]) {
  precondition(
    Bundle.main.object(forInfoDictionaryKey: "GureumPreviewVersion") as? String == previewVersion)
  precondition(
    Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String == previewBuild)
  let id = "org.youknowone.inputmethod.Gureum.preview"
  let ko = id + ".han2"
  let en = id + ".qwerty"
  for layout in [ko, en] {
    precondition(PreviewCaps.visibleMode(source: layout, mode: layout) == layout)
    precondition(PreviewCaps.visibleMode(source: layout, mode: nil) == layout)
    precondition(PreviewCaps.visibleMode(source: id, mode: layout) == layout)
    precondition(PreviewCaps.visibleMode(source: PreviewCaps.abc, mode: layout) == nil)
    precondition(PreviewCaps.visibleMode(source: "other.inputmethod", mode: layout) == nil)
  }
  precondition(PreviewCaps.visibleMode(source: id, mode: nil) == nil)
  precondition(PreviewCaps.visibleMode(source: ko, mode: en) == nil)
  precondition(PreviewCaps.visibleMode(source: en, mode: ko) == nil)
  let dict = Bundle.main.object(forInfoDictionaryKey: "ComponentInputModeDict") as? [String: Any]
  let modes = dict?["tsInputModeListKey"] as? [String: [String: Any]]
  for (layout, icon) in [(ko, "han2"), (en, "qwerty")] {
    precondition(modes?[layout]?["TISInputSourceID"] as? String == layout)
    precondition(modes?[layout]?["tsInputModeMenuIconFileKey"] as? String == icon + ".png")
    precondition(Bundle.main.url(forResource: icon, withExtension: "png") != nil)
  }
  print("Preview TIS identifiers and packaged menu icon mappings OK")
  CapsEdges<Int>.selfTest()
  CapsHold<Int>.selfTest()
  JumpSender.selfTest()
  JumpControl.selfTest()
  let testSuite = "org.gureum.probe." + UUID().uuidString
  Configuration.shared = Configuration(suiteName: testSuite)!
  // Switching delegates must still work when a registered default avoids a write.
  let probe = GureumComposer()
  let settings = Configuration.shared
  let lastRoman = ConfigurationName.lastRomanInputMode
  let lastHangul = ConfigurationName.lastHangulInputMode
  probe.inputMode = ko
  precondition(probe.delegate is HangulComposer)
  probe.inputMode = en
  precondition(probe.delegate is RomanComposer)
  let domain = settings.persistentDomain(forName: testSuite)
  precondition(domain?[lastRoman] == nil && domain?[lastHangul] == nil)
  settings.set("test.other", forKey: lastHangul)
  settings.set("test.other", forKey: lastRoman)
  probe.inputMode = ko
  probe.inputMode = en
  precondition(settings.string(forKey: lastHangul) == ko && settings.string(forKey: lastRoman) == en)
  print("Preview unchanged and externally changed layout settings OK")
  let composer = HangulComposer(type: .han2)
  let typed = "gks".utf8.allSatisfy { composer.inputContext.process(UInt32($0)) }
  let valid =
    Bundle.main.bundleIdentifier == id
    && Configuration.sharedSuiteName == "org.youknowone.Gureum.preview"
    && Configuration.shared.lastHangulInputMode == id + ".han2"
    && Configuration.shared.lastRomanInputMode == id + ".qwerty"
    && typed && composer.composedString == "한"
    && composer.inputContext.backspace() && composer.composedString == "하"
  Configuration.shared.removePersistentDomain(forName: testSuite)
  print(valid ? "Preview engine, identifiers and Backspace OK" : "Preview check failed")
  exit(valid ? 0 : 1)
}

let application = NSApplication.shared
private let delegate = PreviewDelegate()
application.delegate = delegate
withExtendedLifetime(delegate) { application.run() }
