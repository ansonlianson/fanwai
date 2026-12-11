import SwiftUI
import UIKit

/// 0.4 此刻／作品页 — scheme A: a used-record shop at night. The work stands on the wall ledge
/// (LP, framed poster, hardcover or framed photo by kind); related works stand in a plywood bin
/// below, one compartment each, with their name and relation on the divider label.
/// Playing: the display spotlight is on and the record is half out of its sleeve; paused: the light
/// is off and the record slides back. Covers, labels and text are live; the shop is rendered.
struct ShopNowPage: View, @MainActor Equatable {
    let entity: SeedGraph.Entity
    let transitionNamespace: Namespace.ID
    var navigationRoot = ""
    /// The work page directly below this one, if any (C: why this page was opened).
    var arrivedFrom: String? = nil
    static func == (a: Self, b: Self) -> Bool {
        a.entity == b.entity && a.navigationRoot == b.navigationRoot && a.arrivedFrom == b.arrivedFrom
            && a.isCurrent == b.isCurrent && a.isPlaying == b.isPlaying && a.idle == b.idle
            && a.isTabActive == b.isTabActive && a.embedInSpatialStage == b.embedInSpatialStage
            && a.queuedIDs == b.queuedIDs && a.savedIDs == b.savedIDs
            && a.transitionNamespace == b.transitionNamespace
    }
    var isCurrent = false
    var isPlaying = false
    var idle = false
    var isTabActive = true
    var embedInSpatialStage = false
    var queuedIDs: Set<String> = []
    var savedIDs: Set<String> = []
    var onStoryName: (StoryTextLinks.Target) -> Void = { _ in }
    var onReadingName: ((StoryTextLinks.Target, Source) -> Void)? = nil
    var onGraph: (String) -> Void
    var onOpen: (CrateItem, String) -> Void
    var onPlayback: () -> Void = {}
    var onNext: (SeedGraph.Entity) -> Void
    var onSave: (SeedGraph.Entity) -> Void
    var onWorks: () -> Void
    var onObjectFrame: (String, CGRect) -> Void = { _, _ in }
    var onRetry: () -> Void = {}
    var onCreator: (() -> Void)? = nil

    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PullOutReaders.self) private var readers
    @Environment(\.playbackTop) private var playbackTop
    @Environment(\.shopUtilityPresentation) private var utility
    @State private var visit = ShopBinVisit()
    @State private var feedbackDraft: ResultFeedbackDraft?
    @State private var feedbackMessage: String?

    static let base = Color(red: 0.090, green: 0.074, blue: 0.055)
    fileprivate static let ink = Color(red: 0.93, green: 0.92, blue: 0.89)
    fileprivate static let secondary = Color(red: 0.71, green: 0.68, blue: 0.62)
    fileprivate static let accent = Color(red: 0.86, green: 0.80, blue: 0.65)
    fileprivate static let binTop: CGFloat = 1580
    /// The record sits this much higher than the photograph has it (0.5.54: 16 pt leaves room under
    /// the top-right glass capsule so it never presses into the vinyl). Points on a 402-pt-wide screen.
    static let lift: CGFloat = 16
    static func directCreator(_ label: String) -> Bool { DiscoveryNavigation.directCreator(label) }
    static func kindPrefix(_ entity: SeedGraph.Entity, work: Work) -> String {
        if work.isMusicWork { return "" }
        if entity.kind.isMusic || entity.kind == .person || entity.kind == .group { return "" }
        let word = switch work.kind {
        case "电影": "电影"
        case "电视剧": "剧集"
        case "游戏": "游戏"
        case "动画": "动画"
        case "漫画": "漫画"
        case "书籍": "书"
        case "音乐视频": "视频"
        default: switch entity.kind {
            case .film: "电影"
            case .game: "游戏"
            case .tv: "剧集"
            case .video: "视频"
            case .book: "书"
            case .manga: "漫画"
            default: ""
            }
        }
        return word.isEmpty ? "" : word + " · "
    }
    /// Why this page was opened, said from this page's side, from the relation the previous page's crate showed
    /// (0.5.70 (97), anson 12-10 C 「好」): 「《時が止まった日》是它的主题曲」. The crate writes its relations from the page
    /// it belongs to (主题曲出自, 翻唱版本, 被采样于); a relation not listed here is not turned around by guesswork.
    static func arrivalPhrase(origin: String, relation: String) -> String? {
        let title = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let named = "《" + title + "》"
        if relation.hasSuffix("出自"), relation.count > 2 { return named + "是它的" + String(relation.dropLast(2)) }
        switch relation {
        case "为此而作": return named + "为它而作"
        case "被采样于": return "采样了" + named
        case "采样自": return "被" + named + "采样"
        case "采用音乐": return named + "用了它"
        case "原曲", "翻唱版本", "改编版本", "钢琴改编", "原声作品", "原声", "电影原作", "剧集原作", "原作", "同作 OP", "同作 ED", "同片片尾曲":
            return named + "的" + relation
        default: return nil
        }
    }
    /// What the work is, then the rest: 「电影 · 2025」. Never twice when the rest already says it (「电影 · 电影 · 2025」)
    /// and never a separator with nothing after it (「剧集 · 」) — 0.5.70 (95).
    static func identityLine(_ entity: SeedGraph.Entity, work: Work, rest: String) -> String {
        let word = kindPrefix(entity, work: work).replacingOccurrences(of: " · ", with: "")
        let rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        // The rest may say it in the catalogue's own word: 「电视剧 · 2024」 is not 「剧集 · 电视剧 · 2024」.
        let said = [word, work.kind].filter { !$0.isEmpty }
        if word.isEmpty || said.contains(where: { rest == $0 || rest.hasPrefix($0 + " ") }) { return rest }
        return rest.isEmpty ? word : word + " · " + rest
    }


    private var articleEntity: SeedGraph.Entity {
        #if DEBUG && targetEnvironment(simulator)
        if let item = StoryABReview.article {
            return .init(id: entity.id, kind: .song, title: item.title, subtitle: item.artist,
                         artworkAsset: entity.artworkAsset, fallbackGlyph: entity.fallbackGlyph, hook: "", actions: [])
        }
        #endif
        return entity
    }

    var body: some View {
        let _ = PerfAction.body("ShopNowPage")
        let _ = EvalPerformance.event("ShopNowPage.body")
        GeometryReader { geo in
            let W = geo.size.width
            let k = W / ShopPlates.plateWidth
            let r = W / 402
            let reader = readers.reader(for: entity.id)
            // 0.5.70 (98), anson 12-10 「二级作品页还是老的 UI 背景」: a work page stands in the same room as 此刻 — the
            // wall, the lamp, the ledge and the crate at the same places — so it lays out exactly as 此刻 does.
            let binY = 598 * r
            // On 此刻 the outer cabinet shoulders are 10.67 design points below the crate origin.
            let cabinetTop = binY + 10.67 * r
            let fadeTop = cabinetTop - 88 * r
            let fadeBottom = cabinetTop - 6 * r
            let expandHitBottom = cabinetTop
            let restTop = 338 * r
            let expandedTop = max(168 * r, geo.safeAreaInsets.top + 88)
            let distance = max(1, restTop - expandedTop)
            ZStack(alignment: .topLeading) {
                if !embedInSpatialStage {
                    // The 此刻 camera on the same wall, with this work on the stand under its lamp.
                    ShopWorldScene(stand: ShopWorldScene.Record(entity), recent: [], saved: [], total: 0, onlyTrails: false,
                                   playing: isPlaying, e: 0, wall: 0, shelf: 0, spotlight: true).equatable()
                }
                ShopPageArticleRegion(entity: articleEntity, isCurrent: isCurrent, arrivedFrom: arrivedFrom, visit: visit,
                    onFeedback: { feedbackDraft = .init(snapshot: $0) }, idle: idle, queuedIDs: queuedIDs, savedIDs: savedIDs,
                    onStoryName: onStoryName, onReadingName: onReadingName, onNext: onNext, onSave: onSave,
                    onWorks: onWorks, onRetry: onRetry, onCreator: onCreator,
                    width: W, height: geo.size.height, restTop: restTop, expandedTop: expandedTop,
                    fadeTop: fadeTop, expandHitBottom: expandHitBottom,
                    bottomInset: max(156 * r, playbackTop.isFinite ? geo.frame(in: .global).maxY - playbackTop + 18 : 0))
                .modifier(NowContentRevealModifier(enabled: embedInSpatialStage))
                // Every page fades its story into the cabinet the same way (98: a work page used the other stops).
                PullOutFade(reader: reader, width: W, height: geo.size.height, top: fadeTop, bottom: fadeBottom, reachesCabinet: true, reduceMotion: PianwaiRuntime.reduceMotion(reduceMotion))
                    .modifier(NowContentRevealModifier(enabled: embedInSpatialStage))
                PullOutSceneLayer(reader: reader, layer: .cabinet, travel: distance,
                    cabinetExit: max(1, geo.size.height - binY + 30), reduceMotion: PianwaiRuntime.reduceMotion(reduceMotion)) {
                    ShopPageBinRegion(entity: entity, transitionNamespace: transitionNamespace, savedIDs: savedIDs,
                        onStoryName: onStoryName, onGraph: onGraph, onOpen: onOpen, onNext: onNext, onSave: onSave,
                        onRetry: onRetry, visit: visit, k: k, W: W, r: r, top: binY)
                }
                .modifier(NowContentRevealModifier(enabled: embedInSpatialStage, crate: true))
                PullOutHeroHitArea(reader: reader) {
                    ShopPageHeroHit(entity: entity, isCurrent: isCurrent, isPlaying: isPlaying, idle: idle,
                                    r: r, transition: transitionNamespace, onPlayback: onPlayback, onGraph: onGraph, onObjectFrame: onObjectFrame)
                }
            }
            .frame(width: W, height: geo.size.height, alignment: .topLeading)
            .clipped()
        }
        .ignoresSafeArea()
        // One type scale on every page: a work page used the smaller one (anson 12-10 「故事页的字体大小都不一样」).
        .environment(\.shopReadingWall, true)
        .foregroundStyle(Self.ink)
        .modifier(StandaloneShopNowToolbarModifier(
            active: !embedInSpatialStage,
            entity: entity,
            visit: visit,
            feedbackEnabled: isCurrent,
            onGraph: onGraph,
            onFeedback: { feedbackDraft = .init(snapshot: $0) },
            onNext: onNext,
            onSave: onSave,
            onRetry: onRetry
        ))
        .onChange(of: visit.inventory.visible(root: entity.id, available: currentLeadIDs), initial: true) { _, vis in
            if embedInSpatialStage {
                WallCamera.shared.nowHasGraph = !vis.isEmpty
            }
        }
        .onChange(of: WallCamera.shared.feedbackRequestTick) { _, _ in
            guard embedInSpatialStage else { return }
            let snap = ShopFeedbackCapture.snapshot(entity: entity, visit: visit, library: library,
                                                    research: pageResearch, stories: pageStories, readers: readers)
            feedbackDraft = .init(snapshot: snap)
        }
        .sheet(item: $feedbackDraft) { draft in
            // The receipt is shown on the sheet's own button (0.5.45); nothing floats over the page.
            ResultFeedbackSheet(draft: draft) { _ in }
        }
        .onChange(of: feedbackDraft?.id) { _, value in utility?.anotherSheetPresented = value != nil }
        .onDisappear { if feedbackDraft != nil { utility?.anotherSheetPresented = false } }
        .task(id: entity.id) {
            guard !(SeedNowContent.contains(entity.id) && RecordShopArtReview.current == nil) else { return }
            let work = library.catalog.work(SeedLibraryBridge.workID(entity.id))
            RecordingVersionsStore.shared.restore(work, library: library)
            if work.isMusicWork { await RecordingVersionsStore.shared.load(work, library: library) }
        }
        .task(id: "introduction:" + entity.id) {
            let work = library.catalog.work(SeedLibraryBridge.workID(entity.id))
            guard !(SeedNowContent.contains(entity.id) && RecordShopArtReview.current == nil), !entity.kind.isMusic,
                  !work.isMusicWork, let qid = work.knowledgeID else { return }
            await WorkContextStore.shared.load(qid)
        }
    }

    @Environment(LeadResearch.self) private var pageResearch
    @Environment(OnDemandStories.self) private var pageStories
    private var currentLeadIDs: [String] {
        let isSeed = SeedNowContent.contains(entity.id) && RecordShopArtReview.current == nil
        if isSeed { return CrateInventory.items(for: entity.id).map(\.id) }
        return pageResearch.navigationLeads(entity.id, library: library).compactMap { lead -> String? in
            guard let raw = WorkID(rawValue: lead.id) else { return nil }
            let id = library.catalog.canonicalID(for: raw)
            return library.catalog.works[id] == nil ? nil : id.rawValue
        }
    }
}

