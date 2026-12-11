import Foundation

/// 网易云音乐's song encyclopedia (「音乐百科」), its 「影视节目」 lines: 「动画《电锯人》片头曲」 (0.5.70, anson 12-10
/// 「可以接」; AUDIT-1210 ②). It answers in a fifth of a second from the mainland without a VPN, and names the screen
/// work a Chinese-language song was made for, which the other free databases rarely know.
///
/// It is edited by listeners, and it is wrong often enough to matter (残酷な天使のテーゼ is filed under the End of
/// Evangelion film; the song opened the TV series). So a line becomes a card only when a second, independent source
/// agrees: Bangumi must list this song — the same title, by the same artist — under that work as its related music,
/// with a theme role. A double-A single («残酷な天使のテーゼ / 魂のルフラン») shares one role between two songs, so it
/// counts only when Bangumi's role is the one 网易云 gives. Every other screen-work line goes to the research as a hint
/// (a Wikipedia article to read, used only if it names the song), never as a fact.
struct NeteaseEncyclopedia: Sendable {
    let http: PublicDatabaseHTTP

    /// One line of the encyclopedia, read.
    struct Entry: Equatable, Sendable {
        enum Kind: String, Sendable { case anime = "动画", animeFilm = "动画电影", series = "电视剧", webSeries = "网络剧", film = "电影", game = "游戏" }
        let kind: Kind
        let name: String
        /// 片头曲, 片尾曲, 主题曲, 主题歌 or 插曲, as 网易云 writes it.
        let role: String
        var line: String { kind.rawValue + "《" + name + "》" + role }
    }
    /// A Bangumi work that lists this song.
    struct Corroboration: Equatable, Sendable {
        let id: Int
        let name: String
        let nameCN: String
        let type: Int
        let platform: String
        let image: String
        /// Bangumi's own role for the song: 片头曲, 片尾曲, 主题歌, 插入歌, 印象曲.
        let role: String
    }
    /// The 网易云 row read as this song.
    struct SongRow: Equatable, Sendable {
        let id: String
        let artists: [String]
    }

