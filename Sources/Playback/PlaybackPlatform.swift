import Foundation

enum PlaybackPlatform: String, CaseIterable, Codable, Identifiable, Sendable {
    case apple, qq, netease
    var id: String { rawValue }
    var title: String {
        switch self { case .apple: "Apple Music"; case .qq: "QQ 音乐"; case .netease: "网易云音乐" }
    }
    var listenTitle: String {
        switch self { case .apple: "播放"; case .qq: "去 QQ 音乐听"; case .netease: "去网易云听" }
    }
    var searchTitle: String { self == .qq ? "在 QQ 音乐搜索" : "在网易云搜索" }
    /// What the button says for the reader's own platform: it plays, wherever that happens (0.5.53).
    /// `listenTitle` stays for the other platform offered as a fallback, where leaving is the point.
    static let playTitle = "播放"
    func searchURL(_ query: String) -> URL {
        if self == .qq {
            var c = URLComponents(string: "https://y.qq.com/n/ryqq/search")!
            c.queryItems = [.init(name: "w", value: query), .init(name: "t", value: "song")]
            return c.url!
        }
        var c = URLComponents(string: "https://music.163.com/#/search")!
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&#?=%+"))
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        c.percentEncodedFragment = "/search/m/?s=" + encoded + "&type=1"
        return c.url!
    }
}

struct PlatformSongLink: Equatable, Sendable {
    let platform: PlaybackPlatform
    let identifier: String
    static func urls(in text: String) -> [URL] {
        let pattern = #"https?://[^\s<>\"'（）()]+"#
        let regex = try! NSRegularExpression(pattern: pattern)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).flatMap { URL(string: String(text[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "。，、；;"))) }
        }
    }
    static func parse(_ url: URL) -> Self? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme == "https",
              c.user == nil, c.password == nil, c.port == nil else { return nil }
        var path = c.path, items = c.queryItems ?? []
        // The share short link 163cn.tv lands on y.music.163.com/m/song?id=… (anson 11-18 14:22:
        // pasting a 网易云 share found nothing), the desktop site on music.163.com/#/song?id=….
        if ["music.163.com", "y.music.163.com", "m.music.163.com"].contains(c.host ?? "") {
            if let fragment = c.fragment, let f = URLComponents(string: "https://music.163.com" + fragment) {
                path = f.path; items = f.queryItems ?? []
            }
            guard ["/song", "/m/song"].contains(path), let id = items.first(where: { $0.name == "id" })?.value,
                  UInt64(id).map({ $0 > 0 }) == true else { return nil }
            return .init(platform: .netease, identifier: id)
        }
        if c.host == "y.qq.com" {
            let parts = path.split(separator: "/")
            if parts.count == 4, parts[0] == "n", ["ryqq", "ryqq_v2"].contains(parts[1]), parts[2] == "songDetail" {
                let id = String(parts[3])
                if !id.isEmpty, id.count <= 40, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
                    return .init(platform: .qq, identifier: id)
                }
            }
        }
        // QQ 音乐 shares open i.y.qq.com (or i2.…) /v8/playsong.html?songmid=… after the short link.
        let host = c.host ?? ""
        if host == "y.qq.com" || host.hasSuffix(".y.qq.com"), ["/n/yqq/song", "/v8/playsong.html"].contains(path),
           let id = items.first(where: { ["songmid", "songid", "mid"].contains($0.name) && !($0.value ?? "").isEmpty })?.value,
           !id.isEmpty, id.count <= 40, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
            return .init(platform: .qq, identifier: id)
        }
        return nil
    }
    static func first(in text: String) -> Self? { urls(in: text).compactMap(parse).first }
    static func isShort(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && url.port == nil
            && ["c6.y.qq.com", "c.y.qq.com", "u.y.qq.com", "163cn.tv"].contains(url.host ?? "")
    }
    static func importURL(in text: String) -> URL? {
        urls(in: text).first { parse($0) != nil || isShort($0) || $0.host == "music.apple.com" }
    }
}

