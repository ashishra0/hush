import AppKit
import HushCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

extension NSPasteboard.PasteboardType { static let opml = Self("org.opml.opml") }

enum RowID: Hashable { case task(TaskID), draft }
enum Editing: Equatable { case task(TaskID), draft }

/// An uncommitted new row (D12: empty new rows are never persisted).
struct Draft: Equatable { var parent: TaskID?; var after: TaskID? }

struct KeyPress {
    let code: UInt16
    let cmd, opt, shift, ctrl: Bool
    let typed: String
    var isRepeat = false
}

enum FindState { case none, ancestor, match }

struct FlatRow: Identifiable {
    let id: RowID
    let task: TaskItem?          // nil = draft
    let depth: Int
    let ancestors: [TaskID]      // outermost first; ancestors[k] owns guide k
    let childCount: Int
    let descendantCount: Int
    var findState: FindState = .none
}

struct FocusSnap { let title: String; let note: String; let crumb: String }

/// Focus Mode session: one task at a time, "next" = pre-order successor.
struct FocusSession {
    var current: TaskID?          // nil = nothing left
    var queued: TaskID?
    var finished = 0
    var outgoing: FocusSnap?      // task that was just completed, animating out
    var start = Date()
    var last: TaskID?             // selected on exit when current is nil
    var ringAmp = 1.0             // completion ring amplitude for `outgoing`
}

/// A row group that has already been completed in the store but is still animating out (Strike & Fold).
struct Ghost: Identifiable {
    let id = UUID()
    let start = Date()
    let rows: [FlatRow]
    let anchor: RowID?           // display row it sits right after
    let heights: [CGFloat]       // natural row heights (rows can wrap)
    let reduceMotion: Bool
    var ringAmp = 1.0            // .6 when damped (rapid completions)
    /// ms. Children strike +40ms apart, then the whole branch folds as one.
    var foldStart: Double { reduceMotion ? 520 : 160 + 40 * Double(rows.count - 1) }
    var duration: Double { reduceMotion ? 520 : foldStart + 120 }
}

struct Toast: Identifiable { let id = UUID(); var verb = "Done"; let title: String; var undoable = true }

/// A parsed outline waiting for the preview sheet's confirmation.
struct PendingImport {
    let name: String
    let nodes: [DraftNode]
    var count: Int { nodes.reduce(0) { $0 + $1.count } }
    var done: Int { nodes.reduce(0) { $0 + $1.doneCount() } }
}

/// 3 px refusal nudge (impossible indent/outdent).
struct Nudge: Equatable { let id: TaskID; let dx: CGFloat }
/// 600 ms highlight on a row that undo/redo brought back.
struct Pulse: Equatable { let id: TaskID; let at = Date() }

/// D15 drop target: a gap between visible rows plus the depth chosen by horizontal drag.
struct DropTarget: Equatable {
    let gap: Int, depth: Int
    let parent: TaskID?, index: Int
    let y: CGFloat               // drop line position in rows space
}
struct DragState { let id: TaskID; var dy: CGFloat; var originY: CGFloat; var target: DropTarget? }

struct DisplayRow: Identifiable {
    let row: FlatRow
    let ghost: Ghost?
    let index: Int
    var id: String {
        if let ghost { return "g\(ghost.id)-\(index)" }
        return Self.key(row.id)
    }
    static func key(_ id: RowID) -> String {
        switch id { case .task(let t): "t\(t.raw)"; case .draft: "draft" }
    }
}

@MainActor @Observable
final class OutlineModel {
    @ObservationIgnored let store: TaskStore
    @ObservationIgnored private var sub: Subscription?

    private(set) var tree: [OutlineNode] = []
    private(set) var homeOpenCount = 0
    private(set) var zoomPath: [TaskID] = []
    var selection: TaskID?
    private(set) var editing: Editing?
    var editText = ""
    private(set) var draft: Draft?
    /// Caret offset for the row about to be edited; nil = end.
    var editCaret: Int?
    var pendingInsert: String?
    private(set) var ghosts: [Ghost] = []
    private(set) var toast: Toast?
    private(set) var drag: DragState?
    private(set) var find = ""
    var findActive = false                      // find field has keyboard focus
    private(set) var findFocusTick = 0
    private(set) var findBlurTick = 0
    @ObservationIgnored private var preFindSelection: TaskID?
    private(set) var focus: FocusSession?
    var showShortcuts = false
    private(set) var pendingImport: PendingImport?
    private(set) var todayCount = 0
    private(set) var nudge: Nudge?
    private(set) var pulse: Pulse?
    /// Consecutive auto-repeats of the held key.
    private var repeats = 0
    /// Held keys go fast (motion law 3): after the 2nd auto-repeat, layout changes land instantly.
    var layoutAnim: Animation? { repeats >= 2 ? nil : Theme.Motion.glide }
    /// Zoom is a scene change: the title morphs between row and page (crossfade under Reduce Motion).
    private var zoomAnim: Animation? { repeats >= 2 ? nil : Theme.Motion.move(Theme.Motion.scene) }
    /// Empty Home and nothing ever finished: show the dashed guide rows.
    private(set) var firstRun = false
    private(set) var momentumPulse: Date?
    @ObservationIgnored var rowFrames: [String: CGRect] = [:]
    @ObservationIgnored weak var marksAnchor: NSView?
    @ObservationIgnored var onFocusChange: (Bool) -> Void = { _ in }
    @ObservationIgnored private var dragCancelled = false

    // Page note (the zoomed task's note, edited above its steps)
    private(set) var noteText = ""
    private(set) var noteSyncTick = 0           // bumps when the store's note must replace the editor's text
    var noteFocused = false
    @ObservationIgnored var wantsNoteFocus = false
    @ObservationIgnored weak var noteView: NSTextView?
    @ObservationIgnored private var notePage: TaskID?
    @ObservationIgnored private var noteSaved = ""
    @ObservationIgnored private var noteSaveWork: DispatchWorkItem?