    nonisolated static let bangumiRoles: Set<String> = ["片头曲", "片尾曲", "主题歌", "插入歌", "印象曲"]
    /// 网易云's role → the Bangumi roles that are the same thing.
    nonisolated static let sameRole: [String: Set<String>] = [
        "片头曲": ["片头曲"], "片尾曲": ["片尾曲"], "插曲": ["插入歌"],
        "主题曲": ["主题歌", "片头曲", "片尾曲", "印象曲"], "主题歌": ["主题歌", "片头曲", "片尾曲", "印象曲"],
    ]
    nonisolated static let linePattern = try! NSRegularExpression(pattern: #"^(动画电影|动画|电视剧|网络剧|电影|游戏)《(.+)》(片头曲|片尾曲|主题曲|主题歌|插曲)$"#)
    /// A version that is not the song itself — marked in brackets or after a dash — is never the row read. Not `\b`:
    /// next to a Han character it never matches (「Live版」), since ICU counts Han as word characters.
    nonisolated static let notTheSong = try! NSRegularExpression(
        pattern: #"(?i)([(（\[【][^)）\]】]*(cover|翻唱|原唱|伴奏|karaoke|instrumental|(?<![a-z])dj(?![a-z])|remix|(?<![a-z])live(?![a-z])|现场)[^)）\]】]*[)）\]】]|\s[-–—]\s.*(?<![a-z])(live|remix|instrumental|karaoke|cover)(?![a-z]))"#)
    /// A title's own tie-in note, as Apple's Chinese store writes it: 「年轮 (电视剧《花千骨》插曲)」.
    nonisolated static let tieInNote = try! NSRegularExpression(pattern: #"《|主题曲|片头曲|片尾曲|插曲|主题歌|推广曲|宣传曲|印象曲"#)
    /// Lines checked against Bangumi per song: the cards first. Each costs up to four Bangumi requests, one at a time.
    nonisolated static let linesChecked = 2

    // MARK: Reading

    /// The screen-work lines of one encyclopedia page, cards-to-be first; 综艺, 颁奖礼 and the like are left out.
    nonisolated static func entries(_ data: Data) -> [Entry] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = (object["data"] as? [String: Any])?["blocks"] as? [[String: Any]] else { return [] }
        var lines: [String] = []
        for block in blocks {
            for creative in block["creatives"] as? [[String: Any]] ?? [] {
                guard title(creative["uiElement"]) == "影视节目" else { continue }
                for resource in creative["resources"] as? [[String: Any]] ?? [] {
                    if let line = title(resource["uiElement"]), !lines.contains(line) { lines.append(line) }
                }
            }
        }
        let read = lines.compactMap(entry)
        return read.filter { $0.role != "插曲" } + read.filter { $0.role == "插曲" }
    }
    nonisolated static func entry(_ line: String) -> Entry? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = linePattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let kindRange = Range(match.range(at: 1), in: text), let nameRange = Range(match.range(at: 2), in: text),
              let roleRange = Range(match.range(at: 3), in: text), let kind = Entry.Kind(rawValue: String(text[kindRange])) else { return nil }
        let name = String(text[nameRange]).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.count <= 80 else { return nil }
        return Entry(kind: kind, name: name, role: String(text[roleRange]))
    }
    private nonisolated static func title(_ element: Any?) -> String? {
        ((element as? [String: Any])?["mainTitle"] as? [String: Any])?["title"] as? String
    }

    /// The title without a trailing bracket that only says what it was a tie-in for: 「年轮 (电视剧《花千骨》插曲)」 →
    /// 「年轮」. The bracket is matched from the end, so one nested inside it (《太空旅客(Passengers)》) is kept together.
    nonisolated static func withoutTieInNote(_ title: String) -> String? {
        let characters = Array(title.trimmingCharacters(in: .whitespaces))
        guard let last = characters.last, last == ")" || last == "）" else { return nil }
        var depth = 0, index = characters.count - 1
        while index >= 0 {
            let c = characters[index]
            if c == ")" || c == "）" { depth += 1 } else if c == "(" || c == "（" { depth -= 1; if depth == 0 { break } }
            index -= 1
        }
        guard index > 0 else { return nil }
        let note = String(characters[index...])
        guard tieInNote.firstMatch(in: note, range: NSRange(note.startIndex..., in: note)) != nil else { return nil }
        let head = String(characters[..<index]).trimmingCharacters(in: .whitespaces)
        return head.isEmpty ? nil : head
    }

    /// The song's own keys: its title without featuring, version, edition and tie-in marks, and each part of a medley.
    /// A key of one character says nothing on its own and is left out.
    nonisolated static func keys(_ title: String) -> Set<String> {
        var titles = [title] + (withoutTieInNote(title).map { [$0] } ?? [])
        // Apple writes a Japanese title with its romanisation: 「オトノケ - Otonoke」; 网易云 and Bangumi write 「オトノケ」.
        let halves = title.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }
        if halves.count == 2, !halves[0].isEmpty, halves[0].unicodeScalars.contains(where: { !$0.isASCII }),
           !halves[1].isEmpty, halves[1].unicodeScalars.allSatisfy(\.isASCII) {
            titles += halves
        }
        var keys = Set<String>()
        for value in titles {
            for key in DatabaseTitleKeys.keys(value) {
                keys.insert(LeadMatch.norm(SongTitlePresentation(key).title)); keys.insert(LeadMatch.norm(key))
            }
        }
        return keys.filter { $0.count >= 2 }
    }

    /// Which 网易云 rows are this recording: the title, and the same credit or the same length within two seconds.
    /// Covers, karaoke and live takes are not. Rows matched by length alone count only when none carries the credit,
    /// and only when they are all one artist's (one recording on two albums): an unmarked cover of the same length by
    /// someone else is otherwise as close as the song (the store writes 「Jay Chou」, 网易云 「周杰伦」). Then the closest.
    nonisolated static func songRows(_ rows: [PlatformRecording], work: Work) -> [SongRow] {
        let wanted = keys(work.title)
        guard !wanted.isEmpty else { return [] }
        let seconds = work.catalogTrack.map { Double($0.milliseconds) / 1000 }
        let ownVersion = notTheSong.firstMatch(in: work.title, range: NSRange(work.title.startIndex..., in: work.title)) != nil
        let scored: [(rank: Int, delta: Double, row: SongRow)] = rows.compactMap { row in
            guard row.platform == .netease, !wanted.isDisjoint(with: keys(row.title)) else { return nil }
            if !ownVersion, notTheSong.firstMatch(in: row.title, range: NSRange(row.title.startIndex..., in: row.title)) != nil { return nil }
            let credited = row.artists.contains { LeadMatch.sameCreator($0, work.creator) || ScriptFold.sameCredits($0, work.creator) }
            let delta = seconds.map { abs($0 - row.seconds) }
            let sameLength = delta.map { $0 <= 2 } ?? false
            guard credited || sameLength else { return nil }
            return (credited ? 0 : 1, delta ?? .infinity, SongRow(id: row.identifier, artists: row.artists))
        }
        let best = scored.map(\.rank).min() ?? 1
        var seen = Set<String>()
        let kept = scored.filter { $0.rank == best && seen.insert($0.row.id).inserted }
        if best == 0 { return kept.prefix(2).map(\.row) }
        let artists = Set(kept.map { Set($0.row.artists.map(LeadMatch.norm)) })
        guard artists.count == 1, let closest = kept.min(by: { $0.delta < $1.delta }) else { return [] }
        return [closest.row]
    }

