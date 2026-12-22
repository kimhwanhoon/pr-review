import SwiftUI

/// ⌘K: go anywhere, or start a review, by typing a few letters.
struct Palette: View {
    private struct Entry: Identifiable { let id: String, title: String, detail: String, does: String, symbol: String, go: () -> Void }

    private var model = Model.shared
    @AppStorage("repo") private var repo = ""
    @State private var text = ""
    @State private var chosen = 0
    @FocusState private var typing: Bool
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let found = entries
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("찾기", text: $text, prompt: Text("PR, 노트, 메뉴, 또는 PR 번호나 링크")).textFieldStyle(.plain).focused($typing)
                    .onSubmit { if found.indices.contains(chosen) { run(found[chosen]) } }
                    .onKeyPress(.downArrow) { chosen = min(chosen + 1, max(found.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { chosen = max(chosen - 1, 0); return .handled }
            }
            .font(.title2).padding(.horizontal, 18).padding(.vertical, 14)
            Divider()
            if found.isEmpty {
                Text("찾는 것이 없습니다").foregroundStyle(.secondary).padding(20)
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(found.enumerated()), id: \.element.id) { i, entry in
                        Button { run(entry) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: entry.symbol).frame(width: 20).foregroundStyle(i == chosen ? Color.pencil : .secondary)
                                Text(entry.title).lineLimit(1)
                                Text(entry.detail).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1)
                                Spacer(minLength: 12)
                                Text(entry.does).font(.callout).foregroundStyle(.secondary).fixedSize()
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Color.pencil.opacity(i == chosen ? 0.13 : 0), in: .rect(cornerRadius: 8))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(i == chosen ? .isSelected : [])
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 620)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .shadow(color: .black.opacity(0.18), radius: 30, y: 12)
        .onAppear { typing = true }
        .onChange(of: text) { chosen = 0 }
        .onExitCommand { model.searching = false }
    }

    private func run(_ entry: Entry) {
        model.searching = false
        entry.go()
    }

    private var entries: [Entry] {
        var all: [Entry] = []
        let open = String(localized: "열기"), start = String(localized: "리뷰 시작")
        let place = { (repo: String, pr: Int) in "\(short(repo)) #\(pr)" }
        for d in model.drafts.values.sorted(by: { $0.at > $1.at }) {
            all.append(Entry(id: "draft " + d.key, title: d.title, detail: place(d.repo, d.pr), does: String(localized: "초안 열기"), symbol: "square.and.pencil") { model.selection = d.key })
        }
        for r in model.requests where model.drafts[r.id] == nil {
            all.append(Entry(id: "request " + r.id, title: r.title, detail: "\(place(r.repo, r.pr))  \(r.author)", does: start, symbol: "tray") { model.start(repo: r.repo, pr: r.pr, title: r.title, author: r.author) })
        }
        for r in model.latest where model.drafts[r.key] == nil {
            all.append(Entry(id: "review " + r.key, title: r.title, detail: "\(place(r.repo, r.pr))  \(r.author)", does: open, symbol: "checkmark.bubble") { model.selection = r.key })
        }
        for n in Study.shared.notes {
            all.append(Entry(id: n.id.uuidString, title: n.lesson.title, detail: n.lesson.topic, does: open, symbol: "book.closed") { model.openNote(n.id) })
        }
        let pages = [
            Entry(id: "inbox", title: String(localized: "리뷰 요청"), detail: "", does: open, symbol: "tray.full") { model.selection = "" },
            Entry(id: "study", title: String(localized: "공부 노트"), detail: "", does: open, symbol: "books.vertical") { model.note = nil; model.selection = "study" },
            Entry(id: "stats", title: String(localized: "통계"), detail: "", does: open, symbol: "chart.bar") { model.selection = "stats" },
            Entry(id: "settings", title: String(localized: "설정"), detail: "", does: open, symbol: "gearshape") { openSettings() },
        ]
        let words = text.split(separator: " ")
        guard !words.isEmpty else { return Array((pages + all).prefix(9)) }
        var found = (all + pages).filter { e in words.allSatisfy { "\(e.title) \(e.detail)".localizedCaseInsensitiveContains($0) } }
        if let (link, pr) = parsePR(text), let target = link ?? (repo.isEmpty ? nil : repo) {
            found.removeAll { $0.id == "request \(target)#\(pr)" }
            let known = model.requests.first { $0.id == "\(target)#\(pr)" }
            found.insert(Entry(id: "new", title: known?.title ?? place(target, pr), detail: known == nil ? "" : place(target, pr), does: start, symbol: "pencil.line") {
                model.start(repo: target, pr: pr, title: known?.title ?? "", author: known?.author ?? "")
            }, at: 0)
        }
        return Array(found.prefix(9))
    }
}
