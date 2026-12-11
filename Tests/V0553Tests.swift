import XCTest
import UIKit
@testable import Pianwai

/// 0.5.53 (anson 12-02): who to search for on 网易云 / QQ, and sites that cannot be reached without a VPN.
@MainActor final class V0553Tests: XCTestCase {
    func testAPieceIsSearchedByItsSingerNeverItsComposer() {
        var piece = Work(id: WorkID(rawValue: "local:shiroku")!, title: "白く優しく", creator: "堀込高樹", kind: "音乐作品", art: "", detail: "", url: nil, linkedCreatorIDs: [])
        piece.discovery = DiscoveryIdentity(layer: .musicWork, canonicalTitle: "白く優しく", composer: "堀込高樹")
        XCTAssertEqual(ListeningRouter.searchArtist(piece), "", "a piece with no known singer is searched by its title alone")
        piece.discovery?.performers = "我那覇美奈"
        XCTAssertEqual(ListeningRouter.searchArtist(piece), "我那覇美奈")
        XCTAssertEqual(RecordingCatalogMatch.query(for: piece), "白く優しく 我那覇美奈")
        let song = Work(id: WorkID(rawValue: "local:sunny")!, title: "晴天", creator: "周杰伦", kind: "歌曲", art: "", detail: "", url: nil, linkedCreatorIDs: [])
        XCTAssertEqual(ListeningRouter.searchArtist(song), "周杰伦")
    }

    func testTheSingersRecordingCountsAsThePiecesVersion() {
        var piece = Work(id: WorkID(rawValue: "local:shiroku")!, title: "白く優しく", creator: "堀込高樹", kind: "音乐作品", art: "", detail: "", url: nil, linkedCreatorIDs: [])
        piece.discovery = DiscoveryIdentity(layer: .musicWork, canonicalTitle: "白く優しく", composer: "堀込高樹", performers: "我那覇美奈")
        let recording = Work(id: WorkID(rawValue: "apple:song:1")!, title: "白く優しく", creator: "我那覇美奈", kind: "歌曲", art: "", detail: "", url: nil, linkedCreatorIDs: [])
        XCTAssertTrue(RecordingVersionsStore.qualifiesAsRepresentative(recording, source: piece))
        let stranger = Work(id: WorkID(rawValue: "apple:song:2")!, title: "白く優しく", creator: "Someone Else", kind: "歌曲", art: "", detail: "", url: nil, linkedCreatorIDs: [])
        XCTAssertFalse(RecordingVersionsStore.qualifiesAsRepresentative(stranger, source: piece))
    }

