import AppKit
import Observation
import UserNotifications

// MARK: What review.py prints

struct Review: Codable, Identifiable {
    struct Finding: Codable { let path: String, line: Int, severity: String, body: String, failure_scenario: String, first: Int?, code: [String]? }
    struct Earlier: Codable { let path: String, line: Int, verdict: String, reply: String, problem: String?, first: Int?, code: [String]? }
    let id: String, repo: String, pr: Int, title: String, author: String, assignees: [String], at: Int
    let url: URL, sha: String
    var canApprove: Bool, approved: Bool
    let findings: [Finding], threads: [Earlier]
    let level: String?, files: Int?, lines: Int?, seconds: Int?, base: String?, scope: String?  // missing in some older records
    let usage: Usage?

    var key: String { "\(repo)#\(pr)" }
    var date: Date { Date(timeIntervalSince1970: Double(at)) }
    func count(_ severity: String) -> Int { findings.filter { $0.severity == severity }.count }
    var stillOpen: Int { threads.filter { $0.verdict != "fixed" }.count }

    /// The outcome in one sentence.
    var verdict: String {
        if approved { return String(localized: "승인했습니다.") }
        let important = count("important"), other = findings.count - important
        var parts: [String] = []
        if important > 0 { parts.append(String(localized: "중요한 지적이 \(important)개 있습니다.")) }
        if other > 0 { parts.append(important > 0 ? String(localized: "가벼운 지적은 \(other)개입니다.") : String(localized: "가벼운 지적만 \(other)개 있습니다.")) }
        if stillOpen > 0 { parts.append(String(localized: "이전 지적 \(stillOpen)개가 아직 남아 있습니다.")) }
        if parts.isEmpty { parts.append(threads.isEmpty ? String(localized: "지적할 것이 없습니다.") : String(localized: "이전 지적이 모두 해결됐습니다.")) }
        return parts.joined(separator: " ")
    }
}

struct Repo: Codable { let name: String, writable: Bool }  // owner/repo

/// Without the owner if only one is listed.
func short(_ repo: String) -> String {
    (UserDefaults.standard.string(forKey: Setting.owner) ?? "").isEmpty ? repo : String(repo.split(separator: "/").last ?? "")
}

/// An open PR that waits for my review.
struct Request: Decodable, Identifiable {
    let repo: String, pr: Int, title: String, author: String, draft: Bool, added: Int, removed: Int, created: Date, level: String
    var id: String { "\(repo)#\(pr)" }
    var url: URL { URL(string: "https://github.com/\(repo)/pull/\(pr)")! }
}

struct Current: Decodable { let state: String, sha: String, assignees: [String] }

/// The user's own words about a PR.
struct Memo: Codable { let key: String, text: String }

struct Event: Decodable {
    struct File: Decodable { let path: String, lines: Int }
    let kind: String
    var name, title, author, level, what, text, session: String?
    var fresh: Bool?
    var lesson: Lesson?
    var note: String?
    var files: [File]?, paths: [String]?
    var draft: Draft?, limits: [Limit]?, version: String?
    var review: Review?, tools: [String: Tool]?, accounts: [String]?
    var repos: [Repo]?, requests: [Request]?, current: [String: Current]?

    init?(_ line: some StringProtocol) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let event = try? decoder.decode(Event.self, from: Data(line.utf8)) else { return nil }
        self = event
    }
}

// MARK: Running it

let stoppedByUser = String(localized: "멈췄습니다. GitHub에 게시한 것은 없습니다.")

private func engine(_ arguments: [String], input: Data? = nil) -> (Process, FileHandle) {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-B", Bundle.main.path(forResource: "review", ofType: "py")!] + arguments
    process.environment = ProcessInfo.processInfo.environment.merging(["PYTHONIOENCODING": "utf-8"]) { $1 }.merging(Setting.environment()) { $1 }
    if let input {
        let stdin = Pipe()
        process.standardInput = stdin
        Task.detached { // it can be larger than a pipe holds
            try? stdin.fileHandleForWriting.write(contentsOf: input)
            try? stdin.fileHandleForWriting.close()
        }
    } else { process.standardInput = FileHandle.nullDevice }
    process.standardOutput = pipe
    process.standardError = pipe
    return (process, pipe.fileHandleForReading)
}