private struct StandaloneShopNowToolbarModifier: ViewModifier {
    let active: Bool
    let entity: SeedGraph.Entity
    let visit: ShopBinVisit
    let feedbackEnabled: Bool
    let onGraph: (String) -> Void
    let onFeedback: (ResultFeedbackSnapshot) -> Void
    let onNext: (SeedGraph.Entity) -> Void
    let onSave: (SeedGraph.Entity) -> Void
    let onRetry: () -> Void
    func body(content: Content) -> some View {
        if active {
            content
                .navigationTitle("").navigationBarTitleDisplayMode(.inline).toolbarRole(.editor)
                .toolbar(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        ShopPageGraphAction(entity: entity, visit: visit, onGraph: onGraph)
                        ShopPageMenuRegion(entity: entity, visit: visit, feedbackEnabled: feedbackEnabled,
                                           onFeedback: onFeedback, onNext: onNext, onSave: onSave, onRetry: onRetry)
                    }
                }
        } else {
            content
        }
    }
}

/// Smoothly couples story & crate reveal to `WallCamera.progress` via Core Animation `AnimatableModifier`
/// so coaxial transitions keep the hero record & wood wall continuous while story + crate glide cleanly in/out.
private struct NowContentStageMotion: AnimatableModifier {
    nonisolated var progress: CGFloat
    nonisolated var paper: CGFloat
    let crate: Bool
    nonisolated var animatableData: AnimatablePair<CGFloat,CGFloat> {
        get { .init(progress,paper) }
        set { progress = newValue.first; paper = newValue.second }
    }
    func body(content: Content) -> some View {
        let state = ShopLayerState(e: progress, c: paper, p2: 0)
        content.offset(y: crate ? state.crateOffset : state.nowTextOffset)
            .opacity(crate ? state.crateOpacity : state.nowTextOpacity)
    }
}

private struct NowContentRevealModifier: ViewModifier {
    let enabled: Bool
    var crate = false
    @State private var camera = WallCamera.shared
    func body(content: Content) -> some View {
        if enabled {
            content.modifier(NowContentStageMotion(progress: WorldReview.number("e") ?? camera.progress, paper:camera.paper, crate: crate))
        } else { content }
    }
}

/// The page layout remains stable while these independent regions observe only
/// their own catalogue/research state. Lamp frames never recalculate the bin.
private struct ShopPageHeroRegion: View {
    let entity: SeedGraph.Entity
    let isCurrent: Bool
    let isPlaying: Bool
    let idle: Bool
    let isReading: Bool
    var isTabActive: Bool = true
    let k: CGFloat
    let r: CGFloat
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var catalogID: WorkID { library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)) }
    private var heroPart: String {
        switch entity.kind {
        case .song, .album: "lp"
        case .film, .tv, .video, .game: "bd"
        case .book, .manga: "book"
        case .person, .group: "person"
        }
    }
    /// The record beside it on the shelf is the one played before it, as on 唱片墙 (REQ-1202 #6).
    private var neighbor: (SeedGraph.Entity, WorkID)? {
        guard heroPart == "lp" else { return nil }
        for raw in library.recent.prefix(12) {
            let id = library.catalog.canonicalID(for: raw)
            guard id != catalogID, let work = library.catalog.works[id], work.isSong || work.isAlbum || work.isMusicWork else { continue }
            return (SeedLibraryBridge.entity(for: id, in: library), id)
        }
        return nil
    }
    var body: some View {
        let _ = PerfAction.body("HeroRegion")
        let current = library.catalog.works[catalogID] == nil ? entity : SeedLibraryBridge.entity(for: catalogID, in: library)
        ShopHeroScene(heroPart: heroPart, heroEntity: current, catalogID: catalogID, k: k, r: r,
                      showsPlaying: isCurrent && isPlaying && !idle, reduceMotion: reduceMotion,
                      isReading: isReading, isTabActive: isTabActive, neighbor: neighbor)
    }
}

/// The record on the shelf (0.5.52, anson 12-01 「点击封面进入」): the sleeve opens 线索, which zooms out of
/// it; the record beside it plays and pauses, as it did. The toolbar button stays for VoiceOver and as a fallback.
private struct ShopPageHeroHit: View {
    @Environment(Library.self) private var library
    let entity: SeedGraph.Entity
    let isCurrent: Bool
    let isPlaying: Bool
    let idle: Bool
    /// Screen points per wall point (width / 402).
    let r: CGFloat
    let transition: Namespace.ID
    let onPlayback: () -> Void
    let onGraph: (String) -> Void
    let onObjectFrame: (String, CGRect) -> Void
    var body: some View {
        let _ = PerfAction.body("HeroHit")
        // Where the stand's object is drawn: the wall seen through the 此刻 camera (0.5.70 (98)). The touch areas used to
        // come from the old page plates, lifted 16 pt — a film's case on a work page could only be opened by its top half
        // and the wall above it.
        let camera = WorldCamera.transform(e: 0, wallScroll: 0).concatenating(CGAffineTransform(scaleX: r, y: r))
        let sleeve = (entity.kind.isMusic ? ShopWorldScene.standSleeveRect : ShopWorldScene.standObjectRect(entity)).applying(camera)
        let b = entity.kind.isMusic ? sleeve.union(ShopWorldScene.standDiscRect.applying(camera)) : sleeve
        let plays = isCurrent && entity.kind.isMusic
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: b.width, height: b.height)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onObjectFrame(entity.id, $0) }
            if plays, b.maxX > sleeve.maxX {
                Button { onPlayback() } label: { Color.clear.contentShape(.rect) }
                    .buttonStyle(.plain)
                    .frame(width: b.maxX - sleeve.maxX, height: b.height)
                    .offset(x: sleeve.maxX - b.minX)
                    .accessibilityLabel(library.playbackPlatform == .apple ? (isPlaying && !idle ? "暂停" : "播放") : library.playbackPlatform.openTitle)
                    .accessibilityValue(library.playbackPlatform == .apple ? (isPlaying && !idle ? "播放中" : "已暂停") : "")
                    .accessibilityIdentifier("now-hero-" + entity.id)
            }
            Button { onGraph(entity.id) } label: { Rectangle().fill(Color.black.opacity(0.012)).contentShape(.rect) }
                .buttonStyle(.plain)
                .frame(width: sleeve.width, height: sleeve.height)
                .matchedTransitionSource(id: RelationBookletView.sleeveID(entity.id), in: transition)
                .offset(x: sleeve.minX - b.minX, y: sleeve.minY - b.minY)
                .accessibilityLabel(entity.title)
                .accessibilityHint("打开" + RelationBookletView.name)
                .accessibilityIdentifier("now-sleeve-" + entity.id)
        }
        .frame(width: b.width, height: b.height, alignment: .topLeading)
        .padding(.leading, b.minX).padding(.top, b.minY)
    }
}

