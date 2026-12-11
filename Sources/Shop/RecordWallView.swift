import SwiftUI
import UIKit

/// The shared world stays mounted under both tabs. These scroll views provide the wall’s
/// gestures, accessibility and existing record actions in the same world coordinates.
struct RecordWallView: View, @MainActor Equatable {
    /// What the wall is drawn from. The actions reach the root view's state through its storage, so an older copy of
    /// them does the same thing; comparing only the values keeps the wall (48 records, the search paper, its rows)
    /// from being evaluated again each time the root view is (0.5.70).
    static func == (a: Self, b: Self) -> Bool {
        a.now == b.now && a.nowPlaying == b.nowPlaying && a.searchRequest == b.searchRequest
            && a.wallRootReset == b.wallRootReset && a.bottomInset == b.bottomInset && a.embedInSpatialStage == b.embedInSpatialStage
    }
    let now: SeedGraph.Entity?
    let nowPlaying: Bool
    var onOpen: (WorkID) -> Void
    var onInspect: (WorkID) -> Void
    var onTrail: (String) -> Void
    var onClue: (WorkID) -> Void = { _ in }
    var onNext: (WorkID) -> Void
    var onSearch: () -> Void
    var onNow: () -> Void
    var searchRequest: Int = 0
    var wallRootReset: Int = 0
    var bottomInset: CGFloat = 96
    var embedInSpatialStage: Bool = false

    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var camera = WallCamera.shared
    @State private var annotating: String?
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var confirmingRemoval = false
    @State private var showingHistory = false
    @State private var wallPosition = ScrollPosition(edge: .top)
    @State private var shelfMeasure: PerfAction?
    @State private var shelfPosition = ScrollPosition(edge: .leading)
    @State private var cachedKept: [WorkID] = []
    /// 收藏 as hung: one record per album (REQ-1208), newest first.
    @State private var keptStacks: [AlbumStack] = []
    @State private var wallEntities: [WorkID: SeedGraph.Entity] = [:]
    /// Every song on the shelf, the songs behind each record included.
    @State private var cachedRecents: [WorkID] = []
    /// 最近听过 as it stands on the shelf: one record per album, newest first.
    @State private var recentStacks: [AlbumStack] = []
    @State private var cachedTotalMusicRecents = 0
    @State private var cachedWalks: [WorkID: String] = [:]
    @State private var onlyTrails = false
    @State private var pullArmed = false
    @State private var inlineSearchActive = false
    @State private var searchGeneration = 0
    @State private var searchOrigin: CGFloat = 0
    @State private var pendingQuery: DispatchWorkItem?
    @State private var searchAtTop = true
    private var searchText: String { camera.searchText }
    @State private var searchModel = UnifiedSearchModel()
    @State private var searchHistory = SearchHistory.shared
    @State private var handledSearchRequest = 0
    @State private var trackingPull = false
    @State private var returningPull = false
    @State private var offsets = WallOffsets()


    private func isMusic(_ id: WorkID) -> Bool {
        let work = library.catalog.work(id)
        return work.isSong || work.isAlbum || work.isMusicWork
    }
    private var nowID: WorkID? { now.map { library.catalog.canonicalID(for: SeedLibraryBridge.workID($0.id)) } }
    private var displayedStacks: [AlbumStack] {
        onlyTrails ? keptStacks.filter(hasWalk) : keptStacks
    }
    private func hasWalk(_ stack: AlbumStack) -> Bool { stack.members.contains { cachedWalks[$0] != nil } }
    /// A stack counts as many 件 as the saved songs it takes down.
    private var selectedItemCount: Int {
        keptStacks.reduce(0) { $0 + (selected.contains(Self.selectionID($1)) ? $1.members.count : 0) }
    }
    private static func selectionID(_ stack: AlbumStack) -> String { "music:" + stack.key.rawValue }
    private struct ShelfInputs: Equatable {
        let revision: Int
        let recent: [WorkID]
        let saved: [WorkID]
        let now: WorkID?
    }
    private var shelfRefreshKey: ShelfInputs {
        ShelfInputs(revision: library.catalog.revision, recent: library.recent, saved: library.saved, now: nowID)
    }
    private func wallEntity(_ id: WorkID) -> SeedGraph.Entity {
        wallEntities[id] ?? SeedLibraryBridge.entity(for: id, in: library)
    }
    /// The records' works and, for a stack, its album (the slip's title).
    private var wallEntityIDs: Set<WorkID> {
        Set(cachedKept + cachedRecents + keptStacks.filter(\.isGroup).map(\.key) + recentStacks.filter(\.isGroup).map(\.key))
    }

    private func syncToolbarState() {
        if camera.wallCanMultiselect != (!cachedKept.isEmpty) { camera.wallCanMultiselect = !cachedKept.isEmpty }
        if camera.wallSelecting != selecting { camera.wallSelecting = selecting }
        if camera.wallSelectedCount != selectedItemCount { camera.wallSelectedCount = selectedItemCount }
        if camera.wallInlineSearchActive != inlineSearchActive { camera.wallInlineSearchActive = inlineSearchActive }
    }

    /// O(N) cached shelf + kept derivation: never runs during scroll and never runs O(N^2) isSameSong.
    /// Both hang one record per album (REQ-1208); the songs of an album go behind its record.
    private func refreshShelfAndKept() {
        let catalog = library.catalog
        let albumKey: (WorkID) -> WorkID = { AlbumStack.key(for: $0, in: catalog) }
        let nextKept = catalog.canonicalIDs(library.saved).filter(isMusic)
        let nextStacks = AlbumStack.group(nextKept, key: albumKey)
        if cachedKept != nextKept || keptStacks != nextStacks {
            if reduceMotion {
                cachedKept = nextKept; keptStacks = nextStacks
            } else {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                    cachedKept = nextKept; keptStacks = nextStacks
                }
            }
        }

        var seenIDs = Set<WorkID>()
        var seenKeys = Set<String>()
        var nowKey: String?
        if let nowID {
            seenIDs.insert(nowID)
            let w = catalog.work(nowID)
            let key = Self.dedupKey(w)
            if !key.isEmpty { nowKey = key; seenKeys.insert(key) }
        }

