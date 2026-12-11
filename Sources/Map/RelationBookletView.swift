import SwiftUI

/// 线索 (0.5.52, named by anson 12-02; was the relation map, REQ-1201e booklet v4): one level per page, each level its own
/// push, so the system back swipe goes up one level (anson 12-01 23:00 「做不到右滑直接返回上一级……上一级跟下一级
/// 之间应该要有动画衔接」). The page is the work you are on — its cover, what it is to the one before, play,
/// open and ☆ — and under it, one row per work it connects to, each with the small covers of where that one
/// leads next. Tapping a row with an arrow pushes that work's page, its cover zooming up from the row; a work
/// never looked up starts its lookup there. The way you came sits at the top; the walk is shared as one
/// card. It opens over everything (from the record on 此刻), so the tabs and mini player never change.
struct RelationBookletView: View, @MainActor Equatable {
    /// A page is its walk; the actions are the root view's own (0.5.70: see RecordWallView).
    static func == (a: Self, b: Self) -> Bool {
        a.root == b.root && a.trail == b.trail && a.transition == b.transition && a.isFirst == b.isFirst && a.active == b.active
    }
    let root: String
    /// The works from `root` to the one this page is about.
    let trail: [String]
    let transition: Namespace.ID
    /// The first page of the walk closes the whole thing; later pages go back one level natively.
    var isFirst = false
    var onDive: (String) -> Void
    var onTrail: (Int) -> Void
    var onClose: () -> Void
    var onEntity: (String) -> Void
    var onSave: (SeedGraph.Entity) -> Void
    /// False while the page waits below the screen for the song on 此刻 (0.5.65): it is laid out and drawn ahead,
    /// so opening 线索 only raises the paper, but it starts no lookup and records nothing until it is opened.
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Library.self) private var library
    @Environment(LeadResearch.self) private var research
    @Environment(\.shopUtilityPresentation) private var utility
    @State private var rows: [Row] = []
    @State private var started = false
    @State private var sharing: ShareContent?
    /// Lookups asked for from here: loading from the tap on, not only once the job has registered,
    /// so a page never flashes 「没有再连出去的作品」 before its lookup starts.
    @State private var requested: Set<String> = []

    static let name = "线索"

    struct Row: Identifiable, Equatable {
        let id: String
        let label: String
        /// Where this one leads next, besides the page it is on (the small covers under its title).
        let next: [String]
        /// There is a page behind it: more works, or a lookup not yet made.
        let deeper: Bool
        /// True when tapping this row will trigger a fresh lookup rather than showing cached links.
        let unlooked: Bool
    }

    private var focus: String { trail.last ?? root }
    private var isDynamic: Bool { !SeedNowContent.contains(root) || RecordShopArtReview.current != nil }
    private func entity(_ id: String) -> SeedGraph.Entity? {
        #if DEBUG && targetEnvironment(simulator)
        if WorldReview.enabled, let entry = ClueReview.entries[id] { return entry }
        #endif
        return RelationMapView.lookup(id, dynamic:isDynamic, library:library)
    }
    private func work(_ id: String) -> Work { library.catalog.work(library.catalog.canonicalID(for: SeedLibraryBridge.workID(id))) }
    static func sourceID(_ trail: [String]) -> String { "booklet-row:" + trail.joined(separator: "|") }
    /// A work page's record, which the walk grows out of when it is opened from there.
    static func sleeveID(_ id: String) -> String { "booklet-sleeve:" + id }

    var body: some View {
        let _ = PerfAction.body("RelationBookletView")
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let entity = entity(focus) { header(entity) }
                ZStack(alignment: .topLeading) {
                    CluePaper.rule.frame(height: 1)
                    CluePaper.rule.frame(height: 1).offset(y: 3)
                    CluePaper.accent.frame(width: 30, height: 1)
                }.frame(height:4,alignment:.topLeading).padding(.leading,24).padding(.trailing,22)
                list
            }.padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(CluePaper.ink).tint(CluePaper.accent)
        .environment(\.colorScheme, .light)
        .task { prepare() }
        .onChange(of: active, initial: true) { _, now in if now { activate() } }
        .task(id: library.catalog.revision) {
            // Facts landing while the page is open: redraw at most every quarter second.
            guard started else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            refresh(animated: true)
        }
        .onChange(of: research.state(focus)) { _, _ in refresh(animated: true) }
    }

    // MARK: The way you came

    // MARK: The work this page is about

    private func header(_ entity: SeedGraph.Entity) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label = arrivedBy, !label.isEmpty {
                Text(label).font(.system(size:12,weight:.semibold)).tracking(0.6)
                    .foregroundStyle(CluePaper.accent).frame(height:12)
            }
            Text(entity.title).font(.custom(DesignFonts.editorialName,fixedSize:27)).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                .accessibilityIdentifier("booklet-focus-title").padding(.top,7)
            // One line: a long list of performers ran onto a second and pushed the buttons onto the rule below (anson
            // 12-10 「错位了两个按钮」).
            Text(identity(entity)).font(.system(size:13.5)).foregroundStyle(CluePaper.ink2).lineLimit(1).truncationMode(.tail).padding(.top,5)
            HStack(spacing:9) {
                if let route = playRoute(entity) {
                    Button { play(entity,route) } label: {
                        Label(route.title,systemImage:"play.fill").padding(.horizontal,15)
                            .frame(height:36).background(CluePaper.accent,in:.capsule).foregroundStyle(.white)
                    }.disabled(library.playbackBusy || playingNow(entity)).accessibilityIdentifier("booklet-play")
                }
                Button { onEntity(entity.id) } label: {
                    Text("看故事").padding(.horizontal,15).frame(height:36).foregroundStyle(CluePaper.accent)
                        .overlay(Capsule().strokeBorder(CluePaper.accent.opacity(0.53),lineWidth:1))
                }.accessibilityIdentifier("booklet-open")
            }.font(.system(size:15,weight:.semibold)).buttonStyle(.plain).padding(.top,14)
        }
        .padding(.horizontal,24).padding(.top,26)
        .frame(maxWidth:.infinity, alignment:.leading)
        // At least the usual height (the rows start in the same place page after page); a two-line title makes it taller
        // instead of pushing the buttons onto the rule.
        .padding(.bottom, 14)
        .frame(minHeight:trail.count > 1 ? 172 : 156,alignment:.topLeading)
    }

    // MARK: What it connects to

    @ViewBuilder private var list: some View {
        let state: LeadState? = isDynamic ? research.state(focus) ?? (requested.contains(focus) ? .loading : nil) : .ready
        if state == .loading, rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                lookingUp
                ForEach(0..<3, id: \.self) { _ in skeletonRow }
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("booklet-loading")
        } else if rows.isEmpty {
            emptyOrFailed(state)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(rows, id: \.id) { row in
                    if let entity = entity(row.id) {
                        rowView(row, entity)

                    }
                }
                if state == .loading { lookingUp.padding(.top, 6) }
            }
            .padding(.top, 2)
            .accessibilityElement(children: .contain).accessibilityIdentifier("booklet-rows")
        }
    }

    /// A row grows with what it holds (0.5.65, anson 12-03: the small covers sat on the divider when a row had them):
    /// at least 104 pt, the text column 16 pt clear of the rule below it.
    private func rowView(_ row: Row, _ entity: SeedGraph.Entity) -> some View {
        let dim = ClueObject.size(for:entity)
        return ZStack(alignment: .topLeading) {
            Group {
                // A film, a game, a book… is the crate's photographed object (0.5.70 (99), anson 12-10 「这里电影的封套也是
                // 老的版本，都换新的标准」); music keeps its cover.
                if entity.kind.isMusic {
                    ClueObject(entity:entity).frame(width:dim.width,height:dim.height)
                } else {
                    ShopObject(entity: entity, height: Self.fit(entity, width: 58, height: 58), cached: true)
                        .shadow(color: .black.opacity(0.22), radius: 4, y: 4)
                }
            }
            .frame(width:58,height:58).offset(x:24,y:22)
            VStack(alignment:.leading,spacing:0) {
                Text(row.label).font(.system(size:11.5,weight:.semibold)).tracking(0.6).foregroundStyle(CluePaper.accent)
                Text(entity.title).font(.custom(DesignFonts.editorialName,fixedSize:18.5)).lineLimit(1).padding(.top,5)
                Text(identity(entity)).font(.system(size:12.5)).foregroundStyle(CluePaper.ink2).lineLimit(1).padding(.top,4)
                let next = row.next.prefix(4).compactMap { raw in self.entity(raw).map { (raw, $0) } }
                if !next.isEmpty {
                    HStack(spacing:4) {
                        ForEach(next, id: \.0) { raw, related in
                            ShopCover(artwork:related.artworkAsset,title:related.title,workID:SeedLibraryBridge.workID(raw))
                                .frame(width:28,height:21).clipped()
                        }
                    }.padding(.top,8)
                }
            }.padding(.leading,100).padding(.trailing,92).padding(.top,18).padding(.bottom,16)
            Image(systemName:"arrow.right").font(.system(size:17,weight:.medium)).foregroundStyle(CluePaper.accent)
                .frame(maxWidth:.infinity,alignment:.trailing).padding(.trailing,20).padding(.top,41)
        }
        .frame(maxWidth:.infinity, minHeight:104, alignment:.topLeading)
        .overlay {
            Button { row.deeper ? onDive(row.id) : onEntity(row.id) } label: {
                Color.clear.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel(entity.title).accessibilityIdentifier("booklet-row-"+row.id)
        }
        .overlay(alignment: .topTrailing) {
            if let route = playRoute(entity) {
                Button { play(entity,route) } label: {
                    Image(systemName:"play.fill").font(.system(size:13)).foregroundStyle(CluePaper.accent)
                        .frame(width:34,height:34)
                }.buttonStyle(.plain).disabled(playingNow(entity) || library.playbackBusy).accessibilityIdentifier("booklet-play-"+row.id)
                .padding(.trailing,44).padding(.top,30)
            }
        }
        .overlay(alignment: .bottom) {
            CluePaper.rule.frame(height:0.5).padding(.leading,100).padding(.trailing,22)
        }
        .task(id:entity.id) { loadPhoto(entity.id) }
    }

    private var lookingUp: some View {
        HStack(spacing: 8) {
            BookletDisc()
            Text("正在查\(entity(focus)?.title ?? "")连着的作品").font(.system(size: 13)).foregroundStyle(Booklet.ink2).lineLimit(1)
        }.padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 2)
    }
    private var skeletonRow: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 4).fill(Booklet.skeleton.opacity(0.8)).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 10) {
                Capsule().fill(Booklet.skeleton).frame(width: 90, height: 10)
                Capsule().fill(Booklet.skeleton).frame(width: 170, height: 10)
            }
            Spacer()
        }
        .padding(.horizontal, 24).padding(.vertical, 10).frame(minHeight: 72)
        .phaseAnimator([0.45, 1]) { view, phase in view.opacity(phase) } animation: { _ in .easeInOut(duration: 1.2) }
    }
    @ViewBuilder private func emptyOrFailed(_ state: LeadState?) -> some View {
        let title = entity(focus)?.title ?? ""
        VStack(alignment: .leading, spacing: 10) {
            if state == .failed, let job = research.jobs.values[focus] {
                Text("没查成：" + (job.failureLine ?? "这次查找中断了"))
                    .font(.system(size: 13.5)).foregroundStyle(Booklet.ink2)
                if job.failure == .personalDailyBudget {
                    Button("联系作者") { utility?.show(.contact) }
                        .font(.system(size: 13.5, weight: .medium)).foregroundStyle(Booklet.brass).buttonStyle(.plain)
                } else {
                    Button("重查") { lookUp(force: true) }
                        .font(.system(size: 13.5, weight: .medium)).foregroundStyle(Booklet.brass).buttonStyle(.plain)
                        .accessibilityIdentifier("booklet-retry")
                }
            } else {
                Text("《\(title)》没有再连出去的作品").font(.system(size: 13.5)).foregroundStyle(Booklet.ink2)
            }
        }
        .padding(.horizontal, 24).padding(.top, 18)
        .accessibilityElement(children: .contain).accessibilityIdentifier("booklet-empty")
    }

    // MARK: Loading

    /// A work never looked up is looked up when its page opens (0.5.51 reverses 0.5.46).
    private func lookUp(force: Bool = false) {
        guard isDynamic, force || research.state(focus) == nil, let subject = research.subject(focus, library: library) else { return }
        requested.insert(focus)
        let parent = trail.dropLast().last ?? root
        Task { await research.load(subject, library: library, force: force, context: .init(rootID: root, parentID: parent)) }
    }
    private func prepare() {
        guard !started else { return }
        rows = compute()
        started = true
    }
    /// What opening a page does (each time it is opened): count it, look its work up if never looked up, keep the walk.
    private func activate() {
        lookUp()
        // The walk is kept at once: 收藏 reopens it and the wall's sticker reads it (its encoding and write are off the
        // main thread since 0.5.70). Only the visit's count waits until the page has arrived.
        remember()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1100))
            if trail.count == 1 { UsageStats.shared.record(.mapOpen, ["list": "0"]) }
            else { UsageStats.shared.record(.mapWalk, ["steps": String(min(trail.count - 1, 20)), "kind": entity(focus)?.kind.rawValue ?? "other"]) }
        }
    }
    private func refresh(animated: Bool) {
        let computed = compute()
        guard computed != rows else { return }
        withAnimation(animated && !reduceMotion ? .easeOut(duration: 0.25) : nil) { rows = computed }
    }
    /// 收藏 reopens a song's walk where it was last left (anson 11-20); the trail store keeps it.
    private func remember() {
        let store = RelationTrailStore()
        var model = store.load(root: root) ?? RelationMapModel(root: root)
        for (from, to) in zip(trail, trail.dropFirst()) where model.nodes[to]?.via != from {
            model.walk(to: to, from: from, label: Self.label(to, from: from, root: root, dynamic: isDynamic, library: library))
        }
        model.setFocus(focus)
        store.saveDetached(model)
    }

    // MARK: What a page lists

    static func neighbors(of focus: String, root: String, dynamic: Bool, library: Library) -> [FocusNeighbor] {
        dynamic ? FocusNeighbors.dynamic(focus: focus, root: root, origin: nil, originLabel: nil, library: library)
                : FocusNeighbors.seed(focus: focus, origin: nil, originLabel: nil)
    }
    static func label(_ id: String, from: String, root: String, dynamic: Bool, library: Library) -> String {
        neighbors(of: from, root: root, dynamic: dynamic, library: library).first { $0.id == id }?.label ?? ""
    }
    /// What this page is to the one before it (「配乐出自」).
    private var arrivedBy: String? {
        guard trail.count > 1 else { return nil }
        return Self.label(focus, from: trail[trail.count - 2], root: root, dynamic: isDynamic, library: library)
    }
    /// The works on this page: what it touches directly, minus the way back (the trail shows it),
    /// grouped as the old map placed them (出处, same work, made from it, people).
    private func compute() -> [Row] {
        #if DEBUG && targetEnvironment(simulator)
        if WorldReview.enabled, let fixture = ClueReview.pages[focus] { return fixture }
        #endif
        let path = Set(trail)
        let neighbors = { (id: String) in Self.neighbors(of: id, root: root, dynamic: isDynamic, library: library) }
        let direct = neighbors(focus)
            .enumerated()
            .filter { !path.contains($0.element.id) && entity($0.element.id) != nil && shows($0.element) }
            .sorted { $0.element.sector.rawValue != $1.element.sector.rawValue ? $0.element.sector.rawValue < $1.element.sector.rawValue : $0.offset < $1.offset }
            .map(\.element)
        return direct.map { neighbor in
            let onward = neighbors(neighbor.id).lazy
                .filter { $0.id != focus && !path.contains($0.id) && entity($0.id) != nil && shows($0) }
                .prefix(4).map(\.id)
            let unlooked = isDynamic && research.state(neighbor.id) == nil && research.subject(neighbor.id, library: library) != nil
            return Row(id: neighbor.id, label: neighbor.label, next: Array(onward.prefix(4)), deeper: !onward.isEmpty || unlooked, unlooked: unlooked)
        }
    }
    /// The walk to `target` the crate drew (root → … → target), for opening the book at a work.
    static func trail(root: String, to target: String, dynamic: Bool, library: Library, research: LeadResearch) -> [String] {
        guard target != root else { return [root] }
        let key = library.catalog.canonicalID(for: SeedLibraryBridge.workID(target))
        if dynamic, let lead = research.navigationLeads(root, library: library).first(where: {
            library.catalog.canonicalID(for: SeedLibraryBridge.workID($0.id)) == key }), let leadPath = lead.path, leadPath.count >= 2 {
            return [root] + leadPath.dropFirst().map { step in
                step == leadPath.last ? target : library.catalog.canonicalID(for: SeedLibraryBridge.workID(step)).rawValue
            }
        }
        return [root, target]
    }

    // MARK: Small things

    /// Someone else's arrangement or cover video is not shown (anson 12-01: 「如果说算法规则没有办法真正找到
    /// youtube上的改编，就先去掉吧别在这里凑数了」); the bundled example still carries one. Official MVs stay.
    private func shows(_ neighbor: FocusNeighbor) -> Bool {
        guard entity(neighbor.id)?.kind == .video else { return true }
        return !["改编", "翻唱", "钢琴", "翻弹", "混音", "演奏"].contains { neighbor.label.contains($0) }
    }
    private var shareIDs: [WorkID] {
        trail.enumerated().map { index, raw in
            if index > 0, let key = WorkID(rawValue: raw), library.catalog.works[library.catalog.canonicalID(for: key)] != nil { return key }
            return SeedLibraryBridge.workID(raw)
        }
    }
    /// The reader's platform plays it (「播放」, whichever app that is — anson 12-02 「如果默认就是网易云，那应该直接播放
    /// 就行」); when only the other platform has it, the button says where it goes, on one line.
    private enum PlayRoute {
        case primary, fallback(PlaybackPlatform)
        var title: String { if case .fallback(let p) = self { p.listenTitle } else { PlaybackPlatform.playTitle } }
        var symbol: String { if case .fallback = self { "arrow.up.forward.app" } else { "play.fill" } }
    }
    private func playRoute(_ entity: SeedGraph.Entity) -> PlayRoute? {
        guard entity.kind.isMusic else { return nil }
        if EntityActions.labels(entity, library: library).contains(library.playbackPlatform.listenTitle) { return .primary }
        if let platform = library.fallbackPlatform, library.fallbackMusicWork(SeedLibraryBridge.workID(entity.id)) != nil { return .fallback(platform) }
        return nil
    }
    private func play(_ entity: SeedGraph.Entity, _ route: PlayRoute) {
        if case .fallback = route { library.listenOnFallback(SeedLibraryBridge.workID(entity.id)) }
        else { library.listen(SeedLibraryBridge.workID(entity.id)) }
    }
    private func playingNow(_ entity: SeedGraph.Entity) -> Bool {
        guard let current = library.currentTrack else { return false }
        return library.catalog.canonicalID(for: current) == library.catalog.canonicalID(for: SeedLibraryBridge.workID(entity.id))
    }
    /// What the work is before who made it, as on its page: 「电影 · 2025」, 「牛尾宪辅」.
    private func identity(_ entity: SeedGraph.Entity) -> String {
        #if DEBUG && targetEnvironment(simulator)
        if WorldReview.enabled, let fixture = ClueReview.entries[entity.id] { return fixture.subtitle }
        #endif
        return ShopNowPage.identityLine(entity, work: work(entity.id), rest: entity.subtitle)
    }
    /// Artists get their Apple Music photo.
    private func loadPhoto(_ id: String) {
        let work = work(id)
        if work.art.isEmpty, work.isPerson, work.id.rawValue.hasPrefix("apple:artist:") {
            Task { await WorkArtworkStore.shared.loadAppleArtist(String(work.id.rawValue.dropFirst("apple:artist:".count))) }
        }
    }
    /// The object's height so that it fits a box (objects differ in shape).
    static func fit(_ entity: SeedGraph.Entity, width: CGFloat, height: CGFloat, sleeve: Bool = false) -> CGFloat {
        let kind = sleeve && entity.kind.isMusic ? "lp" : ShopStyle.objectKind(entity.kind)
        let aspect = max(0.2, ShopSprite.aspect(kind))
        return min(height, width / aspect)
    }
}