    init(store: TaskStore) {
        self.store = store
        reload()
        selection = navRows.first?.task?.id
        sub = store.observeOutline { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }
    }

    // MARK: Derived

    var zoomRoot: TaskID? { zoomPath.last }
    var zoomNode: OutlineNode? { zoomRoot.flatMap(node) }
    var title: String { zoomNode?.task.title ?? "Home" }
    var openCount: Int { zoomNode?.openDescendantCount ?? homeOpenCount }
    var crumbs: [String] { ["Home"] + zoomPath.map { node($0)?.task.title ?? "" } }
    /// The zoomed task when it can carry a note (not Home, not Inbox).
    var pageID: TaskID? { zoomNode.flatMap { $0.task.isInbox ? nil : $0.id } }

    private var zoomNodes: [OutlineNode] {
        var level = tree
        for id in zoomPath { level = level.first { $0.id == id }?.children ?? [] }
        return level
    }

    func node(_ id: TaskID) -> OutlineNode? {
        func find(_ nodes: [OutlineNode]) -> OutlineNode? {
            for n in nodes { if n.id == id { return n }; if let f = find(n.children) { return f } }
            return nil
        }
        return find(tree)
    }

    /// Visible rows of the current zoom level (no ghosts), incl. the draft row.
    var realRows: [FlatRow] {
        var out: [FlatRow] = []
        if isFinding { walkFind(zoomNodes, depth: 0, anc: [], &out) }
        else { walk(zoomNodes, parent: zoomRoot, depth: 0, anc: [], &out) }
        return out
    }
    /// Rows the selection can land on (only matches while finding).
    private var navRows: [FlatRow] {
        realRows.filter { $0.task != nil && (!isFinding || $0.findState == .match) }
    }

