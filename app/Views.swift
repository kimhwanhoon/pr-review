import SwiftUI

struct Avatar: View {
    let login: String, size: Double
    var body: some View {
        AsyncImage(url: URL(string: "https://github.com/\(login).png?size=\(Int(size * 2))")) { $0.resizable() } placeholder: {
            Circle().fill(.quaternary).overlay { Text(login.prefix(1).uppercased()).font(.system(size: size * 0.45, weight: .medium)).foregroundStyle(.secondary) }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

// MARK: Sidebar

struct Sidebar: View {
    @Bindable private var model = Model.shared
    @State private var search = ""
    @State private var updateProblem: String?

    var body: some View {
        let active = model.active + model.queue
        let drafts = model.drafts.values.filter { d in !active.contains { $0.id == d.key } }.sorted { $0.at > $1.at }
        let found = model.latest.filter { r in
            !active.contains { $0.id == r.key } && !drafts.contains { $0.key == r.key } && (search.isEmpty || "\(r.title) \(r.key) \(r.author)".localizedCaseInsensitiveContains(search))
        }
        List(selection: $model.selection) {
            Label("리뷰 요청", systemImage: "tray").badge(model.requests.count).tag("")
            Label("공부 노트", systemImage: "book.closed").badge(Study.shared.due.count).tag("study")
            Label("통계", systemImage: "chart.bar").tag("stats")
            if !active.isEmpty {
                Section("진행 중") {
                    ForEach(active) { run in
                        Row(title: run.title.isEmpty ? String(localized: "불러오는 중") : run.title, place: "\(short(run.repo)) #\(run.pr)", author: run.author) {
                            if run.startedAt == nil { Text("대기") } else { ProgressView().controlSize(.mini) }
                        }
                        .tag(run.id)
                    }
                }
            }
            if !drafts.isEmpty {
                Section("게시를 기다리는 초안") {
                    ForEach(drafts) { d in
                        Row(title: d.title, place: "\(short(d.repo)) #\(d.pr)", author: d.author, note: d.key) {
                            if model.posting.contains(d.key) { ProgressView().controlSize(.mini) } else if d.failed != nil {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.important).help("게시하지 못했습니다")
                            } else { Image(systemName: "square.and.pencil").foregroundStyle(Color.pencil).help("게시하기 전에 볼 것") }
                        }
                        .tag(d.key)
                    }
                }
            }
            Section("리뷰한 PR") {
                if found.isEmpty { Text(search.isEmpty ? "아직 없습니다" : "찾는 PR이 없습니다").foregroundStyle(.secondary) }
                ForEach(found, id: \.key) { r in
                    Row(title: r.title, place: "\(short(r.repo)) #\(r.pr)", author: r.author, note: r.key) { status(r) }.tag(r.key)
                }
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: "리뷰한 PR 검색")
        .safeAreaInset(edge: .bottom) {
            if !model.newVersion.isEmpty {
                Button(model.installing ? "설치하는 중" : "새 버전 \(model.newVersion) 설치", systemImage: "arrow.down.circle") { Task { updateProblem = await model.installUpdate() } }
                    .disabled(model.installing).padding(12)
                    .alert("업데이트하지 못했습니다", isPresented: Binding { updateProblem != nil } set: { if !$0 { updateProblem = nil } }) {} message: { Text(updateProblem ?? "") }
            }
        }
    }

    @ViewBuilder private func status(_ r: Review) -> some View {
        let open = r.count("important") + r.stillOpen
        if model.current[r.key]?.state == "MERGED" {
            Image(systemName: "arrow.triangle.merge").foregroundStyle(.secondary).help("머지됨")
        } else if model.current[r.key]?.state == "CLOSED" {
            Image(systemName: "xmark.circle").foregroundStyle(.secondary).help("닫힘")
        } else if model.hasNewCommits(r) {
            Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(Color.pencil).help("리뷰한 뒤 새 커밋이 올라왔습니다")
        } else if r.approved {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.settled).help("승인함")
        } else if open > 0 {
            Text(String(open)).monospacedDigit().foregroundStyle(Color.important).fontWeight(.semibold).help("남은 지적 \(open)개")
        } else {
            Image(systemName: "checkmark").foregroundStyle(Color.settled).help("남은 지적 없음")
        }
    }
}

private struct Row<Trailing: View>: View {
    let title: String, place: String, author: String
    var note: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 9) {
            Avatar(login: author, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if let note { NotePreview(note) }
            }
            Spacer(minLength: 4)
            trailing.font(.callout)
        }
        .padding(.vertical, 3)
    }
}

