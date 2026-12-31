import CoreGraphics
import Foundation
import IOKit.hidsystem

/// A tap switches at key-down. Only an uninterrupted hold may undo that choice.
/// All times are monotonic. The input counter never exposes a key or character.
struct CapsHold<Window: Equatable> {
  static var threshold: TimeInterval { 0.50 }
  let window: Window
  let original: String
  let destination: String
  let generation: UInt64
  let inputCount: UInt32
  let started: TimeInterval
  let initialLock: Bool
  private(set) var longPress: Bool
  private(set) var toggled = false
  private(set) var cancelled = false

  init(
    window: Window, original: String, destination: String, generation: UInt64,
    inputCount: UInt32, started: TimeInterval, initialLock: Bool, longPress: Bool
  ) {
    self.window = window
    self.original = original
    self.destination = destination
    self.generation = generation
    self.inputCount = inputCount
    self.started = started
    self.initialLock = initialLock
    self.longPress = longPress
  }

  mutating func inputBegan() { longPress = false }

  mutating func resolve(
    now: TimeInterval, secure: Bool, current: Window?, selected: String?,
    generation: UInt64, inputCount: UInt32, release: Bool,
    restore: (String) -> Bool
  ) -> Bool? {
    guard !cancelled, !secure, current == window, !toggled, generation == self.generation,
      selected == destination, now >= started, now - started < 3
    else {
      cancelled = true
      return nil
    }
    if inputCount != self.inputCount { inputBegan() }
    if longPress && now - started >= Self.threshold {
      // The key-up and timer can arrive in either order.
      longPress = false
      guard restore(original) else {
        cancelled = true
        return nil
      }
      toggled = true
      return !initialLock
    }
    return release ? initialLock : nil
  }

  static func selfTest() {
    var count = 0
    for (origin, destination) in [("ABC", "한"), ("한", "A"), ("A", "한")] {
      for lock in [true, false] {
        for flag in [true, false] {
          for ms in [1, 50, 499, 500, 501, 900] {
            for scenario in [
              "tap", "timer", "secure", "window", "other", "generation",
              "typing", "imeInput", "restoreFailed", "stale",
            ] {
              var hold = CapsHold<Int>(
                window: 7, original: origin, destination: destination,
                generation: 5, inputCount: 70, started: 0, initialLock: lock, longPress: flag)
              if scenario == "imeInput" { hold.inputBegan() }
              var restored: [String] = []
              func finish(_ release: Bool) -> Bool? {
                hold.resolve(
                  now: scenario == "stale" ? 4 : Double(ms) / 1000,
                  secure: scenario == "secure", current: scenario == "window" ? 8 : 7,
                  selected: scenario == "other" ? "unrelated" : destination,
                  generation: scenario == "generation" ? 6 : 5,
                  inputCount: scenario == "typing" ? 71 : 70, release: release
                ) { source in
                  if scenario == "restoreFailed" { return false }
                  restored.append(source)
                  return true
                }
              }
              let long = flag && ms >= 500
              let result = (scenario == "timer" ? finish(false) : nil) ?? finish(true)
              if ["secure", "window", "other", "generation", "stale"].contains(scenario)
                || (scenario == "restoreFailed" && long)
              {
                precondition(result == nil && restored.isEmpty)
              } else if long && ["timer", "tap"].contains(scenario) {
                precondition(result == !lock && restored == [origin])
                precondition(finish(true) == nil && restored.count == 1)
              } else {
                precondition(result == lock && restored.isEmpty)
              }
              count += 1
            }
          }
        }
      }
    }
    for interrupted in ["secure", "window", "other", "generation"] {
      var hold = CapsHold<Int>(
        window: 1, original: "ABC", destination: "한",
        generation: 4, inputCount: 0, started: 1, initialLock: false, longPress: true)
      let first = hold.resolve(
        now: 1.5, secure: interrupted == "secure",
        current: interrupted == "window" ? 2 : 1, selected: interrupted == "other" ? "A" : "한",
        generation: interrupted == "generation" ? 5 : 4, inputCount: 0, release: false
      ) { _ in preconditionFailure() }
      precondition(first == nil && hold.cancelled)
      let next = hold.resolve(
        now: 1.8, secure: false, current: 1, selected: "한",
        generation: 4, inputCount: 0, release: true
      ) { _ in preconditionFailure() }
      precondition(next == nil)
      count += 1
    }
    print("Caps Lock tap, hold, cancellation and restore tests OK (\(count))")
  }
}

/// Read and change just the current Caps Lock latch. Do not install a mapping,
/// modify system preferences, seize keyboards, or inject key events.
final class CapsLatch {
  private var connection = io_connect_t()
  private let selector = Int32(kIOHIDCapsLockState)

  init?() {
    let service = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    guard
      IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection)
        == kIOReturnSuccess
    else { return nil }
  }

  deinit { if connection != 0 { IOServiceClose(connection) } }

  var state: Bool? {
    var value = false
    guard IOHIDGetModifierLockState(connection, selector, &value) == kIOReturnSuccess
    else { return nil }
    return value
  }

  func apply(_ desired: Bool) -> Bool {
    guard let current = state else { return false }
    if desired == current { return true }
    return IOHIDSetModifierLockState(connection, selector, desired) == kIOReturnSuccess
      && state == desired
  }
}
