import SwiftUI
import UIKit

struct PullOutArticle<Header: View, Empty: View>: View {
    let reader: PullOutReader
    let current: PullOutStorySnapshot?
    let width: CGFloat
    let height: CGFloat
    let restTitleTop: CGFloat
    let expandedTitleTop: CGFloat
    let fadeStart: CGFloat
    let fadeEnd: CGFloat
    let bottomInset: CGFloat
    let onName: (StoryTextLinks.Target, Source) -> Void
    /// One verified picture for the story (StoryPhoto.pick); nil means none.
    var photo: StoryPhoto? = nil
    @ViewBuilder var header: () -> Header
    @ViewBuilder var empty: () -> Empty
    @Environment(Library.self) private var library
    @Environment(PullOutReaders.self) private var readers
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var preferredBody: CGFloat = 16
    @State private var position = ScrollPosition(y: 0)
    @State private var contentHeight: CGFloat = 0
    @State private var nativeScrollPhase = ScrollPhase.idle
    @State private var scrollToRestore: CGFloat?
    @State private var restoreTask: Task<Void, Never>?
    @State private var waitingForTop = false
    @State private var dragMode: ReaderVerticalPan.Mode?
    @State private var sharing: ShareContent?
    private var snapshot: PullOutStorySnapshot? { reader.pinned ?? current }
    private var cardTop: CGFloat { restTitleTop - 20 }
    private var travel: CGFloat { max(1, restTitleTop - expandedTitleTop) }
    @Environment(\.shopReadingWall) private var shopReadingWall
    /// The story's size: 17.5 at the system's default, following the reader's text size within 14…28 as 此刻 always did
    /// (0.5.70 (98): now the same on every work page, which used to start at 16).
    private var bodySize: CGFloat { min(28, max(14, preferredBody * 17.5 / 16)) }

