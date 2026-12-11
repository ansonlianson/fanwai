import SwiftUI

struct RecognitionPaper: View {
    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let start: () -> Void
    let search: () -> Void
    let paste: @MainActor (String) -> Void
    private var recognition: SongRecognition { library.recognition }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch recognition.phase {
            case .idle: EmptyView()
            case .permission: listeningRow("等待麦克风权限")
            case .listening: listeningRow("正在听…")
            case .resolving: listeningRow("正在核对录音…")
            case .candidates(let song, let rows):
                // One candidate needs no heading (AUDIT-1210 ⑦: 「核对这张唱片」 was the app talking to itself).
                if rows.count > 1 { heading("选一个版本") }
                identity(song)
                ViewThatFits(in: .vertical) {
                    candidateRows(rows)
                    ScrollView { candidateRows(rows) }.frame(maxHeight: 240)
                }.frame(maxHeight: 240, alignment: .top).fixedSize(horizontal: false, vertical: true)
                action("只看识出的录音", "recognition-original") { recognition.select(nil, in: library) }
            case .unmatched(let song, let offline):
                heading("认出了这首歌")
                identity(song)
                Text(offline ? "暂时连不上" + recognition.platform.title + "的曲库。" : recognition.platform.title + "里没找到可核对的版本。")
                    .font(.subheadline).foregroundStyle(CluePaper.ink2).padding(.top, 16)
                action("看这首歌的故事", "recognition-original") { recognition.select(nil, in: library) }
            case .failed(let failure):
                heading(failureText(failure))
                if failure == .headphones {
                    // The song in the earphones can only come in as a link (anson 12-09).
                    Text("在音乐 App 里复制链接，回来粘贴。")
                        .font(.subheadline).foregroundStyle(CluePaper.ink2).padding(.bottom, 10)
                }
                rule
                if failure == .headphones {
                    HStack(spacing: 18) {
                        // The system paste control: no 「允许粘贴」 prompt, and greyed out until there is a link.
                        ClipboardPasteButton(onPaste: paste)
                            .labelStyle(.titleAndIcon).buttonBorderShape(.capsule).tint(CluePaper.accent)
                            .accessibilityIdentifier("recognition-paste")
                        action("再听一次", "recognition-retry", run: start)
                        action("搜歌名", "recognition-search", run: search)
                    }.padding(.vertical, 6)
                } else if failure == .denied {
                    action("去设置", "recognition-settings") {
                        if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) { recoveryActions }
                        VStack(alignment: .leading, spacing: 0) { recoveryActions }
                    }
                }
            case .ready: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 3)
        .background { CluePaperSurface() }
        .clipShape(.rect(cornerRadius: 3))
        .shadow(color: .black.opacity(0.42), radius: 12, y: 9)
        .buttonStyle(.plain).foregroundStyle(CluePaper.ink)
    }
    private func candidateRows(_ rows: [PlatformRecording]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                Button { recognition.select(row, in: library) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(row.album.isEmpty ? "未标专辑" : row.album).font(.headline)
                            Text(([row.artists.joined(separator: "、"), row.formattedDuration].compactMap { $0 }).joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(CluePaper.ink2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(CluePaper.ink2)
                    }.frame(minHeight: 62).contentShape(.rect)
                }.accessibilityIdentifier("recognition-version-" + row.id)
                rule
            }
        }
    }
    @ViewBuilder private var recoveryActions: some View {
        action("再听一次", "recognition-retry", run: start)
        // The system paste control, as after an earphone failure (0.5.70): reading the pasteboard directly raised
        // the 「允许粘贴」 prompt, and with nothing copied the button did nothing at all.
        ClipboardPasteButton(onPaste: paste)
            .labelStyle(.titleAndIcon).buttonBorderShape(.capsule).tint(CluePaper.accent)
            .accessibilityIdentifier("recognition-paste")
        action("搜歌名", "recognition-search", run: search)
    }
    private var rule: some View { CluePaper.rule.frame(height: 1 / UIScreen.main.scale) }
    private func heading(_ title: String) -> some View {
        Text(title).font(.custom(DesignFonts.editorialName, size: 19, relativeTo: .headline)).padding(.vertical, 8).accessibilityAddTraits(.isHeader)
    }
    private func identity(_ song: RecognizedSong) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(song.title).font(.custom(DesignFonts.editorialName, size: 24, relativeTo: .title2))
            ViewThatFits(in: .horizontal) {
                HStack { Text(song.artist); Spacer(minLength: 12); appleLink(song) }
                VStack(alignment: .leading) { Text(song.artist); appleLink(song) }
            }.font(.subheadline).foregroundStyle(CluePaper.ink2)
            rule.padding(.top, 10)
        }.padding(.top, 8)
    }
    @ViewBuilder private func appleLink(_ song: RecognizedSong) -> some View {
        if let url = song.appleLink {
            Link(destination: url) { Label("在 Apple Music 中聆听", systemImage: "arrow.up.right") }
                .font(.footnote.weight(.medium)).foregroundStyle(CluePaper.accent).frame(minHeight: 44)
        }
    }
    private func listeningRow(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                heading(title).accessibilityIdentifier("recognition-status")
                Spacer()
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion || recognition.phase != .listening)) { context in
                    let phase = reduceMotion ? 0.0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3) / 3
                    ZStack {
                        ForEach(0..<3) { index in
                            let progress = (Double(index) + phase) / 3
                            Circle().strokeBorder(CluePaper.accent.opacity(1 - progress), lineWidth: 1.4)
                                .frame(width: 5 + 33 * progress, height: 5 + 33 * progress)
                        }
                    }.frame(width: 40, height: 40)
                }.accessibilityHidden(true)
            }
            rule
            action("取消", "recognition-stop") { recognition.cancel() }
        }
    }
    private func action(_ title: String, _ id: String, run: @escaping () -> Void) -> some View {
        Button(title, action: run).font(.callout.weight(.medium)).foregroundStyle(CluePaper.accent)
            .frame(minHeight: 46).accessibilityIdentifier(id)
    }
    private func failureText(_ failure: SongRecognition.Failure) -> String {
        switch failure {
        case .denied: "听歌识曲需要麦克风权限"
        case .noMatch, .timeout: "没听出来"
        case .unavailable: "识曲出错了"
        case .headphones: "识别不了耳机里放的歌"
        case .offline: "没连上网络"
        case .save: "这张唱片暂时未能保存"
        }
    }
}
