import UIKit
import CoreImage

enum StoryShareStyle: String, CaseIterable { case paper = "暖纸", dark = "暗房" }
enum RelationShareStyle: String, CaseIterable { case map = "关系图", exhibit = "唱片展签", path = "路径" }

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
        let accent = isPaper
            ? UIColor(red: 0.612, green: 0.478, blue: 0.286, alpha: 1)
            : UIColor(red: 0.851, green: 0.741, blue: 0.549, alpha: 1)
        let titleText = attributed(snapshot.work.title, size: 23, color: color, serif: true, weight: .bold, lineHeight: 1.24)
        let titleHeight = measure(titleText, width: 390)
        let creatorRaw = snapshot.work.creator.trimmingCharacters(in: .whitespacesAndNewlines)
        let kindLabel = snapshot.work.kindName.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCreatorRow = !creatorRaw.isEmpty || !kindLabel.isEmpty
        let creatorText = attributed(creatorRaw, size: 12.5, color: color.withAlphaComponent(0.64), weight: .medium, lineHeight: 1.25)
        let kindText = attributed(kindLabel, size: 10, color: accent, weight: .semibold, lineHeight: 1.2)
        let creatorRowHeight: CGFloat = hasCreatorRow ? max(20, measure(creatorText, width: 320)) : 0
        let headerTop: CGFloat = 292
        let headerBottom = headerTop + titleHeight + (hasCreatorRow ? 6 + creatorRowHeight : 0) + 14
        // A single golden/quoted line (0.5.48): translation in quotation marks, original under it in Mincho, then attribution.
        // Mixed prose + inline quotes + opened original glosses (0.5.66): distinct editorial styling per segment.
        let quoted = snapshot.original.map { !$0.isEmpty } ?? false
        let prepared = prepareStoryBody(snapshot, isPaper: isPaper, color: color, accent: accent, quoted: quoted)
        let blockHeight = prepared.totalHeight
        let sourceTitle = snapshot.source.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceLabel = sourceTitle.isEmpty ? "" : "摘自 · " + sourceTitle
        let source = attributed(sourceLabel, size: 10.5, color: color.withAlphaComponent(0.54))
        let sourceHeight = sourceLabel.isEmpty ? 0 : measure(source, width: 390)
        let splitSource = source.size().width > 176
        let footerHeight: CGFloat = splitSource ? 38 + sourceHeight : 34
        let quoteTop = headerBottom + 22
        let height = max(600, quoteTop + blockHeight + 28 + footerHeight + 22)
        return render(size: CGSize(width: width, height: height)) { context in
            (isPaper ? paper : dark).setFill(); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            grain(size: CGSize(width: width, height: height), color: color.withAlphaComponent(isPaper ? 0.028 : 0.032), context: context)
            stage(snapshot.work, artwork: artwork, in: context)
            // Soft bottom seam shadow grounding the shelf photography onto the editorial card.
            let seamColors = [UIColor.black.withAlphaComponent(isPaper ? 0.14 : 0.32).cgColor, UIColor.clear.cgColor] as CFArray
            if let seam = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: seamColors, locations: [0, 1]) {
                context.drawLinearGradient(seam, start: CGPoint(x: 0, y: 274), end: CGPoint(x: 0, y: 286), options: [])
            }
            // Stacked work identity: unmistakable prominent title above kind badge + artist credit.
            titleText.draw(in: CGRect(x: 30, y: headerTop, width: 390, height: titleHeight))
            if hasCreatorRow {
                let rowY = headerTop + titleHeight + 6
                var cursorX: CGFloat = 30
                if !kindLabel.isEmpty {
                    let pillW = ceil(kindText.size().width) + 12
                    let pillRect = CGRect(x: cursorX, y: rowY + 1, width: pillW, height: 17)
                    accent.withAlphaComponent(isPaper ? 0.13 : 0.16).setFill()
                    UIBezierPath(roundedRect: pillRect, cornerRadius: 4).fill()
                    kindText.draw(in: CGRect(x: pillRect.minX + 6, y: pillRect.minY + 2.5, width: pillW - 12, height: 14))
                    cursorX = pillRect.maxX + 8
                }
                if !creatorRaw.isEmpty {
                    creatorText.draw(in: CGRect(x: cursorX, y: rowY + 0.5, width: width - 30 - cursorX, height: creatorRowHeight))
                }
            }
            // Subtle warm editorial accent bar + hairline separator.
            accent.withAlphaComponent(0.75).setFill()
            UIBezierPath(roundedRect: CGRect(x: 30, y: headerBottom - 1.5, width: 26, height: 2), cornerRadius: 1).fill()
            rule(y: headerBottom, color: color.withAlphaComponent(0.09), context: context, inset: 30)
            let footerTop = height - 22 - footerHeight
            let bodyY = quoteTop + max(0, (footerTop - 22 - quoteTop - blockHeight) / 2)
            drawPreparedStoryBody(prepared, at: bodyY, isPaper: isPaper, accent: accent, context: context)
            rule(y: footerTop, color: color.withAlphaComponent(0.10), context: context)
            brand(at: CGPoint(x: 30, y: footerTop + 12), color: color)
            if !sourceLabel.isEmpty {
                if splitSource { source.draw(in: CGRect(x: 30, y: footerTop + 38, width: 390, height: sourceHeight)) }
                else { source.draw(in: CGRect(x: width - 30 - source.size().width, y: footerTop + 16, width: source.size().width + 1, height: sourceHeight)) }
            }
        }
    }

    static func relation(_ snapshot: RelationShareSnapshot, style: RelationShareStyle, extensionIndex: Int?, images: [String: UIImage]) -> UIImage {
        if style == .path { return path(snapshot.path, images: images) }
        let route = style == .map ? extensionIndex.flatMap { snapshot.extensions.indices.contains($0) ? snapshot.extensions[$0] : nil } ?? snapshot.pair : snapshot.pair
        return style == .map ? map(snapshot, route: route, images: images) : exhibit(route, images: images)
    }

    /// 0.5.51 (REQ-1201e map v4): the way the reader walked, top to bottom on paper. Each work as its
    /// object with title and meta, joined by one gold line; what joins two works is written beside the line.
    static func path(_ route: ShareRoute, images: [String: UIImage]) -> UIImage {
        let pad: CGFloat = 32, artWidth: CGFloat = 124, gap: CGFloat = 22, artHeight: CGFloat = 128, link: CGFloat = 54
        let textX = pad + artWidth + gap, textWidth = width - textX - pad
        let brass = UIColor(red: 0.659, green: 0.482, blue: 0.235, alpha: 1)
        let line = UIColor(red: 0.722, green: 0.529, blue: 0.239, alpha: 1)
        let first = route.works[0]
        let start = first.kind == .person || first.kind == .group ? first.title : "《" + first.title + "》"
        let header = attributed("从" + start + "出发", size: 17, color: ink.withAlphaComponent(0.6), serif: true, lineHeight: 1.3)
        let headerHeight = measure(header, width: width - pad * 2)
        let stations = route.works.map { work in
            let title = attributed(work.title, size: 25, color: ink, serif: true, weight: .bold, lineHeight: 1.2)
            let meta = attributed(Self.meta(work), size: 15.5, color: ink.withAlphaComponent(0.6), lineHeight: 1.3)
            let titleHeight = measure(title, width: textWidth), metaHeight = measure(meta, width: textWidth)
            return (title: title, meta: meta, titleHeight: titleHeight, metaHeight: metaHeight,
                    height: max(artHeight, titleHeight + 4 + metaHeight))
        }
        let footer: CGFloat = 58
        let top = pad + headerHeight + 18
        let body = stations.map(\.height).reduce(0, +) + CGFloat(stations.count - 1) * link
        let height = top + body + 24 + footer
        return render(size: CGSize(width: width, height: height)) { context in
            paper.setFill(); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            grain(size: CGSize(width: width, height: height), color: ink.withAlphaComponent(0.028), context: context)
            header.draw(in: CGRect(x: pad, y: pad, width: width - pad * 2, height: headerHeight))
            var y = top
            var drawn: [CGRect] = []
            var rows: [CGFloat] = []
            for (index, work) in route.works.enumerated() {
                let station = stations[index]
                let frame = CGRect(x: pad, y: y, width: artWidth, height: station.height)
                drawn.append(object(work, image: images[work.id], in: CGRect(x: frame.minX, y: frame.midY - artHeight / 2, width: artWidth, height: artHeight), context: context))
                let textTop = frame.midY - (station.titleHeight + 4 + station.metaHeight) / 2
                station.title.draw(in: CGRect(x: textX, y: textTop, width: textWidth, height: station.titleHeight))
                station.meta.draw(in: CGRect(x: textX, y: textTop + station.titleHeight + 4, width: textWidth, height: station.metaHeight))
                rows.append(frame.maxY)
                y = frame.maxY + link
            }
            let x = pad + artWidth / 2
            for index in 1..<route.works.count {
                let a = drawn[index - 1], b = drawn[index]
                context.saveGState(); context.setStrokeColor(line.cgColor); context.setLineWidth(2.6); context.setLineCap(.round)
                context.move(to: CGPoint(x: x, y: a.maxY + 5)); context.addLine(to: CGPoint(x: x, y: b.minY - 5)); context.strokePath()
                context.restoreGState()
                let label = attributed(route.connections[index - 1].label, size: 15.5, color: brass, weight: .semibold, lineHeight: 1.25)
                let labelHeight = measure(label, width: textWidth)
                label.draw(in: CGRect(x: textX, y: rows[index - 1] + (link - labelHeight) / 2, width: textWidth, height: labelHeight))
            }
            let footerTop = height - footer
            rule(y: footerTop, color: ink.withAlphaComponent(0.13), context: context, inset: pad)
            brand(at: CGPoint(x: pad, y: footerTop + 16), color: ink)
            text("fanwai.xyz", in: CGRect(x: width - pad - 120, y: footerTop + 20, width: 120, height: 18), size: 12, color: ink.withAlphaComponent(0.52), alignment: .right)
        }
    }
    /// What a work is, in the words the map uses: who made a song; the kind of anything else.
    static func meta(_ work: ShareWork) -> String {
        let creator = work.creator.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = work.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts: [String] = switch work.kind {
        case .song, .album: [creator, work.kindName]
        case .person, .group: [!detail.isEmpty && detail.count <= 12 ? detail : work.kindName]
        default: {
            // 「电影 · 2025」: the year when known, never 「电影 · 动画电影 · 2025」.
            let year = PrintedFace.year(in: detail)
            return [work.kindName, !year.isEmpty ? year : detail.count <= 12 ? detail : creator]
        }()
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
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

    // MARK: Structured story body & quote rendering (0.5.66)

    private enum PreparedStoryItem {
        case prose(text: NSAttributedString, height: CGFloat)
        case callout(primary: NSAttributedString, primaryH: CGFloat, secondary: NSAttributedString?, secondaryH: CGFloat, attribution: NSAttributedString?, attrH: CGFloat, lyric: Bool, boxHeight: CGFloat)
    }

    private struct PreparedStoryBody {
        let items: [PreparedStoryItem]
        let totalHeight: CGFloat
    }

    private static func prepareStoryBody(_ snapshot: StoryShareSnapshot, isPaper: Bool, color: UIColor, accent: UIColor, quoted: Bool) -> PreparedStoryBody {
        if quoted {
            let cleanExcerpt = snapshot.excerpt.trimmingCharacters(in: CharacterSet(charactersIn: "“”「」『』\"").union(.whitespacesAndNewlines))
            let bodySize: CGFloat = cleanExcerpt.count < 28 ? 21 : 18.5
            let quoteString = NSMutableAttributedString()
            let markFont = serifFont(size: bodySize + 1, weight: .semibold)
            let textFont = serifFont(size: bodySize, weight: .semibold)
            let pStyle = NSMutableParagraphStyle(); pStyle.lineBreakStrategy = []
            pStyle.minimumLineHeight = bodySize * 1.62; pStyle.maximumLineHeight = bodySize * 1.62
            quoteString.append(NSAttributedString(string: "“", attributes: [.font: markFont, .foregroundColor: accent, .paragraphStyle: pStyle]))
            quoteString.append(NSAttributedString(string: cleanExcerpt, attributes: [.font: textFont, .foregroundColor: color.withAlphaComponent(isPaper ? 0.96 : 0.98), .paragraphStyle: pStyle]))
            quoteString.append(NSAttributedString(string: "”", attributes: [.font: markFont, .foregroundColor: accent, .paragraphStyle: pStyle]))
            let primaryH = measure(quoteString, width: 360)

            let origRaw = (snapshot.original ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let origAttr = origRaw.isEmpty ? nil : attributed(origRaw, size: 14, color: color.withAlphaComponent(isPaper ? 0.72 : 0.76), mincho: true, lineHeight: 1.64)
            let origH = origAttr.map { measure($0, width: 360) } ?? 0

            let speakerParts = [snapshot.speaker, snapshot.quoteSource].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let speakerRaw = speakerParts.isEmpty ? "" : "— " + speakerParts.joined(separator: " · ")
            let speakerAttr = speakerRaw.isEmpty ? nil : attributed(speakerRaw, size: 12.5, color: accent, weight: .semibold, lineHeight: 1.35)
            let speakerH = speakerAttr.map { measure($0, width: 360) } ?? 0

            let innerH = primaryH + (origH > 0 ? 10 + origH : 0) + (speakerH > 0 ? 8 + speakerH : 0)
            let boxH = innerH + 26
            let item = PreparedStoryItem.callout(primary: quoteString, primaryH: primaryH, secondary: origAttr, secondaryH: origH, attribution: speakerAttr, attrH: speakerH, lyric: false, boxHeight: boxH)
            return PreparedStoryBody(items: [item], totalHeight: boxH)
        }

        let blocks: [StoryShareBlock] = snapshot.blocks.isEmpty
            ? snapshot.excerpt.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.map { .prose($0) }
            : snapshot.blocks

        let singleShortProse = blocks.count == 1 && snapshot.excerpt.count < 64
        let proseSize: CGFloat = singleShortProse ? 18.0 : 16.0
        var items: [PreparedStoryItem] = []
        for block in blocks {
            switch block {
            case .prose(let raw, let quotedRanges):
                let styled = styledProse(raw, quotedRanges: quotedRanges, size: proseSize, isPaper: isPaper, color: color, accent: accent)
                let h = measure(styled, width: 390)
                items.append(.prose(text: styled, height: h))
            case .quote(let text, let translation, let attribution, let isLyric):
                let primary = attributed(text, size: isLyric ? 15.0 : 14.5,
                                         color: isLyric ? UIColor(red: 0.16, green: 0.12, blue: 0.08, alpha: 1) : color.withAlphaComponent(isPaper ? 0.90 : 0.92),
                                         mincho: true, weight: isLyric ? .semibold : .regular, lineHeight: 1.65)
                let primaryH = measure(primary, width: 360)
                let secondary = translation.flatMap { $0.isEmpty ? nil : attributed($0, size: 13.0, color: isLyric ? UIColor(red: 0.42, green: 0.35, blue: 0.27, alpha: 1) : color.withAlphaComponent(0.68), lineHeight: 1.55) }
                let secondaryH = secondary.map { measure($0, width: 360) } ?? 0
                let attr = attribution.flatMap { $0.isEmpty ? nil : attributed($0, size: 12.0, color: accent, weight: .medium, lineHeight: 1.35) }
                let attrH = attr.map { measure($0, width: 360) } ?? 0
                let innerH = primaryH + (secondaryH > 0 ? 5 + secondaryH : 0) + (attrH > 0 ? 6 + attrH : 0)
                let boxH = innerH + 22
                items.append(.callout(primary: primary, primaryH: primaryH, secondary: secondary, secondaryH: secondaryH, attribution: attr, attrH: attrH, lyric: isLyric, boxHeight: boxH))
            }
        }
        let spacing: CGFloat = 12
        let total = items.reduce(CGFloat(0)) { acc, item in
            let h: CGFloat = switch item {
            case .prose(_, let ph): ph
            case .callout(_, _, _, _, _, _, _, let bh): bh
            }
            return acc + h
        } + CGFloat(max(0, items.count - 1)) * spacing
        return PreparedStoryBody(items: items, totalHeight: total)
    }

    private static func styledProse(_ text: String, quotedRanges: [NSRange], size: CGFloat, isPaper: Bool, color: UIColor, accent: UIColor) -> NSAttributedString {
        let baseFont = UIFont(name: "PingFangSC-Regular", size: size) ?? .systemFont(ofSize: size, weight: .regular)
        let quoteFont = serifFont(size: size + 0.5, weight: .semibold)
        let markFont = serifFont(size: size + 2.0, weight: .semibold)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakStrategy = []
        paragraph.minimumLineHeight = size * 1.80
        paragraph.maximumLineHeight = size * 1.80

        let out = NSMutableAttributedString(string: text, attributes: [
            .font: baseFont,
            .foregroundColor: color.withAlphaComponent(isPaper ? 0.74 : 0.76),
            .paragraphStyle: paragraph
        ])
        let ns = text as NSString
        var quoteSpans: [(inner: NSRange, openMark: NSRange?, closeMark: NSRange?)] = []

        for span in quotedRanges {
            let before = span.location - 1, after = NSMaxRange(span)
            let open = before >= 0 && "“「『\"".contains(ns.substring(with: NSRange(location: before, length: 1)))
            let close = after < ns.length && "”」』\"".contains(ns.substring(with: NSRange(location: after, length: 1)))
            quoteSpans.append((span, open ? NSRange(location: before, length: 1) : nil,
                               close ? NSRange(location: after, length: 1) : nil))
        }
        let quoteInk = isPaper
            ? UIColor(red: 0.07, green: 0.055, blue: 0.04, alpha: 1)
            : UIColor(red: 0.98, green: 0.96, blue: 0.93, alpha: 1)
        for span in quoteSpans {
            out.addAttributes([
                .font: quoteFont,
                .foregroundColor: quoteInk,
                .underlineStyle: NSUnderlineStyle([.single, .patternDot]).rawValue,
                .underlineColor: accent.withAlphaComponent(isPaper ? 0.85 : 0.90)
            ], range: span.inner)
            if let openMark = span.openMark {
                out.addAttributes([.font: markFont, .foregroundColor: accent], range: openMark)
            }
            if let closeMark = span.closeMark {
                out.addAttributes([.font: markFont, .foregroundColor: accent], range: closeMark)
            }
        }
        return out
    }

    private static func serifFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        if let songti = UIFont(name: weight == .regular ? "STSongti-SC-Regular" : "STSongti-SC-Bold", size: size) {
            return songti
        }
        let sys = UIFont.systemFont(ofSize: size, weight: weight)
        if let desc = sys.fontDescriptor.withDesign(.serif) { return UIFont(descriptor: desc, size: size) }
        return sys
    }

    private static func drawPreparedStoryBody(_ prepared: PreparedStoryBody, at startY: CGFloat, isPaper: Bool, accent: UIColor, context: CGContext) {
        var y = startY
        for item in prepared.items {
            switch item {
            case .prose(let text, let h):
                text.draw(in: CGRect(x: 30, y: y, width: 390, height: h))
                y += h + 12
            case .callout(let primary, let primaryH, let secondary, let secondaryH, let attribution, let attrH, let lyric, let boxHeight):
                let box = CGRect(x: 30, y: y, width: 390, height: boxHeight)
                if lyric {
                    UIColor(red: 0.93, green: 0.88, blue: 0.78, alpha: 1).setFill()
                    UIBezierPath(roundedRect: box, cornerRadius: 10).fill()
                } else {
                    accent.withAlphaComponent(isPaper ? 0.085 : 0.12).setFill()
                    UIBezierPath(roundedRect: box, byRoundingCorners: [.topRight, .bottomRight], cornerRadii: CGSize(width: 6, height: 6)).fill()
                    accent.withAlphaComponent(0.90).setFill()
                    UIBezierPath(roundedRect: CGRect(x: box.minX, y: box.minY, width: 2.5, height: box.height), cornerRadius: 1.25).fill()
                }
                let padTop: CGFloat = (boxHeight - (primaryH + (secondaryH > 0 ? 5 + secondaryH : 0) + (attrH > 0 ? 6 + attrH : 0))) / 2
                var cy = box.minY + padTop
                primary.draw(in: CGRect(x: 46, y: cy, width: 360, height: primaryH))
                cy += primaryH
                if let secondary, secondaryH > 0 {
                    cy += (lyric ? 5 : 10)
                    secondary.draw(in: CGRect(x: 46, y: cy, width: 360, height: secondaryH))
                    cy += secondaryH
                }
                if let attribution, attrH > 0 {
                    cy += (secondaryH > 0 ? 8 : 6)
                    attribution.draw(in: CGRect(x: 46, y: cy, width: 360, height: attrH))
                }
                y += boxHeight + 12
            }
        }
    }

    // MARK: REQ-1203 smoked-oak & track-spotlight stage (0.5.66)

    private static func stage(_ work: ShareWork, artwork: UIImage?, in context: CGContext) {
        let rect = CGRect(x: 0, y: 0, width: width, height: 274)
        context.saveGState(); context.clip(to: rect)
        let plates = ShopPlates.shared
        let zoom = ShopWorld.zoom
        let nowWorld = ShopWorld.nowRectInWorld
        let s = width / 402.0
        let cropTopNow: CGFloat = 65.0
        func mapWorld(_ w: CGRect) -> CGRect {
            let nx = (w.minX - nowWorld.minX) * zoom
            let ny = (w.minY - nowWorld.minY) * zoom - cropTopNow
            return CGRect(x: nx * s, y: ny * s, width: w.width * zoom * s, height: w.height * zoom * s)
        }
        let detailRect = mapWorld(ShopWorld.nowDetailRect)
        plates.worldImage("world/now-detail.jpg").draw(in: detailRect)
        plates.worldImage("world/stand-lamp@3x.png").draw(in: mapWorld(CGRect(x: 0, y: -130, width: 264, height: 470)), blendMode: .screen, alpha: 1)
        plates.worldImage("world/stand-lamp-detail.png").draw(in: detailRect, blendMode: .screen, alpha: 1.0)

        if work.kind.isMusic {
            let kit = mapWorld(ShopWorld.standKit)
            plates.worldImage("kit/stand-shadow.png").draw(in: kit)
            let discWorld = CGRect(x: 71.50, y: 121.05, width: 82.40, height: 82.26)
            let discShadow = mapWorld(discWorld.insetBy(dx: -5.54, dy: -5.54).offsetBy(dx: 1.25, dy: 2.08))
            plates.worldImage("kit/disc-shadow.png").draw(in: discShadow)
            plates.worldImage("kit/disc-playing.png").draw(in: mapWorld(discWorld))

            let labelRect = mapWorld(CGRect(x: 112.8 - 13.75, y: 162.5 - 13.75, width: 27.5, height: 27.5))
            context.saveGState()
            UIBezierPath(ovalIn: labelRect).addClip()
            drawStageCover(artwork, face: face(work), in: labelRect)
            UIColor.black.withAlphaComponent(0.20).setFill()
            context.fill(labelRect)
            context.restoreGState()
            // The spindle hole, as on the stand (0.5.70 (99)).
            let hole = labelRect.width * 0.047
            UIColor(white: 0.04, alpha: 1).setFill()
            context.fillEllipse(in: CGRect(x: labelRect.midX - hole / 2, y: labelRect.midY - hole / 2, width: hole, height: hole))

            let sleeveRect = mapWorld(CGRect(origin: ShopWorld.standOrigin, size: CGSize(width: ShopWorld.sleeve, height: ShopWorld.sleeveHeight)))
            context.saveGState()
            context.clip(to: sleeveRect)
            drawStageCover(artwork, face: face(work), in: sleeveRect)
            context.restoreGState()

            plates.worldImage("kit/stand-shade.png").draw(in: kit, blendMode: .multiply, alpha: 1.0)
            plates.worldImage("kit/stand-sheen.png").draw(in: kit, blendMode: .screen, alpha: ShopWorld.standSheenOpacity)
        } else {
            let standSlot = mapWorld(CGRect(x: 24, y: 120, width: 104, height: 82))
            object(work, image: artwork, in: standSlot, context: context)
        }

        let lipRect = mapWorld(CGRect(x: nowWorld.minX, y: 192, width: 402 / zoom, height: 32))
        plates.worldImage("world/lip@3x.png").draw(in: mapWorld(ShopWorld.lipLayer))
        plates.worldImage("world/lip-detail.png").draw(in: lipRect)
        context.restoreGState()
    }

    private static func drawStageCover(_ artwork: UIImage?, face: PrintedFace, in rect: CGRect) {
        if let artwork, artwork.size.width > 0, artwork.size.height > 0 {
            let k = max(rect.width / artwork.size.width, rect.height / artwork.size.height)
            let w = artwork.size.width * k, h = artwork.size.height * k
            artwork.draw(in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
        } else {
            PrintedCoverArt.face(face, size: rect.size).draw(in: rect)
        }
    }
    @discardableResult
    private static func object(_ work: ShareWork, image: UIImage?, in target: CGRect, context: CGContext) -> CGRect {
        let plates = ShopPlates.shared
        let sprite: UIImage
        if work.kind.isMusic, let m = plates.main("lp") {
            let crop = CGRect(x: 101, y: 218, width: 948, height: 667)
            sprite = raster(crop: crop) { ctx in drawSlots(m, folder: "lp", artwork: image, face: face(work), context: ctx) }
        } else {
            let kind = ShopStyle.objectKind(work.kind)
            guard let tile = plates.tile(kind), let item = tile.item else { return target }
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
            if image == nil, work.kind == .tv {
                sprite = PrintedCoverArt.boxSet(face(work), size: crop.size)
            } else {
                sprite = raster(crop: crop) { ctx in
                    drawArtwork(image, face: face(work), quad: q, circle: false)
                    plates.image("tiles/"+kind, item.file).draw(in: item.frame.rect)
                }
            }
        }
        let k = min(target.width/sprite.size.width, target.height/sprite.size.height)
        let size = CGSize(width: sprite.size.width*k, height: sprite.size.height*k)
        let rect = CGRect(x: target.midX-size.width/2, y: target.midY-size.height/2, width: size.width, height: size.height)
        context.saveGState(); context.setShadow(offset: CGSize(width: 1, height: 8), blur: 13, color: UIColor.black.withAlphaComponent(0.3).cgColor)
        sprite.draw(in: rect); context.restoreGState()
        return rect
    }
    private static func raster(crop: CGRect, draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        return UIGraphicsImageRenderer(size: crop.size, format: format).image { renderer in
            renderer.cgContext.translateBy(x: -crop.minX, y: -crop.minY); draw(renderer.cgContext)
        }
    }
    private static func face(_ work: ShareWork) -> PrintedFace {
        PrintedFace(seed: work.kind, title: work.title, creator: work.creator, detail: work.detail)
    }
    private static func drawSlots(_ layers: ShopMainLayers, folder: String, artwork: UIImage?, face: PrintedFace, context: CGContext) {
        for key in layers.order {
            guard let slot = layers.slots[key] else { continue }
            if let quad = slot.quadPoints { drawArtwork(artwork, face: face, quad: quad, circle: key == "disc") }
            if let over = slot.over, let frame = slot.frame { ShopPlates.shared.requiredImage(folder, over).draw(in: frame.rect) }
        }
    }
    private static func drawArtwork(_ artwork: UIImage?, face: PrintedFace, quad: [CGPoint], circle: Bool) {
        let bounds = quad.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let size = ShopHomography.size(quad)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { r in
            let box = CGRect(origin: .zero, size: size)
            if circle { UIBezierPath(ovalIn: box).addClip() }
            if let artwork, artwork.size.width > 0, artwork.size.height > 0 {
                let k = max(size.width/artwork.size.width, size.height/artwork.size.height)
                artwork.draw(in: CGRect(x: (size.width-artwork.size.width*k)/2, y: (size.height-artwork.size.height*k)/2, width: artwork.size.width*k, height: artwork.size.height*k))
            } else if circle {
                // A cover-less record's own label.
                UIColor(red: 200/255, green: 170/255, blue: 120/255, alpha: 1).setFill(); r.fill(box)
            } else {
                // 0.5.51 covers v4: the same stand-in the shop shows for this kind of work.
                PrintedCoverArt.face(face, size: size).draw(in: box)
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
    private static func attributed(_ string: String, size: CGFloat, color: UIColor, serif: Bool = false, mincho: Bool = false, weight: UIFont.Weight = .regular, lineHeight: CGFloat = 1.25, alignment: NSTextAlignment = .left) -> NSAttributedString {
        var font = UIFont.systemFont(ofSize: size, weight: weight)
        if mincho, let face = UIFont(name: "HiraMinProN-W3", size: size) { font = face }
        else if serif {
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
