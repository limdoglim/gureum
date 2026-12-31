import SwiftUI

/// A self-contained illustration. Does not post keystrokes, inspect applications
/// or select a real input source. A new setting starts a new playback.
struct PreviewScene: View {
  let mode: String
  let enabled: Bool

  var body: some View {
    ScenePlayer(mode: mode, enabled: enabled)
      .id(mode + (enabled ? "-on" : "-off"))
  }
}

// Name the property wrapper explicitly on SDKs that also export a State macro.
private typealias SceneState<Value> = SwiftUI.State<Value>

private struct ScenePlayer: View {
  let mode: String
  let enabled: Bool
  @Environment(\.accessibilityReduceMotion) private var reducedMotion
  @Environment(\.colorScheme) private var scheme
  @SceneState private var step = 0
  @SceneState private var glyph = 3
  @SceneState private var playing = true
  @SceneState private var replay = 0

  private var dark: Bool { scheme == .dark }
  private var accent: Color { Color(red: 0.15, green: 0.38, blue: 0.84) }
  private var ink: Color { dark ? Color(red: 0.57, green: 0.76, blue: 1) : accent }
  private var surface: Color { dark ? Color(white: 0.19) : .white }
  private var isWindow: Bool {
    ["windows", "standard", "newKorean", "enterEnglish", "enterKorean", "disabled"].contains(mode)
  }
  private var systemMode: Bool { !enabled || mode == "disabled" }
  private var aKorean: Bool { !["newKorean", "enterKorean"].contains(mode) || systemMode }
  private var bKorean: Bool { !systemMode && ["newKorean", "enterKorean"].contains(mode) }
  private var returnKorean: Bool {
    !systemMode && (mode == "windows" || mode == "standard" || mode == "enterKorean")
  }
  private func language(_ korean: Bool) -> String { korean ? "한글" : "영문" }

  private var steps: [String] {
    if isWindow {
      return [
        "창 A · " + language(aKorean),
        "새 창 B · " + language(bKorean),
        "창 A · " + language(returnKorean),
      ]
    }
    switch mode {
    case "hold": return ["쿼티 · abc", "0.5초 누르기", enabled ? "쿼티 · ABC" : "두벌식"]
    case "caps": return ["ABC", "Caps Lock", enabled ? "두벌식" : "ABC 유지"]
    case "protection": return ["⇧ + SQL", "⇧ 유지 + 공백", enabled ? "공백 입력" : "한글 전환"]
    case "escape": return ["두벌식", "Esc", enabled ? "쿼티" : "두벌식 유지"]
    case "f18": return ["쿼티", "F18", enabled ? "두벌식" : "쿼티 유지"]
    default: return ["쿼티", "⇧ + Space", enabled ? "두벌식" : "쿼티 유지"]
    }
  }

