import SwiftUI

/// The compositor owns the entire wall, so multiply and screen see the actual pixels underneath.
struct ShopWorldScene: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.e == rhs.e && lhs.wall == rhs.wall && lhs.shelf == rhs.shelf && lhs.level == rhs.level
            && lhs.playing == rhs.playing && lhs.onlyTrails == rhs.onlyTrails && lhs.total == rhs.total
            && lhs.stand == rhs.stand && lhs.arriving == rhs.arriving && lhs.recent == rhs.recent && lhs.saved == rhs.saved
            && lhs.spotlight == rhs.spotlight && lhs.filter == rhs.filter
    }

    struct Record: Identifiable, Equatable {
        let id: String
        let entity: SeedGraph.Entity?
        var hasTrail = false
        /// Sleeves of the same album hung behind this record (REQ-1208): 0, 1 or 2.
        var behind = 0
        let reviewCover: String?
        init(_ entity: SeedGraph.Entity) { id = entity.id; self.entity = entity; reviewCover = nil }
        init(review key: String, index: Int, hasTrail: Bool = false) { self.hasTrail = hasTrail; id = "\(index):\(key)"; entity = nil; reviewCover = key }
    }
    var stand: Record?
    var arriving: Record?
    var level: CGFloat = 0
    var recent: [Record]
    var saved: [Record]
    var total: Int
    var onlyTrails: Bool
    var playing: Bool
    var e: CGFloat
    var wall: CGFloat
    var shelf: CGFloat
    /// The stand's lamp regardless of playback: a work page shows its object lit (0.5.70 (98)).
    var spotlight: Bool? = nil
    /// The 线索 filter on the wall; an empty wall has nothing to filter, so it has no button (0.5.70 (98)).
    var filter = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tuck: CGFloat = 0
    @State private var lamp: Double = 1

    var body: some View {
        let _ = PerfAction.body("ShopWorldScene")
        GeometryReader { geo in
            let unit = geo.size.width / 402
            let height = max((unit > 0 ? geo.size.height / unit : 0), (saved.indices.last.map { ShopWorld.pieceOrigin($0).y + ShopWorld.pieceHeight } ?? 0) + 200)
            // 0.5.70: the wall is drawn from layers that each depend on their own inputs. As one body, moving the shelf
            // under a finger or changing what stands on the stand (every level of 线索) rebuilt all of it — the plates,
            // every framed record and its light — on each frame.
            ZStack(alignment: .topLeading) {
                WorldWallLayer(height: height, e: e, lamp: lamp)
                WorldFramesLayer(saved: saved, e: e)
                if let stand {
                    object(stand, entering:false)
                }
                if let arriving {
                    object(arriving, entering:true)
                }
                WorldStripLayer(recent: recent, shelf: shelf, e: e)
                WorldCollectionLight(saved: saved, height: height)
                WorldShelfLight(recent: recent, shelf: shelf)
                WorldHardwareLayer(count: saved.count)
                WorldEndPlate(count: recent.count, shelf: shelf, total: total)
                WorldFrontLayer(height: height, e: e, onlyTrails: onlyTrails, filter: filter)
            }
            .frame(width:402,height:height,alignment:.topLeading)
            .geometryGroup()
            .modifier(WorldPresentation(e:e, wall:wall, unit:unit, viewport:geo.size, reduced:reduceMotion))
            .animation(reduceMotion ? ShopMotion.reduceMotion : ShopMotion.camera, value: e)
            .frame(width:geo.size.width,height:geo.size.height,alignment:.topLeading).clipped()
        }
        .onChange(of: playing, initial: true) { old, new in
            let animated = old != new && !reduceMotion
            withAnimation(animated ? Animation.easeOut(duration: new ? 0.35 : 0.6).delay(new ? 0 : 0.1) : nil) {
                lamp = (spotlight ?? new) ? 1 : 0.3
            }
            withAnimation(animated ? Animation.spring(response: new ? 0.75 : 0.55, dampingFraction: new ? 0.85 : 0.92).delay(new ? 0.35 : 0) : nil) {
                tuck = new ? 0 : -74 / ShopWorld.zoom
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func art(_ path: String) -> Image { WorldArt.art(path) }
    private func plate(_ path: String, _ rect: CGRect) -> some View { WorldArt.plate(path, rect) }
    private func face(_ record: Record) -> some View { WorldArt.face(record) }
    private func cover(_ record: Record, rect: CGRect) -> some View { WorldArt.cover(record, rect: rect) }

    @ViewBuilder private func object(_ record:Record, entering:Bool) -> some View {
        let state = ShopLayerState(e:e,c:0,p2:level)
        if let entity = record.entity, !entity.kind.isMusic {
            // The crate's own photographed object (0.5.70 (99), anson 12-10 「应该要用此刻页唱片箱里一样的那些标准和资产」「这个
            // 作品没有正确放在架子上，飘起来了」): a game in its game case, a film in its Blu-ray, a book as a book, standing on
            // the ledge behind the lip with its shadow on the wall — not a drawn case pasted onto the wood.
            let rect = Self.standObjectRect(entity)
            let dx = entering ? 0 : state.oldObjectX, dy = entering ? state.newObjectY : 0
            let alpha = entering ? state.newObjectOpacity : state.oldObjectOpacity
            StandObject(entity: entity, size: rect.size)
                // The lamp is above and a little to the left: a soft shadow falls down and right onto the wall.
                .shadow(color: .black.opacity(0.55), radius: 3.2, x: 1.6, y: 3)
                .offset(x: rect.minX + dx, y: rect.minY + dy)
                .opacity(alpha)
        } else {
            standLayers(record, entering:entering)
        }
    }
    /// Where a work that is not music stands on the stand, in the wall's points: centred where the record's sleeve
    /// stands, its foot on the ledge (y = 202, behind the lip), in the shape of the crate's object for its kind.
    static func standObjectRect(_ entity: SeedGraph.Entity) -> CGRect {
        let kind = ShopStyle.objectKind(entity.kind)
        let h: CGFloat = kind == "book" ? 60 : kind == "person" || kind == "video" ? 50 : 56
        let w = h * max(0.2, ShopSprite.aspect(kind))
        let cx = ShopWorld.standOrigin.x + ShopWorld.sleeve / 2
        return CGRect(x: cx - w / 2, y: 202 - h, width: w, height: h)
    }
    /// The record on the stand: its sleeve and, when it plays, its disc out to the right — in the wall's points.
    static let standSleeveRect = CGRect(origin: ShopWorld.standOrigin, size: CGSize(width: ShopWorld.sleeve, height: ShopWorld.sleeveHeight))
    static let standDiscRect = CGRect(x: 71.50, y: 121.05, width: 82.40, height: 82.26)
    @ViewBuilder private func standLayers(_ record: Record, entering:Bool) -> some View {
        let state = ShopLayerState(e:e,c:0,p2:level)
        let alpha = entering ? state.newObjectOpacity : state.oldObjectOpacity
        let x = entering ? 0 : state.oldObjectX, y = entering ? state.newObjectY : 0
        let kit = ShopWorld.standKit.offsetBy(dx:x,dy:y)
        plate("kit/stand-shadow.png",kit).opacity(alpha)
        let disc = Self.standDiscRect.offsetBy(dx: x + tuck, dy: y)
        plate("kit/disc-shadow.png", disc.insetBy(dx: -5.54, dy: -5.54).offsetBy(dx: 1.25, dy: 2.08)).opacity(alpha)
        plate(playing ? "kit/disc-playing.png" : "kit/disc-paused.png", disc).opacity(alpha)
        face(record).frame(width: 27.5, height: 27.5).clipped().overlay(Color.black.opacity(0.2))
            .clipShape(Circle()).offset(x: 112.8 + tuck + x - 13.75, y: 162.5 + y - 13.75).opacity(alpha)
        // The spindle hole through the label (0.5.70 (99): the record was a flat disc with a picture on it).
        Circle().fill(Color(white: 0.04)).frame(width: 1.3, height: 1.3)
            .offset(x: 112.8 + tuck + x - 0.65, y: 162.5 + y - 0.65).opacity(alpha)
        cover(record,rect:CGRect(origin:ShopWorld.standOrigin,size:CGSize(width:ShopWorld.sleeve,height:ShopWorld.sleeveHeight)).offsetBy(dx:x,dy:y)).opacity(alpha)
        plate("kit/stand-shade.png",kit).opacity(alpha * lamp).blendMode(.multiply)
        plate("kit/stand-shade-off.png",kit).opacity(alpha * (1 - lamp)).blendMode(.multiply)
        plate("kit/stand-sheen.png",kit).opacity(ShopWorld.standSheenOpacity*alpha*lamp).blendMode(.screen)
    }
    fileprivate static let brassInk = Color(red: 58/255, green: 42/255, blue: 20/255)
}

/// What every layer of the wall draws with.
@MainActor private enum WorldArt {
    typealias Record = ShopWorldScene.Record
    static func art(_ path: String) -> Image { Image(uiImage: ShopPlates.shared.worldImage(path)).resizable() }
    static func plate(_ path: String, _ rect: CGRect) -> some View { art(path).placed(rect) }
    static func face(_ record: Record) -> some View { WorldRecordFace(record: record).equatable() }
    static func cover(_ record: Record, rect: CGRect) -> some View { face(record).placed(rect) }
    static func pieceShadow(for rect: CGRect) -> CGRect {
        ShopWorld.pieceKit.applying(.init(scaleX: rect.width / ShopWorld.piece, y: rect.height / ShopWorld.pieceHeight))
            .offsetBy(dx: rect.minX, dy: rect.minY)
    }
    static func backSleeve(_ record: Record, rect: CGRect, layer: Int, step: CGSize, clipLeft: CGFloat? = nil) -> some View {
        let kit = pieceShadow(for: rect)
        let pivot = UnitPoint(x: (rect.midX - kit.minX) / kit.width, y: (rect.maxY - kit.minY) / kit.height)
        let amount = CGFloat(layer + 1)
        let shade = ShopWorld.stackBrightness[layer]
        // Multiplying by the combined factors keeps both gradient stops within sRGB, even at the lit edge.
        let light = LinearGradient(colors: [Color(white: shade * 1.08), Color(white: shade * 0.90)],
                                   startPoint: .top, endPoint: .bottom)
        return ZStack(alignment: .topLeading) {
            art("kit/piece-shadow.png").frame(width: kit.width, height: kit.height)
                .scaleEffect(1.04).blur(radius: 3).opacity(0.55)
                .rotationEffect(.degrees(ShopWorld.stackTilt[layer]), anchor: pivot)
                .offset(y: 2)
            face(record).frame(width: rect.width, height: rect.height)
                .blur(radius: ShopWorld.stackBlur[layer], opaque: true).clipped()
                .overlay { light.blendMode(.multiply) }.compositingGroup()
                .rotationEffect(.degrees(ShopWorld.stackTilt[layer]), anchor: .bottom)
                .offset(x: rect.minX - kit.minX, y: rect.minY - kit.minY)
        }.placed(kit.offsetBy(dx: step.width * amount, dy: step.height * amount), clipLeft: clipLeft)
    }
    @ViewBuilder static func sticker(_ record: Record, on cover: CGRect, e: CGFloat, clipLeft: CGFloat? = nil) -> some View {
        if record.hasTrail {
            let rect = CGRect(x: cover.maxX - 26, y: cover.maxY - 26, width: 20, height: 20)
            art("kit/sticker@3x.png").placed(rect, clipLeft: clipLeft)
            art("kit/sticker-detail.png").placed(rect, clipLeft: clipLeft).modifier(WorldLayerFade(e: e, detail: true))
        }
    }
    static func sign(_ title:String, rect:CGRect, size:CGFloat, spacing:CGFloat) -> some View {
        Text(title).font(.custom(DesignFonts.editorialName, fixedSize: size)).tracking(spacing)
            .foregroundStyle(ShopWorldScene.brassInk).shadow(color:Color(red:1,green:236/255,blue:190/255).opacity(0.55),radius:0,y:0.4).placed(rect)
    }
}

/// The boards, the tiles under them and the stand's lamp.
private struct WorldWallLayer: View, Equatable {
    let height: CGFloat
    let e: CGFloat
    let lamp: Double
    var body: some View {
        ZStack(alignment: .topLeading) {
            WorldArt.plate("world/wall-top.jpg", ShopWorld.wallTopRect)
            WorldArt.plate("world/wall-cap.jpg", CGRect(x: 0, y: -470, width: 402, height: 360))
            // The boards run on past the last row by a screen and a half: scrolled to the end, under the dock and in the
            // bounce, there is only wood (anson 12-10 「下滑还是有空白…只想看到木板」).
            ForEach(0..<max(1,Int(ceil((height + ShopWorld.wallRunOn - ShopWorld.tileTop)/ShopWorld.tileHeight))), id: \.self) { i in
                let rect = CGRect(x: 0, y: ShopWorld.tileTop + CGFloat(i)*ShopWorld.tileHeight, width: 402, height: ShopWorld.tileHeight)
                WorldArt.art("world/wall-tile.jpg")
                    .frame(width: rect.width, height: rect.height)
                    .mask {
                        if i == 0 {
                            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .white, location: ShopWorld.tileFade/rect.height)], startPoint: .top, endPoint: .bottom)
                        } else { Rectangle() }
                    }.offset(y: rect.minY)
            }
            WorldArt.plate("world/now-detail.jpg", ShopWorld.nowDetailRect).modifier(WorldLayerFade(e: e, detail: true))
            WorldArt.plate("world/stand-lamp@3x.png", CGRect(x: 0, y: -130, width: 264, height: 470))
                .opacity(lamp).blendMode(.screen)
            WorldArt.plate("world/stand-lamp-detail.png", ShopWorld.nowDetailRect)
                .modifier(WorldLayerFade(e: e, detail: true)).opacity(lamp).blendMode(.screen)
        }
    }
}

