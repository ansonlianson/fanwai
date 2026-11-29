import UIKit
import CoreImage

enum StoryShareStyle: String, CaseIterable { case paper = "暖纸", dark = "暗房" }
enum RelationShareStyle: String, CaseIterable { case map = "关系图", exhibit = "唱片展签" }

/// The preview and the system activity sheet receive this exact, opaque raster.
@MainActor enum ShareCardRenderer {
    static let width: CGFloat = 450
    static let scale: CGFloat = 8 / 3
    private static let paper = UIColor(red: 0.965, green: 0.945, blue: 0.910, alpha: 1)
    private static let dark = UIColor(red: 0.078, green: 0.063, blue: 0.047, alpha: 1)
    private static let ink = UIColor(red: 0.11, green: 0.09, blue: 0.075, alpha: 1)
    private static let light = UIColor(red: 0.93, green: 0.92, blue: 0.89, alpha: 1)
    private static let gold = UIColor(red: 0.89, green: 0.83, blue: 0.67, alpha: 1)
    private static let ci = CIContext(options: [.cacheIntermediates: false])

    static func story(_ snapshot: StoryShareSnapshot, style: StoryShareStyle, artwork: UIImage?) -> UIImage {
        let isPaper = style == .paper, color = isPaper ? ink : light
        let body = attributed(snapshot.excerpt, size: snapshot.excerpt.count < 70 ? 20 : 17, color: color, serif: true, lineHeight: snapshot.excerpt.count < 70 ? 1.68 : 1.84)
        let bodyHeight = measure(body, width: 390)
        let title = attributed(snapshot.work.title, size: 13.5, color: color, weight: .semibold)
        let creator = attributed(snapshot.work.creator, size: 12, color: color.withAlphaComponent(0.58))
        let titleHeight = measure(title, width: 390), creatorHeight = measure(creator, width: 390)
        // A long title moves the creator onto its own line instead of losing identity.
        let titleFits = title.size().width + creator.size().width + 14 <= 390
        let headerHeight = titleFits ? max(titleHeight, creatorHeight) : titleHeight + creatorHeight + 4
        let source = attributed(snapshot.source.title, size: 10.5, color: color.withAlphaComponent(0.52))
        let sourceHeight = measure(source, width: 390)
        let splitSource = source.size().width > 176
        let footerHeight: CGFloat = splitSource ? 37 + sourceHeight : 33
        let quoteTop = 286 + 22 + headerHeight + 12 + 20
        let height = max(600, quoteTop + bodyHeight + 24 + footerHeight + 20)
        return render(size: CGSize(width: width, height: height)) { context in
            (isPaper ? paper : dark).setFill(); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            stage(snapshot.work, artwork: artwork, in: context)
            title.draw(in: CGRect(x: 30, y: 308, width: titleFits ? 390 - creator.size().width - 14 : 390, height: titleHeight))
            let creatorX: CGFloat = titleFits ? width - 30 - creator.size().width : 30
            creator.draw(in: CGRect(x: creatorX, y: titleFits ? 309 : 308 + titleHeight + 4, width: titleFits ? creator.size().width + 1 : 390, height: creatorHeight))
            rule(y: 308 + headerHeight + 12, color: color.withAlphaComponent(0.10), context: context)
            let footerTop = height - 20 - footerHeight
            let bodyY = quoteTop + max(0, (footerTop - 18 - quoteTop - bodyHeight) / 2)
            body.draw(in: CGRect(x: 30, y: bodyY, width: 390, height: bodyHeight))
            rule(y: footerTop, color: color.withAlphaComponent(0.10), context: context)
            brand(at: CGPoint(x: 30, y: footerTop + 12), color: color)
            if splitSource { source.draw(in: CGRect(x: 30, y: footerTop + 37, width: 390, height: sourceHeight)) }
            else { source.draw(in: CGRect(x: width - 30 - source.size().width, y: footerTop + 16, width: source.size().width + 1, height: sourceHeight)) }
        }
    }

