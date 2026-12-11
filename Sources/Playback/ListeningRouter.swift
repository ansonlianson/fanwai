import SwiftUI
import UIKit

@MainActor @Observable final class ListeningRouter {
    enum AppleAttempt: Equatable { case played, unavailable, uncertain, external(URL?) }

    struct Choice: Identifiable {
        let id: UUID
        let work: Work
        let platform: PlaybackPlatform
        let candidates: [PlatformRecording]
        let query: String
        var isFallback: Bool = false
    }
    struct Handoff: Identifiable {
        let id = UUID()
        let platform: PlaybackPlatform
        let url: URL
        /// The name already put on the clipboard when the app opens on its own search, not a song.
        var copied: String? = nil
    }
    struct Receipt {
        let id = UUID()
        let platform: PlaybackPlatform
        let url: URL
        let accepted: Bool
        let openedNativeApp: Bool
        var copied: String? = nil
    }
    var choice: Choice?
    var handoff: Handoff?
    private(set) var lastReceipt: Receipt?
    private(set) var busy = false
    private(set) var appleUnavailableIDs: Set<WorkID> = []
    private let store: ListeningDestinationStore
    private let catalog: DomesticMusicCatalog
    private var ticket = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?
    init(defaults: UserDefaults, catalog: DomesticMusicCatalog) {
        store = .init(defaults: defaults); self.catalog = catalog
    }
    func cancel() {
        ticket = UUID(); task?.cancel(); busy = false; choice = nil; handoff = nil
    }
    static func exactDestination(_ work: Work, platform: PlaybackPlatform, stored: ListeningDestination?) -> URL? {
        if let stored, stored.platform == platform, [.userConfirmed, .recognitionMatched].contains(stored.evidence), stored.valid { return stored.url }
        if let original = work.platformRecording, original.platform == platform,
           PlatformSongLink.parse(original.url).map(original.matches) == true { return original.url }
        return nil
    }
    func forget(_ work: WorkID, platform: PlaybackPlatform) {
        store.forget(work, platform: platform)
    }
    func remember(_ recording: PlatformRecording, for work: WorkID, confirmed: Bool) {
        store.confirm(recording, for: work, evidence: confirmed ? .userConfirmed : .recognitionMatched)
    }
    func knownURL(_ work: Work, platform: PlaybackPlatform) -> URL? {
        Self.exactDestination(work, platform: platform, stored: store.destination(work.id, platform: platform))
    }
    func begin(_ work: Work, platform: PlaybackPlatform, chooseVersion: Bool = false, apple: @escaping @MainActor () async -> URL?) {
        begin(work, platform: platform, chooseVersion: chooseVersion, isFallback: false) {
            if let url = await apple() { return .external(url) }
            return .played
        }
    }
    func begin(_ work: Work, platform: PlaybackPlatform, chooseVersion: Bool = false, isFallback: Bool = false,
               appleAttempt: @escaping @MainActor () async -> AppleAttempt) {
        cancel(); let current = ticket
        if !chooseVersion, platform != .apple, let url = Self.exactDestination(work, platform: platform, stored: store.destination(work.id, platform: platform)) {
            handoff = .init(platform: platform, url: url); return
        }
        if work.recognizedSong != nil, platform != .apple, !chooseVersion {
            searchInApp(platform, query: [work.title, work.creator].joined(separator: " "))
            return
        }
        busy = true
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            if platform == .apple {
                let result = await appleAttempt()
                guard !Task.isCancelled, current == ticket else { return }
                busy = false
                switch result {
                case .played:
                    appleUnavailableIDs.remove(work.id)
                case .unavailable:
                    appleUnavailableIDs.insert(work.id)
                case .external(let url):
                    if let url { handoff = .init(platform: platform, url: url) }
                case .uncertain:
                    break
                }
                return
            }
            // The singer, never a piece's composer (anson 12-02: 「白く優しく 堀込高樹」 searched the writer).
            let artist = Self.searchArtist(work)
            let cleanTitle = isFallback ? ElsewhereSearch.title(work) : work.title
            let primaryQuery = [cleanTitle, artist].filter { !$0.isEmpty }.joined(separator: " ")
            var candidates = (try? await catalog.search(primaryQuery, platform: platform)) ?? []
            guard !Task.isCancelled, current == ticket else { return }
            // Cross-language fallback: if CN/EN title missed, retry with canonical/original-language title.
            if isFallback, candidates.filter({ $0.platform == platform && PlatformRecording.sameSongAndArtists(work, candidate: $0) }).isEmpty,
               let canonical = work.discovery?.canonicalTitle, !canonical.isEmpty, !LeadMatch.same(canonical, cleanTitle, loose: false) {
                let altQuery = [canonical, artist].filter { !$0.isEmpty }.joined(separator: " ")
                let alt = (try? await catalog.search(altQuery, platform: platform)) ?? []
                guard !Task.isCancelled, current == ticket else { return }
                candidates.append(contentsOf: alt)
            }
            busy = false
            let ranked = candidates.filter { $0.platform == platform && PlatformRecording.ranking(work, candidate: $0) > 0 }
                .sorted { PlatformRecording.ranking(work, candidate: $0) > PlatformRecording.ranking(work, candidate: $1) }
            if !chooseVersion, let exact = PlatformRecording.uniqueStrongMatch(work, candidates: ranked) {
                handoff = .init(platform: platform, url: exact.url)
                return
            }
            // 0.5.53 (anson 12-02 「不应该弹出这个复古的界面」「那应该直接播放就行」): no list to pick from unless
            // the reader asked for versions. The same song by the same singer plays; a piece with no
            // known singer plays its first version; otherwise the platform opens on its search.
            if !chooseVersion {
                let pieceVersion = work.isMusicWork && artist.isEmpty
                    ? candidates.first { $0.platform == platform && Self.sameTitle(work, $0) } : nil
                if let best = ranked.first ?? pieceVersion {
                    handoff = .init(platform: platform, url: best.url)
                } else {
                    UIPasteboard.general.string = primaryQuery
                    handoff = .init(platform: platform, url: NativeMusicLink.appRoot(platform), copied: primaryQuery)
                }
                return
            }
            let versions: [PlatformRecording] = if isFallback {
                ranked + candidates.filter {
                    $0.platform == platform && !ranked.contains($0) && PlatformRecording.sameSongAndArtists(work, candidate: $0)
                        && (PlatformRecording.durationDifference(work, candidate: $0).map { $0 <= 12 } ?? true)
                }
            } else {
                ranked
            }
            if isFallback, versions.isEmpty {
                // No song page to open: the name goes on the clipboard and the app opens (never
                // the desktop web search, a blank page on a phone; anson 11-30).
                UIPasteboard.general.string = primaryQuery
                handoff = .init(platform: platform, url: NativeMusicLink.appRoot(platform), copied: primaryQuery)
                return
            }
            choice = .init(id: current, work: work, platform: platform, candidates: Array(versions.prefix(4)), query: primaryQuery, isFallback: isFallback)
        }
    }
    /// Who to search for: the performers when known; for a piece (乐曲) nobody rather than its composer.
    static func searchArtist(_ work: Work) -> String {
        let performer = (work.discovery?.performers ?? "").components(separatedBy: CharacterSet(charactersIn: "、,/&，＆／;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        if let performer { return performer }
        if work.platformRecording != nil { return PlatformRecording.artists(for: work).first ?? "" }
        if work.isMusicWork { return "" }
        return PlatformRecording.artists(for: work).first ?? work.creator
    }
    static func sameTitle(_ work: Work, _ candidate: PlatformRecording) -> Bool {
        [work.title, work.discovery?.canonicalTitle].compactMap { $0 }.filter { !$0.isEmpty }
            .contains { LeadMatch.same($0, candidate.title, loose: false) }
    }
    func choose(_ recording: PlatformRecording, from request: Choice) {
        guard request.id == ticket, request.platform == recording.platform,
              request.candidates.contains(recording) else { return }
        store.confirm(recording, for: request.work.id)
        choice = nil; handoff = .init(platform: request.platform, url: recording.url)
    }
    func search(_ request: Choice) {
        guard request.id == ticket else { return }
        UIPasteboard.general.string = request.query
        choice = nil; handoff = .init(platform: request.platform, url: NativeMusicLink.appRoot(request.platform), copied: request.query)
    }
    /// Copy the name and open the platform's app on its own (its search box takes a paste).
    func searchInApp(_ platform: PlaybackPlatform, query: String) {
        cancel()
        UIPasteboard.general.string = query
        handoff = .init(platform: platform, url: NativeMusicLink.appRoot(platform), copied: query)
    }
    func retry(_ request: Choice) {
        guard request.id == ticket else { return }
        begin(request.work, platform: request.platform, isFallback: request.isFallback, appleAttempt: { .external(nil) })
    }
    func received(_ request: Handoff, accepted: Bool, openedNativeApp: Bool = false) {
        lastReceipt = .init(platform: request.platform, url: request.url, accepted: accepted, openedNativeApp: openedNativeApp, copied: request.copied)
        UsageStats.shared.record(.listenElsewhere, ["platform": "\(request.platform)", "how": request.copied == nil ? "song" : "search",
                                                    "ok": accepted ? "1" : "0"])
    }
    /// An accepted URL means the system opened a destination, not that playback
    /// began. A cancelled navigation must not later open the web fallback.
    func open(_ request: Handoff, after delay: Duration? = nil, using opener: @escaping @MainActor (URL, @escaping @MainActor (Bool) -> Void) -> Void) {
        let current = ticket
        if let delay {
            Task { @MainActor in
                do { try await Task.sleep(for: delay) } catch { return }
                guard current == ticket else { return }
                open(request, using: opener)
            }
            return
        }
        func fallback() {
            guard current == ticket else { return }
            opener(request.url) { [weak self] accepted in
                guard let self, current == ticket else { return }
                received(request, accepted: accepted)
            }
        }
        // The app itself (a copied name to search): there is no web page to fall back to.
        if NativeMusicLink.isAppRoot(request.url) {
            opener(request.url) { [weak self] accepted in
                guard let self, current == ticket else { return }
                received(request, accepted: accepted, openedNativeApp: accepted)
            }
            return
        }
        guard let native = NativeMusicLink.url(for: request.url, platform: request.platform) else { fallback(); return }
        opener(native) { [weak self] accepted in
            guard let self, current == ticket else { return }
            if accepted { received(request, accepted: true, openedNativeApp: true) }
            else { fallback() }
        }
    }
}

extension Library {
    func listen(_ rawID: WorkID, chooseVersion: Bool = false) {
        let source = catalog.work(catalog.canonicalID(for: rawID))
        let id = source.recognizedSong != nil ? source.id : RecordingVersionsStore.shared.preferredRecording(for: source, library: self) ?? source.id
        let work = catalog.work(id)
        listening.begin(work, platform: playbackPlatform, chooseVersion: chooseVersion, isFallback: false) { [weak self] in
            guard let self else { return .external(nil) }
            return await playLinkedMusicAttempt(id)
        }
    }
    /// Music work eligible for fallback listening (covers both concrete songs and discovered music_work cards).
    func fallbackMusicWork(_ rawID: WorkID) -> Work? {
        guard fallbackPlatform != nil else { return nil }
        let source = catalog.work(catalog.canonicalID(for: rawID))
        let work = catalog.work(RecordingVersionsStore.shared.preferredRecording(for: source, library: self) ?? source.id)
        return (work.isSong || work.isMusicWork) ? work : nil
    }
    /// Apple Music is primary and this song really has nothing playable there: it failed to play,
    /// or the store lookup finished and found no version (REQ-1130 设计稿②). While the lookup is
    /// still running, or when a version exists, the fallback platform stays in the ⋯ menu.
    func prominentFallbackWork(_ rawID: WorkID) -> Work? {
        guard playbackPlatform == .apple, let work = fallbackMusicWork(rawID) else { return nil }
        let source = catalog.work(catalog.canonicalID(for: rawID))
        if listening.appleUnavailableIDs.contains(work.id) || listening.appleUnavailableIDs.contains(source.id) { return work }
        if work.appleMusicURL != nil || source.appleMusicURL != nil { return nil }
        return RecordingVersionsStore.shared.lookupState(for: source, library: self) == .none ? work : nil
    }
    /// The page shows the piece (乐曲) and the player plays a recording of it, or the two are the
    /// same song under different IDs: still one song (anson 11-30, The Story of Us).
    func isSameSong(_ a: WorkID, _ b: WorkID) -> Bool {
        let x = catalog.canonicalID(for: a), y = catalog.canonicalID(for: b)
        if x == y { return true }
        let first = catalog.work(x), second = catalog.work(y)
        guard first.isSong || first.isMusicWork, second.isSong || second.isMusicWork else { return false }
        if catalog.relations(touching: x).contains(where: {
            $0.predicate == .performanceOf && (($0.from == x && $0.to == y) || ($0.from == y && $0.to == x))
        }) { return true }
        for (piece, other) in [(first, y), (second, x)] where piece.isMusicWork {
            let versions = RecordingVersionsStore.shared.versions(for: piece, library: self)
            if (versions.known + versions.candidates).contains(other) { return true }
        }
        let titleA = SongTitlePresentation(first.discovery?.canonicalTitle ?? first.title, isSong: true).title
        let titleB = SongTitlePresentation(second.discovery?.canonicalTitle ?? second.title, isSong: true).title
        guard LeadMatch.same(titleA, titleB, loose: false) else { return false }
        return ScriptFold.sameCredits(first.creator, second.creator)
            || first.isMusicWork || second.isMusicWork
    }
    /// A copied name to search in the platform's own app; never its desktop web search, which is
    /// a blank page on a phone (anson 11-30).
    func searchInApp(_ platform: PlaybackPlatform, query: String) {
        listening.searchInApp(platform, query: query)
    }
    func fallbackActionTitle(for work: Work) -> String? {
        guard let platform = fallbackPlatform else { return nil }
        if work.isSong || work.isMusicWork { return platform.listenTitle }
        if work.isAlbum || work.isPerson { return platform.searchTitle }
        return nil
    }
    func listenOnFallback(_ rawID: WorkID, chooseVersion: Bool = false) {
        guard let platform = fallbackPlatform else { return }
        let source = catalog.work(catalog.canonicalID(for: rawID))
        let id = RecordingVersionsStore.shared.preferredRecording(for: source, library: self) ?? source.id
        let work = catalog.work(id)
        if work.isSong || work.isMusicWork {
            listening.begin(work, platform: platform, chooseVersion: chooseVersion, isFallback: true, appleAttempt: { .external(nil) })
        } else {
            // Albums and artists: the platform's app, with the name already copied.
            let query = [work.title, work.isAlbum ? work.creator : ""].filter { !$0.isEmpty }.joined(separator: " ")
            listening.searchInApp(platform, query: query)
        }
    }
    func importMusicShare(_ text: String) async throws -> WorkID {
        guard let url = PlatformSongLink.importURL(in: text) else { throw CatalogError.invalidLink }
        if PlatformSongLink.parse(url) != nil || PlatformSongLink.isShort(url) {
            let recording = try await domesticCatalog.importSong(url)
            try catalog.merge(.init(works: [recording.work], relations: []))
            return recording.work.id
        }
        return try await catalog.importLink(url.absoluteString, country: country)
    }
}

struct ListeningDestinationPresenter: ViewModifier {
    /// Only one layer presents at a time (0.5.52: 线索 is a cover over the tabs and has its own).
    var active = true
    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL
    /// 「已复制」 is said before the other app takes over, so it is actually seen.
    @State private var copiedNotice: String?
    func body(content: Content) -> some View {
        @Bindable var router = library.listening
        content
            .onChange(of: router.handoff?.id) { _, _ in
                guard active, let request = router.handoff else { return }
                router.handoff = nil
                if let copied = request.copied {
                    withAnimation(.easeOut(duration: 0.18)) { copiedNotice = "已复制「\(copied)」，到\(request.platform.title)里粘贴搜索" }
                    router.open(request, after: .milliseconds(850)) { url, completion in openURL(url, completion: completion) }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation(.easeOut(duration: 0.2)) { copiedNotice = nil }
                    }
                } else {
                    router.open(request) { url, completion in openURL(url, completion: completion) }
                }
            }
            .overlay(alignment: .top) {
                if let copiedNotice {
                    Text(copiedNotice).font(.system(size: 13.5)).lineLimit(2).multilineTextAlignment(.center)
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .glassEffect(in: .capsule).padding(.horizontal, 22).padding(.top, 60)
                        .transition(.opacity).allowsHitTesting(false).accessibilityIdentifier("listening-copied")
                }
            }
            .sheet(item: Binding(get: { active ? router.choice : nil }, set: { router.choice = $0 })) { request in
                ListeningVersionSheet(request: request, router: router)
            }
    }
}

