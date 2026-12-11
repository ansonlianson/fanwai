import SwiftUI
import UIKit

/// Native Liquid Glass tabs and accessory; live playback is independent of reading.
struct NowRootView: View {
    private enum Selection: Hashable {
        case now, collection, search
        var key: String { switch self { case .now: "now"; case .collection: "collection"; case .search: "search" } }
    }
    private enum Destination: Hashable {
        case graph(root: String, focus: String, list: Bool), entity(String, root: String, source: String?)
        /// One page of 线索 (0.5.52): the works from `root` to the one the page is about.
        case level(root: String, trail: [String])
        /// Search, opened from 唱片墙 (anson 12-02: the 搜索 tab is gone; it lives on the wall).
        case search
        /// Built by hand: String(describing:) reflects on the enum and walked the Swift
        /// runtime's metadata on every root body (seen in the 11-17 crate-open profile).
        var key: String {
            switch self {
            case .graph(let root, let focus, let list): "g:" + root + ">" + focus + (list ? ":l" : "")
            case .entity(let id, let root, let source): "e:" + id + ">" + root + ":" + (source ?? "")
            case .level(let root, let trail): "l:" + root + ">" + trail.joined(separator: ">")
            case .search: "s"
            }
        }
    }
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var session = NowSession()
    @State private var stories = OnDemandStories()
    @State private var research = LeadResearch.shared
    @State private var readers = PullOutReaders()
    @State private var utility = ShopUtilityPresentation()
    @State private var storySettings = StoryModelSettings.shared
    private struct StoryLookup: Identifiable {
        let name: String
        let source: Source
        let root: String
        var context: String? = nil
        var role: String? = nil
        var id: String { name }
    }
    @State private var storyLookup: StoryLookup?
    @State private var lookupDestination: Destination?
    /// 线索 opens over the tabs (0.5.52): from the record it zooms out of the sleeve, and the tabs and
    /// mini player underneath never change, so nothing flashes on the way back.
    private struct BookletRequest: Identifiable { let root: String; let source: String?; var id: String { root } }
    @State private var booklet: BookletRequest?
    @State private var clueFrom: [String] = []
    @State private var clueTo: [String] = []
    @State private var clueShare: ShareContent?
    @State private var pageGeneration = 0
    @State private var bookletPath: [Destination] = []
    /// The stack being read: 线索's own while it is open, else the selected tab's.
    private var activePath: [Destination] {
        if booklet != nil { return bookletPath }
        return selection == .search ? searchPath : selection == .collection ? collectionPath : path
    }
    private var visibleStoryID: String? {
        let active = activePath
        if case .entity(let id, _, _) = active.last { return id }
        return selection == .now && active.isEmpty ? session.entityID : nil
    }
    private var storyRequest: String {
        pageRequest(visibleStoryID ?? "")
    }
    private var browseContext: LeadResearch.BrowseContext? {
        let active = activePath
        guard case .entity(let id, let root, _) = active.last, id != root else { return nil }
        let parent: String
        switch active.dropLast().last {
        case .entity(let previous, _, _): parent = previous
        case .graph(_, let focus, _): parent = focus
        case .level(_, let trail): parent = trail.last ?? root
        default: parent = booklet.map { $0.root } ?? root
        }
        return .init(rootID: root, parentID: parent)
    }
    private func subject(_ id: String) -> LeadSubject? { research.subject(id, library: library) }
    private func refresh(_ id: String) {
        guard let subject = subject(id) else { return }
        Task { await research.load(subject, library: library, force: true) }
    }

    @Namespace private var objectTransition
    @State private var crateLifted = false
    @State private var cratePageTransition = CratePageTransition()
    @State private var selection = Selection.now
    @State private var path: [Destination] = []
    @State private var searchPath: [Destination] = []
    @State private var searchFocusRequest = 0
    @State private var collectionPath: [Destination] = []
    @State private var toast: String?
    // QQ 音乐 / 网易云 (DOMESTIC-STORY-ART/DESIGN.md): clipboard offer and first-run platform question.
    @State private var clipboardOffer = false
    @State private var dismissedClipboardChange = -1
    @State private var shareImport: Task<Void, Never>?
    @State private var askPlatform = false
    @AppStorage("domestic.platformAsked") private var platformAsked = false
    @State private var queueRequest: String?
    @State private var queueToast: (line: String, at: Date)?
    @State private var objectFrames: [String: CGRect] = [:]
    @State private var collectionArrival: CollectionArrival?
    @State private var playbackFrame = CGRect.zero
    @State private var motionReceipt = ""
    @State private var savedToast: String?
    @State private var settledStoryRequest = ""
    @State private var appearances = ShopPageAppearanceGeneration()
    @State private var pageActions = ShopPageActionsCache()
    @State private var selections = ShopSelectionCache()
    private var listeningContext: String {
        ([selection.key] + path.map(\.key) + ["/"] + searchPath.map(\.key) + ["/"] + collectionPath.map(\.key) + [session.entityID])
            .joined(separator: "|")
    }
    private var palette: ArtworkPalette { .asset(session.entity.artworkAsset) }
    private var playbackEntity: SeedGraph.Entity? { SeedLibraryBridge.playbackEntity(in: library) }
    private struct CounterPlayback: Equatable {
        let platform: PlaybackPlatform
        let track: SeedGraph.Entity?
    }
    private var offeredPlaybackEntity: SeedGraph.Entity? {
        guard selection == .now, let pending = session.pendingEntity else { return nil }
        if let id = visibleStoryID, readers.reader(for: id).isReading { return nil }
        let visibleID: String?
        switch path.last {
        case .entity(let id, _, _): visibleID = id
        case .graph, .level, .search: visibleID = nil
        case nil: visibleID = session.entityID
        }
        if let visibleID,
           library.isSameSong(SeedLibraryBridge.workID(visibleID), SeedLibraryBridge.workID(pending.id)) { return nil }
        return pending
    }
    private var isPlaying: Bool {
        guard library.playbackPlatform == .apple else { return false }
        if NowSession.usesPreviewPlayback && !library.canControlPlayback { return session.previewPlaying }
        return library.isPlaying && playbackEntity?.id == session.entityID
    }
    private var allEntities: [SeedGraph.Entity] {
        var seen = Set<String>()
        let seeds = PresetContent.enabled ? SeedGraph.bundled.entities + SeedNowContent.extras : []
        return (seeds + library.catalog.works.keys.map {
            SeedLibraryBridge.entity(for: $0, in: library)
        }).filter { seen.insert($0.id).inserted }
    }
    private func resolvedEntity(_ id: String) -> SeedGraph.Entity? {
        if SeedNowContent.contains(id), let seed = SeedNowContent.entity(id) { return seed }
        let workID = SeedLibraryBridge.workID(id)
        guard library.catalog.works[library.catalog.canonicalID(for: workID)] != nil else { return nil }
        return SeedLibraryBridge.entity(for: workID, in: library)
    }
    private var savedIDs: Set<String> { selections.value(in: library).saved }
    private var tabSelection: Binding<Selection> {
        Binding(get: { selection }, set: { next in
            if next == selection, next == .search {
                if searchPath.isEmpty { searchFocusRequest += 1 } else { searchPath.removeAll() }
            }
            // 此刻 and 唱片墙 are one wall: the camera pulls back to it and pushes in again (REQ-1202 #6).
            if selection == .now, next == .collection { arriveAtWall(); return }
            if selection == .collection, next == .now { leaveWall(); return }
            selection = next
        })
    }
    @State private var wallCamera = WallCamera.shared
    @State private var transitionGen = 0
    @State private var wallRootReset = 0
    /// The home-indicator inset as the dock measured it (34 on the phones 番外 is drawn for).
    @State private var dockSafeBottom: CGFloat = 34
    private var activeStackBinding: Binding<[Destination]> {
        Binding(
            get: { selection == .collection ? collectionPath : (selection == .search ? searchPath : path) },
            set: { next in
                if selection == .collection { collectionPath = next }
                else if selection == .search { searchPath = next }
                else { path = next }
            }
        )
    }
    /// The dock's tabs: a tap on the tab already showing goes back to its first page (and dismisses search on 唱片墙).
    private func selectFromDock(_ next: Selection) {
        guard next == selection else { tabSelection.wrappedValue = next; return }
        withAnimation(PianwaiRuntime.reduceMotion(reduceMotion) ? nil : WallCamera.snappyControlSpring) {
            if next == .now {
                if !path.isEmpty {
                    path.removeAll()
                } else if let r = readers.active {
                    r.scrollView?.setContentOffset(.zero, animated: !reduceMotion)
                    if r.isReading { r.requestClose() }
                }
            } else {
                collectionPath.removeAll()
                wallRootReset += 1
            }
        }
    }
    private var wallNow: SeedGraph.Entity? { session.entity }