/// The framed records of 收藏.
private struct WorldFramesLayer: View, Equatable {
    let saved: [ShopWorldScene.Record]
    let e: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(saved.enumerated()), id: \.offset) { i, record in
                let origin = ShopWorld.pieceOrigin(i)
                let kit = ShopWorld.pieceKit.offsetBy(dx: origin.x, dy: origin.y)
                let coverRect = CGRect(origin: origin, size: CGSize(width: ShopWorld.piece, height: ShopWorld.pieceHeight))
                ForEach((0..<record.behind).reversed(), id: \.self) { sleeve in
                    WorldArt.backSleeve(record, rect: coverRect, layer: sleeve, step: ShopWorld.wallStackStep)
                }
                WorldArt.plate("kit/piece-shadow.png", kit).opacity(record.behind > 0 ? 0.45 : 1)
                WorldArt.cover(record, rect: coverRect)
                WorldArt.sticker(record, on: coverRect, e: e)
            }
        }
    }
}

/// 最近听过: the records standing on the shelf, as far as it has been pulled along.
private struct WorldStripLayer: View, Equatable {
    let recent: [ShopWorldScene.Record]
    let shelf: CGFloat
    let e: CGFloat
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(recent.enumerated()), id: \.offset) { i, record in
                let x = ShopWorld.stripX(i)-shelf
                let rect = CGRect(x: x, y: ShopWorld.stripTop, width: ShopWorld.sleeve, height: ShopWorld.sleeveHeight)
                let shadow = ShopWorld.sleeveShadowKit.offsetBy(dx: x, dy: ShopWorld.stripTop)
                if rect.maxX > ShopWorld.stripClipX + 0.5 && shadow.minX < 402 {
                    ForEach((0..<record.behind).reversed(), id: \.self) { sleeve in
                        WorldArt.backSleeve(record, rect: rect, layer: sleeve, step: ShopWorld.shelfStackStep, clipLeft: ShopWorld.stripClipX)
                    }
                    if record.behind > 0 {
                        WorldArt.art("kit/piece-shadow.png").placed(WorldArt.pieceShadow(for: rect), clipLeft: ShopWorld.stripClipX).opacity(0.45)
                    } else {
                        WorldArt.art("kit/sleeve-shadow.png").placed(shadow, clipLeft: ShopWorld.stripClipX)
                            .opacity(min(1, (rect.maxX - ShopWorld.stripClipX) / 12))
                    }
                    WorldArt.face(record).placed(rect, clipLeft: ShopWorld.stripClipX)
                    WorldArt.sticker(record, on: rect, e: e, clipLeft: ShopWorld.stripClipX)
                }
            }
        }
    }
}

