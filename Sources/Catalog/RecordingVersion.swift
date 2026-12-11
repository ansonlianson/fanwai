import Foundation

/// A series mark changes search/presentation, never the identity of the playing recording.
enum RecordingVersion {
    private static let firstTake = #"(?i)(?:from\s+)?the\s+f(?:i|1)rst\s+take"#
    static func isFirstTake(_ title: String) -> Bool {
        title.range(of: #"(?i)(?:^|[\s\-–—/／(（\[【])(?:from\s+)?the\s+f(?:i|1)rst\s+take(?:$|[\s)）\]】])"#, options: .regularExpression) != nil
    }
    /// Compiled once: `split` runs for every catalog title a version lookup compares, on the main
    /// thread (0.5.45 crash 11-30 18:10: building these per call starved a background snapshot).
    nonisolated(unsafe) private static let splitPatterns: [NSRegularExpression] = {
        let mastering = #"(?i)(?:\d{4}\s*)?(?:lacquer\s+master\s+sound|mastering|remaster(?:ed)?|ラッカーマスターサウンド|リマスター)(?:\s+\d{4})?"#
        return [#"\s*[-–—/／]\s*("# + firstTake + #")\s*$"#,
                #"\s*[(（\[【]\s*("# + firstTake + #")\s*[)）\]】]\s*$"#,
                #"\s*[(（\[【]\s*("# + mastering + #")\s*[)）\]】]\s*$"#].map { try! NSRegularExpression(pattern: $0) }
    }()
    /// 0.5.70 (99), anson 12-10 「这个竟然没有发现到命运石之门的原作和原曲」: a version named at the end of the title — bare
    /// (「非線形ジェニアック syphonic ver.」「Song - Live Version」), between dashes or tildes (「-tri.Version-」「~Acoustic Ver.~」)
    /// or in brackets (「(TV size ver.)」). Only 「ver.」「version」 as a word count (not 「Forever」「Cover」「Fever」).
    nonisolated(unsafe) private static let namedPatterns: [(NSRegularExpression, bare: Bool)] = {
        let version = #"(?:\bver(?:sion)?\b\.?|バージョン|ヴァージョン)"#
        return [(#"(?i)\s*[(（\[【]\s*([^()（）\[\]【】]*?\S\s*"# + version + #")\s*[)）\]】]\s*$"#, false),
                (#"(?i)\s+[-–—~〜～]\s*([^-–—~〜～]*?"# + version + #")\s*[-–—~〜～]\s*$"#, false),
                (#"(?i)\s+(?:[-–—]\s+)?((?:[^\s()（）\-–—~〜～]+\s+){1,2}"# + version + #")\s*$"#, true)]
            .map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
    }()
    private static func firstMatch(_ title: String, _ patterns: [(NSRegularExpression, bare: Bool)]) -> (title: String, version: String)? {
        for (regex, bareForm) in patterns {
            guard let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let range = Range(match.range, in: title), let mark = Range(match.range(at: 1), in: title) else { continue }
            let bare = title[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bare.isEmpty else { continue }
            // 「A Different Version」「The Final Version」 are titles, not a song and its version.
            if bareForm, bare.allSatisfy(\.isASCII), !bare.contains(" "), bare.count < 4 { continue }
            return (bare, String(title[mark]))
        }
        return nil
    }
    /// FIRST TAKE and remaster marks: the same performance, filed under another name.
    static func split(_ title: String) -> (title: String, version: String)? {
        firstMatch(title, splitPatterns.map { ($0, false) })
    }
    /// A version the title names (an arrangement, a size, a language): another recording of the same song.
    static func namedVersion(_ title: String) -> (title: String, version: String)? {
        firstMatch(title, namedPatterns)
    }
    static func searchTitle(_ title: String) -> String { split(title)?.title ?? title }
    /// The song a version is of: both kinds of mark taken off (looking up the original recording, database keys).
    static func baseTitle(_ title: String) -> String {
        let narrow = searchTitle(title)
        return namedVersion(narrow)?.title ?? narrow
    }
    static func isLive(_ title: String) -> Bool {
        isFirstTake(title) || title.range(of: #"(?i)\blive\b|ライブ|ライヴ|现场版|現場版"#, options: .regularExpression) != nil
    }
    static func isDerivative(_ title: String) -> Bool {
        isLive(title) || title.range(of: #"(?i)\b(?:remix|cover|piano|acoustic|instrumental|demo|karaoke|arrange(?:ment)?|self[ -]?cover)\b|カバー|カヴァー|アコースティック|ピアノ|アレンジ|オルゴール|翻唱|钢琴|鋼琴|伴奏"#, options: .regularExpression) != nil
    }
}