@MainActor @Observable private final class ShopBinVisit {
    var inventory = CrateVisitInventory()
    func observe(root: String, available: [String]) {
        // Pinning a batch changes neither its visible IDs nor its appearance.
        var next = inventory; next.observe(root: root, available: available)
        if next.root != inventory.root || next.revealed != inventory.revealed { inventory = next }
    }
    func reveal(root: String, available: [String]) {
        var next = inventory; next.reveal(root: root, available: available)
        if next.root != inventory.root || next.revealed != inventory.revealed { inventory = next }
    }
}

private struct ShopPageBinRegion: View {
    let entity: SeedGraph.Entity
    let transitionNamespace: Namespace.ID
    var savedIDs: Set<String>
    let onStoryName: (StoryTextLinks.Target) -> Void
    let onGraph: (String) -> Void
    let onOpen: (CrateItem, String) -> Void
    let onNext: (SeedGraph.Entity) -> Void
    let onSave: (SeedGraph.Entity) -> Void
    let onRetry: () -> Void
    let visit: ShopBinVisit
    let k: CGFloat
    let W: CGFloat
    let r: CGFloat
    /// Where the crate's top stands on screen (just above the dock, never higher than the photograph has it).
    var top: CGFloat? = nil
    @Environment(Library.self) private var library
    @Environment(LeadResearch.self) private var research
    @Environment(OnDemandStories.self) private var stories
    @Environment(\.scenePhase) private var scenePhase
    @Environment(StoryModelSettings.self) private var storySettings
    @State private var confirmingDeep = false
    @State private var annotating: String?
    @State private var sharing: ShareContent?
    @State private var prefetch = NextWorkPrefetch.shared
    @State private var derived = ShopPageDerivedCache()
    @State private var selections = ShopSelectionCache()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 翻到箱底: the blank sleeves that stood in the bin while the clerk looked, sinking out once
    /// the lookup ends with nothing (anson 11-18 17:30).
    @State private var departing: [ShopBinEntry] = []
    @State private var departed = false
    @State private var sawLoading = false
    private var isSeed: Bool { SeedNowContent.contains(entity.id) && RecordShopArtReview.current == nil }
    private var storyLoading: Bool { isSeed ? stories.isLoading(entity.id) : research.state(entity.id) == .loading }
    private var catalogID: WorkID { library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)) }
    private var effectiveSavedIDs: Set<String> { savedIDs.union(selections.value(in: library).saved) }
    private func nextWorks(_ inventory: [CrateItem]) -> [WorkID] {
        let ids = inventory.compactMap { WorkID(rawValue: $0.entity.id) }.map { library.catalog.canonicalID(for: $0) }
        let context = DiscoveryNavigation.context(from: entity.id, catalog: library.catalog,
            provider: nil)?.work.id
        return NextWorkPrefetch.targets(ids, context: context, excluding: catalogID)
    }

    private var allLeads: [CrateItem] {
        research.navigationLeads(entity.id, library: library).compactMap { lead in
            guard let raw = WorkID(rawValue: lead.id) else { return nil }
            let id = library.catalog.canonicalID(for: raw)
            guard library.catalog.works[id] != nil else { return nil }
            var item = CrateItem(entity: SeedLibraryBridge.entity(for: id, in: library), relation: lead.label, path: lead.path ?? [entity.id, id.rawValue])
            item.note = lead.why
            return item
        }
    }
    /// The bin is for discovering works: related works first, and at most one person who made
    /// something you can go and see (duet partner, original singer, director, lead actor).
    /// The song's own singer and credit-only roles (lyrics, composition, arrangement, MV crew)
    /// stay on the relation map.
    private var items: [CrateItem] {
        let report = research.reports[entity.id]
        let key = ShopPageDerivedCache.Key(entityID: entity.id, seed: isSeed,
            catalog: library.catalog.revision, fetchedAt: report?.fetchedAt, leads: report?.leads ?? [],
            interests: library.crateExploration.revision,
            collections: library.saved + library.listenLater + library.later + library.listenedIDs + library.watchedIDs)
        let ordered = derived.items(for: key) {
            CrateOrdering.ordered(isSeed ? CrateInventory.items(for: entity.id) : allLeads,
                from: entity.id, library: library)
        }
        // The order is cached; presentation is read from the current work so a
        // prefetched artwork result is not pinned to an obsolete empty URL.
        guard !isSeed else { return ordered }
        return ordered.map { item in
            var current = CrateItem(entity: SeedLibraryBridge.entity(for: SeedLibraryBridge.workID(item.id), in: library),
                                    relation: item.relation, path: item.path, hasStory: item.hasStory)
            current.note = item.note
            return current
        }
    }
    private func visibleItems(_ inventory: [CrateItem]) -> [CrateItem] {
        let values = Dictionary(inventory.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return visit.inventory.visible(root: entity.id, available: inventory.map(\.id)).compactMap { values[$0] }
    }
    private func selectionReady(_ inventory: [CrateItem]) -> Bool { isSeed || !inventory.isEmpty || (research.state(entity.id) != nil && research.state(entity.id) != .loading) }
    private static func tileKind(_ kind: SeedGraph.Kind) -> String {
        ShopStyle.objectKind(kind)
    }
    private struct StripTile: Identifiable {
        let id: String
        let kind: String
        var item: CrateItem? = nil
        var placeholder: String? = nil
    }
    private func tiles(_ inventory: [CrateItem], ready: Bool) -> [StripTile] {
        var list = [StripTile(id: "lead-in", kind: "anon")]
        if !ready {
            // While the clerk is still digging the cards stay blank: what the bin will hold is not
            // known yet, and guessing「作曲」「演唱」would promise the credits it no longer shows.
            for i in 0..<3 { list.append(StripTile(id: "loading-\(i)", kind: "cd", placeholder: "")) }
        } else if inventory.isEmpty {
            list.append(StripTile(id: "stock-1", kind: "anon"))
        } else {
            for item in inventory { list.append(StripTile(id: item.id, kind: Self.tileKind(item.entity.kind), item: item)) }
        }
        list.append(StripTile(id: "stock-tail", kind: "anon"))
        list.append(StripTile(id: "end", kind: "end"))
        return list
    }


    var body: some View {
        let _ = PerfAction.body("BinRegion")
        let available = items
        let availableIDs = available.map(\.id)
        let inventory = visibleItems(available)
        let pendingItems = visit.inventory.pending(root: entity.id, available: availableIDs)
        let next = nextWorks(inventory)
        let prefetchKey = ([entity.id, library.country, String(scenePhase == .active), String(storyLoading)] + next.map(\.rawValue)).joined(separator: "|")
        let empty = nothingFound(inventory)
        strip(k: k, W: W, r: r, inventory: inventory, ready: selectionReady(inventory), availableIDs: availableIDs, pendingItems: pendingItems, empty: empty)
            .modifier(DeepDiveConfirmation(entity: entity, isPresented: $confirmingDeep))
            .onChange(of: [entity.id] + availableIDs, initial: true) { _, _ in visit.observe(root: entity.id, available: availableIDs) }
            .onChange(of: entity.id) { annotating = nil }
            .onChange(of: storyLoading, initial: true) { _, loading in if loading { sawLoading = true } }
            .onChange(of: empty) { old, new in
                guard new, !old, sawLoading, !PianwaiRuntime.reduceMotion(reduceMotion) else { return }
                // The three blank sleeves (and the plain stock peeking in after them) leave the bin.
                departing = (0..<3).map { ShopBinEntry(id: "loading-\($0)", kind: "cd", placeholder: true) }
                    + [ShopBinEntry(id: "__tail", kind: "anon")]
                departed = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(40))
                    departed = true
                    try? await Task.sleep(for: .milliseconds(820))
                    departing = []
                }
            }
            .task(id: prefetchKey) {
                guard !isSeed, scenePhase == .active, !storyLoading else { return }
                await prefetch.prepare(next, root: catalogID, library: library, research: research)
            }
    }
    /// The lookup finished and found neither a related work nor a story.
    private func nothingFound(_ inventory: [CrateItem]) -> Bool {
        guard !isSeed, inventory.isEmpty, !storyLoading, let job = research.jobs.values[entity.id], job.phase == .done else { return false }
        return job.storyResult == .notFound || job.storyResult == .rejected
    }
    private func strip(k: CGFloat, W: CGFloat, r: CGFloat, inventory: [CrateItem], ready: Bool,
                       availableIDs: [String], pendingItems: Int, empty: Bool) -> some View {
        // Nothing found: bare compartments, no stock and no tile asking for more (the 深挖 is above).
        var entries: [ShopBinEntry] = empty ? [] : tiles(inventory, ready: ready).filter { $0.kind != "end" && $0.id != "lead-in" && $0.id != "stock-tail" }.map { t in
            if let item = t.item {
                let work = library.catalog.work(SeedLibraryBridge.workID(item.id))
                let name = work.discovery?.layer == .movement ? DiscoveryPathPresentation.coverTitle(work) : SongTitlePresentation(item.entity.title, isSong: item.entity.kind == .song).title
                let type = DiscoveryPathPresentation.typeName(work)
                return ShopBinEntry(id: item.id, kind: t.kind, title: name,
                                    relation: item.relation == type ? type : type + " · " + item.relation,
                                    artwork: item.entity.artworkAsset, coverTitle: work.discovery?.layer == .movement ? name : item.entity.title)
            }
            return ShopBinEntry(id: t.id, kind: t.kind, title: t.placeholder?.isEmpty == false ? t.placeholder : nil, placeholder: t.placeholder != nil)
        }
        // The last tile offers 深挖 when a model is set up (anson 11-18 14:20); 再翻一箱 otherwise.
        // After a 深挖 there is nothing more to offer, and an empty bin asks for nothing.
        let deep = DeepDiveConfirmation.available(entity, hasModel: storySettings.hasKey, library: library, research: research)
        let deepened = research.jobs.values[entity.id]?.deepened == true
        if !isSeed, ready, !empty, !deepened || storyLoading {
            let more = storyLoading ? "店员在翻…" : deep ? "深挖 ›" : "再翻一箱 ›"
            entries.append(.init(id: "__more", kind: "book", title: more, placeholder: true, action: true))
        }
        #if DEBUG && targetEnvironment(simulator)
        if WorldReview.enabled && entity.id == "pool" {
            entries = [
                .init(id: "film", kind: "bd", title: "电锯人 蕾塞篇", artwork: "film"),
                .init(id: "csm", kind: "book", title: "电锯人", artwork: "csm"),
                .init(id: "jane", kind: "cd", title: "JANE DOE", artwork: "jane")
            ]
        }
        #endif
        let scale: CGFloat = top == nil ? 0.92 : 1
        return ShopBinStrip(entries: entries, width: W, top: ShopNowPage.binTop, scale: scale,
                            stock: empty ? "empty" : "anon", departing: departing, departed: departed,
                            onPullUp: inventory.isEmpty ? nil : { onGraph(entity.id) }, transitionNamespace: transitionNamespace) { entry, rect in
            if let item = inventory.first(where: { $0.id == entry.id }) {
                ShopNoteHit(id: item.id, title: SongTitlePresentation(item.entity.title, isSong: item.entity.kind == .song).title,
                            caption: item.relation + (item.entity.subtitle.isEmpty ? "" : " · " + item.entity.subtitle),
                            note: item.note, rect: rect, namespace: nil, annotating: $annotating,
                            actions: { noteActions(item) })
            } else if entry.action {
                Button {
                    if entry.id == "__more" {
                        if deep { confirmingDeep = true } else { onRetry() }
                    }
                } label: { Color.clear.contentShape(.rect) }
                    .buttonStyle(.plain).frame(width: rect.width, height: rect.height)
                    .padding(.leading, rect.minX).padding(.top, rect.minY)
                    .disabled(entry.id == "__more" && storyLoading)
                    .accessibilityLabel(storyLoading ? "店员在翻…" : deep ? "深挖" : "再翻一箱")
                    .accessibilityIdentifier("lead-more")
            }
        }
        // Anchored at the bottom: the bin stands a little further back, so a fourth compartment
        // peeks in. Placed by layout (not offset) so the zoom finds the covers where they are drawn.
        .padding(.top, top ?? ShopPlates.plateHeight * k - (ShopPlates.plateHeight - ShopNowPage.binTop) * k * scale)
        .onChange(of: inventory.map(\.id), initial: true) { _, ids in
            guard P17Metrics.enabled else { return }
            Task { await P17Metrics.shared.record(["event": "cardsVisible", "root": entity.id, "count": String(ids.count), "ids": ids.joined(separator: "|")]) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("shop-bin")
        .accessibilityValue(storyLoading ? "正在查找" : inventory.isEmpty && ready ? "暂无关联作品" : "")
        .sharePreview($sharing)
    }

    private func noteActions(_ item: CrateItem) -> [ShopNoteAction] {
        var actions = [ShopNoteAction(title: "打开", symbol: "arrow.up.right") { onOpen(item, item.id) }]
        if ShareCapture.canShare(path: item.path, library: library) {
            actions.append(ShopNoteAction(title: "分享", symbol: "square.and.arrow.up") {
                let captured = ShareCapture.relation(path: item.path, library: library)
                annotating = nil; sharing = captured
            })
        }
        let saved = effectiveSavedIDs.contains(item.id)
        if item.entity.kind.isMusic {
            let work = library.catalog.work(SeedLibraryBridge.workID(item.id))
            if let id = EntityActions.playbackID(item.entity, library: library) {
                actions.append(ShopNoteAction(title: PlaybackPlatform.playTitle, symbol: "play.fill") { library.listen(id) })
            } else if library.playbackPlatform == .apple, (work.isSong || work.isMusicWork),
                      let version = RecordingVersionsStore.shared.versions(for: work, library: library).known.first
                        ?? RecordingVersionsStore.shared.versions(for: work, library: library).candidates.first {
                // A version already found for this card plays from here too (anson 11-18 18:16).
                actions.append(ShopNoteAction(title: "播放", symbol: "play.fill") { library.listen(version) })
            }
            if let fallback = library.fallbackPlatform, (work.isSong || work.isMusicWork),
               library.prominentFallbackWork(work.id) != nil || EntityActions.playbackID(item.entity, library: library) == nil {
                actions.append(ShopNoteAction(title: fallback.listenTitle, symbol: "arrow.up.forward.app") { library.listenOnFallback(work.id) })
            }
            if library.playbackPlatform == .apple, work.isSong, work.catalogRecordingID != nil {
                actions.append(ShopNoteAction(title: "下一首", symbol: "text.line.first.and.arrowtriangle.forward") { onNext(item.entity) })
            }
            if work.isSong || work.isAlbum || work.isMusicWork {
                actions.append(ShopNoteAction(title: saved ? "已收藏" : "收藏", symbol: WorkVerb.symbol("收藏", saved: saved)) {
                    library.withStarFeedback(.capture(item.entity, library: library, research: research,
                        detail: item.note, relation: item.relation, surface: "work-page")) {
                        if saved { SeedLibraryBridge.unsave(item.entity, in: library) } else { onSave(item.entity) }
                    }
                })
            }
        } else if let verb = WorkVerb.save(item.entity.kind) {
            actions.append(ShopNoteAction(title: saved ? WorkVerb.saved(verb) : verb, symbol: WorkVerb.symbol(verb, saved: saved)) { if !saved { onSave(item.entity) } })
        }
        return actions
    }


}

private struct ShopPageGraphAction: View {
    let entity: SeedGraph.Entity
    let visit: ShopBinVisit
    let onGraph: (String) -> Void
    @Environment(Library.self) private var library
    @Environment(LeadResearch.self) private var research
    @Environment(PullOutReaders.self) private var readers
    var body: some View {
        let isSeed = SeedNowContent.contains(entity.id) && RecordShopArtReview.current == nil
        let available = isSeed ? CrateInventory.items(for: entity.id).map(\.id) : research.navigationLeads(entity.id, library: library).compactMap { lead -> String? in
            guard let raw = WorkID(rawValue: lead.id) else { return nil }
            let id = library.catalog.canonicalID(for: raw)
            return library.catalog.works[id] == nil ? nil : id.rawValue
        }
        PullOutToolbarAction(reader: readers.reader(for: entity.id), hasGraph: !visit.inventory.visible(root: entity.id, available: available).isEmpty) { onGraph(entity.id) }
    }
}

private struct ShopPageArticleRegion: View {
    let entity: SeedGraph.Entity
    let isCurrent: Bool
    let arrivedFrom: String?
    let visit: ShopBinVisit
    let onFeedback: (ResultFeedbackSnapshot) -> Void
    let idle: Bool
    let queuedIDs: Set<String>
    let savedIDs: Set<String>
    let onStoryName: (StoryTextLinks.Target) -> Void
    let onReadingName: ((StoryTextLinks.Target, Source) -> Void)?
    let onNext: (SeedGraph.Entity) -> Void
    let onSave: (SeedGraph.Entity) -> Void
    let onWorks: () -> Void
    let onRetry: () -> Void
    let onCreator: (() -> Void)?
    let width: CGFloat
    let height: CGFloat
    let restTop: CGFloat
    let expandedTop: CGFloat
    let fadeTop: CGFloat
    let expandHitBottom: CGFloat
    let bottomInset: CGFloat
    @Environment(OnDemandStories.self) private var stories
    @Environment(LeadResearch.self) private var research
    @Environment(Library.self) private var library
    @Environment(PullOutReaders.self) private var readers
    @Environment(StoryModelSettings.self) private var storySettings
    @Environment(\.shopReadingWall) private var shopReadingWall
    @Environment(\.shopUtilityPresentation) private var utility
    @ScaledMetric(relativeTo: .body) private var headerSize: CGFloat = 26
    @State private var showingModelSettings = false
    @State private var trial = TrialAccess.shared
    @State private var confirmingDeep = false
    /// The lookup ran while this page was open, so its outcome arrives with a little motion.
    @State private var sawLoading = false
    @State private var contexts = WorkContextStore.shared
    @State private var selections = ShopSelectionCache()
    private var effectiveSavedIDs: Set<String> { savedIDs.union(selections.value(in: library).saved) }
    private var effectiveQueuedIDs: Set<String> { queuedIDs.union(selections.value(in: library).queued) }
    private var isSeed: Bool { SeedNowContent.contains(entity.id) && RecordShopArtReview.current == nil }
    private var story: Story? { isSeed ? stories.story(for: entity.id) : research.story(for: entity.id, library: library) }
    private var storyLoading: Bool { isSeed ? stories.isLoading(entity.id) : research.state(entity.id) == .loading }
    private var researchFailed: Bool { !isSeed && research.state(entity.id) == .failed }
    @State private var songIntroduction: Story?
    private var pausedSong: LeadSubject? {
        guard entity.kind == .song, story == nil, research.jobs.values[entity.id]?.failure?.budgetPaused == true else { return nil }
        return research.subject(entity.id, library: library)
    }
    private var catalogID: WorkID { library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)) }
    private func identityLine(_ display: SongTitlePresentation) -> String {
        ShopNowPage.identityLine(entity, work: library.catalog.work(catalogID), rest: display.identity(creator: entity.subtitle))
    }
    /// A page opened from another page's crate says why, beside its identity line (C, anson 12-10), not in a line of
    /// its own — read from the crate of the page directly below, never from an older visit by another way.
    private var arrivalPhrase: String? {
        guard !isSeed, !isCurrent, let arrivedFrom,
              let opened = library.crateExploration.interests.last(where: { $0.entityID == entity.id }),
              opened.fromEntityID == arrivedFrom else { return nil }
        let origin = library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(opened.fromEntityID)))
        guard origin.id != catalogID else { return nil }
        return ShopNowPage.arrivalPhrase(origin: SongTitlePresentation(origin.title, isSong: origin.isSong).title, relation: opened.relation)
    }
    var body: some View {
        let _ = PerfAction.body("ArticleRegion")
        PullOutArticle(reader: readers.reader(for: entity.id), current: storySnapshot, width: width, height: height,
            restTitleTop: restTop, expandedTitleTop: expandedTop, fadeStart: fadeTop,
            fadeEnd: expandHitBottom,
            bottomInset: bottomInset,
            onName: { target, source in if let onReadingName { onReadingName(target, source) } else { onStoryName(target) } },
            photo: storyPhoto) { articleHeader } empty: { emptyStoryArea }
            .id(entity.id)
            .task(id: pausedSong) {
                songIntroduction = nil
                guard let subject = pausedSong else { return }
                let intro = await WikipediaMaterials.songIntroduction(subject)
                if !Task.isCancelled { songIntroduction = intro }
            }
            .onChange(of: storySnapshot?.key, initial: true) { _, _ in readers.reader(for: entity.id).shown = storySnapshot }
            .sheet(isPresented: $showingModelSettings) { SettingsView(startAtService: true).environment(storySettings) }
            .onChange(of: storyLoading, initial: true) { _, loading in if loading { sawLoading = true } }
    }
    /// The verified cover of a card this story names first (StoryPhoto, P1).
    private var storyPhoto: StoryPhoto? {
        guard let snapshot = storySnapshot, snapshot.scope != "维基百科简介" else { return nil }
        let items: [CrateItem] = isSeed ? CrateInventory.items(for: entity.id) : research.navigationLeads(entity.id, library: library).compactMap { lead in
            guard let raw = WorkID(rawValue: lead.id) else { return nil }
            let id = library.catalog.canonicalID(for: raw)
            guard library.catalog.works[id] != nil else { return nil }
            return CrateItem(entity: SeedLibraryBridge.entity(for: id, in: library), relation: lead.label, path: lead.path ?? [entity.id, id.rawValue])
        }
        return StoryPhoto.pick(story: snapshot.story.body, items: items, library: library)
    }
    private var discoveryContext: (String, StoryTextLinks.Target)? {
        #if DEBUG && targetEnvironment(simulator)
        if let item = StoryABReview.article { return item.context.map { ($0, .init(name: item.title, entityID: entity.id)) } }
        #endif
        return isSeed ? nil : DiscoveryContextRow.text(entityID: entity.id, catalog: library.catalog)
    }

    private var articleHeader: some View {
        let display = SongTitlePresentation(entity.title, isSong: entity.kind == .song)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                // The reading text follows the system's text size, in one proportion: the title, the line under it and the
                // story grow together (0.5.70 (98), anson 12-10 「字体大小是否要匹配系统的字体大小设置」), within limits that
                // keep the page's layout.
                Text(display.title).font(.system(size: ReadingType.title(headerSize), weight: .semibold)).tracking(-0.3)
                    // The line height grows with the size: a fixed 34 pt made two-line titles at the largest sizes
                    // run into each other and into the line under them.
                    .lineHeight(.exact(points: (ReadingType.title(headerSize) * 1.21).rounded())).lineLimit(2).minimumScaleFactor(0.8)
                    // Long press copies the name (0.5.70 (96), anson 12-10 「名字还不给我复制」).
                    .textSelection(.enabled)
                    .accessibilityIdentifier("now-title")
                Spacer(minLength: 0)
                if isCurrent && entity.kind.isMusic {
                    let isSaved = effectiveSavedIDs.contains(entity.id) || SeedLibraryBridge.saved(entity, in: library)
                    Button {
                        library.withStarFeedback(.capture(entity, library: library, research: research, detail: "", relation: "", surface: "now-page")) {
                            if isSaved { SeedLibraryBridge.unsave(entity, in: library) } else { onSave(entity) }
                        }
                    } label: {
                        Image(systemName: isSaved ? "star.fill" : "star")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(isSaved ? StoryQuoteStyle.brass : ShopNowPage.accent.opacity(0.88))
                            .frame(width: shopReadingWall ? 44 : 36, height: shopReadingWall ? 44 : 36)
                            .background(StoryQuoteStyle.brass.opacity(isSaved ? 0.16 : 0.08), in: .circle)
                            .overlay(Circle().strokeBorder(StoryQuoteStyle.brass.opacity(isSaved ? 0.45 : 0.25), lineWidth: 0.9))
                            .contentShape(.circle)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isSaved ? "从唱片墙取下" : "收藏到唱片墙")
                    .accessibilityIdentifier("now-star")
                } else if !isCurrent {
                    // A work page's own pages elsewhere (豆瓣, 维基百科…) sit beside its title as the ☆ does on 此刻
                    // (0.5.70 (99), anson 12-10 「标题两行、副标题、两个按钮，最后才是正文。需要去做一下排版设计」): the
                    // story starts right under the title block instead of under a row of buttons.
                    ShopLookupLinks(entity: entity, lead: research.lead(for: entity.id) ?? research.lead(for: catalogID.rawValue), mode: .icons)
                }
            }
            HStack(spacing: 0) {
                Text(identityLine(display))
                    .foregroundStyle(onCreator != nil && entity.kind.isMusic && !isSeed ? ShopNowPage.accent : ShopNowPage.secondary)
                    .layoutPriority(1).lineLimit(1).contentShape(.rect).onTapGesture { onCreator?() }
                    .accessibilityIdentifier("now-identity")
                if let arrivalPhrase {
                    // Its own text: neither the creator link's colour nor its tap (C).
                    Text(" · " + arrivalPhrase).foregroundStyle(ShopNowPage.secondary).lineLimit(1).truncationMode(.middle)
                        .accessibilityIdentifier("now-arrival")
                }
                if let (text, target) = discoveryContext {
                    Button { onStoryName(target) } label: {
                        HStack(spacing: 3) {
                            Text(" · " + text).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium))
                        }
                    }.buttonStyle(.plain).foregroundStyle(ArtworkPalette.tx3).accessibilityIdentifier("discovery-context")
                }
            }.font(.custom("PingFangSC-Regular", fixedSize: ReadingType.identity(headerSize)))
                .frame(height: max(20, (ReadingType.identity(headerSize) * 1.34).rounded())).padding(.top, 5)
            if let url = library.catalog.works[catalogID]?.recognizedSong?.appleLink {
                Link(destination: url) {
                    Label("在 Apple Music 中聆听", systemImage: "arrow.up.right")
                        .font(.footnote.weight(.medium)).foregroundStyle(ShopNowPage.accent)
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("recognized-apple-link")
            }
            // REQ-1130 设计稿② (anson 11-30): the song that is playing gets no listen buttons at
            // all; a page whose song Apple Music really lacks gets ONE row — 去网易云听 + 去别处搜 —
            // and only after the store lookup has come back empty.
            let showFallback = library.prominentFallbackWork(catalogID) != nil
            if !isCurrent {
                let lookup = ShopLookupLinks(entity: entity, lead: research.lead(for: entity.id) ?? research.lead(for: catalogID.rawValue), mode: .actions)
                let actions = EntityActionButtons(entity: entity, queued: effectiveQueuedIDs.contains(entity.id), saved: effectiveSavedIDs.contains(entity.id),
                                                  excluding: ["豆瓣", "播放视频", "看频道"],
                                                  onNext: onNext, onSave: onSave, onWorks: onWorks)
                let work = library.catalog.work(catalogID)
                // The row under the title is for listening and watching only (the pages elsewhere moved beside the
                // title, 0.5.70 (99)); a film, a book or a game with nothing to play has no row at all.
                let listens = entity.kind.isMusic || work.isMusicWork || entity.kind == .video
                    || EntityActions.labels(entity, library: library).contains { !["豆瓣", "播放视频", "看频道"].contains($0) }
                if showFallback {
                    HStack(spacing: 8) {
                        actions.fixedSize(horizontal: true, vertical: false)
                        ElsewhereSearch(title: ElsewhereSearch.title(work), artist: work.creator.isEmpty ? entity.subtitle : work.creator)
                        Spacer(minLength: 0)
                    }.padding(.top, 10).transition(.opacity)
                } else if listens {
                    HStack(spacing: 8) {
                        ITunesStoreBadge(work: library.catalog.work(SeedLibraryBridge.workID(entity.id)))
                        actions
                        lookup
                    }.padding(.top, 10)
                }
            }
            // While the Wikipedia opening stands in for the story, the page's one status line or
            // action (在查 / 查幕后和更多关联 / 没连上…) stays above it, never under the bin.
            if (story == nil && introductionStory != nil) || (story != nil && research.jobs.values[entity.id]?.failure == .personalDailyBudget) { emptyStoryArea.padding(.top, 14) }
        }
    }

    private var storySnapshot: PullOutStorySnapshot? {
        #if DEBUG && targetEnvironment(simulator)
        if let item = StoryABReview.article {
            let story = Story(id: item.slug, entityID: entity.id, title: "", body: item.story,
                              source: Source(title: item.source, url: item.sourceURL))
            return .init(story: story, scope: item.scope, subject: nil, allowsRoot: true, readingWork: ShareCapture.sleeve(for: entity))
        }
        #endif
        guard let story else {
            // No behind-the-scenes story (yet): a non-music work reads its own Wikipedia opening in
            // the same place and with the same gestures — tap the dimmed lines or pull up to read it
            // all, pull back down to close — instead of a link that leaves the app.
            guard let intro = introductionStory else { return nil }
            return .init(story: intro, scope: "维基百科简介", subject: nil, allowsRoot: true, readingWork: ShareCapture.sleeve(for: entity))
        }
        return .init(story: story,
            scope: isSeed ? stories.scopeCaption(for: entity.id) : research.scope(for: entity.id, library: library),
            subject: isSeed ? nil : research.storyFocus(entity.id, library: library),
            allowsRoot: isSeed || research.storyAllowsRoot(entity.id), readingWork: ShareCapture.sleeve(for: entity))
    }

    @ViewBuilder private var emptyStoryArea: some View {
        VStack(alignment: .leading, spacing: 8) {
        // The reason a page was opened is said in its identity line now (C, anson 12-10), never a grey line of its own.
        if !isSeed, let job = research.jobs.values[entity.id], job.active {
            // A running lookup owns its configuration, even if the available
            // key/pass changes while it is in flight.
            DiscoveryProgressView(job: job)
        } else if !isSeed, !storySettings.usesOwnService, !OfficialService.offered, !trial.usable {
            // 0.5.68: a build without 番外's service (GitHub) until the reader sets up their own.
            HStack(spacing: 6) {
                Text("还没设置查歌服务").foregroundStyle(ArtworkPalette.tx3)
                Button("去设置") { openLookupService() }
                    .buttonStyle(.plain).foregroundStyle(ShopNowPage.accent)
                    .accessibilityIdentifier("discovery-service-setup")
            }
            .font(.system(size: 13)).accessibilityElement(children: .contain).accessibilityIdentifier("discovery-service-unset")
        } else if !isSeed, !storySettings.usesOwnService, !trial.usable, !(trial.hasPass && storyLoading) {
            if trial.updateRequired {
                Text(StoryModelError.updateRequired.rawValue).foregroundStyle(ArtworkPalette.tx3)
                    .font(.system(size: 13)).accessibilityIdentifier("discovery-update-required")
            } else {
                HStack(spacing: 4) {
                    Text(trial.connecting ? "正在连接查歌服务" : "暂时连不上查歌服务 ·")
                        .foregroundStyle(ArtworkPalette.tx3)
                    if !trial.connecting {
                        Button("重查") { Task { await trial.ensureOpenAccess(); onRetry() } }
                            .buttonStyle(.plain).foregroundStyle(ShopNowPage.accent)
                    }
                }
                .font(.system(size: 13)).accessibilityIdentifier("discovery-service-retry")
            }
        } else if storyLoading || (!isSeed && research.state(entity.id) == nil) {
            // The destination can draw before its transition has started the
            // lookup. Unknown is still waiting, never a completed empty page.
            StoryLoadingView(compact: true).padding(.horizontal, -26).frame(height: 40, alignment: .top)
        } else if !isSeed {
            if let job = research.jobs.values[entity.id] {
                switch job.phase {
                case .interrupted, .stopped:
                    statusAction(job.phase == .stopped ? "已停止" : "查到一半停了", action: "接着查")
                case .failed:
                    if job.failure == .personalDailyBudget {
                        HStack(spacing: 6) {
                            Text(StoryModelError.personalDailyBudget.rawValue).foregroundStyle(ArtworkPalette.tx3)
                            Button("用自己的 API Key") { openLookupService() }
                                .buttonStyle(.plain).foregroundStyle(ShopNowPage.accent)
                                .accessibilityIdentifier("daily-limit-own-key")
                            Button("联系作者") { utility?.show(.contact) }
                                .buttonStyle(.plain).foregroundStyle(ShopNowPage.accent)
                                .accessibilityIdentifier("daily-limit-contact")
                        }.font(.system(size: 13))
                    } else if job.failure == .updateRequired {
                        Text(StoryModelError.updateRequired.rawValue).foregroundStyle(ArtworkPalette.tx3)
                            .font(.system(size: 13)).accessibilityIdentifier("discovery-update-required")
                    } else if job.failure == .serviceBudget {
                        if isCurrent {
                            ResultFeedbackRecovery(message: DiscoveryJob.Failure.serviceBudget.line(provider: ""), onRetry: onRetry, onFeedback: openFeedback)
                        } else { statusAction(DiscoveryJob.Failure.serviceBudget.line(provider: ""), action: "重查") }
                    } else if let reason = job.failure, reason.isProviderSetting {
                        let provider = storySettings.preset?.name ?? ""
                        HStack(spacing: 4) {
                            Text(reason.line(provider: provider) + " ·").foregroundStyle(ArtworkPalette.tx3)
                            if reason == .balance {
                                Button("充值后重查", action: onRetry).buttonStyle(.plain).foregroundStyle(ShopNowPage.accent)
                            } else {
                                Button("去设置") { openLookupService() }.buttonStyle(.plain).foregroundStyle(ShopNowPage.accent)
                            }
                        }.font(.system(size: 13)).accessibilityIdentifier("discovery-provider-failure")
                        if isCurrent { ResultFeedbackRecovery(canRetry: false, onRetry: onRetry, onFeedback: openFeedback) }
                    } else if isCurrent {
                        // The real cause (AUDIT-1210 ⑥): 没连上网络 / 查得太频繁 / 查歌服务出错了（503）/ 这次的结果读不出来.
                        // Held back only for passing causes; a result that could not be read can be asked for again.
                        let cooling = job.failures >= 2 && Date().timeIntervalSince(job.startedAt) < 1800 && job.failure?.passing != false
                        ResultFeedbackRecovery(message: cooling && job.failure == .network ? "刚才两次都没连上网络，过会儿再查" : job.failureLine ?? "这次没查成",
                            canRetry: !cooling, onRetry: onRetry, onFeedback: openFeedback)
                    } else { statusAction(job.failureLine ?? "这次没查成", action: "重查") }
                case .done:
                    if job.storyResult == .notAsked {
                        Button("查故事 ›", action: onRetry).buttonStyle(.plain)
                            .font(.system(size: 13)).foregroundStyle(ShopNowPage.accent).accessibilityIdentifier("discovery-start")
                    } else if introductionStory != nil {
                        // A Wikipedia opening stands in for the story: one quiet line above it.
                        // One plain line for both (AUDIT-1210 ⑦): whether a written story failed the source check is ours to know.
                        Text("没找到有出处的故事")
                            .font(.system(size: 13)).foregroundStyle(ArtworkPalette.tx3).accessibilityIdentifier("discovery-no-story")
                        ResultFeedbackFooter(pages: research.pagesRead(entity.id, library: library),
                            deep: DeepDiveConfirmation.available(entity, hasModel: storySettings.hasKey, library: library, research: research),
                            onDeep: { confirmingDeep = true }, onFeedback: feedbackAction)
                    } else {
                        // 什么都没查到 (anson 11-18 17:30): one plain sentence where the story stands, how many
                        // pages were looked through, and 深挖 where 更多 sits. Nothing is made up to fill it.
                        NothingFoundNote(sentence: NothingFound.sentence(entity, rejected: job.storyResult == .rejected),
                            pages: research.pagesRead(entity.id, library: library),
                            deep: DeepDiveConfirmation.available(entity, hasModel: storySettings.hasKey, library: library, research: research),
                            animated: sawLoading, onFeedback: feedbackAction) { confirmingDeep = true }
                    }
                default: EmptyView()
                }
            } else if research.isContextOnly(entity.id) || research.state(entity.id) == .ready {
                Button("查故事和更多关联 ›", action: onRetry).buttonStyle(.plain)
                    .font(.system(size: 13)).foregroundStyle(ShopNowPage.accent).accessibilityIdentifier("discovery-start")
            } else if researchFailed {
                if isCurrent { ResultFeedbackRecovery(message: "这次没查成", onRetry: onRetry, onFeedback: openFeedback) }
                else { statusAction("这次没查成", action: "重查") }
            }
        }
        }
        .modifier(DeepDiveConfirmation(entity: entity, isPresented: $confirmingDeep))
    }
    private var feedbackAction: (() -> Void)? {
        guard isCurrent else { return nil }
        return { openFeedback() }
    }
    /// 设置 › 查歌服务, through the page's one sheet owner when there is one.
    private func openLookupService() {
        if let utility { utility.show(.lookupService) } else { showingModelSettings = true }
    }
    private func openFeedback() {
        onFeedback(ShopFeedbackCapture.snapshot(entity: entity, visit: visit, library: library,
            research: research, stories: stories, readers: readers))
    }
    private func statusAction(_ text: String, action: String) -> some View {
        HStack(spacing: 4) {
            Text(text + " ·").foregroundStyle(ArtworkPalette.tx3)
            Button(action, action: onRetry).buttonStyle(.plain).foregroundStyle(ShopNowPage.accent)
        }.font(.system(size: 13)).accessibilityIdentifier("discovery-recovery")
    }

    /// The opening of a non-music work's own Wikipedia article, read in place while there is no story.
    private var introductionStory: Story? {
        if entity.kind == .song, songIntroduction?.entityID == entity.id, pausedSong != nil { return songIntroduction }
        guard !isSeed, !entity.kind.isMusic else { return nil }
        let work = library.catalog.work(catalogID)
        guard !work.isMusicWork, let qid = work.knowledgeID, let context = contexts.values[qid],
              let source = context.introductionSource, let text = context.readingExcerpt ?? context.introduction,
              !text.isEmpty else { return nil }
        return Story(id: "wikipedia-introduction:" + qid, entityID: catalogID.rawValue, title: "", body: text, source: source)
    }


}

