import Foundation

/// The UI groups real worker phases. A timestamp changes only when the group changes.
enum LookupStage: Int, Codable, Hashable, Sendable {
    case finding, checking, organizing, saved
    var title: String { ["找资料", "核对", "整理", "查好了"][rawValue] }
    static func of(_ phase: DiscoveryJob.Phase) -> Self? {
        switch phase {
        case .sending, .searching: .finding
        case .received, .checking: .checking
        case .saving: .organizing
        case .done: .saved
        case .failed, .interrupted, .stopped: nil
        }
    }
}

enum LookupBackgroundOwner: String, Codable, Sendable {
    case application, intent, shortReview
    /// Both supported long-running APIs supply their own system activity.
    /// ActivityKit is not a replacement for their execution allowance.
    var allowsCustomActivity: Bool { self == .shortReview }
}

struct LookupTaskReceipt: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case running, saved, failed, interrupted, stopped }
    let id: UUID
    let subjectID: String
    let title: String
    let artist: String
    let album: String
    let artwork: String
    let createdAt: Date
    /// Latest explicit entry, independent of the worker's original start time.
    /// Optional so existing candidate receipts still decode.
    var lastRequestedAt: Date?
    var updatedAt: Date
    var stage: LookupStage
    var stageStartedAt: Date
    var state: State
    var viewedAt: Date?

    init(subject: LeadSubject, artwork: String, date: Date = .now) {
        id = UUID(); subjectID = subject.id; title = subject.title
        artist = subject.creator; album = subject.album; self.artwork = artwork
        createdAt = date; lastRequestedAt = date; updatedAt = date; stage = .finding
        stageStartedAt = date; state = .running
    }
    mutating func update(_ job: DiscoveryJob, date: Date = .now) {
        guard job.subjectID == subjectID, job.startedAt >= createdAt.addingTimeInterval(-1) else { return }
        updatedAt = date
        if let next = LookupStage.of(job.phase) {
            if next != stage { stageStartedAt = job.stageStartedAt ?? date }
            else if let start = job.stageStartedAt { stageStartedAt = start }
            stage = next
        }
        switch job.phase {
        case .done: state = .saved
        case .failed: state = .failed
        case .interrupted: state = .interrupted
        case .stopped: state = .stopped
        default: state = .running
        }
    }
    var url: URL { URL(string: "fanwai://task/" + id.uuidString)! }
}

/// One file per entry, written before any success is surfaced. No lyrics, keys,
/// diagnostics, model text or result payload is copied into a widget container.
@MainActor
final class LookupTaskStore {
    private(set) var records: [UUID: LookupTaskReceipt] = [:]
    private let directory: URL?
    init(directory: URL? = PianwaiRuntime.applicationDirectory("SystemLookup"), recover: Bool = true) {
        self.directory = directory
        guard let directory else { return }
        for file in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            guard file.pathExtension == "json", let bytes = try? Data(contentsOf: file),
                  var record = try? JSONDecoder().decode(LookupTaskReceipt.self, from: bytes) else { continue }
            if recover, record.state == .running { record.state = .interrupted }
            records[record.id] = record
        }
    }
    func put(_ record: LookupTaskReceipt) throws {
        if let directory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: directory.appendingPathComponent(record.id.uuidString + ".json"), options: .atomic)
        }
        records[record.id] = record
    }
    var pending: LookupTaskReceipt? {
        records.values.filter { $0.viewedAt == nil }.max {
            ($0.lastRequestedAt ?? $0.createdAt) < ($1.lastRequestedAt ?? $1.createdAt)
        }
    }
    func markViewed(_ id: UUID) throws {
        guard var record = records[id] else { return }
        record.viewedAt = .now; try put(record)
    }
    func record(from url: URL) -> LookupTaskReceipt? {
        guard url.scheme == "fanwai", url.host == "task", url.query == nil,
              url.pathComponents.count == 2, let id = UUID(uuidString: url.lastPathComponent) else { return nil }
        return records[id]
    }
}
