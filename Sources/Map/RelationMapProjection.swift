import Foundation

/// The song and the catalogue determine its leads. The set of open nodes additionally
/// determines the drawing. Neither changes when a finger moves the camera.
@MainActor final class RelationMapProjection {
    struct Drawing {
        let graph: SeedGraph
        let entities: [String: SeedGraph.Entity]
        let captions: [String: DiscoveryNavigation.MapCaption]
        let pathLabels: [String: String]
        let relations: [String: String]
    }
    private var root: String?
    private weak var catalog: CatalogStore?
    private var revision = -1
    private var leads: [Lead] = []
    private var order: [String] = []
    private var drawing: Drawing?

    func value(root: String, order: [String], in library: Library) -> Drawing {
        let source = library.catalog
        if self.root != root || catalog !== source || revision != source.revision {
            self.root = root
            catalog = source
            revision = source.revision
            leads = DiscoveryNavigation.leads(from: root, catalog: source, known: [:], provider: nil)
            drawing = nil
        }
        if self.order == order, let drawing { return drawing }
        let graph = PublicCrateInventory.leadGraph(root: root, expanding: order, library: library, knownLeads: leads)
        var entityMap = Dictionary(graph.entities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in order where entityMap[id] == nil {
            if let looked = RelationMapView.lookup(id, dynamic: true, library: library) {
                entityMap[id] = looked
            }
        }
        let result = Drawing(graph: graph, entities: entityMap,
                             captions: DiscoveryNavigation.mapCaptions(root: root, ids: order, catalog: source),
                             pathLabels: Dictionary(leads.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first }),
                             relations: Self.labels(in: graph))
        self.order = order
        drawing = result
        return result
    }

    static func labels(in graph: SeedGraph) -> [String: String] {
        Dictionary(graph.relations.map { ($0.from + "|" + $0.to, $0.label) }, uniquingKeysWith: { first, _ in first })
    }

    static let seed: Drawing = {
        let graph = SeedNowContent.connectionGraph
        let entities = Dictionary(graph.entities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Drawing(graph: graph, entities: entities, captions: [:], pathLabels: [:], relations: labels(in: graph))
    }()
}
