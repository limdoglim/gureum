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
    private var trialHistory: [FrontWindow: [String]] = [:]
    private var trialDowns: [FrontWindow: Int] = [:]
    // Callback order only, never an event value or document identifier.
    func trialBoundary(_ phase: String) {
      guard !IsSecureEventInputEnabled(),
        let key = FrontWindow.current(for: "org.gureum.qa.WindowProbe")
      else { return }
      if trialHistory[key] == nil && trialHistory.count >= 4 { trialHistory.removeAll() }
      trialHistory[key] = Array(((trialHistory[key] ?? []) + [phase]).suffix(12))
    }
    func trialDown(_ client: IMKTextInput) {
      let bundle = "org.gureum.qa.WindowProbe"
      guard !IsSecureEventInputEnabled(),
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundle,
        client.bundleIdentifier() == bundle, let key = FrontWindow.current(for: bundle)
      else { return }
      if trialDowns[key] == nil && trialDowns.count >= 4 { trialDowns.removeAll() }
      trialDowns[key, default: 0] += 1
    }
    func trialCount(_ key: FrontWindow) -> Int? {
      guard key.bundle == "org.gureum.qa.WindowProbe", !IsSecureEventInputEnabled(),
        FrontWindow.current(for: key.bundle) == key
      else { return nil }
      return trialDowns[key, default: 0]
    }
    private func trial(_ key: FrontWindow, _ action: String, _ mode: String) {
      guard key.bundle == "org.gureum.qa.WindowProbe", !IsSecureEventInputEnabled() else { return }
      if trialHistory[key] == nil && trialHistory.count >= 4 { trialHistory.removeAll() }
      let m = mode == GureumInputSource.han2.rawValue ? "K" : "E"
      trialHistory[key] = Array(((trialHistory[key] ?? []) + [action + m]).suffix(12))
    }
    func trialSummary(_ key: FrontWindow) -> String? {
      guard key.bundle == "org.gureum.qa.WindowProbe", !IsSecureEventInputEnabled(),
        FrontWindow.current(for: key.bundle) == key
      else { return nil }
      return trialHistory[key]?.joined(separator: " ")
    }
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
    // A projected selection never makes the previous IMK controller the
    // owner of the new window. Only prepare() may bind an actual client.
    private var staged: (key: FrontWindow, mode: String, confirmed: Bool)?
    // Only a confirmed entry can be displaced by a late document restore.
    // Allow one correction during the activation burst, never a polling loop
    // that fights a later user choice.
    private struct EntrySelection {
      let key: FrontWindow
      let mode: String
      let generation: UInt64
      let start: TimeInterval
      var displaced = false
    }
    private var entrySelection: EntrySelection?

    // setValue can repeat the outgoing mode after the client has confirmed
    // a new layout. Ignore only the opposite report for the bound first
    // key, while both the selected source and the policy agree.
    func staleEntryReport(_ mode: String, from controller: InputController, client: IMKTextInput)
      -> Bool
    {
      guard firstKey, owner === controller, let key = history.active,
        key.bundle != "com.p5sys.jump.mac.viewer", let language = history.current,
        WindowModeSettings.enabled, WindowModeSettings.rule(for: key.bundle) != .disabled,
        mode == GureumInputSource.han2.rawValue || mode == GureumInputSource.qwerty.rawValue,
        !controller.receiver.inputting, controller.receiver.composer.composedString.isEmpty,
        !(controller.receiver.composer.delegate is SearchComposer),
        let visible = PreviewCaps.shared.visibleMode, visible != mode,
        controller.receiver.composer.inputMode == visible, resolve(client) == key
      else { return false }
      let settings = Configuration.shared
      return visible
        == (language == .english ? settings.lastRomanInputMode : settings.lastHangulInputMode)
    }

    func selectionNotice(_ visible: String?) {
      if let visible, staged?.mode == visible { staged?.confirmed = true }
      // selectMode may be acknowledged after activateServer has returned.
      // Align the local, empty composer only. A notification must never call
      // back into a possibly waiting editor or take ownership of another one.
      if firstKey, let visible, let owner, let key = history.active,
        !restoring, staged == nil, PreviewCaps.shared.awaitingSelection == nil,
        ProcessInfo.processInfo.systemUptime - activatedAt < 0.25,
        let receiver = owner.receiver, receiver.composer.inputMode != visible,
        !receiver.inputting, receiver.composer.composedString.isEmpty,
        !(receiver.composer.delegate is SearchComposer), key.bundle != "com.p5sys.jump.mac.viewer",
        WindowModeSettings.enabled, WindowModeSettings.rule(for: key.bundle) != .disabled,
        let language = history.current, visible == PreviewCaps.shared.visibleMode
      {
        let config = Configuration.shared
        let target = language == .english ? config.lastRomanInputMode : config.lastHangulInputMode
        #if GUREUM_WINDOW_TEST
          let foreground = testWindow
        #else
          let foreground = FrontWindow.current(for: key.bundle)
        #endif
        if foreground == key, visible == target { receiver.composer.inputMode = visible }
      }
      guard let entry = entrySelection else { return }
      guard let visible, entry.generation == PreviewCaps.shared.generation,
        ProcessInfo.processInfo.systemUptime - entry.start <= 0.14
      else {
        entrySelection = nil
        return
      }
      entrySelection?.displaced = visible != entry.mode
    }

    private func canSettle(_ key: FrontWindow) -> Bool {
      guard let entry = entrySelection, entry.key == key, entry.displaced,
        entry.generation == PreviewCaps.shared.generation,
        ProcessInfo.processInfo.systemUptime - entry.start <= 0.22
      else { return false }
      return true
    }

    func isCurrentWindow(_ key: FrontWindow?) -> Bool { history.active == key }

    func canStage(_ key: FrontWindow) -> Bool {
      // An activating IMK session takes precedence over the helper.
      guard !InputController.waitingForActivation else { return false }
      guard key.pid > 0, key.id != kCGNullWindowID, !key.bundle.isEmpty,
        key.bundle != "com.p5sys.jump.mac.viewer", !restoring,
        (staged?.key ?? history.active) != key || canSettle(key), WindowModeSettings.enabled,
        WindowModeSettings.rule(for: key.bundle) != .disabled
      else { return false }
      if let last = history.active {
        return last.pid == key.pid && last.bundle == key.bundle
      }
      // Following app activation, only previously bound windows are known.
      return history.contains(key)
    }

    @discardableResult
    func stageFocus(_ key: FrontWindow, from previous: String, generation: UInt64) -> Bool {
      let caps = PreviewCaps.shared
      guard canStage(key), generation == caps.generation, !caps.holdingCaps,
        caps.visibleMode == previous, caps.awaitingSelection == nil,
        manualChoice == nil, unresolved == nil
      else { return false }
      if let entry = shortcutEntry, entry.target == key,
        ProcessInfo.processInfo.systemUptime <= entry.deadline
      {
        return false
      }
      if let receiver = owner?.receiver,
        receiver.inputting || !receiver.composer.composedString.isEmpty
          || receiver.composer.delegate is SearchComposer
      {
        return false
      }
      #if GUREUM_WINDOW_TEST
        guard testWindow == key else { return false }
      #else
        guard FrontWindow.current(for: key.bundle) == key else { return false }
      #endif
      var projected = history
      let rule = WindowModeSettings.rule(for: key.bundle)
      if staged != nil { projected.blur() }
      projected.focus(key, app: key.bundle, rule: rule)
      guard let language = projected.current else { return false }
      let settings = Configuration.shared
      let mode = language == .english ? settings.lastRomanInputMode : settings.lastHangulInputMode
      let correction = canSettle(key)
      if correction && (mode != entrySelection?.mode || previous == mode) { return false }
      let started = ProcessInfo.processInfo.systemUptime
      entrySelection = nil
      staged = nil
      restoring = true
      defer { restoring = false }
      // TIS can re-enter IMK synchronously. Never retain a stale client or
      // ask it to select a mode on behalf of the newly frontmost editor.
      #if GUREUM_WINDOW_PROBE
        if let last = history.active, last != key, last.pid == key.pid,
          key.bundle == "org.gureum.qa.WindowProbe", last.bundle == key.bundle
        {
          let boundary = owner == nil ? "D" : "X"
          trialHistory[key] = Array((trialHistory[last] ?? []).suffix(8)) + ["B" + boundary]
        }
      #endif
      owner = nil
      invalidate()
      guard previous == mode || caps.preselect(mode, from: previous, window: key),
        caps.generation == generation
      else { return false }
      #if !GUREUM_WINDOW_TEST
        guard FrontWindow.current(for: key.bundle) == key else { return false }
      #endif
      // Reserve the projected language even when this editor will not bind
      // IMK until it loses focus. Do not reuse the outgoing controller.
      history = projected
      staged = (key, mode, caps.visibleMode == mode)
      #if GUREUM_WINDOW_PROBE
        trial(key, "S", mode)
      #endif
      if !correction {
        entrySelection = EntrySelection(
          key: key, mode: mode, generation: generation, start: started)
      }
      return true
    }

    func beginShortcutEntry(_ window: FrontWindow, mode: WindowLanguage) {
      entrySelection = nil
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
              #if GUREUM_PREVIEW
                self.staged = nil
                self.entrySelection = nil
              #endif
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
      staged = nil
      entrySelection = nil
    #endif
    if let app {
      history.discard { _, id in id == app }
    } else {
      history = WindowModePolicy()
    }
    if history.active == nil { owner = nil }
    invalidate()
  }

  func requireFocusCheck() { revision &+= 1 }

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
  /// Returns the final visible mode only if the first Shift+Space and the
  /// incoming window rule cancel out. No intermediate TIS change is needed.
  @discardableResult
  func prepare(
    _ controller: InputController, client: IMKTextInput & IMKUnicodeTextInput,
    activation: Bool, modifierOnly: Bool = false, exchangeOnEntry: Bool = false
  ) -> String? {
    guard !restoring, !controller.receiver.inputting, WindowModeSettings.enabled else { return nil }
    let now = ProcessInfo.processInfo.systemUptime
    let rebind = owner !== controller
    let pending = firstKey
    let check =
      exchangeOnEntry || activation || pending || rebind || revision != checkedRevision
      || now - lastKey > 0.35
    if !activation { lastKey = now }
    guard check else { return nil }
    if !activation && unresolved === controller && now < retryAfter { return nil }
    if activation || unresolved !== controller { manualChoice = nil }
    guard let key = resolve(client) else {
      // Unknown focus is never a reason to change the user's input source.
      owner = nil
      unresolved = activation ? nil : controller
      retryAfter = now + 0.15
      firstKey = false
      return nil
    }
    unresolved = nil
    checkedRevision = revision
    let rule = WindowModeSettings.rule(for: key.bundle)
    #if GUREUM_PREVIEW
      let early = staged
      if !activation && !modifierOnly || entrySelection?.key != key { entrySelection = nil }
      staged = nil
      if early != nil { history.blur() }
    #endif
    let moved = history.active != key
    history.focus(key, app: key.bundle, rule: rule)
    #if GUREUM_PREVIEW
      // A manual selection after the preview takes precedence. Do not apply
      // this to a different window or take over ABC / another input method.
      if !activation, !modifierOnly, let early, early.key == key, early.confirmed,
        let visible = PreviewCaps.shared.visibleMode,
        visible != early.mode
      {
        history.remember(visible == GureumInputSource.han2.rawValue ? .korean : .english)
        #if GUREUM_WINDOW_PROBE
          trial(key, "M", visible)
        #endif
      }
    #endif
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
    else { return nil }
    let settings = Configuration.shared
    let mode = language == .english ? settings.lastRomanInputMode : settings.lastHangulInputMode
    #if GUREUM_WINDOW_PROBE
      trial(key, activation ? "A" : modifierOnly ? "F" : "B", mode)
    #endif
    #if GUREUM_PREVIEW
      // A stale IMK callback may already have put the composer in the
      // requested language while the menu still shows the opposite layout.
      // Request it once on entry, never take over a native or secure source.
      guard let visible = PreviewCaps.shared.visibleMode else {
        // IMK can activate before the handoff from ABC is visible. Rebind
        // on the first eligible event without selecting a source here.
        owner = nil
        return nil
      }
      let generation = PreviewCaps.shared.generation
      defer {
        if firstKey, moved, early == nil, owner === controller, history.active == key,
          generation == PreviewCaps.shared.generation, PreviewCaps.shared.visibleMode == mode
        {
          entrySelection = EntrySelection(key: key, mode: mode, generation: generation, start: now)
        }
      }
      if visible == mode {
        controller.followSelection(mode, client: client)
        return nil
      }
      if exchangeOnEntry, moved, !activation, !modifierOnly, early == nil,
        key.bundle != "com.p5sys.jump.mac.viewer", !PreviewCaps.shared.holdingCaps,
        mode == GureumInputSource.qwerty.rawValue || mode == GureumInputSource.han2.rawValue
      {
        // If KO is visible on arrival at an EN window, the shortcut's
        // destination is already KO (and vice versa). Switching twice
        // during the same IMK event can disconnect the new text session.
        controller.followSelection(visible, client: client)
        return visible
      }
      guard moved || activation || rebind else { return nil }
      restoring = true
      defer { restoring = false }
      controller.endSelection()
      if activation {
        PreviewCaps.shared.selectActivatedMode(mode, from: visible, window: key, client: client)
      } else {
        PreviewCaps.shared.selectWindowMode(mode, from: visible, window: key, client: client)
      }
      // Activation can synchronously re-enter IMK. Never assume the selection
      // succeeded or apply it to a different editor.
      if owner === controller, history.active == key, resolve(client) == key,
        let actual = PreviewCaps.shared.visibleMode
      {
        controller.followSelection(actual, client: client)
      }
    #else
      guard controller.receiver.composer.inputMode != mode else { return nil }
      restoring = true
      defer { restoring = false }
      _ = controller.receiver.input(
        event: .changeLayout(language == .english ? .roman : .hangul, true), client: client)
    #endif
    return nil
  }

  func remember(_ mode: String, from controller: InputController) {
    guard !restoring, GureumInputSource(rawValue: mode) != nil else { return }
    let language: WindowLanguage =
      RomanComposer.ComposerType(inputMode: mode) != nil ? .english : .korean
    if owner === controller {
      #if GUREUM_PREVIEW
        entrySelection = nil
      #endif
      #if GUREUM_WINDOW_PROBE
        if let key = history.active { trial(key, "R", mode) }
      #endif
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
    #if GUREUM_PREVIEW && !GUREUM_WINDOW_TEST
      // setValue for a departing document can arrive just before the front
      // window number changes. Commit a menu selection only if it survives
      // the focus transition. An explicit shortcut is recorded immediately.
      let epoch = revision
      let generation = PreviewCaps.shared.generation
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
        [weak self, weak controller] in
        guard let self, let controller, self.revision == epoch, self.owner === controller,
          self.history.active == active, FrontWindow.current(for: active.bundle) == active,
          generation == PreviewCaps.shared.generation, PreviewCaps.shared.visibleMode == mode,
          !self.restoring
        else { return }
        self.remember(mode, from: controller)
      }
    #else
      remember(mode, from: controller)
    #endif
  }
}
