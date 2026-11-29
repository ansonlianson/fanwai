import SwiftUI
import UIKit

struct SharePreview: View {
    let content: ShareContent
    @Environment(\.dismiss) private var dismiss
    @State private var storyStyle = StoryShareStyle.paper
    @State private var relationStyle = RelationShareStyle.map
    @State private var extensionIndex: Int?
    @State private var images: [String: UIImage] = [:]
    @State private var image: UIImage?
    @State private var activity: ShareImageActivity?

    private var renderKey: String { storyStyle.rawValue + relationStyle.rawValue + String(extensionIndex ?? -1) }
    private var title: String { if case .story = content { "分享故事" } else { "分享关联" } }
    private var imageDescription: String {
        switch content {
        case .story(let story): return [story.work.title, story.work.creator, story.excerpt, story.source.title].joined(separator: "，")
        case .relation(let relation):
            let route = relationStyle == .map ? extensionIndex.flatMap { relation.extensions.indices.contains($0) ? relation.extensions[$0] : nil } ?? relation.pair : relation.pair
            return route.works.map(\.title).joined(separator: " → ") + "，" + route.connections.map(\.label).joined(separator: "，")
        }
    }
    var body: some View {
        ZStack {
            ShopLampHalo()
            ScrollView {
                VStack(spacing: 18) {
                    HStack {
                        Text(title).font(.system(size: 16, weight: .semibold))
                        Spacer()
                        ShopSheetCloseButton(identifier: "share-close") { dismiss() }
                    }.padding(.top, 18)
                    switch content {
                    case .story:
                        Picker("样式", selection: $storyStyle) {
                            ForEach(StoryShareStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).accessibilityIdentifier("share-story-style")
                    case .relation(let snapshot):
                        Picker("样式", selection: $relationStyle) {
                            ForEach(RelationShareStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).accessibilityIdentifier("share-relation-style")
                        if relationStyle == .map, !snapshot.extensions.isEmpty {
                            Picker("延伸", selection: $extensionIndex) {
                                Text("两件作品").tag(Int?.none)
                                ForEach(Array(snapshot.extensions.enumerated()), id: \.offset) { index, route in
                                    Text(route.title).tag(Optional(index))
                                }
                            }.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .trailing)
                                .accessibilityIdentifier("share-extension")
                        }
                    }
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .clipShape(.rect(cornerRadius: 4))
                            .accessibilityLabel(title).accessibilityValue(imageDescription).accessibilityIdentifier("share-card-preview")
                    } else { ProgressView().frame(minHeight: 350).accessibilityIdentifier("share-preparing") }
                }.frame(maxWidth: 450).padding(.horizontal, 18).padding(.bottom, 12).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .safeAreaInset(edge: .bottom) {
                Button { if let image { activity = .init(image: image) } } label: {
                    Label("分享", systemImage: "square.and.arrow.up").font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                }.buttonStyle(.glassProminent).tint(FanwaiPalette.paperTop)
                    .foregroundStyle(FanwaiPalette.paperInk)
                    .disabled(image == nil).accessibilityIdentifier("share-export")
                    .frame(maxWidth: 450).padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 6).frame(maxWidth: .infinity)
            }
        }.foregroundStyle(FanwaiPalette.ink).preferredColorScheme(.dark).tint(FanwaiPalette.cobalt)
            .presentationDetents([.large]).presentationDragIndicator(.visible)
            .task(id: renderKey) { await prepare() }
            .sheet(item: $activity) { ShareActivityController(image: $0.image) }
    }
    private func prepare() async {
        image = nil
        let needed: [ShareWork]
        switch content {
        case .story(let story): needed = [story.work]
        case .relation(let relation):
            let route = extensionIndex.flatMap { relation.extensions.indices.contains($0) ? relation.extensions[$0] : nil } ?? relation.pair
            needed = route.works + relation.surroundings
        }
        let known = Set(images.keys)
        let loaded = await withTaskGroup(of: LoadedShareArtwork.self, returning: [LoadedShareArtwork].self) { group in
            var seen = Set<String>()
            for work in needed where !known.contains(work.id) && seen.insert(work.id).inserted {
                group.addTask { await Self.loadArtwork(work) }
            }
            var result: [LoadedShareArtwork] = []
            for await item in group { result.append(item) }
            return result
        }
        guard !Task.isCancelled else { return }
        for item in loaded { if let value = item.image { images[item.id] = value } }
        switch content {
        case .story(let story): image = ShareCardRenderer.story(story, style: storyStyle, artwork: images[story.work.id])
        case .relation(let relation): image = ShareCardRenderer.relation(relation, style: relationStyle, extensionIndex: extensionIndex, images: images)
        }
    }
    @MainActor private static func loadArtwork(_ work: ShareWork) async -> LoadedShareArtwork {
        let presentation = ArtworkPresentation()
        await presentation.load(work.artwork, for: work.id)
        return LoadedShareArtwork(id: work.id, image: presentation.image(for: work.id, source: work.artwork))
    }
}

private struct LoadedShareArtwork: @unchecked Sendable { let id: String; let image: UIImage? }
private struct ShareImageActivity: Identifiable { let id = UUID(); let image: UIImage }

struct ShareActivityController: UIViewControllerRepresentable {
    let image: UIImage
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [image], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