    private func arriveAtWall() {
        moveCamera(to: .collection)
        #if DEBUG && targetEnvironment(simulator)
        if WorldReview.enabled && ProcessInfo.processInfo.arguments.contains("--req-interrupt") {
            // XCTest waits for the UI to settle between taps. Deliver the second input at the
            // reference video's 0.24 s interval through the same dock selection handler.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
                selectFromDock(.now)
            }
        }
        #endif
    }
    private func leaveWall() { moveCamera(to: .now) }

    /// `velocity`: progress per second the finger left the camera with (a swipe between the tabs), kept by the spring.
    private func moveCamera(to next: Selection, velocity: CGFloat = 0) {
        let measure = PerfAction("tab")
        if let reader = readers.active, reader.isReading { reader.reset() }
        transitionGen += 1
        let generation = transitionGen
        let target: CGFloat = next == .collection ? 1 : 0
        let reduce = PianwaiRuntime.reduceMotion(reduceMotion)
        wallCamera.isTransitioning = true
        let distance = target - wallCamera.progress
        let animation: Animation = reduce ? ShopMotion.reduceMotion
            : velocity == 0 || abs(distance) < 0.001 ? ShopMotion.camera
            : .interpolatingSpring(duration: 0.5, bounce: 0, initialVelocity: Double(max(-8, min(8, velocity / distance))))
        withAnimation(animation, completionCriteria: .removed) {
            selection = next
            wallCamera.progress = target
        } completion: {
            measure.finish()
            guard generation == transitionGen else { return }
            wallCamera.isTransitioning = false
        }
    }
    private var queuedIDs: Set<String> { selections.value(in: library).queued }

    // MARK: Swiping between 此刻 and 唱片墙 (0.5.65, anson 12-03: 「经常下意识左滑右滑想切换tab」)
    // The finger scrubs the same camera the tab tap plays: 此刻 → 唱片墙 is a pull-back pivoting on the record at the
    // left edge, so the picture flows left under a finger moving left (and right when it pushes back in). Left swipe goes
    // to the tab on the right, as the dock orders them. The dock pill and the top-right icons change at the halfway point.
    @State private var swipeFrom: Selection?
    private func swipeAllowed(towardWall: Bool) -> Bool {
        guard booklet == nil, !crateLifted, path.isEmpty, collectionPath.isEmpty, !wallCamera.isTransitioning,
              !wallCamera.wallInlineSearchActive, !wallCamera.wallSelecting, wallCamera.wallPullProgress == 0,
              !(readers.active?.isReading ?? false) else { return false }
        return towardWall ? selection == .now : selection == .collection
    }
    private func swipeBegan() {
        swipeFrom = selection
        transitionGen += 1
        wallCamera.isTransitioning = true
    }
    private func swipeChanged(_ dx: CGFloat) {
        guard let from = swipeFrom, !PianwaiRuntime.reduceMotion(reduceMotion) else { return }
        let p = min(1, max(0, from == .now ? -dx / TabSwipe.travel : 1 - dx / TabSwipe.travel))
        var quiet = Transaction(); quiet.disablesAnimations = true
        withTransaction(quiet) {
            wallCamera.progress = p
            let showing: Selection = p >= 0.5 ? .collection : .now
            if selection != showing { selection = showing }
        }
    }
    private func swipeEnded(_ dx: CGFloat, _ vx: CGFloat, _ cancelled: Bool) {
        guard let from = swipeFrom else { return }
        swipeFrom = nil
        if PianwaiRuntime.reduceMotion(reduceMotion) {
            let toward: CGFloat = from == .now ? -1 : 1
            let go = !cancelled && (dx * toward > 60 || vx * toward > 400)
            moveCamera(to: go ? (from == .now ? .collection : .now) : from)
            return
        }
        let velocity = -vx / TabSwipe.travel
        let projected = wallCamera.progress + velocity * 0.18
        moveCamera(to: !cancelled && projected > 0.5 ? .collection : .now, velocity: cancelled ? 0 : velocity)
    }

    private var tabContent: some View {
        @Bindable var library = library
        let wallBottomInset = ShopDock<EmptyView>.contentInset(safeBottom: dockSafeBottom) + dockSafeBottom
        return NavigationStack(path: activeStackBinding) {
            spatialStage(wallBottomInset: wallBottomInset)
                .navigationDestination(for: Destination.self) {
                    destinationView($0)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            Color.clear.frame(height: ShopDock<EmptyView>.contentInset(safeBottom: dockSafeBottom)).allowsHitTesting(false)
                        }
                }
        }
        .modifier(DockRoom(safeBottom: dockSafeBottom))

        // One bottom row (ShopDock) with native Liquid Glass mini-player + native UIKit UITabBar.
        // Read real safeAreaInsets BEFORE ignoring bottom safe area so bottomGap clears the Home Indicator cleanly.
        .overlay(alignment: .bottom) {
            GeometryReader { proxy in
                let safeBottom = proxy.safeAreaInsets.bottom
                let gap = ShopDock<EmptyView>.bottomGap(safeBottom: safeBottom)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ShopDock(selected: selection == .now ? .now : selection == .collection ? .wall : nil,
                             onSelect: { item in selectFromDock(item == .now ? .now : .collection) }) {
                        NowPlaybackAccessory(previewEntity: NowSession.usesPreviewPlayback ? session.entity : nil,
                                             previewPlaying: session.previewPlaying, motionReceipt: motionReceipt, onPreviewToggle: { session.previewPlaying.toggle() },
                                             onOpen: returnToPlaying, onSearch: openSearchField,
                                             domesticRecord: library.playbackPlatform != .apple && session.holdsRecord ? session.entity : nil,
                                             onListen: listenToCounter)
                    }
                    .padding(.horizontal, ShopDock<EmptyView>.horizontalMargin)
                    .padding(.bottom, gap)
                    // The dock leaves with the pull that opens search on the wall (anson 12-10 「唱片墙往下拉的时候下面会看到」):
                    // gone by the time the finger lets go, so the search paper never passes under it.
                    .opacity(wallCamera.wallInlineSearchActive ? 0 : (crateLifted ? 0.4 : 1)
                             * Double(1 - smoothstep(0.1, 0.8, selection == .collection ? wallCamera.wallPullProgress : 0)))
                    .allowsHitTesting(!crateLifted && booklet == nil && !wallCamera.wallInlineSearchActive)
                    .modifier(ClueDockMotion(c: wallCamera.paper))
                    // Where the dock rests, read outside its 线索 motion (0.5.70). Read inside it, the frame changed on
                    // every frame the dock slid away under the paper, and each change re-evaluated this whole view and,
                    // through `playbackTop`, every page under it: 30 full passes per opening and per closing of 线索.
                    .background {
                        Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { playbackFrame = $0 }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height + safeBottom, alignment: .bottom)
                .onChange(of: safeBottom, initial: true) { _, value in dockSafeBottom = value }
            }
            .ignoresSafeArea(.keyboard)
        }
        .environment(\.playbackTop, playbackFrame.isEmpty ? .infinity : playbackFrame.minY)
        .environment(cratePageTransition)
        .modifier(ListeningDestinationPresenter(active: booklet == nil))
        .onChange(of: listeningContext) { _, _ in library.listening.cancel() }
        .environment(stories)
        .environment(storySettings)
        .environment(research)
        .environment(readers)
        .environment(\.shopUtilityPresentation, utility)
        .task(id: storyRequest + "|" + String(settledStoryRequest == storyRequest)) {
            stories.setCurrentRoot(visibleStoryID ?? "")
            guard let id = visibleStoryID, let entity = resolvedEntity(id) else { return }
            guard settledStoryRequest == storyRequest, !Task.isCancelled else { return }
            if SeedNowContent.contains(id) && RecordShopArtReview.current == nil {
                // Bundled demo content keeps its reviewed stories; nothing is fetched.
                stories.load(id, reviewedStories: NowStoryContent.stories(for: entity, catalog: library.catalog), collectMaterials: false)
                return
            }
            // 0.3: one web-search call returns this page's leads and story.
            // The on-device collection pipeline is no longer started from here.
            guard let subject = subject(id) else { return }
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data"),
               ProcessInfo.processInfo.arguments.contains("--ui-u25-delay-start"), subject.title != "切歌前" {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
            }
            #endif
            await research.load(subject, library: library, context: browseContext)
        }
        .sheet(item: $storyLookup, onDismiss: afterNameLookup) { nameLookupSheet($0) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                library.recognition.refreshPermission()
                checkClipboard()
                // The clipboard of another app can arrive a moment after this app comes forward.
                Task { try? await Task.sleep(for: .milliseconds(700)); checkClipboard() }
            }
            if phase == .background { library.recognition.cancel() }
            if phase != .active {
                cratePageTransition.finish()
                let lease = ShopPersistenceBackgroundLease()
                Task {
                    await library.catalog.flushPendingWrites()
                    await library.flushPendingWrites()
                    lease.finish()
                }
            }
            else { Task { await research.resumeSavedAnswers(library: library); await AccountStorefront.sync(library) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
            library.catalog.flushPendingWritesBeforeTermination()
            library.flushPendingWritesBeforeTermination()
        }
        .modifier(DeepDiveReceiptHook(toast: $toast, research: research))
        .modifier(DomesticHooks(askPlatform: $askPlatform, platformAsked: $platformAsked, toast: $toast,
                                previewing: NowSession.usesPreviewPlayback, checkClipboard: checkClipboard))
        .tint(RecordStoreConcept.current?.accent ?? RecordShopArtReview.current?.accent ?? ShopDock<EmptyView>.warmAccent)
        .preferredColorScheme(RecordStoreConcept.current?.colorScheme ?? .dark)
        .onChange(of: booklet?.id, initial: true) { _, id in
            CoverPresentation.shared.open = false
            // `level` and the two pages too (0.5.70): a song brought in during a page turn left the stand's record
            // faded out, as the turn's own completion no longer ran.
            if id == nil {
                wallCamera.paper = 0; wallCamera.clueOld = nil; wallCamera.clueNew = nil; wallCamera.level = 0
                clueFrom = []; clueTo = []
            }
        }

    }
    var body: some View {
        let _ = EvalPerformance.event("NowRootView.body")
        let _ = PerfAction.body("NowRootView")
        @Bindable var library = library
        tabContent
        .overlay {
            if let arrival = collectionArrival {
                CollectionArrivalView(arrival: arrival) {
                    if collectionArrival?.id == arrival.id { collectionArrival = nil; toast = savedToast; savedToast = nil }
                }.id(arrival.id)
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                // At any depth in 此刻: the new song offers itself here.
                if library.recognition.phase == .idle, !crateLifted, let entity = offeredPlaybackEntity {
                    SwitchPrompt(entity: entity, reduceMotion: reduceMotion, onAccept: returnToPlaying,
                                 onDismiss: { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { session.dismissPending() } })
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                // Back from a music app with a copied link, on any tab and whichever service
                // 番外 is set to (anson 12-09: set to Apple Music, listening in 网易云, no offer came).
                if clipboardOffer, library.recognition.phase == .idle {
                    ClipboardPrompt(platform: library.playbackPlatform, onPaste: bringFromShare,
                                    onDismiss: { clipboardOffer = false; dismissedClipboardChange = UIPasteboard.general.changeCount })
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12).padding(.top, 58)
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.82), value: offeredPlaybackEntity?.id)
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.82), value: clipboardOffer)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.system(size: 13.5)).padding(.horizontal, 18).padding(.vertical, 11)
                    .glassEffect(in: .capsule).padding(.horizontal, 22).padding(.bottom, 150)
                    .transition(.opacity).allowsHitTesting(false).accessibilityIdentifier("now-feedback")
            }
        }
        .modifier(ShopUtilityPresenter(utility: utility, eligible: canOfferUpdate, active: true))
        .sheet(item: $library.sourceSheet) { id in NavigationStack { SourcesView(id: id) } }
        .task { DesignFonts.shared.prepare(); ShopPlates.shared.prewarm() }

        .task { await AccountStorefront.sync(library) }
        .task {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data"), ProcessInfo.processInfo.arguments.contains("--ui-discovery-replay"),
               let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--ui-entry=") }),
               let id = WorkID(rawValue: String(argument.dropFirst("--ui-entry=".count))), library.catalog.works[id] != nil {
                for _ in 0..<100 where playbackEntity == nil { try? await Task.sleep(for: .milliseconds(20)) }
                if let playbackEntity { session.receiveLiveTrack(playbackEntity) }
                path = [.entity(id.rawValue, root: session.entityID, source: nil)]
            }
            if WorldReview.enabled, ProcessInfo.processInfo.arguments.contains("--req-motion-input") {
                let inputs: [(Double, Selection)] = [(4,.collection),(5.4,.now),(6.8,.collection),(7.04,.now)]
                for (time, item) in inputs {
                    DispatchQueue.main.asyncAfter(deadline:.now()+time) { selectFromDock(item) }
                }
            }
            if WorldReview.number("e") == 1 { selection = .collection }
            if CollectionWallFixture.requested {
                CollectionWallFixture.install(in: library)
                selection = .collection
            }
            if let spec = CollectionReviewFixture.spec {
                CollectionReviewFixture.install(spec, in: library)
                selection = .collection
            }
            #endif
        }
        .task(id: toast) {
            guard toast != nil else { return }
            do { try await Task.sleep(for: .seconds(2.5)); withAnimation { toast = nil } } catch {}
        }
        .onChange(of: selection, initial: true) { _, value in
            if value == .collection { library.tab = .collection }
            else if value == .now { library.tab = .now }
            let target: CGFloat = value == .collection ? 1 : 0
            if wallCamera.progress != target { wallCamera.progress = target }
        }
        .onChange(of: library.recognitionRequest, initial: true) { _, request in
            guard request != nil else { return }
            library.recognitionRequest = nil
            shareImport?.cancel()
            pageGeneration += 1
            utility.route = nil
            storyLookup = nil
            library.sourceSheet = nil
            booklet = nil
            bookletPath.removeAll()
            path.removeAll()
            collectionPath.removeAll()
            if wallCamera.wallInlineSearchActive { wallCamera.searchCancelTick += 1 }
            readers.closeThen { library.recognition.start(in: library, entry: "shortcut") }
        }
        .onChange(of: library.recognition.phase) { _, phase in
            if case .ready(let id) = phase {
                library.recognition.cancel()
                bringIn(id, frozen: true)
            }
        }
        .onChange(of: library.playbackPlatform) { _, _ in library.recognition.cancel() }
        // 0.5.70: a page that could not be looked up because 番外's service was out of reach is looked up as soon as
        // it can be reached again, without a tap on 重试.
        .onChange(of: TrialAccess.shared.usable) { was, now in
            // Only a lookup that never sent a request (nothing was spent, nothing is saved): one that failed after
            // asking keeps its 重试 for the reader. Not forced, so saved answers and the retry hold still apply.
            guard !was, now, let id = visibleStoryID, research.state(id) == .failed,
                  let job = research.jobs.values[id], job.failure == .network, !job.requestSent, let subject = subject(id) else { return }
            Task { await research.load(subject, library: library, context: browseContext) }
        }
        // 0.5.70: three things the library says that no view on the stage was reading — 「已加入下一首」 after 下一首 on the
        // wall, why Apple Music could not be connected, and 查这首歌 pressed with nothing playing (which opens search).
        .onChange(of: library.notice) { _, text in
            guard let text, !text.isEmpty else { return }
            // 下一首 from 此刻 says which song follows which (the handler of `library.next`); the library's general
            // 「已加入下一首」 for the same tap must not replace it, whichever of the two runs first.
            if let said = queueToast, Date().timeIntervalSince(said.at) < 0.6 { toast = said.line } else { toast = text }
        }
        .onChange(of: library.connectionMessage) { _, text in if let text, !text.isEmpty { toast = text } }
        .onChange(of: library.searchPresented, initial: true) { _, wanted in
            guard wanted else { return }
            library.searchPresented = false
            openSearchField()
        }
        .onChange(of: LookupCoordinator.shared.openRequest, initial: true) { _, request in
            guard let request, let entity = resolvedEntity(request.subjectID) else { return }
            // 0.5.70: 线索 or a sheet left open stayed on top of the new song while it was looked up underneath.
            pageGeneration += 1
            utility.route = nil; storyLookup = nil; library.sourceSheet = nil
            booklet = nil; bookletPath.removeAll(); collectionPath.removeAll(); clueShare = nil
            if wallCamera.wallInlineSearchActive { wallCamera.searchCancelTick += 1 }
            readers.closeThen {
                selection = .now
                path.removeAll()
                session.openLookup(entity)
                LookupCoordinator.shared.didPresent(request)
            }
        }
        .onChange(of: CounterPlayback(platform: library.playbackPlatform, track: playbackEntity), initial: true) { _, playback in
            if session.platform != playback.platform {
                shareImport?.cancel()
                session = NowSession(platform: playback.platform)
            }
            ArtworkTint.shared.prewarm(playback.track?.artworkAsset)
            if !NowSession.usesPreviewPlayback {
                session.receiveLiveTrack(playback.track, preserveReading: !path.isEmpty || booklet != nil || LookupCoordinator.shared.openRequest != nil)
            }
        }
        .onChange(of: library.next) { _, next in
            if let queueRequest, let entity = resolvedEntity(queueRequest),
               next == library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id)) {
                // After the song that is playing — not the page's, when the reader is on another record (0.5.70).
                let playing = playbackEntity?.title ?? session.entity.title
                let line = "放完《\(playing)》就播《\(entity.title)》"
                toast = line; queueToast = (line, Date())
                self.queueRequest = nil
            }
        }
        .onChange(of: library.playbackError) { _, message in if let message { toast = message } }
        .onChange(of: library.playbackOperations.first?.id) { _, _ in
            // Two different actions can fail with identical text in one run
            // loop. Observe the receipt too, so the second failure still appears.
            if let message = library.playbackError { toast = message }
        }
    }

    @ViewBuilder private func destinationView(_ target: Destination) -> some View {
        switch target {
        case .graph(let root, let focus, _):
            // Kept for old restored stacks: the same pages, opened at that work.
            bookletLevel(root: root, trail: RelationBookletView.trail(root: root, to: focus, dynamic: !SeedNowContent.contains(root),
                                                                      library: library, research: research), first: false)
        case .level(let root, let trail):
            bookletLevel(root: root, trail: trail, first: false)
                .navigationTransition(.zoom(sourceID: RelationBookletView.sourceID(trail), in: objectTransition))
        case .search:
            // 0.5.9: one field across every kind (search/SEARCH-DESIGN.md); opened from 唱片墙 since 0.5.53.
            ShopSearchView(focusRequest: searchFocusRequest) { id in
                // A QQ/网易云 user's chosen song goes onto the counter (此刻).
                if bringsToCounter(id) { bringIn(id); return }
                let entity = SeedLibraryBridge.entity(for: id, in: library)
                library.visit(id)
                push(.entity(entity.id, root: entity.id, source: nil))
            }
        case .entity(let id, let root, _):
            // 0.5.8: every work page uses the standard push, so the only way back is the native
            // right swipe (or the back button). The zoom transition added a pull-down dismissal
            // that fought the story's own pull gestures, and its interactive return stuttered.
            if let entity = resolvedEntity(id) {
                entityPage(entity, root: root, below: pageBelow(id)).onAppear { session.remember(id) }
            }
        }
    }
    private func afterNameLookup() {
        if let target = lookupDestination { lookupDestination = nil; push(target) }
    }
    private func nameLookupSheet(_ lookup: StoryLookup) -> some View {
        NameLookupSheet(name: lookup.name, context: lookup.context, role: lookup.role) { id in
            let entity = SeedLibraryBridge.entity(for: id, in: library)
            lookupDestination = .entity(entity.id, root: lookup.root, source: nil)
            library.visit(id); storyLookup = nil
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .presentationBackground { ShopPageBackdrop() }
    }
    /// One page of 线索. Diving pushes the next page; a stop on the trail pops back to it.
    private func bookletLevel(root: String, trail: [String], first: Bool, active: Bool = true) -> some View {
        RelationBookletView(root: root, trail: trail, transition: objectTransition, isFirst: first,
                            onDive: { id in turnClue(root:root,to:trail+[id]) },
                            onTrail: { index in backTo(root: root, trail: Array(trail.prefix(index + 1))) },
                            onClose: { closeClue() },
                            onEntity: { openFromMap($0, root: root) }, onSave: save, active: active)
            .equatable()
    }
    private func backTo(root: String, trail: [String]) {
        if let index = bookletPath.lastIndex(where: { if case .level(let r, let t) = $0 { return r == root && t == trail }; return false }) {
            bookletPath = Array(bookletPath.prefix(index + 1))
        } else if trail.count == 1, booklet?.root == root {
            bookletPath = []
        }
    }
    /// Opens 线索 over the tabs at `trail` (each step its own page, so back goes up one level).
    private func openBooklet(root: String, trail: [String], source: String?, measure: PerfAction) {
        let target = trail.isEmpty ? [root] : trail
        path.removeAll(); collectionPath.removeAll()
        pageGeneration += 1
        let generation = pageGeneration
        let open = {
            guard generation == pageGeneration else { measure.finish(); return }
            bookletPath = target.count > 1 ? [.level(root:root,trail:target)] : []
            clueFrom = target; clueTo = []
            wallCamera.clueOld = target.last.flatMap(resolvedEntity)
            wallCamera.clueNew = nil; wallCamera.level = 0
            booklet = BookletRequest(root:root,source:source)
            // Lay the page out while it is still below the screen, then raise it on the next turn of the run loop,
            // so building the rows never lands inside the rise.
            DispatchQueue.main.async {
                guard generation == pageGeneration else { measure.finish(); return }
                withAnimation(ShopMotion.camera, completionCriteria: .removed) { wallCamera.paper = 1 } completion: { measure.finish() }
            }
        }
        if selection == .collection {
            wallCamera.clueOld = target.last.flatMap(resolvedEntity)
            withAnimation(ShopMotion.camera,completionCriteria:.logicallyComplete) {
                selection = .now; wallCamera.progress = 0
            } completion: { open() }
        } else { open() }

    }
    /// The work whose page lies right under 线索.
    private var currentTrail: [String] {
        for item in bookletPath.reversed() {
            if case .level(_, let trail) = item { return trail }
        }
        return booklet.map { [$0.root] } ?? []
    }

    private func turnClue(root:String, to trail:[String]) {
        guard trail != currentTrail, let destination = trail.last else { return }
        let measure: PerfAction? = trail.count > currentTrail.count ? PerfAction("level") : PerfAction("level-back")
        let previous = currentTrail
        let forward = trail.count > previous.count
        let from = forward ? previous : trail
        let to = forward ? trail : previous
        var quiet = Transaction(); quiet.disablesAnimations = true
        withTransaction(quiet) {
            clueFrom = from; clueTo = to
            wallCamera.clueOld = from.last.flatMap(resolvedEntity)
            wallCamera.clueNew = to.last.flatMap(resolvedEntity)
            wallCamera.level = forward ? 0 : 1
            bookletPath = trail.count > 1 ? [.level(root:root,trail:trail)] : []
        }
        pageGeneration += 1
        let generation = pageGeneration
        // As on opening: the new page is laid out first, the push starts on the next turn of the run loop.
        DispatchQueue.main.async {
        guard generation == pageGeneration else { measure?.finish(); return }
        withAnimation(ShopMotion.camera, completionCriteria:.removed) {
            wallCamera.level = forward ? 1 : 0
        } completion: {
            measure?.finish()
            guard generation == pageGeneration, booklet != nil else { return }
            var clear = Transaction(); clear.disablesAnimations = true
            withTransaction(clear) {
                clueFrom = trail; clueTo = []
                wallCamera.clueOld = resolvedEntity(destination); wallCamera.clueNew = nil; wallCamera.level = 0
            }
        }
        }
    }

    private func closeClue(then next: (@MainActor () -> Void)? = nil) {
        let measure = PerfAction("clue-close")
        pageGeneration += 1
        let generation = pageGeneration
        withAnimation(ShopMotion.camera,completionCriteria:.removed) { wallCamera.paper = 0 } completion: {
            measure.finish()
            guard pageGeneration == generation else { return }
            booklet = nil; bookletPath = []; clueFrom = []; clueTo = []; wallCamera.level = 0
            // 此刻 stays on the record the 线索 was opened from (AUDIT-1210 ④, anson 12-10 「按建议」): a song that
            // started meanwhile is offered by the switch prompt at the top, as anywhere else, never swapped in here.
            next?()
        }
    }

    private func clueBack(_ root:String) {
        let trail = currentTrail
        if trail.count > 1 { turnClue(root:root,to:Array(trail.dropLast())) } else { closeClue() }
    }

    private func paperOverlay(root:String, size:CGSize) -> some View {
        PerfAction.body("paperOverlay")
        let unit = size.width / 402
        let top = 318*unit
        let moving = ShopLayerState(e:0,c:wallCamera.paper,p2:wallCamera.level)
        return ZStack(alignment:.topLeading) {
            CluePaper.paper
            CluePaperTexture(width: size.width, height: max(1, size.height - top))
            // Closed, the first page of the song on 此刻 waits here already drawn (0.5.65, anson 12-03 「展开线索卡片的时候，
            // 还是有卡顿」: building the page on the tap cost 80–100 ms before the paper could move).
            let pages = booklet == nil ? (session.entityID.isEmpty ? [] : [[session.entityID]]) : [clueFrom, clueTo].filter { !$0.isEmpty }
            ForEach(pages, id: \.self) { trail in
                bookletLevel(root: root, trail: trail, first: trail.count == 1, active: booklet != nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .offset(x: (trail == clueFrom ? moving.oldPageX : moving.newPageX) * unit)
                    .accessibilityHidden(trail != currentTrail)
            }
        }.frame(width:size.width,height:max(1,size.height-top),alignment:.topLeading)
            .clipped()
            // 0.5.65: the paper's shadow is a fixed gradient above its edge. A `.shadow` on the whole page was
            // re-rendered offscreen on every frame of the rise.
            .overlay(alignment: .top) { PaperEdgeShadow().offset(y: -PaperEdgeShadow.height) }
            .offset(y:size.height+(top-size.height)*wallCamera.paper)
            .simultaneousGesture(DragGesture(minimumDistance:12).onEnded { value in
                if value.translation.height > abs(value.translation.width),
                   (value.translation.height > 120 || value.predictedEndTranslation.height > 240) { closeClue() }
                else if value.startLocation.x < 28, value.translation.width > 70,
                        abs(value.translation.height) < 80 { clueBack(root) }
            })
    }

    private func clueNavigation(root:String) -> some View {
        HStack(spacing:10) {
            Button { clueBack(root) } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }
                .glassEffect(.regular.interactive(),in:.circle).accessibilityLabel("返回").accessibilityIdentifier("booklet-close")
            if currentTrail.count > 1 {
                GeometryReader { viewport in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(Array(currentTrail.enumerated()), id: \.offset) { index, id in
                                if index > 0 {
                                    Path { p in
                                        p.move(to: CGPoint(x: 0, y: 6))
                                        p.addQuadCurve(to: CGPoint(x: 26, y: 6), control: CGPoint(x: 13, y: 11))
                                    }.stroke(CluePaper.thread, lineWidth: 1.3).frame(width: 26, height: 12)
                                }
                                if let entity = resolvedEntity(id) {
                                    let current = index == currentTrail.count - 1
                                    Button { turnClue(root: root, to: Array(currentTrail.prefix(index + 1))) } label: {
                                        HStack(spacing: 7) {
                                            ShopCover(artwork: entity.artworkAsset, title: entity.title, workID: SeedLibraryBridge.workID(id))
                                                .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 3))
                                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(red: 1, green: 248/255, blue: 236/255).opacity(0.9), lineWidth: 1.5))
                                            if current { Text(entity.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1) }
                                        }
                                        .padding(.leading, current ? 3 : 0).padding(.trailing, current ? 11 : 0)
                                        .padding(.vertical, current ? 3 : 0)
                                        .frame(maxWidth: current ? 150 : nil)
                                        .foregroundStyle(.white)
                                        .background(Color(red: 1, green: 244/255, blue: 228/255).opacity(current ? 0.16 : 0), in: Capsule())
                                        .overlay { if current { Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.5) } }
                                    }.accessibilityIdentifier("booklet-crumb-"+id)
                                }
                            }
                        }.frame(minWidth: viewport.size.width, minHeight: 38)
                    }.scrollIndicators(.hidden).defaultScrollAnchor(.trailing).accessibilityIdentifier("booklet-trail")
                }.frame(height: 38).padding(.trailing, 170)
            }
        }.buttonStyle(.plain).foregroundStyle(CluePaper.thread)
    }

    @ViewBuilder private func clueActions(root:String) -> some View {
        let ids = currentTrail.map(SeedLibraryBridge.workID)
        Button { clueShare = ShareCapture.relation(ids:ids,library:library) } label: {
            Image(systemName:"square.and.arrow.up").frame(width:48,height:44)
        }.accessibilityLabel("分享这条路").accessibilityIdentifier("booklet-share")
        if let id = currentTrail.last, let entity = resolvedEntity(id) {
            let saved = SeedLibraryBridge.saved(entity,in:library)
            Button {
                library.withStarFeedback(.capture(entity,library:library,research:research,detail:"",relation:"",surface:"booklet")) {
                    if saved { SeedLibraryBridge.unsave(entity,in:library) } else { save(entity) }
                }
            } label: { Image(systemName:saved ? "star.fill" : "star").frame(width:48,height:44) }
                .disabled(!entity.kind.isMusic).accessibilityLabel(saved ? "从唱片墙取下" : "收藏到唱片墙").accessibilityIdentifier("booklet-star")
        }
    }
    private var underBooklet: String? {
        let tab = selection == .search ? searchPath : selection == .collection ? collectionPath : path
        if case .entity(let id, _, _) = tab.last { return id }
        return selection == .now && tab.isEmpty ? session.entityID : nil
    }
    /// Back to the top of 此刻, showing the song that is playing now.
    private func returnToPlaying() {
        booklet = nil
        let measurement = EvalPerformance.begin("SongSwitch")
        defer { measurement?.end() }
        EvalFrameWindow.observe("SongSwitch")
        readers.closeThen {
            selection = .now
            path.removeAll()
            if session.pendingEntity != nil { session.acceptPending() }
            else if let playing = playbackEntity, !NowSession.usesPreviewPlayback { session.showLive(playing) }
        }
    }
    /// The window-level sleeve remains visible across this navigation change;
    /// the destination supplies its actual hero frame before the flight lands.
    private func openFromCrate(_ item: CrateItem, root: String, source: String) {
        library.crateExploration.record(item, from: visibleStoryID ?? root)
        if source == "crate" {
            var transaction = Transaction(); transaction.disablesAnimations = true
            withTransaction(transaction) { push(.entity(item.id, root: root, source: nil)) }
        } else { push(.entity(item.id, root: root, source: source.isEmpty ? nil : source)) }
    }
    /// A tapped story name goes straight where it leads (anson 2026-11-18): a name whose
    /// identity is known opens its page; any other name is looked up in the catalogues.
    private func openStoryName(_ target: StoryTextLinks.Target, from origin: String, root: String, source pinnedSource: Source? = nil) {
        openStoryNameNow(target, from: origin, root: root, source: pinnedSource)
    }
    private func openStoryNameNow(_ target: StoryTextLinks.Target, from origin: String, root: String, source pinnedSource: Source? = nil) {
        if let id = target.entityID, let entity = resolvedEntity(id) {
            let destination = library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id))
            guard destination != library.catalog.canonicalID(for: SeedLibraryBridge.workID(origin)) else { return }
            do {
                _ = try SeedLibraryBridge.install(entity, into: library)
                library.visit(destination)
                push(.entity(entity.id, root: root, source: nil))
            } catch { toast = library.catalog.storageError }
        } else {
            let story = research.story(for: origin) ?? stories.story(for: origin)
            let source = pinnedSource ?? story?.source ?? Source(title: "", url: "")
            storyLookup = StoryLookup(name: target.name, source: source, root: root,
                context: story.flatMap { StoryNameCard.sentence(naming: target.name, in: $0.body) },
                role: creditedRole(target.name, on: origin))
        }
    }
    /// 「《Feast》作曲 · 编曲」: what this song's credits (MusicBrainz, the store) say this person did on it.
    private func creditedRole(_ name: String, on origin: String) -> String? {
        let catalog = library.catalog, song = catalog.canonicalID(for: SeedLibraryBridge.workID(origin))
        // MusicBrainz hangs 作曲/作词 on the work the recording performs, 编曲/演唱 on the recording itself.
        let works = catalog.relations(touching: song).filter { $0.from == song && [.performanceOf, .coverOf].contains($0.predicate) }
            .map { catalog.canonicalID(for: $0.to) }
        let creditWords = ["作曲", "作词", "填词", "编曲", "演唱", "制作", "监制", "录音", "混音", "演奏", "指挥", "和声"]
        var labels: [String] = []
        for node in [song] + works {
            for edge in catalog.relations(touching: node) where edge.from == node {
                let person = catalog.work(catalog.canonicalID(for: edge.to))
                guard person.isPerson, ScriptFold.sameCredits(person.title, name), !labels.contains(edge.label),
                      creditWords.contains(where: { edge.label.contains($0) }), edge.label.count <= 8 else { continue }
                labels.append(edge.label)
            }
        }
        guard !labels.isEmpty else { return nil }
        let title = SongTitlePresentation(library.catalog.work(song).title, isSong: true).title
        return "《\(title)》" + labels.prefix(3).joined(separator: " · ")
    }
    /// 最近探索 is written once the push has settled, never during a transition (the write
    /// persists the library to disk on the main thread).
    private func noteRecentLater(_ id: String) {
        let work = SeedLibraryBridge.workID(id)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            library.noteRecent(work)
        }
    }
    /// 打开 on the map: the work whose page lies right under the map is reached by going back
    /// to it, not by stacking a second copy of that page (MAP-COLLECTION-DESIGN §4.1).
    private func openFromMap(_ id: String, root: String) {
        let target = library.catalog.canonicalID(for: SeedLibraryBridge.workID(id))
        func same(_ other: String) -> Bool { library.catalog.canonicalID(for: SeedLibraryBridge.workID(other)) == target }
        if booklet != nil {
            closeClue()
            if let under = underBooklet, same(under) { return }
            library.visit(target)
            path.append(.entity(id,root:root,source:nil))
            return
        }
        let active = selection == .search ? searchPath : selection == .collection ? collectionPath : path
        if case .graph? = active.last {
            let below = active.dropLast().last
            let underneath: Bool
            switch below {
            case .entity(let under, _, _): underneath = same(under)
            case nil: underneath = selection == .now && same(session.entityID)
            default: underneath = false
            }
            if underneath {
                if selection == .search { searchPath.removeLast() }
                else if selection == .collection { collectionPath.removeLast() }
                else { path.removeLast() }
                return
            }
        }
        push(.entity(id, root: root, source: nil))
    }
    private func push(_ target: Destination) {
        let measurement = EvalPerformance.begin("PagePush")
        defer { measurement?.end() }
        EvalFrameWindow.observe("PagePush")
        if case .entity(let id, _, _) = target { noteRecentLater(id); PerfAction("push").finish(after: 0.8) }
        // Anonymous counts: a related work opened from another page (not a song's own page).
        if case .entity(let id, let root, let source) = target, id != root {
            UsageStats.shared.record(.workOpen, ["from": source == nil ? "card" : "story", "kind": resolvedEntity(id)?.kind.rawValue ?? "other"])
        }
        // Install reviewed text before the destination lays out. The crate's
        // sleeve flight must land on the final (compact) hero frame.
        if case .entity(let id, _, _) = target, let entity = resolvedEntity(id) {
            stories.load(id, reviewedStories: NowStoryContent.stories(for: entity, catalog: library.catalog), collectMaterials: false)
        }
        if booklet != nil { bookletPath.append(target) }
        else if selection == .search { searchPath.append(target) }
        else if selection == .collection { collectionPath.append(target) }
        else { path.append(target) }
    }

    private func pageRequest(_ id: String) -> String {
        let resolved = library.catalog.work(SeedLibraryBridge.workID(id)).catalogTrack != nil
        return id + ":" + String(storySettings.revision) + ":" + String(resolved)
            + ":" + String(appearances.value(for: listeningContext))
    }
    private func pageSettled(_ request: String) {
        guard request == storyRequest, settledStoryRequest != request else { return }
        settledStoryRequest = request
    }
    private func actions(for entity: SeedGraph.Entity, root: String, current: Bool) -> ShopPageActionsCache.Actions {
        pageActions.value(for: entity.id + "|" + root + "|" + String(current)) {
            .init(onStoryName: { openStoryName($0, from: entity.id, root: root) },
                  onReadingName: { openStoryName($0, from: entity.id, root: root, source: $1) },
                  onGraph: { openGraph($0, root: current ? nil : root) },
                  onOpen: { item, source in openFromCrate(item, root: root, source: source) },
                  onPlayback: togglePlayback, onNext: enqueue, onSave: save,
                  onWorks: { openGraph(entity.id, root: current ? nil : root, list: true) },
                  onObjectFrame: { objectFrames[$0] = $1 }, onRetry: { refresh(entity.id) },
                  onCreator: { openCreator(of: entity.id, root: root) })
        }
    }
    /// Unified root spatial stage hosting BOTH 此刻 (`nowPage`) and 唱片墙 (`RecordWallView`) inside
    /// a single `NavigationStack` with a single persistent top-right Liquid Glass toolbar capsule.
    @ViewBuilder private func spatialStage(wallBottomInset: CGFloat) -> some View {
        GeometryReader { geo in
            let _ = PerfAction.body("spatialStage")
            ZStack(alignment: .topLeading) {
                ShopNowPage.base.ignoresSafeArea()

                Group {
                    if ShopStyle.enabled {
                        RecordWallView(
                            now: wallNow,
                            nowPlaying: isPlaying,
                            onOpen: { id in
                                let entity = SeedLibraryBridge.entity(for: id, in: library)
                                library.visit(id)
                                collectionPath.append(.entity(entity.id, root: entity.id, source: nil))
                            },
                            onInspect: { id in bringIn(id) },
                            onTrail: { openSavedWalk($0) },
                            onClue: { id in openGraph(SeedLibraryBridge.entity(for:id,in:library).id) },
                            onNext: { library.queueCollectedRecordNext($0) },
                            onSearch: { openSearchField() },
                            onNow: { tabSelection.wrappedValue = .now },
                            searchRequest: searchFocusRequest,
                            wallRootReset: wallRootReset,
                            bottomInset: wallBottomInset,
                            embedInSpatialStage: true
                        )
                        .equatable()
                    } else {
                        CollectionWall(onTrail: { openSavedWalk($0) }, onNext: { library.queueCollectedRecordNext($0) }, dockHeight: 0)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .allowsHitTesting(selection == .collection)
                .accessibilityHidden(selection != .collection)
                nowPage
                    .environment(\.shopReadingWall,true)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .allowsHitTesting(selection == .now && booklet == nil)
                    .accessibilityHidden(selection != .now || booklet != nil)

                paperOverlay(root: booklet?.root ?? session.entityID, size: geo.size)
                    .overlay(alignment: .leading) {
                        if let booklet {
                            Color.clear.frame(width:22).contentShape(.rect)
                                .gesture(DragGesture(minimumDistance:12).onEnded { value in
                                    if value.translation.width > 70 && abs(value.translation.height) < 80 { clueBack(booklet.root) }
                                }).accessibilityHidden(true)
                        }
                    }
                    // Not while it is going down: a row tapped on the falling paper used to open the next page with
                    // the paper already gone, leaving 线索 open and 此刻 untouchable.
                    .allowsHitTesting(booklet != nil && wallCamera.paper > 0.5)
                    .accessibilityHidden(booklet == nil)

            }
            .frame(width: geo.size.width, height: geo.size.height)
            .gesture(TabSwipe(allows: swipeAllowed(towardWall:), began: swipeBegan, changed: swipeChanged, ended: swipeEnded))
        }
        .ignoresSafeArea()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .toolbar(selection == .collection && wallCamera.wallInlineSearchActive ? .hidden : .visible, for: .navigationBar)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topLeading) {
            if let request = booklet {
                clueNavigation(root:request.root)
                    .opacity(ShopLayerState(e:0,c:wallCamera.paper,p2:wallCamera.level).backOpacity)
                    .padding(.leading,16).padding(.top,62)
            }
        }
        .overlay(alignment: .topTrailing) {
            let active = selection == .collection && wallCamera.wallInlineSearchActive
            let q = selection == .collection ? wallCamera.wallPullProgress : 0
            // One width in 线索 and out of it (AUDIT-1210 ⑦): the capsule used to shrink to 100 pt when 线索 opened and
            // spring back when it closed. In 线索 its first slot keeps 听歌识曲, as everywhere (anson 12-10 「胶囊里空一个很丑」).
            let restingWidth = 144.0
            let width = active ? 302.0 : restingWidth + (370 - restingWidth) * q
            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        if let request = booklet {
                            Button {
                                // 线索 closes first; the slip of 听歌识曲 then opens over 此刻, as from anywhere else —
                                // once the paper is down (a row tapped meanwhile wins), and not twice for two taps.
                                guard wallCamera.paper > 0.5 else { return }
                                closeClue(then: {
                                    if library.recognition.phase == .idle { library.recognition.start(in: library) }
                                })
                            } label: {
                                Color.clear.frame(width: 48, height: 44).contentShape(.rect)
                            }.accessibilityLabel("听歌识曲").accessibilityIdentifier("recognition-start")
                            clueActions(root: request.root)
                        }
                        else {
                            Button {
                                if library.recognition.phase == .idle { library.recognition.start(in: library) }
                                else { library.recognition.cancel() }
                            } label: {
                                Color.clear.frame(width: 48, height: 44).contentShape(.rect)
                            }.accessibilityLabel("听歌识曲").accessibilityIdentifier("recognition-start")
                            unifiedToolbarPrimaryButton.frame(width: 48, height: 44)
                            unifiedToolbarSecondarySlot.frame(width: 48, height: 44)
                        }
                    }.opacity(0.001).allowsHitTesting(!active).accessibilityHidden(active)
                    let first = booklet != nil ? "square.and.arrow.up" : primarySymbol
                    let second = booklet != nil ? (clueSaved ? "star.fill" : "star") :
                        selection == .collection ? (wallCamera.wallSelecting ? "checkmark" : "checkmark.circle") : "ellipsis"
                    HStack(spacing: 20) {
                        if !active {
                            StageToolbarGlyph(icon: "shazam.logo", delay: 0)
                                .opacity(1 - smoothstep(0, 0.3, q))
                                .frame(width: 28 * (1 - q))
                        }
                        // 0.5.70: the glyphs are drawn apart from their (invisible) buttons and stayed at full strength
                        // when the button under them was off — 线索 with nothing to show, 取下 with nothing chosen, 多选
                        // on an empty wall, ☆ on a work that is not music. A tap on them did nothing.
                        let firstOff: Bool = booklet != nil ? false : {
                            switch currentToolbarLeftMode {
                            case .nowGraph: !wallCamera.nowHasGraph
                            case .wallTrash: wallCamera.wallSelectedCount == 0
                            case .nowCollapse, .wallSearch: false
                            }
                        }()
                        let secondOff: Bool = booklet != nil
                            ? !(currentTrail.last.flatMap(resolvedEntity)?.kind.isMusic ?? false)
                            : selection == .collection && !wallCamera.wallSelecting && !wallCamera.wallCanMultiselect
                        StageToolbarGlyph(icon: first, delay: 0).opacity(firstOff ? 0.32 : 1)
                        StageToolbarGlyph(icon: second, delay: 0.04).opacity((secondOff ? 0.32 : 1) * (active ? 0 : 1 - smoothstep(0, 0.3, q)))
                    }.padding(.leading, !active ? 10 : 15).foregroundStyle(CluePaper.thread)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    if active { WallSearchField(camera: wallCamera).padding(.leading, 52).padding(.trailing, 66) }
                    else if q > 0 {
                        Text("歌名、歌手或音乐链接").font(.system(size: 15.5)).foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1).padding(.leading, 52).opacity(smoothstep(0.6, 1, q)).allowsHitTesting(false)
                    }
                }.buttonStyle(.plain).frame(width: width, height: 44, alignment: .leading)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .accessibilityElement(children: .contain).accessibilityIdentifier("wall-toolbar-capsule")
                if active {
                    Button("取消") { wallCamera.searchCancelTick += 1 }
                        .buttonStyle(.plain).font(.system(size: 16, weight: .medium)).foregroundStyle(CluePaper.thread)
                        .frame(width: 50, height: 44).contentShape(.interaction, Rectangle().inset(by: -7))
                        .accessibilityIdentifier("wall-inline-search-cancel")
                }
            }.padding(.trailing, 17).padding(.top, 62)
        }
        .overlay(alignment: .topTrailing) {
            if library.recognition.phase != .idle {
                ZStack(alignment: .topTrailing) {
                    Color.clear.contentShape(.rect).onTapGesture { library.recognition.cancel() }
                        .accessibilityHidden(true)
                    RecognitionPaper(start: { library.recognition.start(in: library) }, search: {
                        library.recognition.cancel()
                        openSearchField()
                    }, paste: { text in
                        library.recognition.cancel()
                        bringFromShare(text)
                    })
                    .frame(maxWidth: 300).padding(.trailing, 17).padding(.leading, 16).padding(.top, 112)
                    .transition(reduceMotion ? .opacity : .offset(y: -10).combined(with: .opacity))
                }
            }
        }.animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: library.recognition.phase != .idle)
        .ignoresSafeArea()
        .sharePreview($clueShare)
    }

    private enum ToolbarLeftMode: Equatable {
        case nowGraph, nowCollapse, wallSearch, wallTrash
    }

    private var currentToolbarLeftMode: ToolbarLeftMode {
        if selection == .collection {
            return wallCamera.wallSelecting ? .wallTrash : .wallSearch
        } else {
            return readers.reader(for: session.entityID).isReading ? .nowCollapse : .nowGraph
        }
    }

    private var clueSaved: Bool {
        guard let id = currentTrail.last, let entity = resolvedEntity(id) else { return false }
        return SeedLibraryBridge.saved(entity,in:library)
    }
    private var primarySymbol: String {
        switch currentToolbarLeftMode {
        case .nowGraph: "trail"
        case .nowCollapse: "chevron.down"
        case .wallSearch: "magnifyingglass"
        case .wallTrash: "trash"
        }
    }
    private var unifiedToolbarPrimaryButton: some View {
        let mode = currentToolbarLeftMode
        let isDisabled: Bool = switch mode {
        case .nowGraph: !wallCamera.nowHasGraph
        case .nowCollapse, .wallSearch: false
        case .wallTrash: wallCamera.wallSelectedCount == 0
        }
        let a11yLabel: String = switch mode {
        case .nowGraph: RelationBookletView.name
        case .nowCollapse: "收起故事"
        case .wallSearch: "搜索"
        case .wallTrash: "从唱片墙取下所选"
        }
        let a11yID: String = switch mode {
        case .nowGraph: "now-graph"
        case .nowCollapse: "story-collapse"
        case .wallSearch: "wall-search"
        case .wallTrash: "collection-remove-selected"
        }
        return Button {
            switch mode {
            case .nowGraph: openGraph(session.entityID, root: nil)
            case .nowCollapse: readers.reader(for: session.entityID).requestClose()
            case .wallSearch: wallCamera.wallSearchTick += 1
            case .wallTrash: wallCamera.wallRemoveSelectedTick += 1
            }
        } label: {
            Color.clear.frame(width: 44, height: 44).contentShape(.rect)
        }
        .disabled(isDisabled)
        .accessibilityLabel(a11yLabel)
        .accessibilityValue(mode == .wallTrash ? "已选择 \(wallCamera.wallSelectedCount) 件" : "")
        .accessibilityIdentifier(a11yID)
    }

    private var unifiedToolbarSecondarySlot: some View {
        let onWall = (selection == .collection)
        let pullFade = onWall ? Double(1 - wallCamera.wallPullProgress) : 1.0
        let catalogID = library.catalog.canonicalID(for: SeedLibraryBridge.workID(session.entityID))
        let currentWork = library.catalog.work(catalogID)
        let isSeed = SeedNowContent.contains(session.entityID) && RecordShopArtReview.current == nil
        let loading = !isSeed && research.state(session.entityID) == .loading
        let fallbackOption: ShopPageMenu.FallbackOption? = {
            guard let platform = library.fallbackPlatform,
                  let title = library.fallbackActionTitle(for: currentWork) else { return nil }
            return .init(workID: catalogID, title: title, platform: platform)
        }()
        return ZStack {
            let selecting = wallCamera.wallSelecting
            Button { wallCamera.wallToggleSelectTick += 1 } label: {
                Color.clear.frame(width: 28, height: 28).contentShape(.rect)
            }
            .disabled(!selecting && !wallCamera.wallCanMultiselect)
            .accessibilityLabel(selecting ? "完成" : "多选")
            .accessibilityIdentifier(selecting ? "collection-selection-done" : "collection-multiselect")
            .allowsHitTesting(onWall).accessibilityHidden(!onWall)
                ShopPageMenu(
                    isMusic: session.entity.kind.isMusic,
                    canQueue: library.playbackPlatform == .apple && currentWork.isSong && currentWork.catalogRecordingID != nil,
                    canSave: false,
                    needsConnection: library.playbackPlatform == .apple && !library.musicConnected,
                    listenTitle: PlaybackPlatform.playTitle,
                    appleURL: library.playbackPlatform == .apple ? EntityActions.destination("在 Apple Music 打开", session.entity, library: library) : nil,
                    listenID: EntityActions.playbackID(session.entity, library: library),
                    fallbackOption: fallbackOption,
                    canRefresh: !isSeed && research.state(session.entityID) != .loading,
                    isLoading: loading,
                    hasSources: false,
                    onConnect: { Task { await library.connectMusic() } },
                    onNext: { enqueue(session.entity) },
                    onSave: { save(session.entity) },
                    onRetry: { refresh(session.entityID) },
                    onSources: { library.sourceSheet = catalogID },
                    onStop: { research.stop(session.entityID) },
                    feedbackContextID: session.entityID,
                    onFeedback: { wallCamera.feedbackRequestTick += 1 },
                    onSettings: { utility.show(.settings) },
                    onContact: { utility.show(.contact) },
                    onUpdate: { utility.show(.update) }
                )
                .equatable()
                .opacity(onWall ? 0 : 1)
                .allowsHitTesting(!onWall).accessibilityHidden(onWall)
        }
        .frame(width: 28, height: 28)
        .opacity(pullFade)
    }

    private func page(_ entity: SeedGraph.Entity, root: String, current: Bool, inSpatialStage: Bool = false, below: String? = nil) -> some View {
        let action = actions(for: entity, root: root, current: current)
        let tabActive = !inSpatialStage || selection == .now || wallCamera.isTransitioning
        return ShopNowPage(entity: entity, transitionNamespace: objectTransition, navigationRoot: root, arrivedFrom: below,
                    isCurrent: current, isPlaying: current && isPlaying, idle: current && session.state == .idle && !session.isWelcomeCase,
                    isTabActive: tabActive, embedInSpatialStage: inSpatialStage,
                    onStoryName: action.onStoryName, onReadingName: action.onReadingName,
                    onGraph: action.onGraph, onOpen: action.onOpen, onPlayback: action.onPlayback,
                    onNext: action.onNext, onSave: action.onSave, onWorks: action.onWorks,
                    onObjectFrame: action.onObjectFrame, onRetry: action.onRetry, onCreator: action.onCreator)
            .equatable()
            .background(PageTransitionCompletion(token: pageRequest(entity.id), onSettled: pageSettled))
    }
    private var canOfferUpdate: Bool {
        (library.onboardingDone || NowSession.usesPreviewPlayback) && !askPlatform
            && scenePhase == .active && selection == .now && path.isEmpty
            && library.recognition.phase == .idle && storyLookup == nil && library.sourceSheet == nil && !clipboardOffer && booklet == nil
            && readers.active?.isReading != true && !crateLifted && collectionArrival == nil
            && research.state(session.entityID) != .loading
    }

    /// Every platform starts with a record. A live or restored song takes priority
    /// over the bundled case, which never occupies the playback accessory.
    @ViewBuilder private var nowPage: some View {
        nowRecordPage
    }
    private var nowRecordPage: some View {
        page(session.entity, root: session.entityID, current: true, inSpatialStage: true)
            .task { session.remember(session.entityID); await session.prepare() }
    }
    /// The work page under this one in its stack (C): 此刻's record for the first page of the 此刻 tab.
    private func pageBelow(_ id: String) -> String? {
        // The visible tab's stack only: 此刻's path is kept while another tab is open.
        let (stack, base): ([Destination], String?) = switch selection {
        case .now: (path, session.entityID)
        case .collection: (collectionPath, nil)
        default: (searchPath, nil)
        }
        guard let index = stack.lastIndex(where: { if case .entity(let other, _, _) = $0 { return other == id }; return false }) else { return nil }
        if index == 0 { return base }
        if case .entity(let below, _, _) = stack[index - 1] { return below }
        return nil
    }
    private func entityPage(_ entity: SeedGraph.Entity, root: String, below: String? = nil) -> some View {
        page(entity, root: root, current: false, below: below)
            .task(id: entity.id) {
                if SeedNowContent.contains(entity.id) {
                    await library.catalog.preparePublicSelection(SeedLibraryBridge.workID(entity.id))
                }
            }
    }
    /// The artist line under a title opens that artist's own page.
    private func openCreator(of id: String, root: String) {
        guard !SeedNowContent.contains(id) else { return }
        let work = library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(id)))
        Task {
            guard let creator = await library.catalog.mainArtist(for: work.id, country: library.country) else { return }
            let entity = SeedLibraryBridge.entity(for: creator, in: library)
            library.visit(creator)
            push(.entity(entity.id, root: root, source: nil))
        }
    }
    private func openGraph(_ id: String, root: String? = nil, list: Bool = false) {
        let measure = PerfAction("clue")
        guard let entity = resolvedEntity(id) else { measure.finish(); return }
        do {
            _ = try SeedLibraryBridge.install(entity, into: library)
            session.remember(id)
            let origin = root ?? session.entityID
            let graphRoot = SeedNowContent.contains(id) && SeedNowContent.contains(origin) ? origin : id
            let trail = RelationBookletView.trail(root: graphRoot, to: id, dynamic: !SeedNowContent.contains(graphRoot),
                                                  library: library, research: research)
            openBooklet(root: graphRoot, trail: trail, source: RelationBookletView.sleeveID(id), measure: measure)
        } catch { measure.finish(); toast = library.catalog.storageError }
    }
    /// From 收藏: the song's walk as it was last left (anson 11-20 「它会跟着之后的挖掘」).
    private func openSavedWalk(_ root: String) {
        let measure = PerfAction("clue")
        let trail = RelationTrailStore().load(root: root)?.focusPath ?? [root]
        openBooklet(root: root, trail: trail.first == root ? trail : [root], source: nil, measure: measure)
    }
    private func togglePlayback() {
        // The counter's record cannot be played here; it opens in QQ 音乐 / 网易云.
        if library.playbackPlatform != .apple { listenToCounter(); return }
        // The record on the page is the one that plays (AUDIT-1210 ⑤, anson 12-10 「按建议」): tapping a record the
        // player is not holding used to pause the song that was playing, and the record itself never sounded.
        // A second tap while the first is still starting would cancel it.
        if library.playbackBusy || library.listening.busy { return }
        let shown = library.catalog.canonicalID(for: SeedLibraryBridge.workID(session.entityID))
        let holdsShown = library.currentTrack.map { library.isSameSong($0, shown) } ?? false
        if library.canControlPlayback, holdsShown { library.togglePlayback() }
        // Not connected to Apple Music yet: the connection comes first (its system prompt), as before.
        else if !NowSession.usesPreviewPlayback, library.music.snapshot.authorization != .authorized { Task { await library.connectMusic() } }
        else if NowSession.usesPreviewPlayback { session.previewPlaying.toggle() }
        else if session.entity.kind.isMusic, library.catalog.works[shown] != nil { library.listen(shown) }
        else if library.canControlPlayback { library.togglePlayback() }
        else { Task { await library.connectMusic() } }
    }
    private func bringsToCounter(_ id: WorkID) -> Bool {
        library.playbackPlatform != .apple && library.catalog.work(library.catalog.canonicalID(for: id)).isSong
    }
    private func bringIn(_ id: WorkID, frozen: Bool = false) {
        shareImport?.cancel()
        let entity = SeedLibraryBridge.entity(for: id, in: library)
        library.visit(id)
        if frozen { session.openLookup(entity) } else { session.bring(entity) }
        pageGeneration += 1
        utility.route = nil; storyLookup = nil; library.sourceSheet = nil
        booklet = nil; bookletPath.removeAll(); clueShare = nil
        path.removeAll()
        collectionPath.removeAll()
        if selection == .collection {
            leaveWall()
        } else {
            transitionGen += 1
            var quiet = Transaction(); quiet.disablesAnimations = true
            withTransaction(quiet) {
                wallCamera.isTransitioning = false
                wallCamera.progress = 0
                selection = .now
            }
        }
    }
    private func bringFromShare(_ text: String) {
        clipboardOffer = false; dismissedClipboardChange = UIPasteboard.general.changeCount
        shareImport?.cancel()
        let platform = library.playbackPlatform
        shareImport = Task {
            do {
                let id = try await library.importMusicShare(text)
                guard !Task.isCancelled, platform == library.playbackPlatform else { return }
                bringIn(id)
            } catch {
                guard !Task.isCancelled, platform == library.playbackPlatform else { return }
                toast = (error as? CatalogError) == .invalidLink ? "认不出这个链接里的歌" : (error as? LocalizedError)?.errorDescription ?? "没能打开这个链接"
            }
        }
    }
    private func listenToCounter() {
        guard session.entity.kind.isMusic, session.holdsRecord || session.isWelcomeCase else { openSearchField(); return }
        library.listen(library.catalog.canonicalID(for: SeedLibraryBridge.workID(session.entityID)))
    }
    /// In-place search on 唱片墙: switches to the wall and opens its native inline search overlay.
    private func openSearchField() {
        transitionGen += 1
        collectionPath.removeAll()
        if selection != .collection {
            var quiet = Transaction(); quiet.disablesAnimations = true
            withTransaction(quiet) {
                wallCamera.isTransitioning = false
                wallCamera.progress = 1
                selection = .collection
            }
        }
        searchFocusRequest += 1
    }
    /// Only asks whether the clipboard holds a web link (no paste prompt). The
    /// paste itself happens through PasteButton, and a dismissed link stays quiet.
    private func checkClipboard() {
        guard !NowSession.usesPreviewPlayback else { clipboardOffer = false; return }
        let board = UIPasteboard.general, change = board.changeCount
        guard change != dismissedClipboardChange, board.hasStrings || board.hasURLs else { clipboardOffer = false; return }
        // A link copied as a URL object (not as text) carries no text pattern to detect: its
        // presence is enough (anson 11-18 15:03: nothing was offered after copying in 网易云).
        if board.hasURLs { clipboardOffer = true; return }
        Task { @MainActor in
            let found = (try? await board.detectedPatterns(for: [\UIPasteboard.DetectedValues.probableWebURL, \UIPasteboard.DetectedValues.links])) ?? []
            clipboardOffer = !found.isEmpty && change == board.changeCount && change != dismissedClipboardChange
        }
    }
    private func enqueue(_ entity: SeedGraph.Entity) {
        do {
            let id = try SeedLibraryBridge.install(entity, into: library)
            queueRequest = entity.id
            library.queueNext(id)
        } catch { toast = library.catalog.storageError }
    }
    private func save(_ entity: SeedGraph.Entity) {
        do {
            let alreadySaved = SeedLibraryBridge.saved(entity, in: library)
            try SeedLibraryBridge.save(entity, into: library)
            let active = activePath
            let origin: String?
            switch active.last {
            case .entity(let id, _, _):
                if id != entity.id { origin = id }
                else {
                    switch active.dropLast().last {
                    case .entity(let parent, _, _): origin = parent
                    case .graph(let root, _, _): origin = RelationTrailStore().load(root: root)?.nodes[id]?.via
                    case .level(_, let trail): origin = trail.last
                    case .search: origin = nil
                    case nil: origin = booklet?.root ?? (selection == .now && session.entityID != id ? session.entityID : nil)
                    }
                }
            case .graph(let root, _, _): origin = RelationTrailStore().load(root: root)?.nodes[entity.id]?.via
            case .level(_, let trail): origin = trail.last == entity.id ? trail.dropLast().last : trail.last
            case .search: origin = nil
            case nil: origin = booklet != nil ? nil : session.entityID == entity.id ? nil : session.entityID
            }
            if let origin { library.recordCollectionOrigin(SeedLibraryBridge.workID(entity.id), from: origin) }
            if let error = library.persistenceError { toast = error; return }
            if entity.kind.isMusic && !alreadySaved && booklet == nil {
                let target = CollectionTabTarget.resolve()
                collectionArrival = CollectionArrival(entity: entity, origin: objectFrames[entity.id] ?? .zero, target: target)
                #if DEBUG
                let frame = target?.iconFrame ?? .zero
                motionReceipt = String(data: try! JSONSerialization.data(withJSONObject: ["target": [frame.minX,frame.minY,frame.width,frame.height], "reduceMotion": reduceMotion]), encoding: .utf8)!
                #endif
                savedToast = "已收藏《\(SongTitlePresentation(entity.title).title)》"
                toast = nil
            } else {
                toast = "已收藏《\(SongTitlePresentation(entity.title).title)》"
            }
        } catch { toast = library.catalog.storageError }
    }
}