// MARK: Review requests

struct InboxPage: View {
    private var model = Model.shared
    @AppStorage("repo") private var repo = ""
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Setup()
                composer
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.requests.isEmpty ? (model.refreshedAt != nil ? "기다리는 PR이 없습니다" : model.refreshProblem == nil ? "리뷰 요청을 불러오는 중" : "리뷰 요청") : "\(model.requests.count)개의 PR이 기다리고 있습니다")
                        .font(.title2).fontWeight(.semibold)
                        .contentTransition(.numericText())
                    if let problem = model.refreshProblem {
                        Label(problem, systemImage: "wifi.exclamationmark").foregroundStyle(Color.important).textSelection(.enabled)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(model.requests) { RequestRow(request: $0) }
                    }
                    .padding(.horizontal, -12)
                }
            }
            .page()
        }
        .navigationTitle("리뷰 요청")
        .toolbar {
            Button("새로고침", systemImage: "arrow.clockwise") { Task { await model.refresh() } }.disabled(model.refreshing).help("새로고침 (⌘R)")
        }
        .onAppear { typing = true }
        .onChange(of: model.composing) { typing = true }
        .animation(.smooth, value: model.requests.map(\.id))
    }

    private var composer: some View {
        let parsed = parsePR(text)
        let writable = model.repos.filter(\.writable), others = model.repos.filter { !$0.writable }
        return HStack(spacing: 10) {
            TextField("PR 번호 또는 GitHub 링크", text: $text)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($typing)
                .onSubmit(submit)
            if parsed?.repo == nil {
                Picker("레포", selection: $repo) {
                    if !model.repos.contains(where: { $0.name == repo }) { Text(repo.isEmpty ? String(localized: "레포") : short(repo)).tag(repo) }
                    Section("쓰기 권한 있음") { ForEach(writable, id: \.name) { Text(short($0.name)).tag($0.name) } }
                    Section("읽기 권한만") { ForEach(others, id: \.name) { Text(short($0.name)).tag($0.name) } }
                }
                .labelsHidden()
                .fixedSize()
            } else if let repo = parsed?.repo {
                Text(short(repo)).foregroundStyle(.secondary)
            }
            Button("리뷰 시작", action: submit).buttonStyle(.glassProminent).disabled(parsed == nil || parsed?.repo == nil && repo.isEmpty)
        }
        .controlSize(.large)
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }

    private func submit() {
        guard let (link, pr) = parsePR(text), let target = link ?? (repo.isEmpty ? nil : repo) else { return }
        text = ""
        let known = model.requests.first { $0.id == "\(target)#\(pr)" }
        model.start(repo: target, pr: pr, title: known?.title ?? "", author: known?.author ?? "")
    }
}

