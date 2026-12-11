import SwiftUI

/// The visible result is frozen when opened; only the presentation uses the shared shop template.
struct ResultFeedbackSheet: View {
    let draft: ResultFeedbackDraft
    var onFinish: (ResultFeedbackOutbox.Outcome) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reasons: Set<ResultFeedbackReason> = []
    @State private var note = ""
    @State private var submitting = false
    @State private var failure: String?
    @State private var showDetails = false
    @State private var detent: PresentationDetent = .fraction(0.81)
    @FocusState private var writing: Bool

    init(draft: ResultFeedbackDraft, onFinish: @escaping (ResultFeedbackOutbox.Outcome) -> Void) {
        self.draft = draft; self.onFinish = onFinish
        _reasons = State(initialValue: Set(draft.suggestedReason.map { [$0] } ?? []))
    }
    private var capturedState: String {
        let value = draft.snapshot
        if value.page.state == "failed" || value.page.phase == "failed" { return "查找失败" }
        if value.page.state == "loading" { return "查找中" }
        if value.story != nil { return "有故事（\(value.cards.count) 件关联）" }
        let count = value.page.readURLs.count
        return count > 0 ? "无故事（翻过 \(count) 页）" : "无故事"
    }
    private var subjectCard: some View {
        GlassNestedCard(cornerMinimum: 20, fillOpacity: 0.24) {
            HStack(spacing: 14) {
                ZStack(alignment: .leading) {
                    Image("Vinyl").resizable().scaledToFit().frame(width: 58, height: 58).offset(x: 28)
                    ShopCover(artwork: draft.snapshot.subject.artworkURL, title: draft.snapshot.subject.title)
                        .frame(width: 58, height: 58).clipShape(.rect(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.55), radius: 6, x: 2, y: 4)
                }.frame(width: 86, height: 62).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(draft.snapshot.subject.title).font(.system(size: 17, weight: .semibold))
                        .accessibilityIdentifier("feedback-subject")
                    if !draft.snapshot.subject.creator.isEmpty {
                        Text(draft.snapshot.subject.creator).font(.system(size: 13.5)).foregroundStyle(FanwaiPalette.inkSecondary)
                    }
                    HStack(spacing: 6) {
                        Circle().fill(FanwaiPalette.cobalt).frame(width: 6, height: 6)
                        Text("已锁定此刻 · " + capturedState).font(.system(size: 11, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("feedback-captured-state")
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(FanwaiPalette.cobalt.opacity(0.15), in: .capsule)
                    .overlay(Capsule().strokeBorder(FanwaiPalette.cobalt.opacity(0.32), lineWidth: 0.6)).padding(.top, 2)
                }
                Spacer(minLength: 0)
            }.padding(14)
        }
    }
    private var reasonPicker: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("问题类型").font(.system(size: 13.5, weight: .medium)).foregroundStyle(FanwaiPalette.inkSecondary)
                Spacer()
                Text("可多选，也可直接提交").font(.system(size: 12)).foregroundStyle(FanwaiPalette.inkTertiary)
            }
            GlassEffectContainer(spacing: 10) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(ResultFeedbackReason.allCases) { reason in
                        let selected = reasons.contains(reason)
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                if !reasons.insert(reason).inserted { reasons.remove(reason) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if selected { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(FanwaiPalette.cobalt) }
                                Text(reason.title).font(.system(size: 14, weight: selected ? .semibold : .regular))
                            }.frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 10)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.tint(selected ? FanwaiPalette.cobalt.opacity(0.30) : nil).interactive(), in: .capsule)
                        .overlay(Capsule().strokeBorder(selected ? FanwaiPalette.cobalt.opacity(0.75) : .clear, lineWidth: 1))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("feedback-reason-" + reason.rawValue)
                    }
                }
            }
        }
    }
    private var noteField: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("补充一句").font(.system(size: 13.5, weight: .medium)).foregroundStyle(FanwaiPalette.inkSecondary)
                Spacer()
                Text("选填").font(.system(size: 12)).foregroundStyle(FanwaiPalette.inkTertiary)
            }
            GlassNestedCard(cornerMinimum: 18, fillOpacity: 0.24) {
                TextField("比如：知道它出自哪部作品，或哪里写错了", text: $note, axis: .vertical)
                    .font(.system(size: 14.5)).lineLimit(3...5).focused($writing).padding(14)
                    .accessibilityIdentifier("feedback-note")
                    .onChange(of: note) { _, value in if value.count > 500 { note = String(value.prefix(500)) } }
            }
        }
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield").font(.system(size: 11.5))
                Text("会附上这首歌与当前结果，不含 API Key").font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Button {
                    withAnimation(.snappy(duration: 0.25)) {
                        showDetails.toggle()
                        if showDetails { writing = false; detent = .large }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(showDetails ? "收起明细" : "查看明细")
                        Image(systemName: showDetails ? "chevron.up" : "chevron.right").font(.system(size: 10, weight: .semibold))
                    }.font(.system(size: 12, weight: .medium)).fixedSize()
                }.buttonStyle(.plain).foregroundStyle(FanwaiPalette.inkSecondary).accessibilityIdentifier("feedback-details")
            }.foregroundStyle(FanwaiPalette.inkTertiary)
            if showDetails {
                GlassNestedCard(cornerMinimum: 16, fillOpacity: 0.20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(draft.snapshot.story?.body ?? "当时没有故事")
                        ForEach(Array(draft.snapshot.cards.enumerated()), id: \.offset) { _, card in Text(card.work.title + " · " + card.relation) }
                        Text("打开于 " + draft.snapshot.capturedAt.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11)).foregroundStyle(FanwaiPalette.inkTertiary)
                    }.font(.system(size: 12)).lineSpacing(3).foregroundStyle(FanwaiPalette.inkSecondary)
                        .padding(13).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
            }
        }
    }
    /// The receipt stays where the action happened (REQ-1130 设计稿②): the button itself turns
    /// into 「✓ 已收到」 for a moment, then the sheet closes. Nothing floats over the page.
    @State private var receipt: String?
    private var submitButton: some View {
        Button {
            guard receipt == nil else { return }
            writing = false; submitting = true; failure = nil
            Task { @MainActor in
                do {
                    let outcome = try await ResultFeedbackOutbox.shared.submit(draft,
                        reasons: ResultFeedbackReason.allCases.filter(reasons.contains), note: note)
                    submitting = false
                    UsageStats.shared.record(.feedback, ["reasons": String(reasons.count), "note": note.isEmpty ? "0" : "1"])
                    withAnimation(.easeOut(duration: 0.18)) { receipt = outcome == .queued ? "已保存，联网后发送" : "已收到" }
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5)
                    try? await Task.sleep(for: .milliseconds(outcome == .queued ? 1500 : 950))
                    onFinish(outcome); dismiss()
                } catch { failure = error.localizedDescription; submitting = false }
            }
        } label: {
            HStack(spacing: 8) {
                if submitting { ProgressView().tint(FanwaiPalette.paperInk) }
                if receipt != nil { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)) }
                Text(receipt ?? (submitting ? "正在提交" : "提交反馈")).font(.system(size: 16, weight: .semibold))
                    .contentTransition(.opacity)
            }.foregroundStyle(FanwaiPalette.paperInk).frame(maxWidth: .infinity, minHeight: 50)
        }.buttonStyle(.glassProminent).tint(FanwaiPalette.paperTop).accessibilityIdentifier("feedback-submit")
    }
    var body: some View {
        ZStack {
            ShopLampHalo(tint: FanwaiPalette.cobalt)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text("哪里不对？").font(.system(size: 22, weight: .semibold)).tracking(-0.3)
                        Spacer()
                        ShopSheetCloseButton(identifier: "feedback-close") { dismiss() }
                    }.padding(.top, 20)
                    subjectCard
                    reasonPicker
                    noteField
                    details
                    if let failure { Text(failure).font(.footnote).foregroundStyle(FanwaiPalette.inkSecondary).accessibilityIdentifier("feedback-error") }
                }.padding(.horizontal, 18).padding(.bottom, 16)
            }
            .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                GlassEffectContainer(spacing: 10) { submitButton }
                    .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 6)
            }
        }
        .foregroundStyle(FanwaiPalette.ink).tint(FanwaiPalette.cobalt).preferredColorScheme(.dark)
        .presentationDetents([.fraction(0.81), .large], selection: $detent).presentationDragIndicator(.visible)
        .interactiveDismissDisabled(submitting).disabled(submitting)
        .accessibilityElement(children: .contain).accessibilityIdentifier("feedback-sheet")
    }
}
