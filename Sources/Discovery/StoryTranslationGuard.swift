import Foundation

/// 0.5.49 (anson 12-01: 「这里故事有一句日语我也不知道什么意思」 — 青春謳歌 kept 「ああ、天才だ、ありがとう」).
/// The writer is told to put only Chinese inside quotation marks, but a rule given to a model is a wish,
/// not a guarantee. After grounding, any quoted words a reader cannot read and that carry no checked
/// original are translated in one short extra call — made only when such words exist, so most stories
/// cost nothing more. The translation replaces the words; the original stays one tap away when it is on a
/// page that was read. Words that cannot be translated take their sentence with them.
enum StoryTranslationGuard {
    static let system = "你是严谨的翻译。只按要求输出JSON，不加解释。"

    /// Quoted words a Chinese reader cannot read: three or more kana or Hangul, or Latin of three words or
    /// more. Titles in 《》 are never touched; names the story lists are left as they are.
    static func leftovers(in text: String, quotes: [[String: Any]], names: [String]) -> [String] {
        let attached = Set(quotes.compactMap { $0["translation"] as? String })
        let known = Set(names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        var seen = Set<String>()
        return StoryQuoteRules.quotedSpans(text).filter { span in
            guard !attached.contains(span), !known.contains(span), seen.insert(span).inserted else { return false }
            let kana = span.unicodeScalars.filter { (0x3040...0x30FF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }.count
            let words = span.split { !$0.isLetter && $0 != "'" && $0 != "’" }.filter { $0.allSatisfy { $0.isASCII } }.count
            return kana >= 3 || words >= 3
        }
    }

    /// 0.5.50 (12-01 round 3: 「おんたん」「年越しの录音」): sentences whose own words — outside 《》
    /// titles, quotation marks and known names — are still kana or Hangul.
    static func bareSentences(in text: String, names: [String]) -> [String] {
        let known = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        var out: [String] = [], seen = Set<String>()
        for paragraph in text.components(separatedBy: "\n\n") {
            let ns = paragraph as NSString
            // Sentences are cut on a copy whose 《》 titles are blanked out, so a 「！」 inside a title
            // (《そうだ！We're ALIVE》) never ends a sentence; the cut is then read from the real text.
            let blanked = NSMutableString(string: paragraph)
            for title in titlePattern.matches(in: paragraph, range: NSRange(location: 0, length: ns.length)) {
                blanked.replaceCharacters(in: title.range, with: String(repeating: "〇", count: title.range.length))
            }
            for match in sentencePattern.matches(in: blanked as String, range: NSRange(location: 0, length: blanked.length)) {
                let sentence = ns.substring(with: match.range)
                let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
                if foreignLetters(in: sentence, names: known) >= 2, !trimmed.isEmpty, seen.insert(trimmed).inserted { out.append(trimmed) }
            }
        }
        return out
    }
    /// Kana and Hangul in a sentence's own words: not in 《》 titles, quotation marks or known names.
    static func foreignLetters(in sentence: String, names: [String]) -> Int {
        var masked = sentence.replacingOccurrences(of: "《[^》]*》", with: "", options: .regularExpression)
        for span in StoryQuoteRules.quotedSpans(sentence) { masked = masked.replacingOccurrences(of: span, with: "") }
        for name in names where !name.isEmpty { masked = masked.replacingOccurrences(of: name, with: "") }
        return masked.unicodeScalars.filter { (0x3040...0x30FA).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }.count
    }
    nonisolated(unsafe) static let sentencePattern = try! NSRegularExpression(pattern: #"[^。！？!?]*[。！？!?]+[”」』"]?|[^。！？!?]+$"#)
    nonisolated(unsafe) static let titlePattern = try! NSRegularExpression(pattern: "《[^》]*》")

    static func prompt(story text: String, spans: [String], sentences: [String] = []) -> String {
        let list = spans.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let lines = sentences.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        var parts = ["下面这篇中文故事里还留着没翻成中文的外文。", "故事：\n" + text]
        if !spans.isEmpty {
            parts.append("一、引号里的外文原话：把每一句翻成自然、口语的简体中文，意思不增不减，不加解释；再根据所在的句子写出是谁说的。如果它是作品名、节目名或标题，不是谁说的话，speaker写空字符串。\n" + list)
        }
        if !sentences.isEmpty {
            parts.append("二、正文里夹着日文或韩文的句子：把整句改写成通顺的简体中文，只把外文部分换成中文，其余字句不变。人名、角色名用中文读者熟悉的写法（例如角色的汉字本名），实在没有就按读音写成中文；《》里的作品名不动。\n" + lines)
        }
        parts.append(#"仅输出JSON：{"items":[{"id":1,"translation":"中文译文","speaker":"说话人"}],"sentences":[{"id":1,"text":"改写后的整句"}]}"#)
        return parts.joined(separator: "\n")
    }

    /// A rewritten sentence counts only when its own words are now Chinese and it is still that sentence.
    static func parseSentences(_ reply: String, sentences: [String], names: [String]) -> [String: String] {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let root = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any],
              let items = root["sentences"] as? [[String: Any]] else { return [:] }
        var result: [String: String] = [:]
        for item in items {
            guard let id = (item["id"] as? Int) ?? Int(item["id"] as? String ?? ""), sentences.indices.contains(id - 1),
                  let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            let original = sentences[id - 1]
            let ratio = Double(text.count) / Double(max(1, original.count))
            guard (0.5...2.0).contains(ratio), bareSentences(in: text, names: names).isEmpty else { continue }
            result[original] = text
        }
        return result
    }

    static func parse(_ reply: String, spans: [String]) -> [String: (translation: String, speaker: String)] {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let root = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return [:] }
        var result: [String: (String, String)] = [:]
        for item in items {
            guard let id = (item["id"] as? Int) ?? Int(item["id"] as? String ?? ""), spans.indices.contains(id - 1),
                  let translation = (item["translation"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  translation.count >= 2, !StoryQuoteRules.isForeign(translation) else { continue }
            let speaker = (item["speaker"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            result[spans[id - 1]] = (translation, String(speaker.prefix(24)))
        }
        return result
    }

    /// Puts the translations in, attaches the originals that are on a page, and drops sentences whose
    /// words stayed untranslated. Returns the story unchanged when that would leave too little.
    static func merge(_ story: [String: Any], spans: [String], translations: [String: (translation: String, speaker: String)],
                      sentences: [String] = [], rewritten: [String: String] = [:], packet: ResearchMaterialPacket) -> [String: Any] {
        guard var text = story["text"] as? String else { return story }
        var story = story
        var quotes = story["quotes"] as? [[String: Any]] ?? []
        // Body sentences first, while the text is still the one they were cut from; a sentence that
        // could not be put into Chinese goes.
        // A short leftover (a two- or three-letter name such as あの) is less harm than losing the sentence;
        // four letters or more is a phrase the reader cannot follow.
        var unreadable: [String] = []
        for sentence in sentences {
            if let replacement = rewritten[sentence], text.contains(sentence) { text = text.replacingOccurrences(of: sentence, with: replacement) }
            else if foreignLetters(in: sentence, names: []) >= 4 { unreadable.append(sentence) }
        }
        if !unreadable.isEmpty { text = dropSentences(containing: unreadable, from: text) }
        let pageKeys = Dictionary(packet.sources.map { ($0.id, ResearchProofRules.matchKey($0.title + " " + $0.text)) }, uniquingKeysWith: { a, _ in a })
        var untranslated: [String] = []
        for span in spans {
            guard let found = translations[span] else { untranslated.append(span); continue }
            for (open, close) in StoryQuoteRules.pairs {
                text = text.replacingOccurrences(of: String(open) + span + String(close), with: String(open) + found.translation + String(close))
            }
            if let page = packet.sources.first(where: { ResearchProofRules.quoted(span, inKey: pageKeys[$0.id] ?? "", fuzzy: true) }) {
                var quote: [String: Any] = ["translation": found.translation, "original": StoryQuoteRules.tidy(span),
                                            "speaker": found.speaker, "source": page.publisher.isEmpty ? page.title : page.publisher, "url": page.url]
                if found.speaker.isEmpty { quote["speaker"] = "" }
                quotes.append(quote)
            }
        }
        if !untranslated.isEmpty { text = dropSentences(containing: untranslated, from: text) }
        let han = text.unicodeScalars.filter { (0x3400...0x9FFF).contains($0.value) }.count
        guard han >= 55 else { return story }
        story["text"] = text
        let kept = quotes.filter { ($0["translation"] as? String).map(text.contains) ?? false }
        if kept.isEmpty { story.removeValue(forKey: "quotes") } else { story["quotes"] = kept }
        return story
    }

    static func dropSentences(containing spans: [String], from text: String) -> String {
        let paragraphs = text.components(separatedBy: "\n\n")
        let regex = try! NSRegularExpression(pattern: #"[^。！？!?]*[。！？!?]+[”」』"]?|[^。！？!?]+$"#)
        let kept = paragraphs.map { paragraph -> String in
            let ns = paragraph as NSString
            return regex.matches(in: paragraph, range: NSRange(location: 0, length: ns.length))
                .map { ns.substring(with: $0.range) }
                .filter { sentence in !spans.contains { sentence.contains($0) } }
                .joined()
        }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return kept.joined(separator: "\n\n")
    }

    static func apply(_ story: [String: Any]?, packet: ResearchMaterialPacket, client: any StoryModelClient) async -> (story: [String: Any]?, usage: StoryModelUsage?) {
        guard let story, let text = story["text"] as? String else { return (story, nil) }
        let names = (story["mentions"] as? [String] ?? []) + [packet.topic.title, packet.topic.album, packet.topic.creator]
        let spans = leftovers(in: text, quotes: story["quotes"] as? [[String: Any]] ?? [], names: names)
        // A name the writer listed is left alone in quotes, but a kana name in the running text
        // (「门出和おんたん」, 12-01 round 4) still gets its Chinese form; only the artist's own name stays.
        let kept = [packet.topic.title, packet.topic.album, packet.topic.creator]
            + (story["mentions"] as? [String] ?? []).filter { foreignLetters(in: $0, names: []) == 0 }
        let sentences = bareSentences(in: text, names: kept)
        guard !spans.isEmpty || !sentences.isEmpty else { return (story, nil) }
        do {
            let reply = try await client.complete(system: system, user: prompt(story: text, spans: spans, sentences: sentences), maxTokens: 900)
            return (merge(story, spans: spans, translations: parse(reply.text, spans: spans), sentences: sentences,
                          rewritten: parseSentences(reply.text, sentences: sentences, names: kept), packet: packet), reply.usage)
        } catch {
            return (merge(story, spans: spans, translations: [:], sentences: sentences, packet: packet), nil)
        }
    }
}