        var accepted: [WorkID] = []
        var totalMusic = (now != nil ? 1 : 0)
        for raw in library.recent {
            let id = catalog.canonicalID(for: raw)
            guard let work = catalog.works[id], isMusic(id) else { continue }
            guard seenIDs.insert(id).inserted else { continue }
            let key = Self.dedupKey(work)
            if !key.isEmpty && !seenKeys.insert(key).inserted { continue }
            if let nowID, accepted.count < 28, nowKey == nil || key != nowKey {
                if library.isSameSong(id, nowID) { continue }
            }
            totalMusic += 1
            if accepted.count < 200 { accepted.append(id) }
        }
        let stacks = Array(AlbumStack.group(accepted, key: albumKey).prefix(24))
        recentStacks = stacks
        cachedRecents = stacks.flatMap(\.members)
        cachedTotalMusicRecents = totalMusic
        syncToolbarState()
    }

    private static func dedupKey(_ work: Work) -> String {
        let t = (work.discovery?.canonicalTitle ?? work.title)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !t.isEmpty else { return "" }
        let c = work.creator.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t + "|" + c
    }

    private func reloadWalksAsync() {
        let trails = RelationTrailStore()
        let visibleIDs = Set(cachedKept + cachedRecents)
        let prefix = "redesign.graphTrail."
        let candidates: [(WorkID, String, Data)] = trails.roots().compactMap { root in
            let cid = library.catalog.canonicalID(for: SeedLibraryBridge.workID(root))
            guard visibleIDs.contains(cid),
                  let data = trails.defaults.data(forKey: prefix + root) else { return nil }
            return (cid, root, data)
        }
        Task {
            let found: [WorkID: String] = await Task.detached(priority: .userInitiated) {
                var result: [WorkID: String] = [:]
                let decoder = JSONDecoder()
                for (cid, root, data) in candidates {
                    if let map = try? decoder.decode(RelationMapModel.self, from: data), map.nodes.count > 1 {
                        result[cid] = root
                    }
                }
                return result
            }.value
            if found != cachedWalks {
                cachedWalks = found
            }
        }
    }

    var body: some View {
        let _ = PerfAction.body("RecordWallView")
        ZStack(alignment: .top) {
            GeometryReader { geo in
                let unit = geo.size.width / 402
                let count = reviewing ? 48 : displayedStacks.count
                let last = ShopWorld.pieceOrigin(max(0, count-1))
                let contentHeight = max(geo.size.height, (last.y + ShopWorld.pieceHeight + 200)*unit)
                scene(size: geo.size).opacity(offsets.sceneOpacity)
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        wallControls(unit: unit)
                        if cachedKept.isEmpty && !reviewing {
                            // Hidden while a record's slip is open: on an empty wall the hint sat just under the slip
                            // of a record on the shelf and read as part of it (TF 12-05 「预览问题」).
                            emptyWall(layout: RecordWallLayout(width: geo.size.width))
                                .opacity(selectedSlip == nil ? 1 : 0)
                                .animation(.easeOut(duration: 0.2), value: selectedSlip == nil)
                        } else if displayedStacks.isEmpty && onlyTrails && !reviewing {
                            Text("还没有挖出线索的收藏").font(.system(size: 13.5))
                                .foregroundStyle(ShopStyle.secondary).offset(x: 32*unit, y: ShopWorld.firstRow*unit)
                        }
                    }
                    .frame(width: geo.size.width, height: contentHeight, alignment: .topLeading)
                    .id("wall-top")
                }
                .opacity(camera.progress == 1 ? 1 : 0)
                .scrollPosition($wallPosition)
                .scrollBounceBehavior(.always, axes: .vertical)
                .scrollIndicators(.hidden)
                .scrollDisabled(inlineSearchActive)
                .allowsHitTesting(!camera.isTransitioning && !inlineSearchActive)
                .contentMargins(.top, 0, for: .scrollContent)
                .contentMargins(.bottom, bottomInset, for: .scrollContent)
                .onScrollPhaseChange { old, phase, context in
                    let offset = (context.geometry.contentOffset.y + context.geometry.contentInsets.top) / unit
                    let over = max(0, -offset)
                    if phase == .interacting && !inlineSearchActive && !selecting && annotating == nil {
                        trackingPull = true
                        returningPull = false
                        updatePull(over)
                    } else if old == .interacting && trackingPull {
                        trackingPull = false
                        if over >= 52 { activateInlineSearch(fromPull: true) }
                        else { returningPull = over > 0; updatePull(over) }
                    } else if phase == .idle {
                        returningPull = false
                        resetPull()
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                    guard unit > 0, offset.isFinite else { return }
                    offsets.wall = offset / unit
                    camera.wallScroll = offsets.wall
                    if !inlineSearchActive && (trackingPull || returningPull) {
                        let over = max(0, -offsets.wall)
                        updatePull(over)
                        if over == 0 { returningPull = false }
                    }
                }
                .onChange(of: wallRootReset) { _, _ in
                    if inlineSearchActive { dismissInlineSearch() }
                    if selecting {
                        withAnimation(WallCamera.snappyControlSpring) {
                            selected.removeAll()
                            selecting = false
                            syncToolbarState()
                        }
                    }
                    withAnimation(WallCamera.appleFluidSpring) {
                        wallPosition.scrollTo(edge: .top)
                        shelfPosition.scrollTo(edge: .leading)
                    }
                }
                .accessibilityIdentifier("wall-scroll")
                .accessibilityValue(reviewing ? String(format: "%.3f", offsets.wall) : "")
                if let slip = selectedSlip, camera.progress == 1 {
                    WallSlipLayer(slip: slip, unit: unit, wall: offsets.wall, dismiss: { PerfAction("slip-close").finish(after: 0.7); annotating = nil }).id(slip.key)
                        .animation(.snappy(duration: 0.25), value: slip.key)
                }
            }
            .ignoresSafeArea()

            GeometryReader { geo in
                let unit = geo.size.width / 402
                Color(red: 8/255, green: 6/255, blue: 4/255)
                    .opacity(inlineSearchActive ? 0.55 : 0)
                    .allowsHitTesting(inlineSearchActive)
                    .onTapGesture { dismissInlineSearch() }
                let paperTop = 118 * unit
                let paperHeight = max(0, geo.size.height - paperTop)
                // 0.5.70 (98), anson 12-10 「唱片墙往下拉的时候下面会看到」: the paper rose from the bottom edge, through the
                // dock, for a pull that goes down. It now unrolls downward from under the search field, the way the wall was
                // pulled — its words stay where they will be read, and only its leading edge (with a little shadow) travels.
                searchPaper
                    .frame(width: geo.size.width, height: paperHeight)
                    .background(CluePaperSurface())
                    .mask(alignment: .top) { Rectangle().frame(height: inlineSearchActive ? paperHeight : 0) }
                    .overlay(alignment: .top) {
                        PaperEdgeShadow().rotationEffect(.degrees(180))
                            .offset(y: inlineSearchActive ? paperHeight : 0)
                            .opacity(inlineSearchActive ? 1 : 0)
                    }
                    .overlay(alignment: .top) {
                        PaperEdgeShadow().offset(y: -PaperEdgeShadow.height).opacity(inlineSearchActive ? 1 : 0)
                    }
                    .offset(y: paperTop)
                    .allowsHitTesting(inlineSearchActive)
                    .accessibilityHidden(!inlineSearchActive)
            }.ignoresSafeArea(.container).allowsHitTesting(inlineSearchActive)
        }
        .background(Color(red: 0.082, green: 0.058, blue: 0.042))
        .modifier(StandaloneWallToolbarModifier(
            active: !embedInSpatialStage,
            inlineSearchActive: inlineSearchActive,
            selecting: selecting,
            selectedCount: selectedItemCount,
            canMultiselect: !cachedKept.isEmpty,
            onSearch: { activateInlineSearch(fromPull: false) },
            onStartSelect: { startSelecting() },
            onConfirmRemove: { confirmingRemoval = true },
            onDoneSelect: { finishSelecting() }
        ))
        .task(id: shelfRefreshKey) { refreshShelfAndKept() }
        .task(id: wallEntityIDs) {
            let ids = wallEntityIDs
            // Track the catalogue and artwork read by the existing identity bridge.
            // Finger movement and selection changes do not reconstruct every record.
            let snapshots = Observations {
                Dictionary(uniqueKeysWithValues: ids.map { ($0, SeedLibraryBridge.entity(for: $0, in: library)) })
            }
            for await snapshot in snapshots {
                guard !Task.isCancelled else { return }
                wallEntities = snapshot
            }
        }
        .task(id: library.catalog.revision) { reloadWalksAsync() }
        .onAppear {
            if cachedKept.isEmpty && cachedRecents.isEmpty { refreshShelfAndKept() }
            else { syncToolbarState() }
            reloadWalksAsync()
            #if DEBUG && targetEnvironment(simulator)
            if reviewing, let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--req-slip=") }) {
                annotating = String(arg.dropFirst("--req-slip=".count))
            }
            #endif
            if let over = WorldReview.number("over") { camera.wallPullProgress = min(1, over / 52) }
            if let start = WorldReview.number("start-scroll") {
                DispatchQueue.main.async { wallPosition.scrollTo(y: start * UIScreen.main.bounds.width / 402) }
            }
            if WorldReview.number("search") == 1 { activateInlineSearch(fromPull: false) }
            if searchRequest != handledSearchRequest {
                handledSearchRequest = searchRequest
                activateInlineSearch(fromPull: false)
            }
        }
        .onChange(of: selecting) { _, _ in syncToolbarState() }
        .onChange(of: selected.count) { _, _ in syncToolbarState() }
        .onChange(of: inlineSearchActive) { _, _ in syncToolbarState() }
        .onChange(of: camera.searchCancelTick) { _, _ in dismissInlineSearch() }
        .onChange(of: camera.searchSubmitTick) { _, _ in searchModel.run(searchText, scope: .music, library: library) }
        .onChange(of: camera.wallSearchTick) { _, _ in
            guard embedInSpatialStage else { return }
            activateInlineSearch(fromPull: false)
        }
        .onChange(of: camera.wallToggleSelectTick) { _, _ in
            guard embedInSpatialStage else { return }
            if selecting { finishSelecting() } else { startSelecting() }
        }
        .onChange(of: camera.wallRemoveSelectedTick) { _, _ in
            guard embedInSpatialStage, selecting, !selected.isEmpty else { return }
            confirmingRemoval = true
        }
        .onChange(of: searchRequest) { _, next in
            guard next != handledSearchRequest else { return }
            handledSearchRequest = next
            activateInlineSearch(fromPull: false)
        }
        .onChange(of: searchText + ":" + library.playbackPlatform.rawValue) { _, _ in
            pendingQuery?.cancel()
            guard inlineSearchActive else { return }
            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { searchModel.run("", scope: .music, library: library); return }
            let query = DispatchWorkItem { searchModel.run(trimmed, scope: .music, library: library) }
            pendingQuery = query
            DispatchQueue.main.asyncAfter(deadline: .now() + (trimmed.count >= 2 || trimmed.hasPrefix("https://") ? 0.45 : 0.8), execute: query)
        }
        .onDisappear { pendingQuery?.cancel() }
        .onChange(of: searchModel.link) { _, id in
            if let id, inlineSearchActive {
                dismissInlineSearch()
                onInspect(id)
            }
        }
        .confirmationDialog("从唱片墙取下所选？", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("取下 \(selectedItemCount) 件", role: .destructive, action: removeSelected)
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $showingHistory) {
            WallHistorySheet(onOpen: { id in showingHistory = false; onOpen(id) })
                .presentationDetents([.medium, .large]).presentationBackground { ShopPageBackdrop() }
        }
        .onChange(of: camera.progress) { _, p in
            // Clean up transient search/popover states if leaving the wall
            if p < 0.05 {
                annotating = nil
                if inlineSearchActive { dismissInlineSearch() }
                resetPull()
                trackingPull = false; returningPull = false
            } else if p > 0.95 {
                offsets.wall = camera.wallScroll
                offsets.shelf = camera.shelfScroll
            }
        }
    }

    private func startSelecting() {
        annotating = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
        withAnimation(WallCamera.snappyControlSpring) {
            selected.removeAll()
            selecting = true
            syncToolbarState()
        }
    }

    private func finishSelecting() {
        withAnimation(WallCamera.snappyControlSpring) {
            selected.removeAll()
            selecting = false
            syncToolbarState()
        }
    }

    // MARK: the shelf: the record playing, then the ones before it

    private var reviewing: Bool {
        #if DEBUG && targetEnvironment(simulator)
        WorldReview.enabled
        #else
        false
        #endif
    }

    private typealias Record = ShopWorldScene.Record
    private var worldRecords: (stand: Record?, recent: [Record], saved: [Record]) {
        #if DEBUG && targetEnvironment(simulator)
        if WorldReview.enabled {
            return (Record(review: "pool", index: -1),
                    WorldReview.strip.enumerated().map { Record(review: $1, index: $0, hasTrail: $0 == 1 || $0 == 3) },
                    (0..<48).map { Record(review: WorldReview.frames[$0 % WorldReview.frames.count], index: $0, hasTrail: $0 % 2 == 1) })
        }
        #endif
        // One record per album and nothing hung behind it (anson 12-09: stacked sleeves looked
        // odd; the song list in the slip is enough).
        func record(_ stack: AlbumStack) -> Record {
            var record = Record(wallEntity(stack.front))
            record.hasTrail = hasWalk(stack)
            return record
        }
        return (now.map(Record.init), recentStacks.map(record), displayedStacks.map(record))
    }
    private func scene(size: CGSize) -> some View {
        let data = worldRecords
        return WallSceneViewport(stand: data.stand, recent: data.recent, saved: data.saved,
                                 total: reviewing ? 28 : cachedTotalMusicRecents, onlyTrails: onlyTrails,
                                 playing: reviewing ? WorldReview.number("play") != 0 : nowPlaying, offsets: offsets,
                                 filter: !cachedKept.isEmpty || reviewing)
    }
    @ViewBuilder private func wallControls(unit: CGFloat) -> some View {
        if let now {
            Button(action: onNow) { Color.clear.contentShape(.rect) }
                .frame(width: ShopWorld.standKit.width*unit, height: ShopWorld.standKit.height*unit)
                .offset(x: ShopWorld.standKit.minX*unit, y: ShopWorld.standKit.minY*unit)
                .accessibilityLabel(now.title).accessibilityIdentifier("wall-now")
        }
        let items = recentStacks
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(items, id: \.key) { stack in
                    let entity = wallEntity(stack.isGroup ? stack.key : stack.front)
                    WallRecordHit(id: "recent-" + stack.handle.rawValue, title: SongTitlePresentation(entity.title).title, caption: entity.subtitle,
                                  size: CGSize(width: ShopWorld.sleeve*unit, height: ShopWorld.sleeveHeight*unit),
                                  annotating: $annotating)
                        .frame(width: ShopWorld.stripStep*unit, alignment: .leading)
                }
                if !items.isEmpty {
                    Button { showingHistory = true } label: { Color.clear.frame(width: 56*unit,height: 60*unit).contentShape(.rect) }
                        .accessibilityLabel("全部最近听过，共 \(cachedTotalMusicRecents) 首").accessibilityIdentifier("wall-history")
                }
                #if DEBUG && targetEnvironment(simulator)
                if reviewing { Color.clear.frame(width: CGFloat(WorldReview.strip.count)*ShopWorld.stripStep*unit) }
                #endif
            }.scrollTargetLayout()
        }
        .contentMargins(.leading, (ShopWorld.stripFirstX-ShopWorld.stripClipX)*unit, for: .scrollContent)
        .onScrollPhaseChange { _, phase in
            if phase == .interacting && shelfMeasure == nil { shelfMeasure = PerfAction("shelf") }
            if phase == .idle { shelfMeasure?.finish(); shelfMeasure = nil }
        }
        .scrollIndicators(.hidden).scrollPosition($shelfPosition).scrollTargetBehavior(.viewAligned)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { _, offset in
            guard unit > 0, offset.isFinite else { return }
            offsets.shelf = offset/unit
            camera.shelfScroll = offsets.shelf
        }
        .frame(width: (402-ShopWorld.stripClipX)*unit, height: ShopWorld.sleeveHeight*unit)
        .offset(x: ShopWorld.stripClipX*unit, y: ShopWorld.stripTop*unit)
        .accessibilityIdentifier("wall-shelf")
        .accessibilityValue(reviewing ? String(format:"%.3f",offsets.shelf) : "")
        ForEach(Array(displayedStacks.enumerated()), id: \.element.key) { i, stack in
            let origin = ShopWorld.pieceOrigin(i)
            frame(stack, rect: CGRect(x: origin.x*unit, y: origin.y*unit, width: ShopWorld.piece*unit, height: ShopWorld.pieceHeight*unit))
        }
        if !cachedKept.isEmpty || reviewing {
            Button {
                withAnimation(.snappy(duration: 0.25)) { onlyTrails.toggle() }
            } label: {
                Color.clear.frame(width: 34*unit, height: 34*unit).contentShape(.circle)
            }.buttonStyle(.plain).accessibilityLabel(onlyTrails ? "显示全部收藏" : "仅看有线索")
                .accessibilityIdentifier("wall-filter-trails")
                .offset(x: (ShopWorld.filterButtonCenter.x-17)*unit, y: (ShopWorld.filterButtonCenter.y-17)*unit)
        }
    }

    // MARK: the frames

    /// A record on the wall; a stack is picked, slipped and taken down as one record.
    @ViewBuilder private func frame(_ stack: AlbumStack, rect: CGRect) -> some View {
        let entity = wallEntity(stack.isGroup ? stack.key : stack.front)
        let selectionID = Self.selectionID(stack)
        Color.clear.frame(width: rect.width, height: rect.height)
            .overlay(alignment: .topTrailing) {
                if selecting {
                    Image(systemName: selected.contains(selectionID) ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .medium)).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, FanwaiPalette.cobalt).padding(5)
                }
            }
            .overlay {
                if selecting {
                    Button { if !selected.insert(selectionID).inserted { selected.remove(selectionID) } } label: { Color.clear.contentShape(.rect) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(entity.title).accessibilityValue(selected.contains(selectionID) ? "已选择" : "未选择")
                        .accessibilityIdentifier("collection-select-" + stack.handle.rawValue)
                } else {
                    WallRecordHit(id: stack.handle.rawValue, title: SongTitlePresentation(entity.title).title,
                                  caption: entity.subtitle, size: rect.size,
                                  annotating: $annotating)
                }
            }
            .offset(x: rect.minX, y: rect.minY)
    }

    private var selectedSlip: WallSlip? {
        guard let key = annotating else { return nil }
        let recent = key.hasPrefix("recent-")
        let stacks = recent ? recentStacks : displayedStacks
        if let index = stacks.firstIndex(where: { (recent ? "recent-" : "") + $0.handle.rawValue == key }) {
            let stack = stacks[index]
            let front = wallEntity(stack.front)
            guard stack.isGroup else {
                return WallSlip(key: key, rect: recordRect(index, recent: recent), title: SongTitlePresentation(front.title).title,
                                caption: front.subtitle, record: Record(front), hasTrail: hasWalk(stack),
                                items: wallActions(for: stack.front, entity: front, kept: !recent))
            }
            // An album's slip names the album and lists the songs saved from it, newest first.
            // One song is always picked (the newest to begin with); the actions below act on
            // that song, and tapping another row moves the pick (anson 12-09: 「想清楚逻辑」).
            let album = wallEntity(stack.key)
            let rows = stack.members.map { id in
                let entity = wallEntity(id)
                return WallSlipRow(id: id.rawValue, title: id == stack.key ? "整张专辑" : SongTitlePresentation(entity.title).title,
                                   items: wallActions(for: id, entity: entity, kept: !recent))
            }
            return WallSlip(key: key, rect: recordRect(index, recent: recent), title: SongTitlePresentation(album.title).title,
                            caption: album.subtitle, record: Record(front), hasTrail: hasWalk(stack),
                            items: rows[0].items, rows: rows)
        }
        #if DEBUG && targetEnvironment(simulator)
        if reviewing, key == "c4" || key == "r0" {
            let shelf = key == "r0"
            let record = shelf ? worldRecords.recent[0] : worldRecords.saved[4]
            let labels = ["翻看", "线索", "播放", "下一首", shelf ? "收藏" : "取下"]
            let icons = ["opticaldisc", "trail", "play.fill", "text.line.first.and.arrowtriangle.forward", shelf ? "star" : "trash"]
            return WallSlip(key: key, rect: recordRect(shelf ? 0 : 4, recent: shelf),
                            title: shelf ? "JANE DOE" : "First Love", caption: shelf ? "米津玄师、宇多田光" : "宇多田光",
                            record: record, hasTrail: true, items: zip(labels, icons).map {
                                WallPopoverAction(title: $0, symbol: $1, style: $0 == "取下" ? .destructive : .normal, action: {})
                            })
        }
        #endif
        return nil
    }

    private func recordRect(_ index: Int, recent: Bool) -> CGRect {
        if recent {
            return CGRect(x: ShopWorld.stripX(index) - offsets.shelf, y: ShopWorld.stripTop,
                          width: ShopWorld.sleeve, height: ShopWorld.sleeveHeight)
        }
        return CGRect(origin: ShopWorld.pieceOrigin(index), size: CGSize(width: ShopWorld.piece, height: ShopWorld.pieceHeight))
    }

    private func wallActions(for id: WorkID, entity: SeedGraph.Entity, kept: Bool) -> [WallPopoverAction] {
        var list: [WallPopoverAction] = [
            WallPopoverAction(title: "翻看", symbol: "opticaldisc", style: .primary) { onInspect(id) }
        ]
        list.append(WallPopoverAction(title:"线索",symbol:"trail",style:.normal) {
            if let root = cachedWalks[id] { onTrail(root) } else { onClue(id) }
        })
        // A song plays; a whole album plays where Apple Music has it as one selection.
        let work = library.catalog.work(id)
        let playable = work.isSong || (library.playbackPlatform == .apple && work.queueSelection != nil)
        if playable {
            list.append(WallPopoverAction(title: "播放", symbol: "play.fill", style: .normal) { library.listen(id) })
        }
        if library.playbackPlatform == .apple, playable, library.next != id {
            list.append(WallPopoverAction(title: "下一首", symbol: "text.line.first.and.arrowtriangle.forward", style: .normal) { onNext(id) })
        }
        if kept {
            list.append(WallPopoverAction(title: "取下", symbol: "trash", style: .destructive) {
                library.withStarFeedback(.capture(entity, library: library, surface: "collection")) { library.toggleSaved(id) }
            })
        } else if !cachedKept.contains(id) {
            list.append(WallPopoverAction(title: "收藏", symbol: "star", style: .normal) {
                library.withStarFeedback(.capture(entity, library: library, surface: "collection")) { try? SeedLibraryBridge.save(entity, into: library) }
            })
        }
        return list
    }

    private func removeSelected() {
        withAnimation(.spring(response: 0.44, dampingFraction: 0.88)) {
            for stack in keptStacks where selected.contains(Self.selectionID(stack)) {
                for id in stack.members {
                    let entity = SeedLibraryBridge.entity(for: id, in: library)
                    library.withStarFeedback(.capture(entity, library: library, surface: "collection")) { library.toggleSaved(id) }
                }
            }
            selected.removeAll()
            selecting = false
            syncToolbarState()
        }
    }

    private func emptyWall(layout: RecordWallLayout) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "star").font(.system(size: 20, weight: .light)).foregroundStyle(ShopStyle.accent)
            Text("点歌名旁的 ☆，这首歌就挂到唱片墙").font(.system(size: 14)).foregroundStyle(ShopStyle.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(width: layout.width - 64)
        .offset(x: 32, y: layout.wallTop + 40)
        .accessibilityElement(children: .combine).accessibilityIdentifier("wall-empty")
    }

    // MARK: In-place search (seamless morph from pull capsule + trailing 取消 glide)

    private func updatePull(_ over: CGFloat) {
        guard WorldReview.number("over") == nil else { return }
        camera.wallPullProgress = min(1, over / 52)
        if trackingPull && over >= 52 && !pullArmed {
            UISelectionFeedbackGenerator().selectionChanged()
            pullArmed = true
        } else if over < 40 { pullArmed = false }
    }
    private func resetPull() {
        camera.wallPullProgress = 0
        pullArmed = false
    }

    private func activateInlineSearch(fromPull: Bool) {
        guard !inlineSearchActive else { return }
        let measure = PerfAction("search")
        searchOrigin = max(0, offsets.wall)
        searchGeneration += 1
        let generation = searchGeneration
        moveSearchCamera(opening: true, generation: generation)
        withAnimation(.smooth(duration: 0.5), completionCriteria: .removed) {
            inlineSearchActive = true
            camera.wallInlineSearchActive = true
            resetPull()
        } completion: {
            measure.finish()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard inlineSearchActive, generation == searchGeneration else { return }
                camera.searchFocusTick += 1
            }
        }
    }

    private func moveSearchCamera(opening: Bool, generation: Int) {
        let target: CGFloat = opening ? -52 : searchOrigin
        if searchOrigin <= 200 {
            withAnimation(.smooth(duration: 0.5), completionCriteria: .removed) {
                offsets.searchHold = target
            } completion: {
                if !opening && searchGeneration == generation { offsets.searchHold = nil }
            }
        } else {
            withAnimation(.easeOut(duration: 0.15), completionCriteria: .removed) {
                offsets.sceneOpacity = 0
            } completion: {
                guard searchGeneration == generation else { return }
                offsets.searchHold = opening ? target : nil
                withAnimation(.easeIn(duration: 0.25)) { offsets.sceneOpacity = 1 }
            }
        }
    }

    private func dismissInlineSearch() {
        guard inlineSearchActive else { return }
        searchGeneration += 1
        moveSearchCamera(opening: false, generation: searchGeneration)
        pendingQuery?.cancel()
        searchModel.cancel()
        withAnimation(.smooth(duration: 0.5)) {
            inlineSearchActive = false
            camera.wallInlineSearchActive = false
            camera.searchText = ""
            resetPull()
        }
    }

    private var inlineSearchRecentIDs: [WorkID] {
        var seen = Set<WorkID>()
        var seenKeys = Set<String>()
        var accepted: [WorkID] = []
        let source = searchHistory.ids + (nowID.map { [$0] } ?? []) + cachedRecents
        for raw in source {
            let id = library.catalog.canonicalID(for: raw)
            guard let work = library.catalog.works[id], work.isSong || work.isMusicWork else { continue }
            guard seen.insert(id).inserted else { continue }
            let key = Self.dedupKey(work)
            if !key.isEmpty && !seenKeys.insert(key).inserted { continue }
            accepted.append(id)
            if accepted.count >= 16 { break }
        }
        return accepted
    }

    private var inlineSearchSongResults: [WorkID] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let remote = searchModel.remote[.songs] ?? []
        let local = library.catalog.localMatches(trimmed).filter {
            !remote.contains($0) && UnifiedSearchSection.of(library.catalog.work($0)) == .songs
        }
        var seen = Set<WorkID>()
        return (remote + local.prefix(5)).filter { seen.insert(library.catalog.canonicalID(for: $0)).inserted }
    }

    private var searchPaper: some View {
        let empty = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return GeometryReader { geo in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if empty {
                        Text("最近搜索").font(.system(size: 12, weight: .semibold)).tracking(0.6)
                            .foregroundStyle(CluePaper.accent).frame(height: 26, alignment: .topLeading)
                    }
                    #if DEBUG && targetEnvironment(simulator)
                    if reviewing && empty {
                        ForEach([["jane","JANE DOE","米津玄师、宇多田光"],["firstlove","First Love","宇多田光"],["koe","声の形","牛尾宪辅"],["mcml","Merry Christmas Mr. Lawrence","坂本龙一"]], id: \.first) { row in
                            searchRow(title: row[1], creator: row[2]) {
                                Image(uiImage: WorldReview.image(row[0]) ?? UIImage()).resizable().scaledToFill()
                            }
                        }
                    } else { searchRows(empty: empty) }
                    #else
                    searchRows(empty: empty)
                    #endif
                    if !empty, searchModel.pending.contains(.music) {
                        Text("正在找歌曲…").foregroundStyle(CluePaper.ink2)
                    } else if !empty, let err = searchModel.failed[.music] {
                        Text(err).foregroundStyle(CluePaper.ink2)
                        Button("重试") { searchModel.run(searchText, scope: .music, library: library) }
                    } else if !empty && inlineSearchSongResults.isEmpty
                                && searchModel.query == searchText.trimmingCharacters(in: .whitespacesAndNewlines) {
                        // 0.5.70: the model keeps the trimmed words, so a search ending in a space never matched and the
                        // paper stayed blank; and the words are set on the paper, not in the system's grey placeholder.
                        Text("没找到「\(searchText.trimmingCharacters(in: .whitespacesAndNewlines))」")
                            .foregroundStyle(CluePaper.ink2).accessibilityIdentifier("search-none")
                    }
                }.padding(.leading, 24).padding(.trailing, 22).padding(.top, 20)
            }.scrollDismissesKeyboard(.interactively).accessibilityIdentifier("search-results")
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 0 } action: { _, atTop in searchAtTop = atTop }
            .simultaneousGesture(DragGesture().onEnded { value in
                if searchAtTop && value.translation.height > abs(value.translation.width) { dismissInlineSearch() }
            })
        }
    }
    @ViewBuilder private func searchRows(empty: Bool) -> some View {
        ForEach(empty ? inlineSearchRecentIDs : inlineSearchSongResults, id: \.self) { id in
            let entity = SeedLibraryBridge.entity(for: id, in: library)
            let work = library.catalog.work(id)
            Button {
                searchHistory.add(id)
                dismissInlineSearch()
                onInspect(id)
            } label: {
                searchRow(title: SongTitlePresentation(entity.title).title, creator: VerifiedDisplayName.creator(work, catalog: library.catalog)) {
                    ShopCover(artwork: entity.artworkAsset, title: entity.title, workID: id)
                }
            }.buttonStyle(.plain).accessibilityIdentifier("search-result-" + id.rawValue)
            .contextMenu {
                if work.isSong { Button("播放") { library.listen(id) } }
                if empty { Button("移除", role: .destructive) { searchHistory.remove(id) } }
            }
        }
    }
    private func searchRow<Cover: View>(title: String, creator: String, @ViewBuilder cover: () -> Cover) -> some View {
        HStack(alignment: .top, spacing: 16) {
            cover().frame(width: 50, height: 50).clipped().shadow(color: .black.opacity(0.25), radius: 4.5, y: 5).padding(.top, 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.custom(DesignFonts.editorialName, fixedSize: 17.5)).foregroundStyle(CluePaper.ink).lineLimit(1)
                Text(creator).font(.system(size: 12.5)).foregroundStyle(CluePaper.ink2).lineLimit(1).padding(.top, 4)
                Spacer()
                CluePaper.rule.frame(height: 0.5)
            }.padding(.top, 12)
        }.frame(height: 70).contentShape(.rect)
    }
}