/// What the story slot says when a finished lookup found no story and nothing to put in the bin.
enum NothingFound {
    static func sentence(_ entity: SeedGraph.Entity, rejected: Bool) -> String {
        if rejected { return "没找到有出处的故事。" }
        let noun: String? = switch entity.kind {
        case .song: "这首歌"
        case .album: "这张专辑"
        case .film: "这部电影"
        case .tv: "这部剧"
        case .game: "这款游戏"
        case .video: "这支视频"
        case .book: "这本书"
        case .manga: "这部漫画"
        case .person, .group: nil
        }
        if let noun { return "还没有人写过" + noun + "的故事。" }
        return "还没有人写过" + entity.title + "的故事。"
    }
}

/// The story's own place and type, a shade quieter; under a hairline, how many pages were read
/// and 深挖 where 更多 normally stands. After a 深挖 the count grows and the button is gone.
private struct NothingFoundNote: View {
    let sentence: String
    let pages: Int
    let deep: Bool
    let onDeep: () -> Void
    let onFeedback: (() -> Void)?
    @ScaledMetric(relativeTo: .body) private var preferredBody: CGFloat = 16
    @State private var visible: Bool
    init(sentence: String, pages: Int, deep: Bool, animated: Bool, onFeedback: (() -> Void)? = nil, onDeep: @escaping () -> Void) {
        self.sentence = sentence; self.pages = pages; self.deep = deep; self.onDeep = onDeep; self.onFeedback = onFeedback
        _visible = State(initialValue: !animated)
    }
    var body: some View {
        let size = min(28, max(14, preferredBody)), small = min(22, max(14, preferredBody - 1))
        VStack(alignment: .leading, spacing: 0) {
            Text(sentence).font(.system(size: size)).lineSpacing(size * 0.5625)
                .foregroundStyle(ShopStyle.ink.opacity(0.66))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("discovery-no-story")
            ResultFeedbackFooter(pages: pages, deep: deep, onDeep: onDeep, onFeedback: onFeedback)
        }
        .opacity(visible ? 1 : 0)
        .onAppear {
            guard !visible else { return }
            // After the bin has been emptied (翻到箱底), not before.
            withAnimation(.easeOut(duration: 0.35).delay(0.8)) { visible = true }
        }
    }
}

