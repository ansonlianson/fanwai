import SwiftUI
import WidgetKit
import ActivityKit

// MARK: - Core Physical Assets (Approved Original Blue-Label Vinyl & Real Cover)

struct OriginalVinylMark: View {
    let size: CGFloat
    var body: some View {
        Image("LookupVinyl")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

/// Approved Compact Trailing: crisp inset ring so stroke never clips at 1px bounds.
struct CompactPhaseRing: View {
    let phase: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    var size: CGFloat = 22
    private var isDone: Bool { phase >= 3 }

    var body: some View {
        let strokeW: CGFloat = 2.1
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.18), lineWidth: strokeW)
                .padding(strokeW / 2 + 0.5)
            Circle()
                .trim(from: 0, to: WWDCIslandPalette.progressFraction(for: phase))
                .stroke(
                    isDone ? WWDCIslandPalette.brass : WWDCIslandPalette.cobaltBright,
                    style: StrokeStyle(lineWidth: strokeW, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(strokeW / 2 + 0.5)
            if isDone {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.40, weight: .bold))
                    .foregroundStyle(WWDCIslandPalette.brass)
            } else {
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .fill(WWDCIslandPalette.paper)
                    .frame(width: size * 0.22, height: size * 0.22)
            }
        }
        .frame(width: size, height: size)
        .animation(dimmed ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.36), value: phase)
    }
}

/// WWDC23 10194 Minimal Presentation (14:02):
/// Original blue-label vinyl nested inside an inset concentric progress halo
/// so users track lookup even while Apple Music occupies the primary Dynamic Island.
struct MinimalVinylHalo: View {
    let phase: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    var size: CGFloat = 24
    private var isDone: Bool { phase >= 3 }

    var body: some View {
        let strokeW: CGFloat = 2.0
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.20), lineWidth: strokeW)
                .padding(strokeW / 2 + 0.5)
            Circle()
                .trim(from: 0, to: WWDCIslandPalette.progressFraction(for: phase))
                .stroke(
                    isDone ? WWDCIslandPalette.brass : WWDCIslandPalette.cobaltBright,
                    style: StrokeStyle(lineWidth: strokeW, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(strokeW / 2 + 0.5)
            OriginalVinylMark(size: size - 6.5)
        }
        .frame(width: size, height: size)
        .animation(dimmed ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.36), value: phase)
    }
}

// MARK: - Top Row Controls Flanking the TrueDepth Camera (Zero Forehead)

struct TopPhaseIndicator: View {
    let phase: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    let showMiniVinyl: Bool

    var body: some View {
        HStack(spacing: 6) {
            if showMiniVinyl {
                OriginalVinylMark(size: 19)
            } else {
                ZStack {
                    Circle()
                        .fill(WWDCIslandPalette.accent(for: phase).opacity(0.28))
                        .frame(width: 11, height: 11)
                    Circle()
                        .fill(WWDCIslandPalette.accent(for: phase))
                        .frame(width: 5.5, height: 5.5)
                }
            }
            Text(WWDCIslandPalette.topStatus(for: phase))
                .contentTransition(.opacity)
                .animation(dimmed ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.18), value: phase)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(WWDCIslandPalette.accent(for: phase))
                .lineLimit(1)
        }
    }
}

struct TopTrailingControl: View {
    let phase: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    let pillOnComplete: Bool
    @Environment(\.lookupTaskID) private var lookupTaskID
    private var isDone: Bool { phase >= 3 }