/// What a new user still has to do before a first review. Nothing once all is in place.
private struct Setup: View {
    private var model: Model { .shared }
    @AppStorage(Setting.agent) private var agent = Agent.claude
    @State private var checking = false
    @State private var problem: String?
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let gh = model.tools["gh"], ai = model.tools[agent.rawValue]
        let signedIn = ai?.ready == true || !(UserDefaults.standard.string(forKey: Setting.access(agent)) ?? "").isEmpty
        let steps = [
            gh?.version.isEmpty != false ? (String(localized: "GitHub CLI를 설치하세요"), "brew install gh") : nil,
            gh?.ready != true ? (String(localized: "GitHub에 로그인하세요"), "gh auth login") : nil,
            ai?.version.isEmpty != false ? (String(localized: "\(agent.name)를 설치하세요"), agent.install) : nil,
            !signedIn ? (String(localized: "\(agent.name)에 로그인하세요"), agent.signIn) : nil,
        ].compactMap { $0 }
        if !model.tools.isEmpty, !steps.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("리뷰를 시작하기 전에").font(.title2).fontWeight(.semibold)
                Text("터미널에서 차례로 실행하세요.").foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                    ForEach(steps, id: \.1) { what, line in
                        GridRow {
                            Text(what)
                            Text(verbatim: line).monospaced().textSelection(.enabled)
                            Button("복사", systemImage: "doc.on.doc") { copy(line) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("복사")
                            Button("실행") { problem = inTerminal(line) }.help("터미널에서 실행")
                        }
                    }
                }
                HStack {
                    Button("다시 확인") {
                        checking = true
                        Task { await model.check(); model.reload(); checking = false }
                    }
                    .disabled(checking)
                    Button("다른 AI 고르기") { openSettings() }.buttonStyle(.link)
                    if checking { ProgressView().controlSize(.small) }
                }
                if let problem { Text(problem).foregroundStyle(Color.important) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await model.check(); model.reload() } }
        }
    }
}

private struct RequestRow: View {
    let request: Request
    @State private var hovering = false
    @Environment(\.openURL) private var openURL
    private var model: Model { .shared }
    private var url: URL { request.url }

    var body: some View {
        HStack(spacing: 12) {
            Avatar(login: request.author, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(request.title).fontWeight(.medium).lineLimit(1)
                    if request.draft { Text("초안").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 1).background(.quaternary, in: .capsule) }
                }
                HStack(spacing: 12) {
                    Text("\(short(request.repo)) #\(String(request.pr))")
                    Text(request.author)
                    Text(request.created, format: .relative(presentation: .named))
                }
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            if hovering {
                Button("GitHub에서 열기", systemImage: "safari") { openURL(url) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("GitHub에서 열기")
            }
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 6) {
                    Text("+\(request.added)").foregroundStyle(Color.settled)
                    Text("−\(request.removed)").foregroundStyle(Color.important)
                }
                .monospacedDigit()
                Text("강도 \(request.level)").foregroundStyle(.secondary)
            }
            .font(.callout)
            action.frame(width: 66, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.quaternary.opacity(hovering ? 0.55 : 0), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("GitHub에서 열기") { openURL(url) }
            Button("링크 복사") { copy(url.absoluteString) }
        }
    }

    @ViewBuilder private var action: some View {
        if let run = model.pending(request.id) {
            Button(run.startedAt == nil ? "대기 중" : "리뷰 중") { model.selection = request.id }.buttonStyle(.link)
        } else {
            if model.drafts[request.id] != nil { Button("초안") { model.selection = request.id }.buttonStyle(.link) } else { Button("리뷰") { model.start(repo: request.repo, pr: request.pr, title: request.title, author: request.author) } }
        }
    }
}

func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

// MARK: One PR

struct PRPage: View {
    let key: String
    private var model: Model { .shared }
    @State private var chosen: String?
    @State private var confirming = false
    @AppStorage("inspector") private var inspector = true
    @Environment(\.openURL) private var openURL

    init(key: String) { self.key = key }

