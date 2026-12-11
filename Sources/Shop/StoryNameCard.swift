import Foundation

/// What a tapped story name is, from sources that name it exactly (0.5.70 (96), anson 12-10: 「点击弹出来的窗口是一堆
/// 看起来没有关联的作品，完全不知道他是谁，也跳转不到创作者介绍」; 「如果是创作者，我希望…跳转到对应音乐平台的音乐人页」).
/// It used to show the store's songs whose title merely contained the name (秋葉原 → レペゼン秋葉原, twice). Now: the
/// sentence of the story that names it, its role on this song if the credits say so, and pages that carry exactly this
/// name — the reader's music platform's artist page, the encyclopedia article (with its first sentence when it is in
/// Chinese). When none does, the buttons say they search.
enum StoryNameCard {
    struct Page: Equatable, Sendable, Identifiable {
        let title: String
        /// 「音乐人页」「条目」「按名字查」.
        let detail: String
        let url: URL
        /// Opened when the first address is not taken (an app's own link with no app installed).
        var fallback: URL? = nil
        var search = false
        var id: String { title }
    }
    struct Found: Equatable, Sendable {
        var summary: String?
        var pages: [Page] = []
    }

    // MARK: Reading (pure, tested)

    /// The sentence of the story that names it (「片尾曲则交给塚越雄一朗所在的NanosizeMir负责。」).
    nonisolated static func sentence(naming name: String, in body: String) -> String? {
        guard !name.isEmpty, body.contains(name) else { return nil }
        var sentences: [String] = [], current = ""
        for character in body {
            if character == "\n" { sentences.append(current); current = ""; continue }
            current.append(character)
            // Chinese stops only: a Latin 「!」 sits inside titles (《Rewrite Harvest festa!》).
            if "。！？".contains(character) { sentences.append(current); current = "" }
        }
        sentences.append(current)
        guard let found = sentences.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { $0.contains(name) }) else { return nil }
        return found.count <= 160 ? found : String(found.prefix(158)) + "…"
    }
    /// What one store says about this exact name: no artist, exactly one, or several (then nobody is shown).
    enum StoreArtist: Equatable { case none, one(URL), several }
    nonisolated static func appleArtists(_ data: Data, name: String) -> StoreArtist {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["results"] as? [[String: Any]] else { return .none }
        let rows = results.filter { ($0["artistName"] as? String).map { ScriptFold.sameCredits($0, name) } ?? false }
        let ids = Set(rows.compactMap { $0["artistId"] as? Int })
        if ids.count > 1 { return .several }
        guard ids.count == 1, let link = rows.first?["artistLinkUrl"] as? String, let url = URL(string: link),
              url.scheme == "https", url.host?.hasSuffix("apple.com") == true else { return .none }
        return .one(url)
    }
    /// The one Apple Music artist listed under exactly this name (any script, any of its two names).
    nonisolated static func appleArtist(_ data: Data, name: String) -> URL? {
        if case .one(let url) = appleArtists(data, name: name) { return url }
        return nil
    }
    /// The one 网易云 artist whose name, alias or translation is exactly this name.
    nonisolated static func neteaseArtist(_ data: Data, name: String) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let artists = (object["result"] as? [String: Any])?["artists"] as? [[String: Any]] else { return nil }
        let ids = Set(artists.compactMap { artist -> Int? in
            let names = [artist["name"] as? String, artist["trans"] as? String].compactMap { $0 } + (artist["alias"] as? [String] ?? [])
            guard names.contains(where: { !$0.isEmpty && ScriptFold.sameCredits($0, name) }) else { return nil }
            return artist["id"] as? Int
        })
        return ids.count == 1 ? ids.first : nil
    }
    /// The article's first sentence, when the article is in Chinese (a Japanese one would need its own translation).
    nonisolated static func summary(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["type"] as? String != "disambiguation",
              let extract = (object["extract"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !extract.isEmpty else { return nil }
        let first = extract.split(separator: "。", maxSplits: 1, omittingEmptySubsequences: true).first.map { String($0) + "。" } ?? extract
        return first.count <= 140 ? first : String(first.prefix(138)) + "…"
    }
    nonisolated static func searchPages(_ name: String, music: Bool) -> [Page] {
        func url(_ base: String, _ field: String) -> URL? {
            var parts = URLComponents(string: base); parts?.queryItems = [.init(name: field, value: name)]; return parts?.url
        }
        var pages: [Page] = []
        if let baike = URL(string: "https://baike.baidu.com/item/" + (name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)) {
            pages.append(.init(title: "百度百科", detail: "按名字查", url: baike, search: true))
        }
        if !music, let douban = url("https://m.douban.com/search/", "query") {
            // Douban's app first (its mobile site throws ads over the results), the site when the app is not there.
            if let app = WorkDestinations.doubanApp(name) {
                pages.append(.init(title: "豆瓣", detail: "按名字查", url: app, fallback: douban, search: true))
            } else {
                pages.append(.init(title: "豆瓣", detail: "按名字查", url: douban, search: true))
            }
        }
        return pages
    }

    /// Whether one store artist under this exact name is enough to say it is this person: a name in Chinese or Japanese
    /// script, or a Latin one of six letters or more (「Lia」「SUNNY」 belong to several people); always when this song's
    /// credits name the person.
    nonisolated static func distinctive(_ name: String, credited: Bool) -> Bool {
        if credited { return true }
        // Two Han characters (王磊) are shared by many people; three or more (井内舞子, 塚越雄一朗) rarely.
        if name.range(of: "[\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]", options: .regularExpression) != nil { return name.count >= 3 }
        return name.filter { !$0.isWhitespace }.count >= 6
    }

    // MARK: Asking

    @MainActor static func resolve(_ name: String, platform: PlaybackPlatform, country: String, credited: Bool = false) async -> Found {
        // The artist page and the article are asked at once; Wikipedia, which without a VPN can take seconds to fail,
        // gets three.
        async let artist = artistPage(name, platform: platform, country: country, credited: credited)
        async let article = withTaskGroup(of: Article?.self) { group in
            group.addTask { await articlePage(name) }
            group.addTask { try? await Task.sleep(for: .seconds(3)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        let page = await artist, wiki = await article
        var found = Found()
        if let page { found.pages.append(page) }
        if let wiki {
            found.pages.append(.init(title: "维基百科", detail: "条目", url: wiki.url))
            found.summary = wiki.summary
        }
        let searches = searchPages(name, music: page != nil).filter { search in
            // An article already found makes another encyclopedia's search unnecessary.
            !(search.title == "百度百科" && wiki != nil)
        }
        found.pages += searches.prefix(max(0, 3 - found.pages.count))
        return found
    }
    /// The reader's own music platform's artist page: Apple Music's, or 网易云's for 网易云 listeners. QQ 音乐 has no
    /// artist lookup here, so its listeners get none rather than another platform's.
    private static func artistPage(_ name: String, platform: PlaybackPlatform, country: String, credited: Bool) async -> Page? {
        guard distinctive(name, credited: credited) else { return nil }
        let http = PublicDatabaseHTTP.shared
        switch platform {
        case .apple:
            for store in Array(NSOrderedSet(array: [country.lowercased(), "jp"])) as? [String] ?? [country] {
                let url = PublicDatabaseHTTP.endpoint("itunes.apple.com", "/search", ["term": ScriptFold.searchCredit(name, country: store),
                    "country": store, "media": "music", "entity": "musicArtist", "limit": "8"])
                guard await ITunesRequestLimiter.shared.waitForSlot(url, patience: 4),
                      let data: Data = try? await http.get(url) else { return nil }
                switch appleArtists(data, name: name) {
                case .one(let page): return .init(title: "Apple Music", detail: "音乐人页", url: page)
                // Two artists of this name in the reader's store: another store's single one proves nothing.
                case .several: return nil
                case .none: continue
                }
            }
            return nil
        case .netease:
            let url = PublicDatabaseHTTP.endpoint("music.163.com", "/api/search/get", ["s": name, "type": "100", "limit": "8", "offset": "0"])
            guard let data: Data = try? await http.get(url), let id = neteaseArtist(data, name: name),
                  let app = URL(string: "orpheus://artist/\(id)"), let web = URL(string: "https://music.163.com/#/artist?id=\(id)") else { return nil }
            return .init(title: "网易云音乐", detail: "音乐人页", url: app, fallback: web)
        default:
            return nil
        }
    }
    /// The article whose title is exactly this name, unless it is a disambiguation page; its first sentence when Chinese.
    struct Article: Sendable { let url: URL; let summary: String? }
    @MainActor private static func articlePage(_ name: String) async -> Article? {
        guard let article = await WorkDestinations.wikipediaArticle(hint: nil, names: [name]),
              let host = article.host, article.path.hasPrefix("/wiki/") else { return nil }
        let title = String(article.path.dropFirst("/wiki/".count))
        guard !title.contains("/") else { return .init(url: article, summary: nil) }
        let summaryURL = PublicDatabaseHTTP.endpoint(host, "/api/rest_v1/page/summary/" + title, ["redirect": "true"])
        guard let data: Data = try? await PublicDatabaseHTTP.shared.get(summaryURL) else { return .init(url: article, summary: nil) }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["type"] as? String == "disambiguation" { return nil }
        let text = host == "zh.wikipedia.org" ? summary(data).map { $0.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? $0 } : nil
        return .init(url: article, summary: text)
    }
}