@Observable private final class WallOffsets {
    var wall: CGFloat = 0
    var shelf: CGFloat = 0
    var searchHold: CGFloat?
    var sceneOpacity = 1.0
}

// Only the scene observes continuous scroll offsets. The hit controls and their catalogue
// lookups remain stable during a drag.
private struct WallSceneViewport: View {
    let stand: ShopWorldScene.Record?
    let recent: [ShopWorldScene.Record]
    let saved: [ShopWorldScene.Record]
    let total: Int
    let onlyTrails: Bool
    let playing: Bool
    let offsets: WallOffsets
    let filter: Bool
    private let camera = WallCamera.shared
    var body: some View {
        let _ = PerfAction.body("WallSceneViewport")
        let e = WorldReview.number("e") ?? camera.progress
        ShopWorldScene(stand: camera.clueOld.map(ShopWorldScene.Record.init) ?? stand,
                       arriving: camera.clueNew.map(ShopWorldScene.Record.init), level: camera.level,
                       recent: recent, saved: saved, total: total, onlyTrails: onlyTrails, playing: playing,
                       e: e, wall: e == 0 ? 0 : offsets.searchHold ?? WorldReview.number("wall") ?? WorldReview.number("over").map { -$0 } ?? offsets.wall,
                       shelf: WorldReview.number("shelf") ?? offsets.shelf, filter: filter).equatable()
    }
}

