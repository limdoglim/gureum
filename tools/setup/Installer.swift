import Darwin
import Foundation
import Security

/// Synchronous. Call only from the setup action, never while polling status.
enum Installer {
  private static let fm = FileManager.default
  private static let bundleID = "org.youknowone.inputmethod.Gureum.preview"
  private static let name = "GureumPreview.app"
  static let version = "1.13.3-preview.21"
  private static let builds = [
    "1.13.3-preview.1": "113.3.1",
    "1.13.3-preview.2": "113.3.2",
    "1.13.3-preview.3": "113.3.3",
    "1.13.3-preview.4": "113.3.4",
    "1.13.3-preview.5": "113.3.5",
    "1.13.3-preview.6": "113.3.6",
    "1.13.3-preview.7": "113.3.7",
    "1.13.3-preview.8": "113.3.8",
    "1.13.3-preview.9": "113.3.9",
    "1.13.3-preview.10": "113.3.10",
    "1.13.3-preview.11": "113.3.11",
    "1.13.3-preview.12": "113.3.12",
    "1.13.3-preview.13": "113.3.13",
    "1.13.3-preview.14": "113.3.14",
    "1.13.3-preview.15": "113.3.15",
    "1.13.3-preview.16": "113.3.16",
    "1.13.3-preview.17": "113.3.17",
    "1.13.3-preview.18": "113.3.18",
    "1.13.3-preview.19": "113.3.19",
    "1.13.3-preview.20": "113.3.20",
    version: "113.3.21",
  ]

  static func accepts(_ release: String, build: String, currentOnly: Bool) -> Bool {
    builds[release] == build && (!currentOnly || release == version)
  }

