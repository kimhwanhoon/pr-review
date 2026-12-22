import CryptoKit
import Foundation
import Observation

/// What a conversation is about: one finding, or the whole PR when there is no path.
struct Subject: Codable, Equatable {
    let repo: String, pr: Int, sha: String, base: String?, title: String
    var path = "", line = 0, text = "", scenario = "", reply = ""

    /// The same finding keeps its conversation when a later review looks at it again.
    var id: String { "\(repo)#\(pr) \(path) \(text.replacingOccurrences(of: "\u{200B}", with: "").prefix(200))" }
    var fileID: String { SHA256.hash(data: Data(id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() }
    var key: String { "\(repo)#\(pr)" }

    var about: String {
        guard !path.isEmpty else { return "" }
        return "\(path):\(line)\n\(text)" + (scenario.isEmpty ? "" : "\nFailure scenario: \(scenario)") + (reply.isEmpty ? "" : "\nLater check of this finding: \(reply)")
    }
}

/// What review.py makes of a conversation.
struct Lesson: Codable { var title, topic, takeaway, explanation, before, after, question, answer: String }

struct Note: Codable, Identifiable {
    let id: UUID, subject: Subject, created: Date
    var lesson: Lesson
    var mine = ""  // the owner's own words
    var step = 0, due: Date

    /// Days until the question comes back, longer after every time it was remembered
    static let waits = [1, 3, 7, 21, 60]
    mutating func answered(_ remembered: Bool) {
        if remembered, due > .now { return }  // browsing ahead of time proves nothing yet
        step = remembered ? min(step + 1, Note.waits.count - 1) : 0
        due = Calendar.current.date(byAdding: .day, value: Note.waits[step], to: Calendar.current.startOfDay(for: .now))!
    }

    var fileName: String { lesson.title.replacing(#/[\/:\\?*"<>|\n]/#, with: " ").prefix(80) + " (\(id.uuidString.prefix(4))).md" }
    var markdown: String {
        var parts = ["# \(lesson.title)", "> \(lesson.takeaway)", lesson.explanation]
        if !lesson.before.isEmpty { parts.append("\(String(localized: "고치기 전"))\n\n```\n\(lesson.before)\n```") }
        if !lesson.after.isEmpty { parts.append("\(String(localized: "고친 뒤"))\n\n```\n\(lesson.after)\n```") }
        if !mine.isEmpty { parts.append("\(String(localized: "내 생각"))\n\n\(mine)") }
        parts.append("**\(lesson.question)**\n\n\(lesson.answer)")
        parts.append("https://github.com/\(subject.repo)/pull/\(subject.pr)")
        return parts.joined(separator: "\n\n") + "\n"
    }
}

struct Message: Codable, Identifiable { var id = UUID(); let by: String, text: String }

struct SavedChat: Codable { let subject: Subject, messages: [Message], session: String?, note: UUID? }

@MainActor @Observable final class Chat {
    private struct Ask: Encodable {
        let repo: String, pr: Int, sha: String, base: String?, earlier: [String], title: String, about: String, messages: [Message], session: String?, seen: String?
        var question = "", topics: [String] = []
    }

    private(set) var subject: Subject
    private(set) var messages: [Message] = []
    private(set) var note: UUID?
    private(set) var writing = ""    // the answer so far
    private(set) var looking = ""    // what Claude is checking right now
    private(set) var problem: String?
    private(set) var busy = false
    private(set) var noting = false
    @ObservationIgnored private var session: String?
    @ObservationIgnored private var process: Process?

    fileprivate init(_ subject: Subject) { self.subject = subject }

    fileprivate init(_ saved: SavedChat) {
        (subject, messages, session, note) = (saved.subject, saved.messages, saved.session, saved.note)
        if messages.last?.by == "me" { unsent = messages.removeLast().text }  // the app was closed before the answer
    }

    private func save() { Store.shared.save(SavedChat(subject: subject, messages: messages, session: session, note: note), .chats, id: subject.fileID) }

    private func request(_ now: Subject) -> Ask {
        let earlier = Model.shared.runs(of: now.key).reversed().map(\.sha).filter { $0 != now.sha }
        return Ask(repo: now.repo, pr: now.pr, sha: now.sha, base: now.base, earlier: Array(NSOrderedSet(array: earlier)) as? [String] ?? [], title: now.title, about: now.about, messages: messages, session: session, seen: subject.sha)
    }

    /// now: the finding as the review on screen has it, which may be a newer commit than the last question was about.
    func ask(_ question: String, _ now: Subject) {
        guard !busy, !noting else { return }
        var request = request(now)
        request.question = question
        messages.append(Message(by: "me", text: question))
        subject = now
        save()
        (busy, problem, writing, looking) = (true, nil, "", "")
        Task {
            problem = await follow(["ask"], input: try? JSONEncoder().encode(request), started: { process = $0 }) { event in
                switch event.kind {
                case "look": looking = event.what ?? ""
                case "text": writing = event.fresh == true ? "" : writing + (event.text ?? "")
                case "answer":
                    messages.append(Message(by: "claude", text: event.text ?? writing))
                    session = event.session
                default: break
                }
            }
            if problem != nil, messages.last?.by == "me" { messages.removeLast(); unsent = question }
            busy = false
            save()
        }
    }

    /// A question that got no answer goes back into the field.
    var unsent = ""

    func stop() { process?.terminate() }

    fileprivate func reword(_ text: String) { subject.text = text; save() }

    func makeNote() {
        guard !busy, !noting else { return }
        var request = request(subject)
        request.topics = Study.shared.topics
        (noting, problem) = (true, nil)
        Task {
            problem = await follow(["note"], input: try? JSONEncoder().encode(request), started: { process = $0 }) { event in
                if let lesson = event.lesson { note = Study.shared.keep(lesson, subject, replacing: note) }
            }
            noting = false
            save()
        }
    }
}

@MainActor @Observable final class Study {
    static let shared = Study()
    private(set) var notes: [Note] = []  // newest first
    @ObservationIgnored private var chats: [String: Chat] = [:]

    func load() async {
        notes = await Store.shared.load(.notes).sorted { (a: Note, b: Note) in a.created > b.created }
        for saved: SavedChat in await Store.shared.load(.chats) { chats[saved.subject.id] = Chat(saved) }
    }

    var topics: [String] { Array(Set(notes.map(\.lesson.topic))).sorted() }
    var due: [Note] { notes.filter { $0.due <= .now } }

    func chat(_ subject: Subject) -> Chat {
        if let chat = chats[subject.id] { return chat }
        let chat = Chat(subject)
        chats[subject.id] = chat
        return chat
    }

    /// A finding was reworded before it was posted: its conversation goes along.
    func reworded(_ old: Subject, _ text: String) {
        guard let chat = chats[old.id], !chat.messages.isEmpty else { return }
        chats[old.id] = nil
        Store.shared.remove(.chats, id: old.fileID)
        chat.reword(text)
        chats[chat.subject.id] = chat
    }

    func stopAll() { chats.values.forEach { $0.stop() } }

    fileprivate func keep(_ lesson: Lesson, _ subject: Subject, replacing old: UUID?) -> UUID {
        if let i = notes.firstIndex(where: { $0.id == old }) {
            update(notes[i].id) { $0.lesson = lesson }
            return notes[i].id
        }
        var note = Note(id: UUID(), subject: subject, created: .now, lesson: lesson, due: .now)
        note.answered(false)  // asked for the first time tomorrow
        notes.insert(note, at: 0)
        Store.shared.save(note, .notes, id: note.id.uuidString)
        return note.id
    }

    func update(_ id: UUID, _ change: (inout Note) -> Void) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        change(&notes[i])
        Store.shared.save(notes[i], .notes, id: id.uuidString)
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        Store.shared.remove(.notes, id: id.uuidString)
    }
}
