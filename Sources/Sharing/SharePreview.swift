import Photos
import SwiftUI
import UIKit

extension View {
    /// 0.5.51: the share preview lies over the page instead of sliding up as a sheet, so the page stays
    /// visible (blurred) under the card.
    func sharePreview(_ item: Binding<ShareContent?>) -> some View { modifier(SharePreviewPresenter(item: item)) }
}

/// The cover is shown without the system's slide; SharePreview fades the page out and raises the card itself.
private struct SharePreviewPresenter: ViewModifier {
    @Binding var item: ShareContent?
    @State private var shown: ShareContent?
    func body(content: Content) -> some View {
        content
            .onChange(of: item?.id, initial: true) { _, id in
                guard id != shown?.id else { return }
                var still = Transaction(); still.disablesAnimations = true
                withTransaction(still) { shown = id == nil ? nil : item }
            }
            .fullScreenCover(item: Binding(get: { shown }, set: { value in
                var still = Transaction(); still.disablesAnimations = true
                withTransaction(still) { shown = value; if value == nil { item = nil } }
            })) { SharePreview(content: $0).presentationBackground(.clear) }
    }
}

/// 0.5.51 (REQ-1201e, anson 12-01 「分享故事的窗口很丑，需要重新设计」): no sheet, no title, no style switch.
/// The page dims and blurs, the card sits large in the middle as the thing being sent, and two plain
/// actions sit under it. Tap anywhere off the card, or ×, to put it away.
struct SharePreview: View {
    let content: ShareContent
    @Environment(\.dismiss) private var dismiss
    @State private var images: [String: UIImage] = [:]
    @State private var image: UIImage?
    @State private var activity: ShareImageActivity?
    @State private var backdrop = false
    @State private var raised = false
    @State private var slow = false
    @State private var save = SaveState.idle

    enum SaveState: Equatable { case idle, saving, saved, denied, failed(String) }