    var body: some View {
        let runs = model.runs(of: key), review = runs.first { $0.id == chosen } ?? runs.first, pending = model.pending(key)
        Group {
            if let pending, pending.startedAt != nil {
                RunPage(run: pending)
            } else if let pending {
                ContentUnavailableView {
                    Label("차례를 기다리는 중", systemImage: "hourglass")
                } description: {
                    Text("앞선 리뷰가 끝나면 바로 시작합니다.")
                } actions: {
                    Button("줄에서 빼기") { model.cancel(pending) }
                }
            } else if let draft = model.drafts[key], chosen == nil {
                DraftPage(draft: draft)
            } else if let review {
                ReviewPage(review: review, newest: review.id == runs.first?.id)
            } else {
                ContentUnavailableView {
                    Label("게시한 리뷰가 없습니다", systemImage: "tray")
                } description: {
                    Text(model.problems[key] ?? "").textSelection(.enabled)
                } actions: {
                    if let (repo, pr) = split(key) { Button("다시 시도") { model.start(repo: repo, pr: pr) } }
                }
            }
        }
        .animation(.smooth, value: pending?.startedAt)
        .navigationTitle(split(key).map { "\(short($0.0)) #\(String($0.1))" } ?? "")
        .toolbar {
            if let newest = runs.first {
                ToolbarItemGroup {
                    Button("GitHub에서 열기", systemImage: "safari") { openURL(newest.url) }.help("GitHub에서 열기 (⌘O)")
                    Button("다시 리뷰", systemImage: "arrow.clockwise") { model.again(newest) }.disabled(pending != nil).help("바뀐 부분만 다시 리뷰 (⌘↩)")
                }
                if newest.canApprove, !model.hasNewCommits(newest), pending == nil, model.drafts[key] == nil {
                    ToolbarSpacer()
                    ToolbarItem {
                        Button(model.approving == key ? "승인하는 중" : "승인") { confirming = true }
                            .buttonStyle(.glassProminent).tint(Color.settled).disabled(model.approving != nil)
                            .confirmationDialog("\(short(newest.repo)) #\(String(newest.pr))을 승인할까요?", isPresented: $confirming) {
                                Button("승인") { model.approve(newest) }
                            } message: { Text("GitHub에 승인으로 표시됩니다.") }
                    }
                }
                ToolbarSpacer()
                ToolbarItem { Button("정보", systemImage: "sidebar.trailing") { inspector.toggle() }.help("정보 보기 또는 가리기 (⌥⌘I)") }
            }
        }
        .inspector(isPresented: Binding { inspector && !runs.isEmpty } set: { if !runs.isEmpty { inspector = $0 } }) {
            if let review { Info(review: review, draft: chosen == nil ? model.drafts[key] : nil, runs: runs, chosen: $chosen).inspectorColumnWidth(min: 220, ideal: 250, max: 340) }
        }
        .onChange(of: runs.count) { chosen = nil }
    }

    private func split(_ key: String) -> (String, Int)? {
        let parts = key.split(separator: "#")
        return parts.count == 2 ? Int(parts[1]).map { (String(parts[0]), $0) } : nil
    }
}

struct Header<Below: View>: View {
    let title: String, author: String
    @ViewBuilder let below: Below

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Avatar(login: author, size: 44)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.title2).fontWeight(.semibold).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                below
            }
        }
    }
}

// MARK: While Claude reads

