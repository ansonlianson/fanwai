import Foundation

/// Quoted words in a story (0.5.48, anson 12-01: A 点引号看原文 + B 金句). The writer marks a
/// sentence that quotes someone with the original; code keeps it only when the original really
/// is on a page that sentence cites, the story prints a translation of it in quotation marks, and
/// the original is not Chinese already. At most one quote is golden, and only when the writer
/// says the source has such a line — never one per story by default.
enum StoryQuoteRules {
    static let pairs: [(Character, Character)] = [("“", "”"), ("「", "」"), ("『", "』"), ("\"", "\"")]
    /// A pull quote has to stand on its own on a card.
    static let goldenLimit = 60

    /// The quoted spans of a line, longest first.
    static func quotedSpans(_ text: String) -> [String] {
        var spans: [String] = []
        for (open, close) in pairs {
            var rest = text[...]
            while let a = rest.firstIndex(of: open) {
                let after = rest.index(after: a)
                guard after < rest.endIndex, let b = rest[after...].firstIndex(of: close) else { break }
                let inner = String(rest[after..<b]).trimmingCharacters(in: .whitespaces)
                if inner.count >= 2 { spans.append(inner) }
                rest = rest[rest.index(after: b)...]
            }
        }
        return spans.sorted { $0.count > $1.count }
    }

    /// Another language than Chinese: any kana or Hangul, or mostly Latin letters.
    static func isForeign(_ text: String) -> Bool {
        var latin = 0, han = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF, 0xAC00...0xD7AF: return true
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: latin += 1
            case 0x3400...0x9FFF: han += 1
            default: break
            }
        }
        return latin > 0 && latin >= han
    }

    /// Builds the quote a writer marked on one accepted sentence, or nil when it does not hold.
    static func make(line: String, raw: [String: Any], cited: [ResearchSource], all: [ResearchSource],
                     pageKeys: [String: String]) -> StoryQuote? {
        guard let original = (raw["original"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              (2...240).contains(original.count), isForeign(original) else { return nil }
        let lyric = (raw["lyric"] as? Bool) == true
        var speaker = (raw["speaker"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if lyric, speaker.isEmpty { speaker = "歌词" }
        guard (1...24).contains(speaker.count) else { return nil }
        // A whole thought, not a fragment like 「一边苦战一边」 (12-01 A/B).
        guard let translation = quotedSpans(line).first(where: { !isForeign($0) && $0.count >= 6 }) else { return nil }
        let pages = cited + all.filter { page in !cited.contains { $0.id == page.id } }
        guard let page = pages.first(where: { ResearchProofRules.quoted(original, inKey: pageKeys[$0.id] ?? "", fuzzy: true) }) else { return nil }
        let golden = (raw["golden"] as? Bool) == true && !lyric && (6...goldenLimit).contains(translation.count)
        return StoryQuote(translation: translation, original: tidy(original), speaker: speaker,
                          golden: golden ? true : nil, lyric: lyric || speaker == "歌词" ? true : nil,
                          sourceTitle: page.publisher.isEmpty ? page.title : page.publisher, sourceURL: page.url)
    }

    /// Page line breaks inside a quoted original: gone between Japanese characters, a space in Latin text.
    static func tidy(_ original: String) -> String {
        let lines = original.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.dropFirst().reduce(lines.first ?? "") { text, next in
            let latin = { (c: Character?) in c.map { $0.isASCII && ($0.isLetter || $0.isNumber || ",.;:!?'\"".contains($0)) } ?? false }
            return text + (latin(text.last) && latin(next.first) ? " " : "") + next
        }
    }

    /// The quotes a story can show: their translation is printed in the text; one golden at most.
    static func present(_ quotes: [StoryQuote]?, in text: String) -> [StoryQuote]? {
        guard let quotes else { return nil }
        var golden = false, seen = Set<String>()
        let kept: [StoryQuote] = quotes.compactMap { quote in
            guard text.contains(quote.translation), seen.insert(quote.translation).inserted else { return nil }
            var quote = quote
            if quote.isGolden { if golden { quote.golden = nil } else { golden = true } }
            return quote
        }
        return kept.isEmpty ? nil : kept
    }

    static func json(_ quote: StoryQuote) -> [String: Any] {
        var value: [String: Any] = ["translation": quote.translation, "original": quote.original, "speaker": quote.speaker]
        if quote.isGolden { value["golden"] = true }
        if quote.isLyric { value["lyric"] = true }
        if let title = quote.sourceTitle { value["source"] = title }
        if let url = quote.sourceURL { value["url"] = url }
        return value
    }

    /// The rule the writer is given, shared by every story prompt. 0.5.50: no golden line is asked for
    /// any more — the opening paragraph is what a reader passes on (anson 12-01 night).
    static let promptRule = """
    - 句子里引了当事人的外文原话（日文、英文等）时，引号里只写自然的中文译文，不放日文或英文原句（短到一两个词的原词可以在译文后括号附上）；原话原文写进这句的"quote":{"original":"原话原文，逐字摘自这句引用的source","speaker":"说话人"}。引的是歌词就写"speaker":"歌词"并加"lyric":true。中文来源的原话不加quote。
    """
}