    var body: some View {
        let _ = PerfAction.body("PullOutArticle")
        PullOutArticleSurface(reader: reader, origin: cardTop, width: width, height: max(1, height - (expandedTitleTop - 20))) {
            ZStack(alignment: .topLeading) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header()
                        // 0.5.70: what a lookup brings — the story, or the line that says there is none — fades onto the
                        // page; it used to cut in (anson 11-18: arriving content never pops).
                        if let selected = snapshot {
                          VStack(alignment: .leading, spacing: 0) {
                            if let scope = selected.scope {
                                Text(scope).font(.custom("PingFangSC-Medium", fixedSize: ReadingType.label(preferredBody * 26 / 16))).tracking(0.5)
                                    .foregroundStyle(StoryQuoteStyle.brass).frame(minHeight: 16)
                                    .accessibilityIdentifier("story-subject").padding(.top, 14)
                            }
                            let links = reader.links(for: selected, library: library)
                            StoryQuotedBody(story: selected.story, links: links, size: bodySize, onName: { onName($0, selected.story.source) }, onShare: { excerpt in
                                sharing = ShareCapture.story(selected.story, readingWork: selected.readingWork, excerpt: excerpt)
                            }, onShareGolden: { quote in
                                sharing = ShareCapture.golden(selected.story, quote: quote, readingWork: selected.readingWork)
                            })
                                .padding(.top, selected.scope == nil ? 16 : 6)
                            if let photo { StoryPrintPhoto(photo: photo).padding(.top, 24) }
                            StoryReadingFooter(story: selected.story, links: links, onName: { onName($0, selected.story.source) }).padding(.top, 22)
                            // A newer version waits until the story is closed, without a note about it (AUDIT-1210 ⑦).
                          }
                          .frame(maxWidth: .infinity, alignment: .leading)
                          .transition(.opacity)
                        } else { empty().padding(.top, 16).transition(.opacity) }
                    }
                    .animation(.easeOut(duration: 0.24), value: snapshot?.key)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 26).padding(.top, 20)
                    .background(ReaderScrollAnchor(reader: reader).allowsHitTesting(false))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0; updateExpandability(); restoreAfterLayout() }
                    .padding(.bottom, bottomInset)
                }
                .scrollIndicators(.hidden).scrollBounceBehavior(.always)
                .scrollDisabled(reader.phase != .expanded)
                .scrollPosition($position)
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, value in
                    if reader.phase == .expanded, nativeScrollPhase != .idle, scrollToRestore == nil { reader.recordScroll(max(0, value)) }
                    if waitingForTop && abs(value) < 1 { waitingForTop = false; settle(expanded: false) }
                }
                .onScrollPhaseChange { _, new, context in
                    nativeScrollPhase = new
                    if new == .interacting { restoreTask?.cancel(); scrollToRestore = nil }
                    if new == .idle, reader.phase == .expanded, scrollToRestore == nil {
                        reader.recordScroll(max(0, context.geometry.contentOffset.y + context.geometry.contentInsets.top))
                    }
                }
                // This tap surface shares the ancestor pan recognizer. A drag
                // starting in the dimmed lines remains a drag, never a button tap.
                PullOutExpandArea(reader: reader, width: width, y: fadeStart - cardTop,
                                  height: max(0, fadeEnd - fadeStart))
            }
            .contentShape(.rect)
            .gesture(ReaderVerticalPan(reader: reader, began: dragBegan, changed: dragChanged, ended: dragEnded))
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("pull-out-article")
        .accessibilityValue(accessibilityState).accessibilityHint(interactionHint)
        .accessibilityAction(named: "展开故事") { expand() }
        .accessibilityAction(named: "收起故事") { close() }
        .sensoryFeedback(.impact(weight: .light), trigger: reader.feedback)
        .onAppear {
            readers.active = reader; reader.travel = travel
            if let pinned = reader.pinned, pinned.key != current?.key { reader.reset() }
            if reader.phase == .tracking || reader.phase == .collapsing { reader.phase = reader.progress >= 0.5 ? .expanded : .rest }
            withoutAnimation {
                reader.move(to: reader.phase == .expanded ? travel : 0)
                reader.moveCabinet(to: reader.phase == .expanded ? 1 : 0)
            }
            scrollToRestore = reader.phase == .expanded ? reader.scrollOffset : nil
            restoreAfterLayout(); updateExpandability()
        }
        .onDisappear { restoreTask?.cancel(); readers.leave(reader) }
        .onChange(of: current?.key) { _, _ in
            if reader.isReading { reader.hasUpdate = current?.key != reader.pinned?.key }
            else { reader.pinned = nil; updateExpandability() }
        }
        .onChange(of: reader.openRequest) { _, _ in expand() }
        .onChange(of: reader.closeRequest) { _, _ in close() }
        .onChange(of: travel) { _, value in
            let p = reader.progress; reader.travel = value
            withoutAnimation { reader.move(to: p * value) }
        }
        .sharePreview($sharing)
    }

    private func restoreAfterLayout() {
        guard let saved = scrollToRestore, contentHeight > 0 else { return }
        restoreTask?.cancel()
        restoreTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            position.scrollTo(y: saved)
            await Task.yield()
            guard !Task.isCancelled else { return }
            scrollToRestore = nil
        }
    }
    private func dragBegan(_ mode: ReaderVerticalPan.Mode, _ time: TimeInterval) {
        reader.openingMeasure = mode == .opening ? PerfAction("story") : PerfAction("story-close")
        waitingForTop = false; restoreTask?.cancel(); scrollToRestore = nil
        reader.generation += 1; dragMode = mode
        reader.dragOrigin = reader.presentedOffset
        reader.cabinetLocked = mode != .closing && abs(reader.presentedCabinet - PullOutReader.clamped(reader.presentedOffset / travel)) < 0.02
        reader.samples = [(time, 0)]; reader.pinned = reader.pinned ?? current
        withoutAnimation {
            reader.move(to: reader.presentedOffset)
            reader.moveCabinet(to: reader.presentedCabinet)
            if mode == .closing { position.scrollTo(edge: .top) }
        }
        reader.phase = .tracking
    }
    private func dragChanged(_ translation: CGFloat, _ time: TimeInterval) {
        guard let mode = dragMode, let origin = reader.dragOrigin else { return }
        reader.samples.append((time, translation)); reader.samples.removeAll { time - $0.time > 0.08 }
        withoutAnimation {
            let value = mode == .closing
                ? PullOutReader.returning(pull: max(0, travel - origin + translation), travel: travel, length: height)
                : PullOutReader.follows(origin - translation, travel: travel, length: height)
            reader.move(to: value)
            if reader.cabinetLocked { reader.moveCabinet(to: reader.progress) }
        }
    }
    private func dragEnded(_ translation: CGFloat, _ time: TimeInterval, _ cancelled: Bool) {
        guard let mode = dragMode, let origin = reader.dragOrigin else { return }
        var downward: CGFloat = 0
        if let last = reader.samples.last, time - last.time < 0.05, let first = reader.samples.first, time > first.time {
            downward = (translation - first.y) / (time - first.time)
        }
        let expanded = cancelled ? mode == .closing : mode == .closing
            ? !PullOutReader.shouldCollapse(pull: max(0, travel - origin + translation), downwardVelocity: downward, travel: travel)
            : PullOutReader.shouldExpand(offset: reader.offset, velocity: -downward, travel: travel)
        reader.lastGesture = "mode=\(mode), drag=\(translation), offset=\(reader.offset), velocity=\(downward), expand=\(expanded)"
        reader.dragOrigin = nil; reader.samples = []; dragMode = nil
        settle(expanded: expanded, velocity: -downward)
    }
    private var interactionHint: String {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data") { return reader.lastGesture }
        #endif
        return ""
    }
    private var accessibilityState: String {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data") { return reader.phase.rawValue + "; " + reader.lastGesture }
        #endif
        return reader.phase.rawValue
    }
    private func withoutAnimation(_ action: () -> Void) {
        var transaction = Transaction(); transaction.disablesAnimations = true
        withTransaction(transaction) { action(); reader.presentedOffset = reader.offset; reader.presentedCabinet = reader.cabinet }
    }
    private func updateExpandability() {
        let can = current != nil && contentHeight > max(0, fadeStart - cardTop) + 2
        if reader.canExpand != can { reader.canExpand = can }
    }
    private func expand() {
        guard reader.canExpand else { return }
        reader.pinned = reader.pinned ?? current; settle(expanded: true)
    }
    private func close() {
        if reader.openingMeasure == nil { reader.openingMeasure = PerfAction("story-close") }
        if reader.scrollOffset > 1 {
            waitingForTop = true
            withAnimation(.easeOut(duration: 0.18)) { position.scrollTo(edge: .top) }
        } else { settle(expanded: false) }
    }
    private func settle(expanded: Bool, velocity: CGFloat = 0) {
        let measure = reader.openingMeasure
        reader.openingMeasure = nil
        reader.generation += 1; let generation = reader.generation
        let target = expanded ? travel : 0
        if expanded { reader.pinned = reader.pinned ?? current }
        reader.phase = expanded ? .tracking : .collapsing
        let reduced = PianwaiRuntime.reduceMotion(reduceMotion)
        let animation = reader.spring(to: target, velocity: velocity, reduceMotion: reduced)
        let locked = abs(reader.cabinet - reader.progress) < 0.02
        let cabinetAnimation = locked ? animation : reader.spring(to: target, velocity: 0, reduceMotion: reduced)
        withAnimation(animation, completionCriteria: .logicallyComplete) {
            reader.move(to: target)
            withTransaction(Transaction(animation: cabinetAnimation)) { reader.moveCabinet(to: expanded ? 1 : 0) }
        } completion: {
            measure?.finish()
            guard reader.generation == generation else { return }
            reader.phase = expanded ? .expanded : .rest
            reader.presentedOffset = target; reader.presentedCabinet = expanded ? 1 : 0; reader.feedback += 1
            if !expanded {
                reader.pinned = nil; reader.hasUpdate = false; reader.scrollOffset = 0
                position.scrollTo(edge: .top)
                let action = reader.afterClose; reader.afterClose = nil; action?()
            }
        }
    }
}

