import SwiftUI

// MARK: Text that came as Markdown

/// Paragraphs, lists and code. shortcut: no tables or quotes, the prompts ask Claude not to use them
struct Prose: View {
    let text: String

    private enum Block { case code(String), item(String, String), line(String) }

    private var blocks: [Block] {
        var out: [Block] = [], code: [String]?
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let lines = code { out.append(.code(lines.joined(separator: "\n"))); code = nil } else { code = [] }
            } else if code != nil {
                code!.append(raw)
            } else if let m = line.firstMatch(of: #/^([-*•]|\d+\.)\s+(.*)$/#) {
                out.append(.item(m.1.first!.isNumber ? String(m.1) : "•", String(m.2)))
            } else if !line.isEmpty {
                out.append(.line(line.hasPrefix("#") ? "**\(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))**" : line))
            }
        }
        if let code { out.append(.code(code.joined(separator: "\n"))) }  // still being written
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .code(let code): Code(text: code)
                case .line(let line): Text(markdown(line)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                case .item(let mark, let line):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(mark).foregroundStyle(.secondary)
                        Text(markdown(line)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Code: View {
    let text: String
    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : highlight(line.replacingOccurrences(of: "\t", with: "    "))).fixedSize()
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.codePaper, in: .rect(cornerRadius: 6))
    }
}

// MARK: Talking about a finding, right where it is

struct Conversation: View {
    let subject: Subject, invitation: String, suggestions: [String]
    @State private var open = false
    @State private var question = ""
    @FocusState private var typing: Bool
    private var chat: Chat { Study.shared.chat(subject) }

    var body: some View {
        let chat = chat, asked = chat.messages.filter { $0.by == "me" }.count
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.smooth(duration: 0.25)) { open.toggle() }
                typing = open
            } label: {
                Label(asked == 0 ? invitation : open ? String(localized: "대화 접기") : String(localized: "나눈 대화 보기 (질문 \(asked)개)"), systemImage: "bubble.left.and.text.bubble.right")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.pencil)
            if open {
                HStack(alignment: .top, spacing: 14) {
                    Capsule().fill(Color.pencil.opacity(0.35)).frame(width: 2)
                    VStack(alignment: .leading, spacing: 16) { thread(chat) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            }
        }
        .onAppear { open = chat.busy }
        .onChange(of: chat.unsent, initial: true) { if !chat.unsent.isEmpty { question = chat.unsent; chat.unsent = "" } }
    }

    @ViewBuilder private func thread(_ chat: Chat) -> some View {
        ForEach(chat.messages) { message in
            if message.by == "me" {
                Text(message.text).fontWeight(.semibold).foregroundStyle(Color.pencil).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                Prose(text: message.text)
            }
        }
        if chat.busy {
            if !chat.writing.isEmpty { Prose(text: chat.writing) }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(!chat.writing.isEmpty ? String(localized: "답하는 중") : chat.looking.isEmpty ? String(localized: "코드를 살펴보는 중") : chat.looking).foregroundStyle(.secondary).lineLimit(1)
                Button("멈추기") { chat.stop() }.buttonStyle(.link)
            }
        }
        if let problem = chat.problem, problem != stoppedByUser {
            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.important).textSelection(.enabled)
        }
        if chat.messages.isEmpty {
            HStack(spacing: 8) { ForEach(suggestions, id: \.self) { q in Button(q) { chat.ask(q, subject) }.buttonStyle(.bordered) } }
        }
        HStack(spacing: 8) {
            TextField("질문", text: $question, prompt: Text(chat.messages.isEmpty ? "궁금한 것을 물어보세요" : "이어서 물어보세요"), axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...6).focused($typing).onSubmit(send)
            Button("보내기", systemImage: "arrow.up", action: send)
                .labelStyle(.iconOnly).buttonStyle(.borderedProminent).buttonBorderShape(.circle)
                .disabled(chat.busy || chat.noting || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary) }
        if chat.messages.contains(where: { $0.by == "claude" }) { notes(chat) }
    }

    private func notes(_ chat: Chat) -> some View {
        HStack(spacing: 12) {
            if chat.noting {
                ProgressView().controlSize(.small)
                Text("대화를 노트로 정리하는 중").foregroundStyle(.secondary)
            } else {
                let note = Study.shared.notes.first { $0.id == chat.note }
                Button(note == nil ? "노트로 정리" : "노트 다시 정리", systemImage: "book.closed") { chat.makeNote() }
                    .disabled(chat.busy).help("배운 것을 공부 노트에 남깁니다")
                if let note { Button("노트 열기: \(note.lesson.title)") { Model.shared.openNote(note.id) }.buttonStyle(.link).lineLimit(1) }
            }
        }
    }

    private func send() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !chat.busy, !chat.noting else { return }
        question = ""
        chat.ask(text, subject)
    }
}

