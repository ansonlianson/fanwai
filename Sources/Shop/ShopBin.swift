import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Shared look of the shop pages (此刻, 收藏, 搜索, 关系图).
@MainActor enum ShopStyle {
    static let base = Color(red: 0.090, green: 0.074, blue: 0.055)
    static let ink = Color(red: 0.93, green: 0.92, blue: 0.89)
    static let secondary = Color(red: 0.71, green: 0.68, blue: 0.62)
    static let tertiary = Color(red: 0.55, green: 0.52, blue: 0.47)
    static let accent = Color(red: 0.86, green: 0.80, blue: 0.65)
    static let line = Color(red: 0.93, green: 0.92, blue: 0.89).opacity(0.12)
    static var enabled: Bool { ShopPlates.shared.isAvailable }

    /// Which photographed object stands for a kind of work.
    static func objectKind(_ kind: SeedGraph.Kind) -> String {
        switch kind {
        case .song, .album: "cd"
        case .film, .tv: "bd"
        case .game: "game"
        case .video: "video"
        case .book, .manga: "book"
        case .person, .group: "person"
        }
    }
    static func heroPart(_ kind: SeedGraph.Kind) -> String {
        switch kind {
        case .song, .album: "lp"
        case .film, .tv, .video, .game: "bd"
        case .book, .manga: "book"
        case .person, .group: "person"
        }
    }
}

/// Dark shop backdrop for list-like pages: the shop photograph far out of focus.
struct ShopPageBackdrop: View {
    var body: some View { ShopMapBackdrop() }
}

// MARK: - The bin

struct ShopBinEntry: Identifiable, Hashable {
    let id: String
    let kind: String          // cd | bd | game | video | book | person | anon | end
    var title: String? = nil  // printed on the divider label; nil = anonymous stock
    var relation: String? = nil
    var artwork: String? = nil
    var coverTitle = ""
    var placeholder = false
    var action = false
}

/// A row of bin compartments laid side by side in a native horizontal scroll view.
/// The strip starts at plate row `top` and ends at `bottom`; its height follows the width.
struct ShopBinStrip<Hit: View>: View {
    let entries: [ShopBinEntry]
    let width: CGFloat
    var top: CGFloat = 1580
    var bottom: CGFloat = ShopPlates.plateHeight
    var leadIn: CGFloat = 36
    /// <1 draws the bin slightly smaller than the scene so the next compartment peeks in.
    var scale: CGFloat = 1
    var tail = true
    /// The plain compartments around the works: stocked, or bare ("empty") when nothing was found.
    var stock = "anon"
    /// What stood in compartments 1, 2, … a moment ago; it sinks out behind the front board once
    /// `departed` turns true (翻到箱底, anson 11-18 17:30).
    var departing: [ShopBinEntry] = []
    var departed = false
    var onPullUp: (() -> Void)? = nil
    /// A work opened from the bin zooms out of its own cover, and its page shrinks back into it.
    var transitionNamespace: Namespace.ID? = nil
    @ViewBuilder var hit: (ShopBinEntry, CGRect) -> Hit

