import AppKit
import HushCore
import SwiftUI

enum CaptureField { case title, note, under }

/// hidden → shown (summon); shown → lifted (save) or faded (cancel; save under Reduce Motion).
enum CapturePhase { case hidden, shown, lifted, faded }

@Observable
final class CaptureModel {
    var title = ""
    var note = ""
    var expanded = false
    var field: CaptureField = .title
    /// Chosen destination; nil = Inbox.
    var parent: ParentMatch?
    /// Text in the "Under" field (the chosen parent's path once accepted).
    var underQuery = ""
    var suggestions: [ParentMatch] = []
    var selected = 0

    var phase: CapturePhase = .hidden
    /// Laid-out height of the title text (one line = TitleTextView.line).
    var titleHeight = TitleTextView.line
    /// Destinations used this session, newest first (destination chip menu).
    var recents: [ParentMatch] = []
    /// Transient footer note ("Draft restored", "Trimmed to 500").
    var notice: String?
    var draftRestored = false
    var failures = 0

    var search: (String) -> [ParentMatch] = { _ in [] }
    var onSubmit: () -> Void = {}
    var onCancel: () -> Void = {}
    var onRevealData: () -> Void = {}

    static let noteLimit = 10_000
    static let titleLimit = TaskStore.maxTitleLength

    var destinationName: String { parent?.task.title ?? "Inbox" }
    static func label(_ m: ParentMatch) -> String { (m.path + [m.task.title]).joined(separator: " › ") }

    var isReady: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var remaining: Int { Self.titleLimit - title.count }

    /// Live `/` preview, else the chosen parent, else Inbox.
    var chipLabel: String {
        if field == .title, slashToken != nil, suggestions.indices.contains(selected) { return Self.label(suggestions[selected]) }
        return parent.map(Self.label) ?? "Inbox"
    }

    /// The typed `/query` that matches nothing; ↵ then saves the title as written.
    var slashMiss: String? {
        guard field == .title, let t = slashToken, !t.prefix.isEmpty, suggestions.isEmpty else { return nil }
        return t.prefix
    }

    /// D7: `/` at the start or after a space, running to the end of the input.
    var slashToken: (range: Range<String.Index>, prefix: String)? {
        guard let slash = title.lastIndex(of: "/") else { return nil }
        if slash != title.startIndex, title[title.index(before: slash)] != " " { return nil }
        return (slash..<title.endIndex, String(title[title.index(after: slash)...]))
    }

    func refresh() {
        let q: String
        switch field {
        case .title: q = slashToken?.prefix ?? ""
        case .under: q = underQuery == parent.map(Self.label) ? "" : underQuery
        case .note: q = ""
        }
        suggestions = q.isEmpty ? [] : search(q)
        selected = 0
    }

    func move(_ d: Int) { if !suggestions.isEmpty { selected = (selected + d + suggestions.count) % suggestions.count } }

    /// Accept the highlighted suggestion; returns false when there was none.
    @discardableResult func accept() -> Bool {
        guard suggestions.indices.contains(selected) else { return false }
        pick(suggestions[selected])
        return true
    }

    /// Set the destination (nil = Inbox) and drop any `/query`.
    func pick(_ m: ParentMatch?) {
        parent = m
        if field == .title, let t = slashToken { dropSlash(t.range) }
        underQuery = m.map(Self.label) ?? ""
        field = .title
        suggestions = []
    }

    /// Esc's first layer: remove the `/query`. False when there is none.
    func peelSlash() -> Bool {
        guard field == .title, let t = slashToken else { return false }
        dropSlash(t.range)
        refresh()
        return true
    }

    private func dropSlash(_ r: Range<String.Index>) {
        title.removeSubrange(r)
        while title.last == " " { title.removeLast() }
    }

    func underEdited() {
        if underQuery.isEmpty { parent = nil }
        refresh()
    }

    /// ⇥: title → details (expands) → under → note.
    func tab() {
        switch field {
        case .title: withAnimation(Theme.Motion.glide) { expanded = true }; field = .note
        case .note: field = .under
        case .under: field = .note
        }
        refresh()
    }

