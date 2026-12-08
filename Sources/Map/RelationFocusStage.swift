import SwiftUI

// MARK: - Relation map v2: one work in the middle and what touches it directly
// (anson 11-30, Design/review/REQ-1130 设计稿①, confirmed 15:00).

/// A work directly related to the one in focus. The label is read from the focus:
/// 「原作」「片尾曲」「作曲」 means "this is the focus's 原作 / 片尾曲 / 作曲".
struct FocusNeighbor: Equatable, Identifiable, Sendable {
    enum Sector: Int, Sendable, CaseIterable {
        /// Where the focus comes from: 原作, 出自, 原曲, 收录于.
        case upstream
        /// Songs and versions of the same work: 主题曲, 片尾曲, 收录歌曲, 作品.
        case sameWork
        /// Covers, arrangements, samples and videos made from the focus.
        case derived
        /// 作曲, 演唱, 导演.
        case people
        case other
    }
    let id: String
    var label: String
    var sector: Sector
    /// Other works this one connects to besides the focus (the paper chip), 0 hides it.
    var more: Int = 0
}

/// The eight places around the focus. Fixed, so a reader learns where to look:
/// up = 出处, right = same work, down = people, lower right = made from it, left = 来路.
enum FocusCell: String, CaseIterable, Sendable {
    case tl, tc, tr, ml, mr, bl, bc, br
    var column: Int { switch self { case .tl, .ml, .bl: 0; case .tc, .bc: 1; case .tr, .mr, .br: 2 } }
    var row: Int { switch self { case .tl, .tc, .tr: 0; case .ml, .mr: 1; case .bl, .bc, .br: 2 } }
}

struct FocusLayout: Equatable, Sendable {
    var cells: [String: FocusCell] = [:]
    /// Neighbors that did not fit; shown as one pile that opens the list.
    var hidden: [String] = []
    var pile: FocusCell?
    static let pileID = "__focus_pile"

    static func preferences(_ sector: FocusNeighbor.Sector) -> [FocusCell] {
        switch sector {
        case .upstream: [.tc, .tl, .tr]
        case .sameWork: [.mr, .tr, .br]
        case .people: [.bc, .bl, .br]
        case .derived: [.br, .bl, .tr]
        case .other: [.mr, .tr, .tl, .br, .bl, .bc, .tc]
        }
    }
    static let anyOrder: [FocusCell] = [.tc, .mr, .bc, .tr, .br, .bl, .tl, .ml]

    /// Origin (the work the reader came from) always sits on the left. Everything else is
    /// placed by kind of relation; with more than fits, the last free cell becomes a pile.
    static func make(_ neighbors: [FocusNeighbor], origin: String?) -> FocusLayout {
        var layout = FocusLayout()
        var free = Set(FocusCell.allCases)
        if let origin, neighbors.contains(where: { $0.id == origin }) {
            layout.cells[origin] = .ml; free.remove(.ml)
        }
        let others = neighbors.enumerated()
            .filter { $0.element.id != origin }
            .sorted { a, b in
                a.element.sector.rawValue != b.element.sector.rawValue
                    ? a.element.sector.rawValue < b.element.sector.rawValue : a.offset < b.offset
            }.map(\.element)
        let capacity = free.count
        var visible = others
        if others.count > capacity {
            visible = Array(others.prefix(capacity - 1))
            layout.hidden = others.dropFirst(capacity - 1).map(\.id)
        }
        for neighbor in visible {
            guard let cell = (preferences(neighbor.sector) + anyOrder).first(where: free.contains) else { continue }
            layout.cells[neighbor.id] = cell; free.remove(cell)
        }
        if !layout.hidden.isEmpty {
            layout.pile = ([.br, .bl, .tr, .tl] + anyOrder).first(where: free.contains)
        }
        return layout
    }
}