struct PullOutExpandArea: View {
    let reader: PullOutReader
    let width: CGFloat
    let y: CGFloat
    let height: CGFloat
    var body: some View {
        if reader.canExpand {
            Color.clear.frame(width: width, height: height).contentShape(.rect)
                .onTapGesture {
                    reader.openingMeasure = PerfAction("story")
                    reader.openRequest += 1
                }
                .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                .accessibilityLabel("展开故事").accessibilityIdentifier("story-expand")
                .allowsHitTesting(max(reader.progress, reader.cabinet) < 0.05)
                .accessibilityHidden(max(reader.progress, reader.cabinet) >= 0.05)
                .offset(y: y)
        }
    }
}

/// Resolve only this article's native scroll ancestor, never another page's scroll.
struct ReaderScrollAnchor: UIViewRepresentable {
    let reader: PullOutReader
    func makeUIView(context: Context) -> Anchor { let view = Anchor(); view.reader = reader; return view }
    func updateUIView(_ view: Anchor, context: Context) { view.reader = reader; view.resolve() }
    final class Anchor: UIView {
        weak var reader: PullOutReader?
        override func didMoveToWindow() { super.didMoveToWindow(); resolve() }
        override func didMoveToSuperview() { super.didMoveToSuperview(); resolve() }
        override func layoutSubviews() { super.layoutSubviews(); resolve() }
        func resolve() {
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView { reader?.scrollView = scroll; return }
                ancestor = view.superview
            }
        }
    }
}

