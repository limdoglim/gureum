// Same-process integration probe. No system-wide keyboard events or real document.
import Cocoa
import InputMethodKit

let view = MockInputClient(frame: NSMakeRect(0, 0, 500, 300))
let controller = MockInputController(probe: nil, delegate: view, client: view)
let settings = Configuration.shared
let suite = Configuration.sharedSuiteName
defer { settings.removePersistentDomain(forName: suite) }
settings.inputModeExchangeKey = (.space, .shift)
settings.rightToggleKey = kHIDUsage_KeyboardRightGUI
settings.set(true, forKey: "ProtectShiftSpace")
let ko = GureumInputSource.han2.rawValue
let en = GureumInputSource.qwerty.rawValue
func select(_ id: String) {
  controller.setValue(id, forTag: kTextServiceInputModePropertyTag, client: view)
}
func reset(_ layout: String = "") {
  controller.commitComposition(view)
  view.unmarkText()
  view.string = ""
  view.setSelectedRange(NSRange(location: 0, length: 0))
  select(layout.isEmpty ? ko : layout)
}
@discardableResult
func press(_ key: KeyCode, _ value: String, _ flags: NSEvent.ModifierFlags = [],
           repeated: Bool = false, type: NSEvent.EventType = .keyDown) -> Bool {
  let event = NSEvent.keyEvent(
    with: type, location: .zero, modifierFlags: flags,
    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
    characters: value, charactersIgnoringModifiers: value, isARepeat: repeated,
    keyCode: UInt16(key.rawValue))!
  return controller.handle(event, client: view)
}
func word(_ chars: String) {
  for c in chars {
    let (k, flags) = keyMapReversed[String(c)]!
    if !press(k, String(c), flags) { view.insertText(String(c), replacementRange: view.selectedRange()) }
  }
}
func toggle(repeated: Bool = false) { press(.space, " ", .shift, repeated: repeated) }
func finish() { controller.commitComposition(view) }
func result(_ name: String, _ ok: Bool) {
  print("check\t\(name)\t\(ok ? 1 : 0)")
  fflush(stdout)
}
func checks() {
  reset()
  word("rse")
  let passed = !press(.return, "\r", .shift)
  result("shift-return-flags", !controller.receiver.inputting)
  if passed { view.insertText("\n", replacementRange: view.selectedRange()) }
  finish()
  result("shift-return-text", passed && view.string == "ㄱㄴㄷ\n" && !view.hasMarkedText())
  reset()
  view.string = "😀선택끝"
  view.setSelectedRange(NSRange(location: 2, length: 2))
  word("gks")
  result("caret-utf16", view.string == "😀한끝" && view.selectedRange() == NSRange(location: 3, length: 0))
  press(.return, "\r")
  result("middle-commit", view.string == "😀한끝" && !view.hasMarkedText())
  reset()
  view.string = "앞선택뒤"
  let selection = NSRange(location: 1,length: 2)
  view.setSelectedRange(selection)
  press(.ansiC, "c", .command)
  press(.return,"\r")
  toggle()
  result("selection-preserved",view.string == "앞선택뒤" && view.selectedRange() == selection)
  reset()
  word("gks")
  let delete = controller.receiver.input(text:nil,key:.delete,modifiers:[],client:view)
  result("nil-delete",delete.processed && view.string == "하")
  reset()
  word("gks")
  var deleted = true
  for expected in ["하", "ㅎ", ""] {
    if !press(.delete,"\u{7f}") || view.string != expected { deleted = false }
  }
  result("jamo-delete", deleted && !view.hasMarkedText())
  reset()
  word("gks")
  view.unmarkText()
  view.setSelectedRange(NSRange(location:0,length:0))
  finish()
  result("unmark-late-commit",view.string == "한" && view.selectedRange().location == 0)
  reset()
  word("rks"); toggle(); toggle(repeated:true); word("ab"); finish()
  result("repeat-held", view.string == "간ab")
  reset()
  toggle(); toggle()
  select(en) // first asynchronous acknowledgement after two immediate requests
  word("rks"); finish()
  result("stale-ack",view.string == "간")
  select(ko)
  reset(en)
  word("SQL")
  let handled = press(.space," ",.shift)
  if !handled { view.insertText(" ", replacementRange:view.selectedRange()) }
  result("shift-space-protection",view.string == "SQL " && controller.receiver.composer.inputMode == en)
  reset()
  // The flagsChanged callback arrives before the matching IOHID callback.
  press(.rightCommand,"",.command,type:.flagsChanged)
  InputMethodServer.shared.io.rightKeyPressed = true
  word("a")
  press(.rightCommand,"",[],type:.flagsChanged)
  finish()
  result("right-command-inverted",view.string == "a" && controller.receiver.composer.inputMode == en)
  reset()
  InputMethodServer.shared.io.rightKeyPressed = true
  press(.shift,"",.shift,type:.flagsChanged)
  press(.shift,"",[],type:.flagsChanged)
  word("rks");finish()
  result("unrelated-modifier",view.string == "간")
  settings.rightToggleKey = -18
  reset()
  press(.f18,"");press(.f18,"",repeated:true)
  word("ab");finish()
  result("dedicated-f18",view.string == "ab")
  settings.rightToggleKey = 0
  reset()
  word("dkssudgktpdy");finish()
  result("continuous-hangul",view.string == "안녕하세요")
  reset()
  word("rks"); press(.return,"\r");finish();finish()
  result("repeat-commit",view.string == "간" && !view.hasMarkedText())
}
#if GUREUM_PREVIEW
if CommandLine.arguments.dropFirst().first == "--selection" {
  let passed = selectionCases()
  settings.removePersistentDomain(forName: suite)
  exit(passed ? EXIT_SUCCESS : EXIT_FAILURE)
}
#endif
if let mode = CommandLine.arguments.dropFirst().first,
   mode == "--windows" || mode == "--windows-synthetic" {
  let result = windowCases(rounds: 20, syntheticIDs: mode == "--windows-synthetic")
  print("window-result", mode, result == .passed ? "PASS" : "FAILED", separator: "\t")
  settings.removePersistentDomain(forName: suite)
  exit(result.rawValue)
}
let repeats = Int(CommandLine.arguments.dropFirst().first ?? "1")!
precondition((1...1000).contains(repeats))
checks()
let clock = { DispatchTime.now().uptimeNanoseconds }
for delay in [0, 5, 10, 20, 50] {
  for koreanFirst in [true,false] {
    var exact = 0, dropped = 0, extra = 0, inverted = 0, other = 0, marked = 0
    var gaps = [UInt64]()
    let expected = koreanFirst ? "간ab" : "ab간"
    for _ in 0..<repeats {
      autoreleasepool {
        reset(koreanFirst ? ko : en)
        word(koreanFirst ? "rks" : "ab")
        let start = clock()
        toggle()
        let spent = clock() - start
        if spent < UInt64(delay)*1_000_000 { usleep(useconds_t((UInt64(delay)*1_000_000 - spent + 999)/1000)) }
        gaps.append(clock() - start)
        word(koreanFirst ? "ab" : "rks")
        finish()
        let actual = view.string
        if view.hasMarkedText() { marked += 1 }
        else if actual.utf8.elementsEqual(expected.utf8) { exact += 1 }
        else if actual.utf16.count < expected.utf16.count { dropped += 1 }
        else if actual.utf16.count > expected.utf16.count { extra += 1 }
        else if actual.sorted() == expected.sorted() { inverted += 1 }
        else { other += 1 }
      }
    }
    gaps.sort()
    print("run",delay,koreanFirst ? "ko-en" : "en-ko",repeats,exact,dropped,extra,inverted,other,marked,gaps[repeats/2]/1000,gaps[(repeats-1)*95/100]/1000,separator:"\t")
    fflush(stdout)
  }
}
