import SwiftUI

/// 设置 › 查歌服务 (0.5.68, Design/review/GitHub-20261208/claude/settings-mock.html ②③④). One choice:
/// 番外 (only where this build offers it), DeepSeek, OpenAI or 其他服务. A service of the reader's own
/// becomes the one in use once its key is saved; until then the page only shows what it needs (地址,
/// 密钥, how to get a key) and lookups keep using what was in use before. Saving a key checks it at once.
struct LookupServiceView: View {
    @Environment(StoryModelSettings.self) private var settings
    /// A service tapped that has no key yet.
    @State private var pending: String?
    @State private var input = ""
    @State private var address = ""
    @State private var editingKey = false
    @State private var showingDeepSeekGuide = false
    @FocusState private var keyFocused: Bool
    @FocusState private var addressFocused: Bool
    static let openAIKeys = URL(string: "https://platform.openai.com/api-keys")!

    /// The row with the check mark ("" = 番外, or nothing chosen where 番外 is not offered).
    private var chosen: String { pending ?? settings.preferences.providerID }
    /// The reader's own service whose section is open.
    private var shown: String? { chosen.isEmpty ? nil : chosen }
    /// The open section belongs to the service lookups use, and it has a key.
    private var ready: Bool { pending == nil && !settings.preferences.providerID.isEmpty && settings.hasKey }