private struct StandaloneWallToolbarModifier: ViewModifier {
    let active: Bool
    let inlineSearchActive: Bool
    let selecting: Bool
    let selectedCount: Int
    let canMultiselect: Bool
    let onSearch: () -> Void
    let onStartSelect: () -> Void
    let onConfirmRemove: () -> Void
    let onDoneSelect: () -> Void

    func body(content: Content) -> some View {
        if active {
            content
                .navigationTitle("").navigationBarTitleDisplayMode(.inline).toolbarRole(.editor)
                .toolbar(inlineSearchActive ? .hidden : .visible, for: .navigationBar)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if selecting {
                            Button(action: onConfirmRemove) { Image(systemName: "trash").frame(width: 28, height: 28) }
                                .disabled(selectedCount == 0)
                                .accessibilityLabel("从唱片墙取下所选").accessibilityValue("已选择 \(selectedCount) 件")
                                .accessibilityIdentifier("collection-remove-selected")
                            Button(action: onDoneSelect) { Image(uiImage: MenuSymbol.image("checkmark")).frame(width: 28, height: 28) }
                                .accessibilityLabel("完成").accessibilityIdentifier("collection-selection-done")
                        } else {
                            Button(action: onSearch) { Image(systemName: "magnifyingglass").frame(width: 28, height: 28) }
                                .accessibilityLabel("搜索").accessibilityIdentifier("wall-search")
                            Button(action: onStartSelect) { Image(uiImage: MenuSymbol.image("checkmark.circle")).frame(width: 28, height: 28) }
                                .disabled(!canMultiselect).accessibilityLabel("多选").accessibilityIdentifier("collection-multiselect")
                        }
                    }
                }
        } else {
            content
        }
    }
}