    /// ⇧⇥: back toward the title; collapses details only when the note is empty.
    func backTab() {
        switch field {
        case .title: return
        case .note:
            field = .title
            if note.isEmpty { withAnimation(Theme.Motion.glide) { expanded = false } }
        case .under: field = .note
        }
        refresh()
    }

    private var noticeGen = 0
    func flash(_ text: String, restored: Bool = false) {
        noticeGen += 1
        let gen = noticeGen
        notice = text
        draftRestored = restored
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.noticeGen == gen else { return }
            withAnimation(.linear(duration: Theme.Motion.base)) { self.notice = nil; self.draftRestored = false }
        }
    }

    var isBlank: Bool { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func reset(keepParent: Bool = false) {
        title = ""; note = ""; suggestions = []; field = .title; failures = 0
        notice = nil; draftRestored = false
        if !keepParent { parent = nil; underQuery = ""; expanded = false }
    }
}

/// Title input: wraps to 3 lines then scrolls; 2 × 26 accent caret with a soft blink; `/query` ink-faint; 500-character cap.
final class TitleTextView: NSTextView {
    static let line: CGFloat = 30
    private static let font = Theme.nsSans(22)
    private static let placeholder = "What's on your mind?"

    weak var model: CaptureModel?
    var dimmed = false { didSet { if dimmed != oldValue { restyle() } } }
    var caretHidden = false { didSet { if caretHidden != oldValue { updateCaret(wake: false) } } }

    private let caret = NSView()
    private var blink: DispatchWorkItem?

