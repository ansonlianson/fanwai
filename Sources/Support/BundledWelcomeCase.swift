import Foundation

/// The existing 海街diary lookup, kept locally for an otherwise empty first visit.
/// It is browsing content, never an observation of the user's music player.
@MainActor enum BundledWelcomeCase {
    private struct Payload: Decodable {
        let version: Int
        let rootID: String
        let catalog: CatalogSnapshot
        let reports: [String: LeadReport]
    }
    private static let payload: Payload? = {
        guard let url = Bundle.main.url(forResource: "welcome-umimachi", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode(Payload.self, from: data), result.version == 1 else { return nil }
        return result
    }()
    static var entity: SeedGraph.Entity? {
        guard let payload, let work = payload.catalog.works.first(where: { $0.id.rawValue == payload.rootID }) else { return nil }
        return .init(id: work.id.rawValue, kind: .song, title: work.title, subtitle: work.creator,
                     artworkAsset: work.art, fallbackGlyph: nil, hook: "", actions: [])
    }
    static func installMissing(in catalog: CatalogStore) {
        guard let payload else { return }
        let works = payload.catalog.works.filter { catalog.works[catalog.canonicalID(for: $0.id)] == nil }
        let knownEdges = Set(catalog.edges.map(\.id))
        let edges = payload.catalog.relations.filter { !knownEdges.contains($0.id) }
        guard !works.isEmpty || !edges.isEmpty else { return }
        try? catalog.merge(.init(works: works, relations: edges), persist: false)
    }
    static func report(for id: String) -> LeadReport? {
        guard let payload, payload.catalog.works.contains(where: { $0.id.rawValue == id }) else { return nil }
        return payload.reports[id] ?? .init(leads: [], story: nil, fetchedAt: .distantPast, seconds: 0, relations: [])
    }
}
