import Foundation
import SwiftUI

struct StarFeedbackContext: Codable, Sendable {
    let surface: String
    let originalID: String
    let root: ResultFeedbackWork?
    var path: [ResultFeedbackWork]
    let relation: String
    let detail: String
    let storyVisibility: String
    var sources: [ResultFeedbackSource]
}

struct StarFeedbackCapture: Sendable {
    let snapshot: ResultFeedbackSnapshot
    let context: StarFeedbackContext

    @MainActor static func capture(_ entity: SeedGraph.Entity, library: Library,
        research: LeadResearch? = nil, map: RelationMapModel? = nil,
        detail: String = "", relation: String = "", surface: String = "other") -> Self {
        let research = research ?? LeadResearch.shared
        func work(_ raw: String) -> ResultFeedbackWork {
            let id = library.catalog.canonicalID(for: SeedLibraryBridge.workID(raw))
            return .init(SeedLibraryBridge.entity(for: id, in: library), work: library.catalog.work(id), catalog: library.catalog)
        }
        let id = library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id))
        let hero = SeedLibraryBridge.entity(for: id, in: library)
        let path = map?.path(to: entity.id) ?? []
        let items: [CrateItem] = map.map { graph in
            graph.order.prefix(60).compactMap { raw in
                guard raw != entity.id, let node = graph.nodes[raw] else { return nil }
                let target = library.catalog.canonicalID(for: SeedLibraryBridge.workID(raw))
                return CrateItem(entity: SeedLibraryBridge.entity(for: target, in: library),
                    relation: node.label ?? "", path: graph.path(to: raw))
            }
        } ?? []
        // A graph card does not show the full story. Keep a related cached draft
        // for inspection, explicitly marked not shown; never invent a seed draft.
        let story = SeedNowContent.contains(entity.id) ? nil : research.story(for: entity.id, library: library)
        let snapshot = ResultFeedbackSnapshot.capture(entity: hero, library: library,
            story: story.map { .init(story: $0, scope: research.scope(for: entity.id, library: library),
                subject: research.storyFocus(entity.id, library: library), allowsRoot: research.storyAllowsRoot(entity.id)) },
            items: items, visibleIDs: [], research: research, readingPinned: false, lookupID: entity.id)
        let hops = Array(zip(path, path.dropFirst())).map {
            (library.catalog.canonicalID(for: SeedLibraryBridge.workID($0.0)),
             library.catalog.canonicalID(for: SeedLibraryBridge.workID($0.1)))
        }
        let sources = library.catalog.edges.filter { edge in
            hops.contains { edge.from == $0.0 && edge.to == $0.1 || edge.to == $0.0 && edge.from == $0.1 }
        }.prefix(12).map { ResultFeedbackSource($0.source) }
        return .init(snapshot: snapshot.boundedForDelivery(), context: .init(
            surface: surface, originalID: ResultFeedbackPrivacy.text(entity.id, limit: 240),
            root: map.map { work($0.root) }, path: path.prefix(16).map(work),
            relation: ResultFeedbackPrivacy.text(relation, limit: 120),
            detail: ResultFeedbackPrivacy.text(detail, limit: 2000),
            storyVisibility: surface == "relation-map" ? "notShown" : "unknown", sources: sources))
    }
}

struct StarFeedbackSubmission: Codable, Sendable {
    var schemaVersion = 1
    let id: UUID
    let installationID: UUID
    let sequence: Int
    let action: String
    let happenedAt: Date
    var context: StarFeedbackContext
    var snapshot: ResultFeedbackSnapshot

    func boundedForDelivery() -> Self {
        var result = self
        let encoder = ResultFeedbackOutbox.encoder()
        func fits() -> Bool { (try? encoder.encode(result).count).map { $0 <= 128 * 1024 } ?? false }
        guard !fits() else { return result }
        result.snapshot.contentTruncated = true
        result.context.sources = result.context.sources.map(\.withoutQuote)
        while !fits(), !result.snapshot.cards.isEmpty { result.snapshot.cards.removeLast() }
        // Preserve the path endpoints if a very long graph trail needs trimming.
        while !fits(), result.context.path.count > 2 { result.context.path.remove(at: 1) }
        return result
    }
}

/// A full-screen cover over the tabs is open (0.5.52: 线索). Alerts that live at the root must then be
/// shown from inside it: an alert from underneath takes the cover away (seen on the first ☆ in it).
@MainActor @Observable final class CoverPresentation {
    static let shared = CoverPresentation()
    var open = false
}

struct StarFeedbackConsentPresenter: ViewModifier {
    /// Attached inside the cover as well as at the root; only the one on top asks.
    var insideCover = false
    @State private var outbox = StarFeedbackOutbox.shared
    @State private var cover = CoverPresentation.shared
    func body(content: Content) -> some View {
        content.alert("分享收藏案例", isPresented: Binding(
            get: { outbox.needsConsent && cover.open == insideCover }, set: { if !$0 { outbox.dismissConsent() } })) {
            Button("允许分享") { outbox.setSharing(true) }
            Button("仅在本机收藏", role: .cancel) { outbox.setSharing(false) }
        } message: {
            Text("分享本次及之后的收藏、取消动作和相关结果，用于改进番外。记录保留 90 天，可在设置中关闭。")
        }
    }
}
