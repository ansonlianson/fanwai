import SwiftUI

/// Existing identity typography, with ordinary navigation rather than a crate zoom.
struct DiscoveryContextRow: View {
    let entityID: String
    var onOpen: (StoryTextLinks.Target) -> Void
    @Environment(Library.self) private var library
    static func text(entityID: String, catalog: CatalogStore) -> (String, StoryTextLinks.Target)? {
        guard let context = DiscoveryNavigation.context(from: entityID, catalog: catalog, provider: nil) else { return nil }
        let current = catalog.work(catalog.canonicalID(for: SeedLibraryBridge.workID(entityID)))
        let sameName = DiscoveryNavigation.sameTitle(current, context.work)
        let text = context.isMembership ? "属于" + DiscoveryPathPresentation.quoted(context.work.title)
            : !sameName ? "演奏" + DiscoveryPathPresentation.quoted(context.work.title) + (context.otherVersions > 0 ? " · 另有 \(context.otherVersions) 个版本" : "")
            : context.otherVersions > 0 ? "另有 \(context.otherVersions) 个版本" : ""
        guard !text.isEmpty else { return nil }
        return (text, .init(name: context.work.title, entityID: context.work.id.rawValue))
    }

    var body: some View {
        if let (text, target) = Self.text(entityID: entityID, catalog: library.catalog) {
            Button { onOpen(target) } label: {
                HStack(spacing: 4) { Text(text); Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium)) }
            }.buttonStyle(.plain)
            .font(.system(size: 12)).foregroundStyle(ArtworkPalette.tx3)
            .lineLimit(1).truncationMode(.middle).accessibilityIdentifier("discovery-context")
        }
    }
}