/// Runs a long command and hands over its events as they come. nil when it finished, else why it did not.
@MainActor func follow(_ arguments: [String], input: Data? = nil, started: (Process) -> Void, each: (Event) -> Void) async -> String? {
    let (process, output) = engine(arguments, input: input)
    do { try process.run() } catch { return error.localizedDescription }
    started(process)
    var problem: String?, noise = "", done = false
    do {
        for try await line in output.bytes.lines {
            guard let event = Event(line) else { noise += line + "\n"; continue }
            switch event.kind {
            case "error": problem = event.text
            case "done": done = true
            default: each(event)
            }
        }
    } catch { problem = error.localizedDescription }
    process.waitUntilExit()
    if process.terminationReason == .uncaughtSignal { return stoppedByUser }
    return done ? nil : problem ?? String(localized: "예상하지 못한 오류로 끝났습니다. \(String(noise.suffix(600)))")
}

/// A short command: its last event, or an error event with whatever it printed.
func command(_ arguments: [String], input: Data? = nil) async -> Event {
    await Task.detached {
        let (process, output) = engine(arguments, input: input)
        do { try process.run() } catch { return Event.error(error.localizedDescription) }
        let text = String(decoding: output.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: "\n").last.flatMap { Event($0) } ?? .error(String(text.suffix(600)))
    }.value
}

extension Event {
    static func error(_ text: String) -> Event {
        let json = try! JSONEncoder().encode(["kind": "error", "text": text])
        return Event(String(decoding: json, as: UTF8.self))!
    }
}

@MainActor @Observable final class Run: Identifiable {
    enum Stage: Int, CaseIterable { case fetch, review, digest, post }
    let repo: String, pr: Int
    var title: String
    var author: String
    var startedAt: Date?
    var stage = Stage.fetch
    var note = ""
    var level = ""
    var files: [Event.File] = []
    var looks: [String: Int] = [:]
    var lookCount = 0
    var what = ""
    var stopping = false
    var preview = UserDefaults.standard.bool(forKey: Setting.preview)  // show the review before it is posted
    fileprivate var process: Process?
    nonisolated var id: String { "\(repo)#\(pr)" }

    init(repo: String, pr: Int, title: String, author: String) {
        (self.repo, self.pr, self.title, self.author) = (repo, pr, title, author)
    }

    func stop() {
        guard stage != .post, !stopping else { return }
        stopping = true
        process?.terminate()
    }

    fileprivate func go(_ save: (Draft) -> Void) async -> String? {
        await follow(["run", repo, String(pr)], started: { process = $0; startedAt = .now }) { event in
            switch event.kind {
            case "pr": title = event.title ?? title; author = event.author ?? author
            case "stage":
                stage = ["review": .review, "digest": .digest][event.name ?? ""] ?? .fetch
                note = event.note ?? ""
                what = ""
            case "draft": if let draft = event.draft { save(draft) }
            case "files": files = event.files ?? []; level = event.level ?? ""
            case "look":
                lookCount += 1
                for path in event.paths ?? [] { looks[path, default: 0] += 1 }
                if let new = event.what, !new.isEmpty { what = new }
            default: break
            }
        }
    }
}