struct RunPage: View {
    let run: Run
    private let steps = [String(localized: "코드 받기"), String(localized: "리뷰"), String(localized: "정리"), String(localized: "게시")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Header(title: run.title.isEmpty ? String(localized: "PR을 불러오는 중") : run.title, author: run.author) {
                    Text(run.note.isEmpty ? " " : run.note).foregroundStyle(.secondary)
                }
                progress
                if !run.files.isEmpty { files }
            }
            .page()
        }
        .safeAreaInset(edge: .bottom) { status }
    }

    private var progress: some View {
        HStack(spacing: 10) {
            ForEach(Run.Stage.allCases, id: \.self) { step in
                let done = step.rawValue < run.stage.rawValue, now = step == run.stage
                if step != .fetch {
                    ZStack {
                        Capsule().fill(.quaternary).frame(height: 1.5)
                        if done || now { Underline(color: .pencil, seed: step.rawValue * 5) }
                    }
                    .frame(maxWidth: .infinity)
                }
                HStack(spacing: 6) {
                    Image(systemName: done ? "checkmark" : now ? "pencil.line" : "circle.dotted")
                        .symbolEffect(.pulse, isActive: now)
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(done || now ? AnyShapeStyle(Color.pencil) : AnyShapeStyle(.tertiary))
                        .frame(width: 18)
                    Text(steps[step.rawValue]).fontWeight(now ? .semibold : .regular).foregroundStyle(now || done ? .primary : .tertiary)
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
                .accessibilityValue(done ? "끝남" : now ? "진행 중" : "남음")
            }
        }
        .animation(.smooth, value: run.stage)
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("바뀐 파일 \(run.files.count)개").font(.title3).fontWeight(.semibold)
                Spacer()
                Text("AI가 파일을 살펴볼 때마다 한 획씩 늘어납니다").font(.callout).foregroundStyle(.secondary)
            }
            LazyVStack(spacing: 0) {
                ForEach(run.files, id: \.path) { file in
                    let looks = run.looks[file.path] ?? 0
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.path.split(separator: "/").last ?? "").fontWeight(looks > 0 ? .medium : .regular)
                            Text(file.path.split(separator: "/").dropLast().joined(separator: "/")).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        Tally(count: looks)
                        Text("\(file.lines)줄").monospacedDigit().foregroundStyle(.secondary).frame(width: 62, alignment: .trailing)
                    }
                    .padding(.vertical, 7)
                    Divider()
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: run.lookCount)
    }

    private var status: some View {
        HStack(spacing: 12) {
            if let startedAt = run.startedAt { Text(startedAt, style: .timer).font(.title3).monospacedDigit().fontWeight(.medium) }
            VStack(alignment: .leading, spacing: 1) {
                Text(run.what.isEmpty ? String(localized: "기다리는 중") : run.what).lineLimit(1).truncationMode(.middle)
                if run.lookCount > 0, !run.level.isEmpty { Text("강도 \(run.level), 지금까지 \(run.lookCount)번 살펴봄").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 12)
            if run.stage != .post { Toggle("게시하기 전에 보기", isOn: Binding { run.preview } set: { run.preview = $0 }).toggleStyle(.checkbox).fixedSize() }
            Button(run.stopping ? "멈추는 중" : "멈추기", systemImage: "stop.fill", action: run.stop)
                .disabled(run.stopping || run.stage == .post)
                .help("게시하지 않고 멈춥니다 (⌘.)")
        }
        .floating()
    }
}

// MARK: A finished review

func kind(_ severity: String) -> (name: String, color: Color) {
    switch severity {
    case "important": (String(localized: "중요한 지적"), .important)
    case "pre_existing": (String(localized: "원래 있던 버그"), .existing)
    default: (String(localized: "가벼운 지적"), .secondary)
    }
}

func outcome(_ verdict: String) -> (name: String, symbol: String, color: Color) {
    switch verdict {
    case "fixed": (String(localized: "해결됨"), "checkmark.circle.fill", .settled)
    case "still_open": (String(localized: "남음"), "circle.lefthalf.filled", .important)
    default: (String(localized: "직접 판단 필요"), "person.crop.circle.badge.questionmark", .existing)
    }
}