private struct ShopPageMenuRegion: View {
    let entity: SeedGraph.Entity
    let visit: ShopBinVisit
    let feedbackEnabled: Bool
    let onFeedback: (ResultFeedbackSnapshot) -> Void
    let onNext: (SeedGraph.Entity) -> Void
    let onSave: (SeedGraph.Entity) -> Void
    let onRetry: () -> Void
    @Environment(Library.self) private var library
    @Environment(LeadResearch.self) private var research
    @Environment(OnDemandStories.self) private var stories
    @Environment(PullOutReaders.self) private var readers
    @Environment(\.shopUtilityPresentation) private var utility
    private var isSeed: Bool { SeedNowContent.contains(entity.id) && RecordShopArtReview.current == nil }
    private var storyLoading: Bool { !isSeed && research.state(entity.id) == .loading }
    private var catalogID: WorkID { library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)) }
    var body: some View {
        let _ = PerfAction.body("MenuRegion")
        let currentWork = library.catalog.work(catalogID)
        let fallbackOption: ShopPageMenu.FallbackOption? = {
            guard let platform = library.fallbackPlatform,
                  let title = library.fallbackActionTitle(for: currentWork) else { return nil }
            return .init(workID: catalogID, title: title, platform: platform)
        }()
        ShopPageMenu(isMusic: entity.kind.isMusic, canQueue: library.playbackPlatform == .apple && currentWork.isSong && currentWork.catalogRecordingID != nil,
                     canSave: false,
                     needsConnection: library.playbackPlatform == .apple && !library.musicConnected,
                     listenTitle: PlaybackPlatform.playTitle,
                     appleURL: library.playbackPlatform == .apple ? EntityActions.destination("在 Apple Music 打开", entity, library: library) : nil,
                     listenID: EntityActions.playbackID(entity, library: library),
                     fallbackOption: fallbackOption,
                     canRefresh: !isSeed && research.state(entity.id) != .loading,
                     isLoading: !isSeed && storyLoading,
                     hasSources: !feedbackEnabled && !library.catalog.relations(touching: catalogID).isEmpty,
                     onConnect: { Task { await library.connectMusic() } },
                     onNext: { onNext(entity) }, onSave: { onSave(entity) }, onRetry: onRetry,
                     onSources: { library.sourceSheet = catalogID }, onStop: { research.stop(entity.id) },
                     feedbackContextID: entity.id, onFeedback: feedbackEnabled ? { onFeedback(captureFeedback()) } : nil,
                     onSettings: feedbackEnabled ? { utility?.show(.settings) } : nil,
                     onContact: feedbackEnabled ? { utility?.show(.contact) } : nil,
                     onUpdate: feedbackEnabled ? { utility?.show(.update) } : nil)
            .equatable()
    }

    // Resolve only on the tap; the menu keeps its stable, non-observing body.
    private func captureFeedback() -> ResultFeedbackSnapshot {
        ShopFeedbackCapture.snapshot(entity: entity, visit: visit, library: library,
            research: research, stories: stories, readers: readers)
    }
}

