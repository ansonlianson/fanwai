// ShopWorld.swift — constants and camera math for the 番外 shop wall (REQ-1203 final: smoked oak, track spots).
// Reference for Codex. Every number here is decided; do not tune by eye.
// Coordinates are world points (pt): u → right, v → down. On 唱片墙 (camera scale 1) the 402 pt wide world fills the phone.
// The executable answer for every number is handoff/reference/stage.js.

import SwiftUI

struct ShopWorld {
    // MARK: camera
    static let zoom: CGFloat = 207.0 / 86.0                  // 此刻 scale K
    static let standOrigin = CGPoint(x: 24, y: 118)          // the record on the stand: top-left, world
    static let standOnNow = CGPoint(x: 37, y: 87)            // the same point on the 此刻 screen
    static var nowRectInWorld: CGRect {                      // what the 此刻 camera shows (402×874 screen)
        CGRect(x: standOrigin.x - standOnNow.x / zoom, y: standOrigin.y - standOnNow.y / zoom, width: 402 / zoom, height: 874 / zoom)
    }

    // MARK: records
    static let sleeve: CGFloat = 86                          // sleeve width
    static let sleeveHeight: CGFloat = 86 * CGFloat(cos(12.0 * Double.pi / 180))   // 84.12 (leans back 12°)
    static let discCenter = CGPoint(x: 112.5, y: 162)
    static let discLabelDiameter: CGFloat = 27.4
    static let stripFirstX: CGFloat = 182                    // first 最近听过 sleeve (the record before the one playing)
    static let stripStep: CGFloat = 98                       // sleeve + 12 pt; snap scrolling to this
    static let stripTop: CGFloat = 118
    static let stripClipX: CGFloat = 170                     // 最近听过 is clipped left of this x (gap between the two ledges)
    static func stripX(_ i: Int) -> CGFloat { stripFirstX + CGFloat(i) * stripStep }
    static let endPlateSize = CGSize(width: 44, height: 48)  // after the last sleeve: (stripX(n) + 6, 138)

    // MARK: shelf
    static let lipLayer = CGRect(x: 0, y: 192, width: 402, height: 32)         // lip@3x.png; lip-detail.png at x = nowRectInWorld.minX, width 402/zoom
    static let shelfBottom: CGFloat = 214                    // the 此刻 reading shadow starts here

    // MARK: collection (fixed salon grid of records on brass hooks)
    static let columnX: [CGFloat] = [40, 155, 270]
    static let columnOffset: [CGFloat] = [0, 38, 15]
    static let firstRow: CGFloat = 272, rowStep: CGFloat = 120, piece: CGFloat = 92
    static let pieceHeight: CGFloat = 92 * CGFloat(cos(6.0 * Double.pi / 180))       // 91.5 (leans back 6°)
    static func pieceOrigin(_ index: Int) -> CGPoint {
        let c = index % 3, r = index / 3
        return CGPoint(x: columnX[c], y: firstRow + CGFloat(r) * rowStep + columnOffset[c])
    }
    static let filterButtonCenter = CGPoint(x: 345, y: 251)  // 收藏 trail filter (native glass circle, 34 pt)

    // MARK: album stacks (REQ-1208): the other songs of an album hang as sleeves behind its record
    static let stackTilt: [Double] = [1.2, -0.8]
    static let stackBrightness: [Double] = [0.58, 0.46]
    static let stackBlur: [CGFloat] = [1.2, 2.0]
    static let wallStackStep = CGSize(width: 4, height: 3)
    static let shelfStackStep = CGSize(width: -5, height: -3)

    /// Use the same bottom-centre pivot for the sleeve, its shadow and the spotlight mask.
    static func stackTransform(_ rect: CGRect, sleeve: Int, step: CGSize) -> CGAffineTransform {
        let layer = CGFloat(sleeve + 1)
        return CGAffineTransform(translationX: rect.midX + step.width * layer, y: rect.maxY + step.height * layer)
            .rotated(by: stackTilt[sleeve] * .pi / 180)
            .translatedBy(x: -rect.midX, y: -rect.maxY)
    }

    // MARK: plates and light maps (same layout)
    static let wallTopRect = CGRect(x: 0, y: -130, width: 402, height: 890)   // wall-top.jpg 1206×2670, light-top.jpg 603×1335
    static let tileTop: CGFloat = 720, tileHeight: CGFloat = 520, tileFade: CGFloat = 40
    /// How far the boards continue below the collection's last row (bottom inset under the dock + the scroll bounce).
    static let wallRunOn: CGFloat = 1300
    // wall-tile.jpg 1206×1560 and light-tile.jpg 603×780: repeat every 520 pt from v = 720 to the end of the collection;
    // only the first wall tile is masked (alpha 0 → 1 over its top 40 pt). The light tile needs no mask.
    static var nowDetailRect: CGRect { CGRect(x: nowRectInWorld.minX, y: nowRectInWorld.minY, width: 402 / zoom, height: 1100 / (3 * zoom)) }

