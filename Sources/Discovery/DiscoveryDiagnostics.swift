import Foundation
import os

/// Structured per-lookup observability trace (P2). Records stage timings, query/source funnel,
/// grounding rejection buckets, token counts, and estimated RMB cost — never credentials or raw prompts.
struct SearchTrace: Codable, Sendable, Equatable {
    var subjectID: String
    var title: String
    var creator: String
    var stage0NativeTitles: [String] = []
    var stage0NativeCreators: [String] = []
    var stage0Composers: [String] = []
    var stage0IsCoverOrStandard: Bool = false
    var plannerUsed: Bool = false
    var queries: [String] = []
    var fetchedURLs: [String] = []
    var selectedSourceURLs: [String] = []
    var wikiPageCount: Int = 0
    var discoveredPageCount: Int = 0
    var stage2Triggered: Bool = false
    var stage2Anchor: String? = nil
    var widerStoryTriggered: Bool = false
    var rawRelationsCount: Int = 0
    var acceptedRelationsCount: Int = 0
    var relationRejections: [String: Int] = [:]
    var storyOutcome: String = "none"
    var storyRejection: String? = nil
    var stageTimings: [String: Double] = [:]
    var inputTokens: Int = 0
    var cachedInputTokens: Int = 0
    var outputTokens: Int = 0
    var searches: Int = 0
    var fetches: Int = 0
    var estimatedCostCNY: Double = 0
}

/// Bounded in-memory ring buffer of recent search traces for diagnostics, benchmarks, and feedback capture.
final class SearchTraceStore: Sendable {
    static let shared = SearchTraceStore()
    private struct State {
        var entries: [String: SearchTrace] = [:]
        var order: [String] = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func record(_ trace: SearchTrace) {
        state.withLock { s in
            s.entries[trace.subjectID] = trace
            s.order.removeAll { $0 == trace.subjectID }
            s.order.append(trace.subjectID)
            if s.order.count > 64, let oldest = s.order.first {
                s.order.removeFirst()
                s.entries.removeValue(forKey: oldest)
            }
        }
    }

    func latest(for subjectID: String) -> SearchTrace? {
        state.withLock { $0.entries[subjectID] }
    }
    func recent() -> [SearchTrace] {
        state.withLock { s in s.order.compactMap { s.entries[$0] } }
    }
    func clear() {
        state.withLock { $0.entries.removeAll(); $0.order.removeAll() }
    }
}

/// Safe, bounded diagnostics for the stage that failed. Error bodies, URLs,
/// prompts, credentials and provider headers are deliberately never serialized.
struct DiscoveryDiagnostics: Sendable {
    struct Entry: Codable, Sendable {
        let date: Date
        let processor: String
        let phase: String
        let outcome: String
        let seconds: Double
        let reusedEvidence: Bool
        let facts: Int
        let hasStory: Bool
        var consecutiveFailures: Int?
        var subjectKey: String?
        var namespace: String?
        var contract: String?
        var observedSources: Int?
        var newLegalFacts: Int?
        var replayRemoved: Int?
        var searchTrace: SearchTrace? = nil
    }
    let directory: URL?
    static var runtime: Self { .init(directory: PianwaiRuntime.applicationDirectory("DiscoveryDiagnostics")) }
    private func file(_ subject: LeadSubject, namespace: String?) -> URL? {
        directory?.appendingPathComponent(DiscoveryCore.digest([namespace ?? "shared", subject.id, subject.kind.rawValue]) + ".json")
    }
    func read(_ subject: LeadSubject, namespace: String? = nil) -> Entry? {
        guard let url = file(subject, namespace: namespace), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }
    func suppressesAutomaticQuery(_ subject: LeadSubject, namespace: String? = nil, now: Date = Date()) -> Bool {
        guard let last = read(subject, namespace: namespace), let failures = last.consecutiveFailures, failures > 0 else { return false }
        // Older releases recorded a relay budget refusal as a plain HTTP 503.
        if last.outcome == "http-503" { return false }
        // 0.5.70: a try that never reached an answer — offline, a timeout, the service down or busy — says nothing
        // about the song and spent nothing. Two of those used to stop every later visit from looking the song up:
        // the page showed its progress for a moment and then 「没连上资料」, with no request sent. They now hold the
        // next automatic try back for a minute and a half only.
        let outcome = last.outcome
        if outcome.hasPrefix("network-") || outcome == "timeout" || outcome.hasPrefix("http-5") || outcome == "http-429" || outcome == "model-connection" {
            // After five in a row it is not a passing fault: half an hour between automatic tries, so a song whose
            // lookup always times out is not asked (and possibly paid) for on every visit.
            return now.timeIntervalSince(last.date) < (failures > 4 ? 30 * 60 : 90)
        }
        return failures > 1 || now.timeIntervalSince(last.date) < 30 * 60
    }
    static func category(_ error: Error) -> String {
        if (error as? StoryModelError) == .personalDailyBudget { return "personal-daily-budget" }
        if (error as? StoryModelError) == .serviceBudget { return "service-budget" }
        if error is CancellationError { return "cancelled" }
        if let failure = error as? LeadResearchClient.Failure {
            return switch failure { case .noAccess: "access"; case .badReply: "format"; case .http(let code): "http-" + String(code) }
        }
        if let error = error as? URLError {
            return error.code == .timedOut ? "timeout" : error.code == .cancelled ? "cancelled" : "network-" + String(error.code.rawValue)
        }
        // 12-02: two reports said only "processing" for searches that never got an answer.
        if let failure = error as? ResearchHTTP.Failure {
            return switch failure {
            case .noAccess: "access"; case .http(let code): "http-" + String(code); case .deadline: "timeout"
            case .replyTooLarge: "too-large"; case .badReply: "format"; case .noEvidence: "no-evidence"
            }
        }
        if error is DecodingError { return "format" }
        if let error = error as? StoryModelError { return "model-" + String(describing: error) }
        return "processing"
    }
    func write(_ entry: Entry, subject: LeadSubject) {
        var entry = entry
        entry.subjectKey = DiscoveryCore.digest([subject.id, subject.kind.rawValue])
        entry.contract = DiscoveryCore.contractVersion
        guard let directory, let data = try? JSONEncoder().encode(entry) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let url = file(subject, namespace: entry.namespace) else { return }
        try? data.write(to: url, options: .atomic)
        let history = directory.appendingPathComponent("discovery-attempts.jsonl")
        let previous = ((try? Data(contentsOf: history)) ?? Data()).split(separator: 10).suffix(49)
        var lines = Data()
        for line in previous { lines.append(contentsOf: line); lines.append(10) }
        lines.append(data); lines.append(10)
        try? lines.write(to: history, options: .atomic)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let ordered = files.filter { $0.pathExtension == "json" }.sorted {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        for old in ordered.dropFirst(64) { try? FileManager.default.removeItem(at: old) }
    }
}