  private var explanation: String {
    if isWindow {
      if systemMode { return "macOS가 전달한 입력 상태를 그대로 사용해요" }
      switch mode {
      case "enterEnglish": return "기존 창도 다시 선택하면 영문으로 시작해요"
      case "enterKorean": return "기존 창도 다시 선택하면 한글로 시작해요"
      case "newKorean": return "새 창은 한글로, 기존 창은 마지막 상태로"
      default: return "새 창은 영문으로, 기존 창은 마지막 상태로"
      }
    }
    if mode == "hold" { return enabled ? "길게 눌러 잠그고 다시 길게 눌러 해제해요" : "길게 눌러도 한영만 바뀌어요" }
    if !enabled && mode != "protection" { return "이 키로 구름이 한영을 바꾸지 않아요" }
    switch mode {
    case "caps": return "Caps Lock을 누르면 ABC에서 두벌식으로"
    case "escape": return "Esc를 눌러 영문으로 돌아가요"
    case "protection":
      return enabled ? "대문자 뒤 Shift를 떼지 않아도 공백이 들어가요" : "Shift를 누른 채 공백을 누르면 한글로 바뀌어요"
    case "f18": return "F18을 누르면 구름 안에서 한영이 바뀌어요"
    default: return "Shift와 Space를 함께 눌러 한영을 바꿔요"
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 7) {
        Image(systemName: isWindow ? "macwindow.on.rectangle" : "keyboard").foregroundStyle(ink)
          .accessibilityHidden(true)
        Text(explanation).font(.system(size: 12, weight: .medium))
          .lineLimit(1).minimumScaleFactor(0.85)
        Spacer(minLength: 4)
        Button {
          if reducedMotion {
            choose((step + 1) % 3)
          } else {
            playing = true
            replay += 1
          }
        } label: {
          Label(
            reducedMotion ? "다음 단계" : "다시 보기",
            systemImage: reducedMotion ? "forward.end" : "arrow.clockwise"
          )
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(ink).padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
      .frame(height: 28)
      Group {
        if isWindow {
          HStack(spacing: 16) {
            document(
              "창 A", korean: step == 2 ? returnKorean : aKorean,
              text: (aKorean ? "메모" : "Note") + (step == 2 ? (returnKorean ? "  한" : "  gks") : ""),
              active: step != 1)
            document(
              "창 B", korean: bKorean, text: step == 0 ? "" : (bKorean ? "한" : "gks"),
              active: step == 1
            )
            .opacity(step == 0 ? 0.35 : 1)
          }
        } else {
          HStack(spacing: 12) {
            keys.frame(maxWidth: .infinity)
            Image(systemName: "arrow.right").font(.system(size: 15, weight: .semibold))
              .foregroundStyle(ink.opacity(step == 0 ? 0.35 : 1))
            document(
              mode == "protection" ? "입력 예시" : "g k s 입력",
              korean: keyboardKorean, text: sample, active: true)
          }
        }
      }
      .padding(.horizontal, 10).frame(height: 96)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("동작 예시, " + steps[step])
      .accessibilityValue(!isWindow && step == 2 ? sample : "")
      HStack(spacing: 3) {
        ForEach(0..<3, id: \.self) { index in
          if index > 0 {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
              .foregroundStyle(.tertiary).accessibilityHidden(true)
          }
          Button {
            choose(index)
          } label: {
            Text(steps[index]).font(.system(size: 11, weight: step == index ? .semibold : .regular))
              .foregroundStyle(step == index ? ink : Color.secondary)
              .lineLimit(1).minimumScaleFactor(0.85)
              .frame(maxWidth: .infinity, minHeight: 24)
              .background(ink.opacity(step == index ? 0.11 : 0), in: Capsule())
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("\(index + 1)단계, \(steps[index])")
          .accessibilityAddTraits(step == index ? .isSelected : [])
        }
      }.frame(height: 26)
    }
    .padding(.horizontal, 16).padding(.vertical, 12)
    .frame(maxWidth: .infinity, minHeight: 174, maxHeight: 174)
    .background(
      LinearGradient(
        colors: [ink.opacity(dark ? 0.11 : 0.075), ink.opacity(0.025)],
        startPoint: .topLeading, endPoint: .bottomTrailing),
      in: RoundedRectangle(cornerRadius: 14)
    )
    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(ink.opacity(0.15)))
    .animation(reducedMotion ? nil : .easeInOut(duration: 0.21), value: step)
    .task(id: "\(replay)-\(playing)-\(reducedMotion)") {
      guard playing, !reducedMotion else { return }
      step = 0
      glyph = 0
      do {
        try await Task.sleep(for: .milliseconds(1050))
        step = 1
        try await Task.sleep(for: .milliseconds(isWindow ? 1350 : 600))
        step = 2
        if !isWindow {
          for count in 1...3 {
            try await Task.sleep(for: .milliseconds(160))
            glyph = count
          }
        }
        try await Task.sleep(for: .milliseconds(160))
        playing = false
      } catch { return }
    }
  }

  private func choose(_ index: Int) {
    playing = false
    step = index
    glyph = 3
  }

  private var keyboardKorean: Bool {
    if mode == "escape" { return step == 0 || !enabled }
    if mode == "protection" { return step > 0 && !enabled }
    return step > 0 && enabled
  }

  private var sample: String {
    if mode == "protection" { return step == 2 && enabled ? "SQL␣" : "SQL" }
    let prefix = mode == "escape" ? "한  " : ""
    guard step == 2 else { return prefix }
    return prefix + (keyboardKorean ? ["", "ㅎ", "하", "한"] : ["", "g", "gk", "gks"])[glyph]
  }

  private var keys: some View {
    HStack(spacing: 7) {
      if step == 2 && mode != "protection" {
        ForEach(0..<3, id: \.self) { index in
          keycap(["G", "K", "S"][index], pressed: glyph == index + 1 && playing, compact: true)
        }
      } else {
        switch mode {
        case "caps": keycap("⇪  Caps Lock", pressed: step == 1)
        case "escape": keycap("esc", pressed: step == 1)
        case "f18": keycap("F18", pressed: step == 1)
        default:
          keycap("⇧  Shift", pressed: step == 1 || (mode == "protection" && step == 0))
          keycap("Space", pressed: step == 1)
        }
      }
    }
  }

  private func keycap(_ label: String, pressed: Bool, compact: Bool = false) -> some View {
    Text(label).font(.system(size: 13, weight: .medium, design: .rounded))
      .foregroundStyle(pressed ? Color.white : Color.primary)
      .padding(.horizontal, 14).frame(minWidth: compact ? 43 : 62, minHeight: 39)
      .background(pressed ? accent : surface, in: RoundedRectangle(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
      .background(
        RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.4))
          .offset(y: pressed ? 1 : 4)
      )
      .shadow(color: .black.opacity(0.10), radius: 3, y: 4)
      .offset(y: pressed ? 3 : 0)
  }

  private func document(_ title: String, korean: Bool, text: String, active: Bool) -> some View {
    let showABC = !isWindow && mode == "caps" && !korean
    return VStack(spacing: 0) {
      HStack(spacing: 4) {
        ForEach([Color.red, .orange, .green], id: \.self) { tone in
          Circle().fill(active ? tone.opacity(0.82) : Color.secondary.opacity(0.35))
            .frame(width: 7, height: 7)
        }
        Text(title).font(.system(size: 10, weight: .medium)).padding(.leading, 4)
        Spacer(minLength: 5)
        Text(showABC ? "ABC" : language(korean))
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(active ? .white : Color.secondary)
          .padding(.horizontal, 7).padding(.vertical, 2)
          .background(active ? accent : Color.secondary.opacity(0.1), in: Capsule())
      }
      .padding(.horizontal, 10).frame(height: 27)
      .background(Color.secondary.opacity(0.075))
      Divider()
      HStack(spacing: 2) {
        Text(text).font(.system(size: 19, weight: .medium, design: .rounded)).lineLimit(1)
        if active { Capsule().fill(ink).frame(width: 2, height: 21) }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14).frame(height: 44)
    }
    .frame(maxWidth: .infinity)
    .background(surface, in: RoundedRectangle(cornerRadius: 9))
    .clipShape(RoundedRectangle(cornerRadius: 9))
    .overlay(
      RoundedRectangle(cornerRadius: 9)
        .strokeBorder(active ? ink : Color.secondary.opacity(0.2), lineWidth: active ? 1.4 : 1)
    )
    .shadow(color: .black.opacity(active ? 0.13 : 0.04), radius: active ? 5 : 2, y: 3)
    .offset(y: active ? -2 : 3)
  }
}