    init() {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        isRichText = false
        allowsUndo = true
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = true
        autoresizingMask = .width
        insertionPointColor = .clear // replaced by `caret`
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        caret.wantsLayer = true
        caret.layer?.backgroundColor = Theme.nsAccent.cgColor
        caret.layer?.cornerRadius = 1
        addSubview(caret)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError() }
    override init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer) }

    private var attrs: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = Self.line
        p.maximumLineHeight = Self.line
        return [.font: Self.font, .kern: -0.48, .paragraphStyle: p, .foregroundColor: dimmed ? Theme.nsInkMute : Theme.nsInk,
                .baselineOffset: (Self.line - (Self.font.ascender - Self.font.descender)) / 2]
    }

    /// Base attributes everywhere, `/query` ink-faint.
    func restyle() {
        typingAttributes = attrs
        guard let ts = textStorage else { return }
        ts.beginEditing()
        ts.setAttributes(attrs, range: NSRange(location: 0, length: ts.length))
        if let t = model?.slashToken, model?.title == string {
            ts.addAttribute(.foregroundColor, value: Theme.nsInkFaint, range: NSRange(t.range, in: string))
        }
        ts.endEditing()
        reportHeight()
    }

    func setText(_ s: String) {
        string = s
        restyle()
        scrollRangeToVisible(selectedRange())
        updateCaret(wake: true)
    }

    private func reportHeight() {
        guard let lm = layoutManager, let tc = textContainer else { return }
        lm.ensureLayout(for: tc)
        let h = max(Self.line, ceil(lm.usedRect(for: tc).height))
        if model?.titleHeight != h { model?.titleHeight = h }
    }

    // MARK: Input

    /// Newlines become spaces (D12); typing past the cap is ignored; a paste is trimmed with a note.
    override func shouldChangeText(in r: NSRange, replacementString s: String?) -> Bool {
        guard let s, !hasMarkedText() else { return super.shouldChangeText(in: r, replacementString: s) }
        let flat = s.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        let room = CaptureModel.titleLimit - (string as NSString).replacingCharacters(in: r, with: "").count
        let fit = String(flat.prefix(max(0, room)))
        if fit == s { return super.shouldChangeText(in: r, replacementString: s) }
        if fit.count < flat.count, flat.count > 1 { model?.flash("Trimmed to \(CaptureModel.titleLimit)") }
        if fit.isEmpty, r.length == 0 { return false }
        guard super.shouldChangeText(in: r, replacementString: fit) else { return false }
        replaceCharacters(in: r, with: fit)
        setSelectedRange(NSRange(location: r.location + (fit as NSString).length, length: 0))
        didChangeText()
        return false
    }

    override func didChangeText() {
        super.didChangeText()
        if model?.title != string { model?.title = string; model?.refresh() }
        restyle()
        updateCaret(wake: true)
    }

    /// Plain NSTextView maps Esc to completion; send it to the panel instead.
    override func complete(_ sender: Any?) { window?.cancelOperation(sender) }

    // MARK: Caret

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        updateCaret(wake: true)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, model?.field != .title { model?.field = .title }
        updateCaret(wake: true)
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        updateCaret(wake: false)
        return ok
    }

    override func layout() { super.layout(); updateCaret(wake: false) }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        var a = attrs
        a[.foregroundColor] = Theme.nsInkFaint
        NSAttributedString(string: Self.placeholder, attributes: a)
            .draw(in: NSRect(origin: textContainerOrigin, size: NSSize(width: bounds.width, height: Self.line)))
    }

    /// Solid on focus and while typing; the soft 1 s blink resumes 500 ms after the last change (none under Reduce Motion).
    private func updateCaret(wake: Bool) {
        let sel = selectedRange()
        caret.isHidden = caretHidden || window?.firstResponder !== self || sel.length > 0
        guard !caret.isHidden, let window, let lm = layoutManager else { return }
        var x = textContainerOrigin.x, lineY = textContainerOrigin.y
        if !string.isEmpty {
            let r = window.convertFromScreen(firstRect(forCharacterRange: NSRange(location: sel.location, length: 0), actualRange: nil))
            x = convert(r, from: nil).minX
            let glyph = lm.glyphIndexForCharacter(at: min(sel.location, (string as NSString).length - 1))
            lineY += lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
            if sel.location == (string as NSString).length, !lm.extraLineFragmentRect.isEmpty { lineY = textContainerOrigin.y + lm.extraLineFragmentRect.minY }
        }
        let h = ceil(Self.font.ascender - Self.font.descender)
        caret.frame = NSRect(x: round(x), y: round(lineY + (Self.line - h) / 2), width: 2, height: h)
        guard wake else { return }
        blink?.cancel()
        caret.layer?.removeAnimation(forKey: "blink")
        guard !Theme.reduceMotion else { return }
        let work = DispatchWorkItem { [weak caret] in
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0; a.duration = 0.5
            a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            caret?.layer?.add(a, forKey: "blink")
        }
        blink = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}

struct TitleField: NSViewRepresentable {
    let model: CaptureModel

    func makeNSView(context: Context) -> NSScrollView {
        let tv = TitleTextView()
        tv.model = model
        tv.setText(model.title)
        let sv = NSScrollView()
        sv.drawsBackground = false
        sv.hasVerticalScroller = false
        sv.documentView = tv
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? TitleTextView else { return }
        if tv.string != model.title { tv.setText(model.title) }
        tv.dimmed = model.expanded
        tv.caretHidden = model.phase != .shown
        if model.field == .title, let w = sv.window, w.firstResponder !== tv {
            DispatchQueue.main.async { w.makeFirstResponder(tv) }
        }
    }
}

struct CaptureView: View {
    @Bindable var model: CaptureModel
    @FocusState private var focus: CaptureField?
    @State private var chipHover = false
    @State private var chipRing = 0.0

    private typealias M = Theme.Motion