struct RecordWallLayout {
    let width: CGFloat
    var zoom: CGFloat { width / 3112 }
    var sleeve: CGFloat { 624 * zoom }
    var nowX: CGFloat { (69 + 111) * zoom }
    var shelfTop: CGFloat { (262 + 650) * zoom }
    var ledgeTop: CGFloat { (854 + 650) * zoom }
    var ledgeHeight: CGFloat { 54 * zoom }
    func recentX(_ index: Int) -> CGFloat { nowX + (1039 + CGFloat(index) * 780) * zoom }
    var wallTop: CGFloat { (1420 + 650) * zoom }
    static func nowSleeve(width: CGFloat, lift: CGFloat) -> CGRect {
        let k = width / 1206
        return CGRect(x: 111 * k, y: 262 * k - lift, width: 624 * k, height: 624 * k)
    }


}

/// Unified Spatial Camera & Toolbar Coordinator between 此刻 and 唱片墙 (0.5.59):
/// - Driven by a single uninterrupted Apple fluid spring (`progress ∈ [0, 1]`, `0 = 此刻`, `1 = 唱片墙`).
/// - Eliminates all multi-step `Task.sleep` timers, 1-frame TabView cuts, and scroll-dislocation bugs.
@MainActor @Observable final class WallCamera {
    static let shared = WallCamera()

