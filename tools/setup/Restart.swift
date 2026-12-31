import AppKit
import Carbon
import Darwin

/// Called only by an explicit update or retry in the installer.
@MainActor
enum Restart {
  private static let abc = "com.apple.keylayout.ABC"
  private static var active: [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: Setup.bundle)
      .filter { !$0.isTerminated }
  }

  final class Reply: NSObject {
    let nonce = UUID().uuidString
    let pid: pid_t
    var ready = false
    var directCaps: String?
    var capsLatch: String?
    var jumpSender: String?
    init(pid: pid_t) { self.pid = pid }
    @objc func check(_ note: Notification) {
      guard note.object as? String == nonce,
        (note.userInfo?["pid"] as? NSNumber)?.int32Value == pid,
        note.userInfo?["version"] as? String == Setup.version
      else { return }
      capsLatch = note.userInfo?["capsLatch"] as? String
      directCaps = note.userInfo?["directCaps"] as? String
      jumpSender = note.userInfo?["jumpSender"] as? String
      ready = true
    }
  }

  private static func canonical(_ url: URL) -> String {
    url.standardizedFileURL.resolvingSymlinksInPath().path
  }

  // A Finder download may run from a read-only App Translocation mount.
  // Never trust a path component, a bundle ID, or a matching build alone.
  static func translocatedRoot(
    mount: URL, source: URL, fileSystem: String, readOnly: Bool,
    backing: URL, candidate: URL
  ) -> Bool {
    guard fileSystem == "nullfs", readOnly, source.isFileURL, candidate.isFileURL,
      backing.isFileURL, mount.isFileURL, source.path.hasPrefix("/"),
      backing.lastPathComponent == "GureumPreview.app",
      UUID(uuidString: mount.lastPathComponent) != nil,
      mount.deletingLastPathComponent().lastPathComponent == "AppTranslocation",
      canonical(source) == canonical(backing)
    else { return false }
    return canonical(candidate) == canonical(mount.appendingPathComponent("d/GureumPreview.app"))
  }

  // An atomic rename preserves the identity of the directory, executable and
  // Info.plist. The translocated view exposes the same inodes on another device.
  struct Generation: Equatable {
    static let members = ["", "Contents/MacOS/GureumPreview", "Contents/Info.plist"]
    let device: dev_t
    let inodes: [ino_t]

    init?(_ root: URL) {
      var nodes = [ino_t]()
      var volume: dev_t?
      for name in Self.members {
        var info = stat()
        guard lstat(root.appendingPathComponent(name).path, &info) == 0,
          info.st_mode & S_IFMT == (name.isEmpty ? S_IFDIR : S_IFREG),
          volume == nil || volume == info.st_dev
        else { return nil }
        volume = info.st_dev
        nodes.append(info.st_ino)
      }
      guard let volume else { return nil }
      device = volume
      inodes = nodes
    }
  }

  static func sameTranslocatedBundle(
    _ candidate: URL, as original: URL, mountedFrom: URL? = nil
  ) -> Bool {
    var volume = statfs()
    guard statfs(candidate.path, &volume) == 0 else { return false }
    func field<T>(_ value: inout T) -> String {
      withUnsafeBytes(of: &value) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
    let mount = field(&volume.f_mntonname)
    let source = field(&volume.f_mntfromname)
    guard mount.hasPrefix("/"), source.hasPrefix("/") else { return false }
    let fs = field(&volume.f_fstypename)
    func mounted(at backing: URL) -> Bool {
      translocatedRoot(
        mount: URL(fileURLWithPath: mount), source: URL(fileURLWithPath: source),
        fileSystem: fs, readOnly: volume.f_flags & UInt32(MNT_RDONLY) != 0,
        backing: backing, candidate: candidate)
    }
    // f_mntfromname can retain the path from before a rename swap. Even
    // then require the actual mounted files to match the verified backup.
    guard mounted(at: original) || mountedFrom.map(mounted(at:)) == true,
      let first = Generation(candidate), let second = Generation(original),
      first.device != second.device, first.inodes == second.inodes
    else { return false }
    return Generation.members.dropFirst().allSatisfy { part in
      FileManager.default.contentsEqual(
        atPath: candidate.appendingPathComponent(part).path,
        andPath: original.appendingPathComponent(part).path)
    }
  }

  private static func liveRoots(_ app: NSRunningApplication) -> Set<URL>? {
    guard app.bundleIdentifier == Setup.bundle, !app.isTerminated,
      app.processIdentifier > 1, app.processIdentifier != getpid(),
      let current = NSRunningApplication(processIdentifier: app.processIdentifier),
      !current.isTerminated, current.bundleIdentifier == Setup.bundle,
      app.isEqual(current), current.launchDate == app.launchDate,
      let bundle = current.bundleURL, let executable = current.executableURL
    else { return nil }
    let executableRoot = executable.deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    guard
      canonical(executable)
        == canonical(executableRoot.appendingPathComponent("Contents/MacOS/GureumPreview"))
    else { return nil }
    // LaunchServices may report one logical URL and one translocated URL.
    return Set([bundle, executableRoot])
  }

  private static func matches(
    _ app: NSRunningApplication, at path: URL, movedFrom: URL? = nil
  ) -> Bool {
    guard let roots = liveRoots(app) else { return false }
    for url in roots where canonical(url) != canonical(path) {
      if let movedFrom, canonical(url) == canonical(movedFrom) { continue }
      guard sameTranslocatedBundle(url, as: path, mountedFrom: movedFrom) else { return false }
    }
    return true
  }

  private static let backups = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/GureumPreview/Backups")

  private static func backupPath(_ url: URL) -> Bool {
    let folder = url.deletingLastPathComponent()
    return url.lastPathComponent == "GureumPreview.app"
      && UUID(uuidString: folder.lastPathComponent) != nil
      && canonical(folder.deletingLastPathComponent()) == canonical(backups)
      && url.standardizedFileURL.path == url.resolvingSymlinksInPath().path
  }

  private static func verifiedBackup(_ url: URL) -> Bool {
    guard backupPath(url) else { return false }
    do {
      try Installer.verify(url, currentOnly: false)
      return true
    } catch { return false }
  }

  // On retry after a swap, LaunchServices can still point to the installed
  // path while the read-only view belongs to a backup. Require an actual
  // mount-to-backup identity match before permitting this mixed-path case.
  private static func runningBackup(_ app: NSRunningApplication) -> URL? {
    guard let roots = liveRoots(app) else { return nil }
    if let url = roots.first(where: backupPath), verifiedBackup(url),
      matches(app, at: url, movedFrom: Setup.installed)
    {
      return url
    }
    guard let view = roots.first(where: { $0.pathComponents.contains("AppTranslocation") }),
      let generation = Generation(view),
      let folders = try? FileManager.default.contentsOfDirectory(
        at: backups, includingPropertiesForKeys: nil)
    else { return nil }
    for folder in folders {
      let url = folder.appendingPathComponent("GureumPreview.app")
      guard backupPath(url), Generation(url)?.inodes == generation.inodes,
        sameTranslocatedBundle(view, as: url, mountedFrom: Setup.installed),
        verifiedBackup(url), matches(app, at: url, movedFrom: Setup.installed)
      else { continue }
      return url
    }
    return nil
  }

  private static func eligible(_ app: NSRunningApplication) -> Bool {
    matches(app, at: Setup.installed) || runningBackup(app) != nil
  }

  // Keep pre-swap evidence only for this one explicit update. Relaunches,
  // PID reuse and a second replacement must not authorize a quit.
  @MainActor fileprivate struct Previous {
    let pid: pid_t
    let launchDate: Date?
    let generation: Generation
    let earlierBackup: URL?

    init(_ app: NSRunningApplication) throws {
      pid = app.processIdentifier
      launchDate = app.launchDate
      if matches(app, at: Setup.installed), let old = Generation(Setup.installed) {
        generation = old
        earlierBackup = nil
      } else {
        guard let url = runningBackup(app), let old = Generation(url) else {
          throw SetupError("기존 구름의 실행 위치를 확인할 수 없어 업데이트를 중단했습니다.")
        }
        generation = old
        earlierBackup = url
      }
    }

    func permits(_ app: NSRunningApplication, backup: URL?) -> Bool {
      guard app.processIdentifier == pid, app.launchDate == launchDate else { return false }
      guard let backup = earlierBackup ?? backup,
        Generation(backup) == generation, verifiedBackup(backup)
      else {
        return false
      }
      return matches(app, at: backup, movedFrom: Setup.installed)
    }
  }

  private static func singleRunning() throws -> NSRunningApplication? {
    let candidates = active
    guard candidates.count <= 1 else {
      throw SetupError("구름 미리보기가 여러 개 열려 있습니다. 하나만 남기고 다시 시도하세요.")
    }
    return candidates.first
  }

  static func capture() throws -> NSRunningApplication? {
    guard let app = try singleRunning() else { return nil }
    guard eligible(app) else {
      throw SetupError("다른 위치의 구름은 종료하지 않았습니다. 실행 중인 미리보기 위치를 확인하세요.")
    }
    return app
  }

  static func confirm(
    _ app: NSRunningApplication, directStatus: ((String) -> Void)? = nil,
    latchStatus: ((String) -> Void)? = nil, jumpStatus: ((String) -> Void)? = nil
  ) async -> Bool {
    guard matches(app, at: Setup.installed) else { return false }
    let reply = Reply(pid: app.processIdentifier)
    let center = DistributedNotificationCenter.default()
    center.addObserver(
      reply, selector: #selector(Reply.check(_:)),
      name: .init(Setup.suite + ".Ready"), object: nil, suspensionBehavior: .deliverImmediately)
    defer { center.removeObserver(reply) }
    for index in 0..<12 {
      if index % 4 == 0 {
        center.postNotificationName(
          .init(Setup.suite + ".CheckReady"), object: reply.nonce,
          userInfo: nil, deliverImmediately: true)
      }
      try? await Task.sleep(nanoseconds: 55_000_000)
      if reply.ready {
        guard matches(app, at: Setup.installed) else { return false }
        if let lock = reply.capsLatch { latchStatus?(lock) }
        if let status = reply.directCaps { directStatus?(status) }
        jumpStatus?(reply.jumpSender ?? "off")
        return true
      }
      if app.isTerminated { break }
    }
    return false
  }

  @MainActor struct Selection {
    fileprivate let previous: Previous?
    let original: String
    let foreground: pid_t?
    var returning: Bool {
      original == Setup.bundle + ".qwerty" || original == Setup.bundle + ".han2"
    }
    var sameFocus: Bool {
      NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground
    }

    func restore() async throws {
      guard returning, sameFocus, !IsSecureEventInputEnabled(),
        Diagnostics.read().selected == abc
      else { return }
      guard Diagnostics.select(original) else { throw SetupError("입력 메뉴에서 원래 쓰던 구름 자판을 다시 선택하세요.") }
      try await Task.sleep(nanoseconds: 300_000_000)
      if sameFocus && Diagnostics.read().selected != original {
        throw SetupError("입력 메뉴에서 원래 쓰던 구름 자판을 다시 선택하세요.")
      }
    }
  }

  static func pauseInput(previous: NSRunningApplication? = nil) async throws -> Selection {
    let source = Diagnostics.read()
    let selection = Selection(
      previous: try previous.map(Previous.init),
      original: source.selected,
      foreground: NSWorkspace.shared.frontmostApplication?.processIdentifier)
    guard !source.selected.isEmpty, !IsSecureEventInputEnabled() else {
      throw SetupError("암호 입력을 마치고 구름을 다시 시작하세요.")
    }
    if selection.returning {
      guard source.abc && Diagnostics.selectABC() else {
        throw SetupError("입력 메뉴에서 ABC를 선택한 뒤 다시 시도하세요.")
      }
      try await Task.sleep(nanoseconds: 350_000_000)
      guard selection.sameFocus, Diagnostics.read().selected == abc else {
        throw SetupError("ABC 전환을 확인하지 못했습니다. 이 창에서 다시 시도하세요.")
      }
    }
    return selection
  }

  static func shouldRestartForAccess(requested: Bool, enabled: Bool, status: String?) -> Bool {
    requested && enabled && (status == "permission" || status == "failed")
  }

  @discardableResult
  static func apply(
    previous: NSRunningApplication? = nil, backup: URL? = nil,
    paused: Selection? = nil, recheckAccess: Bool = false
  ) async throws -> pid_t {
    try Installer.validate(Setup.installed)
    guard !recheckAccess || (paused == nil && backup == nil && previous != nil) else {
      throw SetupError("실행 중인 구름을 먼저 확인하세요.")
    }
    // A successful swap makes the old mount fail capture() by design. Check
    // the new generation first, then use the pre-swap identity before quitting.
    let candidate = try paused?.previous == nil ? capture() : singleRunning()
    var access: String?
    if let candidate, await confirm(candidate, directStatus: { access = $0 }) {
      if !shouldRestartForAccess(
        requested: recheckAccess, enabled: recheckAccess && Diagnostics.read().directEnabled,
        status: access)
      {
        try await paused?.restore()
        return candidate.processIdentifier
      }
    } else if recheckAccess {
      throw SetupError("설치된 구름의 응답을 확인할 수 없어 종료하지 않았습니다.")
    }
    if let previous, let candidate, !candidate.isEqual(previous) {
      throw SetupError("실행 중인 입력기가 바뀌었습니다. 상태를 다시 확인하세요.")
    }
    let selection: Selection
    if let paused { selection = paused } else { selection = try await pauseInput() }
    let result: pid_t
    do {
      if let old = candidate, !old.isTerminated {
        if recheckAccess {
          guard matches(old, at: Setup.installed), Diagnostics.read().directEnabled else {
            throw SetupError("구름 실행 위치 또는 Caps Lock 설정이 변경되어 중단했습니다.")
          }
        }
        guard selection.previous?.permits(old, backup: backup) ?? eligible(old) else {
          throw SetupError("실행 중인 구름과 백업이 일치하지 않아 종료하지 않았습니다.")
        }
        guard selection.sameFocus, !IsSecureEventInputEnabled(),
          Diagnostics.read().selected == (selection.returning ? abc : selection.original),
          try singleRunning()?.isEqual(old) == true
        else { throw SetupError("자판이나 창이 바뀌었습니다. 이 창에서 다시 시도하세요.") }
        // Request a normal quit, never signal by process name or force quit.
        guard old.terminate() || old.isTerminated else {
          throw SetupError("이전 구름이 종료 요청을 받지 못했습니다.")
        }
        for _ in 0..<50 {
          if old.isTerminated { break }
          try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard old.isTerminated else { throw SetupError("이전 구름이 아직 종료되지 않았습니다.") }
      }
      try Installer.validate(Setup.installed)
      guard TISRegisterInputSource(Setup.installed as CFURL) == noErr else {
        throw SetupError("새 입력기를 등록하지 못했습니다. 자판 설정을 확인하세요.")
      }
      let config = NSWorkspace.OpenConfiguration()
      config.activates = false
      config.addsToRecentItems = false
      config.allowsRunningApplicationSubstitution = false
      let next = try await NSWorkspace.shared.openApplication(
        at: Setup.installed, configuration: config)
      guard !next.isEqual(candidate), matches(next, at: Setup.installed) else {
        throw SetupError("설치한 위치에서 새 구름을 실행하지 못했습니다.")
      }
      var ready = false
      for _ in 0..<8 {
        if await confirm(next) {
          ready = true
          break
        }
        if next.isTerminated { break }
        try await Task.sleep(nanoseconds: 130_000_000)
      }
      guard ready, active.count == 1 else { throw SetupError("새 구름의 응답을 확인하지 못했습니다.") }
      result = next.processIdentifier
    } catch {
      if candidate?.isTerminated == false { try? await selection.restore() }
      throw error
    }
    try await selection.restore()
    return result
  }
}
