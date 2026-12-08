import Foundation

/// The last few things the system entry points did — Action Button runs and the hand-off to the
/// Dynamic Island when 番外 is left mid-lookup — kept on the phone and attached to a result report.
/// 0.5.47: both were only ever checked in the simulator; on anson's phone they failed silently
/// (12-01), and nothing on the device said why. Steps and system error codes only, no song titles.
@MainActor enum SystemEntryLog {
    private static let key = "system.entry.log.v1"
    private static let limit = 24
    nonisolated(unsafe) static var defaults: UserDefaults = .standard

    static func note(_ line: String) {
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withTime, .withColonSeparatorInTime])
        var lines = recent
        lines.append(stamp + " " + ResultFeedbackPrivacy.text(line, limit: 120))
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
        defaults.set(lines, forKey: key)
    }
    static var recent: [String] {
        (defaults.stringArray(forKey: key) ?? []).map { ResultFeedbackPrivacy.text($0, limit: 200) }
    }
    /// Domain and code only: a message can carry a URL or a title.
    nonisolated static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return ns.domain + "/" + String(ns.code)
    }
}