    /// Apple's canonical fluid spatial spring: immediate velocity, zero overshoot bounce, silky deceleration, 100% interruptible.
    static let appleFluidSpring = Animation.spring(response: 0.48, dampingFraction: 0.96, blendDuration: 0.12)
    /// Crisp Apple micro-interaction spring for toolbar symbols, multi-select badges, and search morphing.
    static let snappyControlSpring = Animation.spring(response: 0.34, dampingFraction: 0.85, blendDuration: 0.08)

    var paper: CGFloat = 0
    var level: CGFloat = 0
    var clueOld: SeedGraph.Entity?
    var clueNew: SeedGraph.Entity?
    var progress: CGFloat = 0
    var isTransitioning: Bool = false
    // Unified top-right Liquid Glass toolbar state & triggers
    var nowHasGraph = false
    var feedbackRequestTick = 0
    var wallCanMultiselect = false
    var wallSelecting = false
    var wallSelectedCount = 0
    var wallInlineSearchActive = false
    var wallPullProgress: CGFloat = 0
    var searchText = ""
    var searchCancelTick = 0
    var searchSubmitTick = 0
    var searchFocusTick = 0
    var wallSearchTick = 0
    var wallToggleSelectTick = 0
    var wallRemoveSelectedTick = 0

    @ObservationIgnored var wallScroll: CGFloat = 0
    @ObservationIgnored var shelfScroll: CGFloat = 0
}

// MARK: pieces of the wall

/// Existing 0.5.58 wall surface, shared by both views during the camera transition.
private struct WallPBRSurface: View {
    let width: CGFloat
    let height: CGFloat
    let playing: Bool
    private static var wallImage: UIImage { ShopPlates.shared.image("wall", "wall-pbr.jpg") }
    var body: some View {
        let baseHeight = max(height, width * 2622 / 1206)
        ZStack(alignment: .top) {
            Color(red: 0.082, green: 0.058, blue: 0.042)
            Image(uiImage: Self.wallImage)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: baseHeight, alignment: .top)
                .clipped()
                .opacity(playing ? 1.0 : 0.86)
        }
        .frame(width: width, height: height, alignment: .top)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Existing shelf artwork with a shared physical thickness in the wall and close views.
private struct WallLedge: View {
    let width: CGFloat
    let height: CGFloat
    var body: some View {
        let ledgeImage = ShopPlates.shared.image("wall", "ledge-pbr.jpg")
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color.black.opacity(0.66), Color.black.opacity(0.24), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: height * 0.56)
                .offset(y: height * 0.54)
            Image(uiImage: ledgeImage)
                .resizable()
                .interpolation(.high)
                .frame(width: width, height: height)
        }
        .accessibilityHidden(true)
    }
}

/// A record standing on the shelf: clean sleeve shading (zero bottom black occlusion strip!).
struct WallSleeve: View {
    let entity: SeedGraph.Entity
    let workID: WorkID
    let size: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.black)
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.50), radius: 3.5, x: 2, y: 2)
            ShopCover(artwork: entity.artworkAsset, title: entity.title, workID: workID).frame(width: size, height: size).clipped()
            Image(uiImage: ShopPlates.shared.image("lp_paused", "hero_over.png")).resizable()
                .frame(width: size * 645 / 624, height: size * 667 / 624)
                .offset(x: -size * 10 / 624, y: -size * 44 / 624)
                .opacity(0.45)
                .allowsHitTesting(false)
        }
        .frame(width: size, height: size, alignment: .topLeading)
    }
}

