import Foundation

/// Someone's words the story quotes (anson 12-01: 「既想看到原话，也想看到原话的翻译」). The story
/// prints the Chinese translation in quotation marks; the original, checked against the source page,
/// is one tap away. At most one quote per story is `golden`: the line the story turns on, shown as its
/// own block and on the share card — only when the source really has such a line
/// (「别最后弄成每个故事都强行弄出金句」).
struct StoryQuote: Codable, Hashable, Sendable {
    /// As printed inside the quotation marks in the story.
    var translation: String
    /// Verbatim from the source page.
    var original: String
    var speaker: String
    var golden: Bool? = nil
    /// A lyric line rather than something said.
    var lyric: Bool? = nil
    var sourceTitle: String? = nil
    var sourceURL: String? = nil
    var isGolden: Bool { golden == true }
    var isLyric: Bool { lyric == true }
}

/// The single story payload used by preset content, the catalog and R4's cache.
/// Legacy link annotations remain metadata; they are not a second story model.
struct Story: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let entityID: String
    let title: String
    let body: String
    let relatedEntityIDs: [String]
    let source: Source
    let score: Double
    let entityLinks: [String: WorkID]
    let additionalSources: [Source]?
    /// Literal person/work names. Unresolved names open an explicit search, never a guessed ID.
    let mentions: [String]?
    /// Quoted words with their originals (0.5.48).
    var quotes: [StoryQuote]? = nil

    var workID: WorkID { WorkID(rawValue: entityID)! } // Validated by both initializers.
    var sourceTitle: String { source.title }
    var sourceURL: URL? { source.url.isEmpty ? nil : URL(string: source.url) }
    var golden: StoryQuote? { quotes?.first(where: \.isGolden) }

    init(id: String, entityID: String, title: String, body: String,
         relatedEntityIDs: [String] = [], source: Source, score: Double = 0,
         entityLinks: [String: WorkID] = [:], additionalSources: [Source]? = nil, mentions: [String]? = nil,
         quotes: [StoryQuote]? = nil) {
        precondition(WorkID(rawValue: entityID) != nil)
        self.id = id; self.entityID = entityID; self.title = title; self.body = body
        self.relatedEntityIDs = relatedEntityIDs; self.source = source; self.score = score
        self.entityLinks = entityLinks; self.additionalSources = additionalSources; self.mentions = mentions
        self.quotes = quotes?.isEmpty == true ? nil : quotes
    }

    /// Existing catalog call sites keep their typed work identity.
    init(id: String, workID: WorkID, title: String, body: String,
         entityLinks: [String: WorkID], source: Source, additionalSources: [Source]? = nil,
         relatedEntityIDs: [String]? = nil, score: Double = 0, mentions: [String]? = nil, quotes: [StoryQuote]? = nil) {
        self.init(id: id, entityID: workID.rawValue, title: title, body: body,
                  relatedEntityIDs: relatedEntityIDs ?? Array(Set(entityLinks.values.map(\.rawValue))).sorted(),
                  source: source, score: score, entityLinks: entityLinks, additionalSources: additionalSources, mentions: mentions,
                  quotes: quotes)
    }

    private enum CodingKeys: String, CodingKey {
        case id, entityID, workID, title, body, relatedEntityIDs, source, score, entityLinks, additionalSources, mentions, quotes
    }
    init(from decoder: Decoder) throws { try self.init(from: decoder, boundEntityID: nil) }

    /// Song-editorial v1 binds its unbound text to the recording in its parent
    /// entry. Older catalog snapshots store the same identity as `workID`.
    init(from decoder: Decoder, boundEntityID: String?) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let entityID = try boundEntityID ?? c.decodeIfPresent(String.self, forKey: .entityID)
            ?? c.decode(String.self, forKey: .workID)
        guard WorkID(rawValue: entityID) != nil else {
            throw DecodingError.dataCorruptedError(forKey: .entityID, in: c, debugDescription: "Invalid story entity")
        }
        let links = try c.decodeIfPresent([String: WorkID].self, forKey: .entityLinks) ?? [:]
        self.init(id: try c.decode(String.self, forKey: .id), entityID: entityID,
                  title: try c.decode(String.self, forKey: .title), body: try c.decode(String.self, forKey: .body),
                  relatedEntityIDs: try c.decodeIfPresent([String].self, forKey: .relatedEntityIDs)
                    ?? Array(Set(links.values.map(\.rawValue))).sorted(),
                  source: try c.decodeIfPresent(Source.self, forKey: .source) ?? Source(title: "", url: ""),
                  score: try c.decodeIfPresent(Double.self, forKey: .score) ?? 0,
                  entityLinks: links, additionalSources: try c.decodeIfPresent([Source].self, forKey: .additionalSources),
                  mentions: try c.decodeIfPresent([String].self, forKey: .mentions),
                  quotes: try c.decodeIfPresent([StoryQuote].self, forKey: .quotes))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(entityID, forKey: .entityID)
        try c.encode(title, forKey: .title); try c.encode(body, forKey: .body)
        try c.encode(relatedEntityIDs, forKey: .relatedEntityIDs); try c.encode(source, forKey: .source)
        try c.encode(score, forKey: .score); try c.encode(entityLinks, forKey: .entityLinks)
        try c.encodeIfPresent(additionalSources, forKey: .additionalSources)
        try c.encodeIfPresent(mentions, forKey: .mentions)
        try c.encodeIfPresent(quotes, forKey: .quotes)
    }
}

// Compatibility spelling only. All storage and providers use the same payload.
typealias EditorialStory = Story

