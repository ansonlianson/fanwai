import MusicKit
import SwiftUI
import UIKit

/// 设置: reached from 此刻’s more menu (anson 2026-11-29). 0.5.68 (Design/review/GitHub-20261208/claude/
/// settings-mock.html): grouped by what each row is for — 查歌, 播放, 隐私, 关于. Only 放宽故事范围 keeps a
/// footer; the other footers' facts live in 隐私说明 (fanwai.xyz/privacy) and the 清除浏览记录 confirmation.
struct SettingsView: View {
    enum Route: Hashable { case lookupService }
    var onUpdate: (() -> Void)? = nil
    var onContact: (() -> Void)? = nil
    @State private var localUtility: ShopUtilityRoute?
    @Environment(Library.self) private var library
    @Environment(StoryModelSettings.self) private var models
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Route]
    @State private var confirmingClear = false
    @State private var cleared = false
    #if DEBUG
    @AppStorage(DebugRecognitionInput.preference) private var useMixingInput = false
    #endif
    @State private var copiedUsageID = false
    @AppStorage(ConfiguredResearchTransport.widerStoryKey) private var widerStory = true
    @State private var trial = TrialAccess.shared
    @State private var starFeedback = StarFeedbackOutbox.shared

    /// `startAtService`: opened from 此刻 (「用自己的密钥」, 「去设置」) straight on 查歌服务, with 设置 under it.
    init(startAtService: Bool = false, onUpdate: (() -> Void)? = nil, onContact: (() -> Void)? = nil) {
        self.onUpdate = onUpdate; self.onContact = onContact
        _path = State(initialValue: startAtService ? [.lookupService] : [])
    }

    static let sourceCode = URL(string: "https://github.com/ansonlianson/fanwai")!
    static let privacy = URL(string: "https://fanwai.xyz/privacy")!
    private var connected: Bool { library.musicConnected }
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(short)（\(build)）"
    }
    /// `FWU-3B12…BCE7`: the number is copied whole; the row shows its ends.
    static func shortUsageID(_ id: String) -> String {
        id.count > 12 ? String(id.prefix(8)) + "…" + String(id.suffix(4)) : id
    }

    var body: some View {
        @Bindable var library = library
        NavigationStack(path: $path) {
            Form {
                Section {
                    NavigationLink(value: Route.lookupService) {
                        LabeledContent("查歌服务", value: models.serviceTitle)
                    }
                    .accessibilityIdentifier("settings-lookup-service")
                    Toggle("放宽故事范围", isOn: $widerStory).accessibilityIdentifier("settings-wider-story")
                } header: { Text("查歌") } footer: {
                    Text("这首歌查不到故事时，改讲它所属的动画、电影、游戏或专辑。")
                }
                Section {
                    Picker("首选平台", selection: $library.playbackPlatform) {
                        ForEach(PlaybackPlatform.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("settings-playback-platform")
                    Picker("备用平台", selection: Binding(
                        get: { library.fallbackPlatform },
                        set: { library.fallbackPlatform = $0 }
                    )) {
                        Text("无").tag(PlaybackPlatform?.none)
                        ForEach(PlaybackPlatform.allCases.filter { $0 != library.playbackPlatform }) { platform in
                            Text(platform.title).tag(Optional(platform))
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("settings-fallback-platform")
                    #if DEBUG
                    Toggle("识曲使用混音输入（调试）", isOn: $useMixingInput)
                    #endif
                    if connected {
                        LabeledContent("Apple Music", value: "已连接，" + AccountStorefront.name(library.country))
                            .accessibilityIdentifier("settings-apple-music")
                    } else {
                        LabeledContent("Apple Music") {
                            Button("连接") { Task { await library.connectMusic(); await AccountStorefront.sync(library) } }
                                .disabled(library.playbackBusy)
                        }
                        .accessibilityIdentifier("settings-apple-music")
                        // Not connected: catalogue lookups use the region chosen here (connected: the account's own).
                        Picker("地区", selection: $library.country) {
                            ForEach(AccountStorefront.choices, id: \.self) { Text(AccountStorefront.name($0)).tag($0) }
                        }
                        .pickerStyle(.navigationLink)
                        .accessibilityIdentifier("settings-region")
                    }
                } header: { Text("播放") }
                Section {
                    Toggle("分享收藏案例", isOn: Binding(get: { starFeedback.sharing }, set: { starFeedback.setSharing($0) }))
                        .accessibilityIdentifier("settings-star-sharing")
                    Toggle("匿名使用统计", isOn: Binding(get: { UsageStats.shared.enabled }, set: { UsageStats.shared.enabled = $0 }))
                        .accessibilityIdentifier("settings-usage-stats")
                    if starFeedback.storageFailed {
                        Text("收藏案例暂时没能保存").font(.footnote)
                    }
                    if starFeedback.missedCount > 0 {
                        LabeledContent("未能分享的动作", value: "\(starFeedback.missedCount) 次")
                    }
                    Link("隐私说明", destination: Self.privacy).accessibilityIdentifier("settings-privacy")
                    Button(cleared ? "已清除" : "清除浏览记录", role: .destructive) { confirmingClear = true }
                        .disabled(cleared)
                        .accessibilityIdentifier("settings-clear-history")
                        .confirmationDialog("清除浏览记录？", isPresented: $confirmingClear, titleVisibility: .visible) {
                            Button("清除", role: .destructive) {
                                library.clearBrowsingHistory(); SearchHistory.shared.clear()
                                library.clearRelationTrails()
                                cleared = true
                            }
                        } message: {
                            Text("清除「最近搜索」「最近听过」和每首歌线索的展开状态。收藏的歌不受影响。")
                        }
                } header: { Text("隐私") }
                Section {
                    Button("本次更新") { if let onUpdate { onUpdate() } else { localUtility = .update } }
                        .accessibilityIdentifier("settings-update")
                    Button("联系作者") { if let onContact { onContact() } else { localUtility = .contact } }
                        .accessibilityIdentifier("settings-contact")
                    Link(destination: Self.sourceCode) {
                        HStack(spacing: 8) {
                            Text("源代码").foregroundStyle(Color.primary)
                            Spacer(minLength: 8)
                            Text("GitHub").foregroundStyle(Color.secondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                        }
                    }
                    .accessibilityIdentifier("settings-source-code")
                    if let usageID = trial.publicUsageID {
                        Button {
                            UIPasteboard.general.string = usageID
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.snappy(duration: 0.2)) { copiedUsageID = true }
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(2))
                                withAnimation(.easeOut(duration: 0.2)) { copiedUsageID = false }
                            }
                        } label: {
                            LabeledContent {
                                HStack(spacing: 6) {
                                    if copiedUsageID {
                                        Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold))
                                    }
                                    Text(copiedUsageID ? "已复制" : Self.shortUsageID(usageID))
                                        .font(copiedUsageID ? .subheadline : .system(.subheadline, design: .monospaced))
                                }
                                .foregroundStyle(copiedUsageID ? AnyShapeStyle(StoryQuoteStyle.brass) : AnyShapeStyle(Color.secondary))
                            } label: {
                                Text("使用编号").foregroundStyle(Color.primary)
                            }
                        }
                        .contextMenu {
                            Button("复制", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = usageID
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                        }
                        .accessibilityIdentifier("settings-usage-id")
                    }
                    LabeledContent("版本", value: Self.version)
                        .contextMenu {
                            Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = "番外 " + Self.version }
                        }
                        .accessibilityIdentifier("settings-version")
                } header: { Text("关于") }
            }
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Route.self) { _ in LookupServiceView() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") { dismiss() }.accessibilityIdentifier("settings-done")
                }
            }
        }
        .sheet(item: $localUtility) { destination in
            if destination == .contact { ContactAuthorSheet { localUtility = nil } }
            else { WhatsNewSheet(onContinue: { localUtility = nil }, onContact: { localUtility = .contact }) }
        }
        .preferredColorScheme(.dark)
        .task { await AccountStorefront.sync(library) }
        .task { await trial.refresh() }
    }
}

/// One region for every catalogue lookup: the Apple Music account's own storefront when
/// connected; the region chosen in 设置 otherwise (MAP-COLLECTION-DESIGN §7).
@MainActor enum AccountStorefront {
    static let choices = ["jp", "us", "cn", "hk", "tw", "gb"]
    static func name(_ code: String) -> String {
        switch code.lowercased() {
        case "jp": "日本"
        case "us": "美国"
        case "cn": "中国大陆"
        case "hk": "中国香港"
        case "tw": "中国台湾"
        case "gb": "英国"
        default: code.uppercased()
        }
    }
    static func sync(_ library: Library) async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data") { return }
        #endif
        guard library.music.snapshot.authorization == .authorized,
              let code = try? await MusicDataRequest.currentCountryCode else { return }
        let value = code.lowercased()
        guard value.count == 2, value.allSatisfy({ $0.isASCII && $0.isLetter }), library.country != value else { return }
        library.country = value
    }
}
