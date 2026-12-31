import AppKit
import CoreGraphics

struct FrontWindow: Hashable {
  let bundle: String
  let pid: pid_t
  let id: CGWindowID

  /// WindowServer returns visible windows in front-to-back order. Do not query
  /// an editor synchronously via AX while it is waiting for an IMK response.
  static func number(for pid: pid_t) -> CGWindowID? {
    guard pid > 0,
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
      ) as? [[String: Any]]
    else { return nil }
    for window in windows {
      guard let owner = window[kCGWindowOwnerPID as String] as? NSNumber,
        owner.int32Value == pid,
        (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
        (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0,
        let id = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
        id != kCGNullWindowID
      else { continue }
      return id
    }
    return nil
  }

  static func current(for bundle: String?) -> FrontWindow? {
    guard let bundle, !bundle.isEmpty, let app = NSWorkspace.shared.frontmostApplication,
      app.bundleIdentifier == bundle, app.processIdentifier != getpid(),
      let id = number(for: app.processIdentifier),
      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    else { return nil }
    return FrontWindow(bundle: bundle, pid: app.processIdentifier, id: id)
  }
}
