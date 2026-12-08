import Foundation

/// Sharing owns values, never the currently playing track or a live map model.
struct ShareWork: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let creator: String
    let kind: SeedGraph.Kind
    let kindName: String
    let detail: String
    let artwork: String?
}

struct ShareConnection: Equatable, Sendable {
    let from: String
    let to: String
    let label: String
    let source: Source?
}

struct ShareRoute: Identifiable, Equatable, Sendable {
    let works: [ShareWork]
    let connections: [ShareConnection]
    var id: String { works.map(\.id).joined(separator: "|") + connections.map(\.label).joined(separator: "|") }
    var title: String { works.map(\.title).joined(separator: " → ") }
}

enum StoryShareBlock: Equatable, Sendable {
    case prose(String, quotedRanges: [NSRange] = [])
    case quote(text: String, translation: String?, attribution: String?, isLyric: Bool)
}

struct StoryShareSelection {
    let text: String
    var blocks: [StoryShareBlock] = []
}

struct StoryShareSnapshot: Equatable, Sendable {
    let work: ShareWork
    let storyID: String
    let excerpt: String
    let source: Source
    let additionalSources: [Source]
    /// When the excerpt is someone's translated words (0.5.48 golden line): the original and who said it.
    var original: String? = nil
    var speaker: String? = nil
    var quoteSource: String? = nil
    /// Structured blocks when a selection spans narrative prose, inline quotes, and/or opened original glosses.
    var blocks: [StoryShareBlock] = []

    /// UIKit selection ranges index the displayed UTF-16 string, not raw Markdown.
    static func excerpt(in displayed: String, range: NSRange) -> String? {
        guard range.length > 0, let range = Range(range, in: displayed) else { return nil }
        // An inline 原文 mark after a quote is an attachment character, never part of the words.
        let text = String(displayed[range]).replacingOccurrences(of: "\u{FFFC}", with: "")
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }
}

struct RelationShareSnapshot: Equatable, Sendable {
    let pair: ShareRoute
    let extensions: [ShareRoute]
    let surroundings: [ShareWork]
    let surroundingConnections: [ShareConnection]
    /// 0.5.51: the whole way the reader walked, when every step of it is a real edge; the pair otherwise.
    var walked: ShareRoute? = nil
    var path: ShareRoute { walked ?? pair }
}

enum ShareContent: Identifiable {
    case story(StoryShareSnapshot)
    case relation(RelationShareSnapshot)
    var id: String {
        switch self {
        case .story(let story): "story|" + story.work.id + "|" + story.storyID + "|" + story.excerpt
        case .relation(let relation): "relation|" + relation.pair.id
        }
    }
    var works: [ShareWork] {
        switch self {
        case .story(let story): [story.work]
        case .relation(let relation):
            (relation.pair.works + relation.extensions.flatMap(\.works) + relation.surroundings)
                .reduce(into: [ShareWork]()) { result, work in if !result.contains(where: { $0.id == work.id }) { result.append(work) } }
        }
    }
}

@MainActor enum ShareCapture {
    static func work(_ raw: String, library: Library) -> ShareWork? {
        work(id: SeedLibraryBridge.workID(raw), library: library)
    }
    private static func work(id rawID: WorkID, library: Library) -> ShareWork? {
        let id = library.catalog.canonicalID(for: rawID)
        let seed = SeedNowContent.connectionGraph.entities.first {
            library.catalog.canonicalID(for: SeedLibraryBridge.workID($0.id)) == id
        }
        guard let item = library.catalog.works[id] else {
            return seed.map { .init(id: id.rawValue, title: $0.title, creator: $0.subtitle, kind: $0.kind,
                kindName: kindName($0.kind), detail: "", artwork: $0.artworkAsset) }
        }
        let entity = SeedLibraryBridge.entity(for: id, in: library)
        // A seed's local artwork is the same one its on-screen object uses.
        let observed = entity.artworkAsset.flatMap { $0.hasPrefix("observed-cover-") ? $0 : nil }
        let artwork = observed ?? ArtworkLocation.displayValue(for: item, catalog: library.catalog) ?? entity.artworkAsset
        return .init(id: id.rawValue, title: entity.title, creator: item.creator.isEmpty ? entity.subtitle : item.creator,
                     kind: entity.kind, kindName: DiscoveryPathPresentation.typeName(item), detail: item.detail, artwork: artwork)
    }
    static func kindName(_ kind: SeedGraph.Kind) -> String {
        switch kind {
        case .song: "歌曲"; case .album: "专辑"; case .film: "电影"; case .tv: "剧集"
        case .book: "书籍"; case .manga: "漫画"; case .person, .group: "创作者"; case .game: "游戏"; case .video: "影像"
        }
    }
    /// The sleeve belongs to the open page. An article can discuss a different album or artist.
    static func sleeve(for page: SeedGraph.Entity) -> ShareWork {
        .init(id: SeedLibraryBridge.workID(page.id).rawValue, title: page.title, creator: page.subtitle,
              kind: page.kind, kindName: kindName(page.kind), detail: "", artwork: page.artworkAsset)
    }

