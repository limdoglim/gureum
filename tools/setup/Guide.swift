import AppKit
import SwiftUI
import UniformTypeIdentifiers

private typealias GuideState<Value> = SwiftUI.State<Value>
private let blue = Color(red: 0.15, green: 0.38, blue: 0.84)
private let tile = Color(nsColor: .controlBackgroundColor)
private enum Page: String, CaseIterable, Identifiable {
  case guide = "설정 도우미"
  case keys = "한영 전환"
  case apps = "창과 앱"
  case test = "입력 테스트"
  var id: Self { self }
  var icon: String {
    switch self {
    case .guide: "wand.and.stars"
    case .keys: "keyboard"
    case .apps: "macwindow.on.rectangle"
    case .test: "text.cursor"
    }
  }
}

extension View {
  fileprivate func panel() -> some View {
    self.padding(15).frame(maxWidth: .infinity, alignment: .leading)
      .background(tile, in: RoundedRectangle(cornerRadius: 13))
      .overlay(RoundedRectangle(cornerRadius: 13).stroke(.primary.opacity(0.09)))
  }
}

/// The sender only reports local prerequisites. There is no reply from the remote Mac.
enum JumpLocalStatus {
  case setup, enableDirect, launch, keyboard, permission, failed, prepared, waiting

  static func check(ready: Bool, diagnostics d: Diagnostics, direct: String, sender: String) -> Self
  {
    guard ready else { return .setup }
    guard d.directEnabled, sender != "directOff" else { return .enableDirect }
    guard d.running else { return .launch }
    guard direct == "listening" else { return .keyboard }
    switch sender {
    case "permission": return .permission
    case "failed": return .failed
    case "ready": return .prepared
    default: return .waiting
    }
  }

  var title: String {
    switch self {
    case .setup, .enableDirect, .launch: "이 Mac · 설정 필요"
    case .keyboard: "이 Mac · 키보드 연결 확인"
    case .permission: "이 Mac · Jump 제어 권한 필요"
    case .failed: "이 Mac · 전송 실패"
    case .prepared: "이 Mac · 전송 준비됨"
    case .waiting: "이 Mac · 응답 대기 중"
    }
  }

  static func selfTest() {
    var d = Diagnostics()
    func status(_ sender: String, direct: String = "listening", ready: Bool = true) -> Self {
      check(ready: ready, diagnostics: d, direct: direct, sender: sender)
    }
    precondition(status("ready") == .enableDirect)
    d.directEnabled = true
    precondition(status("ready") == .launch)
    d.running = true
    precondition(status("ready", ready: false) == .setup)
    precondition(status("directOff") == .enableDirect)
    for direct in ["off", "permission", "missing", "failed"] {
      precondition(status("ready", direct: direct) == .keyboard)
    }
    precondition(status("permission") == .permission)
    precondition(status("failed") == .failed)
    precondition(status("off") == .waiting && status("unknown") == .waiting)
    // The local previous-source shortcut says nothing about the remote shortcut.
    for f19: Bool? in [true, false, nil] {
      d.previousF19 = f19
      precondition(status("ready") == .prepared)
    }
    print("Jump local setup, keyboard, permissions and sender checks OK")
  }
}

@MainActor
struct Guide: View {
  @StateObject private var prefs = Preferences()
  @GuideState private var d = Diagnostics.read()
  @GuideState private var page: Page
  @GuideState private var appID: String
  @GuideState private var error = ""
  @GuideState private var hint = ""
  @GuideState private var backup: URL?
  @GuideState private var stale = false
  @GuideState private var busy = false
  @GuideState private var probing = false
  @GuideState private var retry = UserDefaults.standard.bool(forKey: "RestartPending")
  @GuideState private var confirmedApp: NSRunningApplication?
  @GuideState private var warnAboutAccess = false
  @GuideState private var installDialog = false
  @GuideState private var disableDialog = ""
  @GuideState private var directDialog = false
  @GuideState private var accessDialog = false
  @GuideState private var latchStatus = ""
  @GuideState private var directStatus = "off"
  @GuideState private var jumpSender = "off"
  @GuideState private var legacyExpanded = false
  @GuideState private var caps: Bool
  @GuideState private var demo = "caps"
  @GuideState private var armed = false
  @GuideState private var typed = ""
  @GuideState private var passed = false
  @GuideState private var verifying = false
  @GuideState private var startSpaceOnAppear = false
  @GuideState private var foreground = true
  @FocusState private var editing: Bool
  private let ruleNames = [
    ("standard", "새 창 영문 · 기존 창 복원"), ("newKorean", "새 창 한글 · 기존 창 복원"),
    ("enterEnglish", "창을 선택할 때마다 영문"), ("enterKorean", "창을 선택할 때마다 한글"),
    ("disabled", "이 앱에서 자동 전환 끄기"),
  ]
  private let bundled = FileManager.default.fileExists(atPath: Setup.payload.path)
  init(section: String, target: String) {
    let snapshot = Diagnostics.read()
    _page = State(
      initialValue: section == "apps"
        ? .apps : section == "keys" ? .keys : section == "test" ? .test : .guide)
    _appID = State(initialValue: target)
    _caps = State(initialValue: snapshot.switchEnabled || snapshot.capsToF19 == true)
    _legacyExpanded = State(initialValue: snapshot.previewEnabled)
  }

