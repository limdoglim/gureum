//
//  InputController.swift
//  Gureum
//
//  Created by KMLee on 2018. 9. 12..
//  Copyright © 2018 youknowone.org. All rights reserved.
//

import Foundation
import InputMethodKit

#if GUREUM_PREVIEW
  import Carbon
#endif

let debugLogging = false
let debugInputController = false
let debugSpying = true

//! @enum
//! @brief  최종적으로 InputController가 처리할 결과

public enum InputAction: Equatable {
  case none
  case commit
  case cancel
  case layout(String)
  case candidatesEvent(KeyCode)  // keyCode
}

struct InputResult: Equatable {
  let processed: Bool
  let action: InputAction

  static let processed = InputResult(processed: true, action: .none)
  static let notProcessed = InputResult(processed: false, action: .none)
}

enum ChangeLayout {
  case toggle
  case toggleByCapsLock
  case toggleByRightKey
  case hangul
  case roman
  case search
}

enum InputEvent {
  case changeLayout(ChangeLayout, Bool)
}

@objc(GureumInputController)
public class InputController: IMKInputController {
  var receiver: InputReceiver!
  var lastFlags = NSEvent.ModifierFlags(rawValue: 0)
  var updating = false
  private var transitions = LayoutTransitions()
  private let windowMenu = WindowModeMenu()

  #if GUREUM_PREVIEW
    // Only an explicit shortcut can lead TIS. A focus policy is a request to
    // the system, never authority to type against the displayed layout.
    private struct PendingSelection {
      let mode: String
      let window: FrontWindow
      let generation: UInt64
      let until: TimeInterval
      // When two shortcuts return to the original visible mode, observing
      // that same mode again need not acknowledge the second request.
      var waitingForDeparture: Bool

      func applies(to client: IMKTextInput) -> Bool {
        generation == PreviewCaps.shared.generation
          && ProcessInfo.processInfo.systemUptime < until
          && WindowModes.shared.resolve(client) == window
      }
    }
    private var pendingSelection: PendingSelection?
    private var activationRevision: UInt64 = 0
    private static weak var activeSession: InputController?
    private var scheduledActivation: UInt64?
    static var waitingForActivation: Bool {
      guard let session = activeSession else { return false }
      return session.scheduledActivation == session.activationRevision
    }

    func endSelection() {
      guard pendingSelection != nil else { return }
      pendingSelection = nil
      let caps = PreviewCaps.shared
      if caps.awaitingSelection === self { caps.awaitingSelection = nil }
    }

    func selectionChanged(_ visible: String?) {
      guard let pending = pendingSelection else { return }
      if visible == nil || pending.generation != PreviewCaps.shared.generation {
        endSelection()
      } else if visible != pending.mode {
        pendingSelection?.waitingForDeparture = false
      } else if !pending.waitingForDeparture {
        endSelection()
      }
    }

    private func reconcileSelection(
      _ selection: String?, client: IMKTextInput & IMKUnicodeTextInput
    ) {
      guard !receiver.inputting, !(receiver.composer.delegate is SearchComposer) else { return }
      selectionChanged(selection)
      guard let visible = selection else { return }
      let current = receiver.composer.inputMode
      if let pending = pendingSelection, pending.mode == current,
        pending.applies(to: client)
      {
        return
      }
      endSelection()
      followSelection(visible, client: client)
      if current != visible { WindowModes.shared.remember(visible, from: self) }
    }

    func followSelection(_ mode: String, client: IMKTextInput & IMKUnicodeTextInput) {
      let composer = receiver.composer
      guard !receiver.inputting, !(composer.delegate is SearchComposer) else { return }
      // Use the IMK mode-change path to finish any preedit exactly once.
      // The system already selected this source. Never toggle or replay a key.
      if composer.inputMode != mode {
        receiver.setValue(mode, forTag: kTextServiceInputModePropertyTag, client: client)
      } else if mode == GureumInputSource.han2.rawValue, composer.delegate is RomanComposer {
        composer.delegate = composer.hangulComposer
      } else if mode == GureumInputSource.qwerty.rawValue, composer.delegate is HangulComposer {
        receiver.commitComposition(client)
        composer.delegate = composer.romanComposer
      }
    }
  #endif

