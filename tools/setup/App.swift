import AppKit
import SwiftUI

/// Both launch paths share the same screen. The first window owns navigation,
/// including when the user opens the standalone installer after the menu.
@MainActor
private enum GuideWindow {
  static let setup = Setup.suite + ".setup"
  static let settings = Setup.suite + ".settings"
  static let event = Notification.Name(Setup.suite + ".Navigate")

  static func route(_ page: String, target: String) -> String {
    if page == "apps" { return "apps/" + String(target.prefix(256)) }
    return ["guide", "test", "keys"].contains(page) ? page : "keys"
  }

  static func reusable(
    own: String, other: String, sameBuild: Bool, installed: Bool, older: Bool
  ) -> Bool {
    guard older, sameBuild, own == setup || own == settings else { return false }
    if other == settings { return installed }
    return other == setup
  }

  static func reuse(_ page: String, target: String) -> Bool {
    let me = NSRunningApplication.current
    guard let own = me.bundleIdentifier,
      let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    else { return false }
    for id in [setup, settings] {
      for peer in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
        guard !peer.isTerminated, peer.processIdentifier != me.processIdentifier,
          let url = peer.bundleURL, let bundle = Bundle(url: url),
          let executable = bundle.executableURL?.resolvingSymlinksInPath(),
          executable == peer.executableURL?.resolvingSymlinksInPath(),
          executable.lastPathComponent == (id == setup ? "Gureum" : "GureumSettings")
        else { continue }
        let older: Bool
        if let first = peer.launchDate, let second = me.launchDate, first != second {
          older = first < second
        } else {
          older = peer.processIdentifier < me.processIdentifier
        }
        // A new installer must still be able to replace an old version.
        let helper = Setup.installed.appendingPathComponent("Contents/Helpers/GureumSettings.app")
        guard
          reusable(
            own: own, other: id,
            sameBuild: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == build,
            installed: url.resolvingSymlinksInPath().path == helper.resolvingSymlinksInPath().path,
            older: older)
        else { continue }
        _ = peer.activate(options: [.activateAllWindows])
        DistributedNotificationCenter.default().postNotificationName(
          event, object: route(page, target: target), userInfo: nil, deliverImmediately: true)
        return true
      }
    }
    return false
  }

  static func selfTest() {
    for own in [setup, settings] {
      for other in [setup, settings] {
        precondition(
          reusable(own: own, other: other, sameBuild: true, installed: true, older: true))
        precondition(
          !reusable(own: own, other: other, sameBuild: false, installed: true, older: true))
        precondition(
          !reusable(own: own, other: other, sameBuild: true, installed: true, older: false))
      }
    }
    precondition(
      !reusable(own: setup, other: settings, sameBuild: true, installed: false, older: true))
    precondition(route("apps", target: "example.test") == "apps/example.test")
    precondition(route("bad", target: "") == "keys")
    print("Setup and settings single window routing OK")
  }
}

@main
@MainActor
enum SetupApp {
  static func main() throws {
    let args = CommandLine.arguments
    if args.dropFirst().elementsEqual(["--self-test"]) {
      GuideWindow.selfTest()
      JumpLocalStatus.selfTest()
      Setup.selfTest()
      Preferences.selfTest()
      if FileManager.default.fileExists(atPath: Setup.payload.path) {
        try Installer.validate(Setup.payload)
        print("Setup payload OK")
      }
      return
    }
    let app = NSApplication.shared
    let delegate = SetupDelegate()
    app.delegate = delegate
    _ = app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
  }
}

@MainActor
private final class SetupDelegate: NSObject, NSApplicationDelegate {
  private var window: NSWindow?
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  func applicationDidFinishLaunching(_ notice: Notification) {
    let args = CommandLine.arguments
    let installer = Bundle.main.bundleIdentifier == GuideWindow.setup
    let section = installer ? "guide" : (args.count > 1 ? args[1] : "keys")
    let target = section == "apps" && args.count > 2 ? args[2] : ""
    if GuideWindow.reuse(section, target: target) {
      NSApp.terminate(nil)
      return
    }
    let main = NSMenu()
    let app = NSMenu()
    app.addItem(withTitle: "창 닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    app.addItem(withTitle: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
    let edit = NSMenu(title: "편집")
    for (name, action, key) in [
      ("오려두기", "cut:", "x"), ("복사", "copy:", "c"), ("붙여넣기", "paste:", "v"),
      ("전체 선택", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
    }
    main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
    NSApp.mainMenu = main
    let host = NSHostingController(rootView: Guide(section: section, target: target))
    let win = NSWindow(contentViewController: host)
    win.identifier = NSUserInterfaceItemIdentifier("GureumGuide")
    win.title = "구름 미리보기"
    win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    win.isReleasedWhenClosed = false
    win.setContentSize(NSSize(width: 805, height: 655))
    win.center()
    win.setFrameAutosaveName("GureumGuideWindow")
    window = win
    win.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }
}
