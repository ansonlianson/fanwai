import Foundation

/// Stage 0 (free, 0-token, bounded deadline): recovers original-language storefront metadata
/// for the exact same Apple catalog ID (e.g. CN "Become a cloud" → JP "雲になる" / "ヨルシカ" / "二人称")
/// and detects cover / jazz-standard / separate-composer works from known database facts or
/// MusicBrainz before query planning starts.
struct OriginalIdentityAnchor: Codable, Sendable, Equatable {
    var nativeTitles: [String] = []
    var nativeCreators: [String] = []
    var nativeAlbums: [String] = []
    var composers: [String] = []
    var isCoverOrStandard: Bool = false

    private actor Cache {
        private var entries: [String: OriginalIdentityAnchor] = [:]
        func get(_ key: String) -> OriginalIdentityAnchor? { entries[key] }
        func set(_ key: String, value: OriginalIdentityAnchor) {
            if entries.count >= 256 { entries.removeAll(keepingCapacity: true) }
            entries[key] = value
        }
    }
    private static let cache = Cache()

    /// Allows tests to inject a stub HTTP loader without hitting the network.
    nonisolated(unsafe) static var testLoader: (@Sendable (URL) async -> Data?)? = nil

    static func resolve(topic: ResearchTopic, knownFacts: [String] = [],
                        timeoutSeconds: Double = 1.6) async -> OriginalIdentityAnchor {
        let cacheKey = topic.id + "|" + topic.title + "|" + topic.creator
        if testLoader == nil, let hit = await cache.get(cacheKey) {
            return mergeKnownFacts(hit, topic: topic, knownFacts: knownFacts)
        }
        var anchor = mergeKnownFacts(.init(), topic: topic, knownFacts: knownFacts)
        // Skip network Stage 0 entirely when there is no Apple catalog ID or the title already
        // carries Japanese Kana (native JP storefront) so unaffected songs add 0.00s latency.
        // MusicBrainz already runs in DatabaseDiscovery and feeds `knownFacts`, so we never
        // duplicate MusicBrainz calls here.
        guard let catalog = parseAppleCatalogID(topic.id),
              !ResearchMaterials.hasKana(topic.title) else { return anchor }

        let titleHasHan = topic.title.range(of: #"\p{Han}"#, options: .regularExpression) != nil
        let creatorHasHan = topic.creator.range(of: #"\p{Han}"#, options: .regularExpression) != nil
        let checkJP = !titleHasHan || creatorHasHan
        let checkUS = titleHasHan || creatorHasHan

        let fetched: OriginalIdentityAnchor? = await MetadataDeadline.value(seconds: timeoutSeconds) {
            async let jpRow: StorefrontRow? = checkJP ? fetchStorefront(id: catalog.id, isAlbum: catalog.isAlbum, country: "jp") : nil
            async let usRow: StorefrontRow? = checkUS ? fetchStorefront(id: catalog.id, isAlbum: catalog.isAlbum, country: "us") : nil

            let (jp, us) = await (jpRow, usRow)
            var out = OriginalIdentityAnchor()
            let ownTitleKey = ResearchMaterials.normalized(topic.title)
            let ownCreatorKey = ResearchMaterials.normalized(topic.creator)
            let ownAlbumKey = ResearchMaterials.normalized(topic.album)
            var seenT = Set([ownTitleKey]), seenC = Set([ownCreatorKey]), seenA = Set([ownAlbumKey])

            // Prefer JP first when it carries Kana/Han (original Japanese release translated on CN/US store),
            // then US for original English titles translated on CN/JP stores.
            for row in [jp, us].compactMap({ $0 }) {
                if !row.title.isEmpty {
                    let k = ResearchMaterials.normalized(row.title)
                    if k.count >= 2, seenT.insert(k).inserted { out.nativeTitles.append(row.title) }
                }
                if !row.creator.isEmpty {
                    let k = ResearchMaterials.normalized(row.creator)
                    if k.count >= 2, seenC.insert(k).inserted { out.nativeCreators.append(row.creator) }
                }
                if !row.album.isEmpty {
                    let k = ResearchMaterials.normalized(row.album)
                    if k.count >= 2, seenA.insert(k).inserted { out.nativeAlbums.append(row.album) }
                }
            }
            return out
        }

        if let fetched {
            anchor.nativeTitles = deduplicated(anchor.nativeTitles + fetched.nativeTitles)
            anchor.nativeCreators = deduplicated(anchor.nativeCreators + fetched.nativeCreators)
            anchor.nativeAlbums = deduplicated(anchor.nativeAlbums + fetched.nativeAlbums)
        }
        if testLoader == nil { await cache.set(cacheKey, value: anchor) }
        return anchor
    }

    static func mergeKnownFacts(_ base: OriginalIdentityAnchor, topic: ResearchTopic, knownFacts: [String]) -> OriginalIdentityAnchor {
        var out = base
        let creatorKey = ResearchMaterials.normalized(topic.creator)
        for fact in knownFacts {
            let parts = fact.components(separatedBy: " | ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count >= 3 else { continue }
            let label = parts[1], target = parts[2]
            if ["原曲", "翻唱自", "改编自", "采样自", "原版录音"].contains(where: { label.contains($0) }) {
                out.isCoverOrStandard = true
            }
            if ["作曲", "作词", "词曲"].contains(where: { label.contains($0) }), target.count >= 2 {
                out.composers.append(target)
                let key = ResearchMaterials.normalized(target)
                if !creatorKey.isEmpty, !key.isEmpty, key != creatorKey, !creatorKey.contains(key), !key.contains(creatorKey) {
                    out.isCoverOrStandard = true
                }
            }
        }
        out.composers = deduplicated(out.composers)
        return out
    }

    static func parseAppleCatalogID(_ rawID: String) -> (id: String, isAlbum: Bool)? {
        if rawID.hasPrefix("apple:song:") {
            let id = String(rawID.dropFirst("apple:song:".count))
            return id.allSatisfy(\.isNumber) && !id.isEmpty ? (id, false) : nil
        }
        if rawID.hasPrefix("apple:album:") {
            let id = String(rawID.dropFirst("apple:album:".count))
            return id.allSatisfy(\.isNumber) && !id.isEmpty ? (id, true) : nil
        }
        return nil
    }

    private struct StorefrontRow: Sendable {
        let title: String
        let creator: String
        let album: String
    }

    private struct ITunesLookupEnvelope: Decodable {
        struct Item: Decodable {
            let trackId: Int?
            let collectionId: Int?
            let trackName: String?
            let collectionName: String?
            let artistName: String?
            let collectionArtistName: String?
        }
        let results: [Item]?
    }

    private static func fetchStorefront(id: String, isAlbum: Bool, country: String) async -> StorefrontRow? {
        guard let numericID = Int(id) else { return nil }
        let url = PublicDatabaseHTTP.endpoint("itunes.apple.com", "/lookup", ["id": id, "country": country])
        guard let data = await fetchData(url),
              let envelope = try? JSONDecoder().decode(ITunesLookupEnvelope.self, from: data),
              let rows = envelope.results else { return nil }
        if isAlbum {
            guard let row = rows.first(where: { $0.collectionId == numericID }),
                  let title = row.collectionName, !title.isEmpty else { return nil }
            return StorefrontRow(title: title, creator: row.collectionArtistName ?? row.artistName ?? "", album: title)
        } else {
            guard let row = rows.first(where: { $0.trackId == numericID }),
                  let title = row.trackName, !title.isEmpty else { return nil }
            return StorefrontRow(title: title, creator: row.artistName ?? "", album: row.collectionName ?? "")
        }
    }

    private struct MBAnchorInfo: Sendable {
        let composers: [String]
        let isCover: Bool
    }

    private struct MBSearchReply: Decodable {
        struct Recording: Decodable {
            let id: String
            let title: String?
            let score: Int?
            let video: Bool?
        }
        let recordings: [Recording]?
    }

    private struct MBRecordingDetail: Decodable {
        struct Rel: Decodable {
            let type: String?
            let attributes: [String]?
            let artist: MBArtist?
            let work: MBWork?
        }
        struct MBArtist: Decodable { let name: String? }
        struct MBWork: Decodable {
            let id: String?
            let title: String?
            let relations: [Rel]?
        }
        let relations: [Rel]?
    }

    private static func fetchMusicBrainzHint(title: String, creator: String) async -> MBAnchorInfo? {
        let cleanTitle = RecordingVersion.searchTitle(title).replacingOccurrences(of: "\"", with: "")
        let cleanArtist = creator.components(separatedBy: CharacterSet(charactersIn: ",、&＆/")).first?
            .trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: "") ?? ""
        guard cleanTitle.count >= 3, !cleanArtist.isEmpty else { return nil }
        let searchURL = PublicDatabaseHTTP.endpoint("musicbrainz.org", "/ws/2/recording/", [
            "query": "recording:\"\(cleanTitle)\" AND artist:\"\(cleanArtist)\"",
            "fmt": "json",
            "limit": "5"
        ])
        guard let searchData = await fetchData(searchURL),
              let searchReply = try? JSONDecoder().decode(MBSearchReply.self, from: searchData),
              let best = searchReply.recordings?.first(where: { ($0.score ?? 0) >= 85 && $0.video != true }) else {
            return nil
        }
        let detailURL = PublicDatabaseHTTP.endpoint("musicbrainz.org", "/ws/2/recording/" + best.id, [
            "fmt": "json",
            "inc": "work-rels+work-level-rels+artist-rels"
        ])
        guard let detailData = await fetchData(detailURL),
              let detail = try? JSONDecoder().decode(MBRecordingDetail.self, from: detailData) else {
            return nil
        }
        var composers: [String] = []
        var isCover = false
        for rel in detail.relations ?? [] {
            if rel.type == "performance" {
                if rel.attributes?.contains("cover") == true { isCover = true }
                for wrel in rel.work?.relations ?? [] {
                    if ["composer", "writer", "lyricist"].contains(wrel.type ?? ""), let name = wrel.artist?.name, !name.isEmpty {
                        composers.append(name)
                    }
                }
            } else if ["composer", "writer"].contains(rel.type ?? ""), let name = rel.artist?.name, !name.isEmpty {
                composers.append(name)
            }
        }
        return MBAnchorInfo(composers: deduplicated(composers), isCover: isCover)
    }

    private static func fetchData(_ url: URL) async -> Data? {
        if let testLoader { return await testLoader(url) }
        return try? await PublicDatabaseHTTP.shared.get(url)
    }

    private static func deduplicated(_ items: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = ResearchMaterials.normalized(trimmed)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }
}