    /// Whether Bangumi's related-music row `name` (`nameCN`) with role `bangumiRole` is this song, for 网易云's `role`.
    /// A whole title must carry a role that can be the same thing as 网易云's (an insert song is not an opening).
    nonisolated static func lists(_ name: String, _ nameCN: String?, bangumiRole: String, song: Set<String>, role: String) -> Bool {
        guard bangumiRoles.contains(bangumiRole), let same = sameRole[role] else { return false }
        let whole = Set([LeadMatch.norm(name), LeadMatch.norm(nameCN ?? "")]).filter { !$0.isEmpty }
        if !whole.isDisjoint(with: song) {
            // A show's theme is filed as its opening by one source and its ending by the other often enough.
            let themes: Set<String> = ["片头曲", "片尾曲", "主题歌"], mainRoles: Set<String> = ["片头曲", "片尾曲", "主题曲", "主题歌"]
            return same.contains(bangumiRole) || (themes.contains(bangumiRole) && mainRoles.contains(role))
                || (bangumiRole == "插入歌" && mainRoles.contains(role))
        }
        let parts = Set(name.components(separatedBy: CharacterSet(charactersIn: "/／")).map(LeadMatch.norm).filter { $0.count >= 2 })
        guard parts.count > 1, !parts.isDisjoint(with: song) else { return false }
        return same.contains(bangumiRole)
    }
    /// The singers a Bangumi music page credits (infobox 艺术家 / アーティスト / 歌手 / 演唱).
    nonisolated static func credited(_ infobox: [[String: Any]]) -> [String] {
        var names: [String] = []
        for field in infobox where ["艺术家", "アーティスト", "歌手", "演唱", "主唱"].contains(field["key"] as? String ?? "") {
            if let value = field["value"] as? String { names.append(value) }
            for item in field["value"] as? [[String: Any]] ?? [] { if let value = item["v"] as? String { names.append(value) } }
        }
        return names.filter { !$0.isEmpty }
    }

    // MARK: Asking

