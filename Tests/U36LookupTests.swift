import XCTest
import UIKit
@testable import Pianwai

@MainActor final class U36LookupTests: XCTestCase {
    private let subject = LeadSubject(id: "local:u36-song", kind: .song, title: "同一首歌", creator: "艺人", album: "专辑")

    func testLockControlArtworkIsASystemSymbol() throws {
        let glyph = try XCTUnwrap(UIImage(named: "LookupVinylGlyph"))
        XCTAssertTrue(glyph.isSymbolImage)
        let image = UIGraphicsImageRenderer(size: .init(width: 100, height: 100)).image { context in
            UIColor.black.setFill(); context.fill(.init(x: 0, y: 0, width: 100, height: 100))
            glyph.withTintColor(.white, renderingMode: .alwaysOriginal).draw(in: .init(x: 10, y: 10, width: 80, height: 80))
        }
        let attachment = XCTAttachment(image: image); attachment.name = "U36-native-vinyl-symbol"
        attachment.lifetime = .keepAlways; add(attachment)
    }

    func testElapsedStageClockDoesNotRestartForEveryPageOrName() throws {
        var clock = Date(timeIntervalSince1970: 1000)
        let jobs = DiscoveryJobs(directory: nil, clock: { clock })
        jobs.start(subject, userInitiated: true)
        clock += 8; jobs.event(.search("资料"), id: subject.id)
        clock += 4; jobs.event(.read(URL(string: "https://example.com/source")!), id: subject.id)
        XCTAssertEqual(jobs.values[subject.id]?.stageStartedAt, Date(timeIntervalSince1970: 1000))
        clock += 3; jobs.event(.received(2), id: subject.id)
        let checking = try XCTUnwrap(jobs.values[subject.id]?.stageStartedAt)
        clock += 7; jobs.event(.checking("作品", 1, 2), id: subject.id)
        XCTAssertEqual(jobs.values[subject.id]?.stageStartedAt, checking)
        clock += 2; jobs.event(.saving, id: subject.id)
        XCTAssertEqual(LookupStage.of(jobs.values[subject.id]!.phase), .organizing)
        XCTAssertEqual(jobs.values[subject.id]?.stageStartedAt, clock)
        clock += 1; jobs.finish(subject.id, story: .notFound)
        XCTAssertEqual(LookupStage.of(jobs.values[subject.id]!.phase), .saved)
    }

    func testSystemEntryKeepsOneBackgroundOwnerAndNoExtraSuccessHaptic() {
        var haptics = 0
        let background = DiscoveryBackground(applicationState: { .active }, completionFeedback: { haptics += 1 })
        XCTAssertTrue(background.claimForIntent(subject.id))
        var status = ""
        let job = DiscoveryJob(subjectID: subject.id, title: subject.title)
        background.begin(job, status: { status = $0 }, interrupt: { XCTFail() })
        background.prepareForBackground()
        XCTAssertEqual(status, "intent-running")
        XCTAssertEqual(background.lastSubmission, "not-requested")
        background.finish(subject.id, title: subject.title, summary: "", success: true)
        XCTAssertEqual(haptics, 0)
        XCTAssertFalse(LookupBackgroundOwner.intent.allowsCustomActivity)
        XCTAssertFalse(LookupBackgroundOwner.application.allowsCustomActivity)
        background.releaseIntent(subject.id)
        background.begin(job, status: { _ in }, interrupt: {})
        XCTAssertFalse(background.claimForIntent(subject.id), "An App-owned lookup must be joined")
        background.finish(subject.id, title: subject.title, summary: "", success: true)
        XCTAssertEqual(haptics, 1)
    }

