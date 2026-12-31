// Run the policy independently of AppKit so it is also covered on Linux.
#if GUREUM_STANDALONE_POLICY_CHECK
  @main
  enum WindowPolicyCheck {
    static func main() {
      typealias Language = WindowLanguage
      let cases: [(rule: WindowModeRule, fresh: Language?, returns: Language?)] = [
        (.standard, .english, nil),
        (.newKorean, .korean, nil),
        (.enterEnglish, .english, .english),
        (.enterKorean, .korean, .korean),
        (.disabled, nil, nil),
      ]
      var count = 0
      let languages: [Language] = [.english, .korean]
      for a in cases {
        for b in cases {
          for first in languages {
            for second in languages {
              var state = WindowModePolicy<Int>()
              precondition(state.focus(1, app: "editor", rule: a.rule) == a.fresh)
              state.remember(first)
              precondition(state.focus(1, app: "editor", rule: a.rule) == nil)
              precondition(state.current == (a.fresh == nil ? nil : first))
              precondition(state.focus(2, app: "chat", rule: b.rule) == b.fresh)
              state.remember(second)
              let expectA = a.fresh == nil ? nil : (a.returns ?? first)
              let expectB = b.fresh == nil ? nil : (b.returns ?? second)
              precondition(state.focus(1, app: "editor", rule: a.rule) == expectA)
              precondition(state.focus(2, app: "chat", rule: b.rule) == expectB)
              state.discard { _, app in app == "editor" }
              precondition(state.focus(1, app: "editor", rule: a.rule) == a.fresh)
              precondition(state.focus(2, app: "chat", rule: b.rule) == expectB)
              count += 1
            }
          }
        }
      }
      var history = WindowModePolicy<Int>()
      for id in 1...256 {
        precondition(history.focus(id, app: "test", rule: .standard) == .english)
        history.remember(.korean)
      }
      precondition(history.focus(1, app: "test", rule: .standard) == .korean)
      precondition(history.focus(257, app: "test", rule: .standard) == .english)
      precondition(history.focus(1, app: "test", rule: .standard) == .korean)
      precondition(history.focus(2, app: "test", rule: .standard) == .english)
      print("Passed \(count) app rule combinations and the 256-window eviction boundary")
    }
  }
#endif