    static func relation(_ snapshot: RelationShareSnapshot, style: RelationShareStyle, extensionIndex: Int?, images: [String: UIImage]) -> UIImage {
        let route = style == .map ? extensionIndex.flatMap { snapshot.extensions.indices.contains($0) ? snapshot.extensions[$0] : nil } ?? snapshot.pair : snapshot.pair
        return style == .map ? map(snapshot, route: route, images: images) : exhibit(route, images: images)
    }

    private static func map(_ snapshot: RelationShareSnapshot, route: ShareRoute, images: [String: UIImage]) -> UIImage {
        let count = route.works.count
        // More than three real hops extend the canvas; no invented shortcut or hidden node.
        let height: CGFloat = max(600, 600 + CGFloat(max(0, count - 3)) * 190)
        let centers: [CGPoint] = count == 2 ? [CGPoint(x: 148, y: 345), CGPoint(x: 307, y: 166)] :
            (0..<count).map { i in
                let f = CGFloat(i) / CGFloat(count - 1)
                return CGPoint(x: 115 + 220 * f, y: height - 203 - (height - 323) * f)
            }
        let nodeHeights: [CGFloat] = count == 2 ? [114, 144] : route.works.map { $0.kind.isMusic ? 90 : 116 }
        let active = Set(route.works.map(\.id))
        let candidates = [CGPoint(x: 58, y: 170), CGPoint(x: 155, y: 57), CGPoint(x: 395, y: 323), CGPoint(x: 70, y: height-126), CGPoint(x: 354, y: height-135)]
        var occupied = zip(route.works.indices, centers).map { index, center in
            nodeFootprint(route.works[index], center: center, height: nodeHeights[index], lit: true).insetBy(dx: -8, dy: -8)
        }
        var peripherals: [(work: ShareWork, center: CGPoint)] = []
        var available = candidates
        for work in snapshot.surroundings where !active.contains(work.id) {
            let h: CGFloat = work.kind.isMusic ? 57 : 67
            // A quiet surrounding is optional. Never let it cover a highlighted
            // object, its title or relationship tab merely to fill five slots.
            guard let index = available.firstIndex(where: { center in
                let frame = nodeFootprint(work, center: center, height: h, lit: false)
                return frame.maxY < height-69 && !occupied.contains(where: { $0.intersects(frame) })
            }) else { continue }
            let center = available.remove(at: index)
            peripherals.append((work, center))
            occupied.append(nodeFootprint(work, center: center, height: h, lit: false).insetBy(dx: -6, dy: -6))
        }
        return render(size: CGSize(width: width, height: height)) { context in
            dark.setFill(); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let colors = [UIColor(red: 0.27, green: 0.21, blue: 0.14, alpha: 0.65).cgColor, dark.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.drawRadialGradient(gradient, startCenter: CGPoint(x: 225, y: height * 0.44), startRadius: 0, endCenter: CGPoint(x: 225, y: height * 0.44), endRadius: height * 0.67, options: [.drawsAfterEndLocation])
            }
            grain(size: CGSize(width: width, height: height), color: light.withAlphaComponent(0.035), context: context)
            var positions = Dictionary(uniqueKeysWithValues: zip(route.works.map(\.id), centers))
            for (work, point) in peripherals { positions[work.id] = point }
            for edge in snapshot.surroundingConnections {
                if let a = positions[edge.from], let b = positions[edge.to], !active.contains(edge.to) {
                    curve(a, b, color: light.withAlphaComponent(0.12), width: 0.8, context: context)
                }
            }
            context.saveGState(); context.setAlpha(0.23); context.beginTransparencyLayer(auxiliaryInfo: nil)
            for (work, center) in peripherals { node(work, center: center, height: work.kind.isMusic ? 57 : 67, images: images, lit: false, context: context) }
            context.endTransparencyLayer(); context.restoreGState()
            for (a, b) in zip(centers, centers.dropFirst()) {
                curve(a, b, color: gold.withAlphaComponent(0.25), width: 6.5, context: context)
                curve(a, b, color: gold, width: 2, context: context)
            }
            for (i, work) in route.works.enumerated() {
                let center = centers[i]
                node(work, center: center, height: nodeHeights[i], images: images, lit: true, context: context)
                if i > 0 { tab(route.connections[i-1].label, at: CGPoint(x: center.x, y: center.y - nodeHeights[i] / 2 - 23), context: context) }
            }
            rule(y: height - 55, color: light.withAlphaComponent(0.10), context: context, inset: 26)
            brand(at: CGPoint(x: 26, y: height-42), color: light)
            text("fanwai.xyz", in: CGRect(x: 335, y: height-38, width: 89, height: 18), size: 10.5, color: light.withAlphaComponent(0.48), alignment: .right)
        }
    }

