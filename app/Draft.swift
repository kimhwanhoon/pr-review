import SwiftUI

/// A review that is written but not posted. review.py makes it and takes it back, so the names are its names.
struct Draft: Codable, Identifiable {
    struct Finding: Codable {
        let path: String, line: Int, spot: Int?, severity: String, first: Int?, code: [String]?
        var body: String, failure_scenario: String
        var before: String?  // the body as the AI wrote it, once it was changed
        var off: Bool?
    }
    struct Earlier: Codable {
        let id: String, path: String, line: Int, verdict: String, problem: String?, first: Int?, code: [String]?
        let said: Bool?  // an earlier review answered the same, so it starts out ticked off
        var reply: String
        var off: Bool?
    }
    let id: String, repo: String, pr: Int, title: String, author: String, mine: Bool, assignees: [String], at: Int, url: URL, sha: String
    let base: String?, level: String?, files: Int?, lines: Int?, seconds: Int?, usage: Usage?, header: String
    var failed: String?  // why it could not be posted
    var summary: String, findings: [Finding], threads: [Earlier]

    var key: String { "\(repo)#\(pr)" }
    var kept: [Finding] { findings.filter { $0.off != true } }
    /// Posting it also approves the PR; review.py decides the same way.
    var approves: Bool { UserDefaults.standard.bool(forKey: Setting.approve) && !mine && kept.isEmpty && threads.allSatisfy { $0.verdict == "fixed" && $0.off != true } }
}

struct DraftPage: View {
    let draft: Draft
    private var model: Model { .shared }
    @State private var discarding = false