    /// `known`: the catalogue's works. A Bangumi subject already in it keeps the kind it was written with (a catalogue
    /// merge refuses a snapshot that gives one work two kinds).
    func resolve(_ work: Work, known: [Work] = []) async -> DatabaseDiscoveryResult {
        guard work.isSong else { return .init() }
        var rows: [SongRow] = []
        if let recording = work.platformRecording, recording.platform == .netease { rows = [.init(id: recording.identifier, artists: recording.artists)] }
        else if let number = work.id.rawValue.split(separator: ":").last.map(String.init), work.id.rawValue.hasPrefix("netease:song:") {
            rows = [.init(id: number, artists: [work.creator])]
        } else {
            let title = DatabaseTitleKeys.keys(Self.withoutTieInNote(work.title) ?? work.title).first ?? work.title
            let query = title + " " + DiscoveryNavigation.mainCreatorName(work.creator)
            let url = PublicDatabaseHTTP.endpoint("music.163.com", "/api/search/get", ["s": query, "type": "1", "limit": "8", "offset": "0"])
            guard let found: Data = try? await http.get(url),
                  let parsed = try? DomesticMusicCatalog.parse(found, platform: .netease, detail: false) else {
                return .init(failures: ["网易云: search did not answer"])
            }
            rows = Self.songRows(parsed, work: work)
        }
        guard !rows.isEmpty else { return .init() }
        var lines: [Entry] = []
        for row in rows where UInt64(row.id) != nil {
            let page = PublicDatabaseHTTP.endpoint("music.163.com", "/api/song/play/about/block/page", ["songId": row.id])
            let data: Data = (try? await http.get(page)) ?? Data()
            for entry in Self.entries(data) where !lines.contains(entry) { lines.append(entry) }
        }
        guard !lines.isEmpty else { return .init() }
        let song = Self.keys(work.title)
        let singers = [work.creator] + rows.flatMap(\.artists)
        var result = DatabaseDiscoveryResult(), works: [Work] = [work], edges: [RelationEdge] = [], hints: [String] = []
        var confirmed = Set<Int>(), confirmedNames = Set<String>()
        var knownKinds: [String: String] = [:]
        for item in known {
            if let number = item.bangumiID { knownKinds[number] = item.kind }
            if item.id.rawValue.hasPrefix("bangumi:subject:") { knownKinds[String(item.id.rawValue.dropFirst("bangumi:subject:".count))] = item.kind }
        }
        for (index, entry) in lines.enumerated() {
            // Cancelled (the stage stopped waiting): what is confirmed so far is kept, the rest are hints.
            var found: Corroboration? = nil
            if index < Self.linesChecked, !Task.isCancelled {
                found = await corroborate(entry, song: song, singers: singers)
            }
            guard let found else {
                if !hints.contains(entry.name) { hints.append(entry.name) }
                continue
            }
            // Two lines naming one work (its opening and an insert song) are one card.
            guard confirmed.insert(found.id).inserted else { continue }
            confirmedNames.formUnion([entry.name, found.name, found.nameCN].map(LeadMatch.norm))
            guard let kind = knownKinds[String(found.id)] ?? Self.kind(found) else { continue }
            let id = WorkID(rawValue: "bangumi:subject:\(found.id)")!
            var target = Work(id: id, title: found.name, creator: "", kind: kind, art: found.image, detail: "",
                              url: "https://bgm.tv/subject/\(found.id)")
            target.bangumiID = String(found.id)
            var identity = DiscoveryIdentity(layer: Self.layer(found), canonicalTitle: found.name)
            identity.aliases = Array(Set([found.name, found.nameCN, entry.name].filter { !$0.isEmpty })).sorted()
            identity.identitySource = "https://bgm.tv/subject/\(found.id)"
            target.discovery = identity
            works.append(target)
            let role = Self.label(netease: entry.role, bangumi: found.role)
            let predicate: RelationKind = role == "片尾曲" ? .endingOf : role == "插曲" ? .usedIn : .themeMusic
            edges.append(.init(from: work.id, to: id, predicate: predicate, label: role + "出自", inverseLabel: role,
                source: .init(title: "Bangumi", detail: "网易云音乐百科：" + entry.line, url: "https://bgm.tv/subject/\(found.id)",
                              evidenceQuote: role + "出自 · " + entry.line),
                researchRoot: work.id))
        }
        hints.removeAll { confirmedNames.contains(LeadMatch.norm($0)) }
        result.snapshot = .init(works: edges.isEmpty ? [] : works, relations: edges)
        result.workHints = hints.isEmpty ? nil : hints
        result.pages = edges.map(\.source.url)
        return result
    }

