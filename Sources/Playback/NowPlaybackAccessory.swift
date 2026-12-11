import SwiftUI

/// `ShopDock` owns the glass and the place in the bottom row. This view only
/// renders the observed system track, never the entity currently being read.
struct NowPlaybackAccessory: View {
    var previewEntity: SeedGraph.Entity?
    var previewPlaying = false
    var motionReceipt = ""
    var onPreviewToggle: () -> Void = {}
    /// Tapping the record and title returns to the playing song's page.
    var onOpen: () -> Void = {}
    var onSearch: () -> Void = {}
    @Environment(Library.self) private var library
    private var observed: SeedGraph.Entity? {
        SeedLibraryBridge.playbackEntity(in: library)
    }
    private var entity: SeedGraph.Entity? { observed ?? previewEntity }
    private var playing: Bool { observed != nil ? library.isPlaying : previewEntity != nil && previewPlaying }
    private var needsConnection: Bool { !library.musicConnected && previewEntity == nil }

    /// QQ 音乐 / 网易云 (DOMESTIC-STORY-ART/DESIGN.md ③④): the bar is 「手上这张」,
    /// the record brought in, with 去听; never a second search field. A copied link is offered
    /// from the top of the screen (ClipboardPrompt), not here.
    var domesticRecord: SeedGraph.Entity? = nil
    var onListen: () -> Void = {}
    var body: some View {
        let _ = PerfAction.body("NowPlaybackAccessory")
        Group {
            if library.playbackPlatform != .apple { domesticBar } else { player }
        }
    }
    /// Laid out like the Apple Music mini player: record, title and artist, then the
    /// one action that matters, here opening the song in the user's own app.
    @ViewBuilder private var domesticBar: some View {
        let platform = library.playbackPlatform
        HStack(spacing: 11) {
            if let record = domesticRecord {
                HStack(spacing: 11) {
                    PhysicalObject(entity: record, showsDisc: false, size: CGSize(width: 40, height: 40))
                        .frame(width: 40, height: 40).clipShape(.circle)
                        .overlay(Circle().strokeBorder(Color(red: 1, green: 0.96, blue: 0.88).opacity(0.18), lineWidth: 0.8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.title).font(.system(size: 14, weight: .semibold)).accessibilityIdentifier("now-playback-title")
                        // The maker only (0.5.70): 「手上这张」 was the label anson threw out on 11-17 (a caption that explains).
                        Text(record.subtitle)
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect).onTapGesture { onOpen() }
                .accessibilityAddTraits(.isButton).accessibilityIdentifier("now-playback-open")
                Button(action: onListen) { PlatformIcon(platform: platform, size: 26).frame(width: 40, height: 44) }
                    .buttonStyle(.plain).disabled(library.listening.busy)
                    .accessibilityLabel(platform.openTitle).accessibilityIdentifier("now-domestic-listen")
            } else {
                HStack(spacing: 11) {
                    PlatformIcon(platform: platform, size: 26)
                    Text(platform.title).font(.system(size: 14, weight: .medium))
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onSearch) { Image(systemName: "magnifyingglass").font(.system(size: 18)).frame(width: 40, height: 44) }
                    .buttonStyle(.plain).accessibilityLabel("搜索歌曲").accessibilityIdentifier("now-platform-search")
            }
        }
        .padding(.horizontal, 12).frame(height: 52)
        .accessibilityElement(children: .contain).accessibilityIdentifier("now-mini-player")
    }
    private var player: some View {
        HStack(spacing: 11) {
            if let entity {
                HStack(spacing: 11) {
                    // Apple Music's mini player uses a small square cover; match its proportion.
                    PhysicalObject(entity: entity, showsDisc: false, size: CGSize(width: 40, height: 40))
                        .frame(width: 40, height: 40).clipShape(.circle)
                        .overlay(Circle().strokeBorder(Color(red: 1, green: 0.96, blue: 0.88).opacity(0.18), lineWidth: 0.8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entity.title).font(.system(size: 14, weight: .semibold)).accessibilityIdentifier("now-playback-title")
                        Text(entity.subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect).onTapGesture { onOpen() }
                .accessibilityAddTraits(.isButton).accessibilityIdentifier("now-playback-open")
            } else {
                Text(needsConnection ? "连接 Apple Music" : library.isPlaybackUnidentified ? "Apple Music 正在播放" : "Apple Music 没在播放")
                    .font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
            }
            // Play and pause live on the record itself (此刻); the bar keeps only 下一首 (anson 12-02).
            if needsConnection {
                Button { Task { await library.connectMusic() } } label: {
                    Image(systemName: "link").font(.system(size: 18)).frame(width: 40, height: 44)
                }.buttonStyle(.plain)
                    .disabled(library.playbackBusy)
                    .accessibilityLabel("连接 Apple Music")
                    .accessibilityIdentifier("now-playback-connect")
            } else {
                Button { library.skip() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 18)).frame(width: 40, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("下一首").accessibilityIdentifier("now-playback-next")
                    .disabled(!library.canControlPlayback || library.playbackBusy)
            }
        }
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 52)
        .accessibilityElement(children: .contain).accessibilityIdentifier("now-mini-player").accessibilityValue(motionReceipt)
    }
}