/// The song that just started playing, as a small spinning record. Tap to go
/// to it (from any depth), swipe up to leave it.
private struct SwitchPrompt: View {
    let entity: SeedGraph.Entity
    let reduceMotion: Bool
    var onAccept: () -> Void
    var onDismiss: () -> Void
    @State private var spin = false
    var body: some View {
        Button(action: onAccept) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Color(white: 0.06))
                    Circle().strokeBorder(Color.white.opacity(0.07), lineWidth: 0.6).padding(4)
                    Circle().strokeBorder(Color.white.opacity(0.06), lineWidth: 0.6).padding(8)
                    PhysicalObject(entity: entity, showsDisc: false, size: CGSize(width: 22, height: 22))
                        .frame(width: 22, height: 22).clipShape(.circle)
                    Circle().fill(Color(white: 0.85)).frame(width: 3.5, height: 3.5)
                }
                .frame(width: 44, height: 44)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(reduceMotion ? nil : .linear(duration: 3.6).repeatForever(autoreverses: false), value: spin)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entity.title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(ArtworkPalette.tx)
                    Text(entity.subtitle).font(.system(size: 12)).foregroundStyle(ArtworkPalette.tx2)
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.black)
                    .frame(width: 34, height: 34).background(ArtworkPalette.tx, in: .circle)
            }
            .padding(.leading, 7).padding(.trailing, 8).padding(.vertical, 7)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { if $0.translation.height < -24 { onDismiss() } })
        .onAppear { spin = true }
        .accessibilityLabel("正在播放《\(entity.title)》")
        .accessibilityHint("回到这首")
        .accessibilityIdentifier("accept-track-switch")
    }
}