/// The article's pan gets first refusal. Only a downwards gesture whose touch
/// began at the top is a close; a scroll that later reaches the top stays native.
struct ReaderVerticalPan: UIGestureRecognizerRepresentable {
    enum Mode { case opening, closing }
    let reader: PullOutReader
    let began: (Mode, TimeInterval) -> Void
    let changed: (CGFloat, TimeInterval) -> Void
    let ended: (CGFloat, TimeInterval, Bool) -> Void
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(self) }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer(); pan.maximumNumberOfTouches = 1; pan.delegate = context.coordinator; return pan
    }
    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) { context.coordinator.parent = self }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let c = context.coordinator, translation = recognizer.location(in: nil).y - context.coordinator.touchY, time = CACurrentMediaTime()
        switch recognizer.state {
        case .began:
            guard let mode = c.mode else { return }
            // Remove only the recognition slop, not the whole first delivered
            // sample. A quick 25pt flick may arrive in one began event.
            c.start = translation.sign == .minus ? -min(10, abs(translation)) : min(10, abs(translation))
            began(mode, time); changed(translation - c.start, time)
        case .changed: changed(translation - c.start, time)
        case .ended, .cancelled:
            ended(translation - c.start, time, recognizer.state == .cancelled); c.mode = nil
        default: break
        }
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ReaderVerticalPan
        var atTopOnTouch = false
        var mode: Mode?
        var start: CGFloat = 0
        var touchY: CGFloat = 0
        weak var touchedText: UITextView?
        init(_ parent: ReaderVerticalPan) { self.parent = parent }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touchedText = nil
            var view = touch.view
            while let current = view {
                if let text = current as? UITextView { touchedText = text; break }
                view = current.superview
            }
            touchY = touch.location(in: nil).y
            if let scroll = parent.reader.scrollView {
                atTopOnTouch = scroll.contentOffset.y + scroll.adjustedContentInset.top <= 0.5
            } else { atTopOnTouch = false }
            return true
        }
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            if let touchedText, touchedText.selectedRange.length > 0 { return false }
            guard parent.reader.canExpand, let pan = recognizer as? UIPanGestureRecognizer else { return false }
            var v = pan.translation(in: nil); if v == .zero { v = pan.velocity(in: nil) }
            guard abs(v.y) > 1.5 * abs(v.x) else { return false }
            switch parent.reader.phase {
            case .rest: guard v.y < 0 else { return false }; mode = .opening
            case .expanded: guard atTopOnTouch, v.y > 0 else { return false }; mode = .closing
            case .tracking, .collapsing:
                let headingOpen = parent.reader.offset >= parent.reader.travel - 0.5
                mode = headingOpen && v.y > 0 ? .closing : .opening
            }
            return true
        }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other === parent.reader.scrollView?.panGestureRecognizer
        }
    }
}

