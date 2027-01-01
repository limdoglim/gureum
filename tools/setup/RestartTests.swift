#if GUREUM_RESTART_TEST
  import Darwin
  import Foundation

  @main
  @MainActor
  struct RestartTests {
    private static func swapTest() throws {
      // Exercise the installer's atomic rename without touching an IME or user settings.
      let fm = FileManager.default
      let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: temp, withIntermediateDirectories: false)
      defer { try? fm.removeItem(at: temp) }
      let original = temp.appendingPathComponent("Input Methods/GureumPreview.app")
      let staged = temp.appendingPathComponent("Backups/\(UUID().uuidString)/GureumPreview.app")
      let binary = "Contents/MacOS/GureumPreview"
      for (index, url) in [original, staged].enumerated() {
        try fm.createDirectory(
          at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try Data([UInt8(index)]).write(to: url.appendingPathComponent(binary))
        try Data([0]).write(to: url.appendingPathComponent("Contents/Info.plist"))
      }
      guard let old = Restart.Generation(original), let new = Restart.Generation(staged) else {
        fatalError("Could not inspect test bundles")
      }
      precondition(old != new)
      precondition(renamex_np(staged.path, original.path, UInt32(RENAME_SWAP)) == 0)
      precondition(Restart.Generation(staged) == old && Restart.Generation(original) == new)
      precondition(!Restart.sameTranslocatedBundle(staged, as: original))
      let copy = temp.appendingPathComponent("copy/GureumPreview.app")
      try fm.createDirectory(
        at: copy.deletingLastPathComponent(), withIntermediateDirectories: false)
      try fm.copyItem(at: staged, to: copy)
      precondition(Restart.Generation(copy) != old)
      try Data([0]).write(to: staged.appendingPathComponent(binary), options: .atomic)
      precondition(Restart.Generation(staged) != old)
      try fm.removeItem(at: staged.appendingPathComponent(binary))
      try fm.createSymbolicLink(
        at: staged.appendingPathComponent(binary),
        withDestinationURL: copy.appendingPathComponent(binary))
      precondition(Restart.Generation(staged) == nil)
      print("PASS rename swap, unrelated copy, replaced executable and symlink")
    }

    private static func replyTest() {
      let reply = Restart.Reply(pid: 41)
      func receive(nonce: String? = nil, pid: Int = 41, version: String? = nil) {
        reply.check(
          Notification(
            name: .init(Setup.suite + ".Ready"), object: nonce ?? reply.nonce,
            userInfo: [
              "pid": pid, "version": version ?? Setup.version, "directCaps": "ready",
              "capsLatch": "failed", "jumpSender": "permission",
            ]))
      }
      receive(nonce: UUID().uuidString)
      receive(pid: 42)
      receive(version: "old")
      receive(version: "1.13.3-preview.9")
      receive(version: "1.13.3-preview.10")
      receive(version: "1.13.3-preview.11")
      receive(version: "1.13.3-preview.12")
      receive(version: "1.13.3-preview.13")
      receive(version: "1.13.3-preview.14")
      receive(version: "1.13.3-preview.15")
      receive(version: "1.13.3-preview.16")
      receive(version: "1.13.3-preview.17")
      receive(version: "1.13.3-preview.18")
      receive(version: "1.13.3-preview.19")
      precondition(
        !reply.ready && reply.directCaps == nil && reply.capsLatch == nil && reply.jumpSender == nil
      )
      receive()
      precondition(
        reply.ready && reply.directCaps == "ready" && reply.capsLatch == "failed"
          && reply.jumpSender == "permission")
      print("PASS reply nonce, process, previous IMK rejection, Caps Lock and Jump status")
    }

    static func main() throws {
      try swapTest()
      replyTest()
      for requested in [false, true] {
        for enabled in [false, true] {
          for status in [nil, "off", "permission", "listening", "failed", "missing", "unknown"] {
            let allowed = requested && enabled && ["permission", "failed"].contains(status ?? "")
            precondition(
              Restart.shouldRestartForAccess(
                requested: requested, enabled: enabled, status: status) == allowed)
          }
        }
      }
      print("PASS explicit permission restart and healthy process protection")
      let mount = URL(
        fileURLWithPath:
          "/private/var/folders/ab/fixture/T/AppTranslocation/6C79B80E-3FD4-44D6-ACAE-CC05822E7856",
        isDirectory: true)
      let installed = URL(
        fileURLWithPath: "/Users/fixture/Library/Input Methods/GureumPreview.app", isDirectory: true
      )
      let backup = URL(
        fileURLWithPath:
          "/Users/fixture/Library/Application Support/GureumPreview/Backups/23B52644-4869-4128-AFD4-13669521AD8D/GureumPreview.app",
        isDirectory: true)
      let root = mount.appendingPathComponent("d/GureumPreview.app", isDirectory: true)

      func check(
        _ expected: Bool, _ name: String, at volume: URL? = nil,
        source: URL? = nil, fileSystem: String = "nullfs", readOnly: Bool = true,
        backing: URL? = nil, candidate: URL? = nil
      ) {
        let actual = Restart.translocatedRoot(
          mount: volume ?? mount, source: source ?? installed, fileSystem: fileSystem,
          readOnly: readOnly, backing: backing ?? installed, candidate: candidate ?? root
        )
        precondition(actual == expected, "Translocation check failed: \(name)")
      }

      check(true, "installed app")
      check(true, "explicitly selected backup", source: backup, backing: backup)
      check(false, "writable mount", readOnly: false)
      check(false, "different file system", fileSystem: "apfs")
      check(false, "backup is not the installed app", source: backup)
      check(false, "installed app is not the selected backup", backing: backup)
      check(
        false, "same name in another directory",
        source: URL(
          fileURLWithPath: "/Users/fixture/Downloads/GureumPreview.app", isDirectory: true))
      check(false, "ordinary installed path", candidate: installed)
      check(
        false, "executable instead of bundle",
        candidate: root.appendingPathComponent("Contents/MacOS/GureumPreview", isDirectory: false))
      check(
        false, "nested bundle",
        candidate: root.appendingPathComponent("GureumPreview.app", isDirectory: true))
      check(
        false, "different bundle",
        candidate: mount.appendingPathComponent("d/Gureum.app", isDirectory: true))
      check(
        false, "missing d directory",
        candidate: mount.appendingPathComponent("GureumPreview.app", isDirectory: true))
      check(
        false, "different mount UUID",
        candidate: mount.deletingLastPathComponent().appendingPathComponent(
          "CB98A4DD-4638-4FCF-B382-46F19A33C482/d/GureumPreview.app", isDirectory: true))

      // Keep the candidate relative to the fake mount correct so only the mount fails.
      let temporary = mount.deletingLastPathComponent().deletingLastPathComponent()
      for path in [
        "AppTranslocation/not-a-uuid", "Other/\(mount.lastPathComponent)",
        "AppTranslocationCopy/\(mount.lastPathComponent)",
      ] {
        let invalid = temporary.appendingPathComponent(path, isDirectory: true)
        check(
          false, path, at: invalid,
          candidate: invalid.appendingPathComponent("d/GureumPreview.app", isDirectory: true))
      }
      print("PASS synthetic App Translocation paths")

      // Optional read-only verification of an explicitly supplied pair of bundle paths.
      let arguments = CommandLine.arguments
      guard arguments.count != 1 else { return }
      precondition(arguments.count == 3, "Usage: RestartTests [translocated.app original.app]")
      let candidate = URL(fileURLWithPath: arguments[1], isDirectory: true)
      let original = URL(fileURLWithPath: arguments[2], isDirectory: true)
      precondition(
        Restart.sameTranslocatedBundle(candidate, as: original), "Translocated bundle mismatch")
      print("PASS supplied App Translocation bundle pair")
    }
  }
#endif
