import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum RuleBehavior: String, CaseIterable {
  case standard, newKorean, enterEnglish, enterKorean, disabled

  var title: String {
    switch self {
    case .standard: "기본값 사용"
    case .newKorean: "새 창만 한글"
    case .enterEnglish: "항상 영문"
    case .enterKorean: "항상 한글"
    case .disabled: "자동 전환 끔"
    }
  }

  var initial: String {
    switch self {
    case .standard, .enterEnglish: "영문"
    case .newKorean, .enterKorean: "한글"
    case .disabled: "전환 안 함"
    }
  }

  var returning: String {
    switch self {
    case .standard, .newKorean: "마지막 상태"
    case .enterEnglish, .enterKorean, .disabled: initial
    }
  }
}

// Classification is presentation metadata only. Never infer a bundle ID or a
// runtime rule from a title, category, path, or bundle identifier prefix.
enum RuleCategory: String, CaseIterable {
  case development = "개발·터미널"
  case web = "웹 브라우저"
  case chat = "메신저·소셜"
  case office = "문서·업무"
  case media = "디자인·미디어"
  case utilities = "유틸리티"
  case other = "기타"
  case missing = "위치 확인 필요"

  static func classify(id: String, category: String?, located: Bool) -> Self {
    guard located else { return .missing }
    switch id {
    case "com.apple.Terminal", "com.googlecode.iterm2", "com.microsoft.VSCode",
      "com.apple.dt.Xcode", "com.openai.codex", "com.mitchellh.ghostty":
      return .development
    case "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox",
      "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser":
      return .web
    case "com.kakao.KakaoTalkMac", "com.tinyspeck.slackmacgap", "com.apple.MobileSMS",
      "com.microsoft.teams2", "ru.keepcoder.Telegram":
      return .chat
    default: break
    }
    switch category {
    case "public.app-category.developer-tools": return .development
    case "public.app-category.social-networking": return .chat
    case "public.app-category.productivity", "public.app-category.business",
      "public.app-category.education", "public.app-category.reference":
      return .office
    case "public.app-category.graphics-design", "public.app-category.photography",
      "public.app-category.music", "public.app-category.video":
      return .media
    case "public.app-category.utilities": return .utilities
    default: return .other
    }
  }
}

/// Identity always comes from the saved dictionary key, including when an
/// app is offline, uninstalled or has the same display name as another app.
struct RuleApp: Identifiable {
  let id: String
  let name: String
  let url: URL?
  let running: Bool
  var category: RuleCategory = .other

  var nameKey: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
      .folding(
        options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
  }

  static func ordered(_ a: Self, _ b: Self) -> Bool {
    let order = a.name.localizedStandardCompare(b.name)
    return order == .orderedSame ? a.id < b.id : order == .orderedAscending
  }

  @MainActor
  static func resolve(_ id: String, running: NSRunningApplication? = nil, chosen: URL? = nil)
    -> Self
  {
    let url =
      chosen ?? running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    let display =
      running?.localizedName ?? url.map { FileManager.default.displayName(atPath: $0.path) }
    let name = display.map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }
    let declared = url.flatMap {
      Bundle(url: $0)?.infoDictionary?["LSApplicationCategoryType"] as? String
    }
    let category = RuleCategory.classify(id: id, category: declared, located: url != nil)
    return Self(
      id: id, name: name ?? "앱을 찾을 수 없음", url: url, running: running != nil, category: category)
  }
}

struct SavedRule: Identifiable {
  let app: RuleApp
  let raw: String
  var id: String { app.id }
  var behavior: RuleBehavior? { RuleBehavior(rawValue: raw) }

  static func rows(
    _ rules: [String: String], apps: [String: RuleApp], search: String, filter: RuleBehavior?,
    ascending: Bool
  ) -> [Self] {
    let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
    let rows = rules.compactMap { id, raw -> Self? in
      guard filter == nil || raw == filter?.rawValue else { return nil }
      let app =
        apps[id]
        ?? RuleApp(id: id, name: "앱을 찾을 수 없음", url: nil, running: false, category: .missing)
      guard
        query.isEmpty || id.localizedStandardContains(query)
          || app.name.localizedStandardContains(query)
          || app.category.rawValue.localizedStandardContains(query)
      else { return nil }
      return Self(app: app, raw: raw)
    }
    return rows.sorted {
      ascending ? RuleApp.ordered($0.app, $1.app) : RuleApp.ordered($1.app, $0.app)
    }
  }
}