struct ReviewPage: View {
    let review: Review, newest: Bool
    private var model: Model { .shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Header(title: review.title, author: review.author) {
                    Text(review.verdict).font(.title3).foregroundStyle(.secondary)
                }
                notices
                ForEach(["important", "pre_existing", "nit"], id: \.self) { severity in
                    let list = review.findings.filter { $0.severity == severity }
                    if !list.isEmpty { section(severity, list) }
                }
                if !review.threads.isEmpty { earlier }
                VStack(alignment: .leading, spacing: 10) {
                    Text("이 PR 전체").font(.title2).fontWeight(.semibold)
                    Conversation(subject: subject(), invitation: String(localized: "PR 전체에 대해 물어보기"),
                                 suggestions: [String(localized: "무엇을 바꾸는 PR인가요?"), String(localized: "가장 위험한 부분은 어디인가요?"), String(localized: "작성자에게 무엇을 물어보면 좋을까요?")])
                }
            }
            .page()
        }
    }

    private func subject(_ path: String = "", _ line: Int = 0, _ text: String = "", scenario: String = "", reply: String = "") -> Subject {
        Subject(repo: review.repo, pr: review.pr, sha: review.sha, base: review.base, title: review.title, path: path, line: line, text: text, scenario: scenario, reply: reply)
    }

    @ViewBuilder private var notices: some View {
        if let problem = model.problems[review.key] {
            let stopped = problem == stoppedByUser
            Notice(symbol: stopped ? "stop.circle" : "exclamationmark.triangle.fill", color: stopped ? .secondary : .important, text: problem) {
                Button("닫기") { model.dismissProblem(review.key) }
            }
        }
        if newest, model.hasNewCommits(review) {
            Notice(symbol: "arrow.clockwise.circle.fill", color: .pencil, text: String(localized: "리뷰한 뒤 새 커밋이 올라왔습니다.")) {
                Button("바뀐 부분 리뷰") { model.again(review) }
            }
        }
        if !newest {
            Notice(symbol: "clock.arrow.circlepath", color: .secondary, text: String(localized: "지난 리뷰를 보고 있습니다.")) { EmptyView() }
        }
    }

    private func section(_ severity: String, _ list: [Review.Finding]) -> some View {
        let (name, color) = kind(severity)
        return VStack(alignment: .leading, spacing: 24) {
            SectionTitle(name: name, count: list.count, color: color)
            ForEach(Array(list.enumerated()), id: \.offset) { _, f in
                Item(review: review, path: f.path, line: f.line, text: f.body, scenario: f.failure_scenario, code: f.code ?? [], first: f.first ?? 1, color: color,
                     subject: subject(f.path, f.line, f.body, scenario: f.failure_scenario), suggestions: [String(localized: "왜 문제인가요?"), String(localized: "어떻게 고치면 되나요?"), String(localized: "기본 개념부터 설명해 주세요")]) { EmptyView() }
            }
        }
    }

    private var earlier: some View {
        VStack(alignment: .leading, spacing: 24) {
            SectionTitle(name: String(localized: "이전 지적"), count: review.threads.count, color: .pencil)
            ForEach(Array(review.threads.enumerated()), id: \.offset) { _, t in
                let (name, symbol, color) = outcome(t.verdict)
                Item(review: review, path: t.path, line: t.line, text: t.problem ?? t.reply, scenario: "", code: t.verdict == "fixed" ? [] : t.code ?? [], first: t.first ?? 1, color: color,
                     subject: subject(t.path, t.line, t.problem ?? t.reply, reply: t.reply),
                     suggestions: t.verdict == "fixed" ? [String(localized: "어떻게 고쳤나요?"), String(localized: "이 방법이 가장 나은가요?"), String(localized: "기본 개념부터 설명해 주세요")] : [String(localized: "왜 문제인가요?"), String(localized: "아직 무엇이 빠졌나요?"), String(localized: "기본 개념부터 설명해 주세요")]) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(name, systemImage: symbol).foregroundStyle(color).fontWeight(.semibold)
                        if t.problem != nil, !t.reply.isEmpty { Text(markdown(t.reply)).textSelection(.enabled) }
                    }
                }
            }
        }
    }
}

struct SectionTitle: View {
    let name: String, count: Int, color: Color
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).font(.title2).fontWeight(.semibold)
            Text(String(count)).font(.title2).monospacedDigit().foregroundStyle(color)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

struct Notice<Action: View>: View {
    let symbol: String, color: Color, text: String
    @ViewBuilder let action: Action
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(color.opacity(0.1), in: .rect(cornerRadius: 10))
    }
}