/// Where the cells are on screen for a given stage rectangle.
struct FocusGeometry: Equatable {
    let rect: CGRect
    var unit: CGFloat { min(1.12, max(0.78, rect.height / 440)) }
    /// Every object is drawn at the focus size and scaled down when it is a neighbor, so a tap
    /// only animates a scale and a position (no sprite is re-rendered mid-flight).
    var focusScale: CGFloat { 1 }
    var neighborScale: CGFloat { 0.78 }
    static let objectMultiplier: CGFloat = 1.5
    func objectHeight(_ kind: SeedGraph.Kind) -> CGFloat {
        PhysicalObject.baseSize(for: kind).height * Self.objectMultiplier * unit
    }
    func objectWidth(_ kind: SeedGraph.Kind) -> CGFloat {
        PhysicalObject.baseSize(for: kind).width * Self.objectMultiplier * unit
    }
    var labelHeight: CGFloat { 46 }
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.44) }
    func point(_ cell: FocusCell) -> CGPoint {
        let xs = [rect.minX + rect.width * 0.17, rect.midX, rect.minX + rect.width * 0.83]
        let neighborHalf = 64 * Self.objectMultiplier * unit * neighborScale / 2
        let ys = [rect.minY + neighborHalf + 4, center.y + 8, rect.maxY - labelHeight - neighborHalf - 2]
        return CGPoint(x: xs[cell.column], y: ys[cell.row])
    }
}

/// Lazily-built neighbor lists for the focus.
@MainActor enum FocusNeighbors {
    static func sector(_ edge: RelationEdge, focus: WorkID, other: Work) -> FocusNeighbor.Sector {
        let outward = edge.from == focus
        switch edge.predicate {
        case .composedBy, .performedBy, .directedBy, .authoredBy, .arrangedBy, .artistIdentity:
            return outward || other.isPerson ? .people : .sameWork
        case .soundtrackOf, .usedIn, .themeMusic, .endingOf, .soundtrackRelease, .inAlbum, .partOf:
            if other.isPerson { return .people }
            return outward ? .upstream : .sameWork
        case .adaptedFrom, .coverOf, .remixOf, .samplesFrom, .performanceOf, .musicVideoOf:
            if other.isPerson { return .people }
            return outward ? .upstream : .derived
        default:
            return other.isPerson ? .people : .other
        }
    }

    /// The same facts the 列表 shows for this work (`PublicCrateInventory.directEdges`), so the
    /// picture and the list always agree.
    static func dynamic(focus: String, root: String, origin: String?, originLabel: String?, library: Library) -> [FocusNeighbor] {
        let catalog = library.catalog
        let focusID = catalog.canonicalID(for: SeedLibraryBridge.workID(focus))
        let rootID = catalog.canonicalID(for: SeedLibraryBridge.workID(root))
        let originID = origin.map { catalog.canonicalID(for: SeedLibraryBridge.workID($0)) }
        let edges = PublicCrateInventory.directEdges(focusID, catalog: catalog)
        let candidates = [focusID] + edges.map { catalog.canonicalID(for: $0.other(than: focusID)) }
        var seen = Set<String>(), out: [FocusNeighbor] = []
        for edge in edges {
            let raw = catalog.canonicalID(for: edge.other(than: focusID))
            let target = PublicCrateInventory.mapMusicAlias(for: raw, among: candidates, catalog: catalog)
            guard target != focusID, catalog.works[target] != nil else { continue }
            let key: String
            if let origin, target == originID { key = origin }
            else if target == rootID { key = root }
            else { key = SeedLibraryBridge.entity(for: target, in: library).id }
            guard seen.insert(key).inserted else { continue }
            let label = DiscoveryPathPresentation.directLabel(edge, from: focusID, catalog: catalog)
            out.append(.init(id: key, label: label, sector: sector(edge, focus: focusID, other: catalog.work(target))))
        }
        // The reader may have arrived along a lead (a path the crate drew through a work that
        // has no direct fact here). The way back must still be on screen.
        if let origin, !seen.contains(origin) {
            out.insert(.init(id: origin, label: originLabel ?? "", sector: .upstream), at: 0)
        }
        return out
    }

    static func more(_ id: String, focus: String, library: Library) -> Int {
        let catalog = library.catalog
        let key = catalog.canonicalID(for: SeedLibraryBridge.workID(id))
        return max(0, PublicCrateInventory.directEdges(key, catalog: catalog).count - 1)
    }