  func requestMode(_ mode: String, client: IMKTextInput) {
    WindowModes.shared.remember(mode, from: self)
    transitions.requested(mode, at: ProcessInfo.processInfo.systemUptime)
    #if GUREUM_PREVIEW
      let caps = PreviewCaps.shared
      let overlapping = pendingSelection?.applies(to: client) == true
      endSelection()
      if !WindowModes.shared.restoring, let visible = caps.visibleMode,
        let window = WindowModes.shared.resolve(client)
      {
        caps.awaitingSelection?.endSelection()
        pendingSelection = PendingSelection(
          mode: mode, window: window, generation: caps.generation,
          until: ProcessInfo.processInfo.systemUptime + LayoutTransitions.acknowledgementWindow,
          waitingForDeparture: overlapping && visible == mode)
        caps.awaitingSelection = self
      }
    #endif
    client.selectMode(mode)
    #if GUREUM_PREVIEW
      if pendingSelection?.mode == mode { selectionChanged(caps.visibleMode) }
    #endif
  }

  func resetForWindowChange() {
    #if GUREUM_PREVIEW
      endSelection()
    #endif
    transitions.reset()
    lastFlags = []
  }

  private func resetTransitions() {
    #if GUREUM_PREVIEW
      activationRevision &+= 1
    #endif
    WindowModes.shared.invalidate()
    resetForWindowChange()
    InputMethodServer.shared.io?.rollback = nil
    InputMethodServer.shared.io?.capsLockDate = nil
  }

  override init!(server: IMKServer, delegate: Any!, client inputClient: Any) {
    #if GUREUM_WINDOW_PROBE
      WindowModes.shared.trialBoundary("M")
    #endif
    super.init(server: server, delegate: delegate, client: inputClient)
    guard let inputClient = inputClient as? (IMKTextInput & IMKUnicodeTextInput) else {
      return nil
    }
    // Even an unused interpolation of the client can send a synchronous
    // message back to the editor while it is opening the session.
    dlog(debugInputController, "New input controller")
    assert(InputMethodServer.shared.server === server)
    receiver = InputReceiver(
      server: server, delegate: delegate, client: inputClient, controller: self)
  }

  override init() {
    super.init()
  }

  override public func inputControllerWillClose() {
    #if GUREUM_PREVIEW
      activationRevision &+= 1
    #endif
    WindowModes.shared.leave(self)
    super.inputControllerWillClose()
  }

  func asClient(_ sender: Any!) -> IMKTextInput & IMKUnicodeTextInput {
    #if DEBUG
      return sender as! (IMKTextInput & IMKUnicodeTextInput)
    #else
      guard let sender = sender as? (IMKTextInput & IMKUnicodeTextInput) else {
        return client() as! (IMKTextInput & IMKUnicodeTextInput)
      }
      return sender
    #endif
  }

  #if DEBUG
    override public func responds(to aSelector: Selector) -> Bool {
      let r = super.responds(to: aSelector)
      dlog(debugSpying, "controller responds to: \(aSelector) \(r)")
      return r
    }

    override public func modes(_ sender: Any!) -> [AnyHashable: Any]! {
      let modes = super.modes(sender)
      dlog(debugSpying, "modes: \(String(describing: modes))")
      return modes
    }

    override public func value(forTag tag: Int, client _: Any!) -> Any! {
      let v = super.value(forTag: tag, client: client)
      dlog(debugSpying, "value: \(String(describing: v)) for tag: \(tag)")
      return v
    }
  #endif
}

// IMKServerInputTextData, IMKServerInputHandleEvent, IMKServerInputKeyBinding 중 하나를 구현하여 입력 구현
extension InputController {  // IMKServerInputHandleEvent
  // Receiving Events Directly from the Text Services Manager