/// One finding: what is wrong, where, and why it matters.
private struct Item<Verdict: View>: View {
    let review: Review, path: String, line: Int, text: String, scenario: String, code: [String], first: Int, color: Color
    let subject: Subject, suggestions: [String]
    @ViewBuilder let verdict: Verdict
    @State private var open = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let (head, rest) = headline(text)
        let url = URL(string: "https://github.com/\(review.repo)/blob/\(review.sha)/\(path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)#L\(line)")
        VStack(alignment: .leading, spacing: 9) {
            Text(markdown(head)).font(.headline).fixedSize(horizontal: false, vertical: true)
            Button { if let url { openURL(url) } } label: {
                Text("\(path):\(String(line))").font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            .buttonStyle(.plain).pointerStyle(.link).help("GitHub에서 이 줄 보기")
            if !code.isEmpty { Excerpt(code: code, first: first, marked: line, color: color == .secondary ? .pencil : color) }
            if !rest.isEmpty { Text(markdown(rest)).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true) }
            verdict
            if !scenario.isEmpty {
                DisclosureGroup("어떤 상황에서 문제가 되나", isExpanded: $open.animation(.smooth(duration: 0.25))) {
                    Text(markdown(scenario)).lineSpacing(2.5).foregroundStyle(.secondary).padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Conversation(subject: subject, invitation: String(localized: "이 지적에 대해 물어보기"), suggestions: suggestions)
        }
        .textSelection(.enabled)
        .contextMenu {
            Button("지적 복사") { copy("\(path):\(line)\n\(text)") }
            Button("파일 경로 복사") { copy(path) }
            if let url { Button("GitHub에서 이 줄 보기") { openURL(url) } }
        }
    }
}

// MARK: Inspector

private struct NotePreview: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        if let text = Model.shared.memos[key], !text.isEmpty { Text(text).font(.caption).italic().foregroundStyle(Color.pencil).lineLimit(1) }
    }
}

private struct NoteField: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        TextField("메모", text: Binding { Model.shared.memos[key, default: ""] } set: { Model.shared.setMemo(key, $0) }, prompt: Text("GitHub에는 올라가지 않습니다"), axis: .vertical)
            .labelsHidden().lineLimit(4...12)
    }
}

private struct Info: View {
    let review: Review, draft: Draft?, runs: [Review]  // draft: when that is what the page shows
    @Binding var chosen: String?
    private var model: Model { .shared }

    var body: some View {
        let now = model.current[review.key], drafted = model.drafts[review.key] != nil
        let assignees = now?.assignees ?? review.assignees
        Form {
            Section("메모") { NoteField(review.key).id(review.key) }
            Section("PR") {
                LabeledContent("상태") { Text(["OPEN": "열림", "MERGED": "머지됨", "CLOSED": "닫힘"][now?.state ?? ""] ?? "확인 중") }
                LabeledContent("작성자") { person(review.author) }
                LabeledContent("담당자") {
                    if assignees.isEmpty { Text("없음") } else { VStack(alignment: .trailing) { ForEach(assignees, id: \.self) { person($0) } } }
                }
            }
            Section("이 리뷰") {
                if let level = draft?.level ?? review.level, !level.isEmpty { LabeledContent("강도", value: level) }
                if let files = draft?.files ?? review.files, let lines = draft?.lines ?? review.lines, files > 0 { LabeledContent("범위", value: String(localized: "\(files)개 파일, \(lines)줄")) }
                if draft == nil, review.level == nil { LabeledContent("범위", value: review.scope ?? "") }
                if let seconds = draft?.seconds ?? review.seconds { LabeledContent("걸린 시간", value: Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds]))) }
                LabeledContent("커밋") { Text((draft?.sha ?? review.sha).prefix(7)).monospaced().textSelection(.enabled) }
            }
            if runs.count > 1 || drafted {
                Section("리뷰 기록") {
                    if drafted { Button("게시를 기다리는 초안", systemImage: "square.and.pencil") { chosen = nil }.buttonStyle(.plain).foregroundStyle(Color.pencil) }
                    ForEach(runs) { run in
                        Button { chosen = run.id } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(run.date, format: .dateTime.month().day().hour().minute())
                                    Text(run.findings.isEmpty ? "이전 지적 확인" : "지적 \(run.findings.count)개").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if draft == nil, run.id == review.id { Image(systemName: "checkmark").foregroundStyle(Color.pencil) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func person(_ login: String) -> some View {
        HStack(spacing: 6) { Avatar(login: login, size: 18); Text(login).lineLimit(1) }
    }
}