  private var ready: Bool { d.installedVersion == Setup.version && d.han2 && d.qwerty && !stale }
  private var access: Setup.Access {
    ready ? Setup.access(d, status: directStatus) : .normal
  }
  private var completed: Bool { passed && keyboardReady }
  private var keyboardReady: Bool {
    ready
      && ((!caps && prefs.space)
        || (caps && d.capsReady(status: directStatus)
          && (d.directEnabled || d.capsToF19 == true || passed)))
  }
  private var selected: String {
    switch d.selected {
    case Setup.bundle + ".qwerty": "구름 쿼티"
    case Setup.bundle + ".han2": "구름 두벌식"
    case "com.apple.keylayout.ABC": "ABC"
    default: "다른 입력 소스"
    }
  }
  private func refresh() {
    d = Diagnostics.read()
    prefs.reload()
    guard !busy, !probing, bundled || d.directEnabled || prefs.jumpNative,
      d.installedVersion == Setup.version
    else {
      return
    }
    do {
      guard let app = try Restart.capture() else {
        confirmedApp = nil
        jumpSender = "off"
        directStatus = "off"
        stale = retry
        return
      }
      if !d.directEnabled, !prefs.jumpNative, let confirmedApp, confirmedApp.isEqual(app),
        !confirmedApp.isTerminated
      {
        return
      }
      probing = true
      Task { @MainActor in
        var status = "off"
        var latch = ""
        var sender = "off"
        let verified = await Restart.confirm(
          app, directStatus: { status = $0 }, latchStatus: { latch = $0 },
          jumpStatus: { sender = $0 })
        if !busy && !app.isTerminated {
          jumpSender = sender
          latchStatus = latch
          directStatus = status
          if verified || confirmedApp?.isEqual(app) != true { stale = !verified }
          if verified {
            if retry {
              hint = "구름 미리보기 9가 실행 중입니다. 다시 시작하지 않아도 됩니다."
              error = ""
            }
            confirmedApp = app
            retry = false
            UserDefaults.standard.removeObject(forKey: "UpdatedWhileRunning")
            UserDefaults.standard.removeObject(forKey: "RestartPending")
          }
        }
        probing = false
      }
    } catch let issue {
      stale = true
      error = issue.localizedDescription
    }
  }
  private func go(_ next: Page, startSpaceTest: Bool = false) {
    error = ""
    hint = ""
    armed = false
    typed = ""
    verifying = false
    startSpaceOnAppear = startSpaceTest
    if startSpaceTest {
      caps = false
      passed = false
    }
    page = next
    refresh()
  }
  private func startEngine(enableDirect: Bool = false) {
    guard !busy else { return }
    busy = true
    error = ""
    hint = ""
    Task { @MainActor in
      defer {
        busy = false
        refresh()
      }
      do {
        try Installer.validate(Setup.installed)
        let process: NSRunningApplication
        if let current = try Restart.capture() {
          process = current
        } else {
          let config = NSWorkspace.OpenConfiguration()
          config.activates = false
          config.addsToRecentItems = false
          config.allowsRunningApplicationSubstitution = false
          process = try await NSWorkspace.shared.openApplication(
            at: Setup.installed, configuration: config)
        }
        var live = false
        for _ in 0..<5 {
          if await Restart.confirm(process) {
            live = true
            break
          }
          if process.isTerminated { break }
        }
        guard live else { throw SetupError("구름 실행을 확인하지 못했습니다. 설정 도우미에서 다시 확인하세요.") }
        confirmedApp = process
        if enableDirect {
          try Setup.setDirect(true)
          directStatus = "checking"
          caps = true
          passed = false
          legacyExpanded = false
        } else {
          hint = "구름이 실행 중입니다. 이 창을 닫아도 한영 전환을 사용할 수 있습니다."
        }
      } catch let issue { error = issue.localizedDescription }
    }
  }
  private func enableCaps(_ on: Bool, legacy: Bool = false) {
    error = ""
    hint = ""
    do {
      if legacy {
        try Setup.setF19(on)
      } else if on {
        directDialog = true
        return
      } else {
        try Setup.setDirect(false)
      }
      directStatus = "off"
      caps = on
      passed = false
      refresh()
    } catch let issue {
      error = issue.localizedDescription
      refresh()
    }
  }
  private func restartForAccess() {
    guard !busy else { return }
    busy = true
    error = ""
    hint = ""
    Task { @MainActor in
      defer {
        busy = false
        refresh()
      }
      do {
        guard let app = try Restart.capture() else { throw SetupError("구름 실행을 눌러 주세요.") }
        let pid = try await Restart.apply(previous: app, recheckAccess: true)
        guard let live = try Restart.capture(), live.processIdentifier == pid,
          await Restart.confirm(live, directStatus: { directStatus = $0 })
        else { throw SetupError("구름의 응답을 다시 확인해 주세요.") }
        if directStatus == "listening" {
          hint = "키보드 연결을 확인했습니다. Caps Lock으로 첫 글자를 입력해 보세요."
        } else if directStatus == "permission" {
          error = "구름에 입력 모니터링 권한이 없습니다. 아래에서 설치된 입력기를 다시 등록하는 방법을 확인하세요."
        }
      } catch let issue { error = issue.localizedDescription }
    }
  }
  private func install(resume: Bool = false) {
    guard !busy else { return }
    busy = true
    error = ""
    hint = ""
    Task { @MainActor in
      defer {
        busy = false
        refresh()
      }
      var selection: Restart.Selection?
      var installed = resume
      do {
        let old = try Restart.capture()
        if !resume {
          if let old { selection = try await Restart.pauseInput(previous: old) }
          backup = try Installer.install(source: Setup.payload, destination: Setup.installed)
          installed = true
        }
        if old != nil || resume {
          UserDefaults.standard.set(true, forKey: "RestartPending")
          _ = try await Restart.apply(
            previous: old, backup: resume ? nil : backup, paused: selection)
          directStatus = "checking"
          passed = false
          hint = "구름을 업데이트했습니다. 로그아웃할 필요가 없습니다."
        } else {
          let now = Diagnostics.read()
          hint = now.han2 && now.qwerty ? "설치했습니다. 구름 자판을 선택해 주세요." : "설치했습니다. 두 자판을 추가해 주세요."
        }
        UserDefaults.standard.removeObject(forKey: "UpdatedWhileRunning")
        UserDefaults.standard.removeObject(forKey: "RestartPending")
        stale = false
        retry = false
      } catch let issue {
        if !installed { try? await selection?.restore() }
        var pending = installed
        if installed, let app = try? Restart.capture(), await Restart.confirm(app) {
          pending = false
          confirmedApp = app
          hint = "새 입력기가 실행 중입니다."
        }
        retry = pending
        stale = pending
        UserDefaults.standard.set(pending, forKey: "RestartPending")
        error = issue.localizedDescription
      }
    }
  }
  private func register() {
    error = ""
    do {
      try Setup.register()
      hint = "macOS가 승인을 요청하면 구름 미리보기 이름을 확인하고 허용하세요."
    } catch let issue { error = issue.localizedDescription }
    refresh()
  }
  private func resetTest() {
    error = ""
    hint = ""
    passed = false
    armed = false
    typed = ""
    verifying = true
    editing = true
    prepareField(wake: caps && !d.running)
  }
  private func prepareField(wake: Bool) {
    // Request the intended source only after the test field has focus.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
      guard page == .test, verifying, editing, NSApp.isActive else {
        verifying = false
        return
      }
      if wake {
        guard Diagnostics.selectQwerty() else {
          error = "먼저 입력 메뉴에서 구름 미리보기 쿼티를 선택해 주세요."
          verifying = false
          return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
          guard page == .test, verifying else { return }
          prepareField(wake: false)
        }
        return
      }
      guard caps ? Diagnostics.selectABC() : Diagnostics.selectQwerty() else {
        error = "시작 자판을 선택하지 못했습니다. 자판 등록 상태를 확인하세요."
        verifying = false
        return
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        guard page == .test, verifying else { return }
        refresh()
        armed =
          editing && d.selected == (caps ? "com.apple.keylayout.ABC" : Setup.bundle + ".qwerty")
        if !armed { error = "시작 자판을 확인할 수 없습니다. 입력 칸을 클릭하고 다시 시도하세요." }
        verifying = false
      }
    }
  }

  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 43, height: 43)
          VStack(alignment: .leading, spacing: 3) {
            Text("구름").font(.title2.bold())
            Text("미리보기 9").font(.caption).foregroundStyle(.secondary)
          }
        }.padding(.bottom, 21)
        ForEach(Page.allCases) { p in
          Button {
            go(p)
          } label: {
            HStack(spacing: 10) {
              Image(systemName: p.icon).frame(width: 21)
              Text(p.rawValue).fontWeight(p == page ? .semibold : .regular)
              Spacer()
            }.padding(.horizontal, 10).frame(height: 36)
              .background(p == page ? blue : .clear, in: RoundedRectangle(cornerRadius: 9))
              .foregroundStyle(p == page ? Color.white : Color.primary)
              .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityLabel(Text(p.rawValue))
            .accessibilityIdentifier("gureum.sidebar." + p.rawValue)
            .accessibilityAddTraits(p == page ? .isSelected : [])
        }
        Spacer()
        Divider()
        HStack {
          Circle().fill(selected.hasPrefix("구름") ? Color.green : .secondary).frame(
            width: 7, height: 7)
          Text(selected).font(.callout)
          Spacer()
          Button {
            error = ""
            hint = ""
            refresh()
          } label: {
            Image(systemName: "arrow.clockwise")
          }
          .help("설정 다시 확인").accessibilityLabel("설정 다시 확인").buttonStyle(.plain)
        }.padding(.top, 8).padding(.horizontal, 6)
        Text(Setup.version).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
          .padding(6)
      }.padding(17).frame(width: 185).background(.primary.opacity(0.028))
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if !error.isEmpty || prefs.errorMessage != nil {
            Label(
              error.isEmpty ? (prefs.errorMessage ?? "") : error,
              systemImage: "exclamationmark.triangle.fill"
            )
            .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
          }
          if !hint.isEmpty { Label(hint, systemImage: "info.circle").foregroundStyle(.secondary) }
          if page != .guide && !ready {
            HStack {
              Text(stale ? "설정 도우미에서 구름을 다시 시작하세요." : "설치와 두 자판 등록을 먼저 확인하세요.")
              Spacer()
              Button("설정 도우미") { go(.guide) }
            }.panel()
          }
          if access != .normal && page == .guide && caps {
            recoveryPanel
          }
          switch page {
          case .guide: checklist
          case .keys: keys
          case .apps: apps
          case .test: exercise
          }
        }.padding(27).frame(maxWidth: .infinity, alignment: .leading)
      }.id(page)
    }
    .frame(
      minWidth: 765, idealWidth: 805, maxWidth: .infinity, minHeight: 560, idealHeight: 624,
      maxHeight: .infinity
    )
    .background(Color(nsColor: .windowBackgroundColor))
    .tint(blue)
    .disabled(busy)
    .overlay {
      if busy {
        HStack(spacing: 12) {
          ProgressView().controlSize(.small)
          Text("구름 입력기를 확인하고 있습니다…").font(.headline)
        }.padding(22).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15)).shadow(
          radius: 8)
      }
    }
    .alert(
      d.installedVersion == nil ? "구름 미리보기를 설치할까요?" : "이전 미리보기를 백업하고 업데이트할까요?",
      isPresented: $installDialog
    ) {
      Button("취소", role: .cancel) {}
      Button(d.installedVersion == nil ? "설치" : "업데이트하고 적용") {
        error = ""
        install()
      }
    } message: {
      Text(installMessage)
    }
    .alert("구름만 다시 시작할까요?", isPresented: $accessDialog) {
      Button("취소", role: .cancel) {}
      Button("구름만 다시 시작") { restartForAccess() }
    } message: {
      Text("입력 중인 글자를 먼저 확정하세요. 설치 파일과 권한은 변경하지 않습니다. 구름 자판은 잠시 ABC로 바뀌고 창별 기억은 초기화됩니다.")
    }
    .alert(
      "대문자 잠금이 켜져 있어요",
      isPresented: Binding(
        get: { !disableDialog.isEmpty }, set: { if !$0 { disableDialog = "" } })
    ) {
      Button("돌아가기", role: .cancel) {}
      Button("그래도 끄기") {
        if disableDialog == "hold" { prefs.set("hold", false) } else { enableCaps(false) }
      }
    } message: {
      Text("보조 키가 ‘동작 없음’이면 대문자 잠금을 풀기 어려울 수 있습니다. 먼저 Caps Lock을 길게 눌러 잠금을 해제하세요.")
    }
    .alert("Caps Lock으로 한영을 전환할까요?", isPresented: $directDialog) {
      Button("취소", role: .cancel) {}
      Button("직접 전환 켜기") { startEngine(enableDirect: true) }
    } message: {
      Text(
        "짧게 누르면 한영이 바뀝니다. 길게 눌러 대문자를 잠그는 기능은 아래에서 선택할 수 있습니다. 입력 모니터링 권한이 필요하며 구름의 F19 전환은 꺼집니다. macOS 키 매핑은 변경하지 않습니다."
      )
    }
    .onAppear { refresh() }
    .onChange(of: caps) { _, _ in passed = false }
    .onChange(of: keyboardReady) { _, usable in
      if !usable {
        passed = false
        armed = false
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      foreground = true
      error = ""
      refresh()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification))
    { _ in
      foreground = false
      armed = false
      verifying = false
    }
    .onReceive(
      DistributedNotificationCenter.default().publisher(for: Diagnostics.selectionChanged)
        .receive(on: RunLoop.main)
    ) { _ in
      // Only update the label. Never request a layout or restart the input method on a notification.
      guard foreground else { return }
      let current = Diagnostics.currentSelection()
      if current != d.selected { d.selected = current }
    }
    .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
      if foreground && (page == .guide || page == .test || page == .keys) { refresh() }
    }
    .onReceive(
      DistributedNotificationCenter.default().publisher(
        for: .init("org.youknowone.Gureum.preview.Navigate"))
    ) { note in
      guard let route = note.object as? String else { return }
      guard !busy else { return }
      if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "GureumGuide" }) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
      }
      if route == "keys" {
        go(.keys)
      } else if route == "test" {
        go(.test)
      } else if route == "guide" {
        go(.guide)
      } else if route.hasPrefix("apps/") {
        appID = String(route.dropFirst(5).prefix(256))
        go(.apps)
      }
    }
  }

  private func heading(_ title: String, _ sub: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.system(size: 23, weight: .bold))
      Text(sub).foregroundStyle(.secondary).lineSpacing(2).fixedSize(
        horizontal: false, vertical: true)
    }
  }
  private func row<Content: View>(
    _ n: Int, _ title: String, _ detail: String, _ ok: Bool,
    @ViewBuilder actions: () -> Content
  ) -> some View {
    HStack(alignment: .top, spacing: 12) {
      if ok {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2).frame(
          width: 24)
      } else {
        Text("\(n)").font(.callout.bold()).foregroundStyle(blue).frame(width: 24, height: 24)
          .background(blue.opacity(0.12), in: Circle())
      }
      VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.headline)
        Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
        actions()
      }
      Spacer(minLength: 0)
    }
  }

  private var installMessage: String {
    guard d.installedVersion != nil else {
      return "사용자 계정의 입력기 폴더에 설치합니다. 기존 공식 구름과 macOS 단축키는 그대로 유지됩니다."
    }
    let base = "입력 중인 글자를 먼저 확정하세요. 구름만 다시 시작합니다. 앱별 설정은 유지되고 창별 기억은 초기화됩니다."
    guard warnAboutAccess else { return base }
    return "이번 업데이트에서는 Caps Lock 권한을 다시 허용해야 할 수 있습니다. "
      + (prefs.space ? "그동안 Shift + Space로 한영을 전환할 수 있습니다." : "입력 메뉴에서 두벌식을 바로 선택할 수 있습니다.")
      + "\n\n" + base
  }
  private var checklist: some View {
    let installed = d.installedVersion == Setup.version
    let count = [installed && !stale, d.han2 && d.qwerty, keyboardReady, completed].filter { $0 }
      .count
    return VStack(alignment: .leading, spacing: 17) {
      heading(completed ? "한영 전환을 확인했어요" : "구름 시작하기", "설정을 바꾸고 돌아오면 자동으로 다시 확인합니다.")
      HStack {
        ProgressView(value: Double(count), total: 4)
        Text("\(count) / 4").monospacedDigit().font(.callout.bold())
      }
      VStack(alignment: .leading, spacing: 13) {
        row(
          1, installed ? (stale ? "구름만 다시 시작하세요" : "구름 미리보기 9 설치됨") : "입력기 설치",
          stale
            ? "입력 중인 글자를 확정하세요. 구름 자판은 잠시 ABC로 바뀝니다. 다른 앱은 열린 채로 유지됩니다."
            : installed
              ? (d.running
                ? "구름이 실행 중입니다. 이 창을 닫아도 계속 사용할 수 있습니다." : "구름을 실행하면 ABC에서도 한글로 전환할 수 있습니다.")
              : d.installedVersion.map { "\($0) 버전을 백업합니다. 실행 중인 구름만 다시 시작합니다." }
                ?? "이 Mac의 현재 사용자만 사용할 수 있습니다.", installed && !stale
        ) {
          if stale && installed && bundled {
            Button("구름만 다시 시작") { install(resume: true) }.buttonStyle(.borderedProminent)
            if retry {
              Text("다시 시도해도 연결되지 않을 때만 작업을 저장하고 로그아웃 후 다시 로그인하세요.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(
                  horizontal: false, vertical: true)
            }
          } else if !installed && bundled {
            Button(d.installedVersion == nil ? "설치하기" : "백업 후 업데이트") {
              warnAboutAccess = Setup.needsAccessWarning(
                d,
                sameIdentity: Installer.preservesIdentity(from: Setup.installed, to: Setup.payload))
              installDialog = true
            }
            .buttonStyle(.borderedProminent)
          } else if !installed {
            Text("새 ZIP에서 Gureum.app을 여세요.").foregroundStyle(.secondary)
          } else if installed && !d.running && d.han2 && d.qwerty {
            Button("구름 실행") { startEngine() }.buttonStyle(.borderedProminent)
          }
          if let backup {
            Button("백업 보기") { NSWorkspace.shared.activateFileViewerSelecting([backup]) }
          }
        }
        Divider()
        row(
          2, "구름 쿼티와 두벌식",
          d.han2 && d.qwerty
            ? "두 자판이 모두 등록되어 있습니다. ABC도 그대로 두세요."
            : "키보드 → 텍스트 입력 → 편집 → ＋ → 한국어에서 구름 미리보기의 쿼티와 두벌식을 모두 추가하세요.", d.han2 && d.qwerty
        ) {
          if installed && !stale && !(d.han2 && d.qwerty) {
            HStack {
              Button("두 자판 추가 요청") { register() }.buttonStyle(.borderedProminent)
              Button("키보드 설정 열기") { Setup.openKeyboard() }
            }
          }
        }
        Divider()
        row(
          3, "한영 전환 방법",
          caps
            ? (d.directEnabled
              ? directMessage
              : (d.previewEnabled
                ? "기존 F19 단축키로 한영을 전환합니다." : "Caps Lock을 직접 감지해 ABC에서도 한글로 전환합니다."))
            : "구름 자판에서 Shift + Space를 사용합니다.",
          keyboardReady
        ) {
          if ready {
            HStack {
              Picker("전환 방법", selection: $caps) {
                Text("Caps Lock").tag(true)
                Text("Shift + Space").tag(false)
              }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 245)
              Button("설정하기") { go(.keys) }
            }
            remoteGuide
          }
        }
        Divider()
        row(4, "첫 글자 확인", completed ? "‘한’과 두벌식 상태를 확인했습니다." : "직접 입력해서 첫 글자까지 확인하세요.", completed) {
          if ready { Button("입력 테스트 열기") { go(.test) }.buttonStyle(.borderedProminent) }
        }
      }.panel()
      Label("Caps Lock 직접 전환을 켤 때만 입력 모니터링 권한이 필요합니다.", systemImage: "lock.shield")
        .font(.callout).foregroundStyle(.secondary)
    }
  }

  private func option(
    _ key: String, _ title: String, _ description: String, _ enabled: Bool,
    locked: Bool = false
  ) -> some View {
    HStack(spacing: 13) {
      Button {
        demo = key
      } label: {
        HStack(alignment: .center, spacing: 10) {
          Image(systemName: demo == key ? "play.circle.fill" : "play.circle")
            .font(.title3).foregroundStyle(blue)
          VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.semibold)
            Text(description).foregroundStyle(.secondary).font(.callout)
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 0)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).help("동작 미리 보기")
      Toggle(
        title,
        isOn: Binding(
          get: { enabled },
          set: { value in
            demo = key
            if !value && (key == "hold" || key == "caps")
              && NSEvent.modifierFlags.contains(.capsLock)
            {
              disableDialog = key
              return
            }
            if key == "caps" {
              enableCaps(value)
            } else if key == "legacy" {
              enableCaps(value, legacy: true)
            } else {
              prefs.set(key, value)
            }
          })
      ).labelsHidden().toggleStyle(.switch).disabled(!ready || locked)
    }
  }

  private var demoEnabled: Bool {
    switch demo {
    case "hold": prefs.hold && d.directEnabled
    case "space": prefs.space
    case "protection": prefs.protection && prefs.space
    case "f18": prefs.f18
    case "escape": prefs.escape
    case "legacy": d.previewEnabled
    default: d.directEnabled
    }
  }
  private var directMessage: String {
    if !d.running { return "구름을 실행하면 Caps Lock을 감지합니다." }
    switch directStatus {
    case "listening": return "키보드 연결됨 · 짧게 눌러 첫 글자를 확인하세요."
    case "permission":
      return "입력 모니터링에서 GureumPreview.app을 허용한 뒤 ‘다시 확인’을 누르세요."
    case "missing": return "연결된 키보드를 찾지 못했습니다. 키보드 연결을 확인하세요."
    case "failed": return "키보드에 연결할 수 없습니다. 입력 모니터링 권한과 키보드 연결을 확인하세요."
    default: return "구름 입력기의 응답을 확인하고 있습니다."
    }
  }
  private var directGuide: some View {
    VStack(alignment: .leading, spacing: 7) {
      if d.directEnabled {
        Label(
          directMessage,
          systemImage: directStatus == "listening" ? "checkmark.circle.fill" : "info.circle"
        )
        .foregroundStyle(directStatus == "listening" ? Color.green : Color.orange)
        if !d.running {
          Button("구름 실행") { startEngine(enableDirect: true) }
        }
      }
      if d.capsToF19 == true {
        Label(
          "Karabiner의 전체 기기에 Caps Lock → F19가 설정되어 있습니다. 직접 전환을 쓰려면 이 매핑을 해제하세요.",
          systemImage: "exclamationmark.triangle"
        )
        .foregroundStyle(.orange)
      }
      if d.deviceSpecificCaps {
        Label(
          "Karabiner에 기기별 Caps Lock 규칙이 저장되어 있습니다. 지금 쓰는 키보드에 적용되는지는 확인할 수 없습니다. 전환이 안 될 때만 Simple Modifications에서 해당 키보드를 확인하세요.",
          systemImage: "info.circle")
      }
      if d.directEnabled {
        option(
          "hold", "길게 눌러 대문자 잠금",
          "0.5초간 누르면 원래 자판으로 돌아와 대문자 잠금을 켜거나 끕니다. 그 전에 글자를 치면 한영 전환을 유지합니다.", prefs.hold)
        if prefs.hold && directStatus == "listening" && latchStatus == "ready" {
          Label(
            NSEvent.modifierFlags.contains(.capsLock) ? "현재 대문자 잠금 켜짐" : "현재 대문자 잠금 꺼짐",
            systemImage: "capslock"
          ).foregroundStyle(.secondary)
        }
        if directStatus == "listening" && ["failed", "unavailable"].contains(latchStatus) {
          Label(
            "대문자 잠금 상태를 제어할 수 없어요. 직접 전환을 끄고 보조 키에서 Caps Lock을 기본값으로 복원하세요.",
            systemImage: "exclamationmark.triangle"
          )
          .foregroundStyle(.orange)
        }
        DisclosureGroup("한 번 눌렀는데 두 번 전환되거나 대문자가 켜지나요?") {
          VStack(alignment: .leading, spacing: 5) {
            Text("두 번 전환되면 키보드 → 텍스트 입력 → 편집에서 Caps Lock 전환을 끄세요.")
            Text(
              "짧게 눌러도 대문자가 켜지면 키보드 단축키 → 보조 키에서 해당 키보드의 Caps Lock만 ‘동작 없음’으로 바꿔 보세요. 구름이 실행되는 동안에는 길게 눌러 대문자를 잠글 수 있습니다."
            )
          }.padding(.top, 4)
        }
      }
      HStack {
        Button("키보드 설정 열기") { Setup.openKeyboard() }
        if d.capsToF19 == true || d.deviceSpecificCaps,
          let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "org.pqrs.Karabiner-Elements.Settings")
        {
          Button("Karabiner 열기") { NSWorkspace.shared.open(url) }
        }
        if d.directEnabled && directStatus == "listening" {
          Button("첫 글자 확인") {
            caps = true
            go(.test)
          }.buttonStyle(.borderedProminent)
        }
      }
    }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      .padding(.leading, 31)
  }
  private var recoveryPanel: some View {
    VStack(alignment: .leading, spacing: 11) {
      Label("Caps Lock 연결을 확인해 주세요", systemImage: "keyboard.badge.ellipsis")
        .font(.headline)
      if prefs.space {
        Text("지금 바로 한글을 쓸 수 있어요. 쿼티에서 Shift + Space를 누르면 두벌식으로 바뀝니다.")
        Button("권한 없이 Shift + Space로 시작") { go(.test, startSpaceTest: true) }
          .buttonStyle(.borderedProminent).accessibilityIdentifier("gureum.access.fallback")
      } else {
        Text("메뉴 막대에서 두벌식(구름 미리보기)을 고르면 바로 한글을 입력할 수 있습니다. 기존 단축키는 유지됩니다.")
      }
      Divider()
      if access == .keyboard {
        Text("연결된 키보드를 찾지 못했어요. 키보드를 연결한 뒤 돌아오면 다시 확인합니다.")
      } else {
        Text("1. 입력 모니터링에서 GureumPreview.app을 허용하세요.")
        HStack {
          Button("입력 모니터링 열기") { Setup.openInputMonitoring() }
          Button("구름 위치 보기") { NSWorkspace.shared.activateFileViewerSelecting([Setup.installed]) }
        }
        if access == .permission {
          Text(
            "이미 켜져 있나요? 목록에서 GureumPreview.app만 − 버튼으로 제거하세요. ‘구름 위치 보기’로 찾은 앱을 목록에 끌어 놓고 다시 허용하세요."
          )
          .foregroundStyle(.secondary)
        } else {
          Text("다른 키보드 앱에서 이 키보드를 사용 중인지도 확인하세요.").foregroundStyle(.secondary)
        }
        Text("2. 이 창으로 돌아오면 구름이 권한을 확인합니다. 계속 연결되지 않으면 구름만 다시 시작하세요.")
        HStack {
          Button("다시 확인") { startEngine(enableDirect: true) }
          Button("구름만 다시 시작") { accessDialog = true }
            .accessibilityIdentifier("gureum.access.restart")
        }
      }
    }.font(.callout).fixedSize(horizontal: false, vertical: true).panel()
      .accessibilityElement(children: .contain).accessibilityIdentifier("gureum.access.help")
  }
  @available(macOS 27.3, *)
  private func requestJumpControl() {
    error = ""
    hint = ""
    do {
      try Setup.requestJumpControl()
      hint = "권한 요청이 나타나면 Jump Desktop만 선택하세요. 이 창으로 돌아오면 다시 확인합니다."
      refresh()
    } catch let issue {
      error = issue.localizedDescription
    }
  }

  private var jumpPermission: some View {
    VStack(alignment: .leading, spacing: 7) {
      if #available(macOS 27.3, *) {
        Text("이 Mac에서 GureumPreview.app이 Jump Desktop만 제어하도록 허용하세요.")
        HStack {
          Button("Jump 제어 요청") { requestJumpControl() }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("gureum.jump.request")
          Button("권한 설정 열기") { Setup.openAccessibility() }
          Button("다시 확인") { refresh() }
        }
        Text(
          "개인정보 보호 및 보안 → 시스템 및 앱 보호 기능 오버라이드 → GureumPreview.app → 앱 선택에서 Jump Desktop.app만 선택하세요. 시스템 보호 기능은 그대로 두세요."
        )
        .foregroundStyle(.secondary)
      } else {
        Text("macOS 27.3부터 Jump Desktop만 선택해 제어를 허용할 수 있습니다. 이전 버전에서는 구름에 이미 손쉬운 사용 권한이 있어야 합니다.")
      }
    }
  }

  @ViewBuilder private func jumpStatus(_ status: JumpLocalStatus) -> some View {
    switch status {
    case .setup:
      Text("설정 도우미에서 구름 설치와 자판 등록을 먼저 확인하세요.")
    case .enableDirect:
      Button("Caps Lock 직접 전환 켜기") { enableCaps(true) }
    case .launch:
      Button("구름 실행") { startEngine() }
    case .keyboard:
      Text(directMessage).foregroundStyle(.orange)
    case .permission:
      jumpPermission
    case .failed:
      Text("단축키를 보내지 못했습니다. Jump의 원격 화면을 클릭한 뒤 다시 시도하세요.")
        .foregroundStyle(.orange)
      Button("권한 설정 열기") { Setup.openAccessibility() }
    case .prepared:
      Text(
        prefs.hold
          ? "짧게 누르면 키를 뗄 때 전송합니다. 0.5초간 누르면 이 Mac의 대문자 잠금만 켜거나 끕니다."
          : "키를 누르는 순간 전송합니다. 길게 누르려면 아래에서 ‘길게 눌러 대문자 잠금’을 켜세요.")
    case .waiting:
      Text("구름 입력기의 응답을 확인하고 있습니다.")
    }
  }

  private var jumpRemoteChecks: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label("원격 Mac · 전환 미확인", systemImage: "questionmark.circle")
        .font(.headline).accessibilityIdentifier("gureum.jump.remote")
      Text("구름은 원격 설정이나 입력 결과를 읽을 수 없습니다. 접속할 Mac마다 직접 확인하세요.")
        .foregroundStyle(.secondary)
      Label {
        VStack(alignment: .leading, spacing: 3) {
          Text("원격 Mac의 시스템 설정 → 키보드 → 키보드 단축키 → 입력 소스")
          Text("**이전 입력 소스 선택**에 체크하고 **Ctrl+Space**인지 확인하세요.")
          Text("F19 등 다른 키라면 이 행의 단축키만 이중 클릭하고 Ctrl+Space를 누르세요.")
          Text("‘기본값 복원’은 다른 단축키도 초기화합니다.").foregroundStyle(.secondary)
        }
      } icon: {
        Image(systemName: "1.circle")
      }
      Label {
        VStack(alignment: .leading, spacing: 3) {
          Text("원격 Mac에서 텍스트 편집기(TextEdit)의 빈 문서를 열고 **Ctrl+Space**를 직접 눌러 보세요.")
          Text("최근 두 입력 소스가 번갈아 선택됩니다. 3개 이상이면 입력 메뉴에서 ABC와 한국어 두벌식을 차례로 선택하고 두 자판이 오가는지 확인하세요.")
          Text("다른 앱이 열리면 그 앱의 단축키가 겹치는지 확인하세요.").foregroundStyle(.secondary)
        }
      } icon: {
        Image(systemName: "2.circle")
      }
      Label {
        VStack(alignment: .leading, spacing: 3) {
          Text("Jump에서 같은 문서를 클릭하고 실제 키보드로 다음 순서를 두 번 실행하세요.")
          Text("**Caps Lock 짧게 눌렀다 떼기 → gks → 공백**")
          Text("원격 입력 메뉴에 맞게 ‘한’과 ‘gks’가 한 번씩 나와야 합니다.")
          Text("원격 Mac에서 Ctrl+Space가 되는데 Jump에서만 안 되면 Remote → Send macOS Shortcuts가 켜져 있는지 확인하세요.")
            .foregroundStyle(.secondary)
        }
      } icon: {
        Image(systemName: "3.circle")
      }
    }
  }

  private var jumpPanel: some View {
    VStack(alignment: .leading, spacing: 9) {
      Toggle(
        "Jump에서 원격 Mac 한영 전환",
        isOn: Binding(
          get: { prefs.jumpNative },
          set: { value in
            prefs.set("jumpNative", value)
            jumpSender = "off"
            refresh()
          }
        )
      ).toggleStyle(.switch).font(.headline).disabled(!ready)
        .accessibilityIdentifier("gureum.jump.native")
      Text("Jump Desktop의 원격 화면에서 Caps Lock을 누르면 Ctrl+Space를 보냅니다. 원격 Mac에 구름을 설치할 필요가 없습니다.")
        .foregroundStyle(.secondary)
      if prefs.jumpNative {
        let status = JumpLocalStatus.check(
          ready: ready, diagnostics: d, direct: directStatus, sender: jumpSender)
        Divider()
        Label(status.title, systemImage: "keyboard")
          .font(.headline).accessibilityIdentifier("gureum.jump.local")
        jumpStatus(status)
      } else {
        Text("이 Mac에서 구름에 입력 모니터링과 Jump Desktop 제어 권한이 필요합니다.")
      }
      Divider()
      jumpRemoteChecks
    }.font(.callout).fixedSize(horizontal: false, vertical: true).panel()
  }

  @ViewBuilder private var remoteGuide: some View {
    if ready && !prefs.jumpNative && prefs.space && (access == .normal || (page == .guide && !caps))
    {
      HStack(spacing: 10) {
        Label(
          "이 Mac에서 구름 쿼티를 선택하고 Shift + Space로 두벌식 전환을 시험할 수 있습니다. ABC에서는 작동하지 않습니다.",
          systemImage: "desktopcomputer"
        ).font(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        Button("쿼티로 바꾸고 테스트") {
          go(.test, startSpaceTest: true)
        }
        .accessibilityLabel("구름 쿼티로 바꾸고 Shift + Space 테스트 시작")
        .accessibilityIdentifier("gureum.test.remote")
      }
    }
  }
  @ViewBuilder private var mapping: some View {
    let known = d.capsToF19 == true && !d.deviceSpecificCaps
    let conflict = d.previousF19 == true
    if conflict || !known || d.previousF19 == nil {
      VStack(alignment: .leading, spacing: 8) {
        if conflict {
          Label("macOS에서 F19를 사용 중입니다", systemImage: "exclamationmark.circle.fill")
            .foregroundStyle(.orange).fontWeight(.semibold)
          Text(
            d.otherF19
              ? "키보드 단축키에서 F19를 사용하는 기능을 해제하거나 다른 키로 바꾸세요."
              : "키보드 단축키 → 입력 소스에서 ‘이전 입력 소스 선택’을 끄거나 다른 키로 바꾸세요. Caps Lock → F19 연결은 유지하세요.")
          Button("키보드 설정 열기") { Setup.openKeyboard() }
        } else if d.previousF19 == nil {
          Text("키보드 단축키 → 입력 소스에서 F19를 쓰는 항목이 없는지 확인하세요.")
          Button("키보드 설정 열기") { Setup.openKeyboard() }
        }
        if !known {
          Text(
            "Karabiner-Elements의 Simple Modifications에서 caps_lock을 f19로 연결하세요. 키보드별 설정은 직접 확인해 주세요."
          )
          if let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "org.pqrs.Karabiner-Elements.Settings")
          {
            Button("Karabiner 열기") { NSWorkspace.shared.open(url) }
          }
        }
      }.font(.callout).fixedSize(horizontal: false, vertical: true).panel()
    } else {
      Label("Caps Lock → F19 연결 확인 · macOS 단축키 충돌 없음", systemImage: "checkmark.circle.fill")
        .font(.callout).foregroundStyle(.secondary)
    }
  }
  private var keys: some View {
    VStack(alignment: .leading, spacing: 12) {
      heading("한영 전환", "재생 아이콘을 눌러 동작을 살펴보세요. 스위치를 바꾸면 바로 저장됩니다.")
      jumpPanel
      if access != .normal { recoveryPanel }
      remoteGuide
      PreviewScene(mode: demo == "legacy" ? "caps" : demo, enabled: demoEnabled)
      VStack(spacing: 11) {
        option(
          "caps", "Caps Lock 직접 전환", "키를 누르는 순간 ABC에서 두벌식으로, 구름에서는 한글과 영문 사이를 전환합니다.",
          d.directEnabled)
        if demo == "caps" || d.directEnabled { directGuide }
        Divider()
        DisclosureGroup("기존 F19 방식", isExpanded: $legacyExpanded) {
          option(
            "legacy", "F19로 전환", "기존 매핑을 사용할 때만 켜세요. 직접 전환과 동시에 쓸 수 없습니다.",
            d.previewEnabled,
            locked: d.directEnabled || (d.previousF19 == true && !d.previewEnabled))
          if !d.directEnabled { mapping }
        }
        Divider()
        option(
          "space", "Shift + Space",
          prefs.customSpace ? "기존 사용자 단축키를 유지합니다." : "구름 쿼티와 두벌식 사이를 오갑니다.", prefs.space,
          locked: prefs.customSpace)
        Divider()
        option(
          "protection", "대문자 뒤 공백 유지", "Shift를 누른 채 글자를 쓴 뒤 Space를 누르면 공백이 들어갑니다.",
          prefs.protection, locked: !prefs.space || prefs.customSpace)
        Divider()
        option("escape", "Esc로 영문 전환", "한글 입력 중 Esc 또는 Control + [를 누르면 쿼티로 돌아갑니다.", prefs.escape)
        Divider()
        option(
          "f18", "전용 F18",
          prefs.customRight ? "기존 오른쪽 키 설정을 유지합니다." : "F18로 전환합니다. 오른쪽 ⌘ 도우미는 별도로 실행해야 합니다.",
          prefs.f18, locked: prefs.customRight)
      }.panel()
      HStack {
        Text("로그인 후 구름 자판을 한 번 선택하면 ABC에서도 전환할 수 있습니다.").font(.callout).foregroundStyle(.secondary)
        Spacer()
        Button("입력해 보기") { go(.test) }.buttonStyle(.borderedProminent).disabled(!ready)
      }
    }
  }

  private func appName(_ id: String) -> String {
    guard !id.isEmpty else { return "기본 동작" }
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
      return FileManager.default.displayName(atPath: url.path)
    }
    return id
  }
  private func chooseApp() {
    let panel = NSOpenPanel()
    panel.title = "규칙을 적용할 앱 선택"
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.application]
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url)?.bundleIdentifier
    {
      appID = bundle
    }
  }
  private var appChoices: [String] {
    let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
      .compactMap { $0.bundleIdentifier }
    return Set(running + Array(prefs.rules.keys) + [appID]).filter { !$0.isEmpty }
      .sorted { appName($0).localizedStandardCompare(appName($1)) == .orderedAscending }
  }
  private var apps: some View {
    let rule = prefs.rules[appID] ?? "standard"
    return VStack(alignment: .leading, spacing: 14) {
      heading("창과 앱", "기본값은 새 창 영문과 기존 창 복원입니다. 앱별로 다르게 설정할 수 있어요.")
      PreviewScene(mode: rule == "standard" ? "windows" : rule, enabled: prefs.windows)
      Toggle(
        "창별 한영 상태 기억 및 자동 전환",
        isOn: Binding(
          get: { prefs.windows },
          set: { prefs.set("windows", $0) })
      ).toggleStyle(.switch).font(.headline)
        .frame(maxWidth: .infinity, alignment: .leading).disabled(!ready).panel()
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("앱별 규칙").font(.headline)
          Spacer()
          Button("다른 앱 선택…", action: chooseApp)
        }
        Picker("대상 앱", selection: $appID) {
          Text("앱을 선택하세요").tag("")
          ForEach(appChoices, id: \.self) { id in
            Text(appName(id) + (prefs.rules[id] == nil ? "" : "   •")).tag(id)
          }
        }
        Picker("창을 열 때", selection: Binding(get: { rule }, set: { prefs.setRule($0, for: appID) }))
        {
          ForEach(ruleNames, id: \.0) { pair in Text(pair.1).tag(pair.0) }
        }.disabled(appID.isEmpty || !ready || !prefs.windows)
        if prefs.rules[appID] != nil {
          Button("이 앱을 기본값으로 복원") { prefs.setRule("standard", for: appID) }.disabled(!ready)
        }
        if !prefs.windows { Text("자동 전환을 꺼도 앱별 규칙은 남습니다.").foregroundStyle(.secondary) }
        Text("규칙은 해당 앱의 다음 창 선택부터 적용됩니다. 같은 창의 탭과 입력 칸은 한영 상태를 공유합니다.")
          .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary).font(.callout)
      }.panel()
      if d.perDocument == true {
        HStack {
          Text("macOS의 ‘문서의 입력 소스로 자동으로 전환’이 켜져 있습니다. 창 전환이 겹치면 이 옵션을 꺼 보세요.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          Button("키보드 설정") { Setup.openKeyboard() }
        }
      }
    }
  }
  private var exercise: some View {
    VStack(alignment: .leading, spacing: 16) {
      heading("첫 글자 확인", "기능을 직접 사용해 보고, 전환된 자판과 입력 결과를 함께 확인하세요.")
      Picker("전환 키", selection: $caps) {
        Text("Caps Lock").tag(true)
        Text("Shift + Space").tag(false)
      }.pickerStyle(.segmented).labelsHidden()
        .onChange(of: caps) { _, _ in
          armed = false
          passed = false
          typed = ""
          verifying = false
        }
      if caps && access != .normal {
        Button("Caps Lock 연결 방법 보기") { go(.keys) }.buttonStyle(.borderedProminent)
      }
      PreviewScene(mode: caps ? "caps" : "space", enabled: true)
      VStack(alignment: .leading, spacing: 12) {
        Text(
          armed
            ? (caps ? "이제 Caps Lock을 한 번 누르세요." : "이제 Shift + Space를 누르세요.")
            : (caps
              ? "‘ABC로 바꾸고 시작’을 누른 뒤 Caps Lock을 한 번 누르세요."
              : "‘쿼티로 바꾸고 시작’을 누른 뒤 Shift + Space를 누르세요.")
        ).font(.headline)
        Text("이어서 G, K, S 키를 차례로 누르고 Space로 ‘한’을 확정하세요. Shift는 누르지 마세요.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        TextField("여기에 입력", text: $typed).textFieldStyle(.roundedBorder).font(.title2)
          .focused($editing).disabled(!ready)
          .onAppear {
            guard startSpaceOnAppear else { return }
            startSpaceOnAppear = false
            guard ready, prefs.space, !caps, NSApp.isActive else { return }
            resetTest()
          }
          .onChange(of: typed) { _, value in
            guard armed && value.last == " " else { return }
            refresh()
            passed = Setup.exercise(value, selected: d.selected, armed: armed)
            armed = false
            if !passed { error = "‘한’과 구름 두벌식이 함께 확인되지 않았습니다. 전환 설정을 확인한 뒤 다시 시도하세요." }
          }
        if completed {
          Label("확인 완료 · 구름 두벌식으로 ‘한’이 입력됐습니다.", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green).fontWeight(.semibold)
        }
        HStack {
          Button(armed ? "처음부터 다시" : (caps ? "ABC로 바꾸고 시작" : "쿼티로 바꾸고 시작"), action: resetTest)
            .buttonStyle(.borderedProminent)
            .disabled(
              !ready || verifying
                || (caps ? !d.abc || !d.capsReady(status: directStatus) : !prefs.space))
          Button("전환 설정") { go(.keys) }
          if armed { Text("지금 입력하세요").foregroundStyle(.secondary) }
        }
        if caps && !d.abc { Text("ABC가 등록되어 있어야 합니다.").foregroundStyle(.secondary) }
        if caps && d.directEnabled && !d.capsReady(status: directStatus) {
          Text(directMessage).foregroundStyle(.secondary)
        }
        if caps && !d.switchEnabled {
          Text("먼저 ‘한영 전환’에서 Caps Lock을 켜세요.").foregroundStyle(.secondary)
        }
      }.panel()
      Text("입력 내용은 이 칸에서만 확인하며 저장하거나 전송하지 않습니다.")
        .font(.callout).foregroundStyle(.secondary)
    }
  }
}
