import AppKit
import Carbon
import InputMethodKit

enum WindowModeSettings {
  private static let key = "WindowModeRules"
  private static let switchKey = "WindowModesEnabled"
  private static var rules: [String: String] {
    Configuration.shared.dictionary(forKey: key) as? [String: String] ?? [:]
  }

  static var enabled: Bool {
    get { Configuration.shared.object(forKey: switchKey) as? Bool ?? true }
    set {
      Configuration.shared.set(newValue, forKey: switchKey)
      WindowModes.shared.reset()
    }
  }

  static func rule(for bundleID: String) -> WindowModeRule {
    guard let name = rules[bundleID] else { return .standard }
    return WindowModeRule(rawValue: name) ?? .standard
  }

  static func setRule(_ rule: WindowModeRule, for bundleID: String) {
    guard !bundleID.isEmpty, rule != self.rule(for: bundleID) else { return }
    var next = rules
    next[bundleID] = rule == .standard ? nil : rule.rawValue
    Configuration.shared.set(next, forKey: key)
    WindowModes.shared.reset(app: bundleID)
  }
}

/// Shared between IMK clients. Only the currently bound controller may record a change.
final class WindowModes {
  static let shared = WindowModes()
  private var history = WindowModePolicy<FrontWindow>()
  private weak var owner: InputController?
  #if GUREUM_WINDOW_PROBE
    // Only the explicitly built local QA binary answers this test fixture.
    // No input events, client contents or other window identities are exposed.
    func probe(_ key: FrontWindow) -> GureumComposer? {
      guard key.bundle == "org.gureum.qa.WindowProbe", key.id != kCGNullWindowID,
        !IsSecureEventInputEnabled(), history.active == key,
        FrontWindow.current(for: key.bundle) == key
      else { return nil }
      return owner?.receiver?.composer
    }
  #endif
  private var observing: [NSObjectProtocol] = []
  private var revision: UInt64 = 0
  private var checkedRevision: UInt64 = 0
  private var lastKey: TimeInterval = 0
  private var firstKey = false
  private var activatedAt: TimeInterval = 0
  private weak var unresolved: InputController?
  private var manualChoice: WindowLanguage?
  private var retryAfter: TimeInterval = 0
  private(set) var restoring = false

  #if GUREUM_PREVIEW
    private var shortcutEntry: (target: FrontWindow, mode: WindowLanguage, deadline: TimeInterval)?

    func beginShortcutEntry(_ window: FrontWindow, mode: WindowLanguage) {
      shortcutEntry = (window, mode, ProcessInfo.processInfo.systemUptime + 1.0)
      revision &+= 1
    }

    func cancelShortcutEntry() { shortcutEntry = nil }
  #endif

  #if GUREUM_WINDOW_TEST
    var testWindow: FrontWindow?
  #endif

  private init() {
    #if !GUREUM_WINDOW_TEST
      let events = NSWorkspace.shared.notificationCenter
      for notification in [
        NSWorkspace.didActivateApplicationNotification,
        NSWorkspace.didTerminateApplicationNotification,
      ] {
        observing.append(
          events.addObserver(forName: notification, object: nil, queue: .main) { [weak self] note in
            guard let self,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            let pid = app.processIdentifier
            if notification == NSWorkspace.didTerminateApplicationNotification {
              self.history.discard { key, _ in key.pid == pid }
            } else if self.history.active?.pid != pid,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            {
              self.history.blur()
              self.owner = nil
            }
            self.invalidate()
          })
      }
    #endif
  }

  func reset(app: String? = nil) {
    #if GUREUM_PREVIEW
      cancelShortcutEntry()
    #endif
    if let app {
      history.discard { _, id in id == app }
    } else {
      history = WindowModePolicy()
    }
    if history.active == nil { owner = nil }
    invalidate()
  }

  func invalidate() {
    unresolved = nil
    manualChoice = nil
    revision &+= 1
  }

  func leave(_ controller: InputController) {
    #if GUREUM_PREVIEW
      controller.endSelection()
    #endif
    guard owner === controller || unresolved === controller else { return }
    // IMK can replace the controller when moving between fields of the same window.
    owner = nil
    invalidate()
  }

  func resolve(_ client: IMKTextInput) -> FrontWindow? {
    #if GUREUM_WINDOW_TEST
      guard let testWindow, testWindow.id != kCGNullWindowID else { return nil }
      return testWindow
    #else
      guard !IsSecureEventInputEnabled() else { return nil }
      return FrontWindow.current(for: client.bundleIdentifier())
    #endif
  }

