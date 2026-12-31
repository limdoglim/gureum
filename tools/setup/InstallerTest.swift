#if GUREUM_INSTALLER_TEST
  import Foundation

  /// Build with -D GUREUM_INSTALLER_TEST and pass the current signed preview app.
  /// The optional second argument is an older signed app to upgrade.
  /// For two distinct ad hoc builds, append --expect-identity-change.
  @main
  enum InstallerTest {
    static func main() throws {
      let fm = FileManager.default
      let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(
        UUID().uuidString)
      try fm.createDirectory(at: root, withIntermediateDirectories: false)
      defer { try? fm.removeItem(at: root) }
      let source = URL(fileURLWithPath: CommandLine.arguments[1])
      let old =
        CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : source
      let name = "GureumPreview.app"
      let target = root.appendingPathComponent("Library/Input Methods/" + name)
      func attempt(_ source: URL) throws -> URL? {
        try Installer.installFixture(source: source, destination: target, home: root)
      }
      func reject(_ description: String, _ body: () throws -> Void) {
        do { try body() } catch {
          print("rejected", description)
          return
        }
        fatalError("Unexpected success: " + description)
      }
      try Installer.validate(source)
      precondition(!Installer.preservesIdentity(from: target, to: source))
      let initial = try attempt(source)
      precondition(initial == nil)
      try Installer.validate(target)
      precondition(Installer.preservesIdentity(from: target, to: source))
      print("fresh install OK")
      try fm.removeItem(at: target)
      try fm.copyItem(at: old, to: target)
      if CommandLine.arguments.dropFirst(3).first == "--expect-identity-change" {
        try Installer.verify(target, currentOnly: false)
        precondition(!Installer.preservesIdentity(from: target, to: source))
        print("different valid signing identities detected before update")
      }
      let oldID = try fm.attributesOfItem(atPath: target.path)[.systemFileNumber] as! NSNumber
      let backup = try attempt(source)!
      let backupID = try fm.attributesOfItem(atPath: backup.path)[.systemFileNumber] as! NSNumber
      precondition(
        backup.path.hasPrefix(root.path + "/Library/Application Support/GureumPreview/Backups/"))
      precondition(oldID == backupID)
      try Installer.validate(target)
      let second = try attempt(source)!
      precondition(second != backup && fm.fileExists(atPath: backup.path))
      print("atomic upgrade, backup identity and unique backup paths OK")

      let unsafe = root.appendingPathComponent(name)
      try fm.createSymbolicLink(at: unsafe, withDestinationURL: source)
      precondition(!Installer.preservesIdentity(from: target, to: unsafe))
      reject("symlink source") { _ = try attempt(unsafe) }
      try fm.removeItem(at: unsafe)
      try fm.copyItem(at: source, to: unsafe)
      let badLink = unsafe.appendingPathComponent("Contents/Resources/wrong-link")
      try fm.createSymbolicLink(at: badLink, withDestinationURL: source)
      reject("nested link") { _ = try attempt(unsafe) }
      try fm.removeItem(at: badLink)
      let icon = unsafe.appendingPathComponent("Contents/Resources/GureumPreview.icns")
      try Data([0]).write(to: icon)
      precondition(!Installer.preservesIdentity(from: target, to: unsafe))
      precondition(!Installer.preservesIdentity(from: unsafe, to: source))
      print("matching signed copy, missing app, link and corrupted signatures checked")
      reject("tampered resource") { _ = try attempt(unsafe) }
      try Installer.validate(target)
      try fm.removeItem(at: target)
      try fm.createSymbolicLink(at: target, withDestinationURL: backup)
      reject("symlink target") { _ = try attempt(source) }
      try fm.removeItem(at: target)
      try fm.createDirectory(at: target, withIntermediateDirectories: false)
      let sentinel = target.appendingPathComponent("unrelated")
      try Data([7]).write(to: sentinel)
      precondition(!Installer.preservesIdentity(from: target, to: source))
      reject("foreign target") { _ = try attempt(source) }
      let bytes = try Data(contentsOf: sentinel)
      precondition(bytes == Data([7]))
      let parent = target.deletingLastPathComponent()
      let moved = root.appendingPathComponent("elsewhere")
      try fm.moveItem(at: parent, to: moved)
      try fm.createSymbolicLink(at: parent, withDestinationURL: moved)
      reject("symlink parent") { _ = try attempt(source) }
      print("Installer test passed in isolated temporary home")
    }
  }
#endif
