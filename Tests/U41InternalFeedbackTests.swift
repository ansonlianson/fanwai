import XCTest
import UIKit
import CoreHaptics
@testable import Pianwai

@MainActor final class U41InternalFeedbackTests: XCTestCase {
    func testAlbumStorySharesThePinnedRecordingAfterPlaybackChanges() throws {
        let lib = Library(defaults: UserDefaults(suiteName: "U41-" + UUID().uuidString)!, arguments: [], catalog: CatalogStore(cacheURL: nil))
        let song = WorkID(rawValue: "apple:song:941001")!, album = WorkID(rawValue: "apple:album:941003")!
        let paper = "他也承认贝斯对左手并不轻松，音粒很难对齐，换把位和手指触感都会改变音色，强弱不匀的问题反复出现。"
        try lib.catalog.merge(.init(works: [
            .init(id: song, title: "Aliens", creator: "KIRINJI", kind: "歌曲", art: "", detail: "", url: nil, linkedAlbumID: album),
            .init(id: album, title: "3", creator: "", kind: "专辑", art: "", detail: "", url: nil)
        ], relations: []))
        let article = LeadStory(text: paper, subject: "album", url: "", source: "USEN", focusEntityID: album.rawValue)
        let focus = LeadResearch.resolvedStoryFocus(article, rootID: song.rawValue, library: lib)
        XCTAssertEqual(focus, album.rawValue)
        XCTAssertEqual(try XCTUnwrap(ShareCapture.work(try XCTUnwrap(focus), library: lib)).title, "3") // 62 used this subject.
        let story = Story(id: "lead-story:" + song.rawValue, entityID: song.rawValue, title: "", body: paper, source: .init(title: "USEN", url: ""))
        lib.receivePlayback(SimulatorPlaybackFixture(mode: .poolJP, track: ("941001", "Aliens", "KIRINJI")).snapshot)
        let visible = try XCTUnwrap(SeedLibraryBridge.playbackEntity(in: lib))
        let reading = PullOutStorySnapshot(story: story, scope: "关于专辑", subject: focus, allowsRoot: false, readingWork: ShareCapture.sleeve(for: visible))
        lib.receivePlayback(SimulatorPlaybackFixture(mode: .jane).snapshot)
        XCTAssertNotEqual(lib.currentTrack, song)
        guard case .story(let card) = ShareCapture.story(reading.story, readingWork: reading.readingWork, excerpt: paper) else { return XCTFail("Missing share") }
        XCTAssertEqual(card.work.title, "Aliens")
        XCTAssertEqual(card.work.creator, "KIRINJI")
        XCTAssertEqual(card.work.id, song.rawValue)
        XCTAssertEqual(card.source.title, "USEN")
        XCTAssertEqual(card.excerpt, paper)
        let cover = UIImage(contentsOfFile: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("aliens-user-cover.jpg").path)
        for style in StoryShareStyle.allCases {
            let png = try XCTUnwrap(ShareCardRenderer.story(card, style: style, artwork: cover).pngData())
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = style == .paper ? "Aliens-paper.png" : "Aliens-dark.png"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let numbered = SeedGraph.Entity(id: "local:numbered", kind: .song, title: "3", subtitle: "数字歌名", artworkAsset: nil, fallbackGlyph: nil, hook: "", actions: [])
        guard case .story(let numberedCard) = ShareCapture.story(story, readingWork: ShareCapture.sleeve(for: numbered), excerpt: paper) else { return XCTFail() }
        XCTAssertEqual(numberedCard.work.title, "3")
    }

    func testLeavingDuringLocalSaveDoesNotSubmitOrPlayALateHaptic() {
        var scene = UIApplication.State.active
        var taps = 0
        let background = DiscoveryBackground(applicationState: { scene }, completionFeedback: { taps += 1 })
        var job = DiscoveryJob(subjectID: "completed-network", title: "本地存储")
        background.begin(job, status: { _ in }, interrupt: { XCTFail("Unexpected expiration") })
        job.phase = .saving
        background.update(job)
        scene = .inactive
        background.prepareForBackground()
        XCTAssertEqual(background.lastSubmission, "saving-locally")
        scene = .active
        background.finish(job.subjectID, title: job.title, summary: "", success: true)
        XCTAssertEqual(taps, 0)
        background.begin(job, status: { _ in }, interrupt: {})
        background.finish(job.subjectID, title: job.title, summary: "", success: true)
        XCTAssertEqual(taps, 1)
    }

    func testNeedleDropIsTwoDescendingTactileEventsWithoutAudio() throws {
        let result = try NeedleDropFeedback.pattern().exportDictionary()
        let data = try JSONSerialization.data(withJSONObject: result)
        let events = try XCTUnwrap((JSONSerialization.jsonObject(with: data) as? [String: Any])?["Pattern"] as? [[String: Any]]).compactMap { $0["Event"] as? [String: Any] }
        XCTAssertEqual(events.compactMap { $0["EventType"] as? String }, ["HapticTransient", "HapticTransient"])
        XCTAssertEqual(events[0]["Time"] as? Double, 0)
        XCTAssertEqual(try XCTUnwrap(events[1]["Time"] as? Double), 0.072, accuracy: 0.001)
        func parameter(_ key: String, _ index: Int) throws -> Double {
            let values = try XCTUnwrap(events[index]["EventParameters"] as? [[String: Any]])
            return try XCTUnwrap(values.first(where: { $0["ParameterID"] as? String == key })?["ParameterValue"] as? Double)
        }
        XCTAssertGreaterThan(try parameter("HapticIntensity", 0), try parameter("HapticIntensity", 1))
        XCTAssertGreaterThan(try parameter("HapticSharpness", 0), try parameter("HapticSharpness", 1))
    }
}