    var body: some View {
        let still = M.reduced
        VStack(spacing: 0) {
            TitleField(model: model)
                .frame(height: min(model.titleHeight, TitleTextView.line * 3))
                .padding(.horizontal, Theme.s6)
                .padding(.vertical, (72 - TitleTextView.line) / 2)
            if model.field == .title { suggestionList }
            if model.expanded {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                details.transition(.opacity.animation(M.enter(M.base).delay(0.04)))
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            footer
        }
        .frame(width: 640)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.rModal))
        .overlay(RoundedRectangle(cornerRadius: Theme.rModal).strokeBorder(Theme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 24, y: 12)
        .animation(M.glide, value: model.titleHeight)
        .animation(M.glide, value: model.suggestions.count)
        .opacity(model.phase == .shown ? 1 : 0)
        .scaleEffect(still || model.phase == .shown || model.phase == .faded ? 1 : 0.98, anchor: .top)
        .offset(y: still ? 0 : model.phase == .hidden ? -4 : model.phase == .lifted ? -6 : 0)
        // Async: the note/under field may only appear in this same update (⇥ expands details).
        .onChange(of: model.field) { _, f in if f != .title { DispatchQueue.main.async { focus = f } } }
        .onChange(of: focus) { _, f in if let f { model.field = f; model.refresh() } }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 0) {
            chip
            notice.padding(.leading, Theme.s3)
            Spacer(minLength: Theme.s3)
            if model.remaining <= 50 {
                Text("\(model.remaining)")
                    .font(.geist(size: 12, design: .monospaced))
                    .foregroundStyle(model.remaining == 0 ? Theme.ink : Theme.inkFaint)
                    .padding(.trailing, 20)
            }
            HStack(spacing: 20) {
                if model.failures > 0 {
                    if model.failures > 1 {
                        Button("Show in Finder", action: model.onRevealData)
                            .buttonStyle(.plain).font(.geist(size: 12)).foregroundStyle(Theme.inkMute)
                    }
                    hint("↵", "Try again", strong: true, action: model.onSubmit)
                } else if model.expanded {
                    hint("⇧⇥", "Title") { model.backTab() }
                    hint("⌘↵", "Save", strong: model.isReady, action: model.onSubmit).opacity(model.isReady ? 1 : 0.45)
                } else {
                    hint("⇥", "Details") { model.tab() }
                    hint("↵", "Save", strong: model.isReady, action: model.onSubmit).opacity(model.isReady ? 1 : 0.45)
                }
            }
            .animation(.linear(duration: M.base), value: model.isReady)
        }
        .padding(.leading, Theme.s4)
        .padding(.trailing, Theme.s6)
        .frame(height: 44)
    }

    @ViewBuilder private var notice: some View {
        Group {
            if model.failures > 0 {
                Text("Couldn't save. Your text is still here.").foregroundStyle(Theme.inkMute)
            } else if let q = model.slashMiss {
                Text("No project called ‘\(q)’").foregroundStyle(Theme.inkFaint)
            } else if let n = model.notice {
                HStack(spacing: 6) {
                    Text(n)
                    if model.draftRestored { Text("·"); key("⌘⌫"); Text("clear") }
                }
                .foregroundStyle(Theme.inkFaint)
            }
        }
        .font(.geist(size: 12))
        .lineLimit(1)
        .transition(.opacity)
    }

    /// Ghost chip: tray, destination (live `/` preview), chevron. Click → Inbox + recent parents.
    private var chip: some View {
        Menu {
            Button("Inbox") { model.pick(nil) }
            if !model.recents.isEmpty {
                Divider()
                ForEach(model.recents) { m in Button(CaptureModel.label(m)) { model.pick(m) } }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "tray").font(.system(size: 11))
                Text(model.chipLabel).lineLimit(1).truncationMode(.head).contentTransition(.opacity)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.geist(size: 13))
            .foregroundStyle(Theme.inkMute)
            .padding(.horizontal, Theme.s2)
            .frame(height: 26)
            .background(chipHover ? Theme.surfaceSunk : .clear, in: RoundedRectangle(cornerRadius: Theme.rRow))
            .overlay(RoundedRectangle(cornerRadius: Theme.rRow).strokeBorder(Theme.ink.opacity(chipRing), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(maxWidth: 360, alignment: .leading)
        .onHover { h in withAnimation(.linear(duration: M.quick)) { chipHover = h } }
        .animation(.linear(duration: M.quick), value: model.chipLabel)
        .onChange(of: model.parent?.task.id) { _, _ in
            chipRing = 1
            withAnimation(.linear(duration: 0.4)) { chipRing = 0 }
        }
    }

    /// Footer keycap: 18 h, Geist Mono 11.
    private func key(_ k: String, strong: Bool = false) -> some View {
        Text(k)
            .font(.geist(size: 11, design: .monospaced))
            .foregroundStyle(Theme.inkMute)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18, maxHeight: 18)
            .background(Theme.surfaceSunk, in: RoundedRectangle(cornerRadius: Theme.rKeycap))
            .overlay(RoundedRectangle(cornerRadius: Theme.rKeycap).strokeBorder(strong ? Theme.ink : Theme.hairline, lineWidth: 1))
    }

    private func hint(_ k: String, _ label: String, strong: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                key(k, strong: strong)
                Text(label).font(.geist(size: 12)).foregroundStyle(Theme.inkFaint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label), \(k)")
    }

    // MARK: Details and suggestions

    private var details: some View {
        VStack(alignment: .leading, spacing: Theme.s3) {
            ZStack(alignment: .topLeading) {
                if model.note.isEmpty {
                    Text("Add a note").font(Theme.bodyFont).foregroundStyle(Theme.inkFaint).padding(.leading, 5).allowsHitTesting(false)
                }
                TextEditor(text: $model.note)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.ink)
                    .tint(Theme.accent)
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .note)
                    .frame(height: 88)
                    .onChange(of: model.note) { _, n in
                        if n.count > CaptureModel.noteLimit { model.note = String(n.prefix(CaptureModel.noteLimit)) }
                    }
            }
            HStack(spacing: Theme.s2) {
                Text("Under").font(Theme.captionFont).foregroundStyle(Theme.inkMute)
                TextField("", text: $model.underQuery, prompt: Text("Inbox").foregroundColor(Theme.inkFaint))
                    .textFieldStyle(.plain)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.ink)
                    .tint(Theme.accent)
                    .focused($focus, equals: .under)
                    .onChange(of: model.underQuery) { _, _ in model.underEdited() }
            }
            if model.field == .under { suggestionList }
        }
        .padding(.horizontal, Theme.s6)
        .padding(.vertical, Theme.s3)
    }

    @ViewBuilder private var suggestionList: some View {
        if !model.suggestions.isEmpty {
            VStack(spacing: 0) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                ForEach(Array(model.suggestions.enumerated()), id: \.element.id) { i, m in
                    HStack(spacing: Theme.s2) {
                        Image(systemName: "folder").font(Theme.captionFont).foregroundStyle(Theme.inkFaint)
                        Text(m.task.title).font(Theme.bodyFont).foregroundStyle(Theme.ink).lineLimit(1)
                        if !m.path.isEmpty {
                            Text(m.path.joined(separator: " › ")).font(Theme.captionFont).foregroundStyle(Theme.inkFaint).lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, Theme.s3)
                    .frame(height: Theme.rowHeight)
                    .background(i == model.selected ? Theme.accentWash : .clear, in: RoundedRectangle(cornerRadius: Theme.rRow))
                    .padding(.horizontal, Theme.s2)
                    .contentShape(Rectangle())
                    .onTapGesture { model.selected = i; model.accept() }
                }
            }
            .padding(.bottom, Theme.s2)
        }
    }
}