/// The light on the framed records: the wall's light map, cut to the covers.
private struct WorldCollectionLight: View, Equatable {
    let saved: [ShopWorldScene.Record]
    let height: CGFloat
    var body: some View {
        // The fixed collection mask is independent of shelf movement.
        ZStack(alignment: .topLeading) {
            ForEach(0..<max(1, Int(ceil((height - ShopWorld.tileTop) / ShopWorld.tileHeight))), id: \.self) { i in
                    // The top plate owns the entire overlap. A second multiply here darkens
                    // every cover crossing the join by the same horizontal stripe.
                    let y = ShopWorld.tileTop + CGFloat(i) * ShopWorld.tileHeight
                    let skip = max(0, ShopWorld.wallTopRect.maxY - y)
                    WorldArt.art("light/light-tile.jpg")
                        .frame(width: 402, height: ShopWorld.tileHeight)
                        .offset(y: -skip)
                        .frame(width: 402, height: ShopWorld.tileHeight - skip, alignment: .top)
                        .clipped().offset(y: y + skip)
            }
            WorldArt.plate("light/light-top.jpg", ShopWorld.wallTopRect)
        }.frame(width: 402, height: height, alignment: .topLeading)
        .mask {
            Path { path in
                for (i, record) in saved.enumerated() {
                    let rect = CGRect(origin: ShopWorld.pieceOrigin(i), size: CGSize(width: ShopWorld.piece, height: ShopWorld.pieceHeight))
                    path.addRect(rect)
                    for sleeve in 0..<record.behind { path.addRect(rect, transform: ShopWorld.stackTransform(rect, sleeve: sleeve, step: ShopWorld.wallStackStep)) }
                }
            }.fill(.white)
        }.blendMode(.multiply)
    }
}

