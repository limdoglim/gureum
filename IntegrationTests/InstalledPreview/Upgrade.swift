// Exercise the same swap and restart calls as Setup. Never launch the
// replacement here: only the shipping restart path may make the test pass.
import AppKit
import Carbon

@main
@MainActor
enum Upgrade {
  private static let oldVersion = "1.13.3-preview.5"
  private static let newVersion = "1.13.3-preview.16"
  private static let fm = FileManager.default

  private static func fixture() throws -> URL {
    let env = ProcessInfo.processInfo.environment
    guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
      env["GITHUB_REPOSITORY"] == "limdoglim/gureum", env["VERSION"] == "16",
      CommandLine.arguments.count == 2, Setup.version == newVersion
    else { throw SetupError("a disposable preview.16 runner is required") }
    let binary = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let root = binary.deletingLastPathComponent()
    let source = root.appendingPathComponent(
      "GureumPreview-" + newVersion + "/Gureum.app/Contents/Resources/GureumPreview.app")
    guard binary.lastPathComponent == "upgrade",
      root.lastPathComponent.hasPrefix("gureum-installed."),
      root.deletingLastPathComponent().path
        == URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath().path,
      fm.fileExists(atPath: root.appendingPathComponent("original").path),
      URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath().path == source.path
    else { throw SetupError("unexpected upgrade workspace") }
    return source
  }

  private static func installedProcesses() throws -> [NSRunningApplication] {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Setup.bundle)
      .filter { !$0.isTerminated }
    let location = Setup.installed.resolvingSymlinksInPath()
    let executable = location.appendingPathComponent("Contents/MacOS/GureumPreview")
    guard apps.count <= 1,
      apps.allSatisfy({
        $0.processIdentifier > 1 && $0.bundleURL?.resolvingSymlinksInPath().path == location.path
          && $0.executableURL?.resolvingSymlinksInPath().path == executable.path
      })
    else { throw SetupError("unexpected preview location or duplicate processes") }
    return apps
  }

  private static func original() async throws -> NSRunningApplication {
    let before = Diagnostics.read()
    guard before.installedVersion == oldVersion, before.abc, before.qwerty, before.han2,
      !IsSecureEventInputEnabled(), Diagnostics.selectQwerty()
    else { throw SetupError("preview.5 and its enabled layouts are required") }
    // A runner with no focused text field may defer starting IMK after TIS selection.
    try await Task.sleep(nanoseconds: 1_000_000_000)
    if try installedProcesses().isEmpty {
      let config = NSWorkspace.OpenConfiguration()
      config.activates = false
      config.addsToRecentItems = false
      config.allowsRunningApplicationSubstitution = false
      _ = try await NSWorkspace.shared.openApplication(at: Setup.installed, configuration: config)
    }
    for _ in 0..<80 {
      if let app = try installedProcesses().first, app.isFinishedLaunching,
        Diagnostics.read().selected == Setup.bundle + ".qwerty"
      {
        return app
      }
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    throw SetupError("preview.5 did not start with QWERTY selected")
  }

  private static func verifyBackup(_ backup: URL, inode: NSNumber) throws {
    let backups = fm.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Application Support/GureumPreview/Backups")
    guard backup.deletingLastPathComponent().deletingLastPathComponent().path == backups.path,
      try fm.attributesOfItem(atPath: backup.path)[.systemFileNumber] as? NSNumber == inode,
      let info = try PropertyListSerialization.propertyList(
        from: Data(contentsOf: backup.appendingPathComponent("Contents/Info.plist")),
        format: nil) as? [String: Any],
      info["GureumPreviewVersion"] as? String == oldVersion
    else { throw SetupError("backup did not preserve the original preview.5 bundle") }
  }

  private static func run() async throws {
    let source = try fixture()
    try Installer.validate(source)
    let host = NSApplication.shared
    _ = host.setActivationPolicy(.prohibited)
    host.finishLaunching()
    let warmed = try await original()
    guard let old = try Restart.capture(), old.isEqual(warmed) else {
      throw SetupError("preview.5 identity changed before the update")
    }
    let oldPID = old.processIdentifier
    let initial = Diagnostics.read()
    guard
      let inode = try fm.attributesOfItem(atPath: Setup.installed.path)[.systemFileNumber]
        as? NSNumber,
      initial.selected == Setup.bundle + ".qwerty", initial.previewEnabled, !old.isTerminated
    else { throw SetupError("missing live pre-upgrade state") }
    print("upgrade-before", oldVersion, "pid", oldPID, "selected", initial.selected)
    let paused = try await Restart.pauseInput(previous: old)
    guard paused.original == initial.selected,
      Diagnostics.read().selected == "com.apple.keylayout.ABC"
    else { throw SetupError("input was not safely paused before replacement") }
    print("upgrade-paused ABC")
    guard let backup = try Installer.install(source: source, destination: Setup.installed)
    else { throw SetupError("expected an upgrade, got a fresh install") }
    let pid = try await Restart.apply(previous: old, backup: backup, paused: paused)
    try verifyBackup(backup, inode: inode)
    try Installer.validate(Setup.installed)
    guard pid != oldPID else { throw SetupError("old process was reused") }
    for _ in 0..<50 {
      if old.isTerminated { break }
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    guard old.isTerminated else { throw SetupError("preview.5 did not exit") }
    let deadline = Date().addingTimeInterval(8)
    var verified = false
    var directCaps: String?
    while Date() < deadline {
      if let replacement = try installedProcesses().first, replacement.processIdentifier == pid,
        replacement.isFinishedLaunching,
        await Restart.confirm(replacement, directStatus: { directCaps = $0 })
      {
        verified = true
        break
      }
      try await Task.sleep(nanoseconds: 100_000_000)
    }
    guard verified else { throw SetupError("no live preview.16 confirmation for replacement PID") }
    guard directCaps == "off" else {
      throw SetupError("expected direct Caps Lock off after a legacy F19 upgrade")
    }
    let after = Diagnostics.read()
    print(
      "upgrade-after", after.installedVersion ?? "missing", "pid", pid, "selected", after.selected)
    guard after.installedVersion == newVersion, after.abc, after.qwerty, after.han2,
      after.selected == initial.selected, after.previewEnabled == initial.previewEnabled
    else { throw SetupError("upgrade changed the mode, F19 preference or enabled layouts") }
    let retry = try await Restart.apply()
    guard retry == pid, try installedProcesses().first?.processIdentifier == pid,
      Diagnostics.read().selected == initial.selected
    else { throw SetupError("an unnecessary second restart occurred or mode changed") }
    print(
      "upgrade PASS preview.5 -> preview.16 backup, old exit, new PID, live version, QWERTY, retry")
  }

  static func main() async {
    do { try await run() } catch {
      print("upgrade FAILED", error.localizedDescription)
      exit(1)
    }
  }
}
