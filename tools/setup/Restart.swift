import AppKit
import Carbon

/// Called only by an explicit update or retry in the installer.
@MainActor
enum Restart {
  private static let abc = "com.apple.keylayout.ABC"
  private static var active: [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: Setup.bundle)
      .filter { !$0.isTerminated }
  }

  private final class Reply: NSObject {
    let nonce = UUID().uuidString
    let pid: pid_t
    var ready = false
    init(pid: pid_t) { self.pid = pid }
    @objc func check(_ note: Notification) {
      guard note.object as? String == nonce,
        (note.userInfo?["pid"] as? NSNumber)?.int32Value == pid,
        note.userInfo?["version"] as? String == Setup.version
      else { return }
      ready = true
    }
  }

  private static func canonical(_ url: URL) -> String {
    url.standardizedFileURL.resolvingSymlinksInPath().path
  }

  private static func matches(_ app: NSRunningApplication, at path: URL) -> Bool {
    guard app.bundleIdentifier == Setup.bundle, !app.isTerminated,
      app.processIdentifier > 1, app.processIdentifier != getpid(),
      let bundle = app.bundleURL, let executable = app.executableURL,
      let current = NSRunningApplication(processIdentifier: app.processIdentifier),
      app.isEqual(current), current.launchDate == app.launchDate
    else { return false }
    return canonical(bundle) == canonical(path)
      && canonical(executable)
        == canonical(path.appendingPathComponent("Contents/MacOS/GureumPreview"))
  }

  /// An older helper may already have moved a still running copy to its
  /// private backup folder. Never quit lookalikes elsewhere on the Mac.
  private static func eligible(_ app: NSRunningApplication, backup: URL?) -> Bool {
    if matches(app, at: Setup.installed) { return true }
    guard let url = app.bundleURL, url.lastPathComponent == "GureumPreview.app",
      matches(app, at: url)
    else { return false }
    let folder = url.deletingLastPathComponent()
    let backups = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/GureumPreview/Backups")
    guard UUID(uuidString: folder.lastPathComponent) != nil,
      canonical(folder.deletingLastPathComponent()) == canonical(backups),
      url.standardizedFileURL.path == url.resolvingSymlinksInPath().path,
      backup.map({ canonical($0) == canonical(url) }) ?? true
    else { return false }
    do {
      try Installer.verify(url, currentOnly: false)
      return true
    } catch { return false }
  }

  static func capture() throws -> NSRunningApplication? {
    let candidates = active
    guard candidates.count <= 1 else {
      throw SetupError("구름 미리보기가 여러 개 열려 있습니다. 하나만 남기고 다시 시도하세요.")
    }
    guard let app = candidates.first else { return nil }
    guard eligible(app, backup: nil) else {
      throw SetupError("다른 위치의 구름은 종료하지 않았습니다. 실행 중인 미리보기 위치를 확인하세요.")
    }
    return app
  }

  static func confirm(_ app: NSRunningApplication) async -> Bool {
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
      if reply.ready { return matches(app, at: Setup.installed) }
      if app.isTerminated { break }
    }
    return false
  }

  @MainActor struct Selection {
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

  static func pauseInput() async throws -> Selection {
    let source = Diagnostics.read()
    let selection = Selection(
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

  @discardableResult
  static func apply(
    previous: NSRunningApplication? = nil, backup: URL? = nil,
    paused: Selection? = nil
  ) async throws -> pid_t {
    try Installer.validate(Setup.installed)
    let candidate = try capture()
    if let candidate, await confirm(candidate) {
      try await paused?.restore()
      return candidate.processIdentifier
    }
    if let previous, let candidate, !candidate.isEqual(previous) {
      throw SetupError("실행 중인 입력기가 바뀌었습니다. 상태를 다시 확인하세요.")
    }
    let selection: Selection
    if let paused { selection = paused } else { selection = try await pauseInput() }
    let result: pid_t
    do {
      if let old = candidate, !old.isTerminated {
        guard selection.sameFocus, !IsSecureEventInputEnabled(),
          Diagnostics.read().selected == (selection.returning ? abc : selection.original),
          active.count == 1, eligible(old, backup: previous == nil ? nil : backup)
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