  public override func handle(_ event: NSEvent, client sender: Any) -> Bool {
    // dlog(debugInputController, "event: \(event)")
    // sender is (IMKTextInput & IMKUnicodeTextInput & IMTSMSupport)
    let client = asClient(sender)

    #if GUREUM_WINDOW_PROBE
      if event.type == .keyDown { WindowModes.shared.trialDown(client) }
    #endif
    #if GUREUM_PREVIEW
      var resolvedExchange: String?
    #endif
    if event.type == .keyDown || event.type == .flagsChanged {
      #if GUREUM_PREVIEW
        if event.type == .flagsChanged && PreviewCaps.shared.inputSelection.bypass {
          activationRevision &+= 1
          endSelection()
          return false
        }
        let key = KeyCode(rawValue: Int(event.keyCode))
        let shortcut = Configuration.shared.inputModeExchangeKey
        let shiftOnly =
          shortcut?.0 == .space && shortcut?.1 == .shift
          && event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting(.capsLock) == .shift
        if event.type == .flagsChanged && shiftOnly && (key == .shift || key == .rightShift) {
          // Shift alone is not an exchange. Leave any in-flight activation
          // intact and decide on the next actual key (including Shift+A).
          WindowModes.shared.requireFocusCheck()
        } else {
          activationRevision &+= 1
          resolvedExchange = WindowModes.shared.prepare(
            self, client: client, activation: false, modifierOnly: event.type == .flagsChanged,
            exchangeOnEntry: event.type == .keyDown && key == .space && shiftOnly
              && !event.isARepeat)
        }
      #else
        WindowModes.shared.prepare(
          self, client: client, activation: false, modifierOnly: event.type == .flagsChanged)
      #endif
      if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) {
        WindowModes.shared.invalidate()
      }
    }
    switch event.type {
    case .keyDown:
      guard let keyCode = KeyCode(rawValue: Int(event.keyCode)) else {
        return false
      }
      #if GUREUM_PREVIEW
        let selection = PreviewCaps.shared.inputSelection
        if selection.bypass {
          endSelection()
          return false
        }
        var typingFlags = event.modifierFlags
        // A native Caps Lock action may precede the raw key-up by a few frames.
        if let locked = PreviewCaps.shared.inputBegan() {
          if locked { typingFlags.insert(.capsLock) } else { typingFlags.remove(.capsLock) }
        }
        reconcileSelection(selection.mode, client: client)
      #else
        let typingFlags = event.modifierFlags
      #endif

      dlog(
        debugInputController,
        "** InputController KEYDOWN -handleEvent:client: with event: %@ / key: %d / modifier: %lu / chars: %@ / chars ignoreMod: %@ / client: %@",
        event, event.keyCode, event.modifierFlags.rawValue, event.characters ?? "(empty)",
        event.charactersIgnoringModifiers ?? "(empty)",
        client.bundleIdentifier() ?? "(no client bundle)")

      let imkCandidates = InputMethodServer.shared.candidates
      if imkCandidates.isVisible() {
        let selectionKeys = imkCandidates.selectionKeys() as? [NSNumber] ?? []
        let arrowModifier = NSEvent.ModifierFlags.numericPad.union(.function)
        let emptyModifier = NSEvent.ModifierFlags(rawValue: 0)

        let inputModifier = event.modifierFlags
          .intersection(.deviceIndependentFlagsMask)
          .subtracting(.capsLock)

        if inputModifier == arrowModifier && KeyCode.arrows.contains(keyCode)
          || inputModifier == emptyModifier
            && (keyCode == .return || selectionKeys.contains(NSNumber(value: event.keyCode)))
        {
          // https://github.com/pkamb/NumberInput_IMKit_Sample/issues/1#issuecomment-633264470
          imkCandidates.perform(Selector(("handleKeyboardEvent:")), with: event)
          return true
        }
      }

      switch transitions.keyDown(
        keyCode, flags: event.modifierFlags, repeated: event.isARepeat,
        configuration: .shared)
      {
      case .consume: return true
      case .toggle:
        return receiver.input(event: .changeLayout(.toggleByRightKey, true), client: client)
          .processed
      case .space:
        return receiver.input(
          text: " ", key: .space,
          modifiers: event.modifierFlags.subtracting(.shift), client: client
        ).processed
      case .forward: break
      }
      #if GUREUM_PREVIEW
        // A first-key exchange may already have its final layout. Still run
        // the normal transition filter above so repeats remain consumed.
        if let resolvedExchange, selection.mode == resolvedExchange,
          receiver.composer.inputMode == resolvedExchange,
          PreviewCaps.shared.visibleMode == resolvedExchange
        {
          WindowModes.shared.remember(resolvedExchange, from: self)
          return true
        }
      #endif

      let result = receiver.input(
        text: event.characters, key: keyCode, modifiers: typingFlags, client: client)
      dlog(debugLogging, "LOGGING::PROCESSED::\(result)")
      return result.processed
    case .flagsChanged:
      dlog(
        debugInputController,
        "** InputController FLAGCHANGED -handleEvent:client: with event: %@ / key: %d / modifier: %lu / client: %@",
        event, -1, event.modifierFlags.rawValue, client.bundleIdentifier() ?? "(no client bundle)")
      let changed = lastFlags.symmetricDifference(event.modifierFlags)
      lastFlags = event.modifierFlags

      if changed.contains(.capsLock), Configuration.shared.enableCapslockToToggleInputMode {
        if InputMethodServer.shared.io?.capsLockTriggered == true {
          dlog(debugIOKitEvent, "controller detected capslock to change layout")
          let toggle = { [weak self] in
            _ = self?.receiver.input(event: .changeLayout(.toggleByCapsLock, true), client: client)
          }
          toggle()
          InputMethodServer.shared.io?.rollback = toggle
        } else {
          dlog(debugIOKitEvent, "controller detected capslock")
          (sender as! IMKTextInput).selectMode(receiver.composer.inputMode)
        }
      }

      if transitions.flagsChanged(
        key: KeyCode(rawValue: Int(event.keyCode)),
        flags: event.modifierFlags, usage: Configuration.shared.rightToggleKey)
      {
        let result = receiver.input(event: .changeLayout(.toggleByRightKey, true), client: client)
        dlog(debugIOKitEvent, "controller detected right key")
        return result.processed
      }

      dlog(debugLogging, "LOGGING::UNHANDLED::%@/%@", event, sender as! NSObject)
      dlog(
        debugInputController,
        "** InputController -handleEvent:client: with event: %@ / sender: %@", event,
        sender as! NSObject)
      return false
    case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
      .rightMouseDragged:
      resetTransitions()
      commitComposition(sender)
    default:
      dlog(debugSpying, "unhandled event: \(event)")
    }
    return false
  }
}