    private static func exhibit(_ route: ShareRoute, images: [String: UIImage]) -> UIImage {
        let a = route.works[0], b = route.works[1]
        let aMeta = [a.creator, a.detail].filter { !$0.isEmpty }.joined(separator: "\n")
        let bMeta = [b.creator, b.detail].filter { !$0.isEmpty }.joined(separator: "\n")
        let aName = attributed(a.title, size: 20, color: ink, serif: true, weight: .semibold)
        let bName = attributed(b.title, size: 20, color: ink, serif: true, weight: .semibold, alignment: .right)
        let am = attributed(aMeta, size: 12, color: ink.withAlphaComponent(0.66), lineHeight: 1.5)
        let bm = attributed(bMeta, size: 12, color: ink.withAlphaComponent(0.66), lineHeight: 1.5, alignment: .right)
        let ah = 22 + measure(aName, width: 142) + 8 + measure(am, width: 142)
        let bh = 22 + measure(bName, width: 179) + 8 + measure(bm, width: 179)
        let topHeight = max(168, ah), bottomHeight = max(186, bh)
        let height = max(600, topHeight + bottomHeight + 225)
        return render(size: CGSize(width: width, height: height)) { context in
            paper.setFill(); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            grain(size: CGSize(width: width, height: height), color: ink.withAlphaComponent(0.035), context: context)
            context.setStrokeColor(ink.withAlphaComponent(0.11).cgColor); context.setLineWidth(0.75)
            context.stroke(CGRect(x: 16, y: 16, width: 418, height: height-32))
            object(a, image: images[a.id], in: CGRect(x: 40, y: 50, width: 205, height: topHeight), context: context)
            let topY: CGFloat = 50 + max(0, (topHeight-ah) / 2)
            text(a.kindName, in: CGRect(x: 263, y: topY, width: 142, height: 17), size: 10.5, color: ink.withAlphaComponent(0.5), weight: .semibold)
            let aNameHeight = measure(aName, width: 142)
            aName.draw(in: CGRect(x: 263, y: topY+22, width: 142, height: aNameHeight))
            am.draw(in: CGRect(x: 263, y: topY+30+aNameHeight, width: 142, height: measure(am, width: 142)))
            let bridgeY = 50 + topHeight + 38
            let path = UIBezierPath(); path.move(to: CGPoint(x: 109, y: bridgeY-21)); path.addLine(to: CGPoint(x: 109, y: bridgeY+4)); path.addLine(to: CGPoint(x: 343, y: bridgeY+4)); path.addLine(to: CGPoint(x: 343, y: bridgeY+29))
            ink.withAlphaComponent(0.24).setStroke(); path.lineWidth = 0.8; path.stroke()
            tab(route.connections[0].label, at: CGPoint(x: 225, y: bridgeY+4), context: context, stamp: true)
            let bottomY = max(bridgeY+60, height-106-bottomHeight)
            object(b, image: images[b.id], in: CGRect(x: 277, y: bottomY, width: 132, height: bottomHeight), context: context)
            let metaY = bottomY + max(0, (bottomHeight-bh) / 2)
            text(b.kindName, in: CGRect(x: 78, y: metaY, width: 179, height: 17), size: 10.5, color: ink.withAlphaComponent(0.5), weight: .semibold, alignment: .right)
            let bNameHeight = measure(bName, width: 179)
            bName.draw(in: CGRect(x: 78, y: metaY+22, width: 179, height: bNameHeight))
            bm.draw(in: CGRect(x: 78, y: metaY+30+bNameHeight, width: 179, height: measure(bm, width: 179)))
            rule(y: height-69, color: ink.withAlphaComponent(0.1), context: context, inset: 40)
            brand(at: CGPoint(x: 40, y: height-56), color: ink)
            text("fanwai.xyz", in: CGRect(x: 320, y: height-52, width: 89, height: 18), size: 10.5, color: ink.withAlphaComponent(0.48), alignment: .right)
        }
    }