  /// Recheck on activation and immediately before the first key. macOS may
  /// deliver its initial mode after activateServer. Never replay the character.
  func prepare(
    _ controller: InputController, client: IMKTextInput & IMKUnicodeTextInput,
    activation: Bool, modifierOnly: Bool = false
  ) {
    guard !restoring, !controller.receiver.inputting, WindowModeSettings.enabled else { return }
    let now = ProcessInfo.processInfo.systemUptime
    let rebind = owner !== controller
    let pending = firstKey
    let check =
      activation || pending || rebind || revision != checkedRevision || now - lastKey > 0.35
    if !activation { lastKey = now }
    guard check else { return }
    if !activation && unresolved === controller && now < retryAfter { return }
    if activation || unresolved !== controller { manualChoice = nil }
    guard let key = resolve(client) else {
      // Unknown focus is never a reason to change the user's input source.
      owner = nil
      unresolved = activation ? nil : controller
      retryAfter = now + 0.15
      firstKey = false
      return
    }
    unresolved = nil
    checkedRevision = revision
    let rule = WindowModeSettings.rule(for: key.bundle)
    let moved = history.active != key
    history.focus(key, app: key.bundle, rule: rule)
    // A direct toggle while the window list was unavailable takes precedence.
    if let manualChoice { history.remember(manualChoice) }
    manualChoice = nil
    #if GUREUM_PREVIEW
      if let entry = shortcutEntry {
        shortcutEntry = nil
        if entry.target == key, now <= entry.deadline {
          history.remember(entry.mode)
        }
      }
    #endif
    owner = controller
    // Releasing Command after opening a window is not the first typed key.
    firstKey = activation || (modifierOnly && (pending || moved || rebind))
    if activation || moved || rebind { activatedAt = now }
    if moved && rule != .disabled { controller.resetForWindowChange() }
    guard rule != .disabled, let language = history.current,
      moved || activation || rebind || pending,
      !(controller.receiver.composer.delegate is SearchComposer),
      controller.receiver.composer.composedString.isEmpty
    else { return }
    let settings = Configuration.shared
    let mode = language == .english ? settings.lastRomanInputMode : settings.lastHangulInputMode
    #if GUREUM_PREVIEW
      // A stale IMK callback may already have put the composer in the
      // requested language while the menu still shows the opposite layout.
      // Request it once on entry, never take over a native or secure source.
      guard let visible = PreviewCaps.shared.visibleMode else {
        // IMK can activate before the handoff from ABC is visible. Rebind
        // on the first eligible event without selecting a source here.
        owner = nil
        return
      }
      if visible == mode {
        controller.followSelection(mode, client: client)
        return
      }
      guard moved || activation || rebind else { return }
      restoring = true
      defer { restoring = false }
      controller.endSelection()
      PreviewCaps.shared.selectWindowMode(mode, from: visible, window: key, client: client)
      // Activation can synchronously re-enter IMK. Never assume the selection
      // succeeded or apply it to a different editor.
      if owner === controller, history.active == key, resolve(client) == key,
        let actual = PreviewCaps.shared.visibleMode
      {
        controller.followSelection(actual, client: client)
      }
    #else
      guard controller.receiver.composer.inputMode != mode else { return }
      restoring = true
      defer { restoring = false }
      _ = controller.receiver.input(
        event: .changeLayout(language == .english ? .roman : .hangul, true), client: client)
    #endif
  }

  func remember(_ mode: String, from controller: InputController) {
    guard !restoring, GureumInputSource(rawValue: mode) != nil else { return }
    let language: WindowLanguage =
      RomanComposer.ComposerType(inputMode: mode) != nil ? .english : .korean
    if owner === controller {
      history.remember(language)
    } else if unresolved === controller {
      manualChoice = language
    }
  }

  func externalMode(_ mode: String, from controller: InputController, client: IMKTextInput) {
    // After the initial IMK notification burst, honor manual selection from
    // the system menu even if no character has been entered in the window.
    guard !firstKey || ProcessInfo.processInfo.systemUptime - activatedAt > 0.25,
      !restoring, owner === controller,
      let active = history.active, active == resolve(client)
    else { return }
    remember(mode, from: controller)
  }
}
