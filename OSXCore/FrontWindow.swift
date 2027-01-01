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
    return number(for: pid, in: windows)
  }

  static func number(for pid: pid_t, in windows: [[String: Any]]) -> CGWindowID? {
    guard pid > 0 else { return nil }
    var possibleBadge: (id: CGWindowID, rect: CGRect)?
    for window in windows {
      guard let owner = window[kCGWindowOwnerPID as String] as? NSNumber,
        owner.int32Value == pid,
        (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
        (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0
      else { continue }
      // Never restore the background document's mode when the first eligible
      // window has no usable number.
      guard let number = window[kCGWindowNumber as String] as? NSNumber,
        let id = CGWindowID(exactly: number), id != kCGNullWindowID
      else { return nil }
      // During window sharing macOS can put a separate normal-level
      // surface over the traffic lights. Its ID changes independently of
      // the editor. Match the observed geometry *and* the adjacent host.
      // Never search past another normal window or skip all small windows.
      let rect = (window[kCGWindowBounds as String] as? [String: Any]).flatMap {
        CGRect(dictionaryRepresentation: $0 as CFDictionary)
      }
      if let badge = possibleBadge {
        guard let rect, rect.width >= 100, rect.height >= 32,
          abs(badge.rect.minX - rect.minX - 6) <= 1,
          abs(badge.rect.minY - rect.minY - 6) <= 1
        else { return badge.id }
        return id
      }
      if let rect, rect.size == CGSize(width: 66, height: 20) {
        possibleBadge = (id, rect)
        continue
      }
      return id
    }
    return possibleBadge?.id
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