    var body: some View {
        Form {
            Section {
                if settings.official { row("", "番外", "免费，每天有额度") }
                row("deepseek", "DeepSeek", "自己的 API Key，国内直连")
                row("openai", "OpenAI", "自己的 API Key，需要能连上 OpenAI")
                row("custom", "其他服务", "支持 OpenAI Responses 接口的地址")
            } footer: {
                if settings.official { Text("用自己的 API Key 不占番外的额度，费用由服务商从你的账户扣。") }
            }
            if let id = shown {
                Section {
                    if id == "custom" { addressRow }
                    keyRow
                    if ready {
                        modelRow
                        statusRows
                    } else if id == "deepseek" {
                        Button("还没有 API Key？按步骤开通") { keyFocused = false; showingDeepSeekGuide = true }
                            .accessibilityIdentifier("story-model-deepseek-guide")
                    } else if id == "openai" {
                        Link("还没有 API Key？按步骤开通", destination: Self.openAIKeys)
                            .accessibilityIdentifier("story-model-openai-keys")
                    }
                } header: { Text(StoryModelSettings.serviceName(id)) }
                if ready {
                    Section {
                        Button("移除 API Key", role: .destructive) { remove() }.accessibilityIdentifier("story-model-remove")
                    }
                }
            }
        }
        .navigationTitle("查歌服务").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            address = settings.preferences.customAddress
            if ready { settings.refreshModels(); settings.runCheck() }
        }
        .onChange(of: keyFocused) { _, focused in if !focused { commitKey() } }
        .onChange(of: addressFocused) { _, focused in if !focused { commitAddress() } }
        // A paste arrives in one change: save and check it without waiting for 完成.
        .onChange(of: input) { old, new in if old.isEmpty, new.count >= 16 { commitKey() } }
        // A model picked by hand, or one the service's own list put in place of the old default.
        .onChange(of: settings.model) { _, _ in if ready, !showingDeepSeekGuide { settings.runCheck() } }
        .onDisappear { commitKey() }
        .fullScreenCover(isPresented: $showingDeepSeekGuide) {
            OnboardingFlow(start: .deepseek) { _ in
                showingDeepSeekGuide = false
                if !settings.preferences.providerID.isEmpty, settings.hasKey { pending = nil; settings.runCheck() }
            }
            .environment(settings)
        }
    }

    // MARK: Rows

    private func row(_ id: String, _ title: String, _ detail: String) -> some View {
        Button { pick(id) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    // Color.primary, not .primary: inside a Form button the hierarchical styles resolve to the tint.
                    Text(title).foregroundStyle(Color.primary)
                    Text(detail).font(.footnote).foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 8)
                if chosen == id && (!id.isEmpty || settings.official) {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.tint)
                }
            }
            .contentShape(.rect)
        }
        .accessibilityIdentifier("service-" + (id.isEmpty ? "official" : id))
        .accessibilityAddTraits(chosen == id ? .isSelected : [])
    }

    private var addressRow: some View {
        LabeledContent("地址") {
            TextField("粘贴地址", text: $address)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                .multilineTextAlignment(.trailing).focused($addressFocused)
                .submitLabel(.done).onSubmit { commitAddress() }
                .accessibilityIdentifier("story-model-address")
        }
    }

    @ViewBuilder private var keyRow: some View {
        if ready && !editingKey {
            Button { editingKey = true; keyFocused = true } label: {
                LabeledContent {
                    Text(settings.maskedKey).font(.system(.subheadline, design: .monospaced)).foregroundStyle(Color.secondary)
                } label: {
                    Text("API Key").foregroundStyle(Color.primary)
                }
            }
            .accessibilityIdentifier("story-model-masked-key")
        } else {
            LabeledContent("API Key") {
                SecureField("粘贴 API Key", text: $input)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .multilineTextAlignment(.trailing).focused($keyFocused)
                    .submitLabel(.done).onSubmit { commitKey() }
                    .accessibilityIdentifier("story-model-key")
            }
        }
    }

    @ViewBuilder private var modelRow: some View {
        if settings.modelsLoading {
            LabeledContent("模型") { ProgressView() }
        } else if settings.usesManualModel {
            LabeledContent("模型") {
                TextField("模型名", text: Binding(get: { settings.model }, set: settings.selectModel))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("story-model-model-input")
            }
        } else {
            Picker("模型", selection: Binding(get: { settings.model }, set: settings.selectModel)) {
                ForEach(settings.availableModels, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("story-model-model")
        }
    }

    @ViewBuilder private var statusRows: some View {
        switch settings.check {
        case .idle:
            EmptyView()
        case .running:
            HStack(spacing: 10) {
                ProgressView()
                Text("正在检查").font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("service-status")
        case .passed(let text):
            status(text, symbol: "checkmark", style: AnyShapeStyle(.tint))
        case .failed(let text):
            status(text, symbol: "xmark", style: AnyShapeStyle(.red))
            Button("再试一次") { settings.runCheck(force: true) }.accessibilityIdentifier("service-retry")
        }
    }
    private func status(_ text: String, symbol: String, style: AnyShapeStyle) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).font(.callout.weight(.bold)).foregroundStyle(style)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("service-status")
    }

    // MARK: Actions

    private func pick(_ id: String) {
        commitKey()
        editingKey = false; input = ""
        if id.isEmpty {
            pending = nil
            if settings.official { settings.selectProvider("") }
            return
        }
        if id == "custom" { address = settings.preferences.customAddress }
        if settings.hasSavedKey(for: id) {
            pending = nil
            if settings.preferences.providerID != id { settings.selectProvider(id) }
            settings.runCheck()
        } else {
            // Chosen once its key is saved: lookups keep what they use until then.
            pending = id
        }
    }

    private func commitAddress() {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value != settings.preferences.customAddress else { return }
        settings.setAddress(value)
        guard shown == "custom" else { return }
        if settings.preferences.providerID == "custom" {
            // The key belongs to the old address; the section asks for one again if this one has none.
            if settings.hasKey { settings.runCheck() } else { pending = "custom"; settings.selectProvider("") }
        } else if settings.hasSavedKey(for: "custom") {
            pending = nil; settings.selectProvider("custom"); settings.runCheck()
        }
    }

    private func commitKey() {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        input = ""; editingKey = false
        guard !value.isEmpty, let id = shown else { return }
        if id == "custom" { commitAddress() }
        if settings.preferences.providerID != id { settings.selectProvider(id) }
        settings.saveKey(value)
        guard settings.hasKey else { return }
        pending = nil
        settings.runCheck()
    }

    private func remove() {
        let id = settings.preferences.providerID
        input = ""; editingKey = false
        settings.removeKey()
        // Back to 番外 (or to nothing chosen); the section stays open for a new key.
        settings.selectProvider("")
        pending = id
    }
}