    var findQuery: String { find.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isFinding: Bool { !findQuery.isEmpty }
    var momentumVisible: Bool { UserDefaults.standard.bool(forKey: "showMomentum") && todayCount > 0 }

    /// Matches (case-insensitive substring, Inbox node itself excluded) with their ancestors, all expanded.
    private func walkFind(_ nodes: [OutlineNode], depth: Int, anc: [TaskID], _ out: inout [FlatRow]) {
        for n in nodes {
            let m = !n.task.isInbox && n.task.title.range(of: findQuery, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            var sub: [FlatRow] = []
            walkFind(n.children, depth: depth + 1, anc: anc + [n.id], &sub)
            if m || !sub.isEmpty {
                out.append(FlatRow(id: .task(n.id), task: n.task, depth: depth, ancestors: anc, childCount: 0,
                                   descendantCount: 0, findState: m ? .match : .ancestor))
                out += sub
            }
        }
    }

    private func walk(_ nodes: [OutlineNode], parent: TaskID?, depth: Int, anc: [TaskID], _ out: inout [FlatRow]) {
        func draftRow() -> FlatRow {
            FlatRow(id: .draft, task: nil, depth: depth, ancestors: anc, childCount: 0, descendantCount: 0)
        }
        if let d = draft, d.parent == parent, d.after == nil { out.append(draftRow()) }
        for n in nodes {
            out.append(FlatRow(id: .task(n.id), task: n.task, depth: depth, ancestors: anc,
                               childCount: n.children.count, descendantCount: n.openDescendantCount))
            if !n.task.collapsed { walk(n.children, parent: n.id, depth: depth + 1, anc: anc + [n.id], &out) }
            if let d = draft, d.parent == parent, d.after == n.id { out.append(draftRow()) }
        }
    }

    /// Real rows with animating ghosts spliced back in after their anchor.
    var displayRows: [DisplayRow] {
        var out = realRows.map { DisplayRow(row: $0, ghost: nil, index: 0) }
        var remaining = ghosts
        var progress = true
        while progress && !remaining.isEmpty {
            progress = false
            for g in remaining {
                let at: Int
                if let a = g.anchor {
                    guard let i = out.firstIndex(where: { $0.row.id == a }) else { continue }
                    at = i + 1
                } else { at = 0 }
                out.insert(contentsOf: g.rows.enumerated().map { DisplayRow(row: $0.element, ghost: g, index: $0.offset) }, at: at)
                remaining.removeAll { $0.id == g.id }
                progress = true
            }
        }
        return out
    }


    // MARK: Loading

    func reload() {
        let oldIndex = selection.flatMap { s in navRows.firstIndex { $0.id == .task(s) } }
        guard let t = try? store.outline(), let n = try? store.openCount() else { return }
        tree = t
        homeOpenCount = n
        var valid: [TaskID] = []
        var level = tree
        for id in zoomPath {
            guard let nd = level.first(where: { $0.id == id }) else { break }
            valid.append(id); level = nd.children
        }
        if valid != zoomPath { zoomPath = valid }
        syncNote()
        let rows = navRows
        if let s = selection, !rows.contains(where: { $0.id == .task(s) }) {
            selection = rows.isEmpty ? nil : rows[min(oldIndex ?? 0, rows.count - 1)].task?.id
        }
        if case .task(let e) = editing, node(e) == nil { editing = nil }
        todayCount = (try? store.todaySummary().doneCount) ?? 0
        firstRun = zoomPath.isEmpty && homeOpenCount == 0 && (try? store.history(limit: 1).isEmpty) == true
        if var f = focus, f.outgoing == nil, let c = f.current, node(c) == nil {   // changed elsewhere
            f.current = f.queued.flatMap { node($0) != nil ? $0 : nil }
            f.queued = f.current.flatMap { focusNext(after: $0, skipSubtree: false) }
            focus = f
        }
    }

    private func siblings(of id: TaskID) -> (parent: TaskID?, list: [OutlineNode])? {
        func find(_ nodes: [OutlineNode], parent: TaskID?) -> (TaskID?, [OutlineNode])? {
            if nodes.contains(where: { $0.id == id }) { return (parent, nodes) }
            for n in nodes { if let f = find(n.children, parent: n.id) { return f } }
            return nil
        }
        return find(tree, parent: nil)
    }

    /// Next sibling, else previous, else parent (nil when that is the zoom root).
    private func successor(of id: TaskID) -> TaskID? {
        guard let (parent, sibs) = siblings(of: id), let i = sibs.firstIndex(where: { $0.id == id }) else { return nil }
        if i + 1 < sibs.count { return sibs[i + 1].id }
        if i > 0 { return sibs[i - 1].id }
        return parent == zoomRoot ? nil : parent
    }

    // MARK: Selection and editing

    private var current: TaskID? {
        if case .task(let id) = editing { return id }
        return selection
    }

    func click(_ id: TaskID) {
        if noteFocused { blurNote() }
        if selection == id, editing == nil { beginEdit(id); return }
        if editing != .task(id) { commitEditing() }
        selection = id
    }

    func beginEdit(_ id: TaskID, caretAtStart: Bool = false, caret: Int? = nil, insert: String? = nil) {
        guard let t = node(id)?.task, !t.isInbox else { selection = id; return }
        if editing != .task(id) { commitEditing() }
        selection = id
        editing = .task(id)
        editText = t.title
        editCaret = caretAtStart ? 0 : caret
        pendingInsert = insert
    }

    /// Saves the row being edited (blur, Esc, navigation). Empty title reverts (D12); empty draft is discarded.
    func commitEditing() {
        guard let e = editing else { return }
        editing = nil
        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch e {
        case .task(let id):
            guard !text.isEmpty, let old = node(id)?.task, old.title != text else { return }
            do { _ = try store.update(id, title: text) } catch {}
        case .draft:
            guard let d = draft else { return }
            draft = nil
            if text.isEmpty {
                selection = (d.after ?? d.parent).flatMap { node($0) != nil ? $0 : nil } ?? navRows.first?.task?.id
            } else if let t = try? store.create(title: text, parent: d.parent, after: d.after) {
                selection = t.id
            }
        }
        reload()
    }

    /// Field-end notification; ignored if editing has already moved on.
    func fieldDidEnd(_ e: Editing) { if editing == e { commitEditing() } }

    func moveSelection(_ delta: Int) {
        let wasEditing = editing != nil
        commitEditing()
        let rows = navRows
        guard !rows.isEmpty else { return }
        let i = selection.flatMap { s in rows.firstIndex { $0.id == .task(s) } }
        let n = i.map { min(max($0 + delta, 0), rows.count - 1) } ?? (delta > 0 ? 0 : rows.count - 1)
        guard let id = rows[n].task?.id else { return }
        if wasEditing { beginEdit(id) } else { selection = id }
    }

    private func startDraft(parent: TaskID?, after: TaskID?) {
        commitEditing()
        draft = Draft(parent: parent, after: after)
        editing = .draft
        editText = ""
        editCaret = nil
        pendingInsert = nil
        selection = nil
    }

    /// The persistent "New task" row: start a draft at the end of the current level.
    func addAtEnd() { startDraft(parent: zoomRoot, after: zoomNodes.last?.id) }

    private func newSiblingBelow() {
        if let id = selection, let (parent, _) = siblings(of: id) { startDraft(parent: parent, after: id) }
        else if zoomRoot != nil || navRows.isEmpty { startDraft(parent: zoomRoot, after: nil) }
        else { selection = navRows.first?.task?.id }
    }

    /// ↵ while editing: text after the caret moves to a new sibling below; children stay.
    func splitEditing(caret: Int) {
        guard let e = editing else { return }
        let ns = editText as NSString
        let c = min(max(caret, 0), ns.length)
        let before = ns.substring(to: c), after = ns.substring(from: c)
        let hasBefore = !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var anchor: TaskID, parent: TaskID?
        switch e {
        case .draft:
            guard hasBefore, let d = draft else { return }
            guard let t = try? store.create(title: before, parent: d.parent, after: d.after) else { return }
            (anchor, parent) = (t.id, d.parent)
            draft = nil
        case .task(let id):
            guard let t = node(id)?.task else { return }
            if !hasBefore { commitEditing(); startDraft(parent: t.parentID, after: id); return }
            do { _ = try store.update(id, title: before) } catch { return }
            (anchor, parent) = (id, t.parentID)
        }
        editing = nil
        if !after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let n = try? store.create(title: after, parent: parent, after: anchor) {
            reload()
            beginEdit(n.id, caretAtStart: true)
        } else {
            reload()
            startDraft(parent: parent, after: anchor)
        }
    }

    // MARK: Structure ops (no-ops on HushError, e.g. Inbox protection)

    /// Runs `body` against the current row, keeping edit mode if it was active.
    @discardableResult
    private func mutate(_ id: TaskID, _ body: () throws -> Void) -> Bool {
        let wasEditing = editing == .task(id)
        commitEditing()
        var ok = true
        withAnimation(layoutAnim) {
            ok = (try? body()) != nil
            reload()
        }
        if wasEditing { beginEdit(id) }
        return ok
    }

    /// Refusal: the row nudges 3 px toward the impossible move and back (120 ms). No shake, no sound.
    private func bump(_ id: TaskID, _ dx: CGFloat) {
        guard !Theme.reduceMotion else { return }
        withAnimation(.linear(duration: 0.06)) { nudge = Nudge(id: id, dx: dx) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            withAnimation(.linear(duration: 0.06)) { self?.nudge = nil }
        }
    }

    func indentCurrent() {
        if editing == .draft, var d = draft {   // ⇥ on a new empty row: nest under the previous sibling
            guard let prev = d.after, let n = node(prev) else { return }
            if n.task.collapsed { try? store.setCollapsed(prev, false) }
            d = Draft(parent: prev, after: n.children.last?.id)
            draft = d; reload(); return
        }
        guard let id = current else { return }
        let ok = mutate(id) {
            try store.indent(id)
            if let p = try store.task(id).parentID, node(p)?.task.collapsed == true { try store.setCollapsed(p, false) }
        }
        if !ok { bump(id, 3) }
    }

    func outdentCurrent() {
        if editing == .draft, let d = draft {
            guard let p = d.parent, p != zoomRoot, let (gp, _) = siblings(of: p) else { return }
            draft = Draft(parent: gp, after: p); reload(); return
        }
        guard let id = current else { return }
        guard siblings(of: id)?.parent != zoomRoot, mutate(id, { try store.outdent(id) }) else { bump(id, -3); return }
    }

    /// ⌥⌘↑↓: swap with the neighbouring sibling; at the edge, cross into the parent's neighbour (last child going up,
    /// first child going down) like WorkFlowy. Never leaves the current zoom.
    func reorder(_ up: Bool) {
        guard let id = current else { return }
        mutate(id) {
            if try up ? store.moveUp(id) : store.moveDown(id) { return }
            guard let p = siblings(of: id)?.parent, p != zoomRoot, let aunts = siblings(of: p)?.list,
                  let i = aunts.firstIndex(where: { $0.id == p }), aunts.indices.contains(up ? i - 1 : i + 1)
            else { throw HushError.invalidMove }
            let dest = aunts[up ? i - 1 : i + 1]
            try store.move(id, newParent: dest.id, index: up ? dest.children.count : 0)
            if dest.task.collapsed { try store.setCollapsed(dest.id, false) }
        }
    }

    /// ⌫ at the start of the edited row: its text joins the row above at the caret, its children follow, one undo.
    func mergeUp() {
        guard case .task(let id) = editing, !isFinding else { return }
        let rows = navRows
        guard let i = rows.firstIndex(where: { $0.id == .task(id) }), i > 0, let above = rows[i - 1].task, !above.isInbox
        else { bump(id, -3); return }
        let seam = (above.title as NSString).length
        let text = editText
        editing = nil                                  // the merge saves the edited text itself
        var ok = false
        withAnimation(layoutAnim) {
            ok = (try? store.merge(id, into: above.id, title: text)) != nil
            reload()
        }
        if ok { beginEdit(above.id, caret: seam) } else { beginEdit(id, caretAtStart: true); bump(id, -3) }
    }

    /// ⌥⌘. or ⌥-click a chevron: collapse (or expand) every sibling that has children, following the row's own state.
    func toggleCollapseLevel(_ id: TaskID? = nil) {
        guard let id = id ?? current, let n = node(id), let sibs = siblings(of: id)?.list else { return }
        let parents = sibs.filter { !$0.children.isEmpty }
        guard !parents.isEmpty else { return }
        let collapse = n.children.isEmpty ? !parents.allSatisfy(\.task.collapsed) : !n.task.collapsed
        commitEditing()
        if collapse, let s = selection, let anc = realRows.first(where: { $0.id == .task(s) })?.ancestors,
           let hidden = parents.first(where: { anc.contains($0.id) }) { selection = hidden.id }
        withAnimation(layoutAnim) {
            for p in parents where p.task.collapsed != collapse { try? store.setCollapsed(p.id, collapse) }
            reload()
        }
    }

    func toggleCollapse(_ id: TaskID? = nil, expandOnly: Bool = false) {
        guard let id = id ?? current, let n = node(id), n.children.count > 0 else { return }
        let collapse = !n.task.collapsed
        if expandOnly && collapse { return }
        if collapse, let s = selection, s != id, realRows.first(where: { $0.id == .task(s) })?.ancestors.contains(id) == true {
            selection = id
        }
        withAnimation(layoutAnim) {
            try? store.setCollapsed(id, collapse)
            reload()
        }
    }

    func deleteSelected() {
        guard editing == nil, let id = selection, node(id)?.task.isInbox == false else { return }
        let next = successor(of: id), title = node(id)?.task.title ?? ""
        withAnimation(layoutAnim) {
            guard (try? store.delete(id)) != nil else { return }
            selection = next
            reload()
            toast = Toast(verb: "Deleted", title: title)
        }
    }

    // MARK: Zoom

    /// ⌘], the row's Open button: the task becomes the page (note on top, steps below).
    func zoomIn(_ target: TaskID? = nil) {
        guard let id = target ?? current else { return }
        guard let anc = ancestors(of: id) else { return }
        commitEditing()
        blurNote()
        withAnimation(zoomAnim) {
            // zoomPath is the full chain from the top level, so a nested row brings its ancestors along
            zoomPath = anc + [id]
            syncNote()
            selection = navRows.first?.task?.id
        }
        if pageID != nil, noteText.isEmpty, selection == nil { focusNote() }   // empty page: start writing
    }

    func zoomOut() {
        commitEditing()
        guard !zoomPath.isEmpty else { return }
        blurNote()
        withAnimation(zoomAnim) {
            let last = zoomPath.removeLast()
            syncNote()
            selection = last
        }
    }

    /// Crumb click: level 0 = Home.
    func zoom(toLevel level: Int) {
        commitEditing()
        guard level < zoomPath.count else { return }
        let leaving = zoomPath[level]
        blurNote()
        withAnimation(zoomAnim) {
            zoomPath.removeSubrange(level...)
            syncNote()
            selection = leaving
        }
    }

    // MARK: Page note

    /// Loads the page's note into the editor when the page changes or the store changed it (undo, capture);
    /// a page being left gets its unsaved text written first.
    private func syncNote() {
        if notePage != pageID { flushNote() }
        let stored = pageID.flatMap { node($0)?.task.note } ?? ""
        if notePage != pageID || stored != noteSaved {
            notePage = pageID
            noteSaved = stored; noteText = stored
            noteSyncTick += 1
        }
    }

    func noteChanged(_ text: String) {
        noteText = text
        noteSaveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flushNote() }
        noteSaveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }

    func flushNote() {
        noteSaveWork?.cancel()
        guard let p = notePage, noteText != noteSaved, node(p) != nil else { return }
        noteSaved = noteText
        _ = try? store.update(p, note: noteText)
    }

    func focusNote() {
        guard pageID != nil else { return }
        commitEditing()
        selection = nil
        if let v = noteView, let w = v.window { w.makeFirstResponder(v) } else { wantsNoteFocus = true }
    }

    func blurNote() {
        flushNote()
        if noteFocused, let v = noteView, v.window?.firstResponder === v { v.window?.makeFirstResponder(nil) }
    }

    /// Esc / ⇥ in the note: back to the steps.
    func leaveNote() {
        blurNote()
        if let first = navRows.first?.task?.id { selection = first } else { addAtEnd() }
    }

    /// ⌥↵: the caret's line (or every selected line) leaves the note and becomes the page's last step(s).
    func promoteNoteLines(_ tv: NSTextView) {
        guard let page = pageID else { return }
        let ns = tv.string as NSString
        let r = ns.paragraphRange(for: tv.selectedRange())
        let titles = ns.substring(with: r).components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !titles.isEmpty else { return }
        let rest = ns.replacingCharacters(in: r, with: "")
        guard (try? store.extract(titles, into: page, note: rest)) != nil else { return }
        noteSaveWork?.cancel()
        noteSaved = rest; noteText = rest
        tv.string = rest
        tv.setSelectedRange(NSRange(location: min(r.location, (rest as NSString).length), length: 0))
        tv.undoManager?.removeAllActions(withTarget: tv)   // ⌘Z now goes to the store and brings the line back
        reload()
    }

    /// ⌘↵ in the note completes the page itself: back out, then Strike & Fold its row.
    private func completePage() {
        guard let id = pageID else { return }
        zoomOut()
        complete(id)
    }

    private func handleNote(_ k: KeyPress) -> Bool {
        switch k.code {
        case 53: leaveNote(); return true                                        // Esc
        case 48 where !k.cmd && !k.opt && !k.shift: leaveNote(); return true      // ⇥
        case 36 where k.cmd, 76 where k.cmd: completePage(); return true         // ⌘↵
        case 33 where k.cmd: zoomOut(); return true                              // ⌘[
        case 30 where k.cmd: return true                                         // ⌘] has nothing to open
        case 6 where k.cmd && !k.shift && noteView?.undoManager?.canUndo != true:
            undo(); return true                                                  // e.g. right after ⌥↵
        default: return false                                                    // typing, ⌥↵, text undo
        }
    }

    // MARK: Strike & Fold

    func complete(_ id: TaskID? = nil) {
        guard let id = id ?? current else { return }
        commitEditing()
        let rows = displayRows
        guard let i = rows.firstIndex(where: { $0.ghost == nil && $0.row.id == .task(id) }),
              let t = rows[i].row.task, !t.isInbox else { return }
        let top = rows[i].row
        var slice = [top]
        var j = i + 1
        while j < rows.count, rows[j].row.depth > top.depth {
            if rows[j].ghost == nil, rows[j].row.task != nil { slice.append(rows[j].row) }
            j += 1
        }
        let anchor = i > 0 ? rows[i - 1].row.id : nil
        let next = successor(of: id)
        guard (try? store.complete(id)) != nil else { return }
        let heights = slice.map { rowFrames[DisplayRow.key($0.id)]?.height ?? Theme.rowHeight }
        let g = Ghost(rows: slice, anchor: anchor, heights: heights, reduceMotion: Theme.reduceMotion, ringAmp: nextRingAmp())
        ghosts.append(g)
        momentumPulse = Date()
        toast = Toast(title: t.title)
        selection = next
        reload()
        DispatchQueue.main.asyncAfter(deadline: .now() + (g.duration + 80) / 1000) { [weak self] in
            self?.ghosts.removeAll { $0.id == g.id }
        }
    }

    private var completionTimes: [Date] = []
    /// Completion ring amplitude: after 3 completions within 2 s, rings drop to 60% so a burst never becomes a light show.
    private func nextRingAmp() -> Double {
        let now = Date()
        completionTimes = completionTimes.filter { now.timeIntervalSince($0) < 2 } + [now]
        return completionTimes.count > 3 ? 0.6 : 1
    }

    /// Anchors the Daily Closure card to the toolbar marks (click or ⌘D).
    func showClosureFromMarks() -> Bool {
        guard momentumVisible, let v = marksAnchor, v.window != nil else { return false }
        ClosureCard.show(relativeTo: v, store: store)
        return true
    }

    // MARK: Import

    /// Drop on the window or Settings › Import: parse, then preview. Nothing changes until ↵.
    func importFile(_ url: URL) {
        commitEditing()
        guard let data = try? Data(contentsOf: url), let nodes = try? OPML.parse(data), !nodes.isEmpty else {
            toast = Toast(verb: "Couldn't import", title: "\(url.lastPathComponent) isn't an OPML outline", undoable: false)
            return
        }
        pendingImport = PendingImport(name: url.lastPathComponent, nodes: nodes)
    }

    /// Into the current zoom (Home = top level), as one undo step.
    func confirmImport() {
        guard let p = pendingImport else { return }
        pendingImport = nil
        guard let ids = try? store.importOutline(p.nodes, into: zoomRoot) else { return }
        withAnimation(layoutAnim) {
            reload()
            if let first = ids.first(where: { node($0) != nil }) { selection = first }
            toast = Toast(verb: "Imported", title: "\(p.count) \(p.count == 1 ? "task" : "tasks")")
        }
    }

    func cancelImport() { pendingImport = nil }

    // MARK: Copy / paste / export structure

    /// ⌘C on a selected row (not editing): its open subtree as indented text plus OPML (notes survive a Hush-to-Hush paste).
    func copySelection() -> Bool {
        guard editing == nil, let s = selection, let n = node(s) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(OutlineExport.text([n]), forType: .string)
        pb.setString(OutlineExport.opml([n], title: n.task.title), forType: .opml)
        return true
    }

    /// ⌘V: rows land right after the selected (or edited) row as one undo. While editing, a single line pastes as text.
    func pasteStructure() -> Bool {
        let pb = NSPasteboard.general
        let text = pb.string(forType: .string) ?? ""
        if editing == .draft { return false }
        if editing != nil, text.split(whereSeparator: \.isNewline).filter({ !$0.allSatisfy(\.isWhitespace) }).count < 2,
           pb.string(forType: .opml) == nil { return false }
        let nodes: [DraftNode]
        if let x = pb.string(forType: .opml) ?? (text.contains("<opml") ? text : nil), let n = try? OPML.parse(Data(x.utf8)) { nodes = n }
        else { nodes = PlainOutline.parse(text) }
        guard !nodes.isEmpty else { return false }
        let anchor: TaskID? = { if case .task(let id) = editing { return id }; return selection }()
        commitEditing()
        let parent = anchor == nil ? zoomRoot : anchor.flatMap { node($0)?.task.parentID }   // siblings of the anchor
        let count = nodes.reduce(0) { $0 + $1.count }
        withAnimation(layoutAnim) {
            guard let ids = try? store.importOutline(nodes, into: parent, after: anchor) else { return }
            reload()
            if let last = ids.last(where: { node($0) != nil }) { selection = last }
            if count > 1 { toast = Toast(verb: "Pasted", title: "\(count) tasks") }
        }
        return true
    }

    /// ⌘⇧E: the current zoom (or only the selected task) as Markdown, OPML or text.
    func exportOutline() {
        commitEditing()
        let p = NSSavePanel()
        let formats: [(String, String)] = [("Markdown", "md"), ("OPML", "opml"), ("Plain text", "txt")]
        let format = NSPopUpButton(frame: .zero, pullsDown: false)
        format.addItems(withTitles: formats.map(\.0))
        let onlySelected = NSButton(checkboxWithTitle: "Only the selected task", target: nil, action: nil)
        onlySelected.isEnabled = selection.flatMap(node) != nil
        let box = NSStackView(views: [format, onlySelected])
        box.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        p.accessoryView = box
        p.nameFieldStringValue = "\(title).md"
        p.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        let retype = FormatTarget { [weak p] in
            let ext = formats[format.indexOfSelectedItem].1
            p?.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]
            p?.nameFieldStringValue = ((p?.nameFieldStringValue ?? "") as NSString).deletingPathExtension + "." + ext
        }
        format.target = retype
        format.action = #selector(FormatTarget.fire)
        guard withExtendedLifetime(retype, { p.runModal() == .OK }), let url = p.url else { return }
        let nodes = onlySelected.state == .on ? selection.flatMap(node).map { [$0] } ?? [] : zoomNodes
        let out: String
        switch formats[format.indexOfSelectedItem].1 {
        case "opml": out = OutlineExport.opml(nodes, title: title)
        case "txt": out = OutlineExport.text(nodes)
        default: out = OutlineExport.markdown(nodes)
        }
        do { try out.write(to: url, atomically: true, encoding: .utf8) }
        catch { toast = Toast(verb: "Couldn't export", title: error.localizedDescription, undoable: false); return }
        toast = Toast(verb: "Exported", title: url.lastPathComponent, undoable: false)
    }

