#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import UIKit

/// Simulator review for the R3 island (0.5.48): the real activity on the real island, driven
/// through the same `DiscoveryIsland` the app uses, plus every presentation drawn by the same
/// view code for a side-by-side board. Only `--ui-r3-island` reaches this screen.
@MainActor struct V0548IslandReview: View {
    @State private var job = Self.fixture
    @State private var note = "ready"
    static var fixture: DiscoveryJob {
        var job = DiscoveryJob(subjectID: "r3-review", title: "海街diary")
        job.startedAt = Date().addingTimeInterval(-7); job.stageStartedAt = job.startedAt
        return job
    }
    private var card: DiscoveryIsland.Card {
        .init(artist: "菅野よう子", album: "海街diary", artwork: nil,
              artworkData: UIImage(named: "welcome-umimachi-record")?.jpegData(compressionQuality: 0.9))
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    button("开始", id: "r3-start") {
                        DiscoveryBackground.shared.begin(job, card: card, status: { _ in }, interrupt: {}); note = "started"
                    }
                    button("下一步", id: "r3-step") { advance(); DiscoveryBackground.shared.update(job); note = DiscoveryIsland.step(job) }
                    button("结束", id: "r3-end") { DiscoveryIsland.shared.end(job.subjectID); job = Self.fixture; note = "ended" }
                }
                HStack {
                    // Delayed so the reader (or the UI test) can leave first: these happen in the background.
                    button("3 秒后查好", id: "r3-saved") {
                        note = "saving in 3 s"
                        Task {
                            try? await Task.sleep(for: .seconds(3))
                            DiscoveryBackground.shared.finish(job.subjectID, title: job.title, summary: "", success: true,
                                teaser: "最初他用了四五天录这首歌，听完觉得好像很完美。", found: 4)
                        }
                    }
                    button("3 秒后暂停", id: "r3-pause") {
                        note = "pausing in 3 s"
                        Task { try? await Task.sleep(for: .seconds(3)); await DiscoveryBackground.shared.pause() }
                    }
                }
                Text(note).font(.caption.monospaced()).accessibilityIdentifier("r3-note")
                board
            }.padding(16)
        }
        .background(Color(red: 0.07, green: 0.05, blue: 0.04).ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
    private func button(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.bordered).accessibilityIdentifier(id)
    }
    private func advance() {
        switch job.phase {
        case .sending: job.phase = .searching; job.searches = 1; job.lastEvent = "在搜　x"
        case .searching where job.pages.count < 2:
            job.pages.append("https://www.billboard-japan.com/d_news/\(job.pages.count)"); job.lastEvent = "在读　billboard-japan.com"
        case .searching: job.phase = .checking; job.checked = 1; job.checkTotal = 6
        case .checking where (job.checked ?? 0) < 6: job.checked = (job.checked ?? 0) + 2
        default: job.phase = .saving
        }
        job.stageStartedAt = Date()
    }

    // MARK: - Board drawn with the activity's own views

    private var board: some View {
        let running = state { $0.phase = .searching; $0.searches = 2; $0.pages = ["https://www.billboard-japan.com/1", "https://natalie.mu/2"]; $0.lastEvent = "在读　natalie.mu" }
        let checking = state { $0.phase = .checking; $0.searches = 2; $0.pages = ["a", "b", "c"]; $0.checked = 4; $0.checkTotal = 6 }
        var saved = checking; saved.state = "saved"; saved.phase = 3; saved.teaser = "最初他用了四五天录这首歌，听完觉得好像很完美。"; saved.found = 4
        var paused = running; paused.state = "paused"; paused.step = "回到番外继续"
        return VStack(alignment: .leading, spacing: 18) {
            compact(running).accessibilityIdentifier("r3-board-compact")
            compact(saved)
            compact(paused)
            HStack(spacing: 14) { minimal(running); minimal(checking); minimal(saved) }
            expanded(running)
            expanded(checking)
            expanded(saved)
            expanded(paused)
            lock(checking)
            lock(saved)
        }
        .environment(\.lookupArtworkFile, Self.boardArtwork)
    }
    private static let boardArtwork: String? = {
        let name = "00000000-0000-0000-0000-00000000a3a3"
        guard let file = LookupArtworkFiles.file(name), let data = UIImage(named: "welcome-umimachi-record")?.jpegData(compressionQuality: 0.9) else { return nil }
        try? data.write(to: file, options: .atomic)
        return name
    }()
    private func state(_ edit: (inout DiscoveryJob) -> Void) -> LookupActivityAttributes.ContentState {
        var job = Self.fixture; edit(&job)
        return DiscoveryIsland.state(job)
    }
    private func compact(_ s: LookupActivityAttributes.ContentState) -> some View {
        HStack(spacing: 0) {
            R3Record(turns: s.turns ?? 0, size: 24).padding(.leading, 9)
            Spacer()
            R3Clock(state: s, size: 15, width: 42).padding(.trailing, 12)
        }
        .frame(width: 236, height: 37).background(Capsule().fill(.black))
    }
    private func minimal(_ s: LookupActivityAttributes.ContentState) -> some View {
        R3Minimal(state: s).frame(width: 37, height: 37).background(Circle().fill(.black))
    }
    private func expanded(_ s: LookupActivityAttributes.ContentState) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                R3Cover(state: s, size: 52)
                R3ExpandedCenter(title: "海街diary", state: s)
                R3Clock(state: s, size: 17, width: 52)
            }
            R3ExpandedBottom(state: s)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: 371)
        .background(RoundedRectangle(cornerRadius: 44, style: .continuous).fill(.black))
        .overlay(RoundedRectangle(cornerRadius: 44, style: .continuous).strokeBorder(s.isDone ? R3Palette.brass.opacity(0.55) : .clear, lineWidth: 1))
    }
    private func lock(_ s: LookupActivityAttributes.ContentState) -> some View {
        R3LockScreen(title: "海街diary", state: s)
            .frame(width: 371)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(WWDCIslandPalette.lockBackground))
    }
}
#endif