/// The book's paper and inks (REQ-1201e map v4).
enum Booklet {
    static let paper = Color(red: 0.953, green: 0.933, blue: 0.894)
    static let ink = Color(red: 0.133, green: 0.110, blue: 0.086)
    static let ink2 = Color(red: 0.482, green: 0.435, blue: 0.384)
    static let ink3 = Color(red: 0.651, green: 0.604, blue: 0.549)
    static let brass = Color(red: 0.659, green: 0.482, blue: 0.235)
    static let gold = Color(red: 0.722, green: 0.529, blue: 0.239)
    static let hair = Color(red: 0.878, green: 0.839, blue: 0.776)
    static let rule = Color(red: 0.847, green: 0.800, blue: 0.725)
    static let outline = Color(red: 0.804, green: 0.749, blue: 0.663)
    static let skeleton = Color(red: 0.890, green: 0.851, blue: 0.788)
}

/// The 线索 mark: one work, a turn of the line, the next (drawn for 0.5.52; replaces the graph symbol).
struct TrailMark: View {
    var size: CGFloat = 20
    var body: some View {
        Image("TrailMark").renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A record turning while the next page is looked up.
private struct BookletDisc: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false
    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.13, green: 0.13, blue: 0.13))
            Circle().fill(Color(red: 0.79, green: 0.66, blue: 0.42)).frame(width: 6.5, height: 6.5)
            Capsule().fill(Color.white.opacity(0.22)).frame(width: 1.2, height: 4).offset(y: -6)
        }
        .frame(width: 18, height: 18)
        .rotationEffect(.degrees(turning ? 360 : 0))
        .onAppear { guard !reduceMotion else { return }; withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) { turning = true } }
        .accessibilityHidden(true)
    }
}

