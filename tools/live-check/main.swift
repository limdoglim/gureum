// Standalone macOS integration check. No app interaction unless --live is explicit.
import Foundation

struct Stop: Error {
  let reason: String
  init(_ reason: String) { self.reason = reason }
}

enum Edition: String {
  case standard, preview
  private var suffix: String { self == .preview ? ".preview" : "" }
  var suite: String { "org.youknowone.Gureum" + suffix }
  private var prefix: String { "org.youknowone.inputmethod.Gureum" + suffix }
  var korean: String { prefix + ".han2" }
  var english: String { prefix + ".qwerty" }
}

struct Options {
  enum Mode: String {
    case dry = "--dry-run"
    case live = "--live"
    case test = "--self-test"
  }
  enum Shortcut: String {
    case shiftSpace = "shift-space"
    case f18
  }
  static let supportedGaps = [0, 5, 10, 20, 50]
  var mode = Mode.dry
  var edition = Edition.standard
  var shortcut = Shortcut.shiftSpace
  var gaps = supportedGaps
  var trials = 1

  init(_ args: [String]) throws {
    var iterator = args.makeIterator()
    var seen = Set<String>()
    while let arg = iterator.next() {
      if let value = Mode(rawValue: arg) {
        guard seen.insert("mode").inserted else { throw Stop("conflicting_modes") }
        mode = value
        continue
      }
      if arg == "--preview" {
        guard seen.insert(arg).inserted else { throw Stop("duplicate_preview") }
        edition = .preview
        continue
      }
      guard seen.insert(arg).inserted, let value = iterator.next() else {
        throw Stop("duplicate_or_missing_argument")
      }
      switch arg {
      case "--switch":
        guard let value = Shortcut(rawValue: value) else { throw Stop("bad_switch") }
        shortcut = value
      case "--trials":
        guard let n = Int(value), (1...1000).contains(n) else { throw Stop("bad_trials") }
        trials = n
      case "--gaps":
        let fields = value.components(separatedBy: ",")
        let values = fields.compactMap { Int($0) }
        guard fields.count == values.count, Set(values).count == values.count,
          values.allSatisfy(Self.supportedGaps.contains)
        else { throw Stop("bad_gaps") }
        gaps = values
      default: throw Stop("unknown_argument")
      }
    }
  }
}

enum Direction: String, CaseIterable {
  case enToKo = "en_to_ko"
  case koToEn = "ko_to_en"
  var expected: String { self == .enToKo ? "간 " : "간ab " }
}

enum Outcome: String {
  case exact, missing, duplicate, reordered, extra, changed
  case wrongLanguage = "wrong_language"

  // Compare scalar sequences. String == would also accept decomposed Hangul.
  static func classify(_ actual: String, _ direction: Direction) -> Outcome {
    let expected = direction.expected
    if actual.utf8.elementsEqual(expected.utf8) { return .exact }
    if (direction == .enToKo && ["rks ", "rㅏㄴ "].contains(actual))
      || (direction == .koToEn && ["간뮤 ", "간ㅁb ", "간ㅁㅠ "].contains(actual))
    {
      return .wrongLanguage
    }
    let got = Array(actual.unicodeScalars)
    let wanted = Array(expected.unicodeScalars)
    if got.sorted() == wanted.sorted() { return .reordered }
    func subsequence<T: Equatable>(_ short: [T], of long: [T]) -> Bool {
      var i = 0
      for c in long where i < short.count && short[i] == c { i += 1 }
      return i == short.count
    }
    if got.count < wanted.count && subsequence(got, of: wanted) { return .missing }
    if got.count > wanted.count && subsequence(wanted, of: got) {
      return got.allSatisfy(wanted.contains) ? .duplicate : .extra
    }
    return .changed
  }
}

struct Bucket {
  let direction: Direction
  let requestedGap: Int
  var counts: [String: Int] = [:]
  var measuredUS: [Int] = []
  var wrongFinalMode = 0

  mutating func record(text: String, elapsedUS: Int, correctMode: Bool) {
    let result = Outcome.classify(text, direction)
    counts[result.rawValue, default: 0] += 1
    measuredUS.append(elapsedUS)
    if !correctMode { wrongFinalMode += 1 }
  }

  var json: [String: Any] {
    let sorted = measuredUS.sorted()
    func nearestRank(_ percentile: Int) -> Int {
      sorted.isEmpty ? 0 : sorted[(sorted.count * percentile + 99) / 100 - 1]
    }
    let n = sorted.count
    let exact = counts[Outcome.exact.rawValue, default: 0]
    return [
      "direction": direction.rawValue, "requested_gap_ms": requestedGap,
      "samples": n, "text_errors": n - exact, "wrong_final_mode": wrongFinalMode,
      "outcomes": counts, "actual_gap_us_p50": nearestRank(50),
      "actual_gap_us_p95": nearestRank(95), "actual_gap_us_max": sorted.last ?? 0,
    ]
  }
}

