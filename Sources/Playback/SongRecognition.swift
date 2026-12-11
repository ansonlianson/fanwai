import AVFAudio
import Foundation
import Observation
import os
import ShazamKit
import UIKit

@MainActor @Observable final class SongRecognition {
    /// `headphones`: ShazamKit could not listen while the sound goes to earphones (anson 12-09:
    /// with AirPods Pro on it failed every time, off them it recognised the song). `offline`: no
    /// network. `unavailable`: anything else; its code goes to the usage log so it can be named.
    enum Failure: Equatable { case denied, noMatch, timeout, unavailable, headphones, offline, save }
    enum Phase: Equatable {
        case idle, permission, listening, resolving(RecognizedSong)
        case candidates(RecognizedSong, [PlatformRecording]), unmatched(RecognizedSong, serviceOffline: Bool)
        case failed(Failure), ready(WorkID)
    }
    private(set) var phase = Phase.idle
    private(set) var platform = PlaybackPlatform.apple
    @ObservationIgnored private var ticket = UUID()
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private var session: SHManagedSession?
    /// Where this attempt came from (`button` or `shortcut`) and the sound route when it began.
    @ObservationIgnored private var entry = "button"
    private(set) var route = "speaker"
    private static let log = Logger(subsystem: "xyz.fanwai.app", category: "recognition")

    #if DEBUG
    @ObservationIgnored private var debugInput: DebugRecognitionInput?
    #endif
    private let permission: @MainActor () async -> Bool
    private let listeningLimit: Duration
    private let resultOverride: (@MainActor () async -> SHSession.Result?)?

    init(listeningLimit: Duration = .seconds(12),
         permission: @escaping @MainActor () async -> Bool = { await AVAudioApplication.requestRecordPermission() },
         resultOverride: (@MainActor () async -> SHSession.Result?)? = nil) {
        self.listeningLimit = listeningLimit
        self.permission = permission
        self.resultOverride = resultOverride
    }

    func cancel() {
        ticket = UUID()
        job?.cancel(); job = nil
        endListening()
        phase = .idle
    }

    func refreshPermission() {
        if phase == .failed(.denied), AVAudioApplication.shared.recordPermission == .granted {
            phase = .idle
        }
    }

    func start(in library: Library, entry: String = "button") {
        switch phase {
        case .idle, .failed: break
        default: return
        }
        cancel()
        let id = ticket
        self.entry = entry
        platform = library.playbackPlatform
        phase = .permission
        job = Task {
            guard await permission() else {
                if current(id, library) { phase = .failed(.denied); report("denied") }
                return
            }
            guard current(id, library) else { return }
            // From the Action button or Control Center the app may still be coming forward;
            // iOS will not start a recording for an app that is not active yet.
            if entry == "shortcut" { await Self.untilActive() }
            guard current(id, library) else { return }
            route = Self.currentRoute()
            phase = .listening
            after(listeningLimit, id: id, library: library) {
                self.cancel()
                self.phase = .failed(self.inEarphones ? .headphones : .timeout)
                self.report("timeout")
            }
            #if DEBUG && targetEnvironment(simulator)
            if let sample = RecognitionSample.active {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard current(id, library) else { return }
                if sample == .timeout { return }
                if sample == .noMatch { endListening(); phase = .failed(inEarphones ? .headphones : .noMatch); return }
                await resolve(sample.song, id: id, library: library)
                return
            }
            #endif
            let result = await listen()
            guard current(id, library) else { return }
            endListening()
            guard let result else { phase = .failed(.unavailable); report("error", code: "nil"); return }
            switch result {
            case .match(let match):
                guard let item = match.mediaItems.first, let title = item.title, !title.isEmpty,
                      let artist = item.artist, !artist.isEmpty else { phase = .failed(.noMatch); report("nomatch", code: "empty"); return }
                let song = RecognizedSong(shazamID: item.shazamID, appleID: item.appleMusicID,
                    appleURL: item.appleMusicURL, title: title, artist: artist, isrc: item.isrc,
                    artwork: item.artworkURL?.absoluteString ?? "")
                guard song.work(on: nil) != nil else { phase = .failed(.noMatch); report("nomatch", code: "noid"); return }
                report("match")
                await resolve(song, id: id, library: library)
            case .noMatch: phase = .failed(inEarphones ? .headphones : .noMatch); report("nomatch")
            case .error(let error, _): fail(error)
            @unknown default: phase = .failed(.unavailable); report("error", code: "unknown")
            }
        }
    }