/// The light on the shelf's records.
private struct WorldShelfLight: View, Equatable {
    let recent: [ShopWorldScene.Record]
    let shelf: CGFloat
    var body: some View {
        // Sleeves leaning behind stand a little higher, so the lit strip starts above the shelf row.
        let rise = -ShopWorld.shelfStackStep.height * 2 + 2
        let viewport = CGRect(x: ShopWorld.stripClipX, y: ShopWorld.stripTop - rise,
                              width: 402 - ShopWorld.stripClipX, height: ShopWorld.sleeveHeight + rise)
        return WorldArt.art("light/light-top.jpg")
            .frame(width: 402, height: ShopWorld.wallTopRect.height)
            .offset(x: -viewport.minX, y: ShopWorld.wallTopRect.minY - viewport.minY)
            .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
            .mask {
                Path { path in
                    for (i, record) in recent.enumerated() {
                        let x = ShopWorld.stripX(i) - shelf - viewport.minX
                        if x < viewport.width, x + ShopWorld.sleeve > 0.5 {
                            let front = CGRect(x: x, y: rise, width: ShopWorld.sleeve, height: ShopWorld.sleeveHeight)
                            path.addRect(front)
                            for layer in 0..<record.behind {
                                path.addRect(front, transform: ShopWorld.stackTransform(front, sleeve: layer, step: ShopWorld.shelfStackStep))
                            }
                        }
                    }
                }
            }.clipped().offset(x: viewport.minX, y: viewport.minY).blendMode(.multiply)
    }
}