extension InputController {  // IMKStateSetting
  //! @brief  마우스 이벤트를 잡을 수 있게 한다.
  public override func recognizedEvents(_ sender: Any!) -> Int {
    let client = asClient(sender)
    #if GUREUM_WINDOW_PROBE
      WindowModes.shared.trialBoundary("N")
    #endif
    return Int(receiver.recognizedEvents(client).rawValue)
  }

  //! @brief 자판 전환을 감지한다.
  public override func setValue(_ value: Any, forTag tag: Int, client sender: Any) {
    let client = asClient(sender)
    #if GUREUM_WINDOW_PROBE
      if tag == kTextServiceInputModePropertyTag { WindowModes.shared.trialBoundary("V") }
    #endif
    #if GUREUM_PREVIEW
      if tag == kTextServiceInputModePropertyTag, pendingSelection != nil {
        selectionChanged(PreviewCaps.shared.visibleMode)
        if let pending = pendingSelection, let mode = value as? String,
          mode != pending.mode, pending.applies(to: client)
        {
          return
        }
      }
      if tag == kTextServiceInputModePropertyTag, pendingSelection == nil,
        let mode = value as? String,
        WindowModes.shared.staleEntryReport(mode, from: self, client: client)
      {
        return
      }
      // A delayed report of the previous source must not commit the first
      // jamo if TIS still agrees with the active Hangul composition.
      if tag == kTextServiceInputModePropertyTag, let mode = value as? String,
        mode != receiver.composer.inputMode, receiver.composer.delegate is HangulComposer,
        !receiver.composer.composedString.isEmpty,
        PreviewCaps.shared.visibleMode == receiver.composer.inputMode
      {
        return
      }
    #endif
    if tag == kTextServiceInputModePropertyTag, let mode = value as? String,
      !transitions.accepts(
        mode, current: receiver.composer.inputMode,
        at: ProcessInfo.processInfo.systemUptime)
    {
      return
    }
    receiver.setValue(value, forTag: tag, client: client)
    if tag == kTextServiceInputModePropertyTag, let mode = value as? String {
      WindowModes.shared.externalMode(mode, from: self, client: client)
    }
  }