@MainActor @Observable final class Model: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Model()

    var selection: String? = ""  // "owner/repo#12", "study", "stats", or "" for the review requests
    private(set) var reviews: [Review] = []  // newest first
    private(set) var drafts: [String: Draft] = [:]  // by PR
    private(set) var posting: Set<String> = []
    private(set) var limits: [Limit]?
    private(set) var newVersion = ""  // that can be installed
    private(set) var installing = false
    private(set) var memos: [String: String] = [:]
    private(set) var tools: [String: Tool] = [:]
    private(set) var accounts: [String] = []
    private(set) var requests: [Request] = []
    private(set) var current: [String: Current] = [:]
    private(set) var repos: [Repo] = (UserDefaults.standard.data(forKey: "repos")).flatMap { try? JSONDecoder().decode([Repo].self, from: $0) } ?? []
    private(set) var refreshing = false
    @ObservationIgnored private var stale = false  // asked for while refreshing
    private(set) var refreshedAt: Date?
    private(set) var refreshProblem: String?
    private(set) var active: [Run] = []
    private(set) var queue: [Run] = []
    private(set) var problems: [String: String] = [:]  // why the last attempt on a PR ended early
    private(set) var approving: String?
    var quitting = false  // once what is being posted is through
    var searching = false  // ⌘K
    @ObservationIgnored var openWindow: () -> Void = {}
    var note: UUID?  // the one open in the study notes
    /// Raised to put the cursor in the PR field
    var composing = 0

    /// The newest review of every PR
    var latest: [Review] { reviews.reduce(into: []) { list, r in if !list.contains(where: { $0.key == r.key }) { list.append(r) } } }
    func runs(of key: String) -> [Review] { reviews.filter { $0.key == key } }
    func pending(_ key: String) -> Run? { (active + queue).first { $0.id == key } }
    func hasNewCommits(_ review: Review) -> Bool { current[review.key].map { $0.state == "OPEN" && $0.sha != review.sha } ?? false }

    func start(repo: String, pr: Int, title: String = "", author: String = "") {
        let new = Run(repo: repo, pr: pr, title: title, author: author)
        if active.isEmpty { selection = new.id }  // later ones start without pulling the page away
        guard pending(new.id) == nil else { return }
        problems[new.id] = nil
        queue.append(new)
        next()
    }

    func again(_ review: Review) { start(repo: review.repo, pr: review.pr, title: review.title, author: review.author) }

    func cancel(_ waiting: Run) {
        queue.removeAll { $0.id == waiting.id }
        if selection == waiting.id, runs(of: waiting.id).isEmpty { selection = "" }
    }

    func next() {
        while active.count < UserDefaults.standard.integer(forKey: Setting.atOnce), !queue.isEmpty, !quitting { begin(queue.removeFirst()) }
    }

    private func begin(_ run: Run) {
        active.append(run)
        Task {
            var draft: Draft?
            var problem = await run.go { draft = $0 }
            if run.stopping { problem = stoppedByUser } else if problem == nil, let draft {
                if run.preview, !draft.approves { keep(draft) } else {
                    (run.stage, run.note, run.what) = (.post, String(localized: "여기서부터는 멈출 수 없습니다."), "")
                    problem = await send(draft)
                }
            }
            problems[run.id] = problem
            active.removeAll { $0.id == run.id }
            if quitting { return quitIfDone() }
            if !run.stopping { notify(run, problem) }
            next()
            await refresh()
        }
    }

    // MARK: Drafts

    func keep(_ draft: Draft) {
        drafts[draft.key] = draft
        Store.shared.save(draft, .drafts, id: draft.key)
    }

    func discard(_ draft: Draft) {
        drafts[draft.key] = nil
        Store.shared.remove(.drafts, id: draft.key)
        if selection == draft.key, runs(of: draft.key).isEmpty { selection = "" }
    }

    func post(_ draft: Draft) {
        guard posting.isEmpty || !posting.contains(draft.key) else { return }
        problems[draft.key] = nil
        Task {
            problems[draft.key] = await send(draft)
            if quitting { return quitIfDone() }
            await refresh()
        }
    }

    /// Posts it. What could not be posted stays as a draft, so nothing the AI wrote or the user changed gets lost.
    private func send(_ draft: Draft) async -> String? {
        posting.insert(draft.key)
        defer { posting.remove(draft.key) }
        var posted = false
        let problem = await follow(["post"], input: try? JSONEncoder().encode(draft), started: { _ in }) { event in
            guard let review = event.review else { return }
            keep(review)
            posted = true
        }
        if !posted {
            var kept = draft
            kept.failed = problem
            keep(kept)
        } else {
            for f in draft.kept { if let before = f.before { Study.shared.reworded(Subject(repo: draft.repo, pr: draft.pr, sha: draft.sha, base: draft.base, title: draft.title, path: f.path, line: f.line, text: before), f.body) } }
            if drafts.removeValue(forKey: draft.key) != nil { Store.shared.remove(.drafts, id: draft.key) }
        }
        return problem
    }

    func quitIfDone() {
        guard active.isEmpty, posting.isEmpty else { return }
        Study.shared.stopAll()
        Store.shared.flush()
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    func approve(_ review: Review) {
        approving = review.key
        Task {
            let event = await command(["approve", review.repo, String(review.pr), review.sha])
            problems[review.key] = event.kind == "done" ? nil : event.text
            if event.kind == "done" {
                for var same in runs(of: review.key) where same.sha == review.sha {
                    (same.approved, same.canApprove) = (true, false)
                    keep(same)
                }
            }
            approving = nil
            await refresh()
        }
    }

    private func keep(_ review: Review) {
        if let i = reviews.firstIndex(where: { $0.id == review.id }) { reviews[i] = review } else { reviews.insert(review, at: 0) }
        Store.shared.save(review, .reviews, id: review.id)
    }

    func setMemo(_ key: String, _ text: String) {
        guard text != memos[key, default: ""] else { return }
        memos[key] = text
        if text.isEmpty { Store.shared.remove(.memos, id: key) } else { Store.shared.save(Memo(key: key, text: text), .memos, id: key) }
    }

    /// Loads what is kept, then looks at GitHub every five minutes for as long as the app runs.
    func live() async {
        reviews = await Store.shared.load(.reviews).sorted { (a: Review, b: Review) in a.at > b.at }
        drafts = Dictionary(await Store.shared.load(.drafts).map { (d: Draft) in (d.key, d) }) { $1 }
        memos = Dictionary(await Store.shared.load(.memos).map { (m: Memo) in (m.key, m.text) }) { $1 }
        await Study.shared.load()
        await check()
        Task { await loadRepos() }
        var lookedForUpdate = Date.distantPast
        while !Task.isCancelled {
            await refresh()
            if lookedForUpdate.timeIntervalSinceNow < -86400 { lookedForUpdate = .now; _ = await lookForUpdate() }
            try? await Task.sleep(for: .seconds(300))
        }
    }

    func check() async {
        let event = await command(["check"])
        guard let tools = event.tools, let accounts = event.accounts else { return }
        (self.tools, self.accounts) = (tools, accounts)
        // Settled once, so that a later `gh auth switch` does not make reviews come from someone else.
        if (UserDefaults.standard.string(forKey: Setting.account) ?? "").isEmpty, let active = accounts.first { UserDefaults.standard.set(active, forKey: Setting.account) }
    }

    /// nil when it worked. Reviews go on under the next account, which the user was told before.
    func signOut(_ program: String, _ account: String) async -> String? {
        let event = await command(["logout", program] + (account.isEmpty ? [] : [account]))
        guard event.kind == "done" else { return event.text }
        if program == "gh" { UserDefaults.standard.set(accounts.first { $0 != account } ?? "", forKey: Setting.account) }
        await check()
        return nil
    }

    func loadLimits() async { limits = await command(["limits"]).limits ?? limits ?? [] }

    /// nil when it could be found out, else why not
    func lookForUpdate() async -> String? {
        guard !Setting.updates.isEmpty else { return nil }
        let event = await command(["update", Setting.version])
        if let version = event.version { newVersion = version }
        return event.kind == "error" ? event.text : nil
    }

    /// Only returns when it failed: the new version takes over.
    func installUpdate() async -> String? {
        guard active.isEmpty, posting.isEmpty, !installing else { return String(localized: "리뷰가 끝난 다음에 설치할 수 있습니다.") }
        installing = true
        defer { installing = false }
        let event = await command(["install", newVersion, Bundle.main.bundlePath])
        guard event.kind == "done" else { return event.text }
        relaunch()
        return nil
    }

    func reload() {
        (repos, requests, refreshedAt) = ([], [], nil)
        Task { await loadRepos() }
        Task { await refresh() }
    }

    func openNote(_ id: UUID) {
        note = id
        selection = "study"
    }

    func dismissProblem(_ key: String) { problems[key] = nil }

    func refresh() async {
        guard !refreshing else { stale = true; return }
        refreshing = true
        defer {
            refreshing = false
            if stale { stale = false; Task { await refresh() } }
        }
        let known = Set(requests.map(\.id)), first = refreshedAt == nil
        var seen: [String] = []
        for key in drafts.keys.sorted() + reviews.map(\.key) where !seen.contains(key) { seen.append(key) }
        let event = await command(["inbox"], input: try? JSONEncoder().encode(seen))
        guard let requests = event.requests, let current = event.current else { refreshProblem = event.text ?? String(localized: "응답을 읽지 못했습니다."); return }
        self.requests = requests
        self.current = current
        refreshProblem = nil
        refreshedAt = .now
        if !first { for new in requests where !known.contains(new.id) { notify(new) } }
        NSApp.dockTile.badgeLabel = requests.isEmpty ? nil : String(requests.count)
    }

    func loadRepos() async {
        guard let repos = await command(["repos"]).repos else { return }  // keep the last known list
        self.repos = repos
        UserDefaults.standard.set(try? JSONEncoder().encode(repos), forKey: "repos")
        if !repos.contains(where: { $0.name == UserDefaults.standard.string(forKey: "repo") }) {
            UserDefaults.standard.set((repos.first(where: \.writable) ?? repos.first)?.name, forKey: "repo")
        }
    }

    // MARK: Notifications

    private func notify(_ run: Run, _ problem: String?) {
        guard UserDefaults.standard.bool(forKey: Setting.notifyDone) else { return }
        let waits = problem == nil && drafts[run.id] != nil
        tell(run.id, waits ? String(localized: "게시하기 전에 봐 주세요") : problem == nil ? String(localized: "리뷰를 게시했습니다") : String(localized: "리뷰를 끝내지 못했습니다"),
             "\(short(run.repo)) #\(run.pr) \(run.title)", problem ?? (waits ? String(localized: "지적 \(drafts[run.id]!.findings.count)개") : runs(of: run.id).first?.verdict ?? ""), opens: run.id)
    }

    private func notify(_ request: Request) {
        guard UserDefaults.standard.bool(forKey: Setting.notifyNew) else { return }
        tell("new " + request.id, String(localized: "\(request.author)님이 리뷰를 요청했습니다"), "\(short(request.repo)) #\(request.pr)", request.title, opens: "")
    }

    private func tell(_ id: String, _ title: String, _ subtitle: String, _ body: String, opens key: String) {
        guard !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.subtitle, content.body, content.sound, content.userInfo) = (title, subtitle, body, .default, ["key": key])
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let key = response.notification.request.content.userInfo["key"] as? String
        await MainActor.run {
            selection = key
            openWindow()
        }
    }
}

