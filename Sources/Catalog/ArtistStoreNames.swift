import Foundation

/// Apple's Japanese storefront lists many artists under a Japanese name (The Who → ザ・フー,
/// 张国荣 → レスリー・チャン, Neil Sedaka → ニール・セダカ) and keeps Chinese titles in
/// traditional characters (拒絕再玩), so a card that says 「拒绝再玩 · 张国荣」 never matched a
/// playable recording there, although the search itself returned it (anson 2026-11-18).
/// The artist number is the same in every storefront: a store that writes the card's own name
/// (US for Latin names, Hong Kong and Taiwan for Chinese ones) tells which numbers carry it.
@MainActor enum ArtistStoreNames {
    private static var cache: [String: Set<String>] = [:]
    /// For tests and the offline review build.
    static var lookup: (URL) async -> Data? = { url in
        try? await PianwaiRuntime.publicCatalogSession.data(from: url).0
    }

    /// The stores that write this credit the way the card does, unless the user's own store already does.
    static func bridgeStores(creator: String, country: String) -> [String] {
        let country = country.lowercased()
        let kana = creator.range(of: "[\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil
        if creator.range(of: "[A-Za-z]", options: .regularExpression) != nil, !kana { return country == "us" ? [] : ["us"] }
        if creator.range(of: "\\p{Han}", options: .regularExpression) != nil, !kana {
            return ["hk", "tw"].filter { $0 != country }
        }
        return []
    }
    static func needsBridge(creator: String, country: String) -> Bool { !bridgeStores(creator: creator, country: country).isEmpty }

    static func artistIDs(named creator: String, title: String, country: String = "jp") async -> Set<String> {
        let stores = bridgeStores(creator: creator, country: country)
        let key = LeadMatch.norm(creator) + "|" + LeadMatch.norm(title) + "|" + stores.joined(separator: ",")
        if let known = cache[key] { return known }
        var ids = Set<String>()
        for store in stores {
            var parts = URLComponents(string: "https://itunes.apple.com/search")!
            parts.queryItems = [.init(name: "term", value: title + " " + creator), .init(name: "country", value: store),
                                .init(name: "media", value: "music"), .init(name: "entity", value: "song"), .init(name: "limit", value: "15")]
            guard let url = parts.url, let data = await lookup(url),
                  let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = payload["results"] as? [[String: Any]] else { continue }
            for row in results {
                guard let name = row["artistName"] as? String, let number = row["artistId"] as? Int,
                      ScriptFold.sameCredits(name, creator) else { continue }
                ids.insert(String(number))
            }
            if !ids.isEmpty { break }
        }
        cache[key] = ids
        return ids
    }
}

/// Chinese written in traditional and simplified characters is the same name (拒絕再玩 = 拒绝再玩,
/// 張國榮 = 张国荣). Used where a store's listing is compared with a card.
enum ScriptFold {
    static func simplified(_ text: String) -> String {
        guard text.range(of: "\\p{Han}", options: .regularExpression) != nil else { return text }
        if let known = simplifiedCache.object(forKey: text as NSString) { return known as String }
        let hans = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        let result = String(hans.map { japaneseForms[$0] ?? $0 })
        simplifiedCache.setObject(result as NSString, forKey: text as NSString)
        return result
    }
    /// Credits are compared in loops (each candidate against each of a card's names): the transform is kept.
    nonisolated(unsafe) private static let simplifiedCache: NSCache<NSString, NSString> = { let c = NSCache<NSString, NSString>(); c.countLimit = 4000; return c }()
    /// Japanese forms the Hant-Hans transform leaves alone (0.5.70, anson 12-10 「Rainy Blue」): Apple and the model
    /// write 徳永英明, 网易云 writes 德永英明.
    private static let japaneseForms: [Character: Character] = [
        "徳": "德", "沢": "泽", "浜": "滨", "辺": "边", "斎": "斋", "広": "广", "竜": "龙", "桜": "樱", "恵": "惠", "栄": "荣",
        "亜": "亚", "黒": "黑", "円": "圆", "歩": "步", "剣": "剑", "対": "对", "発": "发", "県": "县", "実": "实", "帰": "归",
        "気": "气", "楽": "乐", "様": "样", "鉄": "铁", "関": "关", "戦": "战", "伝": "传", "転": "转", "経": "经", "単": "单",
        "瀬": "濑", "斉": "齐", "姫": "姬", "読": "读", "売": "卖", "弾": "弹", "釈": "释",
    ]
    /// One artist under two names, the way Japanese sources write a Chinese one: 「アンディ・ラウ（劉徳華）」 is
    /// アンディ・ラウ and 劉徳華. Only that form: a single name in kana followed by one in Han characters. A member and
    /// their group (「吉田美和（DREAMS COME TRUE）」「コヤマヒデカズ（NICO Touches the Walls）」), a disambiguation
    /// (「SUNNY (Korean singer)」), a role or a guest (「（CV:…）」「(feat. …)」) and a duet whose second singer carries
    /// the bracket are not two names of one artist.
    static func creditAliases(_ credit: String) -> [String] {
        let trimmed = credit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, last == "）" || last == ")",
              let open = trimmed.lastIndex(where: { $0 == "（" || $0 == "(" }) else { return [trimmed] }
        let head = trimmed[..<open].trimmingCharacters(in: .whitespaces)
        let inner = trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)].trimmingCharacters(in: .whitespaces)
        let plain = inner.precomposedStringWithCompatibilityMapping
        let kana = { (text: String) in text.range(of: "[\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil }
        guard !head.isEmpty, !inner.isEmpty, !inner.contains(where: { "（()）".contains($0) }),
              kana(head), !kana(inner), inner.range(of: "\\p{Han}", options: .regularExpression) != nil,
              inner.range(of: "[A-Za-z]", options: .regularExpression) == nil,
              head.range(of: #"(?i)[、,，&＆/／;；]|\s(feat|ft|with|x|×)\.?\s"#, options: .regularExpression) == nil,
              plain.range(of: #"(?i)^(cv|vo|vocal|feat|ft|with|from|声|唄|歌)"#, options: .regularExpression) == nil else { return [trimmed] }
        return [trimmed, head, inner]
    }
    /// The name to put in a store search (a search for 「アンディ・ラウ（劉徳華）」 finds nothing): the kana name in Japan's
    /// store, the artist's own-script name in any other (Hong Kong lists 劉德華).
    static func searchCredit(_ credit: String, country: String = "jp") -> String {
        let names = creditAliases(credit)
        guard names.count > 2 else { return credit }
        return country.lowercased() == "jp" ? names[1] : names[2]
    }
    static func sameCredits(_ a: String, _ b: String) -> Bool {
        let left = creditAliases(a), right = creditAliases(b)
        for x in left { for y in right where plainSameCredits(x, y) { return true } }
        return false
    }
    private static func plainSameCredits(_ a: String, _ b: String) -> Bool {
        DiscoveryRecordingIdentity.sameCredits(a, b) || DiscoveryRecordingIdentity.sameCredits(simplified(a), simplified(b))
    }
    static func sameTitle(_ a: String, _ b: String) -> Bool {
        LeadMatch.same(a, b, loose: false) || LeadMatch.same(simplified(a), simplified(b), loose: false)
    }
}