func selfTest() throws {
  func check(_ result: Bool) throws {
    if !result { throw Stop("self_test_failed") }
  }
  let dry = try Options([])
  try check(dry.mode == .dry && dry.trials == 1 && dry.gaps.count == 5)
  try check(dry.edition == .standard && dry.edition.suite == "org.youknowone.Gureum")
  try check(dry.edition.korean == "org.youknowone.inputmethod.Gureum.han2")
  try check(dry.edition.english == "org.youknowone.inputmethod.Gureum.qwerty")
  let preview = try Options(["--preview"])
  try check(preview.mode == .dry && preview.edition.suite == "org.youknowone.Gureum.preview")
  try check(preview.edition.korean == "org.youknowone.inputmethod.Gureum.preview.han2")
  try check(preview.edition.english == "org.youknowone.inputmethod.Gureum.preview.qwerty")
  let standardDefaults = LayoutSettings(dry, stored: [:])
  let previewDefaults = LayoutSettings(preview, stored: [:])
  try check(standardDefaults.match == nil && !standardDefaults.protectShiftSpace)
  try check(previewDefaults.match == .maskShift && previewDefaults.protectShiftSpace)
  try check(previewDefaults.layoutsMatch && previewDefaults.usesShortcutDefault)
  let disabled = LayoutSettings(
    preview,
    stored: [
      "InputModeExchangeKey": [:] as [String: Any],
      "ProtectShiftSpace": false, "LastRomanInputMode": dry.edition.english,
    ])
  try check(!disabled.usesShortcutDefault && disabled.match == nil)
  try check(!disabled.protectShiftSpace && !disabled.layoutsMatch)
  let previewF18 = try Options(["--switch", "f18", "--preview", "--live"])
  try check(LayoutSettings(previewF18, stored: [:]).match == nil)
  try check(LayoutSettings(previewF18, stored: ["RightToggleKey": -18]).match == [])
  let live = try Options(["--live", "--switch", "f18", "--gaps", "0,50", "--trials", "1000"])
  try check(
    live.mode == .live && live.shortcut == .f18 && live.trials == 1000 && live.gaps == [0, 50])
  for invalid in [
    ["--preview", "--preview"], ["--dry-run", "--live"], ["--live", "--self-test"],
    ["--trials", "0"],
    ["--trials", "1001"], ["--gaps", "0,0"], ["--gaps", "5,"], ["--gaps", "1"],
    ["--switch", "cmd"], ["--live", "--live"], ["--live", "--trials"],
  ] {
    try check((try? Options(invalid)) == nil)
  }
  try check(Preflight.shortcutFlags(.f18, rightKey: -18, code: nil, mods: nil) == [])
  try check(Preflight.shortcutFlags(.f18, rightKey: 0, code: 79, mods: 0) == [])
  try check(Preflight.shortcutFlags(.f18, rightKey: 0, code: 79, mods: 1) == nil)
  try check(Preflight.shortcutFlags(.shiftSpace, rightKey: -18, code: 49, mods: 0) == nil)
  try check(
    Preflight.shortcutFlags(.shiftSpace, rightKey: 0, code: 49, mods: 1 << 17) == .maskShift)
  try check(Outcome.classify("간 ", .enToKo) == .exact)
  try check(Outcome.classify("rks ", .enToKo) == .wrongLanguage)
  for (s, outcome): (String, Outcome) in [
    ("간ab ", .exact), ("간a ", .missing), ("간abb ", .duplicate),
    ("간ba ", .reordered), ("간xab ", .extra), ("간ㅁb ", .wrongLanguage),
    ("간뮤 ", .wrongLanguage), ("간ab ".decomposedStringWithCanonicalMapping, .changed),
    ("간ab", .missing), ("", .missing), ("간ax ", .changed),
  ] {
    try check(Outcome.classify(s, .koToEn) == outcome)
  }
  var bucket = Bucket(direction: .koToEn, requestedGap: 5)
  for i in 1...100 {
    bucket.record(text: i == 1 ? "간 " : "간ab ", elapsedUS: i, correctMode: i != 2)
  }
  let json = bucket.json
  try check(json["actual_gap_us_p95"] as? Int == 95 && json["text_errors"] as? Int == 1)
  try check(json["wrong_final_mode"] as? Int == 1 && json["actual_gap_us_p50"] as? Int == 50)
  try check(
    !(String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)).contains(
      "간"))
}

var report: [String: Any] = ["format": 1]
var buckets: [Bucket] = []
var status: Int32 = 0
do {
  let options = try Options(Array(CommandLine.arguments.dropFirst()))
  report["mode"] = options.mode.rawValue
  switch options.mode {
  case .test:
    try selfTest()
    report["status"] = "self_test_passed"
  case .dry, .live:
    let readiness = Preflight(options)
    report["edition"] = options.edition.rawValue
    report["protect_shift_space"] = readiness.settings.protectShiftSpace
    report["using_preview_shortcut_default"] = readiness.settings.usesShortcutDefault
    report["check"] = readiness.checks
    report["switch"] = options.shortcut.rawValue
    report["requested_gaps_ms"] = options.gaps
    report["trials_per_gap_per_direction"] = options.trials
    report["os"] = ProcessInfo.processInfo.operatingSystemVersionString
    if options.mode == .dry {
      report["status"] = readiness.ready ? "ready" : "not_ready"
      if !readiness.ready { status = 2 }
    } else {
      guard readiness.ready else { throw Stop("preflight_failed") }
      try measure(options, flags: readiness.flags, results: &buckets)
      let failed = buckets.contains { $0.counts["exact", default: 0] != $0.measuredUS.count }
      report["status"] = failed ? "completed_with_errors" : "passed"
      if failed { status = 1 }
    }
  }
} catch {
  // Never serialize the contents of the AX element, exceptions, file paths, or user input.
  report["status"] = "aborted"
  report["reason"] = (error as? Stop)?.reason ?? "system_error"
  status = 2
}
report["results"] = buckets.map(\.json)
let output = try JSONSerialization.data(
  withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: output, as: UTF8.self))
exit(status)