/// Both entry points freeze the same visible result, resolved only when tapped.
@MainActor private enum ShopFeedbackCapture {
    static func snapshot(entity: SeedGraph.Entity, visit: ShopBinVisit, library: Library,
                         research: LeadResearch, stories: OnDemandStories, readers: PullOutReaders) -> ResultFeedbackSnapshot {
        let isSeed = SeedNowContent.contains(entity.id) && RecordShopArtReview.current == nil
        let catalogID = library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id))
        let reader = readers.reader(for: entity.id)
        let known: [CrateItem] = isSeed ? CrateInventory.items(for: entity.id) : research.navigationLeads(entity.id, library: library).compactMap { lead in
            guard let raw = WorkID(rawValue: lead.id) else { return nil }
            let id = library.catalog.canonicalID(for: raw)
            guard library.catalog.works[id] != nil else { return nil }
            var item = CrateItem(entity: SeedLibraryBridge.entity(for: id, in: library), relation: lead.label, path: lead.path ?? [entity.id, id.rawValue])
            item.note = lead.why
            return item
        }
        let items = CrateOrdering.ordered(known, from: entity.id, library: library)
        var current: PullOutStorySnapshot?
        if let story = isSeed ? stories.story(for: entity.id) : research.story(for: entity.id, library: library) {
            current = .init(story: story, scope: isSeed ? stories.scopeCaption(for: entity.id) : research.scope(for: entity.id, library: library),
                subject: isSeed ? nil : research.storyFocus(entity.id, library: library), allowsRoot: isSeed || research.storyAllowsRoot(entity.id))
        } else if !isSeed, !entity.kind.isMusic {
            let work = library.catalog.work(catalogID)
            if !work.isMusicWork, let qid = work.knowledgeID, let context = WorkContextStore.shared.values[qid],
               let source = context.introductionSource, let text = context.readingExcerpt ?? context.introduction, !text.isEmpty {
                current = .init(story: Story(id: "wikipedia-introduction:" + qid, entityID: catalogID.rawValue, title: "", body: text, source: source),
                    scope: "维基百科简介", subject: nil, allowsRoot: true)
            }
        }
        // What the reader sees wins: the pinned story while reading, else what the page drew,
        // else what research holds for this page.
        if current == nil { current = reader.shown }
        let hero = library.catalog.works[catalogID] == nil ? entity : SeedLibraryBridge.entity(for: catalogID, in: library)
        return .capture(entity: hero, library: library, story: reader.isReading ? reader.pinned ?? current : current,
            items: items, visibleIDs: Set(visit.inventory.visible(root: entity.id, available: items.map(\.id))), research: research,
            readingPinned: reader.isReading && reader.pinned != nil, lookupID: entity.id)
    }
}