    var body: some View {
        let _ = PerfAction.body("ShopBinStrip")
        let plates = ShopPlates.shared
        let k = width / ShopPlates.plateWidth * scale
        let leadW = plates.tile(stock)?.width ?? 385
        let terminal = entries.filter { $0.action }
        var sequence = [ShopBinEntry(id: "__lead", kind: stock)] + entries.filter { !$0.action }
            + (tail && terminal.isEmpty ? [ShopBinEntry(id: "__tail", kind: stock)] : [])
        // Keep actions beside the actual works; padding stock must not push a small bin's
        // next action out of view.
        sequence += terminal
        // A page with little or nothing found still gets a bin as wide as the screen: more plain
        // stock is slotted in so the end board never stops halfway across.
        var filled = leadIn - leadW + sequence.reduce(0) { $0 + (plates.tile($1.kind)?.width ?? 0) }
        var fill = 0
        while filled * k < width, fill < 8 {
            fill += 1
            sequence.append(ShopBinEntry(id: "__fill\(fill)", kind: stock))
            filled += plates.tile(stock)?.width ?? 385
        }
        sequence.append(ShopBinEntry(id: "__end", kind: "end"))
        var origins: [CGFloat] = []
        var x = leadIn - leadW
        for e in sequence { origins.append(x); x += plates.tile(e.kind)?.width ?? 0 }
        let contentWidth = max(width, x * k + 10)
        let height = (bottom - top) * k
        return ScrollView(.horizontal) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(sequence.enumerated()), id: \.offset) { i, e in
                    ShopBinTile(entry: e, k: k, leaving: i >= 1 && i <= departing.count ? departing[i - 1] : nil,
                                gone: departed, delay: Double(max(0, i - 1)) * 0.11)
                        .offset(x: origins[i] * k, y: -top * k)
                }
                if let transitionNamespace {
                    // Zoom anchors over each cover. They must be rendered (a clear view gives the
                    // zoom nothing to attach to, and it then falls back to the middle of the screen)
                    // and placed by layout, not by offset.
                    ForEach(Array(sequence.enumerated()), id: \.offset) { i, e in
                        if e.title != nil, !e.placeholder, let q = plates.tile(e.kind)?.item?.quadPoints, q.count == 4 {
                            let xs = q.map(\.x), ys = q.map(\.y)
                            Rectangle().fill(Color.black.opacity(0.002))
                                .frame(width: (xs.max()! - xs.min()!) * k, height: (ys.max()! - ys.min()!) * k)
                                .matchedTransitionSource(id: e.id, in: transitionNamespace) { $0.clipShape(.rect(cornerRadius: 3)) }
                                .allowsHitTesting(false).accessibilityHidden(true)
                                .padding(.leading, (origins[i] + xs.min()!) * k).padding(.top, (ys.min()! - top) * k)
                        }
                    }
                }
                ForEach(Array(sequence.enumerated()), id: \.offset) { i, e in
                    if e.title != nil, !e.placeholder || e.action, let b = plates.tile(e.kind)?.item?.bounds {
                        hit(e, CGRect(x: (origins[i] + b.minX) * k, y: (b.minY - top) * k, width: b.width * k, height: b.height * k))
                    }
                }
            }
            .frame(width: contentWidth, height: height, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .frame(width: width, height: height)
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard let onPullUp, v.translation.height < -70, abs(v.translation.width) < 40 else { return }
            onPullUp()
        })
    }
}

/// One compartment: stock behind, the featured work with its divider label, front board.
struct ShopBinTile: View {
    let entry: ShopBinEntry
    let k: CGFloat
    /// What stood here a moment ago (a blank sleeve, plain stock): it sinks behind the front board.
    var leaving: ShopBinEntry? = nil
    var gone = false
    var delay = 0.0
    /// Bottom of the front board, in plate pixels: a sinking sleeve is never drawn below it.
    static let frontBottom: CGFloat = 2196
    var body: some View {
        let _ = PerfAction.body("ShopBinTile")
        let plates = ShopPlates.shared
        let folder = "tiles/" + entry.kind
        if let tile = plates.tile(entry.kind) {
            ZStack(alignment: .topLeading) {
                if let bg = tile.bg { ShopLayerImage(image: plates.image(folder, bg.file), frame: bg.frame.rect, k: k) }
                if let leaving, let old = plates.tile(leaving.kind) { departing(leaving, old) }
                if let item = tile.item { Self.item(entry, item, folder: folder, k: k) }
                if let front = tile.front { ShopLayerImage(image: plates.image(folder, front.file), frame: front.frame.rect, k: k) }
            }
            .frame(width: tile.width * k, height: ShopPlates.plateHeight * k, alignment: .topLeading)
            .transition(.opacity)
        }
    }
    private func departing(_ e: ShopBinEntry, _ old: ShopTile) -> some View {
        let plates = ShopPlates.shared
        let folder = "tiles/" + e.kind
        return ZStack(alignment: .topLeading) {
            if let bg = old.bg {
                ShopLayerImage(image: plates.image(folder, bg.file), frame: bg.frame.rect, k: k)
                    .opacity(gone ? 0 : 1)
                    .animation(.easeOut(duration: 0.4).delay(delay + 0.06), value: gone)
            }
            if let item = old.item {
                Self.item(e, item, folder: folder, k: k)
                    .offset(y: gone ? 310 * k : 0)
                    .opacity(gone ? 0 : 1)
                    .animation(.easeIn(duration: 0.38).delay(delay), value: gone)
            }
        }
        .frame(width: old.width * k, height: Self.frontBottom * k, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(false)
    }
    /// The featured object: its cover (or the clerk's card), the shell, and the divider label.
    static func item(_ entry: ShopBinEntry, _ item: ShopTile.Item, folder: String, k: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ShopOnQuad(quad: item.quadPoints.map { CGPoint(x: $0.x * k, y: $0.y * k) }) { size in
                if entry.action {
                    ZStack {
                        Color(red: 0.337, green: 0.220, blue: 0.118)
                        Image(uiImage: PrintedTexture.fibres).resizable(resizingMode: .tile).opacity(0.22)
                    }
                } else {
                    ShopCover(artwork: entry.artwork, title: entry.coverTitle, placeholder: entry.placeholder || entry.title == nil,
                              workID: entry.title == nil ? nil : WorkID(rawValue: entry.id), tile: entry.kind)
                }
            }
            ShopLayerImage(image: ShopPlates.shared.image(folder, item.file), frame: item.frame.rect, k: k)
            if let title = entry.title {
                ShopOnQuad(quad: item.tabPoints.map { CGPoint(x: $0.x * k, y: $0.y * k) }) { size in
                    ShopTabText(title: title, relation: entry.relation, size: size)
                }
            }
        }
    }
}

