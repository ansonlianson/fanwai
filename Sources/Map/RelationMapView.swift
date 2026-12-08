import SwiftUI

/// Relation map v2 (0.5.45, anson 11-30): one work in the middle, what touches it directly around
/// it in fixed places, the way back on the left. Tapping a neighbor walks to it.
struct RelationMapView: View {
    let root: String
    let initialFocus: String
    var queuedIDs: Set<String> = []
    var savedIDs: Set<String> = []
    var onEntity: (String) -> Void
    var onNext: (SeedGraph.Entity) -> Void
    var onSave: (SeedGraph.Entity) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(Library.self) private var library
    @Environment(LeadResearch.self) private var research
    @Environment(\.playbackTop) private var playbackTop
    @State private var map: RelationMapModel
    /// Per-frame gesture bookkeeping, deliberately not observed (a pan or pinch re-evaluates only
    /// the camera transform).
    @State private var interaction = MapInteraction()
    @State private var zoom = MapZoom()
    private var canonicalMapSignature: [String] {
        map.order.map { library.catalog.canonicalID(for: SeedLibraryBridge.workID($0)).rawValue }
    }
    @State private var cardID: String
    @State private var cardSwap = false
    @State private var listMode = false
    @State private var listRoot: String
    @State private var started = false
    @State private var cardHeight: CGFloat = 0
    @State private var bottomInset: CGFloat = 90
    @State private var work: [Task<Void, Never>] = []
    /// Bumped when the card's exact pages arrive, so its third button switches to them.
    @State private var linksRevision = 0
    @State private var versionsFor: String?
    @State private var sharing: ShareContent?
    @State private var contexts = WorkContextStore.shared
    /// Why the selected work is on the map: its sentence from the page it was found on.
    @State private var cardLead: Lead?
    @State private var cardLeadFor: String?
    /// What is drawn around the focus, computed when the reader walks (synchronously, so the walk
    /// animates in one transaction) and refreshed, throttled, when research adds facts.
    @State private var neighbors: [FocusNeighbor] = []
    @State private var stageEntities: [String: SeedGraph.Entity] = [:]
    @State private var neighborsFocus = ""
    private let store = RelationTrailStore()
    private var isDynamic: Bool { !SeedNowContent.contains(root) || RecordShopArtReview.current != nil }
    private func entity(_ id: String) -> SeedGraph.Entity? { Self.lookup(id, dynamic: isDynamic, library: library) }
    @MainActor static func lookup(_ id: String, dynamic: Bool, library: Library) -> SeedGraph.Entity? {
        if !dynamic { return SeedNowContent.entity(id) }
        let key = library.catalog.canonicalID(for: SeedLibraryBridge.workID(id))
        guard library.catalog.works[key] != nil else { return nil }
        let value = SeedLibraryBridge.entity(for: key, in: library)
        return .init(id: value.id, kind: value.kind, title: value.title, subtitle: value.subtitle,
                     artworkAsset: value.artworkAsset, fallbackGlyph: value.fallbackGlyph, hook: "", actions: value.actions)
    }
    private var palette: ArtworkPalette { .asset(entity(root)?.artworkAsset) }
    private var walkAnimation: Animation? {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.46, dampingFraction: 0.86)
    }

    init(root: String, initialFocus: String, initiallyListing: Bool = false, queuedIDs: Set<String> = [], savedIDs: Set<String> = [],
         onEntity: @escaping (String) -> Void, onNext: @escaping (SeedGraph.Entity) -> Void,
         onSave: @escaping (SeedGraph.Entity) -> Void) {
        self.root = root; self.initialFocus = initialFocus; self.queuedIDs = queuedIDs; self.savedIDs = savedIDs
        self.onEntity = onEntity; self.onNext = onNext; self.onSave = onSave
        var state = RelationTrailStore().load(root: root) ?? RelationMapModel(root: root)
        // Every visit starts at the page's own work (or the one it was opened for); the trail
        // stays saved for 收藏, but the picture is not a leftover of the last visit.
        state.setFocus(root)
        state.camera = MapCamera()
        _map = State(initialValue: state); _cardID = State(initialValue: root)
        _listRoot = State(initialValue: initiallyListing ? initialFocus : root)
        _listMode = State(initialValue: initiallyListing)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                if let art = RecordShopArtReview.current { RecordShopReviewBackdrop(art: art) }
                else if ShopPlates.shared.isAvailable { ShopMapBackdrop() }
                else { FeltBackdrop(palette: palette) }
                canvas(size: geometry.size)
                    .opacity(listMode ? 0 : 1).allowsHitTesting(!listMode)
                if listMode { relationList(size: geometry.size) }
                if !listMode {
                    breadcrumbs(size: geometry.size).padding(.top, 120)
                    if let entity = entity(cardID) {
                        bottomScrim
                        focusCard(entity).padding(.horizontal, 12)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                // Only a real change moves the stage (a line of text arriving), not every pixel.
                                guard abs(height - cardHeight) > 6 else { return }
                                withAnimation(cardHeight == 0 || reduceMotion ? nil : .easeOut(duration: 0.25)) { cardHeight = height }
                            }
                            .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, bottomInset)
                    }
                }
            }
            .clipped().ignoresSafeArea()
            .task { UsageStats.shared.record(.mapOpen, ["list": listMode ? "1" : "0"]); await prepare() }
            .onGeometryChange(for: CGFloat.self) { proxy in
                playbackTop.isFinite ? max(28, proxy.frame(in: .global).maxY-playbackTop+12)
                    : max(140, proxy.safeAreaInsets.bottom+90)
            } action: { bottomInset = $0 }
            .onChange(of: canonicalMapSignature) { _, _ in canonicalizeMap() }
        }
        .ignoresSafeArea()
        // Keep native navigation and playback occupancy consistent with the record page.
        .toolbar(.visible, for: .navigationBar).toolbar(.visible, for: .tabBar)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline).toolbarRole(.editor)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("视图", selection: $listMode) {
                    Text("关系图").tag(false)
                    Text("列表").tag(true)
                }.pickerStyle(.segmented).frame(width: 162).accessibilityIdentifier("map-segment")
            }
            // No trailing buttons: 看全图 and ⋯ did nothing he used, and the ☆ lives on each song's card (anson 11-20).
        }
        .foregroundStyle(ArtworkPalette.tx).tint(palette.ac.color)
        .sheet(isPresented: Binding(get: { versionsFor != nil }, set: { if !$0 { versionsFor = nil } })) {
            if let id = versionsFor { RecordingPicker(entityID: id) }
        }
        .sharePreview($sharing)
        .onChange(of: map) { _, state in store.scheduleSave(state) }
        .onChange(of: listMode) { _, listing in if listing { listRoot = map.focus } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { store.save(map) } }
        // Research landing while the map is open adds facts: redraw around the focus at most
        // every quarter second, never once per merged batch.
        .task(id: library.catalog.revision) {
            guard started else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            refreshNeighbors(animated: true)
        }
        .onDisappear { store.save(map); work.forEach { $0.cancel() }; work.removeAll() }
    }

    /// The stage: from under the breadcrumbs to just above the card.
    private func stageRect(_ size: CGSize) -> CGRect {
        let top: CGFloat = 166
        let reserve = max(cardHeight, 150) + bottomInset + 14
        return CGRect(x: 0, y: top, width: size.width, height: max(260, size.height - reserve - top))
    }

    private func canvas(size: CGSize) -> some View {
        let focus = map.focus
        let shown = neighborsFocus == focus ? neighbors : []
        return MapCameraCanvas(camera: map.camera, size: size, interaction: interaction, zoom: zoom,
                               onBegin: {}, onCommit: { camera, animated in
                                   withAnimation(animated && !reduceMotion ? .spring(response: 0.4, dampingFraction: 0.9) : nil) { map.camera = camera }
                               }) {
            RelationFocusStage(focus: focus, origin: map.nodes[focus]?.via, neighbors: shown, entities: stageEntities,
                               focusSubtitle: stageEntities[focus].map(identity) ?? "",
                               geometry: FocusGeometry(rect: stageRect(size)), reduceMotion: reduceMotion,
                               onTap: { tap($0) }, onPile: { listRoot = map.focus; listMode = true })
                .equatable()
        }
        .environment(zoom)
        .accessibilityElement(children: .contain).accessibilityIdentifier("relation-canvas")
        .accessibilityValue(mapAccessibilityValue)
    }
    /// Artists listed or placed on the map get their Apple Music photo.
    private func loadPhoto(_ id: String) {
        let work = library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(id)))
        if work.art.isEmpty, work.isPerson, work.id.rawValue.hasPrefix("apple:artist:") {
            Task { await WorkArtworkStore.shared.loadAppleArtist(String(work.id.rawValue.dropFirst("apple:artist:".count))) }
        }
    }

    private var mapAccessibilityValue: String {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-map-json") {
            let layout = FocusLayout.make(neighbors, origin: map.nodes[map.focus]?.via)
            let value: [String: Any] = [
                "root": root, "focus": map.focus, "origin": map.nodes[map.focus]?.via ?? "",
                "path": map.focusPath,
                "neighbors": neighbors.map { ["id": $0.id, "label": $0.label, "sector": "\($0.sector)",
                                              "cell": layout.cells[$0.id]?.rawValue ?? "", "more": $0.more] },
                "hidden": layout.hidden
            ]
            if let data = try? JSONSerialization.data(withJSONObject: value) { return String(decoding: data, as: UTF8.self) }
        }
        #endif
        let title = entity(map.focus)?.title ?? ""
        return "\(title)，\(neighbors.count) 件相关"
    }

    private func breadcrumbs(size: CGSize) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(Array(map.focusPath.enumerated()), id: \.element) { index, id in
                        if index > 0 { Text("›").font(.system(size: 12.5)).foregroundStyle(ArtworkPalette.tx3) }
                        Button(entity(id)?.title ?? "") { jump(to: id) }
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: size.width * 0.65)
                            .font(.system(size: 12.5, weight: id == map.focus ? .semibold : .regular)).padding(.horizontal, 6).padding(.vertical, 5)
                            .foregroundStyle(id == map.focus ? ArtworkPalette.paperInk : ArtworkPalette.tx2)
                            .background(id == map.focus ? ArtworkPalette.paper : .clear, in: .rect(cornerRadius: 4))
                            .buttonStyle(.plain).id(id).accessibilityIdentifier("map-crumb-" + id)
                    }
                }.padding(.horizontal, 16)
            }.scrollIndicators(.hidden)
                .onChange(of: map.focus) { _, id in reader.scrollTo(id, anchor: .trailing) }
        }.frame(height: 32)
    }

    // MARK: Walking

    /// Everything drawn around `focus` in `model`: its direct facts, the way back, and who they are.
    private func computeNeighbors(_ focus: String, in model: RelationMapModel) -> ([FocusNeighbor], [String: SeedGraph.Entity]) {
        let origin = model.nodes[focus]?.via
        var list = isDynamic
            ? FocusNeighbors.dynamic(focus: focus, root: root, origin: origin, originLabel: nil, library: library)
            : FocusNeighbors.seed(focus: focus, origin: origin, originLabel: nil)
        var entities: [String: SeedGraph.Entity] = [:]
        if let e = entity(focus) { entities[focus] = e }
        list = list.filter { neighbor in
            guard let e = entity(neighbor.id) else { return false }
            entities[neighbor.id] = e
            return true
        }
        if isDynamic {
            let layout = FocusLayout.make(list, origin: origin)
            for index in list.indices where layout.cells[list[index].id] != nil && list[index].id != origin {
                list[index].more = FocusNeighbors.more(list[index].id, focus: focus, library: library)
                loadPhoto(list[index].id)
            }
        }
        return (list, entities)
    }

    private func refreshNeighbors(animated: Bool) {
        let computed = computeNeighbors(map.focus, in: map)
        guard computed.0 != neighbors || computed.1 != stageEntities || neighborsFocus != map.focus else { return }
        withAnimation(animated && !reduceMotion ? .easeOut(duration: 0.25) : nil) {
            neighbors = computed.0; stageEntities = computed.1; neighborsFocus = map.focus
        }
    }

    private func tap(_ id: String) {
        EvalFrameWindow.observe("Map.focus")
        // The finger that rested on a sleeve during a pinch or pan lifts as a "tap"; it is not one.
        guard !interaction.pinching, Date().timeIntervalSince(interaction.touchedAt) > 0.3 else { return }
        if id == map.focus { onEntity(id); return }
        walk(to: id, label: neighbors.first { $0.id == id }?.label ?? "")
    }

    /// One transaction: the tapped work slides to the middle, the one we left goes left, the rest
    /// of the old ring fades, the new ring grows out of the middle (REQ-1130 设计稿① 动效).
    private func walk(to id: String, label: String) {
        var next = map
        next.walk(to: id, from: map.focus, label: label)
        let computed = computeNeighbors(next.focus, in: next)
        withAnimation(walkAnimation) {
            map = next
            map.camera = MapCamera()
            neighbors = computed.0; stageEntities = computed.1; neighborsFocus = next.focus
        }
        swapCard(to: next.focus)
        UsageStats.shared.record(.mapWalk, ["steps": String(min(next.nodes.count, 20)), "kind": entity(id)?.kind.rawValue ?? "other"])
    }

    /// A breadcrumb: straight to that stop, without replaying the steps in between.
    private func jump(to id: String) {
        guard id != map.focus, map.nodes[id] != nil else { return }
        var next = map
        next.setFocus(id)
        let computed = computeNeighbors(id, in: next)
        withAnimation(walkAnimation) {
            map = next
            map.camera = MapCamera()
            neighbors = computed.0; stageEntities = computed.1; neighborsFocus = id
        }
        swapCard(to: id)
    }

    private func swapCard(to id: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { cardSwap = true }
        work.append(Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140)); guard !Task.isCancelled else { return }
            cardID = id
            withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8)) { cardSwap = false }
        })
    }

    // 0.5.46 (anson 11-30): the map no longer starts lookups. Stepping to a work used to research
    // it in the background; its database results then arrived in batches and rebuilt the stage
    // while the reader was moving. The lookup starts when the work's own page is opened.

    private func prepare() async {
        EvalFrameWindow.observe("Map.open")
        canonicalizeMap()
        guard !started else { return }
        if initialFocus != root { openAt(initialFocus) }
        let computed = computeNeighbors(map.focus, in: map)
        neighbors = computed.0; stageEntities = computed.1; neighborsFocus = map.focus
        cardID = map.focus
        started = true
    }

    /// Opened for a work from the crate: walk the same path the crate drew (root → … → work).
    private func openAt(_ target: String) {
        if map.nodes[target] != nil { map.setFocus(target); return }
        let key = library.catalog.canonicalID(for: SeedLibraryBridge.workID(target))
        var path: [String] = [root, target]
        if isDynamic, let lead = research.navigationLeads(root, library: library).first(where: {
            library.catalog.canonicalID(for: SeedLibraryBridge.workID($0.id)) == key }), let leadPath = lead.path, leadPath.count >= 2 {
            path = [root] + leadPath.dropFirst().map { step in
                step == leadPath.last ? target : library.catalog.canonicalID(for: SeedLibraryBridge.workID(step)).rawValue
            }
        }
        for (from, to) in zip(path, path.dropFirst()) {
            let label = (isDynamic ? FocusNeighbors.dynamic(focus: from, root: root, origin: nil, originLabel: nil, library: library)
                                   : FocusNeighbors.seed(focus: from, origin: nil, originLabel: nil)).first { $0.id == to }?.label ?? ""
            map.walk(to: to, from: from, label: label)
        }
    }

    private func canonicalizeMap() {
        let before = map.order
        let canonicalRoot = library.catalog.canonicalID(for: SeedLibraryBridge.workID(root))
        let allIDs = map.order.map { library.catalog.canonicalID(for: SeedLibraryBridge.workID($0)) }
        func resolved(_ raw: String) -> String {
            let c = library.catalog.canonicalID(for: SeedLibraryBridge.workID(raw))
            if c == canonicalRoot { return root }
            return PublicCrateInventory.mapMusicAlias(for: c, among: allIDs, catalog: library.catalog).rawValue
        }
        map.canonicalize(resolved)
        guard before != map.order else { return }
        let next = resolved(cardID)
        cardID = next == canonicalRoot.rawValue ? root : next
        if started { refreshNeighbors(animated: false) }
    }
}

