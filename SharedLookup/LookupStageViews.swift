import SwiftUI

/// An indeterminate rail never grows toward an invented percentage.
/// Continuous flow is retained for design review only.
/// Live Activities use the supported elapsed-time view alongside an open rail.
struct BStageSegment: View {
    let index: Int
    let phase: Int
    var continuousPreview = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    private var complete: Bool { index < phase }
    private var active: Bool { index == phase && phase < 3 }
    private var color: Color { phase >= 3 ? WWDCIslandPalette.brass : WWDCIslandPalette.cobaltBright }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(active ? WWDCIslandPalette.cobaltDeep.opacity(0.38) : Color.white.opacity(0.14))
                Capsule()
                    .fill(color.opacity(phase >= 3 ? 1 : 0.78))
                    .scaleEffect(x: complete ? 1 : 0, y: 1, anchor: .leading)
                if active {
                    if continuousPreview && !reduceMotion && !dimmed {
                        TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                            let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.65) / 1.65
                            let patch = geometry.size.width * 0.32
                            Capsule().fill(LinearGradient(colors: [color.opacity(0.25), color], startPoint: .leading, endPoint: .trailing))
                                .frame(width: patch)
                                .offset(x: (geometry.size.width + patch) * cycle - patch)
                        }
                    } else {
                        // Detached marks mean activity, not a partially completed quantity.
                        HStack(spacing: 3) {
                            ForEach(0..<3, id: \.self) { _ in
                                Capsule().fill(color).frame(width: 4, height: 3.5)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(active ? color.opacity(0.48) : .clear, lineWidth: 0.6))
        }
        .accessibilityLabel(index < phase ? "\(WWDCIslandPalette.stages[index])已完成" : active ? "\(WWDCIslandPalette.stages[index])进行中" : "\(WWDCIslandPalette.stages[index])未开始")
        .animation(dimmed ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.32), value: phase)
    }
}

struct BMotionRail: View {
    let phase: Int
    var continuousPreview = false
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                BStageSegment(index: index, phase: phase, continuousPreview: continuousPreview)
            }
        }.frame(height: 8.5)
    }
}

struct BStageLabels: View {
    let phase: Int
    let phaseStartedAt: Date
    var continuousPreview = false
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                HStack(spacing: 3) {
                    if index < phase {
                        Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold))
                    }
                    Text(WWDCIslandPalette.stages[index])
                        .font(.system(size: 10.5, weight: index == phase ? .semibold : .medium))
                    if index == phase && (!continuousPreview || reduceMotion || dimmed) {
                        Text(phaseStartedAt, style: .timer)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText(countsDown: false))
                    } else if index == phase {
                        Circle().fill(WWDCIslandPalette.cobaltBright).frame(width: 3.5, height: 3.5)
                    }
                }
                .foregroundStyle(index == phase ? WWDCIslandPalette.cobaltBright : index < phase ? WWDCIslandPalette.secondary : WWDCIslandPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
            }
        }
    }
}