// MARK: - The same photographed objects, cut out for lists, the map and search

struct ShopSprite: View {
    let kind: String          // cd | bd | game | video | book | person | lp
    let artwork: String?
    let title: String
    let height: CGFloat
    var workID: WorkID? = nil
    /// Pre-composite cover + perspective transform + case shell into a single flat UIImage
    /// (used by RelationMap nodes to eliminate per-node GeometryReader and projectionEffect work).
    var cached: Bool = false
    /// What the stand-in cover prints when there is no picture (0.5.51 covers v4); derived from the work if nil.
    var face: PrintedFace? = nil

    struct Source: Sendable { let folder: String; let file: String; let frame: CGRect; let quad: [CGPoint]; let crop: CGRect }
    static func source(_ kind: String) -> Source? {
        let plates = ShopPlates.shared
        if kind == "lp", let m = plates.main("lp"), let s = m.slots["hero"], let q = s.quadPoints, let o = s.over, let f = s.frame {
            return Source(folder: "lp", file: o, frame: f.rect, quad: q, crop: bbox(q).inset(left: 10, top: 12, right: 10, bottom: 6))
        }
        guard let tile = plates.tile(kind), let item = tile.item else { return nil }
        let q = item.quadPoints
        // the case or print only, not the divider card behind it
        let crop: CGRect
        switch kind {
        case "cd": crop = bbox(q).inset(left: 46, top: 10, right: 10, bottom: 8)
        case "bd": crop = bbox(q).inset(left: 8, top: 48, right: 8, bottom: 9)
        case "game": crop = bbox(q).inset(left: 11, top: 19, right: 8, bottom: 9)
        case "video": crop = bbox(q).inset(left: 13, top: 64, right: 14, bottom: 159)
        case "book": crop = bbox(q).inset(left: 7, top: 4, right: 6, bottom: 6)
        default: crop = bbox(q).inset(left: 12, top: 16, right: 12, bottom: 30)
        }
        return Source(folder: "tiles/" + kind, file: item.file, frame: item.frame.rect, quad: q, crop: crop)
    }
    private static func bbox(_ q: [CGPoint]) -> CGRect {
        let xs = q.map(\.x), ys = q.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
    static func aspect(_ kind: String) -> CGFloat {
        guard let s = source(kind) else { return 1 }
        return s.crop.width / s.crop.height
    }

    var body: some View {
        if let s = Self.source(kind) {
            // A series without a picture becomes a box set, which only the composited sprite can draw.
            if cached || face?.kind == .tv {
                CachedShopSprite(kind: kind, artwork: artwork, title: title, height: height, workID: workID, face: face, source: s)
            } else {
                liveBody(s, onImageReady: nil, onPrintedReady: nil)
            }
        }
    }

    fileprivate func liveBody(_ s: Source, onImageReady: ((String, UIImage) -> Void)?, onPrintedReady: (() -> Void)?) -> some View {
        let k = height / s.crop.height
        let o = s.crop.origin
        return ZStack(alignment: .topLeading) {
            ShopOnQuad(quad: s.quad.map { CGPoint(x: ($0.x - o.x) * k, y: ($0.y - o.y) * k) }) { _ in
                ShopCover(artwork: artwork, title: title, workID: workID, face: face,
                          onImageReady: onImageReady, onPrintedReady: onPrintedReady)
            }
            ShopLayerImage(image: ShopPlates.shared.image(s.folder, s.file), frame: s.frame, k: k, origin: o)
        }
        .frame(width: s.crop.width * k, height: height, alignment: .topLeading)
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct CachedShopSprite: View {
    let kind: String
    let artwork: String?
    let title: String
    let height: CGFloat
    let workID: WorkID?
    let face: PrintedFace?
    let source: ShopSprite.Source
    @Environment(Library.self) private var library
    @State private var store = WorkArtworkStore.shared
    @State private var composited: UIImage?
    @State private var compositedKey: String?

    private var work: Work? {
        workID.flatMap { library.catalog.works[library.catalog.canonicalID(for: $0)] }
    }

    var body: some View {
        let _ = PerfAction.body("CachedShopSprite")
        let bucket = ShopSpriteCache.pixelBucket(for: height)
        let chosen = ShopCover.resolveArtwork(artwork: artwork, work: work, catalog: library.catalog, store: store)
        let width = source.crop.width * (height / source.crop.height)
        let printed = face ?? work.map { PrintedFace.of($0, title: title) } ?? PrintedFace(tile: kind, title: title)
        let expectedKey = chosen.map { "img|\($0)|\(bucket)" } ?? "printed|\(printed.key)|\(bucket)"
        // The body only reads finished sprites. Compositing (Core Image perspective warp + shell)
        // runs off the main thread; until it lands the live layers show the same picture
        // (0.5.45: a tap that opened 3–6 new nodes used to composite them all inside one frame).
        let ready: UIImage? = {
            if let chosen, let hit = ShopSpriteCache.shared.cached(kind: kind, coverKey: chosen, targetPixels: bucket) { return hit }
            if chosen == nil, let hit = ShopSpriteCache.shared.cachedPrinted(kind: kind, face: printed, targetPixels: bucket) { return hit }
            return compositedKey == expectedKey ? composited : nil
        }()
        if let ready {
            Image(uiImage: ready)
                .resizable()
                .interpolation(.high)
                .frame(width: width, height: height)
                .accessibilityHidden(true)
        } else {
            ShopSprite(kind: kind, artwork: artwork, title: title, height: height, workID: workID, cached: false, face: printed)
                .liveBody(source, onImageReady: { key, image in
                    let wanted = "img|\(key)|\(bucket)"
                    Task { @MainActor in
                        guard let rendered = await ShopSpriteCache.shared.render(kind: kind, coverKey: key, cover: image, targetPixels: bucket) else { return }
                        composited = rendered; compositedKey = wanted
                    }
                }, onPrintedReady: {
                    guard chosen == nil else { return }
                    let wanted = "printed|\(printed.key)|\(bucket)"
                    Task { @MainActor in
                        guard let rendered = await ShopSpriteCache.shared.renderPrinted(kind: kind, face: printed, targetPixels: bucket) else { return }
                        // A box set replaces the Blu-ray outright; let it settle in rather than snap.
                        withAnimation(printed.kind == .tv ? .easeOut(duration: 0.25) : nil) { composited = rendered; compositedKey = wanted }
                    }
                })
                .task(id: expectedKey) {
                    // Cover already decoded in memory: composite in the background straight away.
                    guard let chosen, let memory = ShopSpriteCache.memoryCover(for: chosen) else { return }
                    guard let rendered = await ShopSpriteCache.shared.render(kind: kind, coverKey: chosen, cover: memory, targetPixels: bucket) else { return }
                    composited = rendered; compositedKey = expectedKey
                }
        }
    }
}

/// Pre-composited flat sprite cache for RelationMap nodes.
/// Combines perspective-warped cover art (or printed card) with the photographed case/sleeve overlay
/// into a single decoded UIImage sized for sharp rendering up to 2.2x map zoom.
@MainActor final class ShopSpriteCache {
    static let shared = ShopSpriteCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 128
        c.totalCostLimit = 28 * 1024 * 1024
        return c
    }()
    private var inflight: [String: Task<UIImage?, Never>] = [:]

    static func pixelBucket(for height: CGFloat) -> Int {
        height > 105 ? 360 : 280
    }

    static func memoryCover(for source: String) -> UIImage? {
        if let url = ArtworkLocation.remoteURL(URL(string: source)) {
            return ArtworkImageCache.shared.image(url)
        }
        return ObservedArtwork.image(source)
    }

    func clear() { cache.removeAllObjects() }

    func cached(kind: String, coverKey: String, targetPixels: Int) -> UIImage? {
        cache.object(forKey: "\(kind)|img|\(coverKey)|\(targetPixels)" as NSString)
    }
    func cachedPrinted(kind: String, face: PrintedFace, targetPixels: Int) -> UIImage? {
        cache.object(forKey: "\(kind)|printed|\(face.key)|\(targetPixels)" as NSString)
    }

    /// Composites off the main actor; concurrent requests for one key share a single job.
    func render(kind: String, coverKey: String, cover: UIImage, targetPixels: Int) async -> UIImage? {
        let key = "\(kind)|img|\(coverKey)|\(targetPixels)"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let running = inflight[key] { return await running.value }
        guard let source = ShopSprite.source(kind), source.quad.count == 4 else { return nil }
        let shell = ShopPlates.shared.requiredImage(source.folder, source.file)
        let job = Task.detached(priority: .userInitiated) {
            SpriteCompositor.composite(source: source, cover: cover, shell: shell, targetPixels: targetPixels)
        }
        inflight[key] = job
        let result = await job.value
        inflight[key] = nil
        if let result { cache.setObject(result, forKey: key as NSString, cost: Int(result.size.width * result.size.height) * 4) }
        return result
    }

    func renderPrinted(kind: String, face: PrintedFace, targetPixels: Int) async -> UIImage? {
        let key = "\(kind)|printed|\(face.key)|\(targetPixels)"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let running = inflight[key] { return await running.value }
        guard let source = ShopSprite.source(kind), source.quad.count == 4 else { return nil }
        let scale = CGFloat(targetPixels) / max(1, source.crop.height)
        // 0.5.51: a series has no picture → its own box set, in the Blu-ray's frame so nothing moves.
        if face.kind == .tv, kind == "bd" {
            // Painted off the main thread, like the faces below (0.5.70).
            let boxSize = CGSize(width: round(source.crop.width * scale), height: round(source.crop.height * scale))
            let job = Task.detached(priority: .userInitiated) { PrintedCoverArt.boxSet(face, size: boxSize) as UIImage? }
            inflight[key] = job
            let box = await job.value
            inflight[key] = nil
            if let box { cache.setObject(box, forKey: key as NSString, cost: Int(box.size.width * box.size.height) * 4) }
            return box
        }
        let quadSize = ShopHomography.size(source.quad)
        let cardSize = CGSize(width: max(24, round(quadSize.width * scale)), height: max(24, round(quadSize.height * scale)))
        let shell = ShopPlates.shared.requiredImage(source.folder, source.file)
        let job = Task.detached(priority: .userInitiated) {
            SpriteCompositor.composite(source: source, cover: PrintedCoverArt.face(face, size: cardSize), shell: shell, targetPixels: targetPixels)
        }
        inflight[key] = job
        let result = await job.value
        inflight[key] = nil
        if let result { cache.setObject(result, forKey: key as NSString, cost: Int(result.size.width * result.size.height) * 4) }
        return result
    }
}

/// Off-main sprite compositing. Core Image contexts are thread-safe; one is shared.
enum SpriteCompositor {
    nonisolated(unsafe) private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    nonisolated static func composite(source: ShopSprite.Source, cover: UIImage, shell: UIImage, targetPixels: Int) -> UIImage? {
        guard source.quad.count == 4 else { return nil }
        let scale = CGFloat(targetPixels) / max(1, source.crop.height)
        let outW = max(1, round(source.crop.width * scale))
        let outH = max(1, round(source.crop.height * scale))
        let outSize = CGSize(width: outW, height: outH)
        let quad = source.quad.map { CGPoint(x: ($0.x - source.crop.minX) * scale, y: ($0.y - source.crop.minY) * scale) }
        let quadSize = ShopHomography.size(quad)
        guard quadSize.width >= 1, quadSize.height >= 1 else { return nil }

        // Normalize cover orientation and aspect-fill crop to quad aspect ratio.
        let srcW = max(2, min(512, round(quadSize.width)))
        let srcH = max(2, min(512, round(quadSize.height)))
        let srcSize = CGSize(width: srcW, height: srcH)
        let aspectFormat = UIGraphicsImageRendererFormat()
        aspectFormat.scale = 1
        aspectFormat.opaque = false
        let fitted = UIGraphicsImageRenderer(size: srcSize, format: aspectFormat).image { _ in
            let iw = max(1, cover.size.width), ih = max(1, cover.size.height)
            let fill = max(srcW / iw, srcH / ih)
            let dw = iw * fill, dh = ih * fill
            cover.draw(in: CGRect(x: (srcW - dw) / 2, y: (srcH - dh) / 2, width: dw, height: dh))
        }
        guard let fittedCG = fitted.cgImage else { return nil }

        let filter = CIFilter.perspectiveTransform()
        filter.inputImage = CIImage(cgImage: fittedCG)
        // Core Image uses bottom-left origin (y up); quad is [TL, TR, BR, BL] in UIKit top-left (y down).
        filter.topLeft = CGPoint(x: quad[0].x, y: outH - quad[0].y)
        filter.topRight = CGPoint(x: quad[1].x, y: outH - quad[1].y)
        filter.bottomRight = CGPoint(x: quad[2].x, y: outH - quad[2].y)
        filter.bottomLeft = CGPoint(x: quad[3].x, y: outH - quad[3].y)
        guard let output = filter.outputImage,
              let warpedCG = ciContext.createCGImage(output, from: CGRect(origin: .zero, size: outSize)) else {
            return nil
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: outSize, format: format).image { ctx in
            ctx.cgContext.interpolationQuality = .high
            UIImage(cgImage: warpedCG).draw(in: CGRect(origin: .zero, size: outSize))
            let shellRect = CGRect(
                x: (source.frame.minX - source.crop.minX) * scale,
                y: (source.frame.minY - source.crop.minY) * scale,
                width: source.frame.width * scale,
                height: source.frame.height * scale
            )
            shell.draw(in: shellRect)
        }
        return rendered.preparingForDisplay() ?? rendered
    }
}

private extension CGRect {
    func inset(left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat) -> CGRect {
        CGRect(x: minX - left, y: minY - top, width: width + left + right, height: height + top + bottom)
    }
}

// MARK: - A note that pops up beside a work (P36/P38 rule), shared by the bin pages

struct ShopNoteAction: Identifiable {
    let title: String
    let symbol: String?
    var role: ButtonRole? = nil
    let action: () -> Void
    var id: String { title }
    /// The drawn 线索 mark instead of a system symbol.
    static let trailMark = "asset:TrailMark"
}

struct ShopNoteHit: View {
    let id: String
    let title: String
    let caption: String
    let note: String
    let rect: CGRect
    let namespace: Namespace.ID?
    @Binding var annotating: String?
    /// Built only when this note opens: deciding a tile's actions can look up playable versions,
    /// which is too much to do for every tile on every redraw (0.5.45 crash 11-30 18:10).
    let actions: () -> [ShopNoteAction]
    /// A work near the top of the screen gets its note below it; above, the note would sit under
    /// the title bar, out of sight (anson 11-20, 收藏 after scrolling).
    @State private var nearTop = false
    var body: some View {
        let showing = Binding(get: { annotating == id }, set: { if !$0 && annotating == id { annotating = nil } })
        Button { annotating = id } label: { Color.clear.contentShape(.rect) }
            .buttonStyle(.plain)
            .frame(width: rect.width, height: rect.height)
            .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY < 340 } action: { nearTop = $0 }
            .modifier(OptionalTransitionSource(id: id, namespace: namespace))
            .accessibilityLabel(title + (caption.isEmpty ? "" : "，" + caption))
            .accessibilityIdentifier("shop-work-" + id)
            .popover(isPresented: showing, attachmentAnchor: .rect(.bounds), arrowEdge: nearTop ? .top : .bottom) {
                // The same paper slip the record wall uses (AUDIT-1210 ⑦, anson 12-10 「按建议」): the system's dark
                // bubble is gone, and so is the model's sentence about the work — the crate's tag already says why.
                ShopNoteSlip(title: title, caption: caption, actions: actions()) { action in
                    annotating = nil
                    if let action { Task { @MainActor in try? await Task.sleep(for: .milliseconds(220)); action() } }
                }
                    .presentationBackground { CluePaperSurface() }
                    .presentationCompactAdaptation(.popover)
                    .preferredColorScheme(.light)
            }
            .padding(.leading, rect.minX).padding(.top, rect.minY)
    }
}

private struct OptionalTransitionSource: ViewModifier {
    let id: String
    let namespace: Namespace.ID?
    func body(content: Content) -> some View {
        if let namespace { content.matchedTransitionSource(id: id, in: namespace) } else { content }
    }
}

/// A work as its photographed object; falls back to the drawn object when the shop layers are absent.
struct ShopObject: View {
    let entity: SeedGraph.Entity
    let height: CGFloat
    /// Music as its LP sleeve (the page's own work) instead of a CD case.
    var asSleeve = false
    var palette: ArtworkPalette = .fallback
    var cached = false
    var body: some View {
        if ShopStyle.enabled {
            ShopSprite(kind: asSleeve && entity.kind.isMusic ? "lp" : ShopStyle.objectKind(entity.kind),
                       artwork: VerifiedArtworkAssets.designAsset(for: entity.id) ?? entity.artworkAsset,
                       title: entity.title, height: height, workID: SeedLibraryBridge.workID(entity.id), cached: cached,
                       face: PrintedFace(seed: entity.kind, title: entity.title, creator: entity.subtitle))
        } else {
            PhysicalObject(entity: entity, scale: height / PhysicalObject.baseSize(for: entity.kind).height, palette: palette, showsDisc: false)
        }
    }
}

/// The crate card's slip: the record wall's paper, its title and tag, and the actions in columns (0.5.70 (97)).
struct ShopNoteSlip: View {
    let title: String
    let caption: String
    let actions: [ShopNoteAction]
    /// Closes the slip; with an action, runs it once the slip has gone.
    let finish: (( () -> Void)?) -> Void
    var body: some View {
        let red = Color(red: 154/255, green: 59/255, blue: 44/255)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(title).font(.custom(DesignFonts.editorialName, fixedSize: 19)).foregroundStyle(CluePaper.ink)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button { finish(nil) } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(CluePaper.ink2)
                }.buttonStyle(.plain).frame(width: 25, height: 25).accessibilityLabel("关闭注释")
            }
            if !caption.isEmpty {
                Text(caption).font(.system(size: 12.5)).foregroundStyle(CluePaper.ink2).lineLimit(1).padding(.top, 4)
            }
            CluePaper.rule.frame(height: 0.5).padding(.top, 12)
            // One row up to five (the wall's slip), two rows of three for six.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: actions.count > 5 ? 3 : max(1, actions.count)), spacing: 4) {
                ForEach(actions) { a in
                    Button(role: a.role) { finish(a.action) } label: {
                        VStack(spacing: 5) {
                            if let symbol = a.symbol {
                                WallSlipIcon(symbol: symbol == ShopNoteAction.trailMark ? "trail" : symbol)
                                    .foregroundStyle(a.role == .destructive ? red : CluePaper.accent)
                            }
                            Text(a.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                                .frame(height: 14).foregroundStyle(a.role == .destructive ? red : CluePaper.ink)
                        }.frame(maxWidth: .infinity, minHeight: 50).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("shop-note-" + a.title)
                }
            }.padding(.top, 6)
        }.padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 8).frame(width: 300)
    }
}
