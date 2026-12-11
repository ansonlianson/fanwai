import SwiftUI
import WidgetKit
import ActivityKit

// R3 「每一步都在动」 (anson 12-01: 「R3」; board Design/review/REQ-1201/island.html).
// What moves is real: the record turns one notch per search, page read or name checked, and the
// clock is the system's own timer. Updates animate for at most 0.6 s and never loop (HIG).

enum R3Palette {
    static let cobalt = Color(red: 0.353, green: 0.592, blue: 1.0)       // #5A97FF
    static let cobaltDim = Color(red: 0.353, green: 0.592, blue: 1.0).opacity(0.22)
    static let brass = Color(red: 0.886, green: 0.745, blue: 0.447)      // #E2BE72
    static let paper = Color(red: 0.925, green: 0.894, blue: 0.839)
    static let step = Color.white.opacity(0.78)
    static let rest = Color.white.opacity(0.12)
}

extension LookupActivityAttributes.ContentState {
    var isDone: Bool { state == "saved" || phase >= 3 }
    var isPaused: Bool { state == "paused" || state == "interrupted" }
    var isFailed: Bool { state == "failed" || state == "stopped" }
    /// The words under the title: the step 番外 really took last.
    var stepLine: String {
        if isDone { return "已存进番外" }
        if isPaused { return "回到番外继续" }
        // The app sends the cause with the failure (余额不足, 额度已用完 …; DiscoveryIsland.failed); without one, the general line.
        if state == "failed" { return step?.isEmpty == false ? step! : "这次没查成" }
        if state == "stopped" { return "已停止" }
        return step ?? ["在找资料", "核对名字", "快好了", "已存进番外"][min(max(phase, 0), 3)]
    }
}

/// The blue-label record. Each real step turns it one notch (45°) with a short spring.
struct R3Record: View {
    let turns: Int
    var size: CGFloat
    @Environment(\.isLuminanceReduced) private var dimmed
    var body: some View {
        OriginalVinylMark(size: size)
            .rotationEffect(.degrees(Double(turns) * 45))
            .animation(dimmed ? nil : .spring(duration: 0.6, bounce: 0.25), value: turns)
    }
}

/// Elapsed time, ticked by the system between updates; a brass check once saved.
struct R3Clock: View {
    let state: LookupActivityAttributes.ContentState
    var size: CGFloat = 15
    var width: CGFloat = 44
    var body: some View {
        Group {
            if state.isDone {
                Image(systemName: "checkmark").font(.system(size: size - 1, weight: .bold)).foregroundStyle(R3Palette.brass)
            } else if state.isPaused {
                Text("继续").font(.system(size: size - 1, weight: .semibold)).foregroundStyle(R3Palette.paper)
            } else if let start = state.startedAt {
                Text(timerInterval: start...start.addingTimeInterval(8 * 3600), countsDown: false, showsHours: false)
                    .font(.system(size: size, weight: .semibold).monospacedDigit())
                    .foregroundStyle(R3Palette.cobalt)
                    .multilineTextAlignment(.trailing)
            } else {
                EmptyView()
            }
        }
        .frame(width: width, alignment: .trailing)
    }
}

/// Three stages. A stage fills only once it is really finished (R2 rule); the current one is dim
/// with a short head, so nothing pretends to know a percentage.
struct R3Track: View {
    let state: LookupActivityAttributes.ContentState
    var height: CGFloat = 6
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                ZStack(alignment: .leading) {
                    Capsule().fill(fill(index))
                    if !state.isDone, !state.isPaused, index == state.phase {
                        Capsule().fill(R3Palette.cobalt).frame(width: 9)
                    }
                }
                .frame(height: height)
            }
        }
        .animation(.easeOut(duration: 0.32), value: state.phase)
    }
    private func fill(_ index: Int) -> Color {
        if state.isDone { return R3Palette.brass }
        if index < state.phase { return R3Palette.cobalt }
        if index == state.phase, !state.isPaused { return R3Palette.cobaltDim }
        return R3Palette.rest
    }
}

/// The cover with the record peeking out behind it.
struct R3Cover: View {
    let state: LookupActivityAttributes.ContentState
    var size: CGFloat = 52
    var body: some View {
        ZStack(alignment: .leading) {
            R3Record(turns: state.turns ?? 0, size: size * 0.85).offset(x: size * 0.5)
            LookupArtworkView()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                        .strokeBorder(state.isDone ? R3Palette.brass : Color.white.opacity(0.16), lineWidth: state.isDone ? 1.5 : 0.6)
                )
        }
        .frame(width: size * 1.35, height: size, alignment: .leading)
    }
}

struct R3Teaser: View {
    let state: LookupActivityAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let teaser = state.teaser, !teaser.isEmpty {
                Text(teaser).font(.system(size: 14.5)).foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(2).lineSpacing(1.5)
            }
            Text(foot).font(.system(size: 12.5, weight: .medium)).foregroundStyle(R3Palette.brass).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var foot: String {
        let works = (state.found ?? 0) > 0 ? "\(state.found ?? 0) 件相关作品" : nil
        let story = state.teaser?.isEmpty == false ? "故事写好了" : nil
        let parts = [story, works].compactMap { $0 }
        return parts.isEmpty ? "打开番外查看" : parts.joined(separator: " · ")
    }
}

/// Expanded: cover and record at the leading edge, the song and the step in the middle, the clock
/// at the trailing edge, the stages below. Once saved the island grows by the story's first line.
struct R3ExpandedCenter: View {
    let title: String
    let state: LookupActivityAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            Text(state.stepLine).font(.system(size: 14.5)).foregroundStyle(state.isPaused ? R3Palette.brass : R3Palette.step)
                .lineLimit(1).truncationMode(.tail)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.25), value: state.stepLine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct R3ExpandedBottom: View {
    let state: LookupActivityAttributes.ContentState
    var body: some View {
        Group {
            if state.isDone { R3Teaser(state: state).padding(.top, 4) }
            else { R3Track(state: state).padding(.top, 8) }
        }
        .padding(.horizontal, 6).padding(.bottom, 2)
    }
}

/// Minimal: the record inside a ring that fills by finished stages.
struct R3Minimal: View {
    let state: LookupActivityAttributes.ContentState
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.16), lineWidth: 2.2).padding(1.6)
            Circle()
                .trim(from: 0, to: state.isDone ? 1 : CGFloat(max(0, min(state.phase, 3))) / 3)
                .stroke(state.isDone ? R3Palette.brass : R3Palette.cobalt, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(-90)).padding(1.6)
            R3Record(turns: state.turns ?? 0, size: 15)
        }
        .frame(width: 24, height: 24)
    }
}

struct R3LockScreen: View {
    let title: String
    let state: LookupActivityAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LookupArtworkView()
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(state.stepLine).font(.system(size: 13.5)).foregroundStyle(state.isPaused ? R3Palette.brass : Color.white.opacity(0.72)).lineLimit(1)
                }
                Spacer(minLength: 8)
                R3Clock(state: state, size: 16, width: 50)
            }
            if state.isDone { R3Teaser(state: state) }
            else if !state.isFailed { R3Track(state: state) }
        }
        .padding(14)
    }
}