    func testASiteThatDoesNotAnswerIsSkippedAfterOneTry() async throws {
        let calls = Counter()
        let http = PublicDatabaseHTTP(directory: nil, paced: false, loader: { _ in
            await calls.add(); throw URLError(.timedOut)
        })
        let entity = URL(string: "https://www.wikidata.org/wiki/Special:EntityData/Q1.json")!
        let search = URL(string: "https://en.wikipedia.org/w/api.php?action=query&format=json")!
        do { _ = try await http.get(entity); XCTFail("expected a failure") } catch {}
        let started = Date()
        do { _ = try await http.get(search); XCTFail("expected a failure") } catch {}
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "the second Wikimedia request must not wait for a timeout")
        let count = await calls.value
        XCTAssertEqual(count, 1, "all Wikimedia sites are skipped together after one site did not answer")
        let isUnreachable = await http.isUnreachable(URL(string: "https://commons.wikimedia.org/x")!)
        XCTAssertTrue(isUnreachable)
        let other = await http.isUnreachable(URL(string: "https://musicbrainz.org/ws/2/x")!)
        XCTAssertFalse(other)
    }

    func testABadAnswerIsNotTakenForAnUnreachableSite() {
        XCTAssertTrue(PublicDatabaseHTTP.unreachable(URLError(.timedOut)))
        XCTAssertTrue(PublicDatabaseHTTP.unreachable(URLError(.networkConnectionLost)))
        XCTAssertFalse(PublicDatabaseHTTP.unreachable(URLError(.notConnectedToInternet)), "the whole phone offline is not one site")
        XCTAssertFalse(PublicDatabaseHTTP.unreachable(CatalogError.notFound))
    }

    /// 「灵动岛后台查的时候经常会查到一半中断」: the connection dropping while the reader is away
    /// pauses the island with 「回到番外继续」 instead of failing it.
    func testLosingTheConnectionWhileAwayPausesTheIsland() async throws {
        var state: UIApplication.State = .active
        var updates: [LookupActivityAttributes.ContentState] = []
        var ended = 0
        let island = DiscoveryIsland(presenter: .init(start: { _, _ in "activity" }, update: { _, s in updates.append(s) }, end: { _, _, _ in ended += 1 }))
        let background = DiscoveryBackground(applicationState: { state }, timeRemaining: { 25 }, island: island, completionFeedback: {})
        let job = DiscoveryJob(subjectID: "v0553-away", title: "白く優しく")
        var stopped = false
        background.begin(job, card: .init(artist: "我那覇美奈", album: "", artwork: nil), status: { _ in }, interrupt: { stopped = true })
        XCTAssertFalse(background.isAway(job.subjectID), "a failure the reader watched happen stays a failure")
        state = .background
        background.prepareForBackground()
        XCTAssertTrue(background.isAway(job.subjectID))
        await background.pause(job.subjectID)
        XCTAssertEqual(updates.last?.state, "paused")
        XCTAssertEqual(updates.last?.step, "回到番外继续")
        XCTAssertEqual(ended, 0, "the island stays until 番外 is opened")
        XCTAssertFalse(stopped, "the lookup already ended; nothing else is stopped")
        XCTAssertFalse(background.isAway(job.subjectID))

        XCTAssertTrue(LeadResearch.lostConnection(URLError(.networkConnectionLost)))
        XCTAssertTrue(LeadResearch.lostConnection(URLError(.timedOut)))
        XCTAssertTrue(LeadResearch.lostConnection(StoryModelError.connection))
        XCTAssertTrue(LeadResearch.lostConnection(LeadResearchClient.Failure.http(502)))
        XCTAssertFalse(LeadResearch.lostConnection(URLError(.cancelled)))
        XCTAssertFalse(LeadResearch.lostConnection(LeadResearchClient.Failure.badReply), "a malformed answer is not retried for free")
        XCTAssertFalse(LeadResearch.lostConnection(StoryModelError.insufficientBalance))
        XCTAssertFalse(LeadResearch.lostConnection(LeadResearchClient.Failure.http(401)))
    }

    /// 「Aubrey」 in 线索: two covers, then fallback sleeves — Apple refused the rest of the minute.
    func testSongCoversAskTheLikelyStoreFirstAndQueueForApplesLimit() async {
        XCTAssertEqual(LeadArtwork.storeOrder("AubreyPerry Como", ["cn", "jp", "us"]), ["us", "cn", "jp"])
        XCTAssertEqual(LeadArtwork.storeOrder("白く優しく我那覇美奈", ["cn", "jp", "us"]), ["jp", "cn", "us"])
        XCTAssertEqual(LeadArtwork.storeOrder("晴天周杰伦", ["cn", "jp", "us"]), ["cn", "jp", "us"])
        XCTAssertEqual(LeadArtwork.storeOrder("Café Beyoncé", ["cn", "jp", "us"]).first, "us")

        let limiter = ITunesRequestLimiter()
        let search = URL(string: "https://itunes.apple.com/search?term=Aubrey")!
        let lookup = URL(string: "https://itunes.apple.com/lookup?id=1")!
        for _ in 0..<(ITunesRequestLimiter.perMinute - 4) {
            let granted = await limiter.waitForSlot(search, patience: 0)
            XCTAssertTrue(granted)
        }
        let overBudget = await limiter.waitForSlot(search, patience: 0)
        XCTAssertFalse(overBudget, "covers leave the last slots of the minute to search")
        do { try await limiter.charge(search) } catch { XCTFail("search still has its reserve") }
        await limiter.refused(search)
        let afterRefusal = await limiter.waitForSlot(search, reserve: 0, patience: 5)
        XCTAssertFalse(afterRefusal, "after a 403 nothing more is searched")
        do { try await limiter.charge(search); XCTFail("expected throttled") } catch {}
        do { try await limiter.charge(lookup) } catch { XCTFail("a refused search does not hold back lookups") }
    }

    func testAWikidataTimeoutIsNotCalledBeingOffline() {
        XCTAssertEqual(KnowledgeError.message(URLError(.timedOut)), "连不上维基数据，已有资料仍可浏览。")
        XCTAssertEqual(KnowledgeError.message(URLError(.notConnectedToInternet)), "手机没有联网，已有资料仍可浏览。")
    }

    /// Island B: a lookup continued on return asks the relay under the same run with the same prompt,
    /// so the answers the relay finished after the phone left come straight back.
    func testAContinuedLookupKeepsItsRunAndSendsTheSamePrompt() throws {
        let topic = ResearchTopic(id: "apple:song:1", title: "白く優しく", creator: "我那覇美奈", album: "", layer: "recording")
        let source = ResearchSource(id: "S1", url: "https://example.org/a", title: "a", publisher: "example", text: "本文", purposes: [.story])
        let first = ResearchMaterialPacket(topic: topic, queries: [], sources: [source], fetchedAt: Date(), searchSeconds: 1.2, fetchSeconds: 0.4, searches: 5, fetches: 1)
        let later = ResearchMaterialPacket(topic: topic, queries: [], sources: [source], fetchedAt: Date().addingTimeInterval(600), searchSeconds: 3.9, fetchSeconds: 2.1, searches: 5, fetches: 1)
        XCTAssertEqual(try ResearchWriter.prompt("规则", packet: first), try ResearchWriter.prompt("规则", packet: later))

        let jobs = DiscoveryJobs(directory: nil)
        let subject = LeadSubject(id: "apple:song:1", kind: .song, title: "白く優しく", creator: "我那覇美奈", album: "")
        jobs.start(subject, userInitiated: true)
        let run = try XCTUnwrap(jobs.values[subject.id]?.run)
        jobs.start(subject, userInitiated: true, run: run)
        XCTAssertEqual(jobs.values[subject.id]?.run, run)
        jobs.start(subject, userInitiated: true)
        XCTAssertNotEqual(jobs.values[subject.id]?.run, run, "a new lookup gets a new run")
        XCTAssertEqual(TrialRelay.Lookup(subjectID: subject.id, title: "t", creator: "c", run: run).run, run)
    }

    /// TestFlight 12-02 09:34 「不能跨段选择文字分享啊」: the story is one text — every paragraph and an
    /// opened original — and each name is underlined once, where it first appears.
    func testTheStoryIsOneTextWithEachNameMarkedOnce() {
        let quote = StoryQuote(translation: "总之就是想让你用日语来唱", original: "日本語で歌ってほしい", speaker: "n-buna")
        let body = "Jeremy Quartus记得要求很直接。\n\nJeremy Quartus此前一直自己写歌：“总之就是想让你用日语来唱”。\n\nJeremy Quartus说自己被放了进去。"
        let story = Story(id: "s", entityID: "apple:song:1", title: "", body: body, source: Source(title: "", url: ""),
                          mentions: ["Jeremy Quartus"], quotes: [quote])
        let links = StoryTextLinks(story: story)
        let view = StoryBodyText(paragraphs: StoryQuoteLayout.paragraphs(story), quotes: [quote], links: links, size: 16,
                                 open: [quote.translation], onName: { _ in }, onQuote: { _ in })
        let built = view.build()
        let text = built.text.string
        XCTAssertTrue(text.contains("要求很直接") && text.contains("被放了进去") && text.contains("日本語で歌ってほしい"), "paragraphs and the opened original share one text")
        var underlined = 0
        built.text.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: built.text.length)) { value, range, _ in
            if value != nil, (built.text.string as NSString).substring(with: range) == "Jeremy Quartus" { underlined += 1 }
        }
        XCTAssertEqual(underlined, 1, "a name is marked once")
        XCTAssertEqual(built.blocks.count, 1)
        XCTAssertEqual(built.paragraphs.count, 3, "a long press can take any of the three paragraphs")
    }

    /// 唱片墙 (anson 12-02): only music is kept.
    func testOnlyMusicCanBeKept() {
        XCTAssertEqual(WorkVerb.save(.song), "收藏")
        XCTAssertEqual(WorkVerb.save(.album), "收藏")
        for kind in [SeedGraph.Kind.film, .tv, .book, .manga, .game, .video, .person] { XCTAssertNil(WorkVerb.save(kind)) }
    }

    func testThePrimaryPlatformsButtonSaysPlay() {
        XCTAssertEqual(PlaybackPlatform.playTitle, "播放")
        XCTAssertEqual(PlaybackPlatform.netease.listenTitle, "去网易云听", "the fallback still says where it goes")
    }
}

private actor Counter {
    private(set) var value = 0
    func add() { value += 1 }
}