    var body: some View {
        if isDone {
            if pillOnComplete {
                HStack(spacing: 3) {
                    Text("打开")
                        .font(.system(size: 12, weight: .bold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(WWDCIslandPalette.darkInk)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [WWDCIslandPalette.brass, WWDCIslandPalette.brassDeep],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
            } else {
                ZStack {
                    Circle()
                        .fill(WWDCIslandPalette.brass)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(WWDCIslandPalette.darkInk)
                }
                .frame(width: 24, height: 24)
            }
        } else {
            Button(intent: CancelLookupIntent(taskID: lookupTaskID)) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.14))
                    Circle()
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
                    RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                        .fill(WWDCIslandPalette.paper)
                        .frame(width: 7.5, height: 7.5)
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("停止查找")
        }
    }
}

// MARK: - Direction A: 黑胶抽屉 · 发光三阶胶囊 (Vinyl Pull-Out · Luminous Pill Rail)

struct ProgressiveVinylSleeve: View {
    let phase: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    var coverSize: CGFloat = 56

    private var slideOffset: CGFloat {
        switch phase {
        case 0: return 17
        case 1: return 23
        case 2: return 29
        default: return 34
        }
    }

    private var isDone: Bool { phase >= 3 }

    var body: some View {
        ZStack(alignment: .leading) {
            Ellipse()
                .fill(isDone ? WWDCIslandPalette.brass.opacity(0.24) : WWDCIslandPalette.coverAura.opacity(0.26))
                .frame(width: coverSize + slideOffset + 8, height: coverSize - 4)
                .blur(radius: 10)
                .offset(x: 4, y: 2)

            OriginalVinylMark(size: coverSize - 2)
                .shadow(color: .black.opacity(0.55), radius: 4, x: 2, y: 1)
                .offset(x: slideOffset)

            LookupArtworkView()
                .frame(width: coverSize, height: coverSize)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.18),
                            Color.white.opacity(0.03),
                            Color.clear,
                            Color.black.opacity(0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7)
                )
                .shadow(color: .black.opacity(0.6), radius: 5, x: 3, y: 0)
        }
        // Dynamic snug width eliminates dead gap between disc edge and song title in early phases
        .frame(width: coverSize + slideOffset - 2, height: coverSize, alignment: .leading)
    }
}

struct LuminousStagePillRail: View {
    let phase: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    private var isDone: Bool { phase >= 3 }
    private let icons = ["magnifyingglass", "checkmark.seal", "text.book.closed"]

    var body: some View {
        if isDone {
            HStack(spacing: 6) {
                Text("打开番外查看")
                    .font(.system(size: 13.5, weight: .bold))
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11.5, weight: .bold))
            }
            .foregroundStyle(WWDCIslandPalette.darkInk)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [WWDCIslandPalette.brass, WWDCIslandPalette.brassDeep],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            )
        } else {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    let done = index < phase
                    let active = index == phase
                    HStack(spacing: 4) {
                        if done {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(WWDCIslandPalette.cobaltBright)
                        } else if active {
                            Image(systemName: icons[index])
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        Text(WWDCIslandPalette.stages[index])
                            .font(.system(size: 11.5, weight: active ? .bold : .medium))
                            .foregroundStyle(
                                active ? Color.white :
                                done ? WWDCIslandPalette.paper.opacity(0.90) :
                                WWDCIslandPalette.muted
                            )
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .background(
                        Capsule(style: .continuous)
                            .fill(segmentFill(done: done, active: active))
                    )
                }
            }
            .padding(3)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6)
                    )
            )
            .frame(height: 30)
        }
    }

    private func segmentFill(done: Bool, active: Bool) -> AnyShapeStyle {
        if active {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [WWDCIslandPalette.cobalt, WWDCIslandPalette.cobaltBright],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        }
        if done {
            return AnyShapeStyle(WWDCIslandPalette.cobaltDeep.opacity(0.54))
        }
        return AnyShapeStyle(Color.clear)
    }
}

struct DirectionABottomView: View {
    let title: String
    let artist: String
    let album: String
    let phase: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        VStack(spacing: 9) {
            HStack(alignment: .center, spacing: 14) {
                ProgressiveVinylSleeve(phase: phase, coverSize: 55)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 20.5, weight: .bold))
                        .foregroundStyle(WWDCIslandPalette.paper)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Text("\(artist) · \(album)")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(WWDCIslandPalette.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            LuminousStagePillRail(phase: phase)
        }
        .padding(.horizontal, 6)
        .padding(.top, 1)
        .padding(.bottom, 2)
    }
}

