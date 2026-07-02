import Foundation
import Combine

/// One completed focus or break, persisted to history.
struct SessionRecord: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case focus
        case `break`
    }

    let id: UUID
    let type: Kind
    let start: Date
    let end: Date
    let duration: TimeInterval
    /// For focus: reached its target. For breaks: always true (the countdown finished).
    let completed: Bool

    init(id: UUID = UUID(), type: Kind, start: Date, end: Date, completed: Bool) {
        self.id = id
        self.type = type
        self.start = start
        self.end = end
        self.duration = end.timeIntervalSince(start)
        self.completed = completed
    }
}

/// Session history, persisted as JSON in Application Support.
final class SessionStore: ObservableObject {
    @Published private(set) var records: [SessionRecord] = []

    private let fileURL: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// - Parameter directory: override for tests; defaults to
    ///   `~/Library/Application Support/Pomodoro`.
    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pomodoro", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("history.json")
        load()
    }

    func append(_ record: SessionRecord) {
        records.append(record)
        save()
    }

    func clear() {
        records.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([SessionRecord].self, from: data) else { return }
        records = decoded
    }

    private func save() {
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