  public override func activateServer(_ sender: Any!) {
    #if GUREUM_WINDOW_PROBE
      WindowModes.shared.trialBoundary("X")
    #endif
    resetTransitions()
    dlog(true, "server activated")
    super.activateServer(sender)
    if let client = sender as? (IMKTextInput & IMKUnicodeTextInput), receiver != nil {
      #if GUREUM_PREVIEW && !GUREUM_WINDOW_TEST
        // AppKit may activate the next session before WindowServer lists
        // its window first. Resolve only after the activation RPC returns.
        // An actual key, another activation or deactivation wins immediately.
        Self.activeSession = self
        let revision = activationRevision
        let generation = PreviewCaps.shared.generation
        guard !IsSecureEventInputEnabled(), let app = NSWorkspace.shared.frontmostApplication,
          let bundle = app.bundleIdentifier
        else { return }
        let pid = app.processIdentifier
        client.overrideKeyboard(withKeyboardNamed: Configuration.shared.overridingKeyboardName)
        scheduledActivation = revision
        weak var activated = self
        func bind(recheck: Bool) {
          guard let session = Self.activeSession, session.scheduledActivation == revision,
            session === activated, session.activationRevision == revision
          else { return }
          session.scheduledActivation = nil
          guard PreviewCaps.shared.generation == generation, !IsSecureEventInputEnabled(),
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
            let receiver = session.receiver, !receiver.inputting
          else { return }
          let window = FrontWindow.current(for: bundle)
          if !recheck && (window == nil || WindowModes.shared.isCurrentWindow(window)) {
            // A new editor can still see the outgoing document on the first
            // sample. Give WindowServer one more chance to publish the move.
            session.scheduledActivation = revision
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) {
              bind(recheck: true)
            }
            return
          }
          guard let window, window.pid == pid, PreviewCaps.shared.visibleMode != nil,
            receiver.inputClient.bundleIdentifier() == bundle,
            Self.activeSession === session, session.activationRevision == revision,
            PreviewCaps.shared.generation == generation,
            FrontWindow.current(for: bundle) == window
          else { return }
          WindowModes.shared.prepare(session, client: receiver.inputClient, activation: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(35)) {
          bind(recheck: false)
        }
      #else
        WindowModes.shared.prepare(self, client: client, activation: true)
      #endif
    }
  }

  public override func deactivateServer(_ sender: Any!) {
    #if GUREUM_WINDOW_PROBE
      WindowModes.shared.trialBoundary("D")
    #endif
    resetTransitions()
    WindowModes.shared.leave(self)
    dlog(true, "server deactivating")
    if responds(to: #selector(commitComposition(_:))) {
      self.commitComposition(sender)
    }
    super.deactivateServer(sender)
  }
}