/// The sleeve the walk grew out of, when it is on screen; a plain cover otherwise.
private struct BookletZoom: ViewModifier {
    let source: String?
    let namespace: Namespace.ID
    func body(content: Content) -> some View {
        if let source { content.navigationTransition(.zoom(sourceID: source, in: namespace)) } else { content }
    }
}

private struct DockRoom: ViewModifier {
    let safeBottom: CGFloat
    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: ShopDock<EmptyView>.contentInset(safeBottom: safeBottom)).allowsHitTesting(false)
            }
    }
}

/// The paper's grain: the square plate repeated down the sheet. Plain image layers (0.5.70) — the Canvas that drew
/// them was redrawn, and its texture uploaded again, on every pass over the root view.
private struct CluePaperTexture: View, Equatable {
    let width: CGFloat
    let height: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<max(1, Int(ceil(height / max(1, width)))), id: \.self) { _ in
                Image(uiImage: ShopPlates.shared.worldImage("clue-paper.jpg")).resizable().frame(width: width, height: width)
            }
        }
        .frame(width: width, height: height, alignment: .top).clipped()
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct ClueDockMotion: AnimatableModifier {
    nonisolated var c: CGFloat
    nonisolated var animatableData: CGFloat { get { c } set { c = newValue } }
    func body(content:Content) -> some View {
        let state = ShopLayerState(e:0,c:c,p2:0)
        content.offset(y:state.dockOffset).opacity(state.dockOpacity)
    }
}