    private func listen() async -> SHSession.Result? {
        if let resultOverride { return await resultOverride() }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: DebugRecognitionInput.preference) {
            let input = DebugRecognitionInput()
            debugInput = input
            return try? await input.result()
        }
        #endif
        let managed = SHManagedSession()
        session = managed
        return await managed.result()
    }

    /// The sound goes to earphones: ShazamKit then hears only the room (anson 12-09 evening, 91:
    /// three tries with AirPods Pro, each ran the full 12 s and ended without a result, no error).
    var inEarphones: Bool { route == "bluetooth" || route == "wired" }

    /// Names the failure the reader can act on, and logs the codes behind it.
    private func fail(_ error: Error) {
        let codes = Self.codes(error)
        Self.log.error("recognition failed route=\(self.route, privacy: .public) entry=\(self.entry, privacy: .public) \(codes.code, privacy: .public) \(codes.under, privacy: .public) \(String(describing: error), privacy: .public)")
        if codes.offline { phase = .failed(.offline) }
        else if inEarphones { phase = .failed(.headphones) }
        else { phase = .failed(.unavailable) }
        report("error", code: codes.code, under: codes.under)
    }

    /// `domain:code` of the error and of its innermost underlying error, shortened to fit a usage
    /// property (40 characters), plus whether it is a lost connection.
    nonisolated static func codes(_ error: Error) -> (code: String, under: String, offline: Bool) {
        func short(_ e: NSError) -> String {
            let domain = e.domain.replacingOccurrences(of: "com.apple.", with: "").replacingOccurrences(of: "ErrorDomain", with: "")
            let status = (e.userInfo["AMSStatusCode"] as? Int).map { "/" + String($0) } ?? ""
            return String((domain + ":" + String(e.code) + status).prefix(40))
        }
        var chain = [error as NSError]
        while let next = chain.last?.userInfo[NSUnderlyingErrorKey] as? NSError, chain.count < 6 { chain.append(next) }
        let offline = chain.contains { $0.domain == NSURLErrorDomain && [-1009, -1005, -1001, -1004, -1020].contains($0.code) }
        return (short(chain[0]), chain.count > 1 ? short(chain[chain.count - 1]) : "", offline)
    }

    /// Where the sound goes right now, in the words the usage log keeps.
    static func currentRoute() -> String {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-earphones") { return "bluetooth" }
        #endif
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType else { return "none" }
        switch port {
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return "bluetooth"
        case .headphones, .usbAudio: return "wired"
        case .builtInSpeaker, .builtInReceiver: return "speaker"
        case .airPlay: return "airplay"
        case .carAudio: return "car"
        default: return String(port.rawValue.prefix(24))
        }
    }

    private static func untilActive() async {
        for _ in 0..<30 where UIApplication.shared.applicationState != .active {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
    }

    /// One song-free line per attempt in 匿名使用统计: how it ended, the error codes, the route, the entry.
    private func report(_ result: String, code: String = "", under: String = "") {
        var props = ["result": result, "route": route, "entry": entry]
        if !code.isEmpty { props["code"] = code }
        if !under.isEmpty { props["under"] = under }
        UsageStats.shared.record(.recognize, props)
    }

    private func current(_ id: UUID, _ library: Library) -> Bool {
        id == ticket && !Task.isCancelled && platform == library.playbackPlatform
    }

    private func after(_ delay: Duration, id: UUID, library: Library, action: @escaping @MainActor () -> Void) {
        deadline?.cancel()
        deadline = Task {
            do { try await Task.sleep(for: delay) } catch { return }
            if current(id, library) { action() }
        }
    }

    private func endListening() {
        deadline?.cancel(); deadline = nil
        session?.cancel(); session = nil
        #if DEBUG
        debugInput?.stop(); debugInput = nil
        #endif
    }

    private func resolve(_ original: RecognizedSong, id: UUID, library: Library) async {
        endListening()
        phase = .resolving(original)
        if platform == .apple { finish(original, row: nil, confirmed: false, library: library); return }
        after(.seconds(8), id: id, library: library) {
            self.job?.cancel()
            self.ticket = UUID()
            self.phase = .unmatched(original, serviceOffline: true)
        }
        let song: RecognizedSong
        let rows: [PlatformRecording]
        do {
            #if DEBUG && targetEnvironment(simulator)
            if let sample = RecognitionSample.active, let supplied = sample.candidates(platform) {
                song = original; rows = supplied
            } else if RecognitionSample.active != nil {
                song = original
                rows = try await library.domesticCatalog.search(song.title + " " + song.artist, platform: platform)
                RecognitionSample.active?.warmCover(for: rows)
            } else {
                (song, rows) = try await catalog(original, library: library)
            }
            #else
            (song, rows) = try await catalog(original, library: library)
            #endif
        } catch {
            guard current(id, library) else { return }
            deadline?.cancel()
            phase = .unmatched(original, serviceOffline: true)
            return
        }
        guard current(id, library) else { return }
        deadline?.cancel()
        switch song.resolve(rows, platform: platform) {
        case .exact(let row): finish(song, row: row, confirmed: false, library: library)
        case .confirm(let choices):
            if let original = song.work(on: nil), let url = library.listening.knownURL(original, platform: platform),
               let link = PlatformSongLink.parse(url), let previous = choices.first(where: { $0.matches(link) }) {
                finish(song, row: previous, confirmed: true, library: library)
            } else { phase = .candidates(song, choices) }
        case .missing: phase = .unmatched(song, serviceOffline: false)
        }
    }

    private func catalog(_ song: RecognizedSong, library: Library) async throws -> (RecognizedSong, [PlatformRecording]) {
        async let rows = library.domesticCatalog.search(song.title + " " + song.artist, platform: platform)
        async let enriched = Self.enrich(song, defaultCountry: library.country)
        return try await (enriched, rows)
    }

    /// SHMediaItem has no album or full duration. Only enrich using its exact Apple Music song ID.
    private nonisolated static func enrich(_ song: RecognizedSong, defaultCountry: String) async -> RecognizedSong {
        guard let id = song.appleID else { return song }
        let country = song.appleLink?.pathComponents.dropFirst().first.flatMap { $0.count == 2 ? $0 : nil } ?? defaultCountry
        guard let response = try? await ITunesCatalogService().lookup(id, country: country, entity: nil, kind: .songs),
              let track = response.snapshot.works.first(where: { $0.id.rawValue == "apple:song:" + id }) else { return song }
        var copy = song
        copy.seconds = Double(track.catalogTrack?.milliseconds ?? 0) / 1000
        if let album = track.linkedAlbumID {
            copy.album = response.snapshot.works.first { $0.id == album }?.title ?? ""
        }
        return copy
    }

    func select(_ row: PlatformRecording?, in library: Library) {
        guard platform == library.playbackPlatform else { cancel(); return }
        switch phase {
        case .candidates(let song, let rows) where row == nil || rows.contains(where: { $0 == row }):
            finish(song, row: row, confirmed: row != nil, library: library)
        case .unmatched(let song, _) where row == nil:
            finish(song, row: nil, confirmed: false, library: library)
        default: break
        }
    }

    private func finish(_ song: RecognizedSong, row: PlatformRecording?, confirmed: Bool, library: Library) {
        guard let original = song.work(on: nil), let target = song.work(on: row) else { phase = .failed(.noMatch); return }
        do {
            // Prefer a known story for either verified identity. Reuse only exact IDs.
            let research = LeadResearch.shared
            let preferred = [target, original].first { work in
                let canonical = library.catalog.canonicalID(for: work.id).rawValue
                return research.savedStoryExists(canonical, library: library)
            } ?? target
            try library.catalog.merge(.init(works: [preferred], relations: []))
            let id = library.catalog.canonicalID(for: preferred.id)
            if let row {
                library.listening.remember(row, for: id, confirmed: confirmed)
                if original.id != id { library.listening.remember(row, for: original.id, confirmed: confirmed) }
            } else if platform != .apple {
                // The user chose to read the identification without a verified link on this service.
                library.listening.forget(id, platform: platform)
                if original.id != id { library.listening.forget(original.id, platform: platform) }
            }
            phase = .ready(id)
        } catch { phase = .failed(.save) }
    }
}