  private struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
  }

  static func validate(_ source: URL) throws {
    try verify(source, currentOnly: true)
  }

  /// Preflight the two IMK bundles when presenting the update dialog. A match
  /// cannot guarantee a permission grant. Always ask the running IME afterwards.
  static func preservesIdentity(from installed: URL, to candidate: URL) -> Bool {
    func load(_ url: URL) -> (code: SecStaticCode, requirement: SecRequirement)? {
      var code: SecStaticCode?
      var requirement: SecRequirement?
      guard url.isFileURL, url.lastPathComponent == name,
        (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory,
        SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
        SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement
      else { return nil }
      return (code, requirement)
    }

    func identity(_ code: SecStaticCode, matching requirement: SecRequirement)
      -> (team: String?, unique: Data)?
    {
      let checks = SecCSFlags(
        rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode
      ).union(.noNetworkAccess)
      var info: CFDictionary?
      guard SecStaticCodeCheckValidity(code, checks, requirement) == errSecSuccess,
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
          == errSecSuccess,
        let data = info as? [String: Any],
        data[kSecCodeInfoIdentifier as String] as? String == bundleID,
        let unique = data[kSecCodeInfoUnique as String] as? Data, !unique.isEmpty
      else { return nil }
      return (data[kSecCodeInfoTeamIdentifier as String] as? String, unique)
    }

    guard let old = load(installed), let next = load(candidate),
      let before = identity(old.code, matching: next.requirement),
      let after = identity(next.code, matching: old.requirement), before.team == after.team
    else { return false }
    // Ad hoc builds have no team. Only trust an unchanged CodeDirectory.
    return before.team?.isEmpty == false || before.unique == after.unique
  }

  static func verify(_ app: URL, currentOnly: Bool) throws {
    guard app.isFileURL, app.lastPathComponent == name,
      try fm.attributesOfItem(atPath: app.path)[.type] as? FileAttributeType == .typeDirectory
    else { throw Failure("구름 미리보기 앱의 위치와 이름을 확인하세요. 바로가기는 사용할 수 없습니다.") }

    // A versioned framework has three standard relative links. Refuse any
    // other link (including broken links) before opening the plist or copying.
    let framework = "Contents/Frameworks/Hangul.framework/"
    let links = [
      framework + "Versions/Current": "A",
      framework + "Hangul": "Versions/Current/Hangul",
      framework + "Resources": "Versions/Current/Resources",
    ]
    for entry in try fm.subpathsOfDirectory(atPath: app.path) {
      let path = app.appendingPathComponent(entry).path
      let type = try fm.attributesOfItem(atPath: path)[.type] as? FileAttributeType
      if type == .typeSymbolicLink, let expected = links[entry],
        try fm.destinationOfSymbolicLink(atPath: path) == expected
      {
        continue
      }
      guard type == .typeDirectory || type == .typeRegular else {
        throw Failure("앱 안에 예상하지 못한 링크나 파일이 있습니다. 원본 ZIP을 다시 풀어 주세요.")
      }
    }

    // Avoid Bundle's process-wide path cache when replacing an existing app.
    let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    guard
      let info = try PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      info["CFBundleIdentifier"] as? String == bundleID,
      info["TISInputSourceID"] as? String == bundleID,
      info["CFBundleExecutable"] as? String == "GureumPreview",
      info["CFBundlePackageType"] as? String == "APPL",
      let release = info["GureumPreviewVersion"] as? String,
      let build = info["CFBundleVersion"] as? String,
      accepts(release, build: build, currentOnly: currentOnly)
    else {
      throw Failure(
        currentOnly
          ? "이 도우미와 함께 배포한 구름 미리보기 \(version) 앱을 선택하세요."
          : "기존 항목이 지원되는 구름 미리보기인지 확인할 수 없어 교체를 중단했습니다.")
    }
    let check = Process()
    check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    check.arguments = ["--verify", "--deep", "--strict", "-R=identifier \"\(bundleID)\"", app.path]
    check.standardError = FileHandle.nullDevice
    try check.run()
    check.waitUntilExit()
    guard check.terminationReason == .exit, check.terminationStatus == 0 else {
      throw Failure("앱 서명을 확인할 수 없습니다. 다운로드 폴더에 원본 ZIP을 다시 풀고 앱을 확인하세요.")
    }
  }

  /// Returns the exact backup bundle on replacement. A fresh install returns nil.
  static func install(source: URL, destination: URL) throws -> URL? {
    try install(source: source, destination: destination, home: fm.homeDirectoryForCurrentUser)
  }

  private static func directory(_ parent: URL, _ child: String) throws -> URL {
    let url = parent.appendingPathComponent(child, isDirectory: true)
    guard mkdir(url.path, 0o700) == 0 || errno == EEXIST,
      try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory
    else { throw Failure("설치 폴더를 확인할 수 없습니다. 폴더의 위치와 쓰기 권한을 확인하세요.") }
    return url
  }

  private static func install(source: URL, destination: URL, home: URL) throws -> URL? {
    let target = home.appendingPathComponent("Library/Input Methods/\(name)", isDirectory: true)
    guard destination.isFileURL, destination.path == target.path,
      source.resolvingSymlinksInPath().path != target.resolvingSymlinksInPath().path
    else { throw Failure("원본 앱과 사용자 입력기 폴더의 설치 위치를 확인하세요.") }
    try validate(source)
    let library = try directory(home, "Library")
    _ = try directory(library, "Input Methods")
    var previous = stat()
    let replacing = lstat(target.path, &previous) == 0
    if replacing {
      try verify(target, currentOnly: false)
    } else if errno != ENOENT {
      throw Failure("기존 앱을 확인할 수 없어 설치를 중단했습니다.")
    }

    let support = try directory(library, "Application Support")
    let backups = try directory(directory(support, "GureumPreview"), "Backups")
    let folder = backups.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    let staged = folder.appendingPathComponent(name, isDirectory: true)
    var keepBackup = false
    defer { if !keepBackup { try? fm.removeItem(at: folder) } }
    try fm.copyItem(at: source, to: staged)
    try validate(staged)

    // Atomic swap leaves the old bundle in its own unique backup directory.
    // Never delete the installed app, even on a failed copy or a full volume.
    if replacing {
      var now = stat()
      guard lstat(target.path, &now) == 0, now.st_dev == previous.st_dev,
        now.st_ino == previous.st_ino
      else {
        throw Failure("설치 도중 기존 앱이 변경됐습니다. 다시 확인한 후 시도하세요.")
      }
    }
    let flags = UInt32(RENAME_NOFOLLOW_ANY | (replacing ? RENAME_SWAP : RENAME_EXCL))
    guard renamex_np(staged.path, target.path, flags) == 0 else {
      throw Failure("설치 폴더에 앱을 옮기지 못했습니다. 기존 앱은 그대로 유지됩니다.")
    }
    keepBackup = replacing
    return replacing ? staged : nil
  }
}

#if GUREUM_INSTALLER_TEST
  extension Installer {
    static func installFixture(source: URL, destination: URL, home: URL) throws -> URL? {
      try install(source: source, destination: destination, home: home)
    }
  }
#endif