    static func storyOwner(_ story: Story, library: Library) -> ShareWork? {
        let raw = story.entityID
        // A stored WorkID can also be a seed alias (e.g. the Animenz video).
        if let id = WorkID(rawValue: raw), library.catalog.works[library.catalog.canonicalID(for: id)] != nil {
            return work(id: id, library: library)
        }
        return work(raw, library: library)
    }

    static func story(_ story: Story, readingWork: ShareWork?, excerpt: String) -> ShareContent? {
        self.story(story, readingWork: readingWork, excerpt: StoryShareSelection(text: excerpt))
    }

    static func story(_ story: Story, readingWork: ShareWork?, excerpt: StoryShareSelection) -> ShareContent? {
        guard let readingWork, !excerpt.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var snapshot = StoryShareSnapshot(work: readingWork, storyID: story.id, excerpt: excerpt.text,
                                          source: story.source, additionalSources: story.additionalSources ?? [],
                                          blocks: excerpt.blocks)
        // Preserve the original-language companion for an entire translated quotation.
        let marks = CharacterSet(charactersIn: "“”「」『』\"。，").union(.whitespacesAndNewlines)
        let selected = excerpt.text.trimmingCharacters(in: marks)
        if !selected.isEmpty, let quote = story.quotes?.first(where: {
            !$0.isLyric && StoryTextPresentation.clean($0.translation).trimmingCharacters(in: marks) == selected
        }) {
            snapshot.original = quote.original
            snapshot.speaker = quote.speaker
            snapshot.quoteSource = quote.sourceTitle
        }
        return .story(snapshot)
    }

    /// The golden line as a card: translation large, the original under it, who said it.
    static func golden(_ story: Story, quote: StoryQuote, readingWork: ShareWork?) -> ShareContent? {
        guard let readingWork else { return nil }
        let source = quote.sourceURL.map { Source(title: quote.sourceTitle ?? story.source.title, url: $0) } ?? story.source
        return .story(.init(work: readingWork, storyID: story.id, excerpt: quote.translation, source: source,
                            additionalSources: story.additionalSources ?? [], original: quote.original, speaker: quote.speaker, quoteSource: quote.sourceTitle))
    }

    /// A navigation path is only a proposal. Validate every adjacent pair against facts.
    static func route(_ path: [String], library: Library) -> ShareRoute? {
        route(ids: path.map(SeedLibraryBridge.workID), library: library)
    }
    static func route(ids: [WorkID], library: Library) -> ShareRoute? {
        let works = ids.compactMap { work(id: $0, library: library) }
        guard works.count == ids.count, works.count >= 2, Set(works.map(\.id)).count == works.count else { return nil }
        let connections = zip(works, works.dropFirst()).compactMap { a, b in
            connection(WorkID(rawValue: a.id)!, WorkID(rawValue: b.id)!, library: library)
        }
        guard connections.count == works.count - 1 else { return nil }
        return .init(works: works, connections: connections)
    }