    /// The bundled demo graph (SeedNowContent): outgoing relations plus the ones pointing here.
    static func seed(focus: String, origin: String?, originLabel: String?) -> [FocusNeighbor] {
        let graph = SeedNowContent.connectionGraph
        var seen = Set<String>(), out: [FocusNeighbor] = []
        for relation in graph.outgoing(from: focus) where relation.to != focus {
            guard SeedNowContent.entity(relation.to) != nil, seen.insert(relation.to).inserted else { continue }
            let kind = SeedNowContent.entity(relation.to)?.kind
            out.append(.init(id: relation.to, label: relation.label, sector: seedSector(relation.label, kind: kind, outward: true),
                             more: graph.outgoing(from: relation.to).count))
        }
        for relation in graph.relations where relation.to == focus && relation.from != focus {
            guard SeedNowContent.entity(relation.from) != nil, seen.insert(relation.from).inserted else { continue }
            let from = SeedLibraryBridge.workID(relation.from), to = SeedLibraryBridge.workID(focus)
            let label = Relations.seeds.first { $0.from == from && $0.to == to }?.label(from: to) ?? relation.label
            let kind = SeedNowContent.entity(relation.from)?.kind
            out.append(.init(id: relation.from, label: label, sector: seedSector(label, kind: kind, outward: false),
                             more: graph.outgoing(from: relation.from).count))
        }
        if let origin, !seen.contains(origin) {
            out.insert(.init(id: origin, label: originLabel ?? "", sector: .upstream), at: 0)
        }
        return out
    }

    static func seedSector(_ label: String, kind: SeedGraph.Kind?, outward: Bool) -> FocusNeighbor.Sector {
        if kind == .person || kind == .group { return .people }
        let has = { (words: [String]) in words.contains { label.contains($0) } }
        if has(["翻唱", "改编", "采样", "混音", "钢琴", "MV", "视频", "影像"]) { return .derived }
        if has(["原作", "出自", "来自", "原曲", "收录于"]) { return .upstream }
        if has(["片头", "片尾", "主题", "插曲", "收录歌曲", "同作", "配乐", "专辑", "作品"]) { return .sameWork }
        return outward ? .other : .sameWork
    }
}

// MARK: - The stage

/// A plain stroke from one block's edge to another's. Animatable so lines follow the objects.
struct FocusLine: Shape {
    var from: CGPoint
    var to: CGPoint
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(from.x, from.y), .init(to.x, to.y)) }
        set { from = CGPoint(x: newValue.first.first, y: newValue.first.second); to = CGPoint(x: newValue.second.first, y: newValue.second.second) }
    }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        let mid = CGPoint(x: (from.x + to.x) / 2 - (to.y - from.y) * 0.06, y: (from.y + to.y) / 2 + (to.x - from.x) * 0.06)
        path.addQuadCurve(to: to, control: mid)
        return path
    }
}

/// New objects grow out of the middle; everything else keeps its identity and only moves.
private struct Emerge: ViewModifier {
    let offset: CGSize
    let scale: CGFloat
    let opacity: Double
    func body(content: Content) -> some View {
        content.scaleEffect(scale).offset(offset).opacity(opacity)
    }
}

/// A line drawn outward from the middle: a circular mask that grows from the focus.
private struct GrowFromCenter: ViewModifier {
    let center: CGPoint
    let radius: CGFloat
    func body(content: Content) -> some View {
        content.mask {
            Circle().frame(width: radius * 2, height: radius * 2).position(center)
        }
    }
}