/// The page menu only rebuilds when what it offers changes; playback ticks no longer redraw it while open.
/// Its body reads no observed state at all (anson 11-18 14:20: the menu kept flashing): reading
/// the player's snapshot here made every playback tick rebuild the open menu.
struct ShopPageMenu: View, @MainActor Equatable {
    struct FallbackOption: Equatable {
        let workID: WorkID
        let title: String
        let platform: PlaybackPlatform
    }
    let isMusic: Bool
    let canQueue: Bool
    var canSave = true
    let needsConnection: Bool
    let listenTitle: String
    let appleURL: URL?
    let listenID: WorkID?
    var fallbackOption: FallbackOption? = nil
    @Environment(Library.self) private var library
    let canRefresh: Bool
    var isLoading = false
    let hasSources: Bool
    let onConnect: () -> Void
    let onNext: () -> Void
    let onSave: () -> Void
    let onRetry: () -> Void
    let onSources: () -> Void
    var onStop: () -> Void = {}
    var canDeepDive = false
    var onDeepDive: () -> Void = {}
    var feedbackContextID = ""
    var onFeedback: (() -> Void)? = nil
    var onSettings: (() -> Void)? = nil
    var onContact: (() -> Void)? = nil
    var onUpdate: (() -> Void)? = nil
    @Environment(\.openURL) private var openURL
    static func == (a: Self, b: Self) -> Bool {
        a.isMusic == b.isMusic && a.canQueue == b.canQueue && a.appleURL == b.appleURL && a.listenID == b.listenID
            && a.fallbackOption == b.fallbackOption
            && a.canRefresh == b.canRefresh && a.isLoading == b.isLoading && a.hasSources == b.hasSources && a.canDeepDive == b.canDeepDive
            && a.needsConnection == b.needsConnection && a.listenTitle == b.listenTitle && a.canSave == b.canSave
            && a.feedbackContextID == b.feedbackContextID && (a.onFeedback != nil) == (b.onFeedback != nil)
            && (a.onSettings != nil) == (b.onSettings != nil)
    }
    var body: some View {
        Menu {
            if needsConnection { item("连接 Apple Music", "link", action: onConnect) }
            if let listenID { item(listenTitle, "play.fill") { library.listen(listenID) } }
            else if let appleURL { item("在 Apple Music 打开", "arrow.up.forward.app") { openURL(appleURL) } }
            if let fallbackOption {
                item(fallbackOption.title, "arrow.up.forward.app") { library.listenOnFallback(fallbackOption.workID) }
                    .accessibilityIdentifier("now-menu-fallback")
            }
            if let listenID, library.playbackPlatform != .apple {
                item("选择版本", "list.bullet") { library.listen(listenID, chooseVersion: true) }
            }
            if isMusic {
                if canQueue { item("下一首播放", "text.line.first.and.arrowtriangle.forward", action: onNext) }
                if canSave { item("稍后听", "clock", action: onSave).accessibilityIdentifier("now-save") }
            }
            if isLoading { item("停止查找", "stop", action: onStop).accessibilityIdentifier("lead-stop") }
            else if canRefresh { item("重查", "arrow.clockwise", action: onRetry).accessibilityIdentifier("lead-refresh") }
            if canDeepDive && !isLoading { item("深挖", "magnifyingglass", action: onDeepDive).accessibilityIdentifier("lead-deep") }
            if hasSources { item("来源", "text.quote", action: onSources) }
            if let onFeedback {
                Divider()
                item("反馈结果", "bubble.left", action: onFeedback).accessibilityIdentifier("now-feedback")
            }
            if let onSettings {
                Divider()
                item("设置", "gearshape", action: onSettings).accessibilityIdentifier("now-settings")
            }
            if let onContact { item("联系作者", "envelope", action: onContact).accessibilityIdentifier("now-contact") }
            if let onUpdate { item("本次更新", "sparkles", action: onUpdate).accessibilityIdentifier("now-update") }
        } label: { Image(uiImage: MenuSymbol.image("ellipsis")).frame(width: 28, height: 28) }
            .accessibilityLabel("更多").accessibilityIdentifier("now-more")
    }
    /// Menu rows carry pre-resolved symbol images: a named symbol is otherwise looked
    /// up in the asset catalog for every row each time a page builds its toolbar.
    private func item(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label { Text(title) } icon: { Image(uiImage: MenuSymbol.image(symbol)) } }
    }
}

