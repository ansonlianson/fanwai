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

enum ShopUtilityRoute: String, Identifiable { case settings, update, contact; var id: String { rawValue } }

@MainActor @Observable final class ShopUtilityPresentation {
    var route: ShopUtilityRoute?
    var anotherSheetPresented = false
    private var queued: ShopUtilityRoute?
    private var history: NoticeHistory
    private let defaults: UserDefaults
    static let noticeID = "0.5.42-open-sharing-system-entry-v1"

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
    func didPresentUpdate() { history.didPresent(Self.noticeID); save() }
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
    @State private var keyboardVisible = false
    private var mayPresent: Bool {
        eligible && !keyboardVisible && !utility.anotherSheetPresented && utility.route == nil && utility.hasPendingUpdate
    }
    func body(content: Content) -> some View {
        content
            .sheet(item: $utility.route, onDismiss: utility.didDismiss) { route in
                switch route {
                case .settings:
                    SettingsView(onUpdate: { utility.transition(to: .update) }, onContact: { utility.transition(to: .contact) })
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
