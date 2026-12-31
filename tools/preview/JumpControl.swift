import AppKit
import ApplicationServices
import Carbon
import IOKit.hidsystem

/// Client-side only. Jump must forward Control-Space and the remote Mac
/// must have the previous-input-source shortcut assigned to it.
enum JumpControl {
  private static let viewer = JumpSender.viewer

  static func trusted(prompt: Bool = false) -> Bool {
    #if GUREUM_SCOPED_AX
      if #available(macOS 27.3, *) {
        let options: [String: Any] = [
          kAXTrustedCheckOptionTargetBundleIdentifier as String: viewer,
          kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt,
        ]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
      }
    #endif
    // Do not request global access on systems without per-app grants.
    return AXIsProcessTrusted()
  }

  private static func read(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success
    else { return nil }
    return value
  }

  private static func child(_ node: AXUIElement, _ name: String, pid: pid_t) -> AXUIElement? {
    guard let value = read(node, name), CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return nil }
    let element = value as! AXUIElement
    var owner: pid_t = 0
    guard AXUIElementGetPid(element, &owner) == .success, owner == pid,
      AXUIElementSetMessagingTimeout(element, 0.08) == .success
    else { return nil }
    return element
  }

  private static func session(_ pid: pid_t) -> Bool {
    let app = AXUIElementCreateApplication(pid)
    guard AXUIElementSetMessagingTimeout(app, 0.08) == .success,
      let window = child(app, kAXFocusedWindowAttribute, pid: pid),
      read(window, kAXRoleAttribute) as? String == kAXWindowRole,
      read(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
      let focus = child(app, kAXFocusedUIElementAttribute, pid: pid),
      read(focus, kAXRoleAttribute) as? String == kAXScrollAreaRole,
      let parent = child(focus, kAXTopLevelUIElementAttribute, pid: pid)
    else { return false }
    return CFEqual(parent, window)
  }

  private struct Stroke: Equatable {
    let key: Int
    let down: Bool
    let type: CGEventType
    let flags: CGEventFlags
  }

  // Represent the physical left Control in both generic and side-specific flags.
  private static let leftControl: CGEventFlags = [
    .maskControl, CGEventFlags(rawValue: UInt64(NX_DEVICELCTLKEYMASK)),
  ]
  private static let shortcut = [
    Stroke(key: kVK_Control, down: true, type: .flagsChanged, flags: leftControl),
    Stroke(key: kVK_Space, down: true, type: .keyDown, flags: leftControl),
    Stroke(key: kVK_Space, down: false, type: .keyUp, flags: leftControl),
    Stroke(key: kVK_Control, down: false, type: .flagsChanged, flags: []),
  ]

  private static func send<Event>(
    prepare: (Stroke) -> Event?, valid: () -> Bool, post: (Event) -> Void
  ) -> Bool {
    // Prepare every release before pressing anything. If focus changes,
    // release only what we pressed and only in the original process.
    let events = shortcut.compactMap(prepare)
    guard events.count == 4, valid() else { return false }
    post(events[0])
    defer { post(events[3]) }
    guard valid() else { return false }
    post(events[1])
    post(events[2])
    return true
  }

  private static func matches(
    _ window: FrontWindow, current: FrontWindow?, bundle: String?, pid: pid_t, secure: Bool
  ) -> Bool {
    !secure && bundle == viewer && window.bundle == viewer
      && pid > 0 && pid == window.pid && current == window
  }

  /// Call off the IMK thread. Success means posted, not acknowledged by Jump.
  static func deliver(to app: NSRunningApplication, window: FrontWindow, stillValid: () -> Bool)
    -> Bool
  {
    let pid = app.processIdentifier
    let end = ProcessInfo.processInfo.systemUptime + 0.25
    func valid() -> Bool {
      stillValid() && !app.isTerminated && app.isActive
        && matches(
          window, current: FrontWindow.current(for: viewer), bundle: app.bundleIdentifier,
          pid: pid, secure: IsSecureEventInputEnabled())
        && ProcessInfo.processInfo.systemUptime < end
    }
    guard valid(), trusted(), session(pid), trusted(),
      let source = CGEventSource(stateID: .privateState)
    else { return false }
    source.localEventsSuppressionInterval = 0
    return send(
      prepare: { stroke in
        guard
          let event = CGEvent(
            keyboardEventSource: source, virtualKey: CGKeyCode(stroke.key), keyDown: stroke.down)
        else { return nil }
        event.type = stroke.type
        event.flags = stroke.flags
        return event
      }, valid: valid,
      post: { (event: CGEvent) in
        if !app.isTerminated { event.postToPid(pid) }
      })
  }

  static func selfTest() {
    let target = FrontWindow(bundle: viewer, pid: 42, id: 101)
    let other = FrontWindow(bundle: viewer, pid: 42, id: 102)
    func allowed(_ current: FrontWindow?, _ bundle: String, _ pid: pid_t, _ secure: Bool) -> Bool {
      matches(target, current: current, bundle: bundle, pid: pid, secure: secure)
    }
    precondition(allowed(target, viewer, 42, false))
    precondition(!allowed(target, viewer, 42, true))
    precondition(!allowed(target, viewer, 41, false))
    precondition(!allowed(target, "com.example.editor", 42, false))
    precondition(!allowed(other, viewer, 42, false) && !allowed(nil, viewer, 42, false))
    precondition(leftControl.contains(.maskControl) && leftControl.rawValue & 1 == 1)
    var posted: [Stroke] = []
    func simulate(_ checks: [Bool], failKey: Int? = nil) -> Bool {
      posted.removeAll()
      var decisions = checks.makeIterator()
      return send(
        prepare: { $0.key == failKey ? nil : $0 },
        valid: { decisions.next() ?? false }, post: { posted.append($0) })
    }
    precondition(!simulate([false]) && posted.isEmpty)
    precondition(!simulate([true, true], failKey: kVK_Space) && posted.isEmpty)
    precondition(!simulate([true, false]) && posted == [shortcut[0], shortcut[3]])
    precondition(simulate([true, true]))
    precondition(posted.map(\.key) == [kVK_Control, kVK_Space, kVK_Space, kVK_Control])
    precondition(posted.map(\.down) == [true, true, false, false])
    precondition(posted.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
    precondition(posted.map(\.flags) == [leftControl, leftControl, leftControl, []])
    print("Jump Control-Space shortcut, focus checks and modifier cleanup OK")
  }
}