enum RuleGrouping: String, CaseIterable {
  case category = "분류별"
  case behavior = "동작별"
  case name = "이름별"
}

struct RuleFamily: Identifiable {
  let id: String
  let rows: [SavedRule]
  var title: String { rows[0].app.name }
  var summary: String {
    guard rows.allSatisfy({ $0.raw == rows[0].raw }) else { return "동작 혼합" }
    return rows[0].behavior?.title ?? "알 수 없음"
  }

  // Retain the user's sort order, independent of dictionary iteration order.
  static func fold(_ rows: [SavedRule]) -> [Self] {
    var seen = Set<String>()
    let members = Dictionary(grouping: rows) { $0.app.nameKey }
    return rows.compactMap {
      let key = $0.app.nameKey
      guard seen.insert(key).inserted, let group = members[key] else { return nil }
      return Self(id: key, rows: group)
    }
  }
}

struct RuleSection: Identifiable {
  let id: String
  let rows: [SavedRule]
  var families: [RuleFamily] { RuleFamily.fold(rows) }

  // The input is already filtered. No action may reach hidden rows.
  static func sections(_ rows: [SavedRule], by grouping: RuleGrouping) -> [Self] {
    let keys: [String]
    let buckets: [String: [SavedRule]]
    switch grouping {
    case .name: return rows.isEmpty ? [] : [Self(id: "앱 이름", rows: rows)]
    case .category:
      keys = RuleCategory.allCases.map(\.rawValue)
      buckets = Dictionary(grouping: rows) { $0.app.category.rawValue }
    case .behavior:
      keys = RuleBehavior.allCases.map(\.title) + ["알 수 없음"]
      buckets = Dictionary(grouping: rows) { $0.behavior?.title ?? "알 수 없음" }
    }
    return keys.compactMap { key in buckets[key].map { Self(id: key, rows: $0) } }
  }

  static func available(_ catalog: [String: RuleApp], saved: [String: String]) -> [Self] {
    let running = catalog.values.filter { $0.running && saved[$0.id] == nil }
      .sorted(by: RuleApp.ordered).map { SavedRule(app: $0, raw: "standard") }
    return sections(running, by: .category)
  }
}

private typealias RuleState<T> = SwiftUI.State<T>

struct RuleDraft: Identifiable {
  let id = UUID()
  let apps: [RuleApp]
  let snapshot: [String: String]
  var ids: Set<String> { Set(apps.map(\.id)) }
  var suggested: Set<String> {
    // Bulk edits do not silently replace unrecognised future rules.
    Set(
      apps.compactMap { app in
        if let raw = snapshot[app.id], RuleBehavior(rawValue: raw) == nil { return nil }
        return app.id
      })
  }
  func limiting(to chosen: Set<String>) -> Self {
    Self(apps: apps.filter { chosen.contains($0.id) }, snapshot: snapshot)
  }
}

