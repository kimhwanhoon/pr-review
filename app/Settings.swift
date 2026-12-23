import AppKit
import Security
import ServiceManagement
import SwiftUI

/// The keys behind the settings window. What is not set has the value of `defaults`.
enum Setting {
    static let appearance = "appearance", notifyDone = "notifyDone", notifyNew = "notifyNew", menuBar = "menuBar"
    static let account = "account", owner = "owner", agent = "agent", comments = "comments", instructions = "instructions", preview = "preview", approve = "approve", atOnce = "atOnce"
    static let medium = "levelMedium", high = "levelHigh", xhigh = "levelXhigh"
    static let cloud = "cloud"  // records in iCloud Drive
    /// Code and name, each in its own language
    static let languages = ["en", "ko", "ja", "fr", "de", "es"].map { ($0, Locale(identifier: $0).localizedString(forLanguageCode: $0)!.capitalized) }
    static func model(_ agent: Agent) -> String { "model-\(agent.rawValue)" }
    static func access(_ agent: Agent) -> String { "access-\(agent.rawValue)" }

    static let defaults: [String: Any] = [
        appearance: "", notifyDone: true, notifyNew: true, menuBar: true, account: "", owner: "", agent: Agent.claude.rawValue,
        comments: "en", instructions: "", preview: false, approve: false, atOnce: 4, medium: 150, high: 500, xhigh: 1500,
        model(.claude): "opus", model(.codex): "gpt-6.2-sol", access(.claude): "", access(.codex): "",
    ]

    static var chosen: Agent { Agent(rawValue: UserDefaults.standard.string(forKey: agent) ?? "") ?? .claude }
    static var language: String { Bundle.main.preferredLocalizations.first ?? "en" }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    /// owner/repo with the releases of this app; empty in a build that has none
    static var updates: String { Bundle.main.infoDictionary?["PRReviewUpdates"] as? String ?? "" }

    /// The environment review.py reads, with the key or token if one is used instead of the program's own login.
    static func environment() -> [String: String] {
        let d = UserDefaults.standard, agent = chosen
        let settings: [String: Any] = [
            "account": d.string(forKey: account) ?? "", "owner": d.string(forKey: owner) ?? "", "agent": agent.rawValue,
            "model": d.string(forKey: model(agent)) ?? "", "language": language, "comments": d.string(forKey: comments) ?? "en",
            "levels": [d.integer(forKey: medium), d.integer(forKey: high), d.integer(forKey: xhigh)], "instructions": d.string(forKey: instructions) ?? "",
            "approve": d.bool(forKey: approve), "updates": updates,
        ]
        var out = ["PR_REVIEW": String(decoding: (try? JSONSerialization.data(withJSONObject: settings)) ?? Data(), as: UTF8.self)]
        if let variable = d.string(forKey: access(agent)), !variable.isEmpty { out[variable] = Keychain.read(variable) ?? "" }
        return out
    }

    @MainActor static func applyAppearance() {
        let name = UserDefaults.standard.string(forKey: appearance) ?? ""
        NSApp.appearance = name.isEmpty ? nil : NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
    }
}

enum Agent: String, CaseIterable, Decodable {
    case claude, codex
    var name: String { self == .claude ? "Claude Code" : "Codex" }
    /// Environment variable -> what goes in it
    var secrets: [(variable: String, name: String)] {
        self == .claude ? [("CLAUDE_CODE_OAUTH_TOKEN", String(localized: "장기 토큰")), ("ANTHROPIC_API_KEY", String(localized: "API 키"))]
            : [("CODEX_API_KEY", String(localized: "API 키"))]
    }
    var install: String { self == .claude ? "curl -fsSL https://claude.ai/install.sh | bash" : "npm install -g @openai/codex" }
    var signIn: String { self == .claude ? "claude auth login" : "codex login" }
}

enum Keychain {
    private static func item(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Bundle.main.bundleIdentifier!, kSecAttrAccount: name]
    }
    static func has(_ name: String) -> Bool { SecItemCopyMatching(item(name) as CFDictionary, nil) == errSecSuccess }
    static func read(_ name: String) -> String? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(item(name).merging([kSecReturnData: true]) { $1 } as CFDictionary, &out) == errSecSuccess else { return nil }
        return (out as? Data).map { String(decoding: $0, as: UTF8.self) }
    }
    /// An empty value removes the item. nil when it worked.
    static func write(_ name: String, _ value: String) -> String? {
        SecItemDelete(item(name) as CFDictionary)
        guard !value.isEmpty else { return nil }
        let status = SecItemAdd(item(name).merging([kSecValueData: Data(value.utf8)]) { $1 } as CFDictionary, nil)
        return status == errSecSuccess ? nil : SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
    }
}

