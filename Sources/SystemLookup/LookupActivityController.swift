@preconcurrency import ActivityKit
import UIKit

@MainActor
final class LookupActivityController {
    static let shared = LookupActivityController()
    private var activities: [UUID: String] = [:]
    private var latest: [UUID: LookupTaskReceipt] = [:]
    private var updateTask: Task<Void, Never>?

    func reconcile(_ records: [UUID: LookupTaskReceipt]) async {
        // 0.5.51: a lookup opened from the Action Button may have started 番外's own (R3) activity before
        // this launch-time sweep runs; that one is live, not an orphan.
        let live = Set(DiscoveryIsland.shared.activities.values)
        for activity in Activity<LookupActivityAttributes>.activities where !live.contains(activity.id) {
            guard let id = UUID(uuidString: activity.attributes.jobID), let record = records[id] else {
                await activity.end(dismissalPolicy: .immediate)
                continue
            }
            if record.state == .running { activities[id] = activity.id }
            else { await activity.end(content(record), dismissalPolicy: .after(.now.addingTimeInterval(60))) }
        }
    }

    /// Returns false for BOTH production background owners. Enabling B there
    /// would create a second lookup activity; this remains an explicit blocker.
    @discardableResult
    func start(_ receipt: LookupTaskReceipt, owner: LookupBackgroundOwner, image: UIImage? = nil) async throws -> Bool {
        guard owner.allowsCustomActivity else { return false }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        // A process can disappear while a system presentation survives it.
        // Close those orphaned presentations before this single-task review.
        for activity in Activity<LookupActivityAttributes>.activities {
            await activity.end(dismissalPolicy: .immediate)
        }
        activities.removeAll(); latest.removeAll()
        let filename = receipt.id.uuidString
        var artworkFile: String?
        if let image, let destination = LookupArtworkFiles.file(filename) {
            let format = UIGraphicsImageRendererFormat(); format.scale = 2
            let thumb = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: format).image { _ in
                image.draw(in: CGRect(x: 0, y: 0, width: 100, height: 100))
            }
            if let bytes = thumb.jpegData(compressionQuality: 0.9) {
                try bytes.write(to: destination, options: .atomic); artworkFile = filename
            }
        }
        let attributes = LookupActivityAttributes(jobID: receipt.id.uuidString, style: "B",
            trackTitle: receipt.title, artist: receipt.artist, album: receipt.album, artworkFile: artworkFile)
        let activity = try Activity.request(attributes: attributes, content: content(receipt), pushType: nil)
        activities[receipt.id] = activity.id
        return true
    }
    func update(_ receipt: LookupTaskReceipt) {
        guard activities[receipt.id] != nil else { return }
        latest[receipt.id] = receipt
        guard updateTask == nil else { return }
        updateTask = Task { [weak self] in
            guard let self else { return }
            while let (id, record) = self.latest.first {
                self.latest[id] = nil
                guard let activityID = self.activities[id],
                      let activity = Activity<LookupActivityAttributes>.activities.first(where: { $0.id == activityID }) else { continue }
                let content = self.content(record)
                if record.state == .running {
                    await activity.update(content)
                } else {
                    // End the island promptly; keep a tappable lock-screen handoff
                    // briefly. No fabricated 3-second success hold or alert push.
                    await activity.end(content, dismissalPolicy: .after(.now.addingTimeInterval(60)))
                    self.activities[id] = nil
                }
            }
            self.updateTask = nil
        }
    }
    private func content(_ receipt: LookupTaskReceipt) -> ActivityContent<LookupActivityAttributes.ContentState> {
        .init(state: .init(phase: receipt.stage.rawValue, phaseStartedAt: receipt.stageStartedAt,
                           state: receipt.state.rawValue), staleDate: nil)
    }
}