    private var kind: String { if case .story = content { "story" } else { "relation" } }
    private var title: String { if case .story = content { "分享故事" } else { "分享这条路" } }
    private var imageDescription: String {
        switch content {
        case .story(let story): return [story.work.title, story.work.creator, story.excerpt, story.source.title].joined(separator: "，")
        case .relation(let relation):
            let route = relation.path
            return route.works.map(\.title).joined(separator: " → ") + "，" + route.connections.map(\.label).joined(separator: "，")
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                    .overlay(Color.black.opacity(0.52))
                    .ignoresSafeArea()
                    .opacity(backdrop ? 1 : 0)
                    .contentShape(.rect)
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        Button { close() } label: {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                                .frame(width: 36, height: 36)
                                .background(Color.white.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(.plain).foregroundStyle(FanwaiPalette.ink)
                        .accessibilityLabel("关闭").accessibilityIdentifier("share-close")
                    }
                    .padding(.horizontal, 20).padding(.top, 6)
                    .opacity(backdrop ? 1 : 0)
                    card(width: min(proxy.size.width - 72, 340))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.vertical, 14)
                    actions.padding(.bottom, 10).opacity(backdrop ? 1 : 0)
                }
            }
        }
        .foregroundStyle(FanwaiPalette.ink).preferredColorScheme(.dark)
        .onAppear { withAnimation(.easeOut(duration: 0.22)) { backdrop = true } }
        .task { await prepare() }
        .task { try? await Task.sleep(for: .milliseconds(450)); slow = image == nil }
        .sheet(item: $activity) { activity in
            ShareActivityController(image: activity.image, kind: kind)
        }
    }

    @ViewBuilder private func card(width: CGFloat) -> some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: width)
                    .clipShape(.rect(cornerRadius: 5))
                    .shadow(color: .black.opacity(0.55), radius: 24, y: 18)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .offset(y: raised ? 0 : 64)
                    .scaleEffect(raised ? 1 : 0.94, anchor: .bottom)
                    .opacity(raised ? 1 : 0)
                    .contentShape(.rect)
                    .onTapGesture {}
                    .accessibilityElement().accessibilityAddTraits(.isImage)
                    .accessibilityLabel(title).accessibilityValue(imageDescription)
                    .accessibilityIdentifier("share-card-preview")
            } else if slow {
                ShareSpinningDisc().accessibilityIdentifier("share-preparing")
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if let note = saveNote {
                Text(note).font(.system(size: 13)).foregroundStyle(FanwaiPalette.inkSecondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 32)
                    .accessibilityIdentifier("share-save-note")
            }
            HStack(spacing: 14) {
                Button { saveTapped() } label: {
                    Label(saveTitle, systemImage: saveSymbol)
                        .font(.system(size: 15.5, weight: .semibold))
                        .padding(.horizontal, 22).frame(minWidth: 140, minHeight: 50)
                        .background(Color.white.opacity(0.13), in: Capsule())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain).foregroundStyle(FanwaiPalette.ink)
                .disabled(image == nil || save == .saving || save == .saved)
                .accessibilityIdentifier("share-save")
                Button { if let image { activity = .init(image: image) } } label: {
                    Label("发给朋友", systemImage: "square.and.arrow.up")
                        .font(.system(size: 15.5, weight: .semibold))
                        .padding(.horizontal, 22).frame(minWidth: 140, minHeight: 50)
                        .background(FanwaiPalette.paperTop, in: Capsule())
                }
                .buttonStyle(.plain).foregroundStyle(FanwaiPalette.paperInk)
                .disabled(image == nil)
                .accessibilityIdentifier("share-export")
            }
            .opacity(image == nil ? 0.5 : 1)
        }
    }

    private var saveTitle: String {
        switch save {
        case .idle, .saving: "存到相册"
        case .saved: "已存到相册"
        case .denied: "去设置打开"
        case .failed: "再存一次"
        }
    }
    private var saveSymbol: String {
        switch save {
        case .saved: "checkmark"
        case .denied: "gear"
        default: "arrow.down.to.line"
        }
    }
    private var saveNote: String? {
        switch save {
        case .denied: "没有添加照片的权限，存不进相册。"
        // The system's own words for the failure are not for a reader (0.5.70); the button under this says 再存一次.
        case .failed: "没存进相册"
        default: nil
        }
    }

    private func saveTapped() {
        if save == .denied {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            return
        }
        guard let image, let data = image.pngData() else { return }
        save = .saving
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else { save = .denied; return }
            do {
                try await ShareSaving.addPhoto(data)
                withAnimation(.snappy) { save = .saved }
                UsageStats.shared.record(.share, ["kind": kind, "to": "photos"])
            } catch {
                save = .failed(error.localizedDescription)
            }
        }
    }

    private func close() {
        withAnimation(.easeIn(duration: 0.18)) { raised = false; backdrop = false } completion: {
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { dismiss() }
        }
    }

    private func prepare() async {
        let needed: [ShareWork]
        switch content {
        case .story(let story): needed = [story.work]
        case .relation(let relation): needed = relation.path.works
        }
        let loaded = await withTaskGroup(of: LoadedShareArtwork.self, returning: [LoadedShareArtwork].self) { group in
            var seen = Set<String>()
            for work in needed where seen.insert(work.id).inserted {
                group.addTask { await Self.loadArtwork(work) }
            }
            var result: [LoadedShareArtwork] = []
            for await item in group { result.append(item) }
            return result
        }
        guard !Task.isCancelled else { return }
        for item in loaded { if let value = item.image { images[item.id] = value } }
        switch content {
        case .story(let story): image = ShareCardRenderer.story(story, style: .paper, artwork: images[story.work.id])
        case .relation(let relation): image = ShareCardRenderer.relation(relation, style: .path, extensionIndex: nil, images: images)
        }
        // The card rises from below, the way a print is lifted off the page.
        withAnimation(.spring(duration: 0.42, bounce: 0.12)) { raised = true }
    }
    @MainActor private static func loadArtwork(_ work: ShareWork) async -> LoadedShareArtwork {
        let presentation = ArtworkPresentation()
        await presentation.load(work.artwork, for: work.id)
        return LoadedShareArtwork(id: work.id, image: presentation.image(for: work.id, source: work.artwork))
    }
}

/// A record turning while the card is being put together; only shown when that takes a moment.
private struct ShareSpinningDisc: View {
    @State private var turning = false
    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.13, green: 0.12, blue: 0.11))
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 0.6).padding(5)
            Circle().fill(FanwaiPalette.tungsten.opacity(0.85)).frame(width: 9, height: 9)
            Capsule().fill(Color.white.opacity(0.18)).frame(width: 1.4, height: 7).offset(y: -8)
        }
        .frame(width: 30, height: 30)
        .rotationEffect(.degrees(turning ? 360 : 0))
        .onAppear { withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) { turning = true } }
        .accessibilityLabel("正在准备卡片")
    }
}

private struct LoadedShareArtwork: @unchecked Sendable { let id: String; let image: UIImage? }
private struct ShareImageActivity: Identifiable { let id = UUID(); let image: UIImage }

/// Photos runs the change block on its own queue. Built outside any actor so Swift 6 does not
/// assert the main thread inside it (0.5.51: that assertion crashed the first 存到相册).
enum ShareSaving {
    nonisolated static func addPhoto(_ data: Data) async throws {
        try await PHPhotoLibrary.shared().performChanges(changes(data))
    }
    nonisolated private static func changes(_ data: Data) -> @Sendable () -> Void {
        { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil) }
    }
}

struct ShareActivityController: UIViewControllerRepresentable {
    let image: UIImage
    var kind = "story"
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        let kind = kind
        controller.completionWithItemsHandler = { _, completed, _, _ in
            guard completed else { return }
            Task { @MainActor in UsageStats.shared.record(.share, ["kind": kind]) }
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