    private static func node(_ work: ShareWork, center: CGPoint, height: CGFloat, images: [String: UIImage], lit: Bool, context: CGContext) {
        object(work, image: images[work.id], in: CGRect(x: center.x-95, y: center.y-height/2, width: 190, height: height), context: context)
        let title = attributed(work.title, size: lit ? 13.5 : 10.5, color: light, weight: .semibold, alignment: .center)
        let titleHeight = measure(title, width: 200)
        title.draw(in: CGRect(x: center.x-100, y: center.y+height/2+9, width: 200, height: titleHeight))
        if lit {
            text(work.kind.isMusic ? work.creator : work.kindName, in: CGRect(x: center.x-100, y: center.y+height/2+12+titleHeight, width: 200, height: 32), size: 11, color: light.withAlphaComponent(0.65), alignment: .center)
        }
    }
    private static func nodeFootprint(_ work: ShareWork, center: CGPoint, height: CGFloat, lit: Bool) -> CGRect {
        let title = attributed(work.title, size: lit ? 13.5 : 10.5, color: light, weight: .semibold, alignment: .center)
        let textWidth = min(200, title.size().width + 2)
        let w = max(min(190, height * 1.6), textWidth)
        let titleHeight = measure(title, width: 200)
        // Include the tab above a focused node and the identity under its title.
        return CGRect(x: center.x-w/2, y: center.y-height/2-(lit ? 38 : 0),
                      width: w, height: height+9+titleHeight+(lit ? 73 : 0))
    }

    // MARK: Existing shop photographs and their exact cover quads