extension RelationMapView {
    private var scrimBase: Color {
        RecordShopArtReview.current?.base ?? (ShopPlates.shared.isAvailable ? ShopNowPage.base : palette.bg.color)
    }
    /// One ground colour from just above the card down to the screen's bottom edge, under the
    /// player and the tabs too, so nothing below the card shows a seam (MAP-COLLECTION-DESIGN §4.4).
    private var bottomScrim: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [scrimBase.opacity(0), scrimBase], startPoint: .top, endPoint: .bottom).frame(height: 32)
            scrimBase
        }
        .frame(height: max(0, cardHeight + bottomInset + 24))
        .frame(maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private struct CardButton: Identifiable {
        let id: String
        let title: String
        let symbol: String?
        var enabled = true
        var highlighted = false
        let action: () -> Void
    }
    /// 打开, then what this kind of work offers, then its first exact page; three at most.
    private func cardButtons(_ entity: SeedGraph.Entity) -> [CardButton] {
        _ = linksRevision
        var out = [CardButton(id: "open", title: "打开", symbol: "arrow.up.right") { onEntity(entity.id) }]
        let work = library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)))
        for action in actions(entity) where out.count < 3 {
            switch action {
            case _ where action == library.playbackPlatform.listenTitle:
                if library.playbackPlatform == .apple && playingNow(entity) { out.append(.init(id: action, title: "正在播放", symbol: "waveform", enabled: false) {}) }
                else { out.append(.init(id: action, title: library.playbackPlatform.listenTitle, symbol: "play.fill", enabled: !library.playbackBusy) { perform(action, on: entity) }) }
            case "下一首播放":
                let queued = completed(action, entity)
                out.append(.init(id: action, title: queued ? "已排下一首" : "下一首", symbol: queued ? "checkmark" : "text.line.first.and.arrowtriangle.forward",
                                 enabled: !queued && !library.playbackBusy, highlighted: queued) { perform(action, on: entity) })
            case _ where WorkVerb.isSave(action):
                // Music is kept with the card's ☆, not a button here.
                if entity.kind.isMusic { continue }
                let saved = completed(action, entity)
                out.append(.init(id: action, title: saved ? WorkVerb.saved(action) : action, symbol: WorkVerb.symbol(action, saved: saved),
                                 highlighted: saved) { perform(action, on: entity) })
            case "在 Apple Music 打开":
                out.append(.init(id: action, title: "Apple Music", symbol: "arrow.up.forward.app") { perform(action, on: entity) })
            default: break
            }
        }
        if out.count < 3, let fallback = library.fallbackPlatform, library.prominentFallbackWork(work.id) != nil {
            out.append(.init(id: "fallback", title: fallback.listenTitle, symbol: "arrow.up.forward.app", enabled: !library.listening.busy) {
                library.listenOnFallback(work.id)
            })
        }
        if out.count < 3, work.isMusicWork || (work.isSong && work.appleMusicURL == nil && library.playbackPlatform == .apple) {
            out.append(.init(id: "versions", title: "能听的版本", symbol: "music.note.list") { versionsFor = entity.id })
        }
        if out.count < 3 {
            let links = WorkDestinations.links(entity, library: library, lead: research.lead(for: entity.id))
            let titles = Set(out.map(\.title))
            if let link = links.first(where: { !$0.search && !titles.contains($0.title) }) ?? links.first(where: { !titles.contains($0.title) }) {
                out.append(.init(id: "link", title: link.search ? "搜" + link.title : link.title,
                                 symbol: link.search ? "magnifyingglass" : "arrow.up.right.square") { openURL(link.url) })
            }
        }
        return out
    }
    /// What the work is before who made it, as on its page: 「游戏 · 上海アリス幻樂団」.
    private func identity(_ entity: SeedGraph.Entity) -> String {
        let work = library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)))
        let prefix = ShopNowPage.kindPrefix(entity, work: work)
        // 「电影 · 2025」 already says what it is: never 「电影 · 电影 · 2025」.
        let word = prefix.replacingOccurrences(of: " · ", with: "")
        if !word.isEmpty, entity.subtitle == word || entity.subtitle.hasPrefix(word + " ") { return entity.subtitle }
        return prefix + entity.subtitle
    }
    /// The opening of the work's own Wikipedia article (free, sourced), for a card with no lead sentence.
    private func introduction(_ entity: SeedGraph.Entity) -> String? {
        guard !entity.kind.isMusic else { return nil }
        let work = library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)))
        guard let qid = work.knowledgeID, let context = contexts.values[qid], context.introductionSource != nil else { return nil }
        return context.readingExcerpt ?? context.introduction
    }
    private func starCapture(_ entity: SeedGraph.Entity) -> StarFeedbackCapture {
        let lead = cardLeadFor == entity.id ? cardLead : nil
        let detail = isDynamic && entity.id != root ? lead.map { $0.label + " · " + $0.why } : introduction(entity)
        return .capture(entity, library: library, research: research, map: map,
            detail: detail ?? "", relation: lead?.label ?? map.nodes[entity.id]?.label ?? "", surface: "relation-map")
    }
    private func focusCard(_ entity: SeedGraph.Entity) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Button { onEntity(entity.id) } label: {
                    HStack(spacing: 14) {
                        if ShopStyle.enabled { ShopObject(entity: entity, height: 58).shadow(color: .black.opacity(0.5), radius: 4, x: 2, y: 3) }
                        else { PhysicalObject(entity: entity, scale: cardScale(entity), palette: palette, showsDisc: false) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entity.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                .accessibilityIdentifier("map-card-title")
                            Text(identity(entity)).font(.system(size: 12.5)).foregroundStyle(ArtworkPalette.tx2).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(.rect)
                }.buttonStyle(.plain).accessibilityIdentifier("map-card-open")
                if ShareCapture.canShare(ids: shareWorkIDs(entity.id), library: library) {
                    Button {
                        sharing = ShareCapture.relation(ids: shareWorkIDs(entity.id), library: library)
                    } label: { Image(systemName: "square.and.arrow.up").frame(width: 40, height: 40).contentShape(.rect) }
                        .buttonStyle(.plain).accessibilityLabel("分享关联").accessibilityIdentifier("map-card-share")
                }
                // Every song on the map, the one it starts from included, is starred from its card.
                if entity.kind.isMusic {
                    ShopStarAction(entity: entity, onSave: onSave, onCapture: { starCapture(entity) }).font(.system(size: 19)).frame(width: 40, height: 40)
                }
            }
            if isDynamic, let lead = cardLead, cardLeadFor == entity.id, entity.id != root {
                Text(lead.label + " · " + lead.why).font(.system(size: 13.5)).lineSpacing(2.5).lineLimit(2)
                    .foregroundStyle(ArtworkPalette.tx.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12).accessibilityIdentifier("map-card-why")
            } else if cardLeadFor == entity.id, let intro = introduction(entity) {
                Text("\(Text("维基百科　").font(.system(size: 11.5)).foregroundStyle(ArtworkPalette.tx3))\(intro)")
                    .font(.system(size: 13)).lineSpacing(2.5).lineLimit(2).foregroundStyle(ArtworkPalette.tx2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12).accessibilityIdentifier("map-card-intro")
            }
            if isDynamic, research.state(entity.id) == .loading {
                if let job = research.jobs.values[entity.id] { DiscoveryProgressView(job: job, compact: true).padding(.top, 10) }
                else { ProgressView().controlSize(.small).tint(ArtworkPalette.tx3).padding(.top, 10).accessibilityLabel("正在查找") }
            }
            HStack(spacing: 8) {
                ForEach(cardButtons(entity)) { b in
                    Button(action: b.action) {
                        HStack(spacing: 5) {
                            if let symbol = b.symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                            Text(b.title).lineLimit(1).minimumScaleFactor(0.8)
                        }.frame(maxWidth: .infinity, minHeight: 22)
                    }
                    .font(.system(size: 13.5, weight: .medium)).buttonStyle(.glass)
                    .foregroundStyle(b.highlighted ? scrimAccent : ArtworkPalette.tx)
                    .disabled(!b.enabled)
                    .accessibilityIdentifier("map-action-" + b.id)
                }
            }.padding(.top, 14)
        }.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 14)
            .task(id: entity.id) {
                // Looked up once per card, never per frame of a pan or pinch.
                cardLead = relationLead(entity); cardLeadFor = entity.id
                let lead = research.lead(for: entity.id)
                let work = library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)))
                if !entity.kind.isMusic, let qid = work.knowledgeID { await WorkContextStore.shared.load(qid) }
                if await WorkDestinations.resolve(entity, library: library, lead: lead) { linksRevision += 1 }
            }
            .scaleEffect(cardSwap ? 0.985 : 1).offset(y: cardSwap ? 8 : 0)
            .accessibilityElement(children: .contain).accessibilityIdentifier("map-focus-card")
    }
    private var scrimAccent: Color { ShopStyle.enabled ? ShopStyle.accent : palette.ac.color }
    /// The lead sentence for this work, from the report that found it or from the bin of the page
    /// it hangs from on the map (the same sentence the crate's note shows).
    private func relationLead(_ entity: SeedGraph.Entity) -> Lead? {
        guard isDynamic, entity.id != root else { return nil }
        if let lead = research.lead(for: entity.id), !lead.why.isEmpty { return lead }
        let key = library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id))
        for parent in [map.nodes[entity.id]?.via, root].compactMap({ $0 }) {
            if let lead = research.navigationLeads(parent, library: library).first(where: {
                library.catalog.canonicalID(for: SeedLibraryBridge.workID($0.id)) == key }), !lead.why.isEmpty { return lead }
        }
        return nil
    }
    /// The song that is playing needs no play button on its own card.
    private func playingNow(_ entity: SeedGraph.Entity) -> Bool {
        if RecordShopArtReview.current != nil, entity.id == root { return true }
        guard let current = library.currentTrack else { return false }
        return library.catalog.canonicalID(for: current) == library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id))
    }
    private func cardScale(_ entity: SeedGraph.Entity) -> CGFloat {
        switch entity.kind.objectKind {
        case .film, .game, .book, .manga: 60 / PhysicalObject.baseSize(for: entity.kind).height
        case .person: 54/68
        case .video: 84/86
        default: 56/64
        }
    }
    private struct ListEntry {
        let relation: SeedGraph.Relation
        let detail: String
    }
    private var listEntries: [ListEntry] {
        let listID = library.catalog.canonicalID(for: SeedLibraryBridge.workID(listRoot))
        if !isDynamic {
            return SeedNowContent.connectionGraph.outgoing(from: listRoot).map { ListEntry(relation: $0, detail: "") }
        }
        let edges = PublicCrateInventory.directEdges(listID, catalog: library.catalog, researchProvider: nil)
        let candidateIDs = [listID] + edges.map { library.catalog.canonicalID(for: $0.other(than: listID)) }
        var seen = Set<String>()
        return edges.compactMap { edge -> ListEntry? in
            let otherRaw = library.catalog.canonicalID(for: edge.other(than: listID))
            let targetID = PublicCrateInventory.mapMusicAlias(for: otherRaw, among: candidateIDs, catalog: library.catalog)
            guard targetID != listID else { return nil }
            let targetEntity = SeedLibraryBridge.entity(for: targetID, in: library)
            guard seen.insert(targetEntity.id).inserted else { return nil }
            let label = DiscoveryPathPresentation.directLabel(edge, from: listID, catalog: library.catalog)
            let rawFact = edge.source.detail.components(separatedBy: "\n").first ?? ""
            let detail = DiscoveryNavigation.userFacingDetail(rawFact, sourceTitle: edge.source.title)
            return ListEntry(relation: .init(from: listRoot, to: targetEntity.id, label: label, via: nil), detail: detail)
        }
    }
    private var listGroups: [(title: String, rows: [ListEntry])] {
        func group(_ entry: ListEntry) -> String {
            let edge = entry.relation
            if ["收录歌曲", "包含曲目"].contains(edge.label) { return "收录歌曲" }
            if ["钢琴改编", "改编为", "动画化", "改编自", "改编版本", "翻唱版本", "混音自", "混音版本"].contains(edge.label) { return "改编与翻奏" }
            if let kind = entity(edge.to)?.kind, kind == .person || kind == .group { return "创作者" }
            if entity(edge.to)?.kind == .video { return "视频" }
            if ["收录于", "出自", "配乐来自", "片头曲出自", "片尾曲出自", "插曲出自", "主题曲出自", "原声出自", "配乐出自", "为此而作"].contains(edge.label) {
                return "出自"
            }
            return "关联"
        }
        return ["关联", "收录歌曲", "出自", "创作者", "改编与翻奏", "视频"].compactMap { title in
            let rows = listEntries.filter { group($0) == title }
            return rows.isEmpty ? nil : (title, rows)
        }
    }
    /// A lead found for the page the list is about, using projected navigation leads (with true
    /// edge labels and sanitized explanations) rather than raw unlabeled report nodes.
    private func listLead(_ id: String) -> Lead? {
        let key = library.catalog.canonicalID(for: SeedLibraryBridge.workID(id)).rawValue
        return research.navigationLeads(listRoot, library: library).first {
            library.catalog.canonicalID(for: SeedLibraryBridge.workID($0.id)).rawValue == key
        }
    }
    private func listCaption(_ entity: SeedGraph.Entity, _ entry: ListEntry) -> String {
        let edge = entry.relation
        let why: String
        if isDynamic {
            let leadWhy = listLead(entity.id)?.why.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sanitizedLeadWhy = DiscoveryNavigation.userFacingDetail(leadWhy, sourceTitle: "")
            why = !sanitizedLeadWhy.isEmpty ? sanitizedLeadWhy : entry.detail
        } else {
            why = ""
        }
        if !why.isEmpty {
            return edge.label.isEmpty ? why : edge.label + " · " + why
        }
        if entity.kind == .person || entity.kind == .group {
            return entity.subtitle.isEmpty ? edge.label : entity.subtitle
        }
        return entity.subtitle.isEmpty ? edge.label : entity.subtitle + " · " + edge.label
    }
    private func relationList(size: CGSize) -> some View {
        List {
            if let entity = entity(listRoot) {
                HStack(spacing: 16) {
                    if ShopStyle.enabled { ShopObject(entity: entity, height: 76, asSleeve: true).shadow(color: .black.opacity(0.5), radius: 5, x: 2, y: 4) }
                    else { PhysicalObject(entity: entity, palette: palette, showsDisc: false) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entity.title).font(.system(size: 20, weight: .bold))
                        if !entity.subtitle.isEmpty {
                            Text(entity.subtitle).font(.system(size: 13.5)).foregroundStyle(ArtworkPalette.tx2)
                        }
                    }
                }.padding(.vertical, 6).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            ForEach(listGroups, id: \.title) { group in
                Section {
                    ForEach(group.rows, id: \.relation.to) { entry in
                        let edge = entry.relation
                        if let entity = entity(edge.to) {
                            HStack(spacing: 14) {
                                Button {
                                    // A row of the work in focus: back to the picture, one step further.
                                    if listRoot == map.focus, neighbors.contains(where: { $0.id == entity.id }) {
                                        listMode = false
                                        walk(to: entity.id, label: edge.label)
                                    } else { onEntity(entity.id) }
                                } label: {
                                    HStack(spacing: 14) {
                                        Group {
                                            if ShopStyle.enabled { ShopObject(entity: entity, height: 52).shadow(color: .black.opacity(0.45), radius: 3, x: 1, y: 2) }
                                            else { PhysicalObject(entity: entity, scale: 50 / max(PhysicalObject.baseSize(for: entity.kind).width, PhysicalObject.baseSize(for: entity.kind).height), palette: palette, showsDisc: false) }
                                        }
                                            .frame(width: 56, height: 54)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(entity.title).font(.system(size: 15.5)).lineLimit(1)
                                            Text(listCaption(entity, entry))
                                                .font(.system(size: 13)).foregroundStyle(ArtworkPalette.tx2).lineLimit(!entry.detail.isEmpty ? 2 : 1)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }.buttonStyle(.plain).accessibilityIdentifier("map-list-" + entity.id)
                                Menu {
                                    if ShareCapture.canShare(path: [listRoot, entity.id], library: library) {
                                        Button("分享", systemImage: "square.and.arrow.up") { sharing = ShareCapture.relation(path: [listRoot, entity.id], library: library) }
                                    }
                                    ForEach(actions(entity), id: \.self) { action in
                                        Button(menuTitle(action, entity)) { perform(action, on: entity) }.disabled(!available(action, entity))
                                    }
                                    let rowWork = library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)))
                                    if let fallbackTitle = library.fallbackActionTitle(for: rowWork) {
                                        Button(fallbackTitle, systemImage: "arrow.up.forward.app") {
                                            library.listenOnFallback(rowWork.id)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis").frame(width: 44, height: 52).foregroundStyle(ArtworkPalette.tx2)
                                }.accessibilityLabel("更多").accessibilityIdentifier("map-menu-" + entity.id)
                            }.frame(minHeight: 66).listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 4))
                                .task(id: entity.id) { loadPhoto(entity.id) }
                                .listRowBackground(Color.clear).listRowSeparatorTint(ArtworkPalette.line)
                        }
                    }
                } header: {
                    Text(group.title).font(.system(size: 20, weight: .bold)).textCase(nil).foregroundStyle(ArtworkPalette.tx)
                }
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(ShopStyle.enabled ? AnyShapeStyle(Color.clear) : AnyShapeStyle(palette.bg.color))
            .contentMargins(.top, 112, for: .scrollContent).contentMargins(.bottom, 40, for: .scrollContent)
            .accessibilityIdentifier("relation-list")
    }
    private func actions(_ entity: SeedGraph.Entity) -> [String] {
        EntityActions.labels(entity, library: library).filter { !isDynamic || $0 != "看全部作品" }
    }
    private func sharePath(_ id: String) -> [String] {
        guard id != root else { return [] }
        let path = map.path(to: id)
        return path.count >= 2 ? path : [root, id]
    }
    private func shareWorkIDs(_ id: String) -> [WorkID] {
        sharePath(id).enumerated().map { index, raw in
            // The map canonicalizes non-root node keys. They are already catalog
            // IDs: `animenz` here is the video, not the seed's same-named person.
            if index > 0, let key = WorkID(rawValue: raw), library.catalog.works[library.catalog.canonicalID(for: key)] != nil {
                return key
            }
            return SeedLibraryBridge.workID(raw)
        }
    }
    private func completed(_ action: String, _ entity: SeedGraph.Entity) -> Bool {
        if action == "下一首播放" { return queuedIDs.contains(entity.id) }
        return WorkVerb.isSave(action) && SeedLibraryBridge.saved(entity, in: library)
    }
    private func available(_ action: String, _ entity: SeedGraph.Entity) -> Bool {
        switch action {
        case _ where action == library.playbackPlatform.listenTitle: return !library.playbackBusy
        case "下一首播放": return library.playbackPlatform == .apple && !library.playbackBusy
        case _ where WorkVerb.isSave(action): return entity.kind != .person && entity.kind != .group
        case "看全部作品": return true
        default: return destination(action, entity) != nil
        }
    }
    private func destination(_ action: String, _ entity: SeedGraph.Entity) -> URL? {
        EntityActions.destination(action, entity, library: library)
    }
    private func perform(_ action: String, on entity: SeedGraph.Entity) {
        switch action {
        case _ where action == library.playbackPlatform.listenTitle:
            library.listen(SeedLibraryBridge.workID(entity.id))
        case "下一首播放": onNext(entity)
        case _ where WorkVerb.isSave(action):
            // A second tap takes it back out; the button shows the change.
            if completed(action, entity) { SeedLibraryBridge.unsave(entity, in: library) } else { onSave(entity) }
        case "看全部作品": listRoot = entity.id; listMode = true
        case _ where library.playbackPlatform != .apple && action == library.playbackPlatform.searchTitle:
            EntityActions.searchInApp(entity, library: library)
        default: if let url = destination(action, entity) { openURL(url) }
        }
    }
    private func menuTitle(_ action: String, _ entity: SeedGraph.Entity) -> String {
        WorkVerb.isSave(action) && completed(action, entity) ? WorkVerb.saved(action) : action
    }
}