private struct StageToolbarGlyph: View {
    let icon: String
    let delay: Double
    @State private var displayed: String
    @State private var scale: CGFloat = 1
    @State private var opacity: Double = 1
    @State private var generation = 0

    init(icon: String, delay: Double) {
        self.icon = icon
        self.delay = delay
        _displayed = State(initialValue: icon)
    }

    private var previewOpacity: CGFloat? {
        WorldReview.number("k").map { k in
            k < 0.38 ? 1 - smoothstep(0, 0.38, k) : smoothstep(0, 0.35, (k - 0.38) / 0.62)
        }
    }
    private var previewScale: CGFloat? {
        WorldReview.number("k").map { k in
            if k < 0.38 { return 1 - 0.5 * smoothstep(0, 0.38, k) }
            let t = min(1, (k - 0.38) / 0.62)
            return 0.5 + 0.5 * (1 - pow(1 - t, 3) + sin(t * .pi) * 0.06)
        }
    }
    var body: some View {
        Group {
            if displayed == "trail" { TrailMark(size: 19) }
            else { Image(systemName: displayed).font(.system(size: 19)) }
        }
        .id(displayed)
        .transition(.asymmetric(insertion: .identity, removal: .opacity))
        .scaleEffect(previewScale ?? scale).opacity(previewOpacity ?? opacity)
        .frame(width: 28, height: 28)
        .onChange(of: icon) { _, next in
            generation += 1
            let token = generation
            withAnimation(.easeIn(duration: 0.114).delay(delay), completionCriteria: .logicallyComplete) {
                scale = 0.5
                opacity = 0
            } completion: {
                guard generation == token else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { displayed = next }
                withAnimation(.spring(duration: 0.19, bounce: 0.25)) { scale = 1 }
                withAnimation(.easeOut(duration: 0.19 * 0.35)) { opacity = 1 }
            }
        }
    }
}

