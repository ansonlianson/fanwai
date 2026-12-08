import SwiftUI

/// The compositor owns the entire wall, so multiply and screen see the actual pixels underneath.
struct ShopWorldScene: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.e == rhs.e && lhs.wall == rhs.wall && lhs.shelf == rhs.shelf && lhs.level == rhs.level
            && lhs.playing == rhs.playing && lhs.onlyTrails == rhs.onlyTrails && lhs.total == rhs.total
            && lhs.stand == rhs.stand && lhs.arriving == rhs.arriving && lhs.recent == rhs.recent && lhs.saved == rhs.saved
    }

    struct Record: Identifiable, Equatable {
        let id: String
        let entity: SeedGraph.Entity?
        var hasTrail = false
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tuck: CGFloat = 0
    @State private var lamp: Double = 1

    var body: some View {
        GeometryReader { geo in
            let unit = geo.size.width / 402
            let height = max((unit > 0 ? geo.size.height / unit : 0), (saved.indices.last.map { ShopWorld.pieceOrigin($0).y + ShopWorld.pieceHeight } ?? 0) + 200)
            ZStack(alignment: .topLeading) {
                plate("world/wall-top.jpg", ShopWorld.wallTopRect)
                plate("world/wall-cap.jpg", CGRect(x: 0, y: -470, width: 402, height: 360))
                ForEach(0..<max(1,Int(ceil((height-ShopWorld.tileTop)/ShopWorld.tileHeight))), id: \.self) { i in
                    let rect = CGRect(x: 0, y: ShopWorld.tileTop + CGFloat(i)*ShopWorld.tileHeight, width: 402, height: ShopWorld.tileHeight)
                    art("world/wall-tile.jpg")
                        .frame(width: rect.width, height: rect.height)
                        .mask {
                            if i == 0 {
                                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .white, location: ShopWorld.tileFade/rect.height)], startPoint: .top, endPoint: .bottom)
                            } else { Rectangle() }
                        }.offset(y: rect.minY)
                }
                plate("world/now-detail.jpg", ShopWorld.nowDetailRect).modifier(WorldLayerFade(e: e, detail: true))
                plate("world/stand-lamp@3x.png", CGRect(x: 0, y: -130, width: 264, height: 470))
                    .opacity(lamp).blendMode(.screen)
                plate("world/stand-lamp-detail.png", ShopWorld.nowDetailRect)
                    .modifier(WorldLayerFade(e: e, detail: true)).opacity(lamp).blendMode(.screen)
                ForEach(Array(saved.enumerated()), id: \.offset) { i, record in
                    let origin = ShopWorld.pieceOrigin(i)
                    let kit = ShopWorld.pieceKit.offsetBy(dx: origin.x, dy: origin.y)
                    let coverRect = CGRect(origin: origin, size: CGSize(width: ShopWorld.piece, height: ShopWorld.pieceHeight))
                    plate("kit/piece-shadow.png", kit)
                    cover(record, rect: coverRect)
                    sticker(record, on: coverRect)
                }
                if let stand {
                    object(stand, entering:false)
                }
                if let arriving {
                    object(arriving, entering:true)
                }
                ForEach(Array(recent.enumerated()), id: \.offset) { i, record in
                    let x = ShopWorld.stripX(i)-shelf
                    let rect = CGRect(x: x, y: ShopWorld.stripTop, width: ShopWorld.sleeve, height: ShopWorld.sleeveHeight)
                    let shadow = ShopWorld.sleeveShadowKit.offsetBy(dx: x, dy: ShopWorld.stripTop)
                    if rect.maxX > ShopWorld.stripClipX + 0.5 && shadow.minX < 402 {
                        art("kit/sleeve-shadow.png").placed(shadow, clipLeft: ShopWorld.stripClipX)
                            .opacity(min(1, (rect.maxX - ShopWorld.stripClipX) / 12))
                        face(record).placed(rect, clipLeft: ShopWorld.stripClipX)
                        sticker(record, on: rect, clipLeft: ShopWorld.stripClipX)
                    }
                }
                collectionLighting(height: height)
                shelfLighting
                ForEach(saved.indices, id: \.self) { i in
                    let origin = ShopWorld.pieceOrigin(i)
                    plate("kit/piece-hardware.png", ShopWorld.pieceKit.offsetBy(dx: origin.x, dy: origin.y))
                }
                if !recent.isEmpty {
                    let x = ShopWorld.stripX(recent.count)-shelf
                    if x + 56 > ShopWorld.stripClipX + 0.5 {
                        art("kit/end-plate.png").placed(CGRect(x:x,y:132,width:56,height:60), clipLeft: ShopWorld.stripClipX)
                        Text("\(total) ›").font(.system(size: 13, weight: .semibold)).foregroundStyle(Self.brassInk)
                            .placed(CGRect(x:x+6,y:138,width:44,height:48), clipLeft: ShopWorld.stripClipX)
                    }
                }
                plate("world/lip@3x.png", ShopWorld.lipLayer)
                plate("world/lip-detail.png", CGRect(x: ShopWorld.nowRectInWorld.minX, y: 192, width: 402/ShopWorld.zoom, height: 32))
                    .modifier(WorldLayerFade(e: e, detail: true))
                sign("最近听过", rect: CGRect(x:182,y:92,width:56,height:12), size:7.4, spacing:2.2)
                sign("收藏", rect: CGRect(x:40,y:245,width:38,height:12), size:7.4, spacing:3)
                TrailMark(size: 18)
                    .foregroundStyle(onlyTrails ? StoryQuoteStyle.brass : .white)
                    .frame(width: 34, height: 34).glassEffect(.regular, in: .circle)
                    .position(ShopWorld.filterButtonCenter)
                    .modifier(FilterFade(e: e))
                let depth = max(1600,height-ShopWorld.shelfBottom)
                // The reading surface covers every sleeve below the lip, including bright artwork.
                ShopWorld.veilColor
                    .placed(CGRect(x:-300,y:ShopWorld.shelfBottom,width:1000,height:depth)).modifier(WorldLayerFade(e:e, detail:false))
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
                lamp = new ? 1 : 0.3
            }
            withAnimation(animated ? Animation.spring(response: new ? 0.75 : 0.55, dampingFraction: new ? 0.85 : 0.92).delay(new ? 0.35 : 0) : nil) {
                tuck = new ? 0 : -74 / ShopWorld.zoom
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func art(_ path: String) -> Image {
        Image(uiImage: ShopPlates.shared.worldImage(path)).resizable()
    }
    private func plate(_ path: String, _ rect: CGRect) -> some View { art(path).placed(rect) }
    private func face(_ record: Record) -> some View { WorldRecordFace(record: record).equatable() }
    private func cover(_ record: Record, rect: CGRect) -> some View { face(record).placed(rect) }
    @ViewBuilder private func sticker(_ record: Record, on cover: CGRect, clipLeft: CGFloat? = nil) -> some View {
        if record.hasTrail {
            let rect = CGRect(x: cover.maxX - 26, y: cover.maxY - 26, width: 20, height: 20)
            art("kit/sticker@3x.png").placed(rect, clipLeft: clipLeft)
            art("kit/sticker-detail.png").placed(rect, clipLeft: clipLeft).modifier(WorldLayerFade(e: e, detail: true))
        }
    }
    private func collectionLighting(height: CGFloat) -> some View {
        // The fixed collection mask is independent of shelf movement.
        ZStack(alignment: .topLeading) {
            ForEach(0..<max(1, Int(ceil((height - ShopWorld.tileTop) / ShopWorld.tileHeight))), id: \.self) { i in
                    // The top plate owns the entire overlap. A second multiply here darkens
                    // every cover crossing the join by the same horizontal stripe.
                    let y = ShopWorld.tileTop + CGFloat(i) * ShopWorld.tileHeight
                    let skip = max(0, ShopWorld.wallTopRect.maxY - y)
                    art("light/light-tile.jpg")
                        .frame(width: 402, height: ShopWorld.tileHeight)
                        .offset(y: -skip)
                        .frame(width: 402, height: ShopWorld.tileHeight - skip, alignment: .top)
                        .clipped().offset(y: y + skip)
            }
            plate("light/light-top.jpg", ShopWorld.wallTopRect)
        }.frame(width: 402, height: height, alignment: .topLeading)
        .mask {
            Path { path in
                for i in saved.indices {
                    path.addRect(CGRect(origin: ShopWorld.pieceOrigin(i), size: CGSize(width: ShopWorld.piece, height: ShopWorld.pieceHeight)))
                }
            }.fill(.white)
        }.blendMode(.multiply)
    }

    private var shelfLighting: some View {
        let viewport = CGRect(x: ShopWorld.stripClipX, y: ShopWorld.stripTop,
                              width: 402 - ShopWorld.stripClipX, height: ShopWorld.sleeveHeight)
        return art("light/light-top.jpg")
            .frame(width: 402, height: ShopWorld.wallTopRect.height)
            .offset(x: -viewport.minX, y: ShopWorld.wallTopRect.minY - viewport.minY)
            .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
            .mask {
                Path { path in
                    for i in recent.indices {
                        let x = ShopWorld.stripX(i) - shelf - viewport.minX
                        if x < viewport.width, x + ShopWorld.sleeve > 0.5 {
                            path.addRect(CGRect(x: x, y: 0, width: ShopWorld.sleeve, height: viewport.height))
                        }
                    }
                }
            }.clipped().offset(x: viewport.minX, y: viewport.minY).blendMode(.multiply)
    }
    @ViewBuilder private func object(_ record:Record, entering:Bool) -> some View {
        let state = ShopLayerState(e:e,c:0,p2:level)
        if let entity = record.entity, !entity.kind.isMusic {
            let dim = ClueObject.size(for:entity)
            let h: CGFloat = entity.kind == .film || entity.kind == .tv || entity.kind == .video || entity.kind == .game ? 63 : dim.height
            let w: CGFloat = h == 63 ? 50 : dim.width
            ClueObject(entity:entity, onStand: true).frame(width:w,height:h)
                .offset(x:30+(entering ? 0 : state.oldObjectX),y:202-h+(entering ? state.newObjectY : 0))
                .opacity(entering ? state.newObjectOpacity : state.oldObjectOpacity)
        } else {
            standLayers(record, entering:entering)
        }
    }
    @ViewBuilder private func standLayers(_ record: Record, entering:Bool) -> some View {
        let state = ShopLayerState(e:e,c:0,p2:level)
        let alpha = entering ? state.newObjectOpacity : state.oldObjectOpacity
        let x = entering ? 0 : state.oldObjectX, y = entering ? state.newObjectY : 0
        let kit = ShopWorld.standKit.offsetBy(dx:x,dy:y)
        plate("kit/stand-shadow.png",kit).opacity(alpha)
        let disc = CGRect(x: 71.50 + x + tuck, y: 121.05 + y, width: 82.40, height: 82.26)
        plate("kit/disc-shadow.png", disc.insetBy(dx: -5.54, dy: -5.54).offsetBy(dx: 1.25, dy: 2.08)).opacity(alpha)
        plate(playing ? "kit/disc-playing.png" : "kit/disc-paused.png", disc).opacity(alpha)
        face(record).frame(width: 27.5, height: 27.5).clipped().overlay(Color.black.opacity(0.2))
            .clipShape(Circle()).offset(x: 112.8 + tuck + x - 13.75, y: 162.5 + y - 13.75).opacity(alpha)
        cover(record,rect:CGRect(origin:ShopWorld.standOrigin,size:CGSize(width:ShopWorld.sleeve,height:ShopWorld.sleeveHeight)).offsetBy(dx:x,dy:y)).opacity(alpha)
        plate("kit/stand-shade.png",kit).opacity(alpha * lamp).blendMode(.multiply)
        plate("kit/stand-shade-off.png",kit).opacity(alpha * (1 - lamp)).blendMode(.multiply)
        plate("kit/stand-sheen.png",kit).opacity(ShopWorld.standSheenOpacity*alpha*lamp).blendMode(.screen)
    }
    private func sign(_ title:String, rect:CGRect, size:CGFloat, spacing:CGFloat) -> some View {
        Text(title).font(.custom(DesignFonts.editorialName, fixedSize: size)).tracking(spacing)
            .foregroundStyle(Self.brassInk).shadow(color:Color(red:1,green:236/255,blue:190/255).opacity(0.55),radius:0,y:0.4).placed(rect)
    }
    private static let brassInk = Color(red: 58/255, green: 42/255, blue: 20/255)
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