/// SF Symbols resolved once per name and kept (template images, so tinting still applies).
@MainActor enum MenuSymbol {
    private static var cache: [String: UIImage] = [:]
    static func image(_ name: String) -> UIImage {
        if let known = cache[name] { return known }
        let image = (UIImage(systemName: name) ?? UIImage()).withRenderingMode(.alwaysTemplate)
        cache[name] = image
        return image
    }
}

/// Where to go from a work page, by what the work is (see WorkDestinations): watch a video,
/// read up on a film or book, find a song that is not in Apple Music.
struct ShopLookupLinks: View {
    let entity: SeedGraph.Entity
    let lead: Lead?
    /// `.actions`: what plays or shows the work (versions of a song, a video's pages), under the title.
    /// `.icons`: its pages elsewhere (豆瓣, 维基百科, TMDB…) as round marks beside the title (0.5.70 (99)).
    enum Mode { case actions, icons }
    var mode: Mode = .actions
    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL
    /// Bumped when the exact pages arrive, so the buttons switch from searches to the pages.
    @State private var resolved = 0
    @State private var showsSearch = false
    @State private var choosingRecording = false
    @State private var versions = RecordingVersionsStore.shared
    /// The store has been asked for this song's versions (found or not).
    @State private var versionsChecked = false
    private var work: Work { library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id))) }
    /// A song or piece the store has no direct link for: its versions are looked up.
    private var needsVersion: Bool { (work.isSong || work.isMusicWork) && work.appleMusicURL == nil }
    var body: some View {
        let _ = resolved
        let all = WorkDestinations.links(entity, library: library, lead: lead)
        // The marks beside the title are there from the start (a search mark becomes the page's own when it is found,
        // same mark, nothing moves); only the action row waits before offering searches.
        let links = mode == .icons ? all : all.filter { !$0.search || showsSearch }
        Group {
            switch mode {
            case .actions:
                HStack(spacing: 10) {
                    if needsVersion { versionButtons }
                    // A video's pages are where it is watched: they stay in the row.
                    ForEach(Array(links.filter { $0.watch || entity.kind == .video }.prefix(2))) { PageDestinationButton(link: $0) }
                }
                .frame(height: 38, alignment: .leading)
            case .icons:
                HStack(spacing: 10) {
                    ForEach(Array((entity.kind == .video ? [] : links.filter { !$0.watch }).prefix(2))) { link in
                        Button { link.open(with: openURL) } label: { PageMark(title: link.title) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(link.search ? "在\(link.title)搜索" : link.title)
                            .accessibilityIdentifier("lookup-" + link.title)
                            .transition(.opacity)
                    }
                }
            }
        }
        .sheet(isPresented: $choosingRecording) { RecordingPicker(entityID: entity.id) }
        .task(id: entity.id) {
            async let lookup: Void = resolveLinks()
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { showsSearch = true } }
            await lookup
        }
        .task(id: "versions:" + entity.id) {
            versionsChecked = false
            guard mode == .actions, needsVersion, library.playbackPlatform == .apple else { return }
            await RecordingVersionsStore.shared.load(work, library: library)
            withAnimation(.easeOut(duration: 0.2)) { versionsChecked = true }
        }
    }
    /// Found versions: play the first one right here, the others behind 能听的版本 (anson 11-18).
    /// None in the reader's store: copy the name or search elsewhere, at the least.
    @ViewBuilder private var versionButtons: some View {
        let _ = versions.revision
        let found = versions.versions(for: work, library: library)
        let ids = found.known + found.candidates
        if library.playbackPlatform != .apple || EntityActions.playbackID(entity, library: library) != nil {
            // The page already has its own 播放, or the reader listens on another platform.
            versionsButton
        } else if let first = ids.first {
            Button { library.listen(first) } label: {
                Label("播放", systemImage: "play.fill").lineLimit(1)
                    .font(.system(size: 13.5, weight: .medium)).padding(.horizontal, 16).frame(minHeight: 38).fixedSize()
            }
            .buttonStyle(.plain).foregroundStyle(ShopStyle.accent)
            .glassEffect(.regular.tint(ShopStyle.accent.opacity(0.18)).interactive(), in: .capsule)
            .disabled(library.playbackBusy)
            .accessibilityIdentifier("recording-play")
            if ids.count > 1 { versionsButton }
        } else if versionsChecked {
            ElsewhereSearch(title: ElsewhereSearch.title(work), artist: work.creator.isEmpty ? entity.subtitle : work.creator)
        } else {
            versionsButton
        }
    }
    private var versionsButton: some View {
        Button("能听的版本") { choosingRecording = true }
            .font(.system(size: 13.5, weight: .medium)).padding(.horizontal, 14).frame(minHeight: 38)
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityIdentifier("recording-versions")
    }
    private func resolveLinks() async {
        if await WorkDestinations.resolve(entity, library: library, lead: lead) {
            withAnimation(.easeOut(duration: 0.2)) { resolved += 1 }
        }
    }
}

/// A site as a round mark beside a work's title, in the shop's brass like 此刻's ☆: 豆瓣's 豆, Wikipedia's W, otherwise
/// the site's first letter (0.5.70 (99)).
struct PageMark: View {
    let title: String
    var body: some View {
        let glyph: String = switch title {
        case "豆瓣": "豆"
        case "维基百科": "W"
        default: String(title.prefix(1))
        }
        Text(glyph)
            .font(title == "维基百科" ? .custom("Georgia", fixedSize: 17) : .system(size: 15, weight: .semibold))
            .foregroundStyle(ShopNowPage.accent.opacity(0.92))
            .frame(width: 40, height: 40)
            .background(StoryQuoteStyle.brass.opacity(0.08), in: .circle)
            .overlay(Circle().strokeBorder(StoryQuoteStyle.brass.opacity(0.25), lineWidth: 0.9))
            .contentShape(.circle)
    }
}

/// One type scale for reading, on 此刻 and on every work page (0.5.70 (98)): the sizes at the system's default text size,
/// scaled by the reader's setting (`scaled`: a @ScaledMetric whose default is 26) and kept within what the page can hold.
enum ReadingType {
    static func factor(_ scaled: CGFloat) -> CGFloat { min(1.45, max(0.85, scaled / 26)) }
    static func title(_ scaled: CGFloat) -> CGFloat { (28 * factor(scaled)).rounded() }
    static func identity(_ scaled: CGFloat) -> CGFloat { 15 * factor(scaled) }
    static func label(_ scaled: CGFloat) -> CGFloat { 12.5 * factor(scaled) }
}