/// What `review.py check` found on this Mac.
struct Tool: Decodable { let version: String, ready: Bool, until: Date?, models: [String]? }

// MARK: The window

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("일반", systemImage: "gearshape") { General() }
            Tab("AI", systemImage: "sparkles") { AI() }
            Tab("리뷰", systemImage: "pencil.line") { Reviewing() }
            Tab("GitHub", systemImage: "person.crop.circle") { GitHub() }
            Tab("데이터", systemImage: "externaldrive") { Records() }
        }
        .frame(width: 560, height: 500)
        .tint(.pencil)
        .task { await Model.shared.check() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await Model.shared.check() } }  // back from signing in
    }
}

private struct General: View {
    @AppStorage(Setting.appearance) private var appearance = ""
    @AppStorage(Setting.notifyDone) private var notifyDone = true
    @AppStorage(Setting.notifyNew) private var notifyNew = true
    @AppStorage(Setting.menuBar) private var menuBar = true
    @State private var language = (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)?["AppleLanguages"] as? [String])?.first ?? ""
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Picker("모양", selection: $appearance) {
                    Text("시스템 설정 따르기").tag("")
                    Text("밝게").tag("light")
                    Text("어둡게").tag("dark")
                }
                .onChange(of: appearance) { Setting.applyAppearance() }
                Picker("언어", selection: $language) {
                    Text("시스템 설정 따르기").tag("")
                    ForEach(Setting.languages, id: \.0) { Text(verbatim: $1).tag($0) }
                }
                .onChange(of: language) {
                    if language.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([language], forKey: "AppleLanguages") }
                }
                if !language.isEmpty, language != Setting.language {
                    LabeledContent("다시 열면 언어가 바뀝니다") { Button("지금 다시 열기", action: relaunch).disabled(!Model.shared.active.isEmpty) }
                }
            } footer: { Text("Claude나 Codex와 나누는 대화, 공부 노트도 이 언어로 씁니다.") }
            Section("알림") {
                Toggle("리뷰가 끝났을 때", isOn: $notifyDone)
                Toggle("새 리뷰 요청이 왔을 때", isOn: $notifyNew)
            }
            Section {
                Toggle("메뉴 막대에 보이기", isOn: $menuBar)
                Toggle("로그인할 때 열기", isOn: $atLogin).onChange(of: atLogin) { _, on in
                    guard on != (SMAppService.mainApp.status == .enabled) else { return }
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; problem = nil } catch {
                        problem = error.localizedDescription
                        atLogin = !on
                    }
                }
                if let problem { Text(problem).foregroundStyle(Color.important) }
            } footer: { Text("메뉴 막대에 있으면 창을 닫아도 리뷰 요청을 계속 확인합니다.") }
            Section { Version() }
        }
        .formStyle(.grouped)
    }
}

private struct Version: View {
    private let model = Model.shared
    @State private var looking = false
    @State private var result: String?

    var body: some View {
        LabeledContent("버전 \(Setting.version)") {
            if looking || model.installing { ProgressView().controlSize(.small) }
            if !model.newVersion.isEmpty {
                Button("\(model.newVersion) 설치하고 다시 열기") { Task { result = await model.installUpdate() } }.disabled(model.installing)
            } else if !Setting.updates.isEmpty {
                Button("업데이트 확인") {
                    looking = true
                    Task {
                        let problem = await model.lookForUpdate()
                        result = problem ?? (model.newVersion.isEmpty ? String(localized: "최신 버전입니다.") : nil)
                        looking = false
                    }
                }
                .disabled(looking)
            }
        }
        if let result { Text(result).foregroundStyle(.secondary).textSelection(.enabled) }
    }
}

