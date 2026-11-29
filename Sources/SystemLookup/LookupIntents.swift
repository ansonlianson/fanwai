import AppIntents
import Foundation

/// Action Button keeps its system execution allowance. Returning .result()
/// deliberately produces no result snippet and never foregrounds on success.
struct LookupCurrentSongIntent: LongRunningIntent, CancellableIntent {
    static let title: LocalizedStringResource = "查这首歌"
    static let description = IntentDescription("查正在听的歌，完成后回番外查看。")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let allowedExecutionTargets: IntentExecutionTargets = [.main]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        let library = LookupRuntime.shared.library
        let coordinator = LookupCoordinator.shared
        let prepared: LookupCoordinator.Prepared
        do { prepared = try await coordinator.prepareCurrent(in: library) }
        catch LookupEntryError.openApp {
            try await continueInForeground(alwaysConfirm: false)
            library.searchPresented = true
            return .result()
        }
        guard prepared.needsWorker, coordinator.reserveIntent(prepared) else { return .result() }
        let taskProgress = progress
        do {
            try await performBackgroundTask(operation: { @Sendable in
                try await coordinator.run(prepared, library: library, progress: taskProgress)
            }, onCancel: { reason in
                Task { @MainActor in
                    coordinator.cancel(prepared.receipt.id, userInitiated: reason == .userCancelled)
                }
            })
        } catch {
            coordinator.abandon(prepared)
            throw error
        }
        return .result()
    }
}

struct FanwaiLookupShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LookupCurrentSongIntent(), phrases: ["用\(.applicationName)查这首歌"],
                    shortTitle: "查这首歌", systemImageName: "record.circle")
    }
}