/// The record playing: disc offset matches `ShopHeroScene` in BOTH playing (`343/624`) and paused (`121/624`) states!
private struct WallNowRecord: View {
    let entity: SeedGraph.Entity
    let size: CGFloat
    let playing: Bool
    var body: some View {
        let disc = size * 595 / 624
        ZStack(alignment: .topLeading) {
            ZStack {
                Image(uiImage: ShopPlates.shared.image("lp", "disc_over.png")).resizable().frame(width: disc, height: disc)
                ShopCover(artwork: entity.artworkAsset, title: entity.title, workID: SeedLibraryBridge.workID(entity.id),
                          face: PrintedFace(kind: .label, title: entity.title))
                    .frame(width: disc * 198 / 595, height: disc * 198 / 595).clipShape(Circle())
                    .offset(x: disc * (751 - 454 - 297.5) / 595, y: disc * (582 - 283 - 297) / 595)
            }
            .offset(x: playing ? size * 343 / 624 : size * 121 / 624, y: size * 21 / 624)
            .animation(.spring(response: 0.75, dampingFraction: 0.85), value: playing)
            WallSleeve(entity: entity, workID: SeedLibraryBridge.workID(entity.id), size: size)
                .overlay {
                    // Subtle warm spotlight bevel on the active counter record so its role is unmistakable even when paused.
                    Rectangle()
                        .strokeBorder(
                            LinearGradient(colors: [Color(red: 1, green: 0.92, blue: 0.74).opacity(0.32),
                                                    Color(red: 0.90, green: 0.72, blue: 0.44).opacity(0.08)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 0.85
                        )
                        .allowsHitTesting(false)
                }
        }
        .frame(width: size, height: size, alignment: .topLeading)
    }
}

/// Existing 0.5.58 collection frame.
private struct WallFrame: View {
    let entity: SeedGraph.Entity
    let workID: WorkID
    let size: CGFloat
    var body: some View {
        let border = max(4.0, size * 0.042)
        ShopCover(artwork: entity.artworkAsset, title: entity.title, workID: workID)
            .frame(width: size - border * 2, height: size - border * 2).clipped()
            .overlay {
                LinearGradient(stops: [
                    .init(color: Color(red: 1, green: 0.96, blue: 0.88).opacity(0.12), location: 0),
                    .init(color: Color(red: 1, green: 0.96, blue: 0.88).opacity(0.03), location: 0.34),
                    .init(color: .clear, location: 0.37),
                    .init(color: .black.opacity(0.15), location: 1)
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
                .allowsHitTesting(false)
            }
            .padding(border)
            .background {
                Rectangle()
                    .fill(
                        LinearGradient(colors: [Color(red: 0.29, green: 0.20, blue: 0.13),
                                                Color(red: 0.16, green: 0.11, blue: 0.068),
                                                Color(red: 0.10, green: 0.065, blue: 0.038)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .shadow(color: .black.opacity(0.64), radius: 7, x: 2, y: 6)
            }
            .overlay(Rectangle().strokeBorder(
                LinearGradient(colors: [Color(red: 0.82, green: 0.66, blue: 0.44).opacity(0.26),
                                        Color.black.opacity(0.52)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.85
            ))
            .frame(width: size, height: size)
    }
}



/// Existing 0.5.58 shelf-end trigger.
private struct WallHistoryEnd: View {
    let count: Int
    var body: some View {
        VStack(spacing: 2) {
            Text("\(count)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(red: 0.92, green: 0.85, blue: 0.71))
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(red: 0.93, green: 0.91, blue: 0.87).opacity(0.7))
        }
        .frame(width: 44, height: 48)
        .background(Color(red: 0.11, green: 0.082, blue: 0.058).opacity(0.68), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(red: 1, green: 0.94, blue: 0.84).opacity(0.14), lineWidth: 0.8))
    }
}

private struct WallPopoverAction: Identifiable {
    enum Style { case primary, normal, destructive }
    let title: String
    let symbol: String
    let style: Style
    let action: () -> Void
    var id: String { title }
}

private struct WallRecordHit: View {
    let id: String
    let title: String
    let caption: String
    let size: CGSize
    @Binding var annotating: String?
    var body: some View {
        Button { PerfAction("slip").finish(after: 0.7); annotating = id } label: { Color.clear.contentShape(.rect) }
            .buttonStyle(.plain).frame(width: size.width, height: size.height)
            .accessibilityLabel(title + (caption.isEmpty ? "" : "，" + caption))
            .accessibilityIdentifier("shop-work-" + id)
    }
}

private struct WallSlip {
    let key: String
    let rect: CGRect
    let title: String
    let caption: String
    let record: ShopWorldScene.Record
    let hasTrail: Bool
    let items: [WallPopoverAction]
    /// An album's saved songs, newest first, between the caption and the actions (REQ-1208).
    /// Each row carries its own actions; the slip shows the picked row's.
    var rows: [WallSlipRow] = []
}

private struct WallSlipRow: Identifiable {
    let id: String
    let title: String
    let items: [WallPopoverAction]
}

private struct WallSlipLayer: View {
    let slip: WallSlip
    let unit: CGFloat
    let wall: CGFloat
    let dismiss: () -> Void
    @State private var open = false
    @State private var closing = false
    /// The row the actions act on; the newest song until another row is tapped.
    @State private var picked: String?
    private static let rowHeight: CGFloat = 34
    private var pickedRow: WallSlipRow? { slip.rows.first { $0.id == picked } ?? slip.rows.first }
    /// The same columns whichever row is picked, so the actions never shift under the finger;
    /// one the picked row cannot do stays in place, dimmed.
    private var columns: [WallPopoverAction] {
        guard slip.rows.count > 1 else { return pickedRow?.items ?? slip.items }
        let order = ["翻看", "线索", "播放", "下一首", "收藏", "取下"]
        var seen: [WallPopoverAction] = []
        for row in slip.rows { for item in row.items where !seen.contains(where: { $0.title == item.title }) { seen.append(item) } }
        return seen.sorted { (order.firstIndex(of: $0.title) ?? order.count) < (order.firstIndex(of: $1.title) ?? order.count) }
    }
    /// Up to four songs show at once; a longer list scrolls inside the slip.
    private var listHeight: CGFloat { CGFloat(min(slip.rows.count, 4)) * Self.rowHeight }
    private var height: CGFloat { 142 + listHeight }

    private func close(_ action: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        withAnimation(.smooth(duration: 0.3), completionCriteria: .logicallyComplete) { open = false } completion: { dismiss() }
        action?()
    }
    var body: some View {
        let _ = PerfAction.body("WallSlipLayer")
        let rect = slip.rect.offsetBy(dx: 0, dy: -wall)
        let below = rect.maxY + height + 8 < 774
        ZStack(alignment: .topLeading) {
            Button { close() } label: {
                Color(red: 10/255, green: 7/255, blue: 5/255).opacity(open ? 0.42 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel("收起纸签")
            ZStack(alignment: .topLeading) {
                paper(below: below)
                    .mask(alignment: below ? .top : .bottom) { Rectangle().frame(height: open ? height : 0) }
                    .shadow(color: .black.opacity(0.45), radius: 15, y: 14)
                    .offset(x: min(86, max(16, rect.midX - 150)), y: below ? rect.maxY - 8 : rect.minY - (height - 8))
                cover
                    .frame(width: rect.width, height: rect.height).clipped()
                    .overlay(alignment: .bottomTrailing) {
                        if slip.hasTrail {
                            Image(uiImage: ShopPlates.shared.worldImage("kit/sticker@3x.png")).resizable()
                                .frame(width: 20, height: 20).padding(6)
                        }
                    }
                    .shadow(color: .black.opacity(0.55), radius: 15, y: 16)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 3)
                    .scaleEffect(open ? 1.05 : 1)
                    .offset(x: rect.minX, y: rect.minY - (open ? 4 : 0))
                    .animation(.snappy(duration: 0.25), value: open)
                    .onTapGesture { close() }
            }.frame(width: 402, alignment: .topLeading).scaleEffect(unit, anchor: .topLeading)
        }
        .onAppear { withAnimation(.smooth(duration: 0.3)) { open = true } }
    }
    @ViewBuilder private var cover: some View {
        if let image = WorldReview.image(slip.record.reviewCover) {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let entity = slip.record.entity {
            ShopCover(artwork: entity.artworkAsset, title: entity.title, workID: SeedLibraryBridge.workID(entity.id))
        }
    }
    private func paper(below: Bool) -> some View {
        let t0: CGFloat = below ? 22 : 14
        let ruleY = t0 + 50
        let columns = columns
        let columnWidth = 264 / CGFloat(max(1, columns.count))
        let actionCenterY = (ruleY + listHeight + 0.5 + (below ? height : height - 8)) / 2
        let red = Color(red: 154/255, green: 59/255, blue: 44/255)
        return ZStack(alignment: .topLeading) {
            CluePaperSurface()
            Text(slip.title).font(.custom(DesignFonts.editorialName, fixedSize: 19)).foregroundStyle(CluePaper.ink)
                .lineLimit(1).frame(width: 264, alignment: .leading).offset(x: 18, y: t0)
            Text(slip.caption).font(.system(size: 12.5)).foregroundStyle(CluePaper.ink2).lineLimit(1)
                .frame(width: 264, alignment: .leading).offset(x: 18, y: t0 + 26)
            CluePaper.rule.frame(width: 264, height: 0.5).offset(x: 18, y: ruleY)
            if !slip.rows.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(slip.rows) { row in
                            let on = row.id == pickedRow?.id
                            Button { withAnimation(.snappy(duration: 0.2)) { picked = row.id } } label: {
                                HStack(spacing: 9) {
                                    Circle().fill(CluePaper.accent).frame(width: 5, height: 5).opacity(on ? 1 : 0)
                                    Text(row.title).font(.system(size: 14.5, weight: on ? .semibold : .regular))
                                        .foregroundStyle(on ? CluePaper.ink : CluePaper.ink2).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.leading, 7)
                                .frame(width: 264, height: Self.rowHeight - 0.5)
                                .background { if on { RoundedRectangle(cornerRadius: 4).fill(CluePaper.accent.opacity(0.11)) } }
                                .contentShape(.rect)
                            }.buttonStyle(.plain).accessibilityIdentifier("wall-slip-song-" + row.id)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            CluePaper.rule.frame(width: 264, height: 0.5)
                        }
                    }
                }
                .scrollDisabled(slip.rows.count <= 4).scrollIndicators(.hidden)
                .frame(width: 264, height: listHeight).offset(x: 18, y: ruleY + 0.5)
            }
            ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                let x = 18 + CGFloat(index) * columnWidth
                let live = pickedRow.map { row in row.items.first { $0.title == column.title } } ?? column
                if index > 0 && (column.title == "收藏" || column.title == "取下") {
                    CluePaper.rule.frame(width: 0.5, height: 36)
                        .position(x: x, y: actionCenterY)
                }
                slipButton(live ?? column, width: columnWidth, red: red)
                    .disabled(live == nil).opacity(live == nil ? 0.32 : 1)
                    .position(x: x + columnWidth / 2, y: actionCenterY)
            }
        }.frame(width: 300, height: height).clipShape(.rect(cornerRadius: 3)).contentShape(.rect)
        .gesture(DragGesture().onEnded { if $0.translation.height > 0 { close() } })
    }
    private func slipButton(_ item: WallPopoverAction, width: CGFloat, red: Color) -> some View {
        Button { close(item.action) } label: {
            VStack(spacing: 5) {
                WallSlipIcon(symbol: item.symbol)
                    .foregroundStyle(item.style == .destructive ? red : CluePaper.accent)
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .frame(height: 14)
                    .foregroundStyle(item.style == .destructive ? red : CluePaper.ink)
            }.frame(width: width, height: 44, alignment: .center).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityIdentifier("shop-note-" + item.title)
    }
}

struct WallSlipIcon: View {
    let symbol: String
    var body: some View {
        Group {
            switch symbol {
            case "trail":
                TrailMark(size: 19.5).offset(x: 0.3, y: -0.2)
            case "opticaldisc":
                Image(systemName: "opticaldisc").resizable().scaledToFit().frame(width: 19, height: 19)
            case "play.fill":
                Image(systemName: "play.fill").resizable().scaledToFit().frame(width: 15, height: 16.5).offset(x: 1.0)
            case "text.line.first.and.arrowtriangle.forward":
                Image(systemName: "text.line.first.and.arrowtriangle.forward").resizable().scaledToFit().frame(width: 19.5, height: 16.5).offset(x: 0.6)
            case "trash":
                Image(systemName: "trash").resizable().scaledToFit().frame(width: 16.5, height: 18.5)
            default:
                Image(systemName: symbol).resizable().scaledToFit().frame(width: 18.5, height: 18.5)
            }
        }.frame(width: 22, height: 22, alignment: .center)
    }
}

struct CluePaperSurface: View {
    /// 0.5.70: the grain is laid as image tiles. Drawn in a Canvas, the search paper's whole surface (402 × 756 pt)
    /// was rasterised again by SwiftUI on the main thread on every frame of a 线索 page turn and of the search
    /// opening — 52 to 56 times per motion — although nothing on it had changed.
    var body: some View {
        CluePaper.paper.overlay(alignment: .topLeading) {
            GeometryReader { geo in
                let tile: CGFloat = 402
                let columns = max(1, Int(ceil(geo.size.width / tile))), rows = max(1, Int(ceil(geo.size.height / tile)))
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { _ in
                        HStack(spacing: 0) {
                            ForEach(0..<columns, id: \.self) { _ in
                                Image(uiImage: ShopPlates.shared.worldImage("clue-paper.jpg")).resizable().frame(width: tile, height: tile)
                            }
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }.allowsHitTesting(false).accessibilityHidden(true)
        }.clipped()
    }
}

private struct WallFloor: View {
    let width: CGFloat
    let height: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color(red: 0.47, green: 0.34, blue: 0.21)).frame(height: 1.2)
            Rectangle().fill(Color(red: 0.23, green: 0.15, blue: 0.085)).frame(height: 15)
            LinearGradient(colors: [Color(red: 0.11, green: 0.075, blue: 0.045), Color(red: 0.05, green: 0.035, blue: 0.02)], startPoint: .top, endPoint: .bottom)
                .frame(height: max(140, height - 16))
        }
        .frame(width: width).accessibilityHidden(true)
    }
}

private struct WallHistorySheet: View {
    var onOpen: (WorkID) -> Void
    @Environment(Library.self) private var library
    @State private var confirmingClear = false
    var body: some View {
        NavigationStack {
            List {
                ForEach(ids, id: \.self) { id in
                    let entity = SeedLibraryBridge.entity(for: id, in: library)
                    Button { onOpen(id) } label: {
                        HStack(spacing: 12) {
                            ShopCover(artwork: entity.artworkAsset, title: entity.title, workID: id).frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 3))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(SongTitlePresentation(entity.title).title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                Text(entity.subtitle).font(.system(size: 12.5)).foregroundStyle(ShopStyle.secondary).lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing) {
                        Button("移除", role: .destructive) { SearchHistory.shared.remove(id); library.removeRecent(id) }
                    }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .foregroundStyle(ShopStyle.ink)
            .navigationTitle("最近听过").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清除") { confirmingClear = true }.tint(ShopStyle.accent).disabled(ids.isEmpty)
                        .confirmationDialog("清除最近听过的？", isPresented: $confirmingClear, titleVisibility: .visible) {
                            Button("清除", role: .destructive) { SearchHistory.shared.clear(); library.clearBrowsingHistory() }
                        } message: { Text("查过的故事和线索还在，再听到这首歌就能看到。") }
                }
            }
        }
    }
    private var ids: [WorkID] {
        var seen = Set<WorkID>()
        var seenKeys = Set<String>()
        var result: [WorkID] = []
        for raw in library.recent {
            let id = library.catalog.canonicalID(for: raw)
            guard let work = library.catalog.works[id],
                  (work.isSong || work.isAlbum || work.isMusicWork),
                  seen.insert(id).inserted else { continue }
            let t = (work.discovery?.canonicalTitle ?? work.title).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let c = work.creator.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let key = t.isEmpty ? "" : (t + "|" + c)
            if !key.isEmpty && !seenKeys.insert(key).inserted { continue }
            result.append(id)
        }
        return result
    }
}
