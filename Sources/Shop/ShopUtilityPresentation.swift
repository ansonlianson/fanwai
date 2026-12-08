import SwiftUI

/// Captured before onboarding can write its first-completion keys.
@MainActor enum UpdateNoticeLaunch {
    static var defaults = UserDefaults.standard
    static var wasExistingInstall = false
    static func capture(_ preferences: UserDefaults) {
        defaults = preferences
        wasExistingInstall = preferences.bool(forKey: "onboarding.done.v1")
            || preferences.bool(forKey: "domestic.platformAsked")
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data") {
            wasExistingInstall = ProcessInfo.processInfo.arguments.contains("--ui-u37-upgrade")
        }
        #endif
    }
}

/// `.lookupService`: 设置 opened on 查歌服务 (0.5.68: 此刻's 「用自己的密钥」 and 「去设置」).
enum ShopUtilityRoute: String, Identifiable { case settings, lookupService, update, contact; var id: String { rawValue } }

@MainActor @Observable final class ShopUtilityPresentation {
    var route: ShopUtilityRoute?
    var anotherSheetPresented = false
    private var queued: ShopUtilityRoute?
    private var history: NoticeHistory
    private let defaults: UserDefaults
    static let noticeID = "0.5.68-own-key-v1"   // 0.5.68: own DeepSeek / OpenAI key, settings regrouped

    init() {
        defaults = UpdateNoticeLaunch.defaults
        history = defaults.data(forKey: "updates.history.v1")
            .flatMap { try? JSONDecoder().decode(NoticeHistory.self, from: $0) } ?? NoticeHistory()
        let build = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
        history.recordLaunch(build: build, noticeID: Self.noticeID,
                             migratedExistingInstall: UpdateNoticeLaunch.wasExistingInstall)
        save()
    }
    var hasPendingUpdate: Bool { history.pendingNoticeID == Self.noticeID }
    func show(_ destination: ShopUtilityRoute) { route = destination }
    func transition(to destination: ShopUtilityRoute) { queued = destination; route = nil }
    func didDismiss() { if let next = queued { queued = nil; route = next } }
    func didPresentUpdate() {
        UsageStats.shared.record(.updateSeen, ["auto": hasPendingUpdate ? "1" : "0"])
        history.didPresent(Self.noticeID); save()
    }
    private func save() { if let data = try? JSONEncoder().encode(history) { defaults.set(data, forKey: "updates.history.v1") } }
}

extension EnvironmentValues {
    @Entry var shopUtilityPresentation: ShopUtilityPresentation? = nil
}

/// Used on the counter even before any song or result exists.
struct ShopUtilityMenu: View {
    @Environment(\.shopUtilityPresentation) private var utility
    var body: some View {
        Menu {
            Button("设置", systemImage: "gearshape") { utility?.show(.settings) }.accessibilityIdentifier("now-settings")
            Button("联系作者", systemImage: "envelope") { utility?.show(.contact) }.accessibilityIdentifier("now-contact")
            Divider()
            Button("本次更新", systemImage: "sparkles") { utility?.show(.update) }.accessibilityIdentifier("now-update")
        } label: { Image(systemName: "ellipsis") }
        .tint(FanwaiPalette.ink)
        .accessibilityLabel("更多").accessibilityIdentifier("now-more")
    }
}


/// A single sheet owner queues cross-sheet navigation after dismissal.
struct ShopUtilityPresenter: ViewModifier {
    @Bindable var utility: ShopUtilityPresentation
    let eligible: Bool
    /// Only one layer presents at a time (0.5.52: 线索 is a cover over the tabs and has its own).
    var active = true
    @State private var keyboardVisible = false
    private var mayPresent: Bool {
        active && eligible && !keyboardVisible && !utility.anotherSheetPresented && utility.route == nil && utility.hasPendingUpdate
    }
    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { active ? utility.route : nil }, set: { utility.route = $0 }), onDismiss: utility.didDismiss) { route in
                switch route {
                case .settings, .lookupService:
                    SettingsView(startAtService: route == .lookupService,
                                 onUpdate: { utility.transition(to: .update) }, onContact: { utility.transition(to: .contact) })
                        .environment(StoryModelSettings.shared)
                case .update:
                    WhatsNewSheet(onContinue: { utility.route = nil }, onContact: { utility.transition(to: .contact) })
                        .onAppear { utility.didPresentUpdate() }
                case .contact:
                    ContactAuthorSheet { utility.route = nil }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in keyboardVisible = false }
            .task(id: mayPresent) {
                guard mayPresent else { return }
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                guard !Task.isCancelled, mayPresent else { return }
                utility.show(.update)
            }
    }
}
