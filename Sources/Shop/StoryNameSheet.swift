import SwiftUI
import UIKit

/// A name tapped in a story whose identity is not known yet (0.5.70 (96), anson 12-10: 「点击弹出来的窗口是一堆看起来
/// 没有关联的作品，完全不知道他是谁，也跳转不到创作者介绍」). Who it is, as far as exact sources say: the story's own
/// sentence about it, its role on this song when the credits name it, the encyclopedia's first sentence; then the
/// pages that carry exactly this name — the reader's music platform's artist page, the article — or searches that say
/// they are searches. A work already in the library under exactly this name opens its page. Never the store's songs
/// whose titles merely contain the name. A name whose identity is known never comes here: it opens its page directly.
struct NameLookupSheet: View {
    let name: String
    /// The story's sentence that names it.
    var context: String? = nil
    /// 「《Feast》作曲 · 编曲」 when this song's credits name this person.
    var role: String? = nil
    let onSelect: (WorkID) -> Void
    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL
    @State private var found: StoryNameCard.Found?

    /// Works and people already in the library under exactly this name.
    private var known: [WorkID] {
        let wanted = LeadMatch.norm(name)
        var seen = Set<WorkID>()
        return library.catalog.localMatches(name).filter { id in
            let work = library.catalog.work(id)
            let exact = LeadMatch.norm(SongTitlePresentation(work.title).title) == wanted || LeadMatch.norm(work.title) == wanted
            return exact && seen.insert(library.catalog.canonicalID(for: id)).inserted
        }.prefix(2).map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: 22, weight: .semibold)).foregroundStyle(ShopStyle.ink).lineLimit(2)
                    .textSelection(.enabled)
                    .padding(.top, 30).padding(.bottom, role == nil ? 10 : 4)
                    .accessibilityAddTraits(.isHeader)
                if let role {
                    Text(role).font(.system(size: 14)).foregroundStyle(ShopStyle.accent).padding(.bottom, 10)
                        .accessibilityIdentifier("name-lookup-role")
                }
                if let summary = found?.summary {
                    Text(summary).font(.system(size: 15)).foregroundStyle(ShopStyle.ink.opacity(0.88)).lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                        .accessibilityIdentifier("name-lookup-summary")
                }
                if let context {
                    Text(context).font(.system(size: 14)).foregroundStyle(ShopStyle.secondary).lineSpacing(3).lineLimit(4)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) { Rectangle().fill(ShopStyle.line).frame(width: 2) }
                        .padding(.bottom, 14)
                        .accessibilityIdentifier("name-lookup-context")
                }
                ForEach(known, id: \.self) { row($0) }
                if let found {
                    ForEach(found.pages) { page in pageRow(page) }
                    if found.pages.isEmpty && known.isEmpty {
                        Text("没找到这个名字的资料页").font(.system(size: 13)).foregroundStyle(ShopStyle.tertiary).padding(.top, 8)
                            .accessibilityIdentifier("name-lookup-empty")
                    }
                } else {
                    Text("在找这个名字的资料…").font(.system(size: 13)).foregroundStyle(ShopStyle.tertiary).padding(.top, 8)
                        .accessibilityIdentifier("name-lookup-pending")
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollContentBackground(.hidden)
        .foregroundStyle(ShopStyle.ink)
        .task(id: name) {
            found = await StoryNameCard.resolve(name, platform: library.playbackPlatform, country: library.country, credited: role != nil)
        }
        .accessibilityIdentifier("name-lookup")
    }

    private func pageRow(_ page: StoryNameCard.Page) -> some View {
        Button {
            openURL(page.url) { accepted in
                if !accepted, let fallback = page.fallback { openURL(fallback) }
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(page.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(ShopStyle.ink)
                    Text(page.detail).font(.system(size: 12.5)).foregroundStyle(ShopStyle.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: page.search ? "magnifyingglass" : "arrow.up.right").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ShopStyle.accent)
            }
            .padding(.vertical, 12).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(ShopStyle.line).frame(height: 0.5) }
        .accessibilityIdentifier("name-page-\(page.title)")
    }

    private func kindWord(_ work: Work) -> String {
        switch work.kind {
        case "电视剧": "剧集"
        case "书籍", "文学作品": "书"
        case "音乐作品", "乐章": "乐曲"
        case "创作者": "音乐人"
        case "演奏视频", "音乐视频": "影像"
        default: work.kind
        }
    }
    private func row(_ id: WorkID) -> some View {
        let work = library.catalog.work(id)
        let entity = SeedLibraryBridge.entity(for: id, in: library)
        let creator = VerifiedDisplayName.creator(work, catalog: library.catalog)
        return Button { onSelect(id) } label: {
            HStack(spacing: 14) {
                ShopObject(entity: entity, height: 56).shadow(color: .black.opacity(0.45), radius: 3, x: 1, y: 2)
                    .frame(width: 60, height: 58)
                VStack(alignment: .leading, spacing: 5) {
                    Text(entity.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(ShopStyle.ink).lineLimit(2)
                    Text([kindWord(work), creator == kindWord(work) ? "" : creator].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12.5)).foregroundStyle(ShopStyle.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 7).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(ShopStyle.line).frame(height: 0.5).padding(.leading, 74) }
        .accessibilityIdentifier("name-lookup-\(id.rawValue)")
    }
}

/// 深挖 sits on the page itself (anson 11-18 14:20): beside 「没找到有出处的幕后」, and as the last
/// tile of the bin in place of 再翻一箱. The price is confirmed every time; nothing is shown after.
struct DeepDiveConfirmation: ViewModifier {
    let entity: SeedGraph.Entity
    @Binding var isPresented: Bool
    @Environment(Library.self) private var library
    @Environment(LeadResearch.self) private var research
    /// Cheap enough to read in a page body: no keychain read (`hasModel` is the settings' cached flag).
    @MainActor static func available(_ entity: SeedGraph.Entity, hasModel: Bool, library: Library, research: LeadResearch) -> Bool {
        let seed = SeedNowContent.contains(entity.id) && RecordShopArtReview.current == nil
        // Once a 深挖 has run, a second one would search the same way again: none is offered.
        return !seed && hasModel && research.state(entity.id) != .loading && research.jobs.values[entity.id]?.deepened != true
            && research.subject(entity.id, library: library) != nil
    }
    func body(content: Content) -> some View {
        content.confirmationDialog("深挖《\(SongTitlePresentation(entity.title, isSong: entity.kind == .song).title)》", isPresented: $isPresented, titleVisibility: .visible) {
            Button("深挖") {
                guard let subject = research.subject(entity.id, library: library) else { return }
                Task { await research.deepDive(subject, library: library) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text((research.deepEstimate?.text ?? "") + "\n再找一遍原曲、采样、同作歌曲和故事。已找到的不会被替换。")
        }
    }
}

/// One line after a 深挖: what it found. The cost is in 设置 › 用量, not here (anson 11-18 14:20).
struct DeepDiveReceiptHook: ViewModifier {
    @Binding var toast: String?
    let research: LeadResearch
    func body(content: Content) -> some View {
        content.onChange(of: research.deepReceipt?.id) { _, _ in
            guard let receipt = research.deepReceipt else { return }
            if receipt.failed { toast = "深挖没有完成" + (receipt.reason.map { "：" + $0 } ?? ""); return }
            var parts = [receipt.newCards > 0 ? "新增 \(receipt.newCards) 张" : "没有新的卡"]
            if receipt.storyAdded { parts.append("找到故事") }
            toast = "深挖完成 · " + parts.joined(separator: " · ")
        }
    }
}