struct PillView: View {
    var destination = "Inbox"
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark")
                .font(.geist(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Theme.accent, in: Circle())
            (Text("Saved to ") + Text(destination).fontWeight(.semibold))
                .font(Theme.bodyFont)
                .foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, Theme.s4)
        .padding(.vertical, 10)
        .background(Theme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
        .padding(Theme.s2)
        .accessibilityElement(children: .combine)
    }
}

final class CapturePanel: NSPanel {
    var onCancel: (() -> Void)?
    var onResign: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override func resignKey() { super.resignKey(); onResign?() }

    static func floating(styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]) -> Self {
        let p = Self(contentRect: .zero, styleMask: styleMask, backing: .buffered, defer: true)
        p.isFloatingPanel = true
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return p
    }
}

@MainActor
final class CaptureController {
    /// Preferred: set this and the controller saves (title, note, chosen parent) and searches parents itself.
    var store: TaskStore? { didSet { model.search = { [weak self] in (try? self?.store?.searchParents(prefix: $0, limit: 5)) ?? [] } } }
    /// Fallback when `store` is nil: receives the trimmed title; return false to keep the panel open.
    var onSave: (String) -> Bool = { _ in true }

    private typealias M = Theme.Motion
    private let model = CaptureModel()
    private let panel = CapturePanel.floating()
    private let pill = CapturePanel.floating()
    private var previousApp: NSRunningApplication?
    private var pillHide: DispatchWorkItem?
    private var monitor: Any?
    private var draftAt: Date?
    /// Bumped on every summon so a fade-out still in flight doesn't order out the reopened panel.
    private var gen = 0
    private static let draftTTL: TimeInterval = 60
    /// The panel is a fixed, transparent canvas; the card is drawn top-aligned inside it (with its own shadow),
    /// so details, suggestions and wrapping grow downward in SwiftUI with the top edge fixed and no window resizing.
    private static let margin: CGFloat = 40
    private static let canvas = NSSize(width: 640 + 2 * margin, height: 620)

