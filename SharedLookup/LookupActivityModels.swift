import Foundation
import SwiftUI
import ActivityKit
import AppIntents

struct LookupActivityAttributes: ActivityAttributes, Sendable {
    struct ContentState: Codable, Hashable, Sendable {
        /// 0 = 找资料, 1 = 核对, 2 = 整理, 3 = 查好了
        var phase: Int
        var phaseStartedAt: Date = Date()
        /// running · saved · paused (background time ran out; continues when 番外 is opened) · failed · stopped
        var state: String = "running"
        // R3 (0.5.48). Optional so older payloads still decode.
        /// The step really taken last: 「搜了 2 次」「读到第 2 页 · natalie.mu」「核对 6 个名字 · 第 4 个」.
        var step: String? = nil
        /// Real steps so far (searches + pages read + names checked): the record turns 45° per step.
        var turns: Int? = nil
        /// When the lookup began: the island's clock counts from here.
        var startedAt: Date? = nil
        /// The story's first sentence once saved.
        var teaser: String? = nil
        /// Related works found.
        var found: Int? = nil
    }
    /// "A" = 黑胶抽屉 · 发光三阶胶囊
    /// "B" = 同心橱窗 · 右置大封面
    var jobID: String
    var style: String
    var trackTitle: String
    var artist: String
    var album: String
    var artworkFile: String? = nil
}

enum WWDCIslandPalette {
    static let paper = Color(red: 0.96, green: 0.94, blue: 0.89)
    static let secondary = Color(red: 0.72, green: 0.69, blue: 0.64)
    static let muted = Color(red: 0.46, green: 0.44, blue: 0.41)

    static let cobalt = Color(red: 0.24, green: 0.54, blue: 1.00)
    static let cobaltBright = Color(red: 0.48, green: 0.78, blue: 1.00)
    static let cobaltDeep = Color(red: 0.14, green: 0.34, blue: 0.74)

    static let brass = Color(red: 0.93, green: 0.82, blue: 0.58)
    static let brassDeep = Color(red: 0.80, green: 0.65, blue: 0.38)
    static let darkInk = Color(red: 0.08, green: 0.07, blue: 0.05)

    static let coverAura = Color(red: 0.38, green: 0.56, blue: 0.76)
    static let lockBackground = Color(red: 0.07, green: 0.067, blue: 0.062)

    static let stages = ["找资料", "核对", "整理"]

    /// Non-repeating, human status verbs flanking the TrueDepth camera.
    static func topStatus(for phase: Int) -> String {
        switch phase {
        case 0: return "翻阅资料中"
        case 1: return "交叉核对中"
        case 2: return "整理脉络中"
        default: return "已存进番外"
        }
    }

    static func accent(for phase: Int) -> Color {
        phase >= 3 ? brass : cobaltBright
    }

    static func progressFraction(for phase: Int) -> CGFloat {
        phase >= 3 ? 1 : CGFloat(max(0, phase)) / 3 + 0.10
    }
}
