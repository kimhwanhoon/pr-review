import Foundation
import Observation

/// Where records live. Everything the app keeps goes through this, one JSON document per id, so a database only has to
/// implement these three calls and take the place of `Folder` in `Store.shared`.
protocol Storage: Sendable {
    func all(_ shelf: Shelf) async throws -> [Data]
    func put(_ record: Data, _ shelf: Shelf, id: String) async throws
    func remove(_ shelf: Shelf, id: String) async throws
}

enum Shelf: String, CaseIterable { case reviews, drafts, chats, notes, memos }

struct Folder: Storage {
    let url: URL

    func all(_ shelf: Shelf) throws -> [Data] {
        try FileManager.default.contentsOfDirectory(at: place(shelf), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { try Data(contentsOf: $0) }
    }
    func put(_ record: Data, _ shelf: Shelf, id: String) throws { try record.write(to: file(shelf, id), options: .atomic) }
    func remove(_ shelf: Shelf, id: String) throws { try FileManager.default.trashItem(at: file(shelf, id), resultingItemURL: nil) }

    private func place(_ shelf: Shelf) throws -> URL {
        let folder = url.appending(path: shelf.rawValue)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    private func file(_ shelf: Shelf, _ id: String) throws -> URL {
        try place(shelf).appending(path: id.replacingOccurrences(of: "/", with: "__") + ".json")
    }
}

@MainActor @Observable final class Store {
    static let folder = place(cloud: UserDefaults.standard.bool(forKey: Setting.cloud))
    static var hasCloud: Bool { FileManager.default.fileExists(atPath: iCloudDrive.path) }
    /// An ordinary folder that macOS keeps in sync. iCloud's own interfaces need a paid developer account.
    private static let iCloudDrive = URL.libraryDirectory.appending(path: "Mobile Documents/com~apple~CloudDocs")
    private static func place(cloud: Bool) -> URL { cloud ? iCloudDrive.appending(path: "PR Review") : .applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier!) }
    static let shared = Store(Folder(url: folder))

    private(set) var problem: String?
    @ObservationIgnored private let storage: any Storage
    @ObservationIgnored private var last: Task<String?, Never>?

    init(_ storage: any Storage) { self.storage = storage }

    func load<T: Decodable>(_ shelf: Shelf) async -> [T] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try await storage.all(shelf).compactMap {
                do { return try decoder.decode(T.self, from: $0) } catch { NSLog("skipped a record in %@: %@", shelf.rawValue, "\(error)"); return nil }
            }
        } catch { problem = error.localizedDescription; return [] }
    }

    func save(_ value: some Encodable, _ shelf: Shelf, id: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(value)
            inOrder { try await $0.put(data, shelf, id: id) }
        } catch { problem = error.localizedDescription }
    }

    func remove(_ shelf: Shelf, id: String) { inOrder { try await $0.remove(shelf, id: id) } }

    /// Copies every record to the other place, used from the next start on. The newer one stays where both have it. nil when it worked.
    func move(toCloud: Bool) -> String? {
        Study.shared.stopAll()
        flush()
        let files = FileManager.default, to = Self.place(cloud: toCloud), time = { (url: URL) in try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        do {
            for shelf in Shelf.allCases.map(\.rawValue) where files.fileExists(atPath: Self.folder.appending(path: shelf).path) {
                try files.createDirectory(at: to.appending(path: shelf), withIntermediateDirectories: true)
                for from in try files.contentsOfDirectory(at: Self.folder.appending(path: shelf), includingPropertiesForKeys: nil) where from.pathExtension == "json" {
                    let copy = to.appending(path: "\(shelf)/\(from.lastPathComponent)")
                    if let there = time(copy), let here = time(from), there >= here { continue }
                    try Data(contentsOf: from).write(to: copy, options: .atomic)
                }
            }
        } catch { return error.localizedDescription }
        UserDefaults.standard.set(toCloud, forKey: Setting.cloud)
        // Not the other way round: another Mac may still use what is in iCloud Drive.
        if toCloud { for shelf in Shelf.allCases { try? files.trashItem(at: Self.folder.appending(path: shelf.rawValue), resultingItemURL: nil) } }
        return nil
    }

    /// Waits for every write so far, but not forever; called before the app quits.
    func flush() {
        let done = DispatchSemaphore(value: 0)
        Task.detached { [last] in _ = await last?.value; done.signal() }
        _ = done.wait(timeout: .now() + 5)
    }

    /// One write after the other, so that an older one never lands on top of a newer one.
    /// shortcut: every keystroke in a note is a write, put them together once a write goes over a network
    private func inOrder(_ write: @escaping @Sendable (any Storage) async throws -> Void) {
        let task = Task.detached { [last, storage] () -> String? in  // off the main thread, so that flush can block it
            _ = await last?.value
            do { try await write(storage); return nil } catch { return error.localizedDescription }
        }
        last = task
        Task { problem = await task.value }
    }
}