/// The camera scale while the map is pinched; observed only by views that size with it.
@MainActor @Observable final class MapZoom {
    var scale: CGFloat? = nil
}

/// Gesture state written every frame of a pan or pinch; deliberately not observed.
final class MapInteraction {
    var pinching = false
    var active = false
    var lastDrag = CGSize.zero
    var lastMagnification: CGFloat = 1
    /// Where the two fingers were last (the pinch's anchor when it settles back into range).
    var lastCentroid = CGPoint.zero
    /// When a finger last moved or pinched the map. A node's tap that lands with a pinch is not a
    /// choice.
    var touchedAt = Date.distantPast
}

/// Two-finger pinch that reports the live midpoint of the fingers. SwiftUI's MagnifyGesture only
/// has the start location, so the map used to scale about where the fingers first landed and
/// ignored them moving (anson 11-30: 「双指缩放的时候也能跟随手指左右上下移动」).
struct PinchFollowGesture: UIGestureRecognizerRepresentable {
    var onBegan: (CGPoint) -> Void
    var onChanged: (_ factor: CGFloat, _ centroid: CGPoint, _ delta: CGSize) -> Void
    var onEnded: (CGPoint) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var lastScale: CGFloat = 1
        var lastCentroid: CGPoint = .zero
        var touches = 0
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let recognizer = UIPinchGestureRecognizer()
        recognizer.delegate = context.coordinator
        recognizer.cancelsTouchesInView = true
        return recognizer
    }
    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        let p = context.converter.localLocation
        let c = context.coordinator
        switch recognizer.state {
        case .began:
            c.lastScale = recognizer.scale; c.lastCentroid = p; c.touches = recognizer.numberOfTouches
            onBegan(p)
        case .changed:
            // One finger lifted (or a second one landed): the midpoint jumps. Re-anchor, don't pan.
            if recognizer.numberOfTouches != c.touches {
                c.touches = recognizer.numberOfTouches; c.lastCentroid = p; c.lastScale = recognizer.scale
                return
            }
            let factor = recognizer.scale / max(c.lastScale, 0.0001)
            let delta = CGSize(width: p.x - c.lastCentroid.x, height: p.y - c.lastCentroid.y)
            c.lastScale = recognizer.scale; c.lastCentroid = p
            onChanged(factor, p, delta)
        case .ended, .cancelled, .failed:
            onEnded(c.lastCentroid)
        default: break
        }
    }
}