/// The brass pins over each framed record.
private struct WorldHardwareLayer: View, Equatable {
    let count: Int
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<count, id: \.self) { i in
                let origin = ShopWorld.pieceOrigin(i)
                WorldArt.plate("kit/piece-hardware.png", ShopWorld.pieceKit.offsetBy(dx: origin.x, dy: origin.y))
            }
        }
    }
}

/// The brass plate at the end of the shelf, with how many records there are in all.
private struct WorldEndPlate: View, Equatable {
    let count: Int
    let shelf: CGFloat
    let total: Int
    var body: some View {
        if count > 0 {
            let x = ShopWorld.stripX(count)-shelf
            if x + 56 > ShopWorld.stripClipX + 0.5 {
                ZStack(alignment: .topLeading) {
                    WorldArt.art("kit/end-plate.png").placed(CGRect(x:x,y:132,width:56,height:60), clipLeft: ShopWorld.stripClipX)
                    Text("\(total) ›").font(.system(size: 13, weight: .semibold)).foregroundStyle(ShopWorldScene.brassInk)
                        .placed(CGRect(x:x+6,y:138,width:44,height:48), clipLeft: ShopWorld.stripClipX)
                }
            }
        }
    }
}

/// What stands in front of the records: the shelf's lip, the signs, the 线索 filter, and the reading veil.
private struct WorldFrontLayer: View, Equatable {
    let height: CGFloat
    let e: CGFloat
    let onlyTrails: Bool
    var filter = true
    var body: some View {
        ZStack(alignment: .topLeading) {
            WorldArt.plate("world/lip@3x.png", ShopWorld.lipLayer)
            WorldArt.plate("world/lip-detail.png", CGRect(x: ShopWorld.nowRectInWorld.minX, y: 192, width: 402/ShopWorld.zoom, height: 32))
                .modifier(WorldLayerFade(e: e, detail: true))
            WorldArt.sign("最近听过", rect: CGRect(x:182,y:92,width:56,height:12), size:7.4, spacing:2.2)
            WorldArt.sign("收藏", rect: CGRect(x:40,y:245,width:38,height:12), size:7.4, spacing:3)
            if filter {
                TrailMark(size: 18)
                    .foregroundStyle(onlyTrails ? StoryQuoteStyle.brass : .white)
                    .frame(width: 34, height: 34).glassEffect(.regular, in: .circle)
                    .position(ShopWorld.filterButtonCenter)
                    .modifier(FilterFade(e: e))
            }
            let depth = max(1600,height-ShopWorld.shelfBottom)
            // The reading surface covers every sleeve below the lip, including bright artwork.
            ShopWorld.veilColor
                .placed(CGRect(x:-300,y:ShopWorld.shelfBottom,width:1000,height:depth)).modifier(WorldLayerFade(e:e, detail:false))
        }
    }
}