// MARK: The study notes

struct StudyPage: View {
    @Bindable private var model = Model.shared
    private var study: Study { .shared }
    @State private var search = ""
    @State private var practice: [UUID] = []

    var body: some View {
        Group {
            if !practice.isEmpty {
                Practice(ids: practice) { practice = [] }
            } else if let note = study.notes.first(where: { $0.id == model.note }) {
                NotePage(note: note).id(note.id)
            } else if study.notes.isEmpty {
                ContentUnavailableView {
                    Label("아직 노트가 없습니다", systemImage: "book.closed")
                } description: {
                    Text("리뷰한 PR의 지적 아래에서 AI와 이야기한 뒤 ‘노트로 정리’를 누르면 여기에 모입니다.")
                }
            } else { list }
        }
        .navigationTitle("공부 노트")
        .toolbar {
            if model.note != nil || !practice.isEmpty {
                ToolbarItem(placement: .navigation) {
                    Button("모든 노트", systemImage: "chevron.left") { model.note = nil; practice = [] }.help("모든 노트")
                }
            }
        }
    }

    private var list: some View {
        let due = study.due
        let found = study.notes.filter { n in
            search.isEmpty || [n.lesson.title, n.lesson.topic, n.lesson.takeaway, n.lesson.explanation, n.mine].contains { $0.localizedCaseInsensitiveContains(search) }
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(due.isEmpty ? "오늘 복습할 것은 없습니다" : "오늘 복습할 노트가 \(due.count)개 있습니다").font(.title2).fontWeight(.semibold)
                        Text("기억한 노트는 점점 뜸하게, 잊은 노트는 내일 다시 묻습니다.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if due.isEmpty {
                        Button("모두 훑어보기") { practice = study.notes.map(\.id).shuffled() }.controlSize(.large)
                    } else {
                        Button("복습 시작") { practice = due.map(\.id).shuffled() }.buttonStyle(.glassProminent).controlSize(.large)
                    }
                }
                TextField("노트 찾기", text: $search).textFieldStyle(.roundedBorder).controlSize(.large)
                if found.isEmpty { Text("찾는 노트가 없습니다").foregroundStyle(.secondary) }
                ForEach(study.topics, id: \.self) { topic in
                    let notes = found.filter { $0.lesson.topic == topic }
                    if !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(topic).font(.title3).fontWeight(.semibold).padding(.bottom, 4)
                            ForEach(notes) { note in NoteRow(note: note) { model.note = note.id } }
                        }
                    }
                }
            }
            .page()
        }
    }
}

private struct NoteRow: View {
    let note: Note, open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 3) {
                Text(note.lesson.title).fontWeight(.medium)
                Text(markdown(note.lesson.takeaway)).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(.quaternary.opacity(hovering ? 0.55 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.horizontal, -12)
    }
}

private struct Takeaway: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(markdown(text)).font(.title3).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Underline(color: .pencil, seed: text.count).frame(maxWidth: 220)
        }
    }
}

private struct BeforeAfter: View {
    let lesson: Lesson
    var body: some View {
        if !lesson.before.isEmpty { labelled(String(localized: "고치기 전"), lesson.before) }
        if !lesson.after.isEmpty { labelled(String(localized: "고친 뒤"), lesson.after) }
    }
    private func labelled(_ name: String, _ code: String) -> some View {
        VStack(alignment: .leading, spacing: 6) { Text(name).font(.headline); Code(text: code) }
    }
}