    /// The Bangumi work under 网易云's name that lists this song, by this song's artist: the search's first two only. On
    /// the 66-song bench every corroborated line was the first result; going further cost a second per candidate
    /// (Bangumi is asked one request at a time) and found only works 网易云 had not named.
    private func corroborate(_ entry: Entry, song: Set<String>, singers: [String]) async -> Corroboration? {
        let types: [Int] = switch entry.kind { case .anime, .animeFilm: [2]; case .game: [4]; case .series, .webSeries, .film: [6, 2] }
        guard let body = try? JSONSerialization.data(withJSONObject: ["keyword": entry.name, "filter": ["type": types]], options: [.sortedKeys]),
              let search = try? await object(PublicDatabaseHTTP.endpoint("api.bgm.tv", "/v0/search/subjects", ["limit": "5"]), body: body) else { return nil }
        for row in (search["data"] as? [[String: Any]] ?? []).prefix(2) {
            guard !Task.isCancelled, let number = row["id"] as? Int, number > 0 else { return nil }
            let type = row["type"] as? Int ?? 0, platform = row["platform"] as? String ?? ""
            // 网易云 names a film and the search's first hit is the TV series (or the other way round): the series may
            // well list the song, but it is not the work this line is about — the line stays a hint.
            guard Self.sameScreenWork(type: type, platform: platform, entry: entry),
                  Self.kind(type: type, platform: platform) != nil else { continue }
            let raw: Data = (try? await http.get(PublicDatabaseHTTP.endpoint("api.bgm.tv", "/v0/subjects/\(number)/subjects"))) ?? Data()
            let related = (try? JSONDecoder().decode([PublicBangumiRelation].self, from: raw)) ?? []
            for music in related where music.type == 3 && Self.lists(music.name, music.name_cn, bangumiRole: music.relation ?? "", song: song, role: entry.role) {
                // An image song stands for a drama or a film's mood; on an anime or a game it is not a theme.
                if music.relation == "印象曲", type != 6 { continue }
                // The single must be this artist's: a cover or a same-titled song by someone else is not this song.
                guard !Task.isCancelled, let page = try? await object(PublicDatabaseHTTP.endpoint("api.bgm.tv", "/v0/subjects/\(music.id)")) else { return nil }
                let names = Self.credited(page["infobox"] as? [[String: Any]] ?? [])
                guard names.contains(where: { name in singers.contains { LeadMatch.sameCreator(name, $0) || ScriptFold.sameCredits(name, $0) } }) else { continue }
                return .init(id: number, name: row["name"] as? String ?? "", nameCN: row["name_cn"] as? String ?? "", type: type,
                             platform: platform,
                             image: (row["images"] as? [String: Any])?["large"] as? String ?? "", role: music.relation ?? "")
            }
        }
        return nil
    }
    private func object(_ url: URL, body: Data? = nil) async throws -> [String: Any] {
        let data: Data = try await http.get(url, body: body)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CatalogError.invalidData }
        return object
    }
    /// The kind every other writer of a Bangumi subject uses, so the same subject never arrives with two kinds (a catalogue
    /// merge refuses that whole snapshot): an anime is 动画 whether a series or a film — the film shows in its layer. A
    /// live-action subject is a film or a series by Bangumi's own platform; when that says neither, no card (never a
    /// guess from 网易云's line, which another song's line could guess the other way).
    nonisolated static func kind(type: Int, platform: String) -> String? {
        switch type {
        case 4: "游戏"
        case 2: "动画"
        case 6: isFilm(platform) ? "电影" : isSeries(platform) ? "电视剧" : nil
        default: nil
        }
    }
    nonisolated static func kind(_ found: Corroboration) -> String? { kind(type: found.type, platform: found.platform) }
    nonisolated static func layer(_ found: Corroboration) -> DiscoveryIdentity.Layer {
        switch found.type {
        case 4: .game
        case 2: isFilm(found.platform) ? .film : .tv
        default: kind(found) == "电影" ? .film : .tv
        }
    }
    /// Bangumi's platform: 「剧场版」, 「电影」 / 「TV」, 「日剧」, 「欧美剧」…; 「OVA」, 「WEB」 and the like say neither.
    nonisolated static func isFilm(_ platform: String) -> Bool {
        platform.contains("剧场") || platform.contains("电影") || platform.lowercased().contains("movie")
    }
    nonisolated static func isSeries(_ platform: String) -> Bool {
        !isFilm(platform) && (platform.contains("剧") || platform.lowercased().contains("tv"))
    }
    /// Whether a Bangumi subject can be the work 网易云's line names: not a series for a film line, not a film for a
    /// series line, a game for a game line. A platform that says neither (OVA, WEB) does not rule it out.
    nonisolated static func sameScreenWork(type: Int, platform: String, entry: Entry) -> Bool {
        switch entry.kind {
        case .film, .animeFilm: !isSeries(platform)
        case .anime, .series, .webSeries: !isFilm(platform)
        case .game: type == 4
        }
    }
    /// The card's role, never contradicting either source: Bangumi's when it is the more precise (a 主题曲 that is the
    /// ending), 网易云's when Bangumi only says 主题歌, and plain 主题曲 when one says opening and the other ending.
    nonisolated static func label(netease: String, bangumi: String) -> String {
        switch bangumi {
        case "插入歌": return "插曲"
        case "片头曲", "片尾曲":
            return netease == (bangumi == "片头曲" ? "片尾曲" : "片头曲") ? "主题曲" : bangumi
        case "主题歌": return ["片头曲", "片尾曲"].contains(netease) ? netease : "主题曲"
        default: return "主题曲"
        }
    }
}
