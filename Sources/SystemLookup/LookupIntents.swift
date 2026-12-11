import AppIntents
import Foundation

/// 0.5.51 (anson 12-01 night: 「长按 Action 直接跳转 APP 里开始检索就好了，别后台了，这样也能解决检索过程放后台时
/// 能够顺利进入灵动岛」): the Action Button opens 番外 on the playing song and the lookup starts there, the same
/// way as tapping it in the app. Because it starts in front, 番外's own Live Activity exists before the reader
/// leaves, so going home shrinks the app into the island instead of an island appearing afterwards. The
/// background LongRunningIntent path (system continued-processing UI, ~30 s) is gone. The type keeps its name
/// so an Action Button already set to it keeps working.
struct LookupCurrentSongIntent: AppIntent {
    static let title: LocalizedStringResource = "查这首歌"
    static let description = IntentDescription("打开番外，查正在听的歌。")
    static let supportedModes: IntentModes = .foreground(.immediate)
    static let allowedExecutionTargets: IntentExecutionTargets = [.main]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        SystemEntryLog.note("intent: open and look up")
        let library = LookupRuntime.shared.library
        // The lookup belongs to the app from here on; the intent returns at once so nothing waits on it.
        Task { @MainActor in await LookupCoordinator.shared.openAndLookup(in: library) }
        return .result()
    }
}

struct FanwaiLookupShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecognizeSongIntent(), phrases: ["用\(.applicationName)听歌识曲"],
                    shortTitle: "听歌识曲", systemImageName: "shazam.logo")
        AppShortcut(intent: LookupCurrentSongIntent(), phrases: ["用\(.applicationName)查这首歌"],
                    shortTitle: "查这首歌", systemImageName: "record.circle")
    }
}