    func dismissToast(_ id: UUID) { if toast?.id == id { toast = nil } }

    // MARK: Undo / redo (Core owns the stack; we reselect what it touched)

    func undo() { replay { try store.undo() } }
    func redo() { replay { try store.redo() } }

    private func replay(_ f: () throws -> [TaskID]) {
        commitEditing()
        guard let ids = try? f(), !ids.isEmpty else { return }
        toast = nil
        withAnimation(layoutAnim) {
            ghosts.removeAll { g in g.rows.contains { r in r.task.map { ids.contains($0.id) } ?? false } }
            reload()
            if let id = ids.first(where: { node($0) != nil }) { reveal(id) }
            else if let id = ids.first(where: { i in navRows.contains { $0.id == .task(i) } }) { selection = id }
        }
        if let s = selection, ids.contains(s) { pulse = Pulse(id: s) }
    }

    /// Select `id`, leaving a zoom it isn't under and expanding collapsed ancestors so it is visible.
    func reveal(_ id: TaskID) {
        guard let anc = ancestors(of: id) else { return }
        if let z = zoomRoot, !anc.contains(z), id != z { zoomPath = [] }
        for a in anc where node(a)?.task.collapsed == true { try? store.setCollapsed(a, false) }
        reload()
        selection = id
    }

