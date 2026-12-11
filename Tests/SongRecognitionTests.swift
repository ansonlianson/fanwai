import AVFAudio
import ShazamKit
import XCTest
@testable import Pianwai

final class SongRecognitionTests: XCTestCase {
    let album = "summer's end"
    func song(_ code: String? = nil, album: String = "summer's end", seconds: Double = 245) -> RecognizedSong {
        .init(shazamID: "4477", appleID: "1837522108", appleURL: nil, title: "in the pool", artist: "牛尾憲輔",
              isrc: code, artwork: "", album: album, seconds: seconds)
    }
    func row(_ id: String = "101", title: String = "in the pool", artist: String = "牛尾憲輔",
             album: String = "summer's end", duration: Double = 245, code: String? = nil,
             platform: PlaybackPlatform = .qq) -> PlatformRecording {
        .init(platform: platform, identifier: id, numericID: id, title: title, artists: [artist],
              album: album, seconds: duration, artwork: "", isrc: code)
    }
    func testOnlyMatchingRecordingAndPlatformCanWin() {
        let correct = row()
        XCTAssertEqual(song().resolve([row("2", artist: "CANACANA Family"), row("3", title: "in the pool (Live)"),
            row("4", album: "Live in Tokyo"), row("5", duration: 250), row("6", platform: .netease), correct, correct], platform: .qq), .exact(correct))
    }
    func testISRCMatchAndConflict() {
        let good = row("100", album: "", duration: 0, code: "JPABC2500001")
        XCTAssertEqual(song("JP-ABC-25-00001", album: "", seconds: 0).resolve([good], platform: .qq), .exact(good))
        XCTAssertEqual(song("JPABC2500002").resolve([good], platform: .qq), .missing)
        XCTAssertNil(RecognizedSong.recordingCode("0"))
    }
    func testMissingMetadataNeedsConfirmationIncludingOnlyOneWeakCandidate() {
        let first = row(), second = row("102", album: "Collection")
        XCTAssertEqual(song(nil, album: "", seconds: 0).resolve([first], platform: .qq), .confirm([first]))
        XCTAssertEqual(song().resolve([first, second], platform: .qq), .confirm([first, second]))
    }
    func testShazamOnlyHasNoPlatformIDAndSurvivesDecoding() throws {
        let identity = RecognizedSong(shazamID: "555", appleID: nil, appleURL: nil, title: "Track", artist: "Artist", isrc: nil, artwork: "")
        let work = try XCTUnwrap(identity.work(on: nil))
        XCTAssertEqual(work.id.rawValue, "shazam:song:555")
        XCTAssertNil(work.catalogID); XCTAssertNil(work.platformRecording); XCTAssertNil(work.url)
        let restored = try JSONDecoder().decode(Work.self, from: JSONEncoder().encode(work))
        XCTAssertEqual(restored.recognizedSong, identity)
    }
    @MainActor func testDeniedNoMatchTimeoutAndCancellation() async throws {
        let library = Library(defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                              arguments: [], catalog: CatalogStore(cacheURL: nil))
        let denied = SongRecognition(permission: { false }, resultOverride: { XCTFail("Unexpected microphone request"); return nil })
        denied.start(in: library)
        await Task.yield()
        XCTAssertEqual(denied.phase, .failed(.denied))

        let noMatch = SongRecognition(permission: { true }, resultOverride: { .noMatch(SHSignatureGenerator().signature()) })
        noMatch.start(in: library)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(noMatch.phase, .failed(.noMatch))

        let delayed = SongRecognition(listeningLimit: .milliseconds(80), permission: { true }, resultOverride: {
            try? await Task.sleep(for: .seconds(2))
            return nil
        })
        delayed.start(in: library)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(delayed.phase, .failed(.timeout))
        delayed.start(in: library)
        await Task.yield()
        XCTAssertEqual(delayed.phase, .listening)
        delayed.cancel()
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(delayed.phase, .idle)
    }