    func testSavedHandoffSurvivesRelaunchAndOnlyOpensItsOwnTask() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var receipt = LookupTaskReceipt(subject: subject, artwork: "pool")
        receipt.state = .saved; receipt.stage = .saved
        try LookupTaskStore(directory: directory).put(receipt)
        let reopened = LookupTaskStore(directory: directory)
        XCTAssertEqual(reopened.pending?.id, receipt.id)
        XCTAssertEqual(reopened.record(from: receipt.url)?.subjectID, subject.id)
        XCTAssertNil(reopened.record(from: URL(string: "fanwai://task/../../other")!))
        try reopened.markViewed(receipt.id)
        XCTAssertNil(LookupTaskStore(directory: directory).pending)
        let laterSubject = LeadSubject(id: "local:later-song", kind: .song, title: "另一首", creator: "艺人", album: "专辑")
        let later = LookupTaskReceipt(subject: laterSubject, artwork: "", date: receipt.createdAt.addingTimeInterval(1))
        try reopened.put(later)
        receipt.viewedAt = nil; receipt.lastRequestedAt = later.createdAt.addingTimeInterval(1)
        try reopened.put(receipt)
        XCTAssertEqual(LookupTaskStore(directory: directory).pending?.id, receipt.id,
                       "Reopening an older saved task must retain the latest explicit entry")
    }

    func testRealWorkerDeduplicatesAndSavedResultIsReused() async throws {
        let calls = U36Counter()
        let (library, defaults, _) = try fixture()
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }
        let jobs = DiscoveryJobs(directory: nil)
        let research = LeadResearch(researchOperation: { _ in
            await calls.add(); try await Task.sleep(for: .milliseconds(80)); return .init(leads: [], story: nil)
        }, evidenceCache: .init(directory: nil), diagnostics: .init(directory: nil), processedDirectory: nil,
           metadataRefinement: { cards, _ in cards }, jobs: jobs)
        let coordinator = LookupCoordinator(store: LookupTaskStore(directory: nil), research: research)
        let prepared = try coordinator.prepare(WorkID(rawValue: subject.id)!, in: library)
        XCTAssertTrue(coordinator.reserveIntent(prepared))
        let run = Task { try await coordinator.run(prepared, library: library) }
        for _ in 0..<100 where !((await calls.value) > 0) { await Task.yield() }
        let duplicate = try coordinator.prepare(WorkID(rawValue: subject.id)!, in: library)
        XCTAssertEqual(duplicate.receipt.id, prepared.receipt.id)
        XCTAssertFalse(duplicate.needsWorker)
        try await run.value
        XCTAssertEqual(coordinator.lastReceipt?.state, .saved)
        let cached = try coordinator.prepare(WorkID(rawValue: subject.id)!, in: library)
        XCTAssertFalse(cached.needsWorker)
        XCTAssertEqual(cached.receipt.id, prepared.receipt.id)
        let count = await calls.value
        XCTAssertEqual(count, 1)
        coordinator.open(prepared.receipt, library: library)
        XCTAssertEqual(library.focus.rawValue, subject.id)
        XCTAssertEqual(coordinator.openRequest?.subjectID, subject.id)
        let session = NowSession(arguments: [], defaults: defaults)
        let song = SeedLibraryBridge.entity(for: WorkID(rawValue: subject.id)!, in: library)
        session.openLookup(song)
        let next = SeedGraph.Entity(id: "local:other-song", kind: .song, title: "另一首", subtitle: "艺人",
                                    artworkAsset: nil, fallbackGlyph: nil, hook: "", actions: [])
        session.receiveLiveTrack(next)
        XCTAssertEqual(session.entityID, subject.id)
        XCTAssertEqual(session.pendingEntity?.id, next.id)
        coordinator.didPresent(try XCTUnwrap(coordinator.openRequest))
        XCTAssertNil(coordinator.store.pending)
    }

    func testCancelAndDiskFailureNeverBecomeSavedSuccess() async throws {
        let (library, defaults, _) = try fixture()
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }
        let jobs = DiscoveryJobs(directory: nil)
        let research = LeadResearch(researchOperation: { _ in
            try await Task.sleep(for: .seconds(20)); return .init(leads: [], story: nil)
        }, evidenceCache: .init(directory: nil), diagnostics: .init(directory: nil), processedDirectory: nil,
           metadataRefinement: { cards, _ in cards }, jobs: jobs)
        let coordinator = LookupCoordinator(store: LookupTaskStore(directory: nil), research: research)
        let prepared = try coordinator.prepare(WorkID(rawValue: subject.id)!, in: library)
        let run = Task { try await coordinator.run(prepared, library: library) }
        for _ in 0..<100 where jobs.values[subject.id]?.active != true { await Task.yield() }
        coordinator.cancel(prepared.receipt.id)
        do { try await run.value; XCTFail("Cancellation must not succeed") } catch {}
        XCTAssertEqual(coordinator.store.records[prepared.receipt.id]?.state, .stopped)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file); defer { try? FileManager.default.removeItem(at: file) }
        let failing = LookupTaskStore(directory: file)
        XCTAssertThrowsError(try failing.put(LookupTaskReceipt(subject: subject, artwork: "")))
        XCTAssertNil(failing.pending, "A failed disk write cannot publish a saved receipt")
        let failedJobs = DiscoveryJobs(directory: nil)
        let failedResearch = LeadResearch(researchOperation: { _ in .init(leads: [], story: nil) },
            evidenceCache: .init(directory: nil), diagnostics: .init(directory: nil), processedDirectory: file,
            metadataRefinement: { cards, _ in cards }, jobs: failedJobs)
        let failedCoordinator = LookupCoordinator(store: LookupTaskStore(directory: nil), research: failedResearch)
        let failingTask = try failedCoordinator.prepare(WorkID(rawValue: subject.id)!, in: library)
        do { try await failedCoordinator.run(failingTask, library: library); XCTFail("Unsaved report must fail") } catch {}
        XCTAssertEqual(failedJobs.values[subject.id]?.phase, .failed)
        XCTAssertEqual(failedCoordinator.lastReceipt?.state, .failed)
        let retry = try failedCoordinator.prepare(WorkID(rawValue: subject.id)!, in: library)
        XCTAssertEqual(retry.receipt.state, .running, "An unsaved preview is not a saved cache")
        XCTAssertTrue(retry.needsWorker)
    }

    func testDatabaseOnlyResultAlsoRequiresDurableSave() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        for failWrite in [false, true] {
            let (library, defaults, _) = try fixture()
            defaults.removePersistentDomain(forName: defaultsSuite)
            let settings = StoryModelSettings(defaults: defaults, keychain: .init(service: defaultsSuite))
            XCTAssertNil(settings.configuration())
            let jobs = DiscoveryJobs(directory: nil)
            let research = LeadResearch(researchOperation: { _ in XCTFail("No model is configured"); return .init(leads: [], story: nil) },
                evidenceCache: .init(directory: nil), diagnostics: .init(directory: nil), processedDirectory: failWrite ? file : nil,
                metadataRefinement: { cards, _ in cards }, jobs: jobs, modelSettings: settings,
                databaseOperation: { _, _, _ in .init() })
            let coordinator = LookupCoordinator(store: LookupTaskStore(directory: nil), research: research)
            let prepared = try coordinator.prepare(WorkID(rawValue: subject.id)!, in: library)
            if failWrite {
                do { try await coordinator.run(prepared, library: library); XCTFail("Database-only disk failure must fail") } catch {}
                XCTAssertEqual(coordinator.lastReceipt?.state, .failed)
                XCTAssertFalse(research.hasAcceptedReport(subject.id))
            } else {
                try await coordinator.run(prepared, library: library)
                XCTAssertEqual(coordinator.lastReceipt?.state, .saved)
                XCTAssertTrue(research.hasAcceptedReport(subject.id))
            }
        }
    }

    private let defaultsSuite = "U36LookupTests." + UUID().uuidString
    private func fixture() throws -> (Library, UserDefaults, CatalogStore) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsSuite))
        let catalog = CatalogStore(cacheURL: nil)
        let id = WorkID(rawValue: subject.id)!
        try catalog.merge(.init(works: [.init(id: id, title: subject.title, creator: subject.creator,
            kind: "歌曲", art: "pool", detail: subject.album, url: nil)], relations: []))
        return (Library(defaults: defaults, arguments: [], catalog: catalog), defaults, catalog)
    }
}

private actor U36Counter {
    var value = 0
    func add() { value += 1 }
}