    private func ancestors(of id: TaskID) -> [TaskID]? {
        func find(_ nodes: [OutlineNode], _ path: [TaskID]) -> [TaskID]? {
            for n in nodes {
                if n.id == id { return path }
                if let f = find(n.children, path + [n.id]) { return f }
            }
            return nil
        }
        return find(tree, [])
    }

    // MARK: Drag reorder (D15)

    func dragChanged(_ id: TaskID, location: CGPoint, translation: CGSize) {
        if dragCancelled { return }
        if drag == nil { commitEditing(); selection = id }
        let origin = rowFrames[DisplayRow.key(.task(id))]?.minY ?? 0
        drag = DragState(id: id, dy: translation.height, originY: origin,
                         target: dropTarget(id, y: location.y, dx: translation.width))
    }

    func dragEnded() {
        defer { drag = nil; dragCancelled = false }
        guard !dragCancelled, let d = drag, let t = d.target else { return }
        let cur = siblings(of: d.id)
        if cur?.parent == t.parent, cur?.list.firstIndex(where: { $0.id == d.id }) == t.index { return } // same place
        if let p = t.parent, node(p)?.task.collapsed == true { try? store.setCollapsed(p, false) }
        try? store.move(d.id, newParent: t.parent, index: t.index)
        selection = d.id
        reload()
    }

