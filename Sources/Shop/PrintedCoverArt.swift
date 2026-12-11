import SwiftUI
import UIKit

/// What a work without a picture is, as far as its stand-in cover needs to know.
struct PrintedFace: Hashable, Sendable {
    enum Kind: String, Sendable { case song, film, tv, manga, book, game, person, other, label }
    let kind: Kind
    let title: String
    var creator = ""
    /// Printed only when known: a film's year.
    var year = ""

    var key: String { [kind.rawValue, title, creator, year].joined(separator: "|") }

    init(kind: Kind, title: String, creator: String = "", year: String = "") {
        self.kind = kind; self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.creator = creator.trimmingCharacters(in: .whitespacesAndNewlines); self.year = year
    }
    init(seed: SeedGraph.Kind, title: String, creator: String = "", detail: String = "") {
        let kind: Kind = switch seed {
        case .song, .album: .song
        case .film, .video: .film
        case .tv: .tv
        case .manga: .manga
        case .book: .book
        case .game: .game
        case .person, .group: .person
        }
        self.init(kind: kind, title: title, creator: kind == .person ? "" : creator, year: Self.year(in: detail))
    }
    /// A shop object kind (cd, bd, game, book, person, lp, video) when that is all that is known.
    init(tile: String, title: String) {
        let kind: Kind = switch tile {
        case "cd", "lp": .song
        case "bd", "video": .film
        case "game": .game
        case "book": .book
        case "person": .person
        default: .other
        }
        self.init(kind: kind, title: title)
    }
    @MainActor static func of(_ work: Work, title: String? = nil) -> PrintedFace {
        let kind: Kind = switch DiscoveryPathPresentation.typeName(work) {
        case "歌曲", "专辑", "乐曲", "单曲": .song
        case "电影", "影像": .film
        case "剧集", "动画": .tv
        case "漫画": .manga
        case "书籍", "小说": .book
        case "游戏": .game
        case "创作者", "人物", "乐队": .person
        default: work.isSong || work.isMusicWork ? .song : .other
        }
        return PrintedFace(kind: kind, title: title ?? work.title, creator: kind == .person ? "" : work.creator, year: year(in: work.detail))
    }
    static func year(in detail: String) -> String {
        guard let range = detail.range(of: #"(19|20)\d{2}"#, options: .regularExpression) else { return "" }
        return String(detail[range])
    }
}

/// 0.5.51 (REQ-1201e covers v4, anson 12-01: 「如果不看这么小的字，完全分辨不出来是什么东西」): a cover-less work
/// still reads as its kind from its shape and print, at crate size. A song is a plain kraft sleeve with the
/// shop's typed sticker; a film a dark poster with its billing block; a series a box set; manga screentone
/// with a red obi; a book a cloth colour with an obi band; a game a case with the console band; a person a
/// silhouette. Nothing printed that is not known.
/// Not bound to the main actor (0.5.70): the drawing is Core Graphics and string drawing into its own bitmap, safe on
/// any thread, and a page shows several new faces at once — painted in a view's body they held the frame they first
/// appeared in (3–10 ms each on a phone-class core).
enum PrintedCoverArt {
    /// NSCache locks itself.
    nonisolated(unsafe) private static let faces: NSCache<NSString, UIImage> = { let cache = NSCache<NSString, UIImage>(); cache.countLimit = 240; return cache }()
    static func key(_ face: PrintedFace, size: CGSize) -> String {
        "\(face.key)|\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }
    /// The face that goes on an object's cover quad. Kept: a crate redraws its covers often.
    static func face(_ face: PrintedFace, size: CGSize) -> UIImage {
        let key = key(face, size: size) as NSString
        if let hit = faces.object(forKey: key) { return hit }
        let image = paint(face, size: size)
        faces.setObject(image, forKey: key)
        return image
    }
    /// The face if it was painted before; never paints.
    static func cached(_ face: PrintedFace, size: CGSize) -> UIImage? {
        faces.object(forKey: key(face, size: size) as NSString)
    }
    /// Paints off the calling thread and keeps the result.
    static func prepare(_ face: PrintedFace, size: CGSize) async -> UIImage {
        if let hit = cached(face, size: size) { return hit }
        return await Task.detached(priority: .userInitiated) { Self.face(face, size: size) }.value
    }
    private static func paint(_ face: PrintedFace, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let size = CGSize(width: max(8, size.width.rounded()), height: max(8, size.height.rounded()))
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            switch face.kind {
            case .song: kraft(face, size: size, context: context)
            case .film: poster(face, size: size, context: context)
            case .tv: poster(face, size: size, context: context, band: true)
            case .manga: manga(face, size: size, context: context)
            case .book: book(face, size: size, context: context)
            case .game: game(face, size: size, context: context)
            case .person: person(size: size, context: context)
            case .other: paper(face, size: size, context: context)
            case .label: label(size: size, context: context)
            }
        }
    }

