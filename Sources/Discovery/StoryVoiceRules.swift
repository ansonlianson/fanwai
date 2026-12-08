import Foundation

/// Checks for the story voice anson asked for on 11-30 (REQ-1130 第二轮 §1): a reader-facing
/// sentence may frame the story but may not smuggle in a fact, and a list of credits is not a story.
enum StoryVoiceRules {
    /// A sentence spoken to the reader (a hook, 「下次听到……」) with no fact of its own: no digits,
    /// and every quoted title or lyric and every Latin word already established by the sourced
    /// sentences or the song's own names.
    static func isFactFree(_ line: String, established: String) -> Bool {
        guard line.count <= 80 else { return false }
        if line.range(of: #"[0-9０-９]"#, options: .regularExpression) != nil { return false }
        let known = established.lowercased()
        for quoted in bracketed(line) where !known.contains(quoted.lowercased()) { return false }
        for word in latinWords(line) where !known.contains(word.lowercased()) { return false }
        // Nor may it describe the music on its own (「两条声线总在同一个地方贴到一起」, A/B 11-30):
        // a sound it points at must already be in the sourced sentences.
        for word in musicWords where line.contains(word) && !known.contains(word) { return false }
        // It has to be about listening or address the reader, not narrate an event.
        let markers = ["你", "下次", "听到", "留意", "再听", "想起", "不妨", "听的时候", "仔细听"]
        return markers.contains { line.contains($0) }
    }

    static let musicWords = ["声线", "嗓音", "唱腔", "转调", "变调", "和声", "合唱", "鼓", "贝斯", "吉他", "钢琴", "弦乐", "管弦", "提琴",
                             "合成器", "节奏", "节拍", "律动", "旋律", "前奏", "间奏", "尾奏", "清唱", "采样", "混响", "音色", "对唱"]

    /// 「1975年10月，Queen……」: a story does not open on a date (anson 11-30). The leading time
    /// phrase of the first sentence is dropped; the sentence keeps everything else it says.
    static func strippingLeadingDate(_ line: String) -> String {
        // Months, days and seasons alike: 「1975年10月，」「1975年夏天，」「2023年初，」 (12-01 A/B: Bohemian).
        let pattern = #"^在?(19|20)[0-9]{2}年(的)?([0-9]{1,2}月|春天|夏天|秋天|冬天|年初|年底|年末|春|夏|秋|冬)?([0-9]{1,2}日)?(前后|左右|初|底|末|时|的时候)?[，,]\s*"#
        guard let range = line.range(of: pattern, options: .regularExpression) else { return line }
        let rest = String(line[range.upperBound...])
        return rest.count >= 8 ? rest : line
    }

    /// 「……他说本来只打算写成一段玩笑，用他的话说：」 — the quote that should follow was dropped as
    /// unsupported (12-01 A/B: Bohemian). A story never ends on a lead-in: the dangling clause goes,
    /// or the whole sentence if it is nothing else.
    static func closeDanglingLead(_ pieces: inout [String]) {
        guard var last = pieces.last else { return }
        let lead = String(last.prefix { $0.isNewline })
        let trimmed = last.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let end = trimmed.last, "：:，,".contains(end) else { return }
        last = String(trimmed.dropLast())
        if let comma = last.lastIndex(where: { "，,；;".contains($0) }) {
            pieces[pieces.count - 1] = lead + String(last[..<comma]) + "。"
        } else {
            pieces.removeLast()
        }
    }

    /// 0.5.50: after the opening paragraph, a paragraph of one sentence is not left on its own — the model
    /// still sometimes writes 「一句话一段」 (12-01 round 4: ホイッスル, 地球三明治). It usually opens what
    /// follows, so it joins the next paragraph; a last one joins the paragraph before it.
    static func joinOneSentenceParagraphs(_ pieces: inout [String]) {
        var changed = true
        while changed {
            changed = false
            let starts = pieces.indices.filter { pieces[$0].hasPrefix("\n\n") }
            guard starts.count >= 2 else { return }
            for (n, start) in starts.enumerated() {
                let end = n + 1 < starts.count ? starts[n + 1] : pieces.count
                guard end - start == 1 else { continue }
                if n + 1 < starts.count {
                    pieces[end] = String(pieces[end].drop { $0.isNewline })            // the next one joins this sentence
                } else if n >= 1 {
                    pieces[start] = String(pieces[start].drop { $0.isNewline })        // the last one joins the one before
                } else { continue }
                changed = true; break
            }
        }
    }

    /// One paragraph break for a story over 260 characters that has none.
    static func breakLongBlock(_ pieces: inout [String]) {
        guard pieces.count >= 4, !pieces.contains(where: { $0.hasPrefix("\n\n") }) else { return }
        let total = pieces.reduce(0) { $0 + $1.count }
        guard total > 260 else { return }
        var running = 0, best = 1, bestGap = Int.max
        for index in 1..<pieces.count {
            running += pieces[index - 1].count
            let gap = abs(total / 2 - running)
            if gap < bestGap { bestGap = gap; best = index }
        }
        pieces[best] = "\n\n" + pieces[best]
    }

    /// 「先告诉你一个反常识的细节：……」 announces a hook instead of telling it (A/B 11-30, 横顔).
    /// The announcement is cut; a sentence that is nothing but an announcement disappears.
    static let announcements = ["先告诉你", "告诉你一个", "你可能不知道", "你也许不知道", "一个反常识", "有个冷知识", "冷知识", "说个有意思的", "有个有意思的细节"]
    static func strippingAnnouncement(_ line: String) -> String {
        guard announcements.contains(where: { line.hasPrefix($0) }) else { return line }
        for colon in ["：", ":", "——", "，"] {
            if let range = line.range(of: colon), line.distance(from: line.startIndex, to: range.lowerBound) <= 20 {
                return String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    static func isSummaryEnding(_ text: String) -> Bool {
        // 0.5.50 (12-01 round 3: 「……就这样留在了歌里」「……只为换回那点能被听见的感动」): a story does not
        // end by summing itself up. Only the last sentence is checked, and only these moves.
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let openings = ["就这样", "这就是", "这也是", "这便是", "也正是", "正是这", "正因如此", "说到底", "归根结底", "某种意义上", "回过头看", "回头看"]
        let moves = ["就这样留在", "就这样被", "就这样成了", "就这样成为", "就这样变成", "只为换回", "只为了让"]
        return openings.contains(where: { line.hasPrefix($0) }) || moves.contains(where: { line.contains($0) })
    }

    /// 「下次听到这首歌，你可以留意那段吸氧的喘息声。」 — the closing tip anson found in nearly every
    /// story on 12-01. Recognised by its moves, not by one exact wording.
    static func isListeningTip(_ text: String) -> Bool {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cues = ["下次听到", "下次再听", "再听这首", "听的时候", "下回听到", "下次你听"]
        let asks = ["留意", "注意听", "听听", "不妨", "可以想想", "试着", "感受一下", "你会发现"]
        if cues.contains(where: { line.contains($0) }) { return true }
        return line.hasPrefix("你可以") && asks.contains(where: { line.contains($0) })
            || line.contains("你可以留意") || line.contains("不妨留意")
    }

    /// 「鼓是…打的，贝斯是…，吉他由…，录音工程是…」: five or more production roles near the start.
    static func isCreditList(_ body: String) -> Bool {
        let roles = ["鼓", "贝斯", "吉他", "键盘", "录音工程", "录音师", "混音", "母带", "录音助理", "和声编写", "弦乐", "录音在"]
        let head = String(body.prefix(220))
        return roles.filter { head.contains($0) }.count >= 5
    }

    static func bracketed(_ text: String) -> [String] {
        var out: [String] = []
        for (open, close) in [("《", "》"), ("「", "」"), ("“", "”"), ("『", "』")] {
            var rest = text[...]
            while let a = rest.range(of: open), let b = rest.range(of: close, range: a.upperBound..<rest.endIndex) {
                let inner = String(rest[a.upperBound..<b.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty { out.append(inner) }
                rest = rest[b.upperBound...]
            }
        }
        return out
    }

    static func latinWords(_ text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"[A-Za-z][A-Za-z'’\-]{2,}"#)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }
}
