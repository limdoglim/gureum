//
//  CompositionRegressionTests.swift
//  GureumTests
//

import AppKit
import InputMethodKit
import XCTest

@testable import GureumCore

final class CompositionRegressionTests: XCTestCase {
  private var previousConfiguration: Configuration!
  private var app: VirtualApp!
  private let suite = "org.youknowone.Gureum.composition-tests"

  override func setUp() {
    super.setUp()
    previousConfiguration = Configuration.shared
    Configuration.shared = Configuration(suiteName: suite)!
    Configuration.shared.removePersistentDomain(forName: suite)
    Configuration.shared.inputModeExchangeKey = (.space, .shift)
    app = VirtualApp()
    app.controller.setValue(
      GureumInputSource.han2.rawValue, forTag: kTextServiceInputModePropertyTag, client: app.client)
  }

  override func tearDown() {
    app = nil
    Configuration.shared.removePersistentDomain(forName: suite)
    Configuration.shared = previousConfiguration
    super.tearDown()
  }

  // Go through the real event handler. VirtualApp.inputText adds a second
  // update even for unhandled events and can conceal a missing commit.
  @discardableResult
  private func press(
    _ key: KeyCode, _ characters: String, _ flags: NSEvent.ModifierFlags = []
  ) -> Bool {
    let event = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
      characters: characters, charactersIgnoringModifiers: characters,
      isARepeat: false, keyCode: UInt16(key.rawValue))!
    return app.controller.handle(event, client: app.client)
  }

  private func typeHan() {
    XCTAssertTrue(press(.ansiG, "g"))
    XCTAssertTrue(press(.ansiK, "k"))
    XCTAssertTrue(press(.ansiS, "s"))
  }

  func testShiftReturnCommitsInitialConsonantsOnceBeforeHostNewline() {
    press(.ansiR, "r")
    press(.ansiS, "s")
    press(.ansiE, "e")
    XCTAssertEqual(app.client.string, "ㄱㄴㄷ")
    XCTAssertFalse(press(.return, "\r", .shift))
    XCTAssertFalse(app.controller.receiver.inputting)
    XCTAssertFalse(app.client.hasMarkedText())
    XCTAssertEqual(app.client.string, "ㄱㄴㄷ")
    app.client.insertText("\n", replacementRange: app.client.selectedRange())
    app.controller.commitComposition(app.client)
    XCTAssertEqual(app.client.string, "ㄱㄴㄷ\n")
  }

  func testSelectionIsReplacedOnceAtUTF16PositionAndCaretFollowsMark() {
    app.client.string = "😀선택끝"
    app.client.setSelectedRange(NSRange(location: 2, length: 2))
    typeHan()
    XCTAssertEqual(app.client.string, "😀한끝")
    XCTAssertEqual(app.client.markedRange(), NSRange(location: 2, length: 1))
    XCTAssertEqual(app.client.selectedRange(), NSRange(location: 3, length: 0))
    XCTAssertFalse(press(.return, "\r"))
    XCTAssertEqual(app.client.string, "😀한끝")
    XCTAssertFalse(app.client.hasMarkedText())
    XCTAssertEqual(app.client.selectedRange(), NSRange(location: 3, length: 0))
    XCTAssertFalse(app.controller.receiver.inputting)
  }

  func testUnconsumedEventsAndToggleDoNotClearPlainSelection() {
    app.client.string = "앞선택뒤"
    let selection = NSRange(location: 1, length: 2)
    app.client.setSelectedRange(selection)
    XCTAssertFalse(press(.ansiC, "c", .command))
    XCTAssertEqual(app.client.selectedRange(), selection)
    XCTAssertFalse(press(.return, "\r"))
    XCTAssertEqual(app.client.selectedRange(), selection)
    XCTAssertTrue(press(.space, " ", .shift))
    XCTAssertEqual(app.client.selectedRange(), selection)
    XCTAssertEqual(app.client.string, "앞선택뒤")
  }

  func testBackspaceWithoutCharactersRemovesOnlyOneJamo() {
    app.client.string = "앞"
    app.client.setSelectedRange(NSRange(location: 1, length: 0))
    typeHan()
    for expected in ["앞하", "앞ㅎ", "앞"] {
      XCTAssertTrue(
        app.controller.inputText(
          nil, key: KeyCode.delete.rawValue, modifiers: 0, client: app.client))
      XCTAssertEqual(app.client.string, expected)
    }
    XCTAssertFalse(app.client.hasMarkedText())
    XCTAssertFalse(press(.delete, "\u{7f}"))
    XCTAssertEqual(app.client.string, "앞")
  }

  func testDelayedCommitAfterClientUnmarkPreservesNewSelection() {
    app.client.string = "기존"
    app.client.setSelectedRange(NSRange(location: 2, length: 0))
    typeHan()
    app.client.unmarkText()
    let selection = NSRange(location: 0, length: 2)
    app.client.setSelectedRange(selection)
    app.controller.commitComposition(app.client)
    app.controller.commitComposition(app.client)
    XCTAssertEqual(app.client.string, "기존한")
    XCTAssertEqual(app.client.selectedRange(), selection)
    XCTAssertTrue(press(.ansiR, "r"))
    XCTAssertEqual(app.client.string, "ㄱ한")
  }

  func testToggleFlushesMarkBeforeFirstRomanKey() {
    typeHan()
    XCTAssertTrue(press(.space, " ", .shift))
    XCTAssertFalse(app.client.hasMarkedText())
    XCTAssertTrue(press(.ansiA, "a"))
    app.controller.commitComposition(app.client)
    XCTAssertEqual(app.client.string, "한a")
    XCTAssertFalse(app.controller.receiver.inputting)
  }
}

final class LayoutTransitionTests: XCTestCase {
  func testLateEchoSuppressedOnce() {
    var transitions = LayoutTransitions()
    transitions.requested("en", at: 0)
    transitions.requested("ko", at: 0.01)
    XCTAssertTrue(transitions.accepts("ko", current: "ko", at: 0.02))
    XCTAssertFalse(transitions.accepts("en", current: "ko", at: 0.03))
    XCTAssertTrue(transitions.accepts("en", current: "ko", at: 0.04))
  }

  func testExplicitModeAfterClickFocusChangeOrTimeout() {
    var transitions = LayoutTransitions()
    transitions.requested("en", at: 0)
    transitions.requested("ko", at: 0.01)
    transitions.reset()
    XCTAssertTrue(transitions.accepts("en", current: "ko", at: 0.02))
    transitions.requested("en", at: 1)
    transitions.requested("ko", at: 1.01)
    XCTAssertTrue(transitions.accepts("en", current: "ko", at: 1.25))
    transitions.requested("en", at: 2)
    transitions.requested("ko", at: 2.01)
    XCTAssertTrue(transitions.accepts("other", current: "ko", at: 2.02))
  }

  func testRightKeyConsumesOnlySelectedDownOnce() {
    var transitions = LayoutTransitions()
    let usage = kHIDUsage_KeyboardRightGUI
    XCTAssertFalse(transitions.flagsChanged(key: .command, flags: .command, usage: usage))
    XCTAssertTrue(transitions.flagsChanged(key: .rightCommand, flags: .command, usage: usage))
    XCTAssertFalse(transitions.flagsChanged(key: .rightCommand, flags: .command, usage: usage))
    XCTAssertFalse(transitions.flagsChanged(key: .rightCommand, flags: [], usage: usage))
    XCTAssertTrue(transitions.flagsChanged(key: .rightCommand, flags: .command, usage: usage))
  }
}