    var body: some View {
        let posting = model.posting.contains(draft.key)
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Header(title: draft.title, author: draft.author) {
                    Text(draft.failed == nil ? "아직 게시하지 않았습니다. 뺄 것은 빼고, 고칠 것은 고친 다음 게시하세요." : "GitHub에 게시하지 못해 초안으로 남겨 두었습니다. ‘게시’를 누르면 다시 시도합니다.").font(.title3).foregroundStyle(.secondary)
                }
                notices
                if !draft.header.isEmpty { summary }
                ForEach(["important", "pre_existing", "nit"], id: \.self) { severity in
                    let list = draft.findings.indices.filter { draft.findings[$0].severity == severity }
                    if !list.isEmpty { section(severity, list) }
                }
                if !draft.threads.isEmpty { earlier }
            }
            .disabled(posting)
            .page()
        }
        .safeAreaInset(edge: .bottom) { bar(posting) }
    }

    /// Every change is kept at once, so an open draft survives quitting.
    private func edit<T>(_ path: WritableKeyPath<Draft, T>) -> Binding<T> {
        Binding { model.drafts[draft.key]?[keyPath: path] ?? draft[keyPath: path] } set: { value in
            guard var new = model.drafts[draft.key] else { return }
            new[keyPath: path] = value
            model.keep(new)
        }
    }

    @ViewBuilder private var notices: some View {
        if let problem = draft.failed {
            Notice(symbol: "exclamationmark.triangle.fill", color: .important, text: problem) { EmptyView() }
        } else if let problem = model.problems[draft.key] {
            Notice(symbol: "exclamationmark.triangle.fill", color: .important, text: problem) { Button("닫기") { model.dismissProblem(draft.key) } }
        }
        if let now = model.current[draft.key], now.state != "OPEN" {
            Notice(symbol: "xmark.circle", color: .important, text: String(localized: "이 PR은 더 이상 열려 있지 않아 게시할 수 없습니다.")) { EmptyView() }
        } else if let now = model.current[draft.key], now.sha != draft.sha {
            Notice(symbol: "arrow.clockwise.circle.fill", color: .pencil, text: String(localized: "이 초안을 쓴 뒤 새 커밋이 올라왔습니다.")) {
                Button("처음부터 다시 리뷰") { model.start(repo: draft.repo, pr: draft.pr, title: draft.title, author: draft.author) }
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("요약").font(.title2).fontWeight(.semibold)
            if draft.kept.isEmpty {
                Text("지적이 없으면 요약 대신 ‘새 지적이 없습니다’라고 게시합니다.").foregroundStyle(.secondary)
            } else { Words("요약", edit(\.summary)) }
        }
    }

    private func section(_ severity: String, _ list: [Int]) -> some View {
        let (name, color) = kind(severity)
        return VStack(alignment: .leading, spacing: 24) {
            SectionTitle(name: name, count: list.filter { draft.findings[$0].off != true }.count, color: color)
            ForEach(list, id: \.self) { i in
                let f = draft.findings[i], said = f.before ?? f.body
                Piece(on: on(\.findings[i].off), path: f.path, line: f.line, code: f.code ?? [], first: f.first ?? 1, color: color) {
                    Words("지적", Binding { f.body } set: { text in
                        var new = f
                        (new.body, new.before) = (text, text == said ? nil : said)
                        edit(\.findings[i]).wrappedValue = new
                    })
                    if !f.failure_scenario.isEmpty || f.before != nil {
                        if severity != "nit", f.spot != nil {
                            Text("어떤 상황에서 문제가 되나").font(.callout).foregroundStyle(.secondary)
                            Words("어떤 상황에서 문제가 되나", edit(\.findings[i].failure_scenario))
                        }
                    }
                    if f.before != nil { Button("AI가 쓴 말로 되돌리기") { var new = f; (new.body, new.before) = (said, nil); edit(\.findings[i]).wrappedValue = new }.buttonStyle(.link) }
                } after: {
                    Conversation(subject: Subject(repo: draft.repo, pr: draft.pr, sha: draft.sha, base: draft.base, title: draft.title, path: f.path, line: f.line, text: said, scenario: f.failure_scenario),
                                 invitation: String(localized: "이 지적에 대해 물어보기"),
                                 suggestions: [String(localized: "이 지적이 정말 맞나요?"), String(localized: "왜 문제인가요?"), String(localized: "어떻게 고치면 되나요?")])
                }
            }
        }
    }

    private var earlier: some View {
        VStack(alignment: .leading, spacing: 24) {
            SectionTitle(name: String(localized: "이전 지적에 달 답글"), count: draft.threads.filter { $0.off != true }.count, color: .pencil)
            ForEach(draft.threads.indices, id: \.self) { i in
                let t = draft.threads[i], (name, symbol, color) = outcome(t.verdict)
                Piece(on: on(\.threads[i].off), path: t.path, line: t.line, code: t.verdict == "fixed" ? [] : t.code ?? [], first: t.first ?? 1, color: color,
                      why: t.said == true ? String(localized: "지난 리뷰에서 이미 '남음'으로 답했습니다") : nil) {
                    if let problem = t.problem { Text(markdown(problem)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    Label(t.verdict == "fixed" ? String(localized: "해결됨으로 닫습니다") : name, systemImage: symbol).foregroundStyle(color).fontWeight(.semibold)
                    if t.verdict != "disputed" { Words("답글", edit(\.threads[i].reply)) }
                } after: { EmptyView() }
            }
        }
    }

    private func on(_ off: WritableKeyPath<Draft, Bool?>) -> Binding<Bool> {
        Binding { edit(off).wrappedValue != true } set: { edit(off).wrappedValue = $0 ? nil : true }
    }

    private func bar(_ posting: Bool) -> some View {
        let lines = draft.kept.filter { $0.severity != "nit" && $0.spot != nil }.count, inBody = draft.kept.count - lines
        let replies = draft.threads.filter { $0.off != true && $0.verdict != "disputed" }.count
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(posting ? "게시하는 중" : "줄 댓글 \(lines)개, 본문 지적 \(inBody)개, 답글 \(replies)개")
                Text("\(UserDefaults.standard.string(forKey: Setting.account) ?? "") 이름으로 게시됩니다").font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            if posting { ProgressView().controlSize(.small) }
            Button("버리기") { discarding = true }
                .confirmationDialog("이 초안을 버릴까요?", isPresented: $discarding) { Button("버리기", role: .destructive) { model.discard(draft) } } message: { Text("GitHub에는 아무것도 게시하지 않습니다.") }
            Button(draft.approves ? "게시하고 승인" : "게시") { model.post(draft) }
                .buttonStyle(.glassProminent).tint(draft.approves ? Color.settled : .pencil)
                .disabled(model.current[draft.key].map { $0.state != "OPEN" } ?? false)
        }
        .disabled(posting)
        .floating()
    }
}

/// One part of a draft: a tick for whether it goes out, where it is, and what it says.
private struct Piece<Content: View, After: View>: View {
    @Binding var on: Bool
    let path: String, line: Int, code: [String], first: Int, color: Color
    var why: String?  // it is off without the user having touched it
    @ViewBuilder let content: Content
    @ViewBuilder let after: After

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("게시에 넣기", isOn: $on.animation(.smooth(duration: 0.2))).labelsHidden().toggleStyle(.checkbox).help("게시에 넣거나 뺍니다")
            VStack(alignment: .leading, spacing: 9) {
                Text("\(path):\(String(line))").font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head).strikethrough(!on)
                if !on, let why { Text(why).font(.callout).foregroundStyle(.secondary) }
                if on {
                    if !code.isEmpty { Excerpt(code: code, first: first, marked: line, color: color == .secondary ? .pencil : color) }
                    content
                    after
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Words that go to GitHub, as Markdown, in a field that grows with them.
private struct Words: View {
    let name: LocalizedStringKey
    @Binding var text: String
    init(_ name: LocalizedStringKey, _ text: Binding<String>) { (self.name, _text) = (name, text) }

    var body: some View {
        TextField(name, text: $text, axis: .vertical).textFieldStyle(.plain).labelsHidden().lineSpacing(2.5)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
    }
}

extension View {
    /// The bar that floats at the bottom of a page.
    func floating() -> some View {
        controlSize(.large).padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 9)
            .glassEffect(.regular, in: .capsule).frame(maxWidth: 700).padding(.horizontal, 32).padding(.bottom, 18)
    }
}