    // MARK: Faces

    private static func kraft(_ face: PrintedFace, size: CGSize, context: CGContext) {
        let w = size.width, h = size.height
        UIColor(red: 178/255, green: 142/255, blue: 100/255, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: size))
        fibres(size: size, context: context, dark: UIColor(red: 0.42, green: 0.30, blue: 0.18, alpha: 0.10), light: UIColor(white: 1, alpha: 0.07), count: Int(w * h / 40))
        edgeShade(size: size, context: context, amount: 0.16)
        // Ring wear: the record's edge pressed into the paper from inside.
        let center = CGPoint(x: w * 0.5, y: h * 0.5), radius = w * 0.455
        context.saveGState()
        context.setStrokeColor(UIColor(white: 1, alpha: 0.13).cgColor); context.setLineWidth(max(1, w * 0.022))
        context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.setStrokeColor(UIColor(red: 0.3, green: 0.2, blue: 0.1, alpha: 0.08).cgColor); context.setLineWidth(max(1, w * 0.03))
        let inner = radius - w * 0.025
        context.strokeEllipse(in: CGRect(x: center.x - inner, y: center.y - inner, width: inner * 2, height: inner * 2))
        context.restoreGState()
        // The shop's typed sticker, slightly crooked.
        let sticker = CGSize(width: w * 0.48, height: h * 0.21)
        context.saveGState()
        context.translateBy(x: w * 0.48 + sticker.width / 2, y: h * 0.08 + sticker.height / 2)
        context.rotate(by: -3 * .pi / 180)
        let rect = CGRect(x: -sticker.width / 2, y: -sticker.height / 2, width: sticker.width, height: sticker.height)
        context.setShadow(offset: CGSize(width: 0.6, height: 1.2), blur: max(1, w * 0.012), color: UIColor.black.withAlphaComponent(0.3).cgColor)
        UIColor(red: 247/255, green: 243/255, blue: 234/255, alpha: 1).setFill(); context.fill(rect)
        context.setShadow(offset: .zero, blur: 0, color: nil)
        let inset = sticker.width * 0.07
        let titleFont = typed(face.title, size: sticker.height * 0.3)
        draw(face.title, font: titleFont, color: UIColor(red: 34/255, green: 30/255, blue: 26/255, alpha: 1),
             in: CGRect(x: rect.minX + inset, y: rect.minY + sticker.height * 0.12, width: sticker.width - inset * 1.6, height: sticker.height * 0.42))
        if !face.creator.isEmpty {
            draw(face.creator, font: typed(face.creator, size: sticker.height * 0.2), color: UIColor(red: 90/255, green: 80/255, blue: 70/255, alpha: 1),
                 in: CGRect(x: rect.minX + inset, y: rect.minY + sticker.height * 0.58, width: sticker.width - inset * 1.6, height: sticker.height * 0.32))
        }
        context.restoreGState()
    }