    init() {
        model.onSubmit = { [weak self] in self?.save(keepOpen: false) }
        model.onCancel = { [weak self] in self?.dismiss(restoreFocus: true) }
        model.onRevealData = { if let url = try? TaskStore.defaultURL() { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
        panel.onCancel = { [weak self] in self?.escape() }
        panel.onResign = { [weak self] in self?.dismiss(restoreFocus: false) } // clicked elsewhere
        panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: CaptureView(model: model)
            .padding(Self.margin)
            .frame(width: Self.canvas.width, height: Self.canvas.height, alignment: .top))
        pill.ignoresMouseEvents = true
    }

    var isVisible: Bool { panel.isVisible && model.phase == .shown }

    func toggle() { isVisible ? dismiss(restoreFocus: true) : show() }

    func show() {
        guard !isVisible else { return }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            previousApp = front
        }
        pillHide?.cancel()
        pill.orderOut(nil)
        if model.phase == .lifted { model.reset() } // reopened mid-save
        gen += 1
        // D9: a draft survives 60 s after Esc (indefinitely after a failed save).
        if let at = draftAt, Date().timeIntervalSince(at) > Self.draftTTL { model.reset() }
        let restored = draftAt != nil && !model.isBlank
        draftAt = nil
        model.field = .title
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { model.phase = .hidden }
        place(panel, size: Self.canvas, inset: Self.margin)
        // No NSApp.activate(): a .nonactivatingPanel takes keystrokes without activating
        // Hush, and activating would raise the outline window too. Input is live on frame 0.
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [model] in withAnimation(M.enter(0.14)) { model.phase = .shown } }
        if restored { model.flash("Draft restored", restored: true) }
        monitor = monitor ?? NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            nonisolated(unsafe) let ev = e
            return MainActor.assumeIsolated { self?.swallows(ev) ?? false } ? nil : e
        }
    }

    /// Esc peels one layer: `/query`, then the panel. (The chip menu handles its own Esc.)
    private func escape() {
        if model.peelSlash() { return }
        dismiss(restoreFocus: true)
    }

    func dismiss(restoreFocus: Bool) {
        guard isVisible else { return }
        draftAt = model.isBlank ? nil : model.failures > 0 ? .distantFuture : Date()
        if model.isBlank { model.reset() }
        close(to: .faded, .linear(duration: 0.1), after: 0.1, restoreFocus: restoreFocus)
    }

    /// Animate the card out, then order the panel out (unless it was summoned again meanwhile).
    private func close(to phase: CapturePhase, _ anim: Animation, after d: Double, restoreFocus: Bool, then: (() -> Void)? = nil) {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        withAnimation(anim) { model.phase = phase }
        let g = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in
            guard let self, self.gen == g else { return }
            self.panel.orderOut(nil)
            if restoreFocus { self.previousApp?.activate() }
            then?()
        }
    }

    /// True to swallow the event.
    private func swallows(_ e: NSEvent) -> Bool {
        guard panel.isKeyWindow else { return false }
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        switch e.keyCode {
        case 53: // esc
            escape()
            return true
        case 51 where mods == .command && model.draftRestored: // ⌘⌫ clears a restored draft
            model.reset()
            return true
        case 48: // tab
            guard mods.isEmpty || mods == .shift else { return false }
            mods == .shift ? model.backTab() : model.tab()
            return true
        case 126, 125: // up, down
            guard mods.isEmpty, !model.suggestions.isEmpty else { return false }
            model.move(e.keyCode == 125 ? 1 : -1)
            return true
        case 36, 76: // return
            if mods == .option { save(keepOpen: true); return true }
            if mods == .command { save(keepOpen: false); return true }
            guard mods.isEmpty else { return false }
            if model.accept() { model.refresh(); return true }
            if model.field == .note { return false } // newline
            if model.field == .under { return true }
            save(keepOpen: false)
            return true
        default: return false
        }
    }

    private func save(keepOpen: Bool) {
        let title = model.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, isVisible else { return }
        let dest = model.destinationName
        if let store {
            do {
                _ = try store.create(title: title, note: model.note, parent: try model.parent?.task.id ?? store.inbox().id)
            } catch {
                NSLog("Hush: capture failed: \(error)")
                withAnimation(.linear(duration: M.base)) { model.failures += 1 }
                return
            }
        } else if !onSave(title) { return }
        model.failures = 0
        draftAt = nil
        if let p = model.parent {
            // ponytail: session-only recents; persist IDs if users miss them after relaunch.
            model.recents = Array(([p] + model.recents.filter { $0.id != p.id }).prefix(4))
        }
        if keepOpen { model.reset(keepParent: true); return } // D9: no pill
        let screen = panel.screen
        let lift = !M.reduced
        close(to: lift ? .lifted : .faded, lift ? M.exit(0.12) : .linear(duration: 0.1), after: lift ? 0.12 : 0.1,
              restoreFocus: true) { [weak self] in
            self?.model.reset()
            self?.showPill(destination: dest, on: screen)
        }
    }

    private func showPill(destination: String, on screen: NSScreen?) {
        pillHide?.cancel()
        let host = NSHostingView(rootView: PillView(destination: destination))
        pill.contentView = host
        place(pill, size: host.fittingSize, on: screen)
        // 180 ms in: scale .96 → 1 plus opacity (opacity only with Reduce Motion); hold 0.9 s; 150 ms out.
        let end = pill.frame
        if !M.reduced {
            pill.setFrame(end.insetBy(dx: end.width * 0.02, dy: end.height * 0.02), display: false)
        }
        pill.alphaValue = 0
        pill.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "Saved to \(destination)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = M.nsEnter
            pill.animator().alphaValue = 1
            pill.animator().setFrame(end, display: true)
        }
        let hide = DispatchWorkItem { [pill] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.15
                ctx.timingFunction = M.nsExit
                pill.animator().alphaValue = 0
            }, completionHandler: { pill.orderOut(nil) })
        }
        pillHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18 + 0.9, execute: hide)
    }

    /// Centered horizontally on the (mouse's) screen; the visible top edge (`inset` into the window) sits 23% down.
    private func place(_ w: NSWindow, size: NSSize, on screen: NSScreen? = nil, inset: CGFloat = 0) {
        let mouse = NSEvent.mouseLocation
        let s = screen ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let f = s?.frame else { return }
        let top = f.maxY - f.height * 0.23 + inset
        w.setFrame(NSRect(x: f.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height),
                   display: true)
    }
}