/// Native TextKit wrapping prevents CJK punctuation strategy from inserting a
/// conspicuous gap at a wrapped closing book-title bracket. Saved text is literal.
struct PullOutLinkedText: UIViewRepresentable {
    let text: String
    let links: StoryTextLinks
    let size: CGFloat
    let onName: (StoryTextLinks.Target) -> Void
    var onShare: ((StoryShareSelection) -> Void)? = nil
    /// Quotes with originals in this text (0.5.48): brass quotation marks, tap to open the original.
    var quotes: [StoryQuote] = []
    var open: Set<String> = []
    var onQuote: ((StoryQuote) -> Void)? = nil
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        let view = StorySelectionTextView(); view.isEditable = false; view.isScrollEnabled = false
        view.isSelectable = true
        view.installSharingInteraction()
        view.onQuoteTap = { [weak coordinator = context.coordinator] url in coordinator?.open(url) }
        view.backgroundColor = .clear; view.textContainerInset = .zero; view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator; view.accessibilityIdentifier = "story-full-body"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        (view as? StorySelectionTextView)?.onShare = onShare
        guard context.coordinator.text != text || context.coordinator.targets != links.targets || context.coordinator.size != size
                || context.coordinator.quotes != quotes || context.coordinator.open != open else { return }
        context.coordinator.text = text; context.coordinator.targets = links.targets; context.coordinator.size = size
        context.coordinator.quotes = quotes; context.coordinator.open = open
        var seen = Set<String>()
        let value = Self.attributed(text, links: links, size: size, quotes: Array(quotes.enumerated()), open: open, seen: &seen)
        view.linkTextAttributes = [:]
        if view.attributedText != value { view.attributedText = value }
        view.accessibilityHint = quotes.isEmpty ? nil : "引号里的话可以点开看原文"
    }
    /// One paragraph as it reads on the page. `quotes` carry the index their link opens; `seen` holds
    /// the names already underlined earlier in the story — each name is marked once, where it first
    /// appears (12-02: one name dotted six times in a paragraph read as noise).
    static func attributed(_ text: String, links: StoryTextLinks, size: CGFloat, quotes: [(offset: Int, element: StoryQuote)],
                           open: Set<String>, paragraphSpacing: CGFloat = 0, seen: inout Set<String>) -> NSMutableAttributedString {
        let clean = StoryTextPresentation.clean(text), value = NSMutableAttributedString(string: clean)
        let type = StoryType(bodySize: size)
        let paragraph = NSMutableParagraphStyle(); paragraph.minimumLineHeight = type.lineHeight; paragraph.maximumLineHeight = type.lineHeight
        paragraph.lineBreakStrategy = []; paragraph.lineBreakMode = .byWordWrapping; paragraph.paragraphSpacing = paragraphSpacing
        value.addAttributes([.font: type.font,
                             .foregroundColor: type.color, .paragraphStyle: paragraph],
                            range: NSRange(location: 0, length: value.length))
        // Names read as text; a quiet dotted underline says they can be opened (AHA-PLAN §5). Styled
        // per range so a quote link can look different from a name link.
        let nameStyle: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor(red: 0.95, green: 0.94, blue: 0.91, alpha: 1),
                                                        .underlineStyle: NSUnderlineStyle([.single, .patternDot]).rawValue,
                                                        .underlineColor: UIColor(red: 0.86, green: 0.80, blue: 0.65, alpha: 0.75)]
        for span in links.spans(in: clean) where seen.insert(span.name).inserted {
            if let target = links.targets.first(where: { $0.name == span.name }) {
                value.addAttribute(.link, value: target.url, range: span.range); value.addAttributes(nameStyle, range: span.range)
            }
        }
        let ns = clean as NSString
        for (index, quote) in quotes {
            let range = ns.range(of: StoryTextPresentation.clean(quote.translation))
            guard range.location != NSNotFound, let url = URL(string: StoryQuoteStyle.scheme + "://\(index)") else { continue }
            value.addAttribute(.link, value: url, range: range)
            // 0.5.50 (anson 12-01: 「不要小标签，只保留金色点线就行」): the brass dotted line alone says
            // the words open their original.
            value.addAttributes([.foregroundColor: UIColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1),
                                 .underlineStyle: NSUnderlineStyle([.single, .patternDot]).rawValue,
                                 .underlineColor: StoryQuoteStyle.brassUI.withAlphaComponent(0.85)], range: range)
            if open.contains(quote.translation) {
                value.addAttribute(.backgroundColor, value: StoryQuoteStyle.brassUI.withAlphaComponent(0.16), range: range)
            }
            for mark in [range.location - 1, range.location + range.length] where mark >= 0 && mark < ns.length {
                if "“”「」『』\"".contains(ns.substring(with: NSRange(location: mark, length: 1))) {
                    value.addAttribute(.foregroundColor, value: StoryQuoteStyle.brassUI, range: NSRange(location: mark, length: 1))
                }
            }
        }
        return value
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PullOutLinkedText
        var text: String?
        var targets: [StoryTextLinks.Target] = []
        var size: CGFloat = 0
        var quotes: [StoryQuote] = []
        var open: Set<String> = []
        init(_ parent: PullOutLinkedText) { self.parent = parent }
        func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
            // Quotes are the text view's own tap (StorySelectionTextView.quoteTap); here only names.
            if URL.scheme != StoryQuoteStyle.scheme { open(URL) }
            return false
        }
        func open(_ url: URL) {
            if url.scheme == StoryQuoteStyle.scheme, let index = Int(url.host ?? ""), parent.quotes.indices.contains(index) {
                parent.onQuote?(parent.quotes[index]); return
            }
            if let target = parent.links.target(for: url) { parent.onName(target) }
        }
        /// A tap on a quote opens its original; a long press is left to text selection, so a quoted line
        /// can be selected and shared like any other (0.5.49, anson 12-01: 「这里反而又不能分享金句了」).
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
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