private struct AI: View {
    @AppStorage(Setting.agent) private var agent = Agent.claude
    var body: some View {
        Form {
            Section {
                Picker("리뷰와 대화에 쓸 AI", selection: $agent) { ForEach(Agent.allCases, id: \.self) { Text(verbatim: $0.name).tag($0) } }
            } footer: { Text("도구를 바꿔도 지난 대화는 남아 있고, 새 도구가 그 내용을 읽고 이어갑니다.") }
            Access(agent: agent).id(agent)
        }
        .formStyle(.grouped)
    }
}

private struct Access: View {
    let agent: Agent
    private let model = Model.shared
    @AppStorage private var chosen: String
    @AppStorage private var access: String
    @State private var secret = ""
    @State private var stored = false
    @State private var result: String?
    @State private var testing = false

    init(agent: Agent) {
        self.agent = agent
        _chosen = AppStorage(wrappedValue: "", Setting.model(agent))
        _access = AppStorage(wrappedValue: "", Setting.access(agent))
    }

    var body: some View {
        let tool = model.tools[agent.rawValue]
        Section {
            LabeledContent("설치") { Status(tool: tool, ready: tool?.version.isEmpty == false, yes: tool?.version ?? "", no: String(localized: "설치되어 있지 않습니다")) }
            Picker("모델", selection: $chosen) {
                let models = tool?.models ?? []
                ForEach(models.contains(chosen) ? models : [chosen] + models, id: \.self) { Text(verbatim: $0).tag($0) }
            }
        }
        Section {
            Picker("로그인", selection: $access) {
                Text("\(agent.name)에 로그인한 계정").tag("")
                ForEach(agent.secrets, id: \.variable) { Text($0.name).tag($0.variable) }
            }
            .onChange(of: access, initial: true) { stored = !access.isEmpty && Keychain.has(access); secret = ""; result = nil }
            if access.isEmpty {
                LabeledContent("상태") {
                    Status(tool: tool, ready: tool?.ready == true, yes: until(tool), no: String(localized: "로그인되어 있지 않습니다"))
                    if tool?.ready == true { SignOut(program: agent.rawValue, name: agent.name) } else if tool?.version.isEmpty == false {
                        Button("터미널에서 로그인") { result = inTerminal(agent.signIn) }
                    }
                }
            } else {
                HStack {
                    SecureField(agent.secrets.first { $0.variable == access }?.name ?? "", text: $secret, prompt: Text(stored ? "저장되어 있습니다" : "붙여 넣으세요"))
                    Button("저장") {
                        result = Keychain.write(access, secret.trimmingCharacters(in: .whitespacesAndNewlines))
                        stored = Keychain.has(access)
                        secret = ""
                    }
                    .disabled(secret.isEmpty)
                    if stored { Button("삭제", role: .destructive) { result = Keychain.write(access, ""); stored = false } }
                }
            }
            LabeledContent {
                if testing { ProgressView().controlSize(.small) }
                Button("연결 시험") {
                    (testing, result) = (true, nil)
                    Task {
                        let event = await command(["test"])
                        result = event.kind == "done" ? String(localized: "잘 연결됩니다.") : event.text
                        testing = false
                    }
                }
                .disabled(testing || !access.isEmpty && !stored)
            } label: {
                if let result { Text(result).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(4) }
            }
        } footer: {
            if access.isEmpty { EmptyView() } else if access == "CLAUDE_CODE_OAUTH_TOKEN" {
                Text("터미널에서 claude setup-token 을 실행하면 나오는 토큰입니다. 이 Mac의 키체인에만 저장합니다.")
            } else { Text("구독이 아니라 API 사용량으로 요금이 나옵니다. 이 Mac의 키체인에만 저장합니다.") }
        }
    }

    private func until(_ tool: Tool?) -> String {
        guard let date = tool?.until else { return String(localized: "로그인되어 있습니다") }
        return String(localized: "\(date.formatted(date: .abbreviated, time: .omitted))까지 로그인되어 있습니다")
    }
}

private struct Status: View {
    let tool: Tool?, ready: Bool, yes: String, no: String
    var body: some View {
        if tool == nil { ProgressView().controlSize(.small) } else {
            Label(ready ? yes : no, systemImage: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ready ? Color.settled : .important).textSelection(.enabled)
        }
    }
}