    func cancelDrag() { if drag != nil { dragCancelled = true; drag = nil } }

    /// `y` is the pointer in rows space; the gap is chosen against real row frames (rows can wrap); `dx` picks depth in 24pt steps.
    private func dropTarget(_ id: TaskID, y: CGFloat, dx: CGFloat) -> DropTarget? {
        let rows = navRows
        guard let i = rows.firstIndex(where: { $0.id == .task(id) }) else { return nil }
        func frame(_ k: Int) -> CGRect {
            rowFrames[DisplayRow.key(rows[k].id)] ?? CGRect(x: 0, y: CGFloat(k) * Theme.rowHeight, width: 0, height: Theme.rowHeight)
        }
        var j = i
        while j + 1 < rows.count, rows[j + 1].depth > rows[i].depth { j += 1 }
        var g = 0
        while g < rows.count, frame(g).midY < y { g += 1 }
        if g > i && g <= j { return nil }                                   // inside its own subtree
        if g == 0, rows.first?.task?.isInbox == true { return nil }         // never above Inbox
        var p = g - 1; if p >= i && p <= j { p = i - 1 }
        var n = g; if n >= i && n <= j { n = j + 1 }
        let prev = p >= 0 ? rows[p] : nil
        let next = n < rows.count ? rows[n] : nil
        let maxD = prev.map { $0.depth + 1 } ?? 0
        let minD = min(next?.depth ?? 0, maxD)
        let d = min(max(rows[i].depth + Int((dx / 24).rounded()), minD), maxD)

        var parent: TaskID? = zoomRoot
        var parentIsCollapsedPrev = false
        if d > 0, let prev {
            if prev.depth == d - 1 {
                parent = prev.task?.id
                parentIsCollapsedPrev = prev.task?.collapsed == true && prev.childCount > 0
            } else { parent = prev.ancestors[d - 1] }
        }
        let sibs = (parent.flatMap(node)?.children ?? tree).filter { $0.id != id }
        let index = parentIsCollapsedPrev ? sibs.count : sibs.filter { s in
            rows.firstIndex { $0.id == .task(s.id) }.map { $0 < g } ?? false
        }.count
        let lineY = g == 0 ? frame(0).minY : frame(g - 1).maxY
        return DropTarget(gap: g, depth: d, parent: parent, index: index, y: lineY)
    }