    private static func poster(_ face: PrintedFace, size: CGSize, context: CGContext, band: Bool = false,
                               palette: [UIColor] = PrintedCoverArt.posterTones) {
        let w = size.width, h = size.height
        let tone = palette[stableIndex(face.title, count: palette.count)]
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        tone.getRed(&r, green: &g, blue: &b, alpha: &a)
        let top = UIColor(red: min(1, r * 1.15 + 0.02), green: min(1, g * 1.15 + 0.02), blue: min(1, b * 1.15 + 0.02), alpha: 1)
        let bottom = UIColor(red: r * 0.25 + 0.02, green: g * 0.25 + 0.02, blue: b * 0.25 + 0.02, alpha: 1)
        linear(context, [top, bottom], from: .zero, to: CGPoint(x: 0, y: h))
        // A warm light across the upper half: the poster's image, kept abstract.
        radial(context, UIColor(red: 235/255, green: 196/255, blue: 140/255, alpha: 0.42), center: CGPoint(x: w * 0.55, y: h * 0.3), radius: w * 0.55)
        fibres(size: size, context: context, dark: UIColor(white: 0, alpha: 0.12), light: UIColor(white: 1, alpha: 0.05), count: Int(w * h / 60))
        var titleTop = h * 0.58
        if band {
            // A series' slipcase carries a printed band over the top.
            UIColor(red: 214/255, green: 206/255, blue: 192/255, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.07))
            titleTop = h * 0.5
        }
        let font = serif(face.title, size: w * 0.17, bold: false)
        let lines = wrap(face.title, font: font, width: w * 0.84, max: 2)
        var y = titleTop - CGFloat(lines.count) * font.lineHeight * 0.55
        for line in lines {
            drawCentered(line, font: font, color: UIColor(red: 244/255, green: 236/255, blue: 220/255, alpha: 1), y: y, width: w)
            y += font.lineHeight * 1.02
        }
        // The billing block: tight rows of small print under a poster.
        var seed = UInt64(truncatingIfNeeded: face.title.unicodeScalars.reduce(5381) { ($0 << 5) &+ $0 &+ Int($1.value) })
        UIColor(red: 190/255, green: 182/255, blue: 168/255, alpha: 0.9).setFill()
        for row in 0..<4 {
            let yy = h * 0.80 + CGFloat(row) * h * 0.03
            var x = w * 0.1
            while x < w * 0.9 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let segment = w * (0.02 + 0.05 * CGFloat((seed >> 33) % 1000) / 1000)
                context.fill(CGRect(x: x, y: yy, width: min(segment, w * 0.9 - x), height: max(1, h * 0.011)))
                x += segment + w * 0.012
            }
        }
        if !face.year.isEmpty {
            let font = UIFont(name: "DINCondensed-Bold", size: h * 0.045) ?? .systemFont(ofSize: h * 0.045, weight: .semibold)
            drawCentered(face.year, font: font, color: UIColor(red: 170/255, green: 162/255, blue: 150/255, alpha: 1), y: h * 0.925, width: w)
        }
    }

    private static func manga(_ face: PrintedFace, size: CGSize, context: CGContext) {
        let w = size.width, h = size.height
        let paper = UIColor(red: 245/255, green: 240/255, blue: 230/255, alpha: 1), ink = UIColor(red: 0.06, green: 0.05, blue: 0.04, alpha: 1)
        paper.setFill(); context.fill(CGRect(origin: .zero, size: size))
        // Screentone, heavier at the top left, fading toward the title column.
        let step = max(3, w * 0.045), top = h * 0.70
        UIColor(red: 28/255, green: 24/255, blue: 20/255, alpha: 1).setFill()
        var yy: CGFloat = 0
        while yy < top {
            var xx: CGFloat = 0
            while xx < w * 0.66 {
                let r = step * 0.38 * (1 - yy / top * 0.75) * (1 - xx / (w * 0.66) * 0.3)
                if r > 0.2 { context.fillEllipse(in: CGRect(x: xx + step / 2 - r, y: yy + step / 2 - r, width: r * 2, height: r * 2)) }
                xx += step
            }
            yy += step
        }
        // The title, set vertically on the right.
        let font = serif(face.title, size: w * 0.13, bold: false)
        var column = w * 0.8, y = h * 0.05, columns = 0
        for character in face.title where !character.isWhitespace {
            if y + font.pointSize > top - h * 0.02 {
                columns += 1; column -= font.pointSize * 1.08; y = h * 0.05
                if columns > 1 { break }
            }
            draw(String(character), font: font, color: ink, in: CGRect(x: column, y: y, width: font.pointSize * 1.1, height: font.lineHeight))
            y += font.pointSize * 1.02
        }
        // The first volume: the series is shown by its volume 1 (0.5.49 cover rule).
        let r = w * 0.1
        ink.setFill(); context.fillEllipse(in: CGRect(x: w * 0.06, y: h * 0.04, width: r * 2, height: r * 2))
        let vol = UIFont.systemFont(ofSize: r * 1.15, weight: .heavy)
        drawCentered("1", font: vol, color: .white, y: h * 0.04 + r - vol.lineHeight / 2, width: r * 2, x: w * 0.06)
        // The red obi.
        UIColor(red: 214/255, green: 64/255, blue: 46/255, alpha: 1).setFill()
        context.fill(CGRect(x: 0, y: top, width: w, height: h - top))
        let kana = isKana(face.title)
        draw(kana ? "第1巻" : "第1卷", font: .systemFont(ofSize: w * 0.09, weight: .heavy), color: .white,
             in: CGRect(x: w * 0.07, y: top + (h - top) * 0.16, width: w * 0.8, height: w * 0.12))
        draw("漫画", font: .systemFont(ofSize: w * 0.055, weight: .regular), color: UIColor(red: 1, green: 0.88, blue: 0.84, alpha: 1),
             in: CGRect(x: w * 0.07, y: top + (h - top) * 0.58, width: w * 0.8, height: w * 0.08))
    }

    private static func book(_ face: PrintedFace, size: CGSize, context: CGContext) {
        let w = size.width, h = size.height
        let tones = [UIColor(red: 86/255, green: 42/255, blue: 40/255, alpha: 1), UIColor(red: 40/255, green: 58/255, blue: 86/255, alpha: 1),
                     UIColor(red: 46/255, green: 70/255, blue: 54/255, alpha: 1)]
        let cloth = tones[stableIndex(face.title, count: tones.count)]
        cloth.setFill(); context.fill(CGRect(origin: .zero, size: size))
        fibres(size: size, context: context, dark: UIColor(white: 0, alpha: 0.1), light: UIColor(white: 1, alpha: 0.05), count: Int(w * h / 50))
        let cream = UIColor(red: 238/255, green: 226/255, blue: 200/255, alpha: 1)
        let font = serif(face.title, size: w * 0.14, bold: false)
        let lines = wrap(face.title, font: font, width: w * 0.8, max: 3)
        var y = h * 0.16
        for line in lines { drawCentered(line, font: font, color: cream, y: y, width: w); y += font.lineHeight * 1.05 }
        if !face.creator.isEmpty {
            drawCentered(face.creator, font: serif(face.creator, size: w * 0.07, bold: false),
                         color: UIColor(red: 214/255, green: 200/255, blue: 172/255, alpha: 1), y: y + h * 0.03, width: w)
        }
        // The obi band.
        let band = h * 0.74
        UIColor(red: 236/255, green: 228/255, blue: 212/255, alpha: 1).setFill()
        context.fill(CGRect(x: 0, y: band, width: w, height: h - band))
        if !face.creator.isEmpty {
            draw(face.creator + " 著", font: .systemFont(ofSize: w * 0.065, weight: .semibold), color: cloth,
                 in: CGRect(x: w * 0.08, y: band + (h - band) * 0.26, width: w * 0.86, height: w * 0.1))
        }
    }

    private static func game(_ face: PrintedFace, size: CGSize, context: CGContext) {
        let w = size.width, h = size.height
        let tones = [UIColor(red: 24/255, green: 30/255, blue: 64/255, alpha: 1), UIColor(red: 52/255, green: 22/255, blue: 60/255, alpha: 1),
                     UIColor(red: 16/255, green: 46/255, blue: 58/255, alpha: 1)]
        poster(PrintedFace(kind: .film, title: ""), size: size, context: context, palette: [tones[stableIndex(face.title, count: tones.count)]])
        // The console band across the top, with a plain game-pad mark (no brand, no rating).
        UIColor(red: 236/255, green: 236/255, blue: 236/255, alpha: 1).setFill()
        context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.1))
        pad(context, center: CGPoint(x: w * 0.16, y: h * 0.05), size: h * 0.042)
        UIColor(white: 0.03, alpha: 0.82).setFill(); context.fill(CGRect(x: 0, y: h * 0.74, width: w, height: h * 0.26))
        // The title as a logo over the art.
        let font = sans(face.title, size: w * 0.15)
        let lines = wrap(face.title, font: font, width: w * 0.86, max: 2)
        var y = h * 0.2
        for line in lines {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white,
                .strokeColor: UIColor(red: 14/255, green: 18/255, blue: 40/255, alpha: 1), .strokeWidth: -4]
            let text = NSAttributedString(string: line, attributes: attributes)
            text.draw(at: CGPoint(x: (w - text.size().width) / 2, y: y))
            y += font.lineHeight * 1.05
        }
    }

    private static func person(size: CGSize, context: CGContext) {
        let w = size.width, h = size.height
        linear(context, [UIColor(red: 0.36, green: 0.34, blue: 0.31, alpha: 1), UIColor(red: 0.24, green: 0.22, blue: 0.20, alpha: 1)],
               from: .zero, to: CGPoint(x: w, y: h))
        let figure = UIColor(red: 150/255, green: 142/255, blue: 132/255, alpha: 1)
        figure.setFill()
        context.fillEllipse(in: CGRect(x: w * 0.33, y: h * 0.18, width: w * 0.34, height: h * 0.34))
        UIBezierPath(roundedRect: CGRect(x: w * 0.14, y: h * 0.56, width: w * 0.72, height: h * 0.64), cornerRadius: w * 0.3).fill()
        fibres(size: size, context: context, dark: UIColor(white: 0, alpha: 0.08), light: UIColor(white: 1, alpha: 0.05), count: Int(w * h / 70))
    }

    /// A cover-less record's own label: plain stock with the pressing rings, nothing printed on it.
    private static func label(size: CGSize, context: CGContext) {
        UIColor(red: 200/255, green: 170/255, blue: 120/255, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: size))
        context.setStrokeColor(UIColor(red: 0.35, green: 0.25, blue: 0.12, alpha: 0.18).cgColor); context.setLineWidth(max(0.6, size.width * 0.006))
        for f in [0.30, 0.42] as [CGFloat] {
            let r = size.width * f
            context.strokeEllipse(in: CGRect(x: size.width / 2 - r, y: size.height / 2 - r, width: r * 2, height: r * 2))
        }
    }
    private static func paper(_ face: PrintedFace, size: CGSize, context: CGContext) {
        let w = size.width, h = size.height
        UIColor(red: 0.914, green: 0.886, blue: 0.824, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: size))
        fibres(size: size, context: context, dark: UIColor(white: 0.12, alpha: 0.12), light: UIColor(white: 1, alpha: 0.12), count: Int(w * h / 60))
        let font = UIFont.systemFont(ofSize: h * 0.11, weight: .semibold)
        let lines = wrap(face.title, font: font, width: w * 0.84, max: 3)
        var y = h / 2 - CGFloat(lines.count) * font.lineHeight / 2
        for line in lines { drawCentered(line, font: font, color: UIColor(red: 0.122, green: 0.102, blue: 0.078, alpha: 1), y: y, width: w); y += font.lineHeight }
    }

    // MARK: A series as a box set

    /// A drama box set seen a little from above: a thick slipcase whose open top shows the discs' spines,
    /// lit like the shop's Blu-ray. Fills `size` (the Blu-ray sprite's own frame) so layouts do not move.
    static func boxSet(_ face: PrintedFace, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            let depth = size.width * 0.16
            let front = CGRect(x: size.width * 0.02, y: depth * 0.78 + size.height * 0.02,
                               width: size.width * 0.96 - depth * 0.55, height: size.height * 0.96 - depth * 0.78)
            let lift = CGPoint(x: depth * 0.55, y: -depth * 0.78)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 2, height: size.height * 0.02), blur: size.width * 0.05, color: UIColor.black.withAlphaComponent(0.45).cgColor)
            UIColor(red: 0.11, green: 0.13, blue: 0.16, alpha: 1).setFill()
            let outline = UIBezierPath()
            outline.move(to: CGPoint(x: front.minX, y: front.minY))
            outline.addLine(to: CGPoint(x: front.minX + lift.x, y: front.minY + lift.y))
            outline.addLine(to: CGPoint(x: front.maxX + lift.x, y: front.minY + lift.y))
            outline.addLine(to: CGPoint(x: front.maxX + lift.x, y: front.maxY + lift.y))
            outline.addLine(to: CGPoint(x: front.maxX, y: front.maxY))
            outline.addLine(to: CGPoint(x: front.minX, y: front.maxY))
            outline.close(); outline.fill()
            context.restoreGState()
            // The open top: the cases' spines lined up.
            let topFace = UIBezierPath()
            topFace.move(to: CGPoint(x: front.minX, y: front.minY)); topFace.addLine(to: CGPoint(x: front.maxX, y: front.minY))
            topFace.addLine(to: CGPoint(x: front.maxX + lift.x, y: front.minY + lift.y)); topFace.addLine(to: CGPoint(x: front.minX + lift.x, y: front.minY + lift.y))
            topFace.close(); UIColor(red: 190/255, green: 182/255, blue: 168/255, alpha: 1).setFill(); topFace.fill()
            let spines = [UIColor(red: 46/255, green: 70/255, blue: 104/255, alpha: 1), UIColor(red: 52/255, green: 78/255, blue: 112/255, alpha: 1),
                          UIColor(red: 44/255, green: 66/255, blue: 98/255, alpha: 1), UIColor(red: 50/255, green: 74/255, blue: 108/255, alpha: 1),
                          UIColor(red: 48/255, green: 72/255, blue: 102/255, alpha: 1)]
            for (index, color) in spines.enumerated() {
                let a = front.minX + front.width * CGFloat(index) / 5 + front.width * 0.012
                let b = front.minX + front.width * CGFloat(index + 1) / 5 - front.width * 0.012
                let spine = UIBezierPath()
                spine.move(to: CGPoint(x: a, y: front.minY - 1)); spine.addLine(to: CGPoint(x: b, y: front.minY - 1))
                spine.addLine(to: CGPoint(x: b + lift.x * 0.9, y: front.minY + lift.y * 0.92)); spine.addLine(to: CGPoint(x: a + lift.x * 0.9, y: front.minY + lift.y * 0.92))
                spine.close(); color.setFill(); spine.fill()
            }
            // The side in shade.
            let side = UIBezierPath()
            side.move(to: CGPoint(x: front.maxX, y: front.minY)); side.addLine(to: CGPoint(x: front.maxX + lift.x, y: front.minY + lift.y))
            side.addLine(to: CGPoint(x: front.maxX + lift.x, y: front.maxY + lift.y)); side.addLine(to: CGPoint(x: front.maxX, y: front.maxY))
            side.close(); UIColor(red: 28/255, green: 34/255, blue: 42/255, alpha: 1).setFill(); side.fill()
            // The front: the series' poster with the slipcase band.
            let poster = Self.face(PrintedFace(kind: .tv, title: face.title, year: face.year), size: front.size)
            poster.draw(in: front)
            // Light from above, as on the shop plate; a hairline catching it along the top edge.
            linear(context, [UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0.22)], from: CGPoint(x: 0, y: front.minY), to: CGPoint(x: 0, y: front.maxY), clip: front)
            UIColor(white: 1, alpha: 0.25).setFill(); context.fill(CGRect(x: front.minX, y: front.minY, width: front.width, height: max(0.5, size.height * 0.003)))
        }
    }

    // MARK: Print helpers

    nonisolated(unsafe) static let posterTones = [UIColor(red: 38/255, green: 54/255, blue: 72/255, alpha: 1), UIColor(red: 70/255, green: 34/255, blue: 30/255, alpha: 1),
                              UIColor(red: 34/255, green: 58/255, blue: 50/255, alpha: 1), UIColor(red: 60/255, green: 46/255, blue: 26/255, alpha: 1)]

    private static func stableIndex(_ text: String, count: Int) -> Int {
        guard count > 1 else { return 0 }
        let hash = text.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        return Int(hash % UInt64(count))
    }
    private static func isKana(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
    }
    private static func isWide(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value >= 0x2E80 }
    }
    private static func serif(_ text: String, size: CGFloat, bold: Bool) -> UIFont {
        let name = isKana(text) ? (bold ? "HiraMinProN-W6" : "HiraMinProN-W3") : (bold ? "STSongti-SC-Bold" : "STSongti-SC-Regular")
        return UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }
    private static func sans(_ text: String, size: CGFloat) -> UIFont {
        if isKana(text), let font = UIFont(name: "HiraginoSans-W8", size: size) ?? UIFont(name: "HiraginoSans-W7", size: size) { return font }
        return .systemFont(ofSize: size, weight: .heavy)
    }
    /// The shop's label maker: a typewriter face for Latin, the serif for CJK.
    private static func typed(_ text: String, size: CGFloat) -> UIFont {
        isWide(text) ? serif(text, size: size, bold: false) : UIFont(name: "AmericanTypewriter", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }
    private static func wrap(_ text: String, font: UIFont, width: CGFloat, max: Int) -> [String] {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        var lines: [String] = [], current = ""
        for character in text {
            let next = current + String(character)
            if (next as NSString).size(withAttributes: attributes).width > width, !current.isEmpty {
                lines.append(current.trimmingCharacters(in: .whitespaces)); current = String(character)
            } else { current = next }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { lines.append(current.trimmingCharacters(in: .whitespaces)) }
        if lines.count > max {
            lines = Array(lines.prefix(max))
            lines[max - 1] = String(lines[max - 1].dropLast()) + "…"
        }
        return lines
    }
    private static func draw(_ text: String, font: UIFont, color: UIColor, in rect: CGRect) {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph], context: nil)
    }
    private static func drawCentered(_ text: String, font: UIFont, color: UIColor, y: CGFloat, width: CGFloat, x: CGFloat = 0) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let measured = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: CGPoint(x: x + (width - measured.width) / 2, y: y), withAttributes: attributes)
    }
    private static func linear(_ context: CGContext, _ colors: [UIColor], from: CGPoint, to: CGPoint, clip: CGRect? = nil) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: nil) else { return }
        context.saveGState(); if let clip { context.clip(to: clip) }
        context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }
    private static func radial(_ context: CGContext, _ color: UIColor, center: CGPoint, radius: CGFloat) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1]) else { return }
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }
    private static func edgeShade(size: CGSize, context: CGContext, amount: CGFloat) {
        let band = size.width * 0.12
        let shade = UIColor(white: 0, alpha: amount)
        linear(context, [shade, shade.withAlphaComponent(0)], from: .zero, to: CGPoint(x: band, y: 0), clip: CGRect(x: 0, y: 0, width: band, height: size.height))
        linear(context, [shade, shade.withAlphaComponent(0)], from: CGPoint(x: size.width, y: 0), to: CGPoint(x: size.width - band, y: 0), clip: CGRect(x: size.width - band, y: 0, width: band, height: size.height))
        linear(context, [shade, shade.withAlphaComponent(0)], from: .zero, to: CGPoint(x: 0, y: band), clip: CGRect(x: 0, y: 0, width: size.width, height: band))
        linear(context, [shade, shade.withAlphaComponent(0)], from: CGPoint(x: 0, y: size.height), to: CGPoint(x: 0, y: size.height - band), clip: CGRect(x: 0, y: size.height - band, width: size.width, height: band))
    }
    /// Paper fibre: short strokes, placed the same way every time.
    private static func fibres(size: CGSize, context: CGContext, dark: UIColor, light: UIColor, count: Int) {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 33) % 10_000) / 10_000 }
        for index in 0..<min(count, 6000) {
            (index % 3 == 0 ? light : dark).setFill()
            context.fill(CGRect(x: next() * size.width, y: next() * size.height, width: 0.6 + next() * 1.6, height: 0.4 + next() * 0.5))
        }
    }
    /// A plain game-pad mark: the sign on a console box's top band, no brand.
    private static func pad(_ context: CGContext, center: CGPoint, size s: CGFloat) {
        UIColor(white: 0.16, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: center.x - s, y: center.y - s * 0.45, width: s * 2, height: s * 0.95), cornerRadius: s * 0.45).fill()
        let k = s * 0.14
        UIColor(red: 236/255, green: 236/255, blue: 236/255, alpha: 1).setFill()
        context.fill(CGRect(x: center.x - s * 0.62 - k, y: center.y - k * 0.35, width: k * 2, height: k * 0.7))
        context.fill(CGRect(x: center.x - s * 0.62 - k * 0.35, y: center.y - k, width: k * 0.7, height: k * 2))
        for (dx, dy) in [(0.5, -0.12), (0.68, 0.08)] {
            context.fillEllipse(in: CGRect(x: center.x + s * dx - k * 0.6, y: center.y + s * dy - k * 0.6, width: k * 1.2, height: k * 1.2))
        }
    }
}

/// A stand-in cover on its stock: shown at once if it was painted before, otherwise painted off the main thread and
/// faded in (0.5.70). The stock underneath is the caller's, so nothing is blank while it waits.
struct PrintedFaceImage: View {
    let face: PrintedFace
    /// The size it is painted at, in pixels.
    let pixels: CGSize
    @State private var painted: (key: String, image: UIImage)?
    var body: some View {
        let key = PrintedCoverArt.key(face, size: pixels)
        let image = painted?.key == key ? painted?.image : PrintedCoverArt.cached(face, size: pixels)
        ZStack {
            if let image {
                Image(uiImage: image).resizable().interpolation(.high).transition(.opacity)
            }
        }
        .task(id: key) {
            guard pixels.width > 1, pixels.height > 1 else { return }
            // Held here once found: the cache may let it go while the view is still showing it.
            if let hit = PrintedCoverArt.cached(face, size: pixels) { painted = (key, hit); return }
            let image = await PrintedCoverArt.prepare(face, size: pixels)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { painted = (key, image) }
        }
    }
}