    /// 91: a failure names what the reader can act on and keeps the codes for the usage log.
    @MainActor func testFailuresNameTheCauseAndKeepTheirCodes() async throws {
        let library = Library(defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                              arguments: [], catalog: CatalogStore(cacheURL: nil))
        let offlineError = NSError(domain: "com.apple.ShazamKit", code: 202, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: -1009)])
        let offline = SongRecognition(permission: { true }, resultOverride: { .error(offlineError, SHSignatureGenerator().signature()) })
        offline.start(in: library)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(offline.phase, .failed(.offline))

        let ams = NSError(domain: "AMSErrorDomain", code: 306, userInfo: ["AMSStatusCode": 401])
        let core = NSError(domain: "com.apple.ShazamCore", code: 102, userInfo: [NSUnderlyingErrorKey: ams])
        let codes = SongRecognition.codes(NSError(domain: "com.apple.ShazamKit", code: 202, userInfo: [NSUnderlyingErrorKey: core]))
        XCTAssertEqual(codes.code, "ShazamKit:202")
        XCTAssertEqual(codes.under, "AMS:306/401")
        XCTAssertFalse(codes.offline)
        XCTAssertLessThanOrEqual(SongRecognition.codes(NSError(domain: String(repeating: "x", count: 80), code: 1)).code.count, 40)
    }

    @MainActor func testShortcutRequestsRecognitionWithoutStartingExistingLookup() async throws {
        let library = LookupRuntime.shared.library
        library.recognitionRequest = nil
        _ = try await RecognizeSongIntent().perform()
        XCTAssertNotNil(library.recognitionRequest)
        library.recognitionRequest = nil
    }

    /// A supplied commercial excerpt isolates Apple catalog access from Simulator microphone routing.
    @MainActor func testPublicCatalogWithSuppliedExcerpt() async throws {
        guard let path = ProcessInfo.processInfo.environment["RECOGNITION_EXCERPT"] else {
            throw XCTSkip("An explicit reference audio file is required")
        }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let generator = SHSignatureGenerator()
        try generator.append(buffer, at: nil)
        let catalog = SHSession()
        switch await catalog.result(from: generator.signature()) {
        case .match(let match):
            let item = try XCTUnwrap(match.mediaItems.first)
            print("PUBLIC_CATALOG_MATCH", item.title ?? "", item.artist ?? "")
            XCTAssertEqual(item.title?.uppercased(), "KICK BACK")
        case .noMatch: XCTFail("Public catalog returned no match for KICK BACK")
        case .error(let error, _):
            let detail = error as NSError
            XCTFail("Public catalog error " + detail.domain + " " + String(detail.code))
        @unknown default: XCTFail("Unknown public catalog response")
        }
    }

    /// Generated PCM goes through both Apple's signature generator and matcher.
    /// No microphone, public catalog or replayed SHMatch is involved.
    @MainActor func testRealShazamFingerprintsRecognizeAnExcerptInALocalCatalog() async throws {
        let rate = 16_000.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        func signature(start: Int, length: Int) throws -> SHSignature {
            let frames = AVAudioFrameCount(length * Int(rate))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            buffer.frameLength = frames
            let channel = try XCTUnwrap(buffer.floatChannelData)[0]
            for i in 0..<Int(frames) {
                let sample = start * Int(rate) + i
                let t = Double(sample) / rate
                let step = Int(t * 5)
                let envelope = exp(-2.8 * (t * 5 - Double(step)))
                let frequency = 170 + (step * 137 % 631)
                let lead = sin(2 * Double.pi * Double(frequency) * t)
                let overtone = sin(2 * Double.pi * Double(frequency * 3 + 13) * t)
                let bass = sin(2 * Double.pi * Double(95 + (step / 2 * 53 % 151)) * t)
                channel[i] = Float(envelope * (0.44 * lead + 0.22 * overtone) + 0.2 * bass)
            }
            let generator = SHSignatureGenerator()
            try generator.append(buffer, at: nil)
            return generator.signature()
        }
        let catalog = SHCustomCatalog()
        try catalog.addReferenceSignature(signature(start: 0, length: 21),
            representing: [SHMediaItem(properties: [.title: "番外指纹验证", .artist: "本地合成音频"])])
        let session = SHSession(catalog: catalog)
        let result = await session.result(from: try signature(start: 5, length: 9))
        guard case .match(let match) = result else { return XCTFail("The excerpt should match the local reference") }
        XCTAssertEqual(match.mediaItems.first?.title, "番外指纹验证")
    }

    @MainActor func testUnmappedListenGoesToPlatformSearchAndConfirmedLinkSurvivesRelaunch() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "recognition-route-" + UUID().uuidString))
        let router = ListeningRouter(defaults: defaults, catalog: DomesticMusicCatalog())
        let work = try XCTUnwrap(song().work(on: nil))
        router.begin(work, platform: .qq) { nil }
        XCTAssertEqual(router.handoff?.copied, "in the pool 牛尾憲輔")
        XCTAssertNil(router.knownURL(work, platform: .qq))
        router.remember(row(), for: work.id, confirmed: true)
        let cold = ListeningRouter(defaults: defaults, catalog: DomesticMusicCatalog())
        XCTAssertEqual(cold.knownURL(work, platform: .qq), row().url)
        XCTAssertNil(cold.knownURL(work, platform: .netease))
        cold.forget(work.id, platform: .qq)
        let cleared = ListeningRouter(defaults: defaults, catalog: DomesticMusicCatalog())
        XCTAssertNil(cleared.knownURL(work, platform: .qq))
    }
}