    // MARK: Find (⌘F)

    func focusFind() { commitEditing(); findFocusTick += 1 }

    func setFind(_ s: String) {
        if !isFinding { preFindSelection = selection }
        find = s
        let rows = navRows
        if isFinding, selection.map({ id in !rows.contains { $0.id == .task(id) } }) ?? true {
            selection = rows.first?.task?.id
        }
        if !isFinding, let p = preFindSelection { selection = p }
    }

    /// Esc: clear the filter, restore selection, hand focus back to the outline.
    func clearFind() {
        let restore = preFindSelection
        find = ""
        findBlurTick += 1
        if let r = restore, node(r) != nil { selection = r }
    }

    /// ↵: clear the filter, reveal (expand ancestors) and select the highlighted match.
    func jumpToMatch() {
        let id = isFinding ? selection : nil
        find = ""
        findBlurTick += 1
        if let id { reveal(id) } else if let r = preFindSelection { selection = r }
    }

    // MARK: Focus Mode (⌘⇧F)

    /// Whole-outline pre-order (Inbox node itself skipped, its children kept).
    private func preorder() -> [OutlineNode] {
        var out: [OutlineNode] = []
        func go(_ nodes: [OutlineNode]) { for n in nodes { if !n.task.isInbox { out.append(n) }; go(n.children) } }
        go(tree)
        return out
    }

    private func focusNext(after id: TaskID, skipSubtree: Bool) -> TaskID? {
        let flat = preorder()
        guard let i = flat.firstIndex(where: { $0.id == id }) else { return nil }
        var skip = Set<TaskID>()
        if skipSubtree { func add(_ n: OutlineNode) { skip.insert(n.id); n.children.forEach(add) }; add(flat[i]) }
        return flat[(i + 1)...].first { !skip.contains($0.id) }?.id
    }

    func snap(_ id: TaskID) -> FocusSnap? {
        guard let n = node(id) else { return nil }
        let path = (ancestors(of: id) ?? []).compactMap { node($0)?.task.title }
        let crumb = (path.isEmpty ? ["Home"] : path).joined(separator: " › ")
        return FocusSnap(title: n.task.title, note: n.task.note, crumb: crumb)
    }

    /// Up to 5 rows before / after the focused task in pre-order, for the 10% ghost context.
    func focusContext() -> (above: [(String, Int)], below: [(String, Int)]) {
        func depth(_ id: TaskID) -> Int { ancestors(of: id)?.count ?? 0 }
        let flat = preorder()
        guard let c = focus?.current, let i = flat.firstIndex(where: { $0.id == c }) else {
            return (flat.suffix(5).map { ($0.task.title, depth($0.id)) }, [])
        }
        return (flat[max(0, i - 5)..<i].map { ($0.task.title, depth($0.id)) },
                flat[(i + 1)...].prefix(5).map { ($0.task.title, depth($0.id)) })
    }

    /// Test hook (HUSH_OPEN=focus): focus the first non-Inbox top-level task.
    func focusFirstTask() {
        if let n = tree.first(where: { !$0.task.isInbox }) { selection = n.id; toggleFocus() }
    }

    /// Test hook (HUSH_OPEN=page): open the first task that has a note as a page.
    func openFirstNotePage() {
        if let n = preorder().first(where: { !$0.task.note.isEmpty }) ?? preorder().first { zoomIn(n.id) }
    }