/// The map's camera while a finger is down. Only this view owns the live camera, so a frame of
/// a pan or pinch re-evaluates nothing but this transform; the page (card, breadcrumbs, toolbar)
/// is not touched until the commit.
struct MapCameraCanvas<Content: View>: View {
    let camera: MapCamera
    let size: CGSize
    let interaction: MapInteraction
    let zoom: MapZoom
    let onBegin: () -> Void
    /// The settled camera, and whether to animate into it (inertia, springing back into range).
    let onCommit: (MapCamera, Bool) -> Void
    let content: Content

    init(camera: MapCamera, size: CGSize, interaction: MapInteraction, zoom: MapZoom,
         onBegin: @escaping () -> Void, onCommit: @escaping (MapCamera, Bool) -> Void,
         @ViewBuilder content: () -> Content) {
        self.camera = camera
        self.size = size
        self.interaction = interaction
        self.zoom = zoom
        self.onBegin = onBegin
        self.onCommit = onCommit
        self.content = content()
    }
    @State private var live: MapCamera?

    var body: some View {
        let c = live ?? camera
        content
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .scaleEffect(c.scale, anchor: .topLeading).offset(x: c.x, y: c.y)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(.rect)
            // One finger pans; a moving finger cancels the tap of the sleeve it started on.
            .simultaneousGesture(DragGesture(minimumDistance: 4)
                .onChanged { value in
                    begin("Map.pan")
                    guard !interaction.pinching else { interaction.lastDrag = value.translation; return }
                    let delta = CGSize(width: value.translation.width - interaction.lastDrag.width,
                                       height: value.translation.height - interaction.lastDrag.height)
                    interaction.lastDrag = value.translation
                    var next = live ?? camera
                    next.x += delta.width; next.y += delta.height
                    set(next)
                }
                .onEnded { value in
                    interaction.touchedAt = Date(); interaction.lastDrag = .zero
                    guard !interaction.pinching else { return }
                    // Inertia: keep gliding a short way in the direction of the flick (Maps / Photos).
                    var glide = live ?? camera
                    glide.x += max(-260, min(260, value.velocity.width * 0.16))
                    glide.y += max(-260, min(260, value.velocity.height * 0.16))
                    commit(then: glide)
                })
            // Two fingers: scale about their live midpoint and follow it as it moves.
            .gesture(PinchFollowGesture(
                onBegan: { p in
                    begin("Map.pinch"); interaction.pinching = true; interaction.lastCentroid = p
                },
                onChanged: { factor, p, delta in
                    interaction.touchedAt = Date(); interaction.lastCentroid = p
                    var next = live ?? camera
                    next.x += delta.width; next.y += delta.height
                    next.zoomResisting(by: factor, at: p)
                    set(next)
                },
                onEnded: { p in
                    interaction.pinching = false; interaction.touchedAt = Date()
                    let current = live ?? camera
                    commit(then: current.settled(at: p))
                }))
            .onChange(of: camera) { _, _ in if !interaction.active { live = nil } }
    }
    private func begin(_ name: String) {
        interaction.touchedAt = Date()
        if !interaction.active { interaction.active = true; EvalFrameWindow.observe(name); onBegin() }
    }
    private func set(_ next: MapCamera) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            live = next
            if (zoom.scale ?? camera.scale) != next.scale { zoom.scale = next.scale }
        }
    }
    /// Both recognisers can be live at once; commit only when the last one ends. The camera lands
    /// where the fingers left it, then animates to `target` when that differs (glide, spring back).
    private func commit(then target: MapCamera) {
        interaction.active = false
        guard let now = live else { return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { onCommit(now, false); live = nil; zoom.scale = nil }
        if target != now { onCommit(target, true) }
    }
}