private struct AppIdentity: View {
  let app: RuleApp
  var body: some View {
    HStack(spacing: 9) {
      if let path = app.url?.path {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
          .frame(width: 30, height: 30).accessibilityHidden(true)
      } else {
        Image(systemName: "app.dashed").font(.title2).frame(width: 30, height: 30)
          .foregroundStyle(.secondary).accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: app.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        Text(verbatim: app.id).font(.caption).foregroundStyle(.secondary)
          .lineLimit(1).truncationMode(.middle)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
      .help(app.name + "\n" + app.id)
  }
}

private struct RuleEditor: View {
  let draft: RuleDraft
  let save: (RuleBehavior, RuleDraft) -> Void
  @Environment(\.dismiss) private var dismiss
  @RuleState private var choice: RuleBehavior?
  @RuleState private var included: Set<String>
  @RuleState private var confirmingReset = false

  init(draft: RuleDraft, save: @escaping (RuleBehavior, RuleDraft) -> Void) {
    self.draft = draft
    self.save = save
    _included = RuleState(initialValue: draft.apps.count == 1 ? draft.ids : draft.suggested)
    let value = draft.apps.count == 1 ? draft.snapshot[draft.apps[0].id] : nil
    _choice = RuleState(
      initialValue: value == "standard" ? nil : value.flatMap(RuleBehavior.init(rawValue:)))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      if draft.apps.count == 1 {
        AppIdentity(app: draft.apps[0])
      } else {
        HStack {
          Text("적용 대상 \(included.count) / \(draft.apps.count)").font(.title3.bold())
          Spacer()
          Button("모두 선택") { included = draft.ids }
          Button("선택 해제") { included.removeAll() }
        }
        Text("체크한 번들 ID에만 적용합니다. 예외로 둘 앱은 체크를 해제하세요.")
          .font(.callout).foregroundStyle(.secondary)
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(draft.apps) { app in
              HStack {
                Toggle(
                  app.id,
                  isOn: Binding(
                    get: { included.contains(app.id) },
                    set: { checked in
                      if checked { included.insert(app.id) } else { included.remove(app.id) }
                    })
                ).toggleStyle(.checkbox).labelsHidden()
                AppIdentity(app: app)
                let raw = draft.snapshot[app.id] ?? "standard"
                Text(RuleBehavior(rawValue: raw)?.title ?? "알 수 없음").font(.caption)
              }
            }
          }
        }.frame(height: 155)
      }
      Divider()
      Picker("창을 선택할 때", selection: $choice) {
        Text("동작 선택").tag(nil as RuleBehavior?)
        if draft.apps.count > 1 && draft.apps.allSatisfy({ draft.snapshot[$0.id] != nil }) {
          Text("규칙 삭제 · 기본값 복원").tag(Optional(RuleBehavior.standard))
        }
        ForEach(RuleBehavior.allCases.filter { $0 != .standard }, id: \.self) { behavior in
          Text(behavior.title).tag(Optional(behavior))
        }
      }.pickerStyle(.menu)
      if let choice {
        PreviewScene(mode: choice.rawValue, enabled: true)
      } else {
        Text("동작을 선택하면 새 창과 기존 창에서 어떻게 바뀌는지 볼 수 있습니다.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Spacer()
        Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(draft.apps.count == 1 ? "저장" : "\(included.count)개 앱에 적용") {
          if choice == .standard {
            confirmingReset = true
          } else if let choice {
            save(choice, draft.limiting(to: included))
          }
        }.keyboardShortcut(.defaultAction).disabled(
          choice == nil || included.isEmpty)
      }
    }.padding(22).frame(width: 445)
      .alert("선택한 앱 \(included.count)개의 규칙을 삭제할까요?", isPresented: $confirmingReset) {
        Button("기본값으로 복원", role: .destructive) { save(.standard, draft.limiting(to: included)) }
        Button("취소", role: .cancel) {}
      } message: {
        Text("체크한 앱만 기본 동작으로 돌아갑니다. 나머지 앱의 규칙은 유지됩니다.")
      }
  }
}

@MainActor
struct AppRuleList: View {
  @ObservedObject var prefs: Preferences
  @Binding var target: String
  let ready: Bool
  let perDocument: Bool
  var fixture: [RuleApp]? = nil
  @RuleState private var catalog: [String: RuleApp] = [:]
  @RuleState private var query = ""
  @RuleState private var filter: RuleBehavior?
  @RuleState private var ascending = true
  @RuleState private var grouping: RuleGrouping = .category
  @RuleState private var selecting = false
  @RuleState private var selection = Set<String>()
  @RuleState private var draft: RuleDraft?
  @RuleState private var reset: RuleDraft?
  @RuleState private var appError = ""
  @RuleState private var showExample = false

  private var rows: [SavedRule] {
    SavedRule.rows(prefs.rules, apps: catalog, search: query, filter: filter, ascending: ascending)
  }