    func toggleFocus() {
        if focus != nil { exitFocus(); return }
        commitEditing()
        guard let id = selection, let n = node(id), !n.task.isInbox else { return }
        if isFinding { clearFind() }
        withAnimation(Theme.reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            focus = FocusSession(current: id, queued: focusNext(after: id, skipSubtree: false))
        }
        onFocusChange(true)
    }

    func exitFocus() {
        guard let f = focus else { return }
        let target = f.current ?? f.queued ?? f.last
        withAnimation(Theme.reduceMotion ? nil : .easeInOut(duration: 0.2)) { focus = nil }
        onFocusChange(false)
        if let t = target, node(t) != nil { reveal(t) }
    }

    func focusSkip() {
        guard var f = focus, let c = f.current, let n = f.queued else { return }
        f.last = c; f.current = n; f.queued = focusNext(after: n, skipSubtree: false)
        withAnimation(.easeInOut(duration: 0.15)) { focus = f }
    }

    /// ⌘↵: complete the focused task; it lifts away while the next one rises in.
    func focusComplete() {
        guard var f = focus, let c = f.current, let out = snap(c) else { return }
        let next = focusNext(after: c, skipSubtree: true)
        guard (try? store.complete(c)) != nil else { return }
        f.outgoing = out; f.start = Date(); f.last = c; f.ringAmp = nextRingAmp()
        f.finished += 1
        f.current = next
        f.queued = next.flatMap { focusNext(after: $0, skipSubtree: false) }
        focus = f
        momentumPulse = Date()
        reload()
        let started = f.start
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if self?.focus?.start == started { self?.focus?.outgoing = nil }
        }
    }

    private func handleFocus(_ k: KeyPress) -> Bool {
        switch k.code {
        case 53: exitFocus(); return true
        case 3 where k.cmd && k.shift: exitFocus(); return true
        case 36 where k.cmd, 76 where k.cmd: focusComplete(); return true
        case 125 where !k.cmd && !k.opt: focusSkip(); return true
        default: return !k.cmd                       // no typing into the hidden outline
        }
    }

    // MARK: Keys

    /// Returns true if handled. While editing, plain keys (typing, ↵, ⇥, Esc, arrows) belong to the text field.
    func handle(_ k: KeyPress) -> Bool {
        repeats = k.isRepeat ? repeats + 1 : 0
        if showShortcuts {                            // ⌘/ sheet: Esc or ⌘/ closes, nothing else leaks through
            if k.code == 53 || (k.code == 44 && k.cmd) { showShortcuts = false }
            return !k.cmd
        }
        if pendingImport != nil {                     // import preview: ↵ imports, Esc cancels, nothing leaks through
            if k.code == 53 { cancelImport() } else if k.code == 36 || k.code == 76 { confirmImport() }
            return true
        }
        if focus != nil { return handleFocus(k) }
        if k.code == 44 && k.cmd { commitEditing(); showShortcuts = true; return true }       // ⌘/
        if k.code == 14 && k.cmd && k.shift { exportOutline(); return true }                    // ⌘⇧E
        if k.code == 8 && k.cmd && !k.shift && !k.opt && !noteFocused && !findActive { return copySelection() }   // ⌘C
        if k.code == 9 && k.cmd && !k.shift && !k.opt && !noteFocused && !findActive { return pasteStructure() }  // ⌘V
        if k.code == 3 && k.cmd && k.shift { toggleFocus(); return true }                       // ⌘⇧F
        if k.code == 3 && k.cmd { focusFind(); return true }                                    // ⌘F
        if noteFocused { return handleNote(k) }
        if findActive || isFinding, !k.cmd {
            switch k.code {
            case 53: clearFind(); return true
            case 36, 76: jumpToMatch(); return true
            case 126, 125: moveSelection(k.code == 126 ? -1 : 1); return true
            default: return !findActive            // typing belongs to the Find field
            }
        }
        let isEditing = editing != nil
        switch k.code {
        case 53 where drag != nil:                    // Esc cancels a drag
            cancelDrag(); return true
        case 6 where k.cmd && !k.opt && !isEditing:   // ⌘Z / ⇧⌘Z
            k.shift ? redo() : undo(); return true
        case 36, 76:                                  // ↵
            if k.cmd { complete(); return true }
            if isEditing { return false }
            newSiblingBelow(); return true
        case 48:                                      // ⇥
            if isEditing || k.cmd || k.opt { return false }
            k.shift ? outdentCurrent() : indentCurrent(); return true
        case 126, 125:                                // ↑ ↓
            if k.cmd && k.opt { reorder(k.code == 126); return true }
            if isEditing || k.cmd || k.opt { return false }
            if k.code == 126, pageID != nil, !isFinding, selection == nil || selection == navRows.first?.task?.id {
                focusNote(); return true                                   // ↑ from the first step: into the note
            }
            moveSelection(k.code == 126 ? -1 : 1); return true
        case 47 where k.cmd:                          // ⌘. / ⌥⌘. (whole level)
            k.opt ? toggleCollapseLevel() : toggleCollapse(); return true
        case 124 where k.cmd && !k.opt && !isEditing: // ⌘→
            toggleCollapse(selection, expandOnly: true); return true
        case 51 where k.cmd && !isEditing:            // ⌘⌫
            deleteSelected(); return true
        case 30 where k.cmd:                          // ⌘]
            zoomIn(); return true
        case 33 where k.cmd:                          // ⌘[
            zoomOut(); return true
        case 49 where !isEditing && !k.cmd && !k.ctrl && !k.opt:   // Space
            if let s = selection { beginEdit(s) }
            return true
        default:
            guard !isEditing, !k.cmd, !k.ctrl, let s = selection, !k.typed.isEmpty,
                  k.typed.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) })
            else { return false }
            beginEdit(s, insert: k.typed)
            return true
        }
    }
}

/// Target-action shim for the export panel's format popup.
final class FormatTarget: NSObject {
    let f: () -> Void
    init(_ f: @escaping () -> Void) { self.f = f }
    @objc func fire() { f() }
}
