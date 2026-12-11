import SwiftUI
import UIKit

/// One voice for the whole story (REQ-1208, anson 12-08): the opening paragraph is set like every other
/// one — it is often not the line people pass on, and a heavier first paragraph read as an essay opener.
struct StoryType {
    let bodySize: CGFloat
    var size: CGFloat { bodySize * 17 / 17.5 }
    var lineHeight: CGFloat { bodySize * 29.5 / 17.5 }
    var paragraphSpacing: CGFloat { bodySize * 13 / 17.5 }
    var font: UIFont { UIFont(name: "PingFangSC-Regular", size: size) ?? .systemFont(ofSize: size) }
    var color: UIColor { UIColor(red: 0.93, green: 0.92, blue: 0.89, alpha: 0.84) }
}

/// The story body with its quotes (0.5.48 A, anson 12-01 「AB都做」): a quote that has an original
/// opens it under its paragraph (tap again to close), so the page never grows by itself. The golden
/// block (B) is gone since 0.5.50.
struct StoryQuotedBody: View {
    let story: Story
    let links: StoryTextLinks
    let size: CGFloat
    let onName: (StoryTextLinks.Target) -> Void
    var onShare: ((StoryShareSelection) -> Void)? = nil
    /// Kept for callers; round 3 (anson 12-01) shares the opening paragraph instead of a lifted line.
    var onShareGolden: ((StoryQuote) -> Void)? = nil
    @State private var open: Set<String> = []

    /// Every paragraph in the same voice; a long press anywhere takes the whole paragraph under the finger
    /// (REQ-1208: people share later paragraphs, so that is one long press + 分享); every quote with an
    /// original carries a brass dotted line and opens under its paragraph, where the original can be
    /// selected and shared too. No golden block, no share button in the text.
    var body: some View {
        let _ = PerfAction.body("StoryQuotedBody")
        // One text for the whole story, so a selection can run across paragraphs and into an opened
        // original (anson 12-02 TestFlight: 「不能跨段选择文字分享啊，这个不行」).
        StoryBodyText(paragraphs: StoryQuoteLayout.paragraphs(story), quotes: story.quotes ?? [], links: links, size: size,
                      open: open, onName: onName, onShare: onShare, onQuote: toggle)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func toggle(_ quote: StoryQuote) {
        withAnimation(.easeOut(duration: 0.22)) {
            if open.contains(quote.translation) { open.remove(quote.translation) } else { open.insert(quote.translation) }
        }
    }
}

/// The story in one selectable text view: the paragraphs and any opened original set under its
/// paragraph as a block of its own (drawn by StorySelectionTextView's decorations).
struct StoryBodyText: UIViewRepresentable {
    let paragraphs: [String]
    let quotes: [StoryQuote]
    let links: StoryTextLinks
    let size: CGFloat
    let open: Set<String>
    let onName: (StoryTextLinks.Target) -> Void
    var onShare: ((StoryShareSelection) -> Void)? = nil
    let onQuote: (StoryQuote) -> Void

    /// `paragraphs`: each story paragraph's range in `text`, what a long press there selects.
    struct Built { let text: NSAttributedString; let paragraphs: [NSRange]; let blocks: [StorySelectionTextView.Block] }

    func build() -> Built {
        let value = NSMutableAttributedString(), gap = size * 1.5625
        var ranges: [NSRange] = [], blocks: [StorySelectionTextView.Block] = [], seen = Set<String>()
        let spacing = StoryType(bodySize: size).paragraphSpacing
        for (index, text) in paragraphs.enumerated() {
            let clean = StoryTextPresentation.clean(text)
            let here = quotes.enumerated().filter { clean.contains(StoryTextPresentation.clean($0.element.translation)) }
            let opened = here.filter { open.contains($0.element.translation) }
            let last = index == paragraphs.count - 1
            let part = PullOutLinkedText.attributed(text, links: links, size: size, quotes: here.map { ($0.offset, $0.element) }, open: open,
                                                    paragraphSpacing: opened.isEmpty ? spacing : 12, seen: &seen)
            if !last || !opened.isEmpty { part.append(NSAttributedString(string: "\n", attributes: part.attributes(at: max(0, part.length - 1), effectiveRange: nil))) }
            ranges.append(NSRange(location: value.length, length: clean.utf16.count))
            value.append(part)
            for (n, quote) in opened.enumerated() {
                let gloss = Self.gloss(quote.element, size: size, after: (last && n == opened.count - 1) ? 0 : (n == opened.count - 1 ? gap : 12))
                blocks.append(.init(range: NSRange(location: value.length, length: gloss.length),
                                    originalLength: quote.element.original.utf16.count, lyric: quote.element.isLyric))
                value.append(gloss)
                if !(last && n == opened.count - 1) { value.append(NSAttributedString(string: "\n", attributes: gloss.attributes(at: gloss.length - 1, effectiveRange: nil))) }
            }
        }
        return Built(text: value, paragraphs: ranges, blocks: blocks)
    }

