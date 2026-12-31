"""Build isolated copies. Only replace the WindowServer/HID boundary and test initializer.
The event handler, composers, receiver and MockInputController run on a real NSTextView.
"""
import pathlib,sys
src,dst=map(pathlib.Path,sys.argv[1:])
dst.mkdir(parents=True,exist_ok=True)
for path in src.glob('*.swift'):
    if path.name in ('InputMethodServer.swift','SystemConfigurationWatcher.swift'):continue
    s=path.read_text()
    s=s.replace('InputMethodServer.shared.io?.','InputMethodServer.shared.io.')
    if path.name=='InputController.swift':
        s=s.replace('override public init(server: IMKServer, delegate: Any!, client: Any) {','public init(probe server: IMKServer?, delegate: Any!, client: Any) {')
    if path.name=='InputReceiver.swift':
        s=s.replace('server: IMKServer, delegate:', 'server: IMKServer?, delegate:')
        s=s.replace('CLIENT: %@", server,','CLIENT: %@", server ?? NSObject(),')
    if path.name=='Configuration.swift':
        s=s.replace('"org.youknowone.Gureum"', '"org.gureum.regression." + UUID().uuidString')
    if path.name=='Debug.swift':s='import Foundation\nfunc dlog(_ args: Any...) {}\n'
    (dst/path.name).write_text(s)
# Extract only the old Boolean reader, so tests of legacy right-key ordering use the upstream code.
server=(src/'InputMethodServer.swift').read_text()
start=server.find('  func resolveRightKeyPressed()')
old=server[start:server.index('\n  }',start)+4] if start>=0 else ''
(dst/'Boundaries.swift').write_text('''
import Cocoa
import InputMethodKit
let debugIOKitEvent = false
final class ProbeIO {
  var rightKeyPressed = false
  var capsLockDate: Date?
  var capsLockTriggered = false
  var rollback: (() -> Void)?
  ''' + old + '''
}
final class ProbeCandidates: NSObject {
  func isVisible() -> Bool { false }
  func selectionKeys() -> [Any]? { nil }
  func hide() {}
}
final class InputMethodServer {
  static let shared = InputMethodServer()
  var server: IMKServer? { nil }
  let candidates = ProbeCandidates()
  let io = ProbeIO()
  func showOrHideCandidates(controller: InputController) {}
  func showOrHideCandidates(composer: Composer) {}
}
''')

# Optional control: use identical AppKit mark handling on both sides so
# differences in upstream's DEBUG mock cannot be mistaken for engine fixes.
import os
if os.environ.get('GUREUM_COMMON_MARK') == '1':
    path = dst / 'InputController.swift'
    text = path.read_text()
    begin = text.index('    public override func updateComposition() {',text.index('class MockInputController'))
    end = text.index('    public override func cancelComposition()', begin)
    path.write_text(text[:begin] + '''
    public override func updateComposition() {
      receiver.updateCompositionEvent()
      let client = receiver.inputClient
      let text = composedString(client) as! String
      let mark = client.markedRange()
      guard !text.isEmpty || mark.length > 0 else { return }
      (client as! NSTextView).setMarkedText(
        text, selectedRange: NSRange(location: text.utf16.count, length: 0),
        replacementRange: mark.length > 0 ? mark : client.selectedRange())
    }

''' + text[end:])