/// Suppress the system's plain-text share action; the native menu uses our card action.
final class StorySelectionTextView: UITextView, @preconcurrency UIEditMenuInteractionDelegate, @preconcurrency UIGestureRecognizerDelegate {
    var onShare: ((StoryShareSelection) -> Void)?
    /// A tap on a quote (its brass dotted words). The text view's own link tap only answered a finger right on a glyph,
    /// so a tap in the line's leading or a hair beside the words did nothing (anson 12-10 「下面的这句原话经常点击了没有反应」).
    var onQuoteTap: ((URL) -> Void)?
    private lazy var sharingMenu = UIEditMenuInteraction(delegate: self)
    private var selectionTask: Task<Void, Never>?
    private var installedMenu = false
    private var pressing = false
    func installSharingInteraction() {
        guard !installedMenu else { return }
        addInteraction(sharingMenu); installedMenu = true
        let press = UILongPressGestureRecognizer(target: self, action: #selector(selectionPress(_:)))
        press.minimumPressDuration = 0.45; press.cancelsTouchesInView = false; press.delegate = self
        addGestureRecognizer(press)
        let tap = UITapGestureRecognizer(target: self, action: #selector(quoteTap(_:)))
        tap.cancelsTouchesInView = false; tap.delegate = self
        addGestureRecognizer(tap)
    }
    /// The quote under a finger: the nearest place in the text, if the finger is on its line (its whole height, plus
    /// the leading around it) and within a few points of the words.
    func quoteLink(at point: CGPoint) -> URL? {
        guard let text = attributedText, text.length > 0, let position = closestPosition(to: point) else { return nil }
        let caret = caretRect(for: position)
        let index = offset(from: beginningOfDocument, to: position)
        let style = text.attribute(.paragraphStyle, at: min(max(0, index), text.length - 1), effectiveRange: nil) as? NSParagraphStyle
        let line = max(caret.height, style?.minimumLineHeight ?? 0)
        let slack = max(8, (line - caret.height) / 2 + 6)
        guard point.y >= caret.minY - slack, point.y <= caret.maxY + slack, abs(point.x - caret.midX) <= 28 else { return nil }
        // A name right after a quote is the name's tap, not the quote's.
        if index < text.length, let url = text.attribute(.link, at: index, effectiveRange: nil) as? URL, url.scheme != StoryQuoteStyle.scheme { return nil }
        for i in [index, index - 1] where i >= 0 && i < text.length {
            if let url = text.attribute(.link, at: i, effectiveRange: nil) as? URL, url.scheme == StoryQuoteStyle.scheme { return url }
        }
        return nil
    }
    @objc private func quoteTap(_ tap: UITapGestureRecognizer) {
        guard tap.state == .ended, selectedRange.length == 0, let url = quoteLink(at: tap.location(in: self)) else { return }
        onQuoteTap?(url)
    }
    /// Opening or closing an original changes the text at once; the old picture dissolves into the new one instead of
    /// the words below jumping (anson 12-10 「弹出原话标签纸的时候动画很不流畅」).
    func dissolveChange(_ change: () -> Void) {
        guard window != nil, !UIAccessibility.isReduceMotionEnabled, let old = snapshotView(afterScreenUpdates: false) else { change(); return }
        old.frame = CGRect(origin: contentOffset, size: bounds.size); old.isUserInteractionEnabled = false
        change()
        addSubview(old)
        UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { old.alpha = 0 } completion: { _ in old.removeFromSuperview() }
    }
    /// The story's paragraphs when it is one text: a long press takes the one under the finger.
    var wholeRanges: [NSRange] = []
    /// An opened original set under its paragraph, drawn as a block behind the text: a brass rule and
    /// a faint wash for words, a paper card for a lyric.
    struct Block: Equatable {
        let range: NSRange
        let originalLength: Int
        let lyric: Bool
    }

    /// Freeze the same UTF-16 ranges that TextKit drew. Even a selection starting inside
    /// a quote, or ending halfway through its credit, keeps exactly those words.
    static func shareSelection(in value: NSAttributedString, range: NSRange, glosses: [Block]) -> StoryShareSelection? {
        guard let text = StoryShareSnapshot.excerpt(in: value.string, range: range) else { return nil }
        let plain = value.string as NSString
        var pieces: [StoryShareBlock] = []
        func appendProse(from start: Int, to end: Int) {
            guard end > start else { return }
            let overlap = NSIntersectionRange(range, NSRange(location: start, length: end - start))
            guard overlap.length > 0 else { return }
            let selected = NSMutableAttributedString(attributedString: value.attributedSubstring(from: overlap))
            selected.mutableString.replaceOccurrences(of: "\u{FFFC}", with: "", options: [], range: NSRange(location: 0, length: selected.length))
            let lineText = selected.string as NSString
            var cursor = 0
            while cursor < selected.length {
                var lineEnd = 0, contentsEnd = 0
                lineText.getParagraphStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: cursor, length: 0))
                let line = NSRange(location: cursor, length: contentsEnd - cursor)
                if line.length > 0 {
                    var highlights: [NSRange] = []
                    selected.enumerateAttribute(.link, in: line) { value, span, _ in
                        guard (value as? URL)?.scheme == StoryQuoteStyle.scheme else { return }
                        highlights.append(NSRange(location: span.location - cursor, length: span.length))
                    }
                    pieces.append(.prose(lineText.substring(with: line), quotedRanges: highlights))
                }
                cursor = lineEnd
            }
        }
        var cursor = 0
        for gloss in glosses {
            appendProse(from: cursor, to: gloss.range.location)
            let overlap = NSIntersectionRange(range, gloss.range)
            if overlap.length > 0 {
                let original = NSRange(location: gloss.range.location, length: gloss.originalLength)
                let body = plain.substring(with: NSIntersectionRange(overlap, original))
                let creditStart = min(NSMaxRange(original) + 1, NSMaxRange(gloss.range))
                let creditRange = NSRange(location: creditStart, length: NSMaxRange(gloss.range) - creditStart)
                let credit = plain.substring(with: NSIntersectionRange(overlap, creditRange))
                let tail = credit.isEmpty ? nil : credit
                if !body.isEmpty || tail != nil {
                    pieces.append(.quote(text: body, translation: gloss.lyric ? tail : nil,
                                         attribution: gloss.lyric ? nil : tail, isLyric: gloss.lyric))
                }
            }
            cursor = NSMaxRange(gloss.range)
        }
        appendProse(from: cursor, to: value.length)
        return StoryShareSelection(text: text, blocks: pieces)
    }
    var blocks: [Block] = [] { didSet { if blocks != oldValue { setNeedsLayout() } } }
    private var blockLayers: [CALayer] = []
    override func layoutSubviews() {
        super.layoutSubviews()
        blockLayers.forEach { $0.removeFromSuperlayer() }; blockLayers = []
        for block in blocks {
            guard NSMaxRange(block.range) <= textStorage.length,
                  let start = position(from: beginningOfDocument, offset: block.range.location),
                  let end = position(from: start, offset: block.range.length),
                  let range = textRange(from: start, to: end) else { continue }
            let rects = selectionRects(for: range).map(\.rect).filter { $0.width > 0.5 && $0.height > 0.5 }
            guard var box = rects.first else { continue }
            for rect in rects.dropFirst() { box = box.union(rect) }
            box = CGRect(x: 0, y: box.minY - 9, width: bounds.width, height: box.height + 18)
            let card = CALayer(); card.frame = box
            if block.lyric {
                card.backgroundColor = UIColor(red: 0.93, green: 0.88, blue: 0.78, alpha: 1).cgColor; card.cornerRadius = 12
            } else {
                card.backgroundColor = StoryQuoteStyle.brassUI.withAlphaComponent(0.07).cgColor
                card.cornerRadius = 8; card.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
                let rule = CALayer(); rule.frame = CGRect(x: 0, y: 0, width: 2, height: box.height)
                rule.backgroundColor = StoryQuoteStyle.brassUI.cgColor; card.addSublayer(rule)
            }
            layer.insertSublayer(card, at: 0); blockLayers.append(card)
        }
    }
    @objc private func selectionPress(_ press: UILongPressGestureRecognizer) {
        pressing = press.state == .began || press.state == .changed
        // A long press takes the whole paragraph under the finger, quotes included; the handles then
        // narrow it (REQ-1208, anson 12-08: people share later paragraphs, not only the opening one).
        // An opened original is a paragraph of its own.
        if press.state == .began, let position = closestPosition(to: press.location(in: self)) {
            let offset = self.offset(from: beginningOfDocument, to: position)
            wanted = wholeRanges.first(where: { NSLocationInRange(offset, $0) })
                ?? StoryParagraph.range(around: offset, in: textStorage.string)
            if let wanted { selectedRange = wanted }
        }
        if press.state == .ended || press.state == .cancelled { selectionChanged() }
    }
    /// What a long press means to take. UIKit's own word selection lands after the press began, so it is
    /// applied again once the gestures have settled, just before the menu shows.
    private var wanted: NSRange?
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    func selectionChanged() {
        selectionTask?.cancel()
        guard onShare != nil, selectedRange.length > 0 else { sharingMenu.dismissMenu(); return }
        selectionTask = Task { @MainActor [weak self] in
            // Let UIKit finish its long press / handle drag before presenting the
            // card actions. Presenting while the finger is down is replaced by
            // the text interaction's default menu when that gesture ends.
            while let self, self.pressing || self.hasActiveSelectionGesture {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
            }
            try? await Task.sleep(for: .milliseconds(180))
            if let self, let wanted = self.wanted, NSMaxRange(wanted) <= self.textStorage.length { self.wanted = nil; self.selectedRange = wanted }
            guard !Task.isCancelled, let self, self.window != nil, self.selectedRange.length > 0, let range = self.selectedTextRange else { return }
            let target = self.firstRect(for: range)
            self.sharingMenu.presentEditMenu(with: .init(identifier: "story-selection" as NSString, sourcePoint: CGPoint(x: target.midX, y: target.minY)))
        }
    }
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let excerpt = Self.shareSelection(in: attributedText, range: selectedRange, glosses: blocks), let onShare else { return nil }
        let copy = UIAction(title: "复制", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = excerpt.text }
        let select = UIAction(title: "全选") { [weak self] _ in self?.selectAll(nil) }
        let share = UIAction(title: "分享", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.sharingMenu.dismissMenu(); onShare(excerpt) }
        return UIMenu(children: selectedRange.length == (text ?? "").utf16.count ? [copy, share] : [copy, select, share])
    }
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        selectedTextRange.map { firstRect(for: $0) } ?? .null
    }
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // Our native edit menu owns these actions; suppress the competing default menu.
        if onShare != nil { return false }
        return super.canPerformAction(action, withSender: sender)
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { selectionTask?.cancel(); sharingMenu.dismissMenu() }
        #if DEBUG
        // Review only: a selection from the second paragraph into the third, as a reader would drag it,
        // to show that one text now holds the whole story (0.5.53).
        if window != nil, accessibilityIdentifier == "story-full-body", ProcessInfo.processInfo.arguments.contains("--ui-select-across") {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { return }
                let text = self.textStorage.string as NSString
                let second = text.range(of: "\n").location
                guard second != NSNotFound else { return }
                let start = second + 1 + 6, end = min(text.length, Int(Double(text.length) * 0.8))
                guard end > start else { return }
                self.becomeFirstResponder()
                self.selectedRange = NSRange(location: start, length: end - start)
                self.selectionChanged()
            }
        }
        #endif
    }
    private var hasActiveSelectionGesture: Bool {
        func active(_ view: UIView) -> Bool {
            if (view.gestureRecognizers ?? []).contains(where: { $0.state == .began || $0.state == .changed }) { return true }
            return view.subviews.contains(where: active)
        }
        return active(self)
    }
}

/// The paragraph a finger rests on, without its line break and surrounding blanks.
enum StoryParagraph {
    static func range(around offset: Int, in text: String) -> NSRange? {
        let ns = text as NSString
        guard ns.length > 0 else { return nil }
        var range = ns.paragraphRange(for: NSRange(location: min(max(0, offset), ns.length - 1), length: 0))
        func blank(_ at: Int) -> Bool { ns.substring(with: NSRange(location: at, length: 1)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        while range.length > 0, blank(NSMaxRange(range) - 1) { range.length -= 1 }
        while range.length > 0, blank(range.location) { range.location += 1; range.length -= 1 }
        return range.length > 0 ? range : nil
    }
}