extension InputController {  // IMKMouseHandling
  //! @brief  마우스 입력 발생을 커서 옮기기로 간주하고 조합 중지. 만일 마우스 입력 발생을 감지하는 대신 커서 옮기기를 직접 알아낼 수 있으면 이 부분은 제거한다.
  public override func mouseDown(
    onCharacterIndex _: Int, coordinate _: NSPoint, withModifier _: Int,
    continueTracking _: UnsafeMutablePointer<ObjCBool>!, client sender: Any
  ) -> Bool {
    resetTransitions()
    dlog(debugLogging, "LOGGING::EVENT::MOUSEDOWN")
    commitComposition(sender)
    return false
  }
}

extension InputController {  // IMKCustomCommands
  public override func menu() -> NSMenu! {
    guard let original = (NSApplication.shared.delegate as? GureumApplicationDelegate)?.menu,
      let copy = original.copy() as? NSMenu
    else { return nil }
    #if !GUREUM_PREVIEW
      let app = NSWorkspace.shared.frontmostApplication
      windowMenu.install(
        on: copy, pid: app?.processIdentifier, bundle: app?.bundleIdentifier,
        name: app?.localizedName
      )
    #endif
    return copy
  }

  @objc func toggleWindowModes(_ sender: Any) {
    WindowModeSettings.enabled.toggle()
  }

  @objc func chooseWindowRule(_ sender: Any) {
    let app = NSWorkspace.shared.frontmostApplication
    guard windowMenu.apply(sender, pid: app?.processIdentifier, bundle: app?.bundleIdentifier)
    else {
      NSSound.beep()
      return
    }
  }
}

extension InputController {  // IMKServerInput
  // Committing a Composition
  // 조합을 중단하고 현재까지 조합된 글자를 커밋한다.
  @objc public override func commitComposition(_ sender: Any!) {
    let client = asClient(sender)
    dlog(debugLogging, "LOGGING::EVENT::COMMIT-RAW?")
    _ = receiver.commitCompositionEvent(client)
    // super.commitComposition(sender)
  }

  @objc public override func updateComposition() {
    dlog(debugLogging, "LOGGING::EVENT::UPDATE-RAW?")
    dlog(debugInputController, "** InputController -updateComposition")
    receiver.updateCompositionEvent()
    let marked = receiver.markedText()
    if marked.length > 0 {
      client().setMarkedText(
        marked, selectionRange: NSRange(location: marked.length, length: 0),
        replacementRange: replacementRange())
    } else if client().markedRange().length > 0 {
      super.updateComposition()
    }
    dlog(debugInputController, "** InputController -updateComposition ended")
  }

  @objc public override func cancelComposition() {
    dlog(debugLogging, "LOGGING::EVENT::CANCEL-RAW?")
    receiver.cancelCompositionEvent()
    super.cancelComposition()
  }

  // Getting Input Strings and Candidates
  // 현재 입력 중인 글자를 반환한다. -updateComposition: 이 사용
  @objc public override func composedString(_ sender: Any!) -> Any {
    let client = asClient(sender)
    return receiver.composedString(client)
  }

  @objc public override func originalString(_ sender: Any!) -> NSAttributedString {
    let client = asClient(sender)
    return receiver.originalString(client)
  }

  @objc public override func candidates(_ sender: Any!) -> [Any]! {
    let client = asClient(sender)
    return receiver.candidates(client)
  }

  @objc public override func candidateSelected(_ candidateString: NSAttributedString!) {
    receiver.candidateSelected(candidateString)
  }

  @objc public override func candidateSelectionChanged(_ candidateString: NSAttributedString!) {
    receiver.candidateSelectionChanged(candidateString)
  }
}