/// A work that is not music, on the stand: laid out at the size the 此刻 camera shows it and scaled back down into the
/// wall, so the camera's zoom draws it at full resolution instead of magnifying a small raster (0.5.70 (99), anson 12-10
/// 「这个 Bluray 的封套是很低的分辨率得材质」). The picture is the crate's photographed object with the work's cover in it.
private struct StandObject: View {
    let entity: SeedGraph.Entity
    let size: CGSize
    var body: some View {
        let k = ShopWorld.zoom
        let w = size.width * k, h = size.height * k
        ShopObject(entity: entity, height: h, cached: true)
            .frame(width: w, height: h)
            // The crate's cut keeps a few pixels of the bin's dark around the case; against the wall they read as a board
            // behind it, so the stand shows the case alone (its soft shadow is drawn by the scene).
            .mask(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: w * 0.025).frame(width: w * 0.975, height: h * 0.98).offset(x: w * 0.008, y: h * 0.02)
            }
            .scaleEffect(1 / k, anchor: .topLeading)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

private struct WorldRecordFace: View, Equatable {
    let record: ShopWorldScene.Record
    var body: some View {
        if let image = WorldReview.image(record.reviewCover) {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let entity = record.entity {
            if let asset = entity.artworkAsset, !asset.isEmpty, !asset.contains("/"), !asset.contains(":"),
               let image = UIImage(named: asset) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ShopCover(artwork: entity.artworkAsset, title: entity.title, workID: SeedLibraryBridge.workID(entity.id))
            }
        }
    }
}

private extension View {
    func placed(_ rect: CGRect, clipLeft: CGFloat? = nil) -> some View {
        let skip = min(rect.width, max(0, (clipLeft ?? rect.minX) - rect.minX))
        return frame(width:rect.width,height:rect.height).clipped()
            .offset(x:-skip).frame(width:rect.width-skip,height:rect.height,alignment:.leading).clipped()
            .offset(x:rect.minX+skip,y:rect.minY)
    }
}
private struct ShopCameraProjection: GeometryEffect {
    var e: CGFloat
    var wall: CGFloat
    let unit: CGFloat
    let reduced: Bool
    var animatableData: AnimatablePair<CGFloat,CGFloat> {
        get { .init(e,wall) }
        set { e = newValue.first; wall = newValue.second }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let camera = WorldCamera.transform(e: reduced ? (e < 0.5 ? 0 : 1) : e, wallScroll: wall)
        return ProjectionTransform(camera.concatenating(CGAffineTransform(scaleX:unit,y:unit)))
    }
}
private struct WorldPresentation: ViewModifier {
    let e: CGFloat
    let wall: CGFloat
    let unit: CGFloat
    let viewport: CGSize
    let reduced: Bool
    func body(content: Content) -> some View {
        if reduced {
            let endpoint: CGFloat = e < 0.5 ? 0 : 1
            content.transformEffect(WorldCamera.transform(e: endpoint, wallScroll: wall)
                    .concatenating(CGAffineTransform(scaleX: unit, y: unit)))
                .id(endpoint).transition(.opacity)
        } else {
            content.modifier(ShopCameraProjection(e:e,wall:wall,unit:unit,reduced:false))
        }
    }
}
private struct FilterFade: AnimatableModifier {
    nonisolated var e: CGFloat
    nonisolated var animatableData: CGFloat { get { e } set { e = newValue } }
    func body(content: Content) -> some View { content.opacity(ShopLayerState(e: e, c: 0, p2: 0).filterOpacity) }
}
private struct WorldLayerFade: AnimatableModifier {
    nonisolated var e: CGFloat
    let detail: Bool
    nonisolated var animatableData: CGFloat { get { e } set { e = newValue } }
    func body(content: Content) -> some View {
        let state = ShopLayerState(e:e,c:0,p2:0)
        content.opacity(detail ? state.nowDetailOpacity : state.veilOpacity)
    }
}

@MainActor enum WorldReview {
    #if DEBUG && targetEnvironment(simulator)
    static let enabled = ProcessInfo.processInfo.arguments.contains("--ui-isolate-data") && ProcessInfo.processInfo.arguments.contains("--req1203")
    static let strip = ["jane","review-actor","firstlove","koe","csm","kickback","spy","paprika","ikuta-4","jay-3","eason-5"]
    static let frames = ["jane","olk","distance","pool","firstlove","mcml","kumo","paprika","koe","seishun","ikuta-1","shidan"]
    static var cache: [String: UIImage] = [:]
    static func image(_ key: String?) -> UIImage? {
        guard enabled, let key else { return nil }
        if let image = cache[key] { return image }
        let file = URL.documentsDirectory.appending(path: "REQ1203-covers").appendingPathComponent(key + ".jpg")
        guard let image = UIImage(contentsOfFile: file.path)?.preparingForDisplay() else { return nil }
        cache[key] = image
        return image
    }
    static func number(_ name: String) -> CGFloat? {
        guard enabled, let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--req-" + name + "=") }),
              let value = Double(arg.split(separator: "=").last ?? "") else { return nil }
        return CGFloat(value)
    }
    #else
    static func image(_ key: String?) -> UIImage? { nil }
    static func number(_ name: String) -> CGFloat? { nil }
    #endif
}
