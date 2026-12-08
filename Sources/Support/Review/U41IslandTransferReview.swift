#if DEBUG && targetEnvironment(simulator)
import ActivityKit
import SwiftUI
import UIKit

/// Local transport experiment. Only an isolated simulator can select this screen.
@MainActor final class U41IslandTransferReview: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = U41IslandTransferReview()
    @Published private(set) var state = "ready"
    @Published private(set) var record: LookupTaskReceipt?
    private var transfer: URLSessionDownloadTask?
    private var session: URLSession?

    func start(library: Library) async {
        guard state == "ready" else { return }
        state = "starting"
        do {
            let receipt = try await LookupCoordinator.shared.prepareCurrent(in: library).receipt
            self.record = receipt
            let visible = try await LookupActivityController.shared.start(receipt, owner: .shortReview, image: UIImage(named: "pool"))
            guard visible else { throw CocoaError(.featureUnsupported) }
            // Data transfer is owned by the OS. This experiment requests no continued processing
            // task, short background lease, silent audio, push or second activity.
            let config = URLSessionConfiguration.background(withIdentifier: "xyz.fanwai.u41.transfer." + receipt.id.uuidString)
            config.isDiscretionary = false
            config.sessionSendsLaunchEvents = true
            config.timeoutIntervalForResource = 180
            let client = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            session = client
            let url = URL(string: "http://localhost:18841/study/" + receipt.id.uuidString)!
            let task = client.downloadTask(with: url)
            task.taskDescription = receipt.id.uuidString
            transfer = task
            task.resume()
            state = "running"
        } catch { finish(.failed, detail: error.localizedDescription) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let token = downloadTask.taskDescription
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode
        let payload = try? Data(contentsOf: location)
        Task { @MainActor in
            guard let id = self.record?.id, id.uuidString == token, self.state == "running" else { return }
            guard status == 200, let payload,
                  let result = try? JSONDecoder().decode([String: String].self, from: payload), result["job"] == token else {
                self.finish(.failed, detail: "Invalid local receipt"); return
            }
            do {
                let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                try payload.write(to: dir.appendingPathComponent("U41-" + id.uuidString + ".json"), options: .atomic)
                self.finish(.saved, detail: "")
            } catch { self.finish(.failed, detail: error.localizedDescription) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let id = task.taskDescription, message = error.localizedDescription
        Task { @MainActor in
            guard self.record?.id.uuidString == id, self.state == "running" else { return }
            self.finish(.failed, detail: message)
        }
    }
    func cancelIfOwned(_ id: UUID) -> Bool {
        guard record?.id == id, state == "running" else { return false }
        transfer?.cancel()
        finish(.stopped, detail: "")
        return true
    }
    private func finish(_ result: LookupTaskReceipt.State, detail: String) {
        defer { session?.finishTasksAndInvalidate(); session = nil; transfer = nil }
        guard var receipt = record else { state = "failed " + detail; return }
        receipt.state = result
        receipt.updatedAt = .now
        if result == .saved { receipt.stage = .saved; receipt.stageStartedAt = receipt.updatedAt }
        do { try LookupCoordinator.shared.store.put(receipt) } catch {
            receipt.state = .failed
        }
        record = receipt
        state = receipt.state.rawValue + (detail.isEmpty ? "" : " " + detail)
        LookupActivityController.shared.update(receipt)
    }
}

struct U41IslandTransferScreen: View {
    @Environment(Library.self) private var library
    @StateObject private var study = U41IslandTransferReview.shared
    var body: some View {
        VStack(spacing: 20) {
            Text("后台传输实验").font(.title2)
            Button("开始传输") { Task { await study.start(library: library) } }.buttonStyle(.borderedProminent)
            Text(study.state).accessibilityIdentifier("u41-transfer-state")
            if let receipt = study.record { Text(receipt.id.uuidString).accessibilityIdentifier("u41-transfer-id") }
        }.preferredColorScheme(.dark)
    }
}
#endif
