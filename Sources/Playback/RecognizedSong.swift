import Foundation

/// One identification and its optional exact storefront link. A Shazam ID is never a
/// destination ID for another music service.
struct RecognizedSong: Codable, Equatable, Sendable {
    let shazamID: String?
    let appleID: String?
    let appleURL: URL?
    let title: String
    let artist: String
    let isrc: String?
    let artwork: String
    var album = ""
    var seconds = 0.0

    var appleLink: URL? {
        if let appleURL, appleURL.scheme == "https", appleURL.host == "music.apple.com" { return appleURL }
        guard let appleID, UInt64(appleID).map({ $0 > 0 }) == true else { return nil }
        return URL(string: "https://music.apple.com/song/" + appleID)
    }

    func work(on recording: PlatformRecording?) -> Work? {
        if var work = recording?.work {
            work.recognizedSong = self
            return work
        }
        let id: WorkID?
        if let appleID, UInt64(appleID).map({ $0 > 0 }) == true {
            id = WorkID(rawValue: "apple:song:" + appleID)
        } else if let shazamID, !shazamID.isEmpty {
            id = WorkID(rawValue: "shazam:song:" + shazamID)
        } else if let code = Self.recordingCode(isrc) {
            id = WorkID(rawValue: "isrc:" + code)
        } else { return nil }
        guard let id else { return nil }
        return Work(id: id, title: title, creator: artist, kind: "歌曲", art: artwork, detail: album,
                    url: appleLink?.absoluteString, linkedCreatorIDs: [],
                    publicIdentifiers: Self.recordingCode(isrc).map { .init(isrc: $0) }, recognizedSong: self)
    }

    static func recordingCode(_ value: String?) -> String? {
        guard let value else { return nil }
        let code = value.uppercased().replacingOccurrences(of: "-", with: "")
        guard code.range(of: #"^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$"#, options: .regularExpression) != nil else { return nil }
        return code
    }

    enum Resolution: Equatable { case exact(PlatformRecording), confirm([PlatformRecording]), missing }

    func resolve(_ rows: [PlatformRecording], platform: PlaybackPlatform) -> Resolution {
        guard !artist.isEmpty, let source = work(on: nil) else { return .missing }
        let code = Self.recordingCode(isrc)
        var seen = Set<String>()
        let candidates = rows.filter { row in
            guard row.platform == platform else { return false }
            let sameCreditLine = row.artists.count == 1 && LeadMatch.same(title, row.title, loose: false)
                && artist.localizedCaseInsensitiveCompare(row.artists[0]) == .orderedSame
            guard sameCreditLine || PlatformRecording.sameSongAndArtists(source, candidate: row) else { return false }
            let other = Self.recordingCode(row.isrc)
            if let code, let other, code != other { return false }
            if seconds > 0, row.seconds > 0, abs(seconds - row.seconds) > 3 { return false }
            // Keep explicitly different concert, acoustic, remix or instrumental editions out of automatic linking.
            if !album.isEmpty, !row.album.isEmpty, Self.edition(album) != Self.edition(row.album) { return false }
            return seen.insert(row.id).inserted
        }
        let coded = candidates.filter { code != nil && Self.recordingCode($0.isrc) == code }
        let eligible = coded.isEmpty ? candidates : coded
        if eligible.count == 1, let row = eligible.first {
            if !coded.isEmpty || (seconds > 0 && row.seconds > 0 && LeadMatch.same(album, row.album, loose: false)) {
                return .exact(row)
            }
        }
        return eligible.isEmpty ? .missing : .confirm(eligible)
    }

    private static func edition(_ name: String) -> Set<String> {
        let normalized = LeadMatch.norm(name)
        let groups = [["live", "现场", "演唱会", "巡演", "演奏会", "コンサート"],
                      ["acoustic", "不插电"], ["remix", "混音"], ["instrumental", "伴奏"],
                      ["remaster", "重制"], ["demo", "样带"]]
        return Set(groups.compactMap { group in group.contains(where: normalized.contains) ? group[0] : nil })
    }
}
