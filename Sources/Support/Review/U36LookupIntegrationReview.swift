#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import UIKit
import WidgetKit

/// Short offline integration proof, using the real LeadResearch pipeline,
/// task ledger, cancellation and App routing. This is NOT LongRunningIntent
/// execution evidence. No timer drives a production phase transition.
struct U36LookupIntegrationReview: View {
    @Environment(Library.self) private var library
    @State private var coordinator = LookupCoordinator.shared
    @State private var opened = false
    @State private var task: Task<Void, Never>?
    @State private var grace: UIBackgroundTaskIdentifier = .invalid
    @State private var error = ""
    var body: some View {
        Group {
            if opened { RootView() }
            else {
                VStack(spacing: 20) {
                    Text("离线接入验收").font(.title2.bold())
                    Text("真实研究流程 · 离线回答\n短后台样本，不代表长后台通过")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("开始离线验收") { start() }.buttonStyle(.borderedProminent)
                    Button("模拟切到下一首") {
                        library.receivePlayback(SimulatorPlaybackFixture(mode: .jane).snapshot)
                    }
                    Text(coordinator.lastReceipt?.state.rawValue ?? "ready").accessibilityIdentifier("u36-state")
                    Text(coordinator.lastReceipt?.id.uuidString ?? "").accessibilityIdentifier("u36-id")
                    Text(coordinator.lastReceipt?.subjectID ?? "").accessibilityIdentifier("u36-subject")
                    if let receipt = coordinator.lastReceipt {
                        Button("查看同一任务") { coordinator.open(receipt, library: library); opened = true }
                        Button("停止查找") { coordinator.cancel(receipt.id) }
                    }
                    Text(error).foregroundStyle(.secondary)
                }.padding(24).preferredColorScheme(.dark)
            }
        }
        .overlay(alignment: .bottom) {
            if opened {
                Text("离线验收 · " + (coordinator.lastReceipt?.subjectID ?? ""))
                    .font(.caption2).padding(6).background(.black.opacity(0.85))
                    .accessibilityIdentifier("u36-opened-subject")
            }
        }
        .onOpenURL { url in
            if coordinator.store.record(from: url) != nil { opened = true }
        }
        .task {
            ControlCenter.shared.reloadAllControls()
            if ProcessInfo.processInfo.arguments.contains("--ui-u36-resume"),
               let record = coordinator.store.records.values.max(by: { $0.createdAt < $1.createdAt }) {
                coordinator.open(record, library: library); opened = true
            }
        }
    }
    private func start() {
        guard task == nil else { return }
        task = Task {
            do {
                let prepared = try await coordinator.prepareCurrent(in: library)
                grace = UIApplication.shared.beginBackgroundTask(withName: "U36 short offline review") {
                    Task { @MainActor in coordinator.cancel(prepared.receipt.id, userInitiated: false) }
                }
                try await LookupActivityController.shared.start(prepared.receipt, owner: .shortReview,
                    image: ObservedArtwork.image(prepared.receipt.artwork))
                try await coordinator.run(prepared, library: library)
            } catch { self.error = error.localizedDescription }
            if grace != .invalid { UIApplication.shared.endBackgroundTask(grace); grace = .invalid }
            task = nil
        }
    }
}

@MainActor enum U36LookupResearchFixture {
    nonisolated static func answer(_ subject: LeadSubject) async throws -> LeadResearchClient.Raw {
        try await Task.sleep(for: .seconds(13))
        return .init(leads: [], story: nil)
    }
    static func metadata(_ cards: [Lead], _ library: Library) async -> [Lead] {
        try? await Task.sleep(for: .seconds(5))
        return cards
    }
}
#endif