#if DEBUG && targetEnvironment(simulator)
/// The offline rows and photographs used to produce the seven handoff targets.
private enum ClueReview {
    static func entry(_ id:String,_ kind:SeedGraph.Kind,_ title:String,_ meta:String,_ art:String?) -> SeedGraph.Entity {
        .init(id:id,kind:kind,title:title,subtitle:meta,artworkAsset:art,fallbackGlyph:nil,hook:"",actions:[])
    }
    static let entries: [String:SeedGraph.Entity] = {
        let values = [entry("pool",.song,"in the pool","牛尾宪辅","pool"),entry("film",.film,"电锯人 蕾塞篇","电影 · 2025","film"),
                      entry("summer",.album,"summer’s end","原声专辑 · 2025","pool"),entry("ushio",.person,"牛尾宪辅","作曲家","verified-q11190062"),
                      entry("csm",.manga,"电锯人","漫画 · 藤本树","csm"),entry("jane",.song,"JANE DOE","米津玄师、宇多田光","jane"),
                      entry("director",.person,"吉原达矢","导演",nil)]
        var map = Dictionary(uniqueKeysWithValues:values.map { ($0.id,$0) })
        for key in ["verified-q11190062","mcml","paprika","distance","kickback","olk"] {
            map[key] = entry(key,.album,key,"",key)
        }
        return map
    }()
    static func row(_ id:String,_ label:String,_ next:[String])->RelationBookletView.Row {
        .init(id:id,label:label,next:next,deeper:true,unlooked:false)
    }
    static let pages = [
        "pool":[row("film","配乐出自",["csm","jane","pool","verified-q11190062"]),row("summer","收录于",["verified-q11190062"]),row("ushio","作曲",["pool","mcml","paprika","film"])],
        "film":[row("csm","原作",["verified-q11190062","film"]),row("jane","片尾曲",["distance","kickback","olk"]),row("summer","配乐",["verified-q11190062"]),row("director","导演",[])]
    ]
}
#endif