// MARK: - Direction B: 同心橱窗 · 右置大封面 (Concentric Showcase · Right-Anchor Cover)

struct ConcentricCoverShowcase: View {
    let phase: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    var size: CGFloat = 82
    private var isDone: Bool { phase >= 3 }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(isDone ? WWDCIslandPalette.brass.opacity(0.28) : WWDCIslandPalette.coverAura.opacity(0.30))
                .frame(width: size, height: size)
                .blur(radius: 9)

            LookupArtworkView()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    LinearGradient(
                        colors: [Color.white.opacity(0.16), Color.clear, Color.black.opacity(0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(
                            isDone ? WWDCIslandPalette.brass.opacity(0.70) : Color.white.opacity(0.20),
                            lineWidth: isDone ? 1.15 : 0.7
                        )
                )

            // Crisp original blue-label vinyl stamp nested cleanly inside the right-anchor bounds
            ZStack {
                Circle()
                    .fill(Color.black)
                    .frame(width: 28, height: 28)
                OriginalVinylMark(size: 24)
                if isDone {
                    Circle()
                        .strokeBorder(WWDCIslandPalette.brass, lineWidth: 1.4)
                        .frame(width: 27, height: 27)
                }
            }
            .offset(x: 2, y: 2)
        }
        .frame(width: size + 2, height: size + 2)
        .animation(dimmed ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.42), value: phase)
    }
}

struct DirectionBBottomView: View {
    let title: String
    let artist: String
    let album: String
    let phase: Int
    var phaseStartedAt: Date = .now
    var continuousPreview = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    private var isDone: Bool { phase >= 3 }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(WWDCIslandPalette.paper)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text("\(artist) · \(album)")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(WWDCIslandPalette.secondary)
                    .lineLimit(1)
                    .padding(.top, 2)

                Spacer(minLength: 10)

                BMotionRail(phase: phase, continuousPreview: continuousPreview)
                ZStack(alignment: .leading) {
                    BStageLabels(phase: phase, phaseStartedAt: phaseStartedAt, continuousPreview: continuousPreview).opacity(isDone ? 0 : 1)
                    Text("轻点卡片直接回番外查看")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WWDCIslandPalette.brass)
                        .opacity(isDone ? 1 : 0)
                }
                .frame(height: 15)
                .padding(.top, 6)
                .animation(dimmed ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.18), value: phase)
            }
            .frame(maxWidth: .infinity, maxHeight: 84, alignment: .leading)

            ConcentricCoverShowcase(phase: phase, size: 82)
        }
        .padding(.horizontal, 6)
        .padding(.top, 1)
        .padding(.bottom, 2)
    }

    private func barFill(done: Bool, active: Bool) -> AnyShapeStyle {
        if active {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [WWDCIslandPalette.cobalt, WWDCIslandPalette.cobaltBright],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        }
        if done {
            return AnyShapeStyle(WWDCIslandPalette.cobalt.opacity(0.68))
        }
        return AnyShapeStyle(Color.white.opacity(0.14))
    }
}

// MARK: - Lock Screen Presentation (14pt standard margins, aligned with notifications)

struct PianwaiLockScreenView: View {
    let style: String
    let title: String
    let artist: String
    let album: String
    let phase: Int
    var phaseStartedAt: Date = .now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                TopPhaseIndicator(phase: phase, showMiniVinyl: style == "B")
                Spacer()
                TopTrailingControl(phase: phase, pillOnComplete: style == "B")
            }
            if style == "A" {
                DirectionABottomView(title: title, artist: artist, album: album, phase: phase)
                    .padding(.horizontal, -6)
            } else {
                DirectionBBottomView(title: title, artist: artist, album: album, phase: phase, phaseStartedAt: phaseStartedAt)
                    .padding(.horizontal, -6)
            }
        }
        .padding(14)
    }
}