    // MARK: kits (rects relative to the object's top-left unless noted)
    static let sleeveShadowKit = CGRect(x: -12, y: -12, width: 794 / (3 * zoom), height: 780 / (3 * zoom))
    static let standKit = CGRect(x: 12, y: 106, width: 1069 / (3 * zoom), height: 780 / (3 * zoom))   // absolute: stand-*.png, disc.png
    static let standSheenOpacity: CGFloat = 0.06
    static let pieceKit = CGRect(x: -46, y: -46, width: 184, height: 208)    // piece-shadow.png, piece-hardware.png (hooks, drawn above the cover)
    static let veilColor = Color(red: 11.0 / 255, green: 8.0 / 255, blue: 6.0 / 255)
}

// MARK: - camera (e: 0 = 此刻, 1 = 唱片墙)

struct WorldCamera {
    /// Scale is interpolated in log space; the stand record travels on a straight line between its two screen positions.
    static func transform(e: CGFloat, wallScroll: CGFloat) -> CGAffineTransform {
        let s = exp(log(ShopWorld.zoom) * (1 - e))
        let fw = ShopWorld.standOrigin, fn = ShopWorld.standOnNow
        let fx = fn.x + (fw.x - fn.x) * e
        let fy = fn.y + (fw.y - wallScroll - fn.y) * e
        return CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: fx - s * fw.x, ty: fy - s * fw.y)
    }
    static func scale(e: CGFloat) -> CGFloat { exp(log(ShopWorld.zoom) * (1 - e)) }
}

func smoothstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t)
}

/// Everything that depends on the camera, from three values. `c` = 线索 paper (0…1), `p2` = 线索 level push (0…1).
struct ShopLayerState {
    let e: CGFloat, c: CGFloat, p2: CGFloat
    var nowDetailOpacity: CGFloat { smoothstep(1.25, 1.75, WorldCamera.scale(e: e)) }       // also lip-detail.png
    // The veil lifts while the camera pulls back, so the wall comes through as the page leaves (anson 12-03 「切换还是很
    // 突兀」). It used to stay whole until e = 0.42, after the page's words had gone: the middle of every switch was a
    // black slab over the wall, which then appeared at once.
    var veilOpacity: CGFloat { 1 - smoothstep(0.06, 0.66, e) }                                // world-anchored at shelfBottom
    var filterOpacity: CGFloat { smoothstep(0.7, 1, e) }
    var nowTextOpacity: CGFloat { (1 - smoothstep(0, 0.42, e)) * (1 - smoothstep(0, 0.35, c)) }
    var nowTextOffset: CGFloat { 16 * e }
    var crateOffset: CGFloat { 320 * e + 260 * c }
    var crateOpacity: CGFloat { (1 - smoothstep(0.65, 1, e)) * (1 - smoothstep(0.4, 1, c)) }
    var paperTop: CGFloat { 874 + (318 - 874) * c }                                       // screen y of the 线索 paper
    var dockOffset: CGFloat { 120 * c }
    var dockOpacity: CGFloat { 1 - smoothstep(0, 0.35, c) }
    var backOpacity: CGFloat { smoothstep(0.3, 1, c) }
    var trailOpacity: CGFloat { smoothstep(0.2, 1, p2) }                                  // the crumb thread (level ≥ 2)
    // level push: the old object slides left along the shelf, the new one rises onto the stand
    var oldObjectX: CGFloat { -150 * p2 }
    var oldObjectOpacity: CGFloat { 1 - smoothstep(0.1, 0.7, p2) }
    var newObjectOpacity: CGFloat { smoothstep(0.25, 0.8, p2) }
    var newObjectY: CGFloat { (1 - p2) * 40 }
    var oldPageX: CGFloat { -402 * p2 }
    var newPageX: CGFloat { 402 * (1 - p2) }
}

// MARK: - springs (Apple: duration + bounce; retargeting keeps velocity)
enum ShopMotion {
    static let camera = Animation.smooth(duration: 0.5)              // e, wallScroll (stand off-screen), c, p2
    static let symbols = Animation.smooth(duration: 0.3)             // top-right icon replace, second slot +0.05 s
    static let tabPill = Animation.spring(duration: 0.38, bounce: 0.18)
    static let reduceMotion = Animation.easeInOut(duration: 0.25)   // cross-fade instead of the camera
}

// MARK: - 线索 paper tokens
enum CluePaper {
    static let paper = Color(red: 0xEE / 255.0, green: 0xEB / 255.0, blue: 0xE5 / 255.0)   // + clue-paper.jpg tiled every 402 pt
    static let ink = Color(red: 0x1E / 255.0, green: 0x1B / 255.0, blue: 0x18 / 255.0)
    static let ink2 = Color(red: 0x6E / 255.0, green: 0x67 / 255.0, blue: 0x5F / 255.0)
    static let accent = Color(red: 0x8C / 255.0, green: 0x66 / 255.0, blue: 0x30 / 255.0)  // brass ink
    static let rule = Color(red: 0xD5 / 255.0, green: 0xCE / 255.0, blue: 0xC3 / 255.0)
    static let thread = Color(red: 0xEA / 255.0, green: 0xD3 / 255.0, blue: 0xA2 / 255.0) // crumb thread over the wood
}