    /// The original under its paragraph: Mincho so it reads as the source, then who said it.
    static func gloss(_ quote: StoryQuote, size: CGFloat, after: CGFloat) -> NSMutableAttributedString {
        func style(_ line: CGFloat, before: CGFloat, after: CGFloat) -> NSMutableParagraphStyle {
            let p = NSMutableParagraphStyle(); p.minimumLineHeight = line; p.maximumLineHeight = line
            p.firstLineHeadIndent = 14; p.headIndent = 14; p.tailIndent = -12
            p.paragraphSpacingBefore = before; p.paragraphSpacing = after; p.lineBreakMode = .byWordWrapping
            return p
        }
        let out = NSMutableAttributedString()
        if quote.isLyric {
            out.append(NSAttributedString(string: quote.original + "\n", attributes: [
                .font: UIFont(name: "HiraMinProN-W6", size: size) ?? .systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: UIColor(red: 0.16, green: 0.12, blue: 0.08, alpha: 1), .paragraphStyle: style(size * 1.5, before: 12, after: 2)]))
            out.append(NSAttributedString(string: quote.translation, attributes: [
                .font: UIFont.systemFont(ofSize: size * 0.84), .foregroundColor: UIColor(red: 0.42, green: 0.35, blue: 0.27, alpha: 1),
                .paragraphStyle: style(size * 0.84 * 1.5, before: 0, after: 12 + after)]))
        } else {
            let speaker = [quote.speaker, quote.sourceTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            out.append(NSAttributedString(string: quote.original + (speaker.isEmpty ? "" : "\n"), attributes: [
                .font: UIFont(name: "HiraMinProN-W3", size: size * 0.95) ?? .systemFont(ofSize: size * 0.95),
                .foregroundColor: UIColor(red: 0.93, green: 0.92, blue: 0.89, alpha: 1),
                .paragraphStyle: style(size * 0.95 * 1.6, before: 10, after: speaker.isEmpty ? 10 + after : 4)]))
            if !speaker.isEmpty {
                out.append(NSAttributedString(string: speaker, attributes: [
                    .font: UIFont.systemFont(ofSize: 12.5), .foregroundColor: UIColor(ArtworkPalette.tx3),
                    .paragraphStyle: style(18, before: 0, after: 10 + after)]))
            }
        }
        return out
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> StorySelectionTextView {
        let view = StorySelectionTextView(); view.isEditable = false; view.isScrollEnabled = false; view.isSelectable = true
        view.installSharingInteraction()
        view.onQuoteTap = { [weak coordinator = context.coordinator] url in coordinator?.open(url) }
        view.backgroundColor = .clear; view.textContainerInset = .zero; view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator; view.accessibilityIdentifier = "story-full-body"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ view: StorySelectionTextView, context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        view.onShare = onShare
        if context.coordinator.hasLayout, previous.size == size, previous.paragraphs == paragraphs,
           previous.quotes == quotes, previous.open == open, previous.links.targets == links.targets { return }
        // Only an original opened or closed: the same story, so the change dissolves rather than cuts.
        let toggled = context.coordinator.hasLayout && previous.open != open && previous.size == size && previous.paragraphs == paragraphs
        context.coordinator.hasLayout = true
        context.coordinator.measuredSize = nil
        let built = build()
        let apply = {
            view.wholeRanges = built.paragraphs
            view.linkTextAttributes = [:]
            if view.attributedText != built.text { view.attributedText = built.text; view.invalidateIntrinsicContentSize() }
        }
        if toggled { view.dissolveChange(apply) } else { apply() }
        #if DEBUG && targetEnvironment(simulator)
        if StoryABReview.article != nil {
            var gaps: [String] = []
            built.text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: built.text.length)) { value, _, _ in
                if let style = value as? NSParagraphStyle { gaps.append(String(Double(style.paragraphSpacing))) }
            }
            view.accessibilityValue = gaps.joined(separator: ",")
        }
        #endif
        view.blocks = built.blocks
        view.accessibilityHint = quotes.isEmpty ? nil : "引号里的话可以点开看原文"
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: StorySelectionTextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        if let cached = context.coordinator.measuredSize, cached.width == width { return cached.size }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        context.coordinator.measuredSize = (width, size)
        return size
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var hasLayout = false
        var measuredSize: (width: CGFloat, size: CGSize)?
        var parent: StoryBodyText
        init(_ parent: StoryBodyText) { self.parent = parent }
        func open(_ url: URL) {
            if url.scheme == StoryQuoteStyle.scheme, let index = Int(url.host ?? ""), parent.quotes.indices.contains(index) {
                parent.onQuote(parent.quotes[index]); return
            }
            if let target = parent.links.target(for: url) { parent.onName(target) }
        }
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            // Quotes are the text view's own tap (StorySelectionTextView.quoteTap), which also takes a finger beside the words.
            // VoiceOver activates links through this action, so it stays theirs there.
            if url.scheme == StoryQuoteStyle.scheme, !UIAccessibility.isVoiceOverRunning { return nil }
            return UIAction { [weak self] _ in self?.open(url) }
        }
        func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            if case .link(let url) = textItem.content, url.scheme == StoryQuoteStyle.scheme { return nil }
            return .init(menu: defaultMenu)
        }
        func textViewDidChangeSelection(_ textView: UITextView) { (textView as? StorySelectionTextView)?.selectionChanged() }
    }
}