    private static func stage(_ work: ShareWork, artwork: UIImage?, in context: CGContext) {
        let rect = CGRect(x: 0, y: 0, width: width, height: 286)
        context.saveGState(); context.clip(to: rect)
        if work.kind.isMusic, let layers = ShopPlates.shared.main("lp") {
            context.scaleBy(x: width/1206, y: width/1206); context.translateBy(x: 0, y: -136)
            if let bg = layers.bg { ShopPlates.shared.image("lp", bg).draw(in: CGRect(x: 0, y: 0, width: 1206, height: 2622)) }
            drawSlots(layers, folder: "lp", artwork: artwork, title: work.title, context: context)
            if let front = layers.front { ShopPlates.shared.image("lp", front.over).draw(in: front.frame.rect) }
        } else {
            UIColor(red: 0.15, green: 0.12, blue: 0.08, alpha: 1).setFill(); context.fill(rect)
            object(work, image: artwork, in: CGRect(x: 80, y: 23, width: 290, height: 244), context: context)
        }
        context.restoreGState()
    }
    private static func object(_ work: ShareWork, image: UIImage?, in target: CGRect, context: CGContext) {
        let plates = ShopPlates.shared
        let sprite: UIImage
        if work.kind.isMusic, let m = plates.main("lp") {
            let crop = CGRect(x: 101, y: 218, width: 948, height: 667)
            sprite = raster(crop: crop) { ctx in drawSlots(m, folder: "lp", artwork: image, title: work.title, context: ctx) }
        } else {
            let kind = ShopStyle.objectKind(work.kind)
            guard let tile = plates.tile(kind), let item = tile.item else { return }
            let q = item.quadPoints
            let bounds = q.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            let inset: UIEdgeInsets = switch kind {
            case "cd": .init(top: 10, left: 46, bottom: 8, right: 10)
            case "bd": .init(top: 48, left: 8, bottom: 9, right: 8)
            case "game": .init(top: 19, left: 11, bottom: 9, right: 8)
            case "video": .init(top: 64, left: 13, bottom: 159, right: 14)
            case "book": .init(top: 4, left: 7, bottom: 6, right: 6)
            default: .init(top: 16, left: 12, bottom: 30, right: 12)
            }
            let crop = CGRect(x: bounds.minX-inset.left, y: bounds.minY-inset.top, width: bounds.width+inset.left+inset.right, height: bounds.height+inset.top+inset.bottom)
            sprite = raster(crop: crop) { ctx in
                drawArtwork(image, title: work.title, quad: q, circle: false)
                plates.image("tiles/"+kind, item.file).draw(in: item.frame.rect)
            }
        }
        let k = min(target.width/sprite.size.width, target.height/sprite.size.height)
        let size = CGSize(width: sprite.size.width*k, height: sprite.size.height*k)
        let rect = CGRect(x: target.midX-size.width/2, y: target.midY-size.height/2, width: size.width, height: size.height)
        context.saveGState(); context.setShadow(offset: CGSize(width: 1, height: 8), blur: 13, color: UIColor.black.withAlphaComponent(0.3).cgColor)
        sprite.draw(in: rect); context.restoreGState()
    }
    private static func raster(crop: CGRect, draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        return UIGraphicsImageRenderer(size: crop.size, format: format).image { renderer in
            renderer.cgContext.translateBy(x: -crop.minX, y: -crop.minY); draw(renderer.cgContext)
        }
    }
    private static func drawSlots(_ layers: ShopMainLayers, folder: String, artwork: UIImage?, title: String, context: CGContext) {
        for key in layers.order {
            guard let slot = layers.slots[key] else { continue }
            if let quad = slot.quadPoints { drawArtwork(artwork, title: title, quad: quad, circle: key == "disc") }
            if let over = slot.over, let frame = slot.frame { ShopPlates.shared.image(folder, over).draw(in: frame.rect) }
        }
    }
    private static func drawArtwork(_ artwork: UIImage?, title: String, quad: [CGPoint], circle: Bool) {
        let bounds = quad.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let size = ShopHomography.size(quad)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { r in
            let box = CGRect(origin: .zero, size: size)
            if circle { UIBezierPath(ovalIn: box).addClip() }
            if let artwork, artwork.size.width > 0, artwork.size.height > 0 {
                let k = max(size.width/artwork.size.width, size.height/artwork.size.height)
                artwork.draw(in: CGRect(x: (size.width-artwork.size.width*k)/2, y: (size.height-artwork.size.height*k)/2, width: artwork.size.width*k, height: artwork.size.height*k))
            } else {
                paper.setFill(); r.fill(box)
                let caption = attributed(title, size: max(15, size.width*0.065), color: ink, serif: true, alignment: .center)
                let h = measure(caption, width: size.width*0.8)
                caption.draw(in: CGRect(x: size.width*0.1, y: (size.height-h)/2, width: size.width*0.8, height: h))
            }
        }
        guard let input = CIImage(image: image), let filter = CIFilter(name: "CIPerspectiveTransform") else { return }
        filter.setValue(input, forKey: kCIInputImageKey)
        for (key, p) in zip(["inputTopLeft", "inputTopRight", "inputBottomRight", "inputBottomLeft"], quad) {
            filter.setValue(CIVector(x: p.x-bounds.minX, y: bounds.maxY-p.y), forKey: key)
        }
        if let output = filter.outputImage, let cg = ci.createCGImage(output, from: CGRect(origin: .zero, size: bounds.size)) { UIImage(cgImage: cg).draw(in: bounds) }
    }

    // MARK: Print layout