struct RelationFocusStage: View, Equatable {
    let focus: String
    let origin: String?
    let neighbors: [FocusNeighbor]
    let entities: [String: SeedGraph.Entity]
    let focusSubtitle: String
    let geometry: FocusGeometry
    let reduceMotion: Bool
    var onTap: (String) -> Void
    var onPile: () -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.focus == b.focus && a.origin == b.origin && a.neighbors == b.neighbors
            && a.entities == b.entities && a.focusSubtitle == b.focusSubtitle
            && a.geometry == b.geometry && a.reduceMotion == b.reduceMotion
    }

    private var layout: FocusLayout { FocusLayout.make(neighbors, origin: origin) }

    private struct NodeSpec: Identifiable {
        let id: String
        let entity: SeedGraph.Entity
        let point: CGPoint
        let scale: CGFloat
        let label: String?
        let more: Int
        let index: Int
    }

    /// The focus and its neighbors in ONE list keyed by id: a neighbor that becomes the focus keeps
    /// its identity, so it slides to the middle instead of disappearing and reappearing.
    private func nodeSpecs(_ layout: FocusLayout) -> [NodeSpec] {
        var specs: [NodeSpec] = []
        if let entity = entities[focus] {
            specs.append(.init(id: focus, entity: entity, point: geometry.center, scale: geometry.focusScale, label: nil, more: 0, index: 0))
        }
        for (index, neighbor) in neighbors.enumerated() {
            guard let cell = layout.cells[neighbor.id], let entity = entities[neighbor.id] else { continue }
            specs.append(.init(id: neighbor.id, entity: entity, point: geometry.point(cell), scale: geometry.neighborScale,
                               label: neighbor.label, more: neighbor.id == origin ? 0 : neighbor.more, index: index + 1))
        }
        return specs
    }

    var body: some View {
        let layout = self.layout
        let center = geometry.center
        let specs = nodeSpecs(layout)
        let focusKind = entities[focus]?.kind ?? .song
        ZStack(alignment: .topLeading) {
            Color.clear
            // Lines first, under every object.
            ForEach(specs.filter { $0.id != focus }) { spec in
                let ends = endpoints(from: center, focusKind: focusKind, to: spec.point, kind: spec.entity.kind)
                let isOrigin = spec.id == origin
                FocusLine(from: ends.0, to: ends.1)
                    .stroke(isOrigin ? Color(red: 232/255, green: 205/255, blue: 150/255) : Color(red: 233/255, green: 227/255, blue: 214/255).opacity(0.34),
                            style: StrokeStyle(lineWidth: isOrigin ? 2 : 1.2, lineCap: .round))
                    .shadow(color: isOrigin ? Color(red: 232/255, green: 205/255, blue: 150/255).opacity(0.45) : .clear, radius: isOrigin ? 3 : 0)
                    .allowsHitTesting(false)
                    .transition(.asymmetric(
                        insertion: .modifier(active: GrowFromCenter(center: center, radius: 1), identity: GrowFromCenter(center: center, radius: 900))
                            .animation(reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 0.34).delay(0.26)),
                        removal: .opacity.animation(.easeOut(duration: 0.16))))
                    .id("line-" + spec.id + "-" + focus)
            }
            RadialGradient(colors: [Color(red: 232/255, green: 205/255, blue: 150/255).opacity(0.26), .clear], center: .center, startRadius: 0, endRadius: 110)
                .frame(width: 220, height: 220).position(center).allowsHitTesting(false)
            ForEach(specs) { spec in
                node(spec)
            }
            if let pile = layout.pile, !layout.hidden.isEmpty {
                pileView(count: layout.hidden.count, at: geometry.point(pile))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func node(_ spec: NodeSpec) -> some View {
        let id = spec.id, entity = spec.entity, p = spec.point, scale = spec.scale, more = spec.more
        let height = geometry.objectHeight(entity.kind)
        let isFocus = id == focus
        let offsetFromCenter = CGSize(width: geometry.center.x - p.x, height: geometry.center.y - p.y)
        let appear = AnyTransition.asymmetric(
            insertion: .modifier(active: Emerge(offset: offsetFromCenter, scale: 0.35, opacity: 0), identity: Emerge(offset: .zero, scale: 1, opacity: 1))
                .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.84).delay(0.24 + Double(spec.index) * 0.035)),
            removal: .modifier(active: Emerge(offset: .zero, scale: 0.9, opacity: 0), identity: Emerge(offset: .zero, scale: 1, opacity: 1))
                .animation(.easeOut(duration: 0.16)))
        Button { onTap(id) } label: {
            ShopObject(entity: entity, height: height, asSleeve: entity.kind.isMusic, cached: true)
                .shadow(color: .black.opacity(0.55), radius: 5, x: 2, y: 4)
                .overlay(alignment: .bottomTrailing) {
                    if more > 0 && !isFocus {
                        Text(String(more)).font(.system(size: 10.5 / scale, weight: .semibold))
                            .foregroundStyle(ArtworkPalette.paperInk).frame(width: 21 / scale, height: 21 / scale)
                            .background(Color(red: 233/255, green: 227/255, blue: 214/255), in: .circle)
                            .rotationEffect(.degrees(-8)).shadow(color: .black.opacity(0.45), radius: 2, y: 2)
                            .offset(x: 6 / scale, y: 5 / scale)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .scaleEffect(scale)
        .position(p)
        .accessibilityLabel(entity.title)
        .accessibilityValue(isFocus ? "当前" : (spec.label ?? ""))
        .accessibilityIdentifier("map-node-" + id)
        .transition(appear)
        // Label below the scaled object.
        nodeLabel(entity: entity, label: spec.label, isFocus: isFocus)
            .frame(width: isFocus ? 190 : 124, height: geometry.labelHeight, alignment: .top)
            .position(x: p.x, y: p.y + height * scale / 2 + 6 + geometry.labelHeight / 2)
            .allowsHitTesting(false)
            .transition(appear)
            .id("label-" + id + (isFocus ? "-focus" : "-n"))
    }

    @ViewBuilder
    private func nodeLabel(entity: SeedGraph.Entity, label: String?, isFocus: Bool) -> some View {
        VStack(spacing: 2) {
            if isFocus {
                Text(entity.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(ArtworkPalette.tx)
                    .lineLimit(2).multilineTextAlignment(.center)
                if !focusSubtitle.isEmpty {
                    Text(focusSubtitle).font(.system(size: 11.5)).foregroundStyle(ArtworkPalette.tx3).lineLimit(1)
                }
            } else {
                if let label, !label.isEmpty {
                    Text(label).font(.system(size: 10.5, weight: .medium)).tracking(0.6)
                        .foregroundStyle(Color(red: 232/255, green: 205/255, blue: 150/255)).lineLimit(1)
                }
                Text(entity.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(ArtworkPalette.tx)
                    .lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .shadow(color: .black.opacity(0.7), radius: 3)
        .accessibilityHidden(true)
    }

    private func pileView(count: Int, at p: CGPoint) -> some View {
        Button(action: onPile) {
            VStack(spacing: 6) {
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.24 + Double(i) * 0.03, green: 0.20 + Double(i) * 0.025, blue: 0.16 + Double(i) * 0.02))
                            .frame(width: 50, height: 50)
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                            .offset(x: CGFloat(i) * 5, y: CGFloat(-i) * 4)
                            .shadow(color: .black.opacity(0.5), radius: 3, x: 1, y: 2)
                    }
                    Text("+\(count)").font(.system(size: 15, weight: .semibold)).foregroundStyle(ArtworkPalette.tx).offset(x: 5, y: -4)
                }
                Text("更多").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(ArtworkPalette.tx2)
            }.contentShape(.rect)
        }
        .buttonStyle(.plain)
        .position(p)
        .accessibilityLabel("还有 \(count) 件")
        .accessibilityIdentifier("map-pile")
        .transition(.opacity)
    }

    /// From the edge of the focus block to the edge of the neighbor block (object + label), so a
    /// line never runs through a name.
    private func endpoints(from c: CGPoint, focusKind: SeedGraph.Kind, to p: CGPoint, kind: SeedGraph.Kind) -> (CGPoint, CGPoint) {
        let fh = geometry.objectHeight(focusKind) * geometry.focusScale
        let fw = geometry.objectWidth(focusKind) * geometry.focusScale
        let nh = geometry.objectHeight(kind) * geometry.neighborScale
        let nw = max(geometry.objectWidth(kind) * geometry.neighborScale, 70)
        // Focus block includes its name below.
        let focusRect = CGRect(x: c.x - fw / 2 - 6, y: c.y - fh / 2 - 6, width: fw + 12, height: fh + 12 + 44)
        let neighborRect = CGRect(x: p.x - nw / 2 - 4, y: p.y - nh / 2 - 4, width: nw + 8, height: nh + 8 + 40)
        return (exit(focusRect, toward: CGPoint(x: neighborRect.midX, y: neighborRect.midY)),
                exit(neighborRect, toward: CGPoint(x: focusRect.midX, y: focusRect.midY)))
    }
    private func exit(_ r: CGRect, toward t: CGPoint) -> CGPoint {
        let c = CGPoint(x: r.midX, y: r.midY)
        let dx = t.x - c.x, dy = t.y - c.y
        guard abs(dx) > 0.001 || abs(dy) > 0.001 else { return c }
        let sx = abs(dx) > 0.001 ? (r.width / 2) / abs(dx) : .infinity
        let sy = abs(dy) > 0.001 ? (r.height / 2) / abs(dy) : .infinity
        let s = min(sx, sy, 1)
        return CGPoint(x: c.x + dx * s, y: c.y + dy * s)
    }
}