/// "7629", "#7629", "owner/repo#7629" or a pasted GitHub link.
func parsePR(_ text: String) -> (repo: String?, pr: Int)? {
    if let m = text.firstMatch(of: #/github\.com/([\w.-]+/[\w.-]+)/pull/(\d+)/#), let pr = Int(m.2) { return (String(m.1), pr) }
    if let m = text.wholeMatch(of: #/\s*([\w.-]+/[\w.-]+)#(\d+)\s*/#), let pr = Int(m.2) { return (String(m.1), pr) }
    guard let pr = Int(text.trimmingCharacters(in: CharacterSet(charactersIn: "# \n"))), pr > 0 else { return nil }
    return (nil, pr)
}

/// Runs a command in a new Terminal window: signing in and installing ask questions there. nil when it was opened.
@MainActor func inTerminal(_ line: String) -> String? {
    let script = FileManager.default.temporaryDirectory.appending(path: "PR Review.command")
    do {
        try Data("#!/bin/zsh -il\nexport PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\"\n\(line)\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    } catch { return error.localizedDescription }
    return NSWorkspace.shared.open(script) ? nil : String(localized: "터미널을 열지 못했습니다.")
}

@MainActor func relaunch() {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in Task { @MainActor in NSApp.terminate(nil) } }
}