/// The source platform's exact item. It never occupies Apple's catalogID.
struct PlatformRecording: Codable, Equatable, Identifiable, Sendable {
    let platform: PlaybackPlatform
    let identifier: String
    let numericID: String?
    let title: String
    let artists: [String]
    let album: String
    let seconds: Double
    let artwork: String
    var isrc: String? = nil
    var id: String { platform.rawValue + ":song:" + (numericID ?? identifier) }
    var url: URL {
        if platform == .qq { return URL(string: "https://y.qq.com/n/ryqq_v2/songDetail/" + (numericID ?? identifier))! }
        return PublicDatabaseHTTP.endpoint("music.163.com", "/song", ["id": identifier])
    }
    func matches(_ link: PlatformSongLink) -> Bool {
        platform == link.platform && (identifier == link.identifier || numericID == link.identifier)
    }
    var formattedDuration: String? {
        guard seconds > 0 else { return nil }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
    var work: Work {
        .init(id: WorkID(rawValue: id)!, title: title, creator: artists.joined(separator: "、"), kind: "歌曲", art: artwork,
            detail: album, url: url.absoluteString, linkedCreatorIDs: [], platformRecording: self)
    }
    static func artists(for source: Work) -> [String] {
        source.platformRecording?.artists ?? source.creator.components(separatedBy: CharacterSet(charactersIn: "、,/&，＆／;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    private static let artistAliasIDs: [String: String] = {
        var owners: [String: Set<String>] = [:]
        for (id, names) in StoryNameTable.bundledAliases() where id.hasPrefix("Q") {
            for name in names {
                let normalized = LeadMatch.norm(name)
                if !normalized.isEmpty { owners[normalized, default: []].insert(id) }
            }
        }
        return owners.compactMapValues { $0.count == 1 ? $0.first : nil }
    }()
    static func sameSongAndArtists(_ source: Work, candidate: Self) -> Bool {
        let candidateTitles = [source.title, source.discovery?.canonicalTitle].compactMap { $0 }.filter { !$0.isEmpty }
        guard candidateTitles.contains(where: { LeadMatch.same($0, candidate.title, loose: false) }) else { return false }
        func artistKey(_ name: String) -> String {
            let key = LeadMatch.norm(name)
            return artistAliasIDs[key] ?? key
        }
        let sourceArtists = Set(artists(for: source).map(artistKey).filter { !$0.isEmpty })
        if sourceArtists.isEmpty { return true }
        return sourceArtists == Set(candidate.artists.map(artistKey).filter { !$0.isEmpty })
    }
    static func durationDifference(_ source: Work, candidate: Self) -> Double? {
        let seconds = source.platformRecording?.seconds ?? source.catalogTrack.map { Double($0.milliseconds) / 1000 } ?? 0
        return seconds > 0 && candidate.seconds > 0 ? abs(seconds - candidate.seconds) : nil
    }
    static func ranking(_ source: Work, candidate: Self) -> Int {
        guard sameSongAndArtists(source, candidate: candidate) else { return 0 }
        var score = 2
        let album = source.platformRecording?.album ?? source.discovery?.releaseTitle ?? (source.catalogTrack == nil ? "" : source.detail)
        if !album.isEmpty, !candidate.album.isEmpty { guard LeadMatch.same(album, candidate.album, loose: false) else { return 0 }; score += 1 }
        if let diff = durationDifference(source, candidate: candidate) {
            guard diff <= 3 else { return 0 }
            score += 1
        }
        return score
    }
    /// Automatic handoff needs a single distinct candidate with all four
    /// checks: title, complete artist set, release, and known duration.
    static func uniqueStrongMatch(_ source: Work, candidates: [Self]) -> Self? {
        let plausible = candidates.filter { ranking(source, candidate: $0) > 0 }
        guard Set(plausible.map(\.id)).count == 1,
              let candidate = plausible.first, ranking(source, candidate: candidate) == 4 else { return nil }
        return candidate
    }
}

struct ListeningDestination: Codable, Equatable, Sendable {
    enum Evidence: String, Codable { case sourceID, userConfirmed, recognitionMatched }
    let platform: PlaybackPlatform
    let identifier: String
    let url: URL
    let evidence: Evidence
    var valid: Bool { PlatformSongLink.parse(url) == .init(platform: platform, identifier: identifier) }
}

@MainActor final class ListeningDestinationStore {
    private let defaults: UserDefaults
    private var values: [String: [String: ListeningDestination]]
    init(defaults: UserDefaults) {
        self.defaults = defaults
        values = defaults.data(forKey: "playback.destinations.v1").flatMap { try? JSONDecoder().decode([String: [String: ListeningDestination]].self, from: $0) } ?? [:]
    }
    func destination(_ id: WorkID, platform: PlaybackPlatform) -> ListeningDestination? {
        let d = values[id.rawValue]?[platform.rawValue]
        return d?.valid == true ? d : nil
    }
    func forget(_ id: WorkID, platform: PlaybackPlatform) {
        guard values[id.rawValue]?.removeValue(forKey: platform.rawValue) != nil else { return }
        persist()
    }
    func confirm(_ recording: PlatformRecording, for id: WorkID, evidence: ListeningDestination.Evidence = .userConfirmed) {
        let d = ListeningDestination(platform: recording.platform, identifier: recording.numericID ?? recording.identifier,
            url: recording.url, evidence: evidence)
        guard d.valid else { return }
        values[id.rawValue, default: [:]][recording.platform.rawValue] = d
        persist()
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: "playback.destinations.v1") }
    }
}
