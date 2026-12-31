import AppKit
import SwiftUI

@main
@MainActor
enum SetupApp {
  static func main() throws {
    let args = CommandLine.arguments
    if args.dropFirst().elementsEqual(["--self-test"]) {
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
    let installer = Bundle.main.bundleIdentifier == "org.youknowone.Gureum.preview.setup"
    let section = installer ? "guide" : (args.count > 1 ? args[1] : "keys")
    let target = section == "apps" && args.count > 2 ? args[2] : ""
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
    win.title = installer ? "구름 설정 도우미" : "구름 환경설정"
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