/// Plain words that can be selected and shared with the story's own 复制 / 分享 menu (the opened original).
struct StorySelectableText: UIViewRepresentable {
    let text: String
    let font: UIFont
    let color: UIColor
    let lineHeight: CGFloat
    var identifier = "story-gloss-original"
    var onShare: ((StoryShareSelection) -> Void)? = nil
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UITextView {
        let view = StorySelectionTextView(); view.isEditable = false; view.isScrollEnabled = false; view.isSelectable = true
        view.installSharingInteraction()
        view.backgroundColor = .clear; view.textContainerInset = .zero; view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator; view.accessibilityIdentifier = identifier
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        (view as? StorySelectionTextView)?.onShare = onShare
        let paragraph = NSMutableParagraphStyle(); paragraph.minimumLineHeight = lineHeight; paragraph.maximumLineHeight = lineHeight
        let value = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
        if view.attributedText != value { view.attributedText = value }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        func textViewDidChangeSelection(_ textView: UITextView) { (textView as? StorySelectionTextView)?.selectionChanged() }
    }
}

enum StoryQuoteLayout {
    /// The story's paragraphs as written.
    static func paragraphs(_ story: Story) -> [String] {
        story.body.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    /// What the opening paragraph's share button sends: the paragraph as displayed.
    static func shareable(_ paragraph: String) -> String { StoryTextPresentation.clean(paragraph) }
    enum Block: Equatable {
        /// `joinsNext`: the text continues into a golden block within the same paragraph.
        case text(String, joinsNext: Bool)
        case golden(StoryQuote)
    }
    /// Paragraphs, with the golden line lifted out of its paragraph into its own block. The words
    /// that lead into it stay (「她想告诉他们：」), the quoted line itself moves into the block.
    static func blocks(_ story: Story) -> [Block] {
        let paragraphs = story.body.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let golden = story.golden else { return paragraphs.map { .text($0, joinsNext: false) } }
        var blocks: [Block] = [], placed = false
        for paragraph in paragraphs {
            guard !placed, let range = paragraph.range(of: golden.translation) else { blocks.append(.text(paragraph, joinsNext: false)); continue }
            placed = true
            var start = range.lowerBound, end = range.upperBound
            if start > paragraph.startIndex, "“「『\"".contains(paragraph[paragraph.index(before: start)]) { start = paragraph.index(before: start) }
            if end < paragraph.endIndex, "”」』\"".contains(paragraph[end]) { end = paragraph.index(after: end) }
            var before = String(paragraph[..<start]).trimmingCharacters(in: .whitespaces)
            if before.hasSuffix("，") { before = String(before.dropLast()) + "：" }
            var after = String(paragraph[end...]).trimmingCharacters(in: .whitespaces)
            while let first = after.first, "。，、；！？".contains(first) { after.removeFirst() }
            if !before.isEmpty { blocks.append(.text(before, joinsNext: true)) }
            blocks.append(.golden(golden))
            if !after.isEmpty { blocks.append(.text(after, joinsNext: false)) }
        }
        return blocks
    }
}

/// A: the original under its paragraph, in a Mincho face so it reads as the source, with who said it.
struct StoryQuoteGloss: View {
    let quote: StoryQuote
    let size: CGFloat
    var onShare: ((StoryShareSelection) -> Void)? = nil
    var body: some View {
        if quote.isLyric {
            VStack(alignment: .leading, spacing: 3) {
                Text(quote.original).font(.custom("HiraMinProN-W6", size: size)).foregroundStyle(Color(red: 0.16, green: 0.12, blue: 0.08))
                Text(quote.translation).font(.system(size: size * 0.84)).foregroundStyle(Color(red: 0.42, green: 0.35, blue: 0.27))
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color(red: 0.95, green: 0.91, blue: 0.82), Color(red: 0.90, green: 0.85, blue: 0.74)],
                                       startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 12))
            .accessibilityElement(children: .combine).accessibilityLabel("歌词原文：" + quote.original)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                // Round 3 (anson 12-01: 「即使展开之后，还可以选中里面的话去分享」).
                StorySelectableText(text: quote.original, font: UIFont(name: "HiraMinProN-W3", size: size * 0.95) ?? .systemFont(ofSize: size * 0.95),
                                    color: UIColor(red: 0.93, green: 0.92, blue: 0.89, alpha: 1), lineHeight: size * 0.95 * 1.6, onShare: onShare)
                    .fixedSize(horizontal: false, vertical: true)
                Text([quote.speaker, quote.sourceTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12.5)).foregroundStyle(ArtworkPalette.tx3)
            }
            .padding(.leading, 13).padding(.trailing, 10).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StoryQuoteStyle.brass.opacity(0.07), in: UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 8, topTrailingRadius: 8))
            .overlay(alignment: .leading) { Rectangle().fill(StoryQuoteStyle.brass).frame(width: 2) }
            .accessibilityElement(children: .combine).accessibilityLabel("原文：" + quote.original + "，" + quote.speaker)
        }
    }
}

