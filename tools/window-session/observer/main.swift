import AppKit

// Read only the expected test bundles. All window lookups use production code.
let app = NSApplication.shared
_ = app.setActivationPolicy(.prohibited)
app.finishLaunching()
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let editor = "TestEditor", chat = "TestChat"
let cases: [(String, Int, WindowLanguage)] = [
  (editor, 0, .english), (editor, 1, .english), (editor, 0, .korean),
  (chat, 0, .korean), (editor, 1, .english), (chat, 0, .english),
  (chat, 1, .korean), (editor, 0, .korean), (chat, 0, .english), (editor, 1, .english),
]
var policy = WindowModePolicy<FrontWindow>()
var ids = Set<FrontWindow>()
var pids = Set<pid_t>()
var last = ""
for (step, item) in cases.enumerated() {
  let (name, index, expected) = item
  let bundle = "org.gureum.session." + name
  let other = "org.gureum.session." + (name == editor ? chat : editor)
  let message = "\(step)-\(index)"
  try message.write(to: root.appendingPathComponent(name + ".request"), atomically: true, encoding: .utf8)
  if last != name {
    let launcher = Process()
    launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    launcher.arguments = [root.appendingPathComponent(name + ".app").path]
    try launcher.run()
    launcher.waitUntilExit()
    precondition(launcher.terminationStatus == 0)
  }
  last = name
  var reported = false, correctApp = false, matchingPID = false, hasWindow = false
  var ok = false
  let deadline = Date().addingTimeInterval(6)
  while Date() < deadline {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    guard let contents = try? String(contentsOf: root.appendingPathComponent(name + ".reply"), encoding: .utf8)
    else { continue }
    let values = contents.split(separator: " ")
    guard values.count == 3, String(values[0]) == message, let pid = pid_t(values[1]),
      let number = CGWindowID(values[2]) else { continue }
    reported = true
    guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundle else { continue }
    correctApp = true
    guard pid == front.processIdentifier else { continue }
    matchingPID = true
    guard let key = FrontWindow.current(for: bundle) else { continue }
    hasWindow = true
    guard key.pid == pid && key.id == number else { continue }
    guard FrontWindow.current(for: other) == nil else { exit(3) }
    ids.insert(key)
    pids.insert(pid)
    let language = policy.focus(key, app: key.bundle, rule: name == editor ? .standard : .newKorean)
    guard language == expected else { print("session FAIL rule", step); exit(4) }
    if step == 0 { policy.remember(.korean) }
    if step == 3 { policy.remember(.english) }
    ok = true
    break
  }
  guard ok else {
    print("session FAIL", step, name, "keyWindow", reported, "bundle", correctApp,
          "PID", matchingPID, "window query", hasWindow)
    exit(1)
  }
  print("session PASS", step, name, index, expected.rawValue)
}
guard ids.count == 4, pids.count == 2 else { exit(5) }
print("session PASS 10/10, 2 real apps, 4 matching window IDs and 10 wrong app IDs rejected")