private struct NotePage: View {
    let note: Note
    @State private var mine = ""
    @State private var shown = false
    @State private var deleting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(note.lesson.title).font(.largeTitle).fontWeight(.semibold).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 14) {
                        Text(note.lesson.topic)
                        Button("\(short(note.subject.repo)) #\(String(note.subject.pr))에서 배움") { Model.shared.selection = note.subject.key }.buttonStyle(.link)
                        Text(note.due <= .now ? "오늘 복습할 차례" : "다음 복습 \(note.due.formatted(.dateTime.month().day()))")
                    }
                    .foregroundStyle(.secondary)
                }
                Takeaway(text: note.lesson.takeaway)
                Prose(text: note.lesson.explanation)
                BeforeAfter(lesson: note.lesson)
                VStack(alignment: .leading, spacing: 8) {
                    Text("스스로 확인하기").font(.headline)
                    Text(markdown(note.lesson.question)).textSelection(.enabled)
                    if shown { Prose(text: note.lesson.answer) } else { Button("답 보기") { withAnimation { shown = true } } }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("내 생각").font(.headline)
                    TextField("내 생각", text: $mine, prompt: Text("내 말로 다시 적어 두면 더 오래 남습니다"), axis: .vertical)
                        .labelsHidden().lineLimit(3...20).textFieldStyle(.roundedBorder)
                }
            }
            .page()
        }
        .onAppear { mine = note.mine }
        .onChange(of: mine) { if mine != note.mine { Study.shared.update(note.id) { $0.mine = mine } } }
        .toolbar {
            Button("Markdown으로 복사", systemImage: "doc.on.doc") { copy(note.markdown) }.help("Markdown으로 복사")
            Button("노트 삭제", systemImage: "trash") { deleting = true }.help("노트 삭제")
                .confirmationDialog("이 노트를 삭제할까요?", isPresented: $deleting) {
                    Button("휴지통으로 옮기기", role: .destructive) { Model.shared.note = nil; Study.shared.delete(note.id) }
                }
        }
    }
}

/// One question at a time; the answer only after thinking.
private struct Practice: View {
    let ids: [UUID], finish: () -> Void
    @State private var at = 0
    @State private var shown = false

    var body: some View {
        if at < ids.count, let note = Study.shared.notes.first(where: { $0.id == ids[at] }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 14) {
                        ProgressView(value: Double(at), total: Double(ids.count)).frame(width: 160)
                        Text("\(ids.count)개 중 \(at + 1)번째").foregroundStyle(.secondary)
                    }
                    Text(markdown(note.lesson.question)).font(.title).fontWeight(.semibold).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    if shown {
                        Prose(text: note.lesson.answer).font(.title3)
                        Takeaway(text: note.lesson.takeaway)
                        BeforeAfter(lesson: note.lesson)
                        if !note.mine.isEmpty { VStack(alignment: .leading, spacing: 6) { Text("내 생각").font(.headline); Text(note.mine) } }
                    }
                }
                .page()
                .id(at)
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 10) {
                    if shown {
                        Button("잊었어요") { next(note, false) }.keyboardShortcut("1", modifiers: []).buttonStyle(.glass)
                        Button("기억했어요") { next(note, true) }.keyboardShortcut("2", modifiers: []).buttonStyle(.glassProminent)
                    } else {
                        Button("답 보기") { withAnimation(.smooth) { shown = true } }.keyboardShortcut(.space, modifiers: []).buttonStyle(.glassProminent)
                    }
                }
                .controlSize(.extraLarge)
                .padding(.bottom, 24)
            }
        } else {
            ContentUnavailableView {
                Label("복습을 마쳤습니다", systemImage: "checkmark.circle")
            } description: {
                Text(at == 0 ? "" : "\(ids.count)개를 다시 떠올렸습니다.")
            } actions: { Button("노트로 돌아가기", action: finish) }
        }
    }

    private func next(_ note: Note, _ remembered: Bool) {
        Study.shared.update(note.id) { $0.answered(remembered) }
        shown = false
        at += 1
    }
}

extension View {
    /// The reading column every page shares.
    func page() -> some View {
        padding(.horizontal, 32).padding(.vertical, 24).frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
    }
}
