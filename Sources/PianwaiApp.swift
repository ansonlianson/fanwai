import SwiftUI

@main
struct PianwaiApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var library = Self.libraryForLaunch()
    @State private var sourceAvailabilityService = Self.sourceAvailabilityForLaunch()

    private static func libraryForLaunch() -> Library {
        // Covers fetched once stay on the device (see LeadArtwork.warm).
        URLCache.shared = URLCache(memoryCapacity: 48 << 20, diskCapacity: 512 << 20)
        let preferences = preferencesForLaunch()
        UpdateNoticeLaunch.capture(preferences)
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-isolate-data"), arguments.contains("--ui-u37-skip-onboarding") { preferences.set(true, forKey: "onboarding.done.v1") }
        if preferences !== UserDefaults.standard, arguments.contains("--ui-isolate-data"), arguments.contains("--ui-u36-integration") {
            let playback = SimulatorPlaybackFixture(mode: .poolJP, track: ("1840141274", "in the pool", "牛尾宪辅"))
            let library = Library(defaults: preferences, music: playback)
            library.receivePlayback(playback.snapshot)
            if let id = library.currentTrack {
                try? library.catalog.merge(.init(works: [.init(id: id, title: "in the pool", creator: "牛尾宪辅",
                    kind: "歌曲", art: "pool", detail: "summer’s end", url: "https://music.apple.com/jp/song/1840141274")], relations: []))
            }
            LookupRuntime.shared.attach(library)
            return library
        }
        if preferences !== UserDefaults.standard, arguments.contains("--ui-isolate-data"), arguments.contains("--ui-platform-fixtures"),
           !arguments.contains(where: { $0.hasPrefix("--ui-track=") }) {
            return Library(defaults: preferences, music: NoApplePlatformFixture())
        }
        // Isolated visual failure cases, never real playback or user storage.
        if preferences !== UserDefaults.standard, arguments.contains("--ui-isolate-data"),
           let raw = arguments.first(where: { $0.hasPrefix("--ui-artwork=") }),
           ["missing", "failed"].contains(String(raw.dropFirst(13))) {
            let mode = String(raw.dropFirst(13))
            let library = Library(defaults: preferences)
            let id = WorkID(rawValue: "local:artwork-" + mode)!
            let work = Work(id: id, title: "封面检查", creator: "", kind: "歌曲",
                            art: mode == "failed" ? "https://127.0.0.1:9/unavailable.jpg" : "",
                            detail: "", url: nil, linkedCreatorIDs: [])
            try? library.catalog.merge(CatalogSnapshot(works: [work], relations: []))
            library.explore(id)
            return library
        }
        // 0.3 review: any catalogue song, as "--ui-track=<catalog id>|<title>|<artist>".
        if preferences !== UserDefaults.standard,
           let raw = arguments.first(where: { $0.hasPrefix("--ui-track=") }) {
            let parts = raw.dropFirst(11).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            if parts.count >= 3 {
                let library = Library(defaults: preferences, music: SimulatorPlaybackFixture(mode: .poolJP, track: (parts[0], parts[1], parts[2])))
                if arguments.contains("--ui-isolate-data"), arguments.contains("--ui-u41-album"), parts[0] == "941001" {
                    let song = WorkID(rawValue: "apple:song:941001")!
                    let album = WorkID(rawValue: "apple:album:941003")!
                    var art = ""
                    if let path = ProcessInfo.processInfo.environment["PIANWAI_U41_COVER"], path.hasSuffix("/aliens-user-cover.jpg") {
                        art = ObservedArtwork.remember(identity: "U41-Aliens") { UIImage(contentsOfFile: path) } ?? ""
                    }
                    try? library.catalog.merge(.init(works: [
                        .init(id: album, title: "3", creator: "", kind: "专辑", art: art, detail: "", url: nil),
                        .init(id: song, title: "Aliens", creator: "KIRINJI", kind: "歌曲", art: art, detail: "", url: nil, linkedAlbumID: album)
                    ], relations: []))
                }
                DiscoveryReviewReplay.preload(library.catalog)
                return library
            }
        }
        // Both opt-in flags are required; no fixture ever uses real preferences.
        if preferences !== UserDefaults.standard,
           let raw = arguments.first(where: { $0.hasPrefix("--ui-playback=") }),
           let mode = SimulatorPlaybackFixture.Mode(rawValue: String(raw.dropFirst(14))) {
            let playback = SimulatorPlaybackFixture(mode: mode)
            let library = Library(defaults: preferences, music: playback)
            if arguments.contains("--ui-reset") {
                if mode == .libraryArtwork {
                    library.receivePlayback(playback.snapshot)
                    library.explore(WorkID(rawValue: "apple:song:1857886409")!)
                } else {
                    library.explore(.pool)
                    library.open(mode == .unidentified ? .film : .jane)
                }
            }
            return library
        }
        #endif
        return LookupRuntime.shared.libraryForApp(defaults: preferences)
    }

    private static func preferencesForLaunch() -> UserDefaults {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let suite = isolatedUISuite(arguments), let preferences = UserDefaults(suiteName: suite) {
            if arguments.contains("--ui-reset") { preferences.removePersistentDomain(forName: suite) }
            if arguments.contains("--ui-isolate-data"),
               let raw = arguments.first(where: { $0.hasPrefix("--ui-platform=") }),
               let platform = PlaybackPlatform(rawValue: String(raw.dropFirst("--ui-platform=".count))) {
                preferences.set(platform.rawValue, forKey: "playback.platform.v1")
            }
            if arguments.contains("--ui-isolate-data"), arguments.contains("--ui-onboarding-done") {
                preferences.set(true, forKey: "onboarding.done.v1")
                preferences.set(true, forKey: "domestic.platformAsked")
            }
            return preferences
        }
        #endif
        return .standard
    }

    private static func isolatedUISuite(_ arguments: [String]) -> String? {
        guard let argument = arguments.first(where: { $0.hasPrefix("--ui-state=") }) else { return nil }
        let name = String(argument.dropFirst(11))
        guard !name.isEmpty, name.count <= 80,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return "Pianwai.UIReview." + name
    }

    private static func sourceAvailabilityForLaunch() -> SourceAvailabilityService {
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        // An independent valid preferences suite and explicit response mode are
        // both required. This does not reset preferences a second time or alter
        // the original source, claim, URL, or external-opening action.
        if let suite = isolatedUISuite(arguments), UserDefaults(suiteName: suite) != nil,
           let raw = arguments.first(where: { $0.hasPrefix("--ui-source-response=") }) {
            let mode = String(raw.dropFirst("--ui-source-response=".count))
            if ["404", "403", "timeout"].contains(mode) {
                return SourceAvailabilityService(loadResponse: { request in
                    try Task.checkCancellation()
                    if mode == "timeout" { throw URLError(.timedOut) }
                    guard let url = request.url, let status = Int(mode),
                          let response = HTTPURLResponse(url: url, statusCode: status,
                                                         httpVersion: "HTTP/1.1", headerFields: nil) else {
                        throw URLError(.badServerResponse)
                    }
                    return response
                })
            }
        }
        #endif
        return .shared
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data"), ProcessInfo.processInfo.arguments.contains("--req1203-plate") {
                    GeometryReader { geo in
                        let r = geo.size.width / 402
                        Image(uiImage: ShopPlates.shared.worldImage("world/wall-top.jpg")).resizable()
                            .frame(width: geo.size.width, height: ShopWorld.wallTopRect.height * r)
                            .offset(y: ShopWorld.wallTopRect.minY * r)
                    }.ignoresSafeArea()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data"), ProcessInfo.processInfo.arguments.contains("--ui-u36-integration") {
                    if ProcessInfo.processInfo.arguments.contains("--ui-u41-transfer") {
                        U41IslandTransferScreen()
                    } else { U36LookupIntegrationReview() }
                } else if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data"), ProcessInfo.processInfo.arguments.contains("--ui-u21-artwork") {
                    U21ArtworkFixture()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-r3-island") {
                    V0548IslandReview()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-story-quotes") {
                    V0548StoryQuotesReview()
                } else if ProcessInfo.processInfo.arguments.contains("--ui-story-ab") {
                    StoryABReview()
                } else if ProcessInfo.processInfo.arguments.contains("-designGallery") {
                    DesignGallery()
                } else { RootView() }
                #else
                RootView()
                #endif
            }
                .environment(library)
                .modifier(StarFeedbackConsentPresenter())
                .environment(\.sourceAvailabilityService, sourceAvailabilityService)
                .tint(library.visualDirection.accent)
                .onOpenURL { url in
                    UsageStats.shared.cameFrom(url)
                    Task { await LookupCoordinator.shared.handle(url, library: library) }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        LookupCoordinator.shared.openPending(in: library)
                        UsageStats.shared.foreground()
                        Task { await ResultFeedbackOutbox.shared.flush(); await StarFeedbackOutbox.shared.flush() }
                    } else if phase == .background {
                        library.flushPendingWritesBeforeTermination()
                        UsageStats.shared.flushNow()
                    }
                }
                .task {
                    #if DEBUG && targetEnvironment(simulator)
                    if ProcessInfo.processInfo.arguments.contains("-designGallery") || ProcessInfo.processInfo.arguments.contains("--ui-u21-artwork") { return }
                    #endif
                    LookupRuntime.shared.attach(library)
                    await LookupActivityController.shared.reconcile(LookupCoordinator.shared.store.records)
                    LookupCoordinator.shared.openPending(in: library)
                    library.startServices()
                    ResultFeedbackOutbox.shared.start()
                    StarFeedbackOutbox.shared.start()
                    await ResultFeedbackOutbox.shared.flush()
                    await StarFeedbackOutbox.shared.flush()
                }
        }
    }
}