/// B: the line the story turns on.
struct StoryGoldenQuote: View {
    let quote: StoryQuote
    let size: CGFloat
    var onShare: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(quote.translation).font(.system(size: size * 1.2, weight: .medium)).foregroundStyle(ArtworkPalette.tx)
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            Text(quote.original).font(.custom("HiraMinProN-W3", size: size * 0.88)).foregroundStyle(ArtworkPalette.tx2)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(quote.speaker).font(.system(size: 12.5, weight: .medium)).foregroundStyle(StoryQuoteStyle.brass)
                Spacer(minLength: 8)
                if let onShare {
                    Button(action: onShare) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .medium))
                            .frame(width: 44, height: 32)
                    }
                    .foregroundStyle(ArtworkPalette.tx2)
                    .accessibilityLabel("分享这句话").accessibilityIdentifier("story-golden-share")
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, onShare == nil ? 16 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.09, green: 0.067, blue: 0.05), in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6))
        .accessibilityElement(children: .contain).accessibilityIdentifier("story-golden")
    }
}

enum StoryQuoteStyle {
    static let brass = Color(red: 0.85, green: 0.71, blue: 0.42)
    static let brassUI = UIColor(red: 0.85, green: 0.71, blue: 0.42, alpha: 1)
    static let scheme = "fanwai-quote"
}