/// 选择版本 (asked for from ⋯): the shop's own sheet, no system list (anson 12-02: 「如果有二级菜单的需求，
/// 重新设计页面去完成这个功能」). Each version is one row; the platform's own search is the last row.
private struct ListeningVersionSheet: View {
    let request: ListeningRouter.Choice
    let router: ListeningRouter
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(request.candidates.isEmpty ? "没找到这首" : "选一个版本").font(.system(size: 17, weight: .semibold))
                Spacer()
                ShopSheetCloseButton(identifier: "listening-close") { router.cancel() }
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(request.candidates) { recording in
                        Button { router.choose(recording, from: request) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(ShopStyle.accent)
                                    .frame(width: 30, height: 30).glassEffect(.regular, in: .circle)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(recording.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                    let meta = [recording.artists.joined(separator: "、"), recording.album, recording.formattedDuration ?? ""]
                                        .filter { !$0.isEmpty }.joined(separator: " · ")
                                    if !meta.isEmpty { Text(meta).font(.system(size: 12)).foregroundStyle(ShopStyle.secondary).lineLimit(1) }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 11).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("listening-version-" + recording.id)
                        ShopStyle.line.frame(height: 0.5).padding(.leading, 42)
                    }
                    Button { router.search(request) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "magnifyingglass").font(.system(size: 13)).frame(width: 30, height: 30)
                            Text("到" + request.platform.title + "里搜「" + request.query + "」").font(.system(size: 15)).lineLimit(2)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 11).contentShape(.rect)
                    }
                    .buttonStyle(.plain).foregroundStyle(ShopStyle.secondary)
                    .accessibilityIdentifier("listening-platform-search")
                }
                .padding(.horizontal, 20)
            }
        }
        .foregroundStyle(ShopStyle.ink)
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .presentationBackground { ShopPageBackdrop() }
        .preferredColorScheme(.dark)
    }
}