#if DEBUG
  @objcMembers public class MockInputController: InputController {
    override public init(server: IMKServer, delegate: Any!, client: Any) {
      super.init()
      receiver = InputReceiver(
        server: server, delegate: delegate, client: client as! (IMKTextInput & IMKUnicodeTextInput),
        controller: self)
    }

    func repoduceTextLog(_ text: String) throws {
      for row in text.components(separatedBy: "\n") {
        guard let regex = try? NSRegularExpression(pattern: "LOGGING::([A-Z]+)::(.*)", options: [])
        else {
          throw NSException(
            name: NSExceptionName("MockInputControllerLogParserError"),
            reason: "Log is not readable format", userInfo: nil) as! Error
        }
        let matches = regex.matches(in: row, options: [], range: NSRangeFromString(row))
        let type = matches[1]
        let data = matches[2]
        print("test: \(type) \(data)")
      }
    }

    override public func client() -> (IMKTextInput & NSObjectProtocol)! {
      return receiver.inputClient as? (IMKTextInput & NSObjectProtocol)
    }

    override public func selectionRange() -> NSRange {
      return client().selectedRange()
    }
  }

  extension MockInputController {  // IMKServerInputTextData
    public func inputFlags(_: Int, client sender: Any) -> Bool {
      let client = asClient(sender)
      let result = receiver.input(event: .changeLayout(.toggle, true), client: client)
      if !result.processed {
        // [self cancelComposition]
      }
      return result.processed
    }

    public override func inputText(
      _ string: String!, key keyCode: Int, modifiers flags: Int, client sender: Any
    ) -> Bool {
      let client = asClient(sender)
      print(
        "** InputController -inputText:key:modifiers:client  with string: \(string ?? "(nil)") / keyCode: \(keyCode) / modifier flags: \(flags) / client: \(String(describing: client))"
      )
      guard let key = KeyCode(rawValue: keyCode) else { return false }
      let result = receiver.input(
        text: string, key: key, modifiers: NSEvent.ModifierFlags(rawValue: UInt(flags)),
        client: client)
      if !result.processed {
        // [self cancelComposition]
      }
      return result.processed
    }

    // Committing a Composition
    // 조합을 중단하고 현재까지 조합된 글자를 커밋한다.
    @objc public override func commitComposition(_ sender: Any) {
      let client = asClient(sender)
      receiver.commitCompositionEvent(client)
      // COMMIT triggered
    }

    public override func updateComposition() {
      receiver.updateCompositionEvent()

      let client = receiver.inputClient
      let composed = receiver.markedText()
      let mark = client.markedRange()
      guard composed.length > 0 || mark.length > 0 else { return }
      let markedRange = mark.length > 0 ? mark : client.selectedRange()
      let view = receiver.inputClient as! NSTextView
      view.setMarkedText(
        composed, selectedRange: NSRange(location: composed.length, length: 0),
        replacementRange: markedRange)
    }

    public override func cancelComposition() {
      receiver.cancelCompositionEvent()

      let client = receiver.inputClient
      let view = receiver.inputClient as! NSTextView
      let markedRange = client.markedRange()
      view.setMarkedText(
        "", selectedRange: NSRange(location: markedRange.location, length: 0),
        replacementRange: markedRange)
    }

    // Getting Input Strings and Candidates
    // 현재 입력 중인 글자를 반환한다. -updateComposition: 이 사용
    public override func composedString(_ sender: Any) -> Any {
      let client = asClient(sender)
      return receiver.composedString(client)
    }

    public override func originalString(_ sender: Any) -> NSAttributedString {
      let client = asClient(sender)
      return receiver.originalString(client)
    }

    public override func candidates(_ sender: Any) -> [Any]? {
      let client = asClient(sender)
      return receiver.candidates(client)
    }

    public override func candidateSelected(_ candidateString: NSAttributedString!) {
      receiver.candidateSelected(candidateString)
    }

    public override func candidateSelectionChanged(_ candidateString: NSAttributedString!) {
      receiver.candidateSelectionChanged(candidateString)
    }
  }

  extension MockInputController {  // IMKStateSetting
    //! @brief  마우스 이벤트를 잡을 수 있게 한다.
    public override func recognizedEvents(_ sender: Any) -> Int {
      let client = asClient(sender)
      return Int(receiver.recognizedEvents(client).rawValue)
    }

    //! @brief 자판 전환을 감지한다.
    public override func setValue(_ value: Any, forTag tag: Int, client sender: Any) {
      super.setValue(value, forTag: tag, client: sender)
    }
  }
#endif