  private func refreshCatalog() {
    if let fixture {
      catalog = Dictionary(uniqueKeysWithValues: fixture.map { ($0.id, $0) })
      return
    }
    var next: [String: RuleApp] = [:]
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
      guard let id = app.bundleIdentifier, !id.isEmpty, next[id] == nil else { continue }
      next[id] = RuleApp.resolve(id, running: app)
    }
    for id in prefs.rules.keys where next[id] == nil { next[id] = RuleApp.resolve(id) }
    catalog = next
  }

  private func edit(_ apps: [RuleApp]) {
    guard ready, !apps.isEmpty else { return }
    draft = RuleDraft(apps: apps, snapshot: prefs.rules)
  }

  private func consumeTarget() {
    guard ready, !target.isEmpty else { return }
    let id = target
    target = ""
    edit([catalog[id] ?? RuleApp.resolve(id)])
  }

  private func chooseApp() {
    let panel = NSOpenPanel()
    panel.title = "규칙을 적용할 앱 선택"
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.application]
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = true
    guard panel.runModal() == .OK else { return }
    var chosen: [String: RuleApp] = [:]
    for url in panel.urls {
      guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
        appError = "번들 ID를 확인할 수 없는 앱이 있어 선택을 취소했습니다."
        return
      }
      chosen[id] = RuleApp.resolve(id, chosen: url)
    }
    edit(chosen.values.sorted(by: RuleApp.ordered))
  }

  private func apply(_ value: RuleBehavior, _ request: RuleDraft) {
    guard ready, !request.apps.isEmpty else { return }
    draft = nil
    reset = nil
    let adding = request.ids.contains { request.snapshot[$0] == nil }
    guard prefs.applyRule(value.rawValue, to: request.ids, matching: request.snapshot) else {
      return
    }
    if adding {
      query = ""
      filter = nil
    }
    selecting = false
    selection.removeAll()
  }

  private var defaultPanel: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("창별 한영 상태 기억").font(.title2.bold())
        Spacer()
        Button("동작 예시", systemImage: "play.circle") { showExample = true }
          .buttonStyle(.link)
          .popover(isPresented: $showExample) {
            PreviewScene(mode: "windows", enabled: prefs.windows).padding(15).frame(width: 420)
          }
        Toggle(
          "창별 한영 상태 기억", isOn: Binding(get: { prefs.windows }, set: { prefs.set("windows", $0) })
        )
        .labelsHidden().toggleStyle(.switch).disabled(!ready)
        .accessibilityIdentifier("gureum.rules.enabled")
      }
      HStack(spacing: 9) {
        Text("기본 동작").fontWeight(.semibold)
        Divider().frame(height: 13)
        if prefs.windows {
          Text("새 창은 영문으로 열고 기존 창은 마지막 한영 상태로 돌아갑니다.")
        } else {
          Text("자동 전환이 꺼져 있습니다. 저장한 규칙은 다시 켜면 적용됩니다.")
        }
      }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }

  private var add: some View {
    Menu {
      Button("다른 앱 선택…", action: chooseApp)
      Section("실행 중인 앱") {
        let groups = RuleSection.available(catalog, saved: prefs.rules)
        if groups.isEmpty { Text("추가할 앱이 없습니다") }
        ForEach(groups) { section in
          Menu("\(section.id) · \(section.rows.count)") {
            if section.rows.count > 1 {
              Button("이 분류에서 선택…") { edit(section.rows.map(\.app)) }
              Divider()
            }
            ForEach(section.families) { family in
              if family.rows.count == 1 {
                let app = family.rows[0].app
                Button(app.name + "  ·  " + app.id) { edit([app]) }
              } else {
                Button("\(family.title) · \(family.rows.count)개 중 선택…") {
                  edit(family.rows.map(\.app))
                }
              }
            }
          }
        }
      }
    } label: {
      Label("앱 추가", systemImage: "plus")
    }.fixedSize().disabled(!ready).accessibilityIdentifier("gureum.rules.add")
  }

  private var controls: some View {
    HStack(spacing: 9) {
      Text("앱별 규칙").font(.headline)
      Text(
        query.isEmpty && filter == nil
          ? "\(prefs.rules.count)" : "\(rows.count) / \(prefs.rules.count)"
      )
      .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
      Spacer()
      if selecting {
        Text("\(selection.count)개 선택").foregroundStyle(.secondary)
        Button("일괄 변경") { edit(rows.filter { selection.contains($0.id) }.map(\.app)) }
          .disabled(selection.isEmpty || !ready)
          .accessibilityIdentifier("gureum.rules.batch")
      }
      if !prefs.rules.isEmpty {
        Button(selecting ? "완료" : "선택") {
          selecting.toggle()
          selection.removeAll()
        }.disabled(!ready)
      }
      if !selecting { add }
    }
  }

  private var searchBar: some View {
    HStack(spacing: 10) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("앱 이름, 분류, 번들 ID 검색", text: $query).textFieldStyle(.plain)
          .accessibilityIdentifier("gureum.rules.search")
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("검색 지우기")
        }
      }.padding(.horizontal, 9).frame(height: 28)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
      Picker("목록 분류", selection: $grouping) {
        ForEach(RuleGrouping.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
      }.labelsHidden().frame(width: 94).accessibilityIdentifier("gureum.rules.grouping")
      Picker("규칙 필터", selection: $filter) {
        Text("모든 규칙").tag(nil as RuleBehavior?)
        ForEach(RuleBehavior.allCases, id: \.self) { item in
          if item != .standard || prefs.rules.values.contains(item.rawValue) {
            Text(item.title).tag(Optional(item))
          }
        }
      }.labelsHidden().frame(width: 142).accessibilityIdentifier("gureum.rules.filter")
    }
  }

  private var columnHeaders: some View {
    HStack(spacing: 8) {
      Button {
        ascending.toggle()
      } label: {
        HStack(spacing: 5) {
          Text("앱 이름")
          Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.caption2)
        }
      }.buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(ascending ? "앱 이름 오름차순, 내림차순으로 정렬" : "앱 이름 내림차순, 오름차순으로 정렬")
      Text("새 창").frame(width: 72)
      Text("기존 창").frame(width: 86)
      Color.clear.frame(width: 57, height: 1)
    }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
      .padding(.horizontal, 12).frame(height: 32).background(.primary.opacity(0.045))
  }

  @ViewBuilder
  private func row(_ item: SavedRule) -> some View {
    let behavior = item.behavior
    HStack(spacing: 8) {
      HStack(spacing: 7) {
        if selecting {
          Toggle(
            "선택 " + item.id,
            isOn: Binding(
              get: { selection.contains(item.id) },
              set: { checked in
                if checked { selection.insert(item.id) } else { selection.remove(item.id) }
              })
          ).labelsHidden().toggleStyle(.checkbox)
        }
        AppIdentity(app: item.app)
      }.frame(maxWidth: .infinity, alignment: .leading)
      Text(behavior?.initial ?? "알 수 없음")
        .foregroundStyle(
          behavior == .newKorean || behavior == .enterKorean ? Color.accentColor : Color.primary
        )
        .frame(width: 72)
      Text(behavior?.returning ?? "알 수 없음").frame(width: 86)
      HStack(spacing: 12) {
        Button {
          edit([item.app])
        } label: {
          Image(systemName: "pencil")
        }
        .accessibilityLabel(item.app.name + " 규칙 수정").help("규칙 수정")
        .accessibilityIdentifier("gureum.rules.edit." + item.id)
        Button {
          reset = RuleDraft(apps: [item.app], snapshot: prefs.rules)
        } label: {
          Image(systemName: "trash")
        }.accessibilityLabel(item.app.name + " 규칙 삭제").help("이 앱의 규칙을 삭제하고 기본값으로 복원")
          .accessibilityIdentifier("gureum.rules.reset." + item.id)
      }.frame(width: 57).buttonStyle(.borderless).disabled(!ready || selecting)
    }.font(.callout).padding(.horizontal, 12).frame(height: 54)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("gureum.rules.row." + item.id)
  }

  @ViewBuilder
  private func groupAction(_ items: [SavedRule]) -> some View {
    if selecting {
      let ids = Set(items.map(\.id))
      let all = ids.isSubset(of: selection)
      Button(all ? "선택 해제" : "모두 선택") {
        if all { selection.subtract(ids) } else { selection.formUnion(ids) }
      }.controlSize(.small).disabled(!ready)
    } else {
      Button("일괄 변경…") { edit(items.map(\.app)) }
        .controlSize(.small).disabled(!ready)
    }
  }

  @ViewBuilder
  private func familyRows(_ section: RuleSection) -> some View {
    ForEach(section.families) { family in
      if family.rows.count == 1 {
        row(family.rows[0])
      } else {
        DisclosureGroup {
          ForEach(family.rows) { item in row(item) }
        } label: {
          HStack {
            Text(verbatim: family.title).fontWeight(.medium).lineLimit(1)
            Text("\(family.rows.count)개").foregroundStyle(.secondary)
            Spacer()
            Text(family.summary).font(.callout).foregroundStyle(.secondary)
            groupAction(family.rows)
          }.frame(minHeight: 40)
        }.padding(.horizontal, 12)
      }
      Divider().padding(.leading, 12)
    }
  }

  @RuleState private var collapsed = Set<String>()

  @ViewBuilder
  private func sectionRows(_ section: RuleSection) -> some View {
    if grouping == .name {
      familyRows(section)
    } else {
      let folded = collapsed.contains(section.id)
      HStack(spacing: 8) {
        Button {
          if folded { collapsed.remove(section.id) } else { collapsed.insert(section.id) }
        } label: {
          Image(systemName: folded ? "chevron.right" : "chevron.down").frame(width: 12)
          Text(verbatim: section.id).fontWeight(.semibold)
          Text("\(section.rows.count)").monospacedDigit().foregroundStyle(.secondary)
        }.buttonStyle(.plain).accessibilityValue(folded ? "접힘" : "펼쳐짐")
        Spacer()
        if section.rows.count > 1 { groupAction(section.rows) }
      }.padding(.horizontal, 12).frame(height: 34).background(.primary.opacity(0.035))
      if !folded { familyRows(section) }
    }
  }

  private var table: some View {
    let shown = rows
    return VStack(spacing: 0) {
      columnHeaders
      Divider()
      if shown.isEmpty {
        VStack(spacing: 9) {
          Image(systemName: prefs.rules.isEmpty ? "square.stack.3d.up" : "magnifyingglass")
            .font(.title2).foregroundStyle(.secondary)
          Text(prefs.rules.isEmpty ? "저장된 규칙이 없습니다" : "일치하는 규칙이 없습니다").font(.headline)
          if prefs.rules.isEmpty {
            Text("‘앱 추가’에서 기본 동작을 바꿀 앱을 선택하세요.").foregroundStyle(.secondary)
          } else {
            Button("검색과 필터 지우기") {
              query = ""
              filter = nil
            }
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(RuleSection.sections(shown, by: grouping)) { section in
              sectionRows(section)
            }
          }
        }.accessibilityIdentifier("gureum.rules.list")
          .id(grouping.rawValue + query + "/" + (filter?.rawValue ?? "*") + (ascending ? "+" : "-"))
      }
    }.background(Color(nsColor: .controlBackgroundColor))
      .clipShape(RoundedRectangle(cornerRadius: 10))
      .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.11)))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      defaultPanel
      Divider()
      controls
      searchBar
      table
      Text(
        prefs.windows
          ? "분류와 이름은 목록만 묶습니다. 선택한 앱에만 다음 창 선택부터 적용됩니다." : "자동 전환을 다시 켜면 저장된 규칙을 사용합니다."
      )
      .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if perDocument {
        HStack(spacing: 7) {
          Image(systemName: "info.circle").foregroundStyle(.secondary)
          Text("macOS 문서별 전환도 켜져 있습니다. 전환이 겹치면 확인하세요.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          Button("키보드 설정") { Setup.openKeyboard() }.controlSize(.small)
        }
      }
    }
    .onAppear {
      refreshCatalog()
      consumeTarget()
    }
    .onChange(of: target) { _, _ in consumeTarget() }
    .onChange(of: ready) { _, active in
      if !active {
        draft = nil
        reset = nil
        selecting = false
        selection.removeAll()
      }
      consumeTarget()
    }
    .onChange(of: prefs.rules) { _, _ in
      selection.removeAll()
      if prefs.rules.isEmpty { selecting = false }
      if filter == .standard && !prefs.rules.values.contains("standard") { filter = nil }
      refreshCatalog()
    }
    .onChange(of: grouping) { _, _ in
      selection.removeAll()
      collapsed.removeAll()
    }
    .onChange(of: query) { _, _ in
      selection.removeAll()
      collapsed.removeAll()
    }
    .onChange(of: filter) { _, _ in
      selection.removeAll()
      collapsed.removeAll()
    }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didLaunchApplicationNotification)
    ) { _ in refreshCatalog() }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didTerminateApplicationNotification)
    ) { _ in refreshCatalog() }
    .sheet(item: $draft) { request in
      RuleEditor(draft: request, save: apply).disabled(!ready)
    }
    .alert(
      "이 앱의 규칙을 삭제할까요?",
      isPresented: Binding(
        get: { reset != nil }, set: { if !$0 { reset = nil } }), presenting: reset
    ) { request in
      Button("기본값으로 복원", role: .destructive) { apply(.standard, request) }
      Button("취소", role: .cancel) {}
    } message: { request in
      Text(request.apps[0].name + " · " + request.apps[0].id + "\n다른 앱의 규칙은 그대로 유지됩니다.")
    }
    .alert(
      "앱 선택", isPresented: Binding(get: { !appError.isEmpty }, set: { if !$0 { appError = "" } })
    ) {
      Button("확인") {}
    } message: {
      Text(appError)
    }
  }
}