private struct Reviewing: View {
    @AppStorage(Setting.comments) private var comments = "en"
    @AppStorage(Setting.instructions) private var instructions = ""
    @AppStorage(Setting.preview) private var preview = false
    @AppStorage(Setting.approve) private var approve = false
    @AppStorage(Setting.atOnce) private var atOnce = 4
    @AppStorage(Setting.medium) private var medium = 150
    @AppStorage(Setting.high) private var high = 500
    @AppStorage(Setting.xhigh) private var xhigh = 1500

    var body: some View {
        Form {
            Section {
                Picker("GitHub에 쓰는 댓글", selection: $comments) {
                    ForEach(Setting.languages, id: \.0) { Text(verbatim: $1).tag($0) }
                }
            }
            Section {
                Toggle("게시하기 전에 보여 주기", isOn: $preview)
                Toggle("지적할 것이 없으면 자동으로 승인", isOn: $approve)
            } footer: { Text("새 지적이 하나도 없고 이전 지적이 모두 해결됐을 때만 승인합니다. 가벼운 지적만 있어도 승인하지 않습니다. 아무도 코드를 보지 않은 채 승인될 수 있으니 주의하세요.") }
            Section {
                Stepper(value: $atOnce, in: 1...10) { LabeledContent("동시에 하는 리뷰", value: String(atOnce)) }.onChange(of: atOnce) { Model.shared.next() }
            } footer: { Text("나머지는 차례를 기다립니다. 동시에 많이 할수록 AI 사용 한도를 빨리 씁니다.") }
            Section {
                step("medium", $medium, 1...max(high - 1, 1))
                step("high", $high, min(medium + 1, xhigh)...max(xhigh - 1, medium + 1))
                step("xhigh", $xhigh, (high + 1)...1_000_000)
            } header: { Text("바뀐 줄 수에 따른 강도") } footer: { Text("medium보다 적게 바뀐 PR은 low로 봅니다. 강도가 높을수록 꼼꼼하고 오래 걸립니다.") }
            Section {
                TextField("늘 살펴볼 것", text: $instructions, prompt: Text("예: 접근성과 번역 누락을 꼭 확인해 주세요"), axis: .vertical).labelsHidden().lineLimit(4...8)
            } header: { Text("늘 살펴볼 것") } footer: { Text("모든 리뷰에 이 지시를 함께 보냅니다.") }
        }
        .formStyle(.grouped)
    }

    private func step(_ level: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        LabeledContent(level) {
            // Kept in order here; a number typed out of range moves to the nearest one that fits.
            TextField(level, value: Binding { value.wrappedValue } set: { value.wrappedValue = min(max($0, range.lowerBound), range.upperBound) }, format: .number)
                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 90)
            Text("줄부터")
        }
    }
}

private struct GitHub: View {
    private let model = Model.shared
    @AppStorage(Setting.account) private var account = ""
    @AppStorage(Setting.owner) private var owner = ""
    @State private var typed = ""
    @State private var problem: String?

