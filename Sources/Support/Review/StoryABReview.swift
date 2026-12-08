#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Simulator review for whole stories from the live A/B (12-01 round 3: anson asked for before/after
/// device screenshots of complete stories). The UI test passes one story as JSON in `STORY_AB`; it is
/// drawn with the same header, `StoryQuotedBody` and source line as the full reading page.
struct StoryABReview: View {
    struct Item: Codable {
        struct Quote: Codable { let translation: String; let original: String; let speaker: String; var golden: Bool?; var lyric: Bool?; var sourceTitle: String? }
        let slug: String
        let title: String
        let artist: String
        let story: String
        let source: String
        let sourceURL: String
        var context: String?
        var scope: String?
        var quotes: [Quote]?
    }
    static let article = WorldReview.enabled ? ProcessInfo.processInfo.environment["STORY_AB"].flatMap { try? JSONDecoder().decode(Item.self, from: Data($0.utf8)) } : nil
    @State private var sharing: ShareContent?
    private let item: Item? = ProcessInfo.processInfo.environment["STORY_AB"].flatMap { try? JSONDecoder().decode(Item.self, from: Data($0.utf8)) }
    private var story: Story? {
        guard let item else { return nil }
        let quotes = item.quotes?.map { StoryQuote(translation: $0.translation, original: $0.original, speaker: $0.speaker,
                                                   golden: $0.golden, lyric: $0.lyric, sourceTitle: $0.sourceTitle) }
        return Story(id: "review-" + item.slug, entityID: "review:" + item.slug, title: "", body: item.story,
                     source: Source(title: item.source, url: item.sourceURL), quotes: quotes)
    }
    private var work: ShareWork? {
        item.map { ShareWork(id: "review:" + $0.slug, title: $0.title, creator: $0.artist, kind: .song, kindName: "歌曲", detail: "", artwork: "") }
    }
    var body: some View {
        ScrollView {
            if let item, let story {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.system(size: 22, weight: .semibold)).foregroundStyle(ArtworkPalette.tx).lineLimit(2)
                        Text(item.artist + " · 录音").font(.system(size: 13)).foregroundStyle(ArtworkPalette.tx2).lineLimit(2)
                    }
                    StoryQuotedBody(story: story, links: StoryTextLinks(story: story), size: 17, onName: { _ in }, onShare: { excerpt in
                        sharing = ShareCapture.story(story, readingWork: work, excerpt: excerpt)
                    }, onShareGolden: { quote in sharing = ShareCapture.golden(story, quote: quote, readingWork: work) })
                    .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    HStack(spacing: 6) {
                        Text("原文 · " + item.source).lineLimit(2)
                        Image(systemName: "arrow.up.right").font(.system(size: 11))
                    }.font(.system(size: 14)).foregroundStyle(Color(red: 0.93, green: 0.79, blue: 0.57))
                }
                .padding(.horizontal, 24).padding(.top, 64).padding(.bottom, 80)
                .accessibilityElement(children: .contain).accessibilityIdentifier("story-ab-page")
            }
        }
        .background(ShopNowPage.base.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sharePreview($sharing)
    }
}
#endif