private struct WallSearchField: View {
    @Bindable var camera: WallCamera
    @FocusState private var focused: Bool
    var body: some View {
        TextField("", text: $camera.searchText, prompt: Text("歌名、歌手或音乐链接").foregroundStyle(.white.opacity(0.6)))
            .font(.system(size: 15.5)).foregroundStyle(.white).focused($focused).submitLabel(.search)
            .onSubmit { camera.searchSubmitTick += 1 }
            .onChange(of: camera.searchFocusTick) { _, _ in focused = true }
            .accessibilityIdentifier("wall-inline-search-field")
    }
}

/// A horizontal pan anywhere on 此刻 / 唱片墙 that scrubs the camera between them. It never starts inside something that
/// scrolls sideways (the crate, 最近听过), over a text selection, or in a direction with no tab to go to; once it starts,
/// the vertical scroll under the finger lets go.
struct TabSwipe: UIGestureRecognizerRepresentable {
    /// Finger travel for the whole move (pt).
    static let travel: CGFloat = 240
    var allows: (_ towardWall: Bool) -> Bool
    var began: () -> Void
    var changed: (CGFloat) -> Void
    var ended: (_ dx: CGFloat, _ vx: CGFloat, _ cancelled: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(self) }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }
    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) { context.coordinator.parent = self }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let parent = context.coordinator.parent
        let dx = recognizer.translation(in: nil).x, vx = recognizer.velocity(in: nil).x
        switch recognizer.state {
        case .began:
            context.coordinator.releaseScrolling()
            parent.began(); parent.changed(dx)
        case .changed: parent.changed(dx)
        case .ended: parent.ended(dx, vx, false)
        case .cancelled, .failed: parent.ended(dx, vx, true)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TabSwipe
        weak var touched: UIView?
        init(_ parent: TabSwipe) { self.parent = parent }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touched = touch.view
            return true
        }
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let t = pan.translation(in: nil), v = pan.velocity(in: nil)
            let x = abs(t.x) > 2 ? t.x : v.x, y = abs(t.x) > 2 ? t.y : v.y
            guard x != 0, abs(x) > 1.4 * abs(y) else { return false }
            var view = touched
            while let current = view {
                if let text = current as? UITextView, text.selectedRange.length > 0 { return false }
                if let scroll = current as? UIScrollView, scroll.isScrollEnabled,
                   scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                view = current.superview
            }
            return parent.allows(x < 0)
        }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        /// The wall's vertical scroll may have started on the first few points of the swipe; let it go.
        func releaseScrolling() {
            var view = touched
            while let current = view {
                if let scroll = current as? UIScrollView {
                    scroll.panGestureRecognizer.isEnabled = false
                    scroll.panGestureRecognizer.isEnabled = true
                }
                view = current.superview
            }
        }
    }
}

/// The shadow a sheet of paper casts on the wall above its top edge (stands in for `.shadow(radius: 13, y: -10)`,
/// fixed, so a rising sheet costs no offscreen pass).
struct PaperEdgeShadow: View {
    static let height: CGFloat = 30
    var body: some View {
        LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0.10), location: 0.45),
                               .init(color: .black.opacity(0.30), location: 1)], startPoint: .top, endPoint: .bottom)
            .frame(height: Self.height).allowsHitTesting(false).accessibilityHidden(true)
    }
}
