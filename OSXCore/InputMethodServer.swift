//
//  InputMethodServer.swift
//  OSX
//
//  Created by yuaming on 2018. 9. 20..
//  Copyright © 2018 youknowone.org. All rights reserved.
//

import Foundation
import InputMethodKit
import SwiftIOKit

let debugInputServer = false
let debugIOKitEvent = false

extension IMKServer {
  convenience init?(bundle: Bundle) {
    guard let connectionName = bundle.infoDictionary!["InputMethodConnectionName"] as? String else {
      return nil
    }
    self.init(name: connectionName, bundleIdentifier: bundle.bundleIdentifier)
  }
}

class IOKitty {
  let service: SIOService
  let connect: SIOConnect
  let manager: IOHIDManager
  private var defaultCapsLockState: Bool = false
  var capsLockDate: Date?
  var rollback: (() -> Void)?

  init?() {
    guard let _service = SIOService(name: kIOHIDSystemClass) else {
      return nil
    }
    service = _service
    guard
      let _connect = try? service.open(owningTask: mach_task_self_, type: kIOHIDParamConnectType)
        .get()
    else {
      return nil
    }
    connect = _connect

    defaultCapsLockState = (try? connect.getModifierLock(selector: .capsLock).get()) ?? false

    manager = IOHIDManager.create()
    manager.setDeviceMatching(page: kHIDPage_GenericDesktop, usage: kHIDUsage_GD_Keyboard)
    manager.setInputValueMatching(min: kHIDUsage_KeyboardCapsLock, max: kHIDUsage_KeyboardCapsLock)

    let _self = Unmanaged.passUnretained(self)
    // Set input value callback
    manager.registerInputValueCallback(
      {
        inContext, _, _, value in
        let usage = Int(value.element.usage)
        guard usage == kHIDUsage_KeyboardCapsLock,
          Configuration.shared.enableCapslockToToggleInputMode
        else { return }
        guard let inContext = inContext else {
          dlog(true, "IOKit callback inContext is nil - impossible")
          return
        }

        let pressed = value.integerValue > 0
        let state = Unmanaged<IOKitty>.fromOpaque(inContext).takeUnretainedValue()
        if pressed {
          state.capsLockDate = Date()
        } else {
          if state.defaultCapsLockState || (state.capsLockDate != nil && !state.capsLockTriggered) {
            state.defaultCapsLockState.toggle()
            state.rollback?()
          } else {
            _ = state.connect.setModifierLock(
              selector: .capsLock, state: state.defaultCapsLockState)
          }
          state.rollback = nil
          state.capsLockDate = nil
        }
      }, context: _self.toOpaque())

    manager.schedule(runloop: .current, mode: .default)
    let r = manager.open()
    if r != kIOReturnSuccess {
      dlog(debugIOKitEvent, "IOHIDManagerOpen failed")
    }
  }

  deinit {
    manager.unschedule(runloop: .current, mode: .default)
    manager.unregisterInputValueCallback()
    let r = manager.close()
    assert(r == 0)
  }

  var capsLockTriggered: Bool {
    dlog(debugIOKitEvent, "  triggered: date \(String(describing: capsLockDate))")
    guard let capsLockDate = capsLockDate else {
      return false
    }
    let interval = Date().timeIntervalSince(capsLockDate)
    dlog(debugIOKitEvent, "  triggered: interval \(interval)")
    return interval < 0.5
  }

}

//! @brief  공통적인 OSX의 입력기 구조를 다룬다.
//!
//! InputManager는 @ref InputController 또는 테스트코드에 해당하는 외부에서 입력을 받아 입력기에서 처리 후 결과 값을 보관한다. 처리 후 그 결과를 확인하는 것은 사용자의 몫이다.
//!
//! IMKServer나 클라이언트와 무관하게 입력 값에 대해 출력 값을 생성해 내는 입력기. 입력 뿐만 아니라 여러 키보드 간 전환이나 입력기에 관한 단축키 등 입력기에 관한 모든 기능을 다룬다.
//!
//! @coclass    IMKServer DelegatedComposer
// TODO: InputTextDelegate를 제거하고 서버만 관리하도록 한다
public class InputMethodServer {
  public static let shared = InputMethodServer()
  //! @brief  현재 입력중인 서버
  let server: IMKServer
  //! @property
  let candidates: IMKCandidates
  //! @brief  입력기가 inputText: 문맥에 있는지 여부를 저장
  let io: IOKitty?

  convenience init() {
    let bundle = Bundle.main
    var name = bundle.infoDictionary!["InputMethodConnectionName"] as! String
    #if DEBUG
      if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
        name += "_Test" + String(describing: Int.random(in: 0..<0x10000))
      } else {
        name += "_Debug"
      }
    #endif

    self.init(name: name)
  }

  init(name: String) {
    dlog(debugInputServer, "** InputMethodServer Init")

    server = IMKServer(name: name, bundleIdentifier: Bundle.main.bundleIdentifier)
    candidates = IMKCandidates(server: server, panelType: kIMKSingleColumnScrollingCandidatePanel)
    // candidates.setSelectionKeysKeylayout(TISInputSource.currentKeyboardLayout())

    #if GUREUM_PREVIEW
      // PreviewCaps manages its own opt-in Caps Lock listener. Do not open a second one.
      io = nil
    #else
      io = IOKitty()
    #endif
    dlog(debugInputServer, "\t%@", description)
  }

  var description: String {
    return """
      <InputMethodServer server: "\(String(describing: server))" candidates: "\(String(describing: candidates))">
      """
  }

  func showOrHideCandidates(controller: InputController) {
    showOrHideCandidates(composer: controller.receiver.composer)
  }

  func showOrHideCandidates(composer: Composer) {
    if composer.hasCandidates {
      candidates.update()
      candidates.show(kIMKLocateCandidatesLeftHint)
    } else if candidates.isVisible() {
      candidates.hide()
    }
  }
}