    var body: some View {
        let tool = model.tools["gh"]
        Form {
            Section {
                LabeledContent("연결") { Status(tool: tool, ready: tool?.ready == true, yes: "gh \(tool?.version ?? "")", no: String(localized: "로그인되어 있지 않습니다")) }
                Picker("계정", selection: $account) {
                    if account.isEmpty { Text("고르지 않음").tag("") }
                    ForEach(model.accounts.contains(account) || account.isEmpty ? model.accounts : [account] + model.accounts, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                LabeledContent {
                    Button(model.accounts.isEmpty ? "터미널에서 로그인" : "다른 계정 추가") { problem = inTerminal("gh auth login") }.disabled(tool?.version.isEmpty != false)
                    if model.accounts.contains(account) { SignOut(program: "gh", name: "GitHub", account: account) }
                } label: { if let problem { Text(problem).foregroundStyle(Color.important) } }
            } footer: { Text("이 계정으로 리뷰를 게시하고 승인합니다. 터미널에서 gh 계정을 바꿔도 여기는 그대로입니다.") }
            Section {
                TextField("조직 또는 사용자", text: $typed, prompt: Text("모두")).onSubmit(save).onAppear { typed = owner }.onDisappear(perform: save)
            } footer: { Text("비워 두면 내가 볼 수 있는 모든 레포와 리뷰 요청을 가져옵니다. 이름을 적으면 그 조직이나 사용자의 것만 가져옵니다.") }
        }
        .formStyle(.grouped)
        .onChange(of: account) { model.reload() }
    }

    private func save() {
        let new = typed.trimmingCharacters(in: .whitespaces)
        guard new != owner, new.wholeMatch(of: #/[A-Za-z0-9-]*/#) != nil else { typed = owner; return }
        owner = new
        model.reload()
    }
}

/// Signs the program itself out, which its other users on this Mac notice too, so it asks first.
private struct SignOut: View {
    let program: String, name: String
    var account = ""
    private var model: Model { .shared }
    @State private var asking = false
    @State private var problem: String?

    var body: some View {
        let next = model.accounts.first { $0 != account }
        Button("로그아웃") { asking = true }
            .disabled(!model.active.isEmpty || !model.posting.isEmpty)
            .confirmationDialog("\(account.isEmpty ? name : "\(name) (\(account))")에서 로그아웃할까요?", isPresented: $asking) {
                Button("로그아웃", role: .destructive) { Task { problem = await model.signOut(program, account) } }
            } message: {
                let others = String(localized: "이 Mac의 터미널과 다른 앱에서도 함께 로그아웃됩니다. 거기서 하던 작업이 끊길 수 있습니다.")
                Text(program == "gh" && next != nil ? others + "\n" + String(localized: "다음부터 \(next!) 이름으로 게시합니다.") : others)
            }
            .alert("로그아웃하지 못했습니다", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {} message: { Text(problem ?? "") }
    }
}

private struct Records: View {
    private var store: Store { .shared }
    private let cloud = UserDefaults.standard.bool(forKey: Setting.cloud)
    @State private var moving = false
    @State private var problem: String?
    @State private var exported: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("리뷰 기록", value: String(Model.shared.reviews.count))
                LabeledContent("공부 노트", value: String(Study.shared.notes.count))
                LabeledContent("기록을 두는 곳") {
                    if cloud { Text(verbatim: "iCloud Drive") } else { Text("이 Mac") }
                    if cloud || Store.hasCloud {
                        Button(cloud ? "이 Mac으로 옮기기" : "iCloud Drive로 옮기기") { moving = true }.disabled(!Model.shared.active.isEmpty || !Model.shared.posting.isEmpty)
                    }
                }
                .confirmationDialog(cloud ? "이 Mac으로 옮길까요?" : "iCloud Drive로 옮길까요?", isPresented: $moving) {
                    Button("옮기고 다시 열기") {
                        problem = store.move(toCloud: !cloud)
                        if problem == nil { relaunch() }
                    }
                } message: {
                    Text(cloud ? "iCloud Drive에 있는 기록은 그대로 두고 이 Mac으로 복사합니다."
                        : "기록에는 리뷰한 코드의 일부가 들어 있습니다. 회사 코드라면 개인 iCloud에 두어도 되는지 먼저 확인하세요. 이 Mac에 있던 기록은 휴지통으로 옮깁니다.")
                }
                LabeledContent("폴더") { Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([Store.folder]) } }
                if let problem = problem ?? store.problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.important) }
            } footer: {
                Text(cloud ? "같은 Apple 계정의 다른 Mac에서도 iCloud Drive를 고르면 함께 볼 수 있습니다. 다른 Mac에서 바뀐 것은 앱을 다시 열 때 보입니다. 설정과 키는 옮기지 않습니다."
                    : Store.hasCloud ? "모두 이 Mac에만 있습니다." : "모두 이 Mac에만 있습니다. iCloud에 두려면 시스템 설정에서 iCloud Drive를 켜세요.")
            }
            Section {
                LabeledContent("노트를 Markdown 파일로 내보내기") { Button("내보내기", action: export).disabled(Study.shared.notes.isEmpty) }
                if let exported { Text(exported).foregroundStyle(.secondary) }
            } footer: { Text("노트마다 파일 하나씩, 고른 폴더에 저장합니다. Obsidian이나 Notion으로 가져갈 수 있습니다.") }
        }
        .formStyle(.grouped)
    }

    private func export() {
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories, panel.canCreateDirectories) = (false, true, true)
        panel.prompt = String(localized: "여기에 저장")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            for note in Study.shared.notes { try Data(note.markdown.utf8).write(to: folder.appending(path: note.fileName), options: .atomic) }
            exported = String(localized: "노트 \(Study.shared.notes.count)개를 내보냈습니다.")
        } catch { exported = error.localizedDescription }
    }
}