    private static func render(size: CGSize, draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = scale; format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }
    }
    private static func attributed(_ string: String, size: CGFloat, color: UIColor, serif: Bool = false, weight: UIFont.Weight = .regular, lineHeight: CGFloat = 1.25, alignment: NSTextAlignment = .left) -> NSAttributedString {
        var font = UIFont.systemFont(ofSize: size, weight: weight)
        if serif {
            if let songti = UIFont(name: weight == .regular ? "STSongti-SC-Regular" : "STSongti-SC-Bold", size: size) { font = songti }
            else if let descriptor = font.fontDescriptor.withDesign(.serif) { font = UIFont(descriptor: descriptor, size: size) }
        }
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = alignment; paragraph.lineBreakStrategy = []
        paragraph.minimumLineHeight = size * lineHeight; paragraph.maximumLineHeight = size * lineHeight
        return NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    }
    private static func measure(_ string: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height) + 2
    }
    private static func text(_ string: String, in rect: CGRect, size: CGFloat, color: UIColor, weight: UIFont.Weight = .regular, alignment: NSTextAlignment = .left) {
        attributed(string, size: size, color: color, weight: weight, alignment: alignment).draw(in: rect)
    }
    private static func rule(y: CGFloat, color: UIColor, context: CGContext, inset: CGFloat = 30) {
        context.setStrokeColor(color.cgColor); context.setLineWidth(0.65); context.move(to: CGPoint(x: inset, y: y)); context.addLine(to: CGPoint(x: width-inset, y: y)); context.strokePath()
    }
    private static func brand(at origin: CGPoint, color: UIColor) {
        if let mark = UIImage(named: "ShareBrandMark") {
            let rect = CGRect(origin: origin, size: CGSize(width: 22, height: 22))
            UIGraphicsGetCurrentContext()?.saveGState(); UIBezierPath(roundedRect: rect, cornerRadius: 5).addClip(); mark.draw(in: rect); UIGraphicsGetCurrentContext()?.restoreGState()
        }
        text("番外", in: CGRect(x: origin.x+30, y: origin.y+2, width: 29, height: 19), size: 12.5, color: color, weight: .bold)
        text("每首歌都有故事", in: CGRect(x: origin.x+64, y: origin.y+3.5, width: 87, height: 17), size: 10.5, color: color.withAlphaComponent(0.56))
    }
    private static func tab(_ title: String, at center: CGPoint, context: CGContext, stamp: Bool = false) {
        let label = attributed(title, size: 12.5, color: ink, serif: stamp, weight: .semibold, alignment: .center)
        let w = min(290, max(58, label.size().width + (stamp ? 31 : 18)))
        let h = max(24, measure(label, width: w-18)+9)
        let rect = CGRect(x: center.x-w/2, y: center.y-h/2, width: w, height: h)
        paper.setFill(); let path = UIBezierPath(roundedRect: rect, cornerRadius: 3); path.fill()
        if stamp { ink.withAlphaComponent(0.22).setStroke(); path.lineWidth = 0.75; path.stroke() }
        label.draw(in: rect.insetBy(dx: stamp ? 15 : 9, dy: 4))
    }
    private static func curve(_ a: CGPoint, _ b: CGPoint, color: UIColor, width: CGFloat, context: CGContext) {
        context.saveGState(); context.setStrokeColor(color.cgColor); context.setLineWidth(width); context.setLineCap(.round)
        context.move(to: a); context.addQuadCurve(to: b, control: CGPoint(x: (a.x+b.x)/2-17, y: (a.y+b.y)/2-12)); context.strokePath(); context.restoreGState()
    }
    private static func grain(size: CGSize, color: UIColor, context: CGContext) {
        context.setFillColor(color.cgColor)
        for y in stride(from: CGFloat(6), to: size.height, by: 12) { for x in stride(from: CGFloat(6), to: size.width, by: 12) { context.fillEllipse(in: CGRect(x: x, y: y, width: 0.8, height: 0.8)) } }
    }
}