    private static func connection(_ a: WorkID, _ b: WorkID, library: Library) -> ShareConnection? {
        let catalog = library.catalog, from = catalog.canonicalID(for: a), to = catalog.canonicalID(for: b)
        guard from != to else { return nil }
        if let edge = PublicCrateInventory.directEdges(from, catalog: catalog).first(where: {
            catalog.canonicalID(for: $0.other(than: from)) == to
        }) {
            return .init(from: from.rawValue, to: to.rawValue,
                         label: DiscoveryPathPresentation.directLabel(edge, from: from, catalog: catalog), source: edge.source)
        }
        // Authored preset relations are directional. Never invent a reverse label,
        // or turn a preset's `via` projection into a direct edge.
        let preset = SeedNowContent.connectionGraph.relations
        let stored = catalog.relations(touching: from).first { catalog.canonicalID(for: $0.other(than: from)) == to }
        if let edge = preset.first(where: {
            catalog.canonicalID(for: SeedLibraryBridge.workID($0.via ?? $0.from)) == from &&
            catalog.canonicalID(for: SeedLibraryBridge.workID($0.to)) == to
        }) { return .init(from: from.rawValue, to: to.rawValue, label: edge.label, source: stored?.source) }
        if let stored, preset.contains(where: {
            catalog.canonicalID(for: SeedLibraryBridge.workID($0.via ?? $0.from)) == to &&
            catalog.canonicalID(for: SeedLibraryBridge.workID($0.to)) == from
        }) { return .init(from: from.rawValue, to: to.rawValue, label: stored.label(from: from), source: stored.source) }
        return nil
    }

    static func relation(path: [String], library: Library) -> ShareContent? {
        relation(ids: path.map(SeedLibraryBridge.workID), library: library)
    }
    static func relation(ids: [WorkID], library: Library) -> ShareContent? {
        // Even when the browsing route is stale, its final real edge may still be shared.
        guard ids.count >= 2, let pair = route(ids: Array(ids.suffix(2)), library: library) else { return nil }
        var extensions: [ShareRoute] = []
        var walked: ShareRoute?
        if ids.count > 2, let full = route(ids: ids, library: library) { extensions.append(full); walked = full }
        let graph = SeedNowContent.connectionGraph
        func neighbors(_ work: ShareWork) -> [WorkID] {
            let id = WorkID(rawValue: work.id)!
            let live = PublicCrateInventory.directEdges(id, catalog: library.catalog).map { $0.other(than: id) }
            let seeds = graph.relations.filter {
                library.catalog.canonicalID(for: SeedLibraryBridge.workID($0.via ?? $0.from)).rawValue == work.id
            }.map { SeedLibraryBridge.workID($0.to) }
            return live + seeds
        }
        // The extension starts at this pair, follows real edges, and never loops.
        for candidate in neighbors(pair.works[1]) {
            if let extended = route(ids: pair.works.map { WorkID(rawValue: $0.id)! } + [candidate], library: library),
               !extensions.contains(where: { $0.id == extended.id }) { extensions.append(extended) }
        }
        let lit = Set(pair.works.map(\.id)), candidates = pair.works.flatMap(neighbors)
        var surroundings: [ShareWork] = [], edges: [ShareConnection] = []
        for raw in candidates {
            guard let next = work(id: raw, library: library), !lit.contains(next.id), !surroundings.contains(where: { $0.id == next.id }) else { continue }
            let links = pair.works.compactMap { connection(WorkID(rawValue: $0.id)!, WorkID(rawValue: next.id)!, library: library) }
            guard !links.isEmpty else { continue }
            surroundings.append(next); edges += links
            if surroundings.count == 5 { break }
        }
        return .relation(.init(pair: pair, extensions: extensions, surroundings: surroundings, surroundingConnections: edges, walked: walked))
    }
    static func canShare(path: [String], library: Library) -> Bool {
        canShare(ids: path.map(SeedLibraryBridge.workID), library: library)
    }
    static func canShare(ids: [WorkID], library: Library) -> Bool {
        guard ids.count >= 2 else { return false }
        let pair = Array(ids.suffix(2))
        return connection(pair[0], pair[1], library: library) != nil
    }
}
