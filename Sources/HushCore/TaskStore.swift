import Foundation
import GRDB

public final class TaskStore: Sendable {
    /// Days roll over at 04:00 local time.
    public static let dayBoundaryHour = 4
    public static let maxTitleLength = 500
    public static let maxNoteLength = 10_000
    public static let maxHistory = 500

    /// D12: newlines -> spaces, trimmed, 1...500 characters.
    static func normalizedTitle(_ raw: String) throws -> String {
        let t = raw.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { throw HushError.emptyTitle }
        if t.count > maxTitleLength { throw HushError.titleTooLong }
        return t
    }
    static func checkedNote(_ n: String) throws -> String {
        if n.count > maxNoteLength { throw HushError.noteTooLong }
        return n
    }

    private let db: DatabaseQueue
    private let now: @Sendable () -> Date
    private let undoLog = UndoLog()

    public init(path: String, now: @escaping @Sendable () -> Date = { Date() }) throws {
        self.db = try DatabaseQueue(path: path)
        self.now = now
        try Self.migrate(db)
    }

    public static func inMemory(now: @escaping @Sendable () -> Date = { Date() }) throws -> TaskStore {
        try TaskStore(path: ":memory:", now: now)
    }

    /// ~/Library/Application Support/Hush/hush.sqlite (directory is created).
    public static func defaultURL() throws -> URL {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { throw HushError.applicationSupportUnavailable }
        let dir = base.appendingPathComponent("Hush", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("hush.sqlite")
    }

    private static func migrate(_ db: DatabaseQueue) throws {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE task (
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  parentId INTEGER REFERENCES task(id),
                  position INTEGER NOT NULL DEFAULT 0,
                  title TEXT NOT NULL DEFAULT '',
                  note TEXT NOT NULL DEFAULT '',
                  createdAt REAL NOT NULL,
                  completedAt REAL,
                  deletedAt REAL,
                  isInbox INTEGER NOT NULL DEFAULT 0,
                  collapsed INTEGER NOT NULL DEFAULT 0
                );
                CREATE INDEX task_parent ON task(parentId, position);
                CREATE INDEX task_completed ON task(completedAt);
                CREATE UNIQUE INDEX task_one_inbox ON task(isInbox) WHERE isInbox = 1;
                """)
            try db.execute(sql: "INSERT INTO task (position, title, createdAt, isInbox) VALUES (0, 'Inbox', ?, 1)",
                           arguments: [Date().timeIntervalSince1970])
        }
        // Done rows brought in by import carry no real completion date, so day counts and History skip them.
        m.registerMigration("v2-imported") { db in
            try db.execute(sql: "ALTER TABLE task ADD COLUMN imported INTEGER NOT NULL DEFAULT 0")
        }
        try m.migrate(db)
    }

    // MARK: Reads

    public func inbox() throws -> TaskItem {
        try db.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM task WHERE isInbox = 1") else {
                throw HushError.notFound(TaskID(0))
            }
            return TaskItem(row)
        }
    }

    public func task(_ id: TaskID) throws -> TaskItem {
        try db.read { try $0.task(id.raw) }
    }

    /// Open children tree of `root` (nil = whole outline, Inbox first).
    public func outline(root: TaskID? = nil) throws -> [OutlineNode] {
        try db.read { try Self.readOutline($0, root: root) }
    }

    /// "N open" for a zoom node: its open descendants (not itself). nil = Home = all open non-Inbox tasks.
    public func openDescendantCount(of id: TaskID? = nil) throws -> Int {
        guard let id else { return try openCount() }
        return try db.read { try $0.subtree(of: id.raw, openOnly: true).count - 1 }
    }

    public func setCollapsed(_ id: TaskID, _ collapsed: Bool) throws {
        try db.write { try $0.execute(sql: "UPDATE task SET collapsed = ? WHERE id = ?", arguments: [collapsed, id.raw]) }
    }

    /// Open tasks (excluding Inbox), newest created first.
    public func recent(limit: Int) throws -> [TaskItem] {
        try db.read { try Self.readRecent($0, limit: limit) }
    }

    public func openCount() throws -> Int {
        try db.read { try Self.readOpenCount($0) }
    }

    /// Finished tasks grouped by local day (04:00 boundary), newest day first.
    public func history(calendar: Calendar = .current, limit: Int = TaskStore.maxHistory) throws -> [HistoryDay] {
        try db.read { try Self.readHistory($0, calendar: calendar, limit: limit) }
    }

    public func todaySummary(now: Date? = nil, calendar: Calendar = .current) throws -> TodaySummary {
        let at = now ?? self.now()
        return try db.read { try Self.readToday($0, now: at, calendar: calendar) }
    }

    /// Open tasks whose title or note contains `query` (case-insensitive), max 50.
    public func search(_ query: String) throws -> [TaskItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let esc = q.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
        return try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM task WHERE completedAt IS NULL AND deletedAt IS NULL AND isInbox = 0
                AND (title LIKE ?1 ESCAPE '\\' OR note LIKE ?1 ESCAPE '\\')
                ORDER BY createdAt DESC LIMIT 50
                """, arguments: ["%\(esc)%"]).map(TaskItem.init)
        }
    }

    // MARK: Writes

    /// New open task under `parent` (nil = top level), after sibling `after` or at the end.
    @discardableResult
    public func create(title: String, note: String = "", parent: TaskID? = nil, after: TaskID? = nil) throws -> TaskItem {
        let title = try Self.normalizedTitle(title), note = try Self.checkedNote(note)
        let ts = now().timeIntervalSince1970
        return try record { db in
            if let p = parent { try db.requireOpen(p.raw) }
            var sibs = try db.openChildren(of: parent?.raw)
            let idx = after.flatMap { a in sibs.firstIndex(of: a.raw).map { $0 + 1 } } ?? sibs.count
            try db.execute(sql: "INSERT INTO task (parentId, position, title, note, createdAt) VALUES (?, ?, ?, ?, ?)",
                           arguments: [parent?.raw, idx, title, note, ts])
            let id = db.lastInsertedRowID
            sibs.insert(id, at: idx)
            try db.setOrder(parent: parent?.raw, ids: sibs)
            return try db.task(id)
        }
    }

    @discardableResult
    public func update(_ id: TaskID, title: String? = nil, note: String? = nil) throws -> TaskItem {
        let title = try title.map(Self.normalizedTitle), note = try note.map(Self.checkedNote)
        return try record { db in
            let t = try db.task(id.raw)
            if t.isInbox && title != nil { throw HushError.inboxProtected }
            try db.execute(sql: "UPDATE task SET title = ?, note = ? WHERE id = ?",
                           arguments: [title ?? t.title, note ?? t.note, id.raw])
            return try db.task(id.raw)
        }
    }

    /// Import / paste: `nodes` become `parent`'s children (nil = top level), right after `after` or last, as one undo step. Never rejects text:
    /// tags are stripped, newlines become spaces, long titles and notes are cut to the limits. A done node completes its subtree
    /// and is flagged `imported`, so it never counts toward any day or shows in History.
    @discardableResult
    public func importOutline(_ nodes: [DraftNode], into parent: TaskID?, after: TaskID? = nil) throws -> [TaskID] {
        let ts = now().timeIntervalSince1970
        return try record { db in
            if let p = parent { try db.requireOpen(p.raw) }
            func insert(_ n: DraftNode, under p: Int64?, at pos: Int, done inherited: Bool) throws -> Int64 {
                let done = inherited || n.done
                try db.execute(sql: "INSERT INTO task (parentId, position, title, note, createdAt, completedAt, imported) VALUES (?, ?, ?, ?, ?, ?, ?)",
                               arguments: [p, pos, Self.importedTitle(n.title), String(n.note.prefix(Self.maxNoteLength)), ts, done ? ts : nil, done])
                let id = db.lastInsertedRowID
                for (i, c) in n.children.enumerated() { _ = try insert(c, under: id, at: i, done: done) }
                return id
            }
            let start = try db.openChildren(of: parent?.raw).count
            let ids = try nodes.enumerated().map { i, n in try insert(n, under: parent?.raw, at: start + i, done: false) }
            if let a = after {   // move the new open rows up to sit right after `after`
                let fresh = Set(ids)
                var sibs = try db.openChildren(of: parent?.raw)
                let moved = sibs.filter(fresh.contains)
                sibs.removeAll(where: fresh.contains)
                guard let i = sibs.firstIndex(of: a.raw) else { throw HushError.invalidMove }
                sibs.insert(contentsOf: moved, at: i + 1)
                try db.setOrder(parent: parent?.raw, ids: sibs)
            }
            return ids.map(TaskID.init)
        }
    }

    public static func importedTitle(_ raw: String) -> String {
        // Only inline formatting tags (WorkFlowy writes <b>, <i>, <span class=…>…); "<draft>" or "a < b" stay as typed.
        let t = raw.replacingOccurrences(of: #"(?i)</?(b|i|u|s|em|strong|span|a|br|mark|code)(\s[^>]*)?/?>"#, with: "", options: .regularExpression)
            .components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "Untitled" : String(t.prefix(maxTitleLength))
    }

    /// Page ⌥↵: `titles` become `parent`'s last children and its note becomes `note`, as one undo step.
    @discardableResult
    public func extract(_ titles: [String], into parent: TaskID, note: String) throws -> [TaskItem] {
        let titles = try titles.map(Self.normalizedTitle), note = try Self.checkedNote(note)
        let ts = now().timeIntervalSince1970
        return try record { db in
            try db.requireOpen(parent.raw)
            try db.execute(sql: "UPDATE task SET note = ? WHERE id = ?", arguments: [note, parent.raw])
            var sibs = try db.openChildren(of: parent.raw)
            var ids: [Int64] = []
            for t in titles {
                try db.execute(sql: "INSERT INTO task (parentId, position, title, note, createdAt) VALUES (?, ?, ?, '', ?)",
                               arguments: [parent.raw, sibs.count, t, ts])
                sibs.append(db.lastInsertedRowID); ids.append(db.lastInsertedRowID)
            }
            try db.setOrder(parent: parent.raw, ids: sibs)
            return try ids.map { try db.task($0) }
        }
    }

    /// Move under `newParent` (nil = top level) at `index` among open siblings (nil/too large = end).
    public func move(_ id: TaskID, newParent: TaskID?, index: Int? = nil) throws {
        try record { db in
            let t = try db.task(id.raw)
            if t.isInbox { throw HushError.inboxProtected }
            if let p = newParent {
                try db.requireOpen(p.raw)
                if try db.subtree(of: id.raw).contains(p.raw) { throw HushError.invalidMove }
            }
            let oldParent = t.parentID?.raw
            var old = try db.openChildren(of: oldParent)
            old.removeAll { $0 == id.raw }
            var dest = oldParent == newParent?.raw ? old : try db.openChildren(of: newParent?.raw)
            dest.removeAll { $0 == id.raw }
            dest.insert(id.raw, at: max(newParent == nil ? 1 : 0, min(index ?? dest.count, dest.count)))  // root: never above Inbox
            if oldParent != newParent?.raw { try db.setOrder(parent: oldParent, ids: old) }
            try db.setOrder(parent: newParent?.raw, ids: dest)
        }
    }

    /// Becomes the last child of its previous sibling. Throws `.cannotIndent` for a first child.
    public func indent(_ id: TaskID) throws {
        let parent: TaskID? = try db.read { try $0.task(id.raw).parentID }
        let sibs = try db.read { try $0.openChildren(of: parent?.raw) }
        guard let i = sibs.firstIndex(of: id.raw) else { throw HushError.notFound(id) }
        guard i > 0 else { throw HushError.cannotIndent }
        try move(id, newParent: TaskID(sibs[i - 1]))
    }

    /// Becomes the next sibling of its parent. Throws `.cannotOutdent` at top level.
    public func outdent(_ id: TaskID) throws {
        try record { db in
            let t = try db.task(id.raw)
            if t.isInbox { throw HushError.inboxProtected }
            guard let p = t.parentID else { throw HushError.cannotOutdent }
            let parent = try db.task(p.raw)
            var dest = try db.openChildren(of: parent.parentID?.raw)
            var old = try db.openChildren(of: p.raw)
            old.removeAll { $0 == id.raw }
            let at = (dest.firstIndex(of: p.raw) ?? dest.count - 1) + 1
            dest.insert(id.raw, at: at)
            try db.setOrder(parent: p.raw, ids: old)
            try db.setOrder(parent: parent.parentID?.raw, ids: dest)
        }
    }

    /// Swap with the previous/next open sibling; no-op at the edge. Returns whether it moved.
    @discardableResult
    public func moveUp(_ id: TaskID) throws -> Bool { try shift(id, by: -1) }
    @discardableResult
    public func moveDown(_ id: TaskID) throws -> Bool { try shift(id, by: 1) }

    private func shift(_ id: TaskID, by d: Int) throws -> Bool {
        try record { db in
            let t = try db.task(id.raw)
            if t.isInbox { throw HushError.inboxProtected }
            var sibs = try db.openChildren(of: t.parentID?.raw)
            guard let i = sibs.firstIndex(of: id.raw) else { throw HushError.notFound(id) }
            let j = i + d
            guard sibs.indices.contains(j), j > 0 || t.parentID != nil else { return false }  // never above Inbox
            sibs.swapAt(i, j)
            try db.setOrder(parent: t.parentID?.raw, ids: sibs)
            return true
        }
    }

    /// Completes the task and all its open descendants with one timestamp.
    public func complete(_ id: TaskID) throws -> CompletionReceipt {
        let ts = now()
        return try record { db in
            let t = try db.task(id.raw)
            if t.isInbox { throw HushError.inboxProtected }
            try db.requireOpen(id.raw)
            let ids = try db.subtree(of: id.raw, openOnly: true)
            try db.execute(sql: "UPDATE task SET completedAt = ? WHERE id IN (\(ids.map(String.init).joined(separator: ",")))",
                           arguments: [ts.timeIntervalSince1970])
            try db.setOrder(parent: t.parentID?.raw, ids: try db.openChildren(of: t.parentID?.raw))
            return CompletionReceipt(root: t, ids: ids.map(TaskID.init), completedAt: ts)
        }
    }

    public func undoComplete(_ r: CompletionReceipt) throws {
        try db.write { db in
            undoLog.clear()  // not on the undo stack (D21 / receipt API)
            try db.execute(sql: "UPDATE task SET completedAt = NULL WHERE id IN (\(r.ids.map { String($0.raw) }.joined(separator: ",")))")
            try db.renumberParents(of: r.ids.map(\.raw))
        }
    }

    /// Soft-deletes the task and its whole subtree.
    public func delete(_ id: TaskID) throws -> DeletionReceipt {
        let ts = now().timeIntervalSince1970
        return try record { db in
            let t = try db.task(id.raw)
            if t.isInbox { throw HushError.inboxProtected }
            var ids = try db.subtree(of: id.raw, openOnly: true)   // completed descendants stay in History
            if !ids.contains(id.raw) { ids.insert(id.raw, at: 0) }
            try db.execute(sql: "UPDATE task SET deletedAt = ? WHERE id IN (\(ids.map(String.init).joined(separator: ",")))",
                           arguments: [ts])
            try db.setOrder(parent: t.parentID?.raw, ids: try db.openChildren(of: t.parentID?.raw))
            return DeletionReceipt(root: t, ids: ids.map(TaskID.init))
        }
    }

    /// ⌫ at the start of a row: `id`'s text (or `title`, the unsaved edit) is appended to `target`, notes join with a
    /// newline, `id`'s children move under `target` (into `id`'s slot when `target` is its parent, else last), and `id`
    /// goes away. One undo step. Throws `.titleTooLong` / `.noteTooLong` rather than cutting text.
    @discardableResult
    public func merge(_ id: TaskID, into target: TaskID, title: String? = nil) throws -> TaskItem {
        let ts = now().timeIntervalSince1970
        return try record { db in
            let t = try db.task(id.raw), a = try db.task(target.raw)
            if t.isInbox || a.isInbox { throw HushError.inboxProtected }
            try db.requireOpen(id.raw); try db.requireOpen(target.raw)
            if try db.subtree(of: id.raw).contains(target.raw) { throw HushError.invalidMove }
            let joined = a.title + (title ?? t.title).components(separatedBy: .newlines).joined(separator: " ")
            if joined.count > Self.maxTitleLength { throw HushError.titleTooLong }
            let note = try Self.checkedNote([a.note, t.note].filter { !$0.isEmpty }.joined(separator: "\n"))
            try db.execute(sql: "UPDATE task SET title = ?, note = ? WHERE id = ?", arguments: [joined, note, target.raw])
            let kids = try db.openChildren(of: id.raw)
            var sibs = try db.openChildren(of: target.raw)
            if let i = sibs.firstIndex(of: id.raw) { sibs.replaceSubrange(i...i, with: kids) } else { sibs += kids }
            try db.execute(sql: "UPDATE task SET parentId = ? WHERE parentId = ? AND completedAt IS NOT NULL", arguments: [target.raw, id.raw])
            try db.execute(sql: "UPDATE task SET deletedAt = ? WHERE id = ?", arguments: [ts, id.raw])
            try db.setOrder(parent: target.raw, ids: sibs)
            try db.setOrder(parent: t.parentID?.raw, ids: try db.openChildren(of: t.parentID?.raw))
            return try db.task(target.raw)
        }
    }

    public func undoDelete(_ r: DeletionReceipt) throws {
        try db.write { db in
            undoLog.clear()  // not on the undo stack (D21 / receipt API)
            try db.execute(sql: "UPDATE task SET deletedAt = NULL WHERE id IN (\(r.ids.map { String($0.raw) }.joined(separator: ",")))")
            try db.renumberParents(of: r.ids.map(\.raw))
        }
    }

    /// Re-opens a finished task under its nearest open ancestor (else top level), at the end.
    /// Descendants that were completed with it stay in History.
    @discardableResult
    public func restore(fromHistory id: TaskID) throws -> TaskItem {
        try db.write { db in
            // not recorded (D21); leaves the undo/redo stacks alone
            let t = try db.task(id.raw)
            var p = t.parentID?.raw
            while let cur = p {
                let r = try Row.fetchOne(db, sql: "SELECT * FROM task WHERE id = ?", arguments: [cur])
                guard let row = r else { p = nil; break }
                let a = TaskItem(row)
                if a.completedAt == nil && (row["deletedAt"] as Double?) == nil { break }
                p = a.parentID?.raw
            }
            let sibs = try db.openChildren(of: p)
            try db.execute(sql: "UPDATE task SET completedAt = NULL, parentId = ?, position = ? WHERE id = ?",
                           arguments: [p, sibs.count, id.raw])
            return try db.task(id.raw)
        }
    }

    // MARK: Undo / redo (D21)

    public var canUndo: Bool { undoLog.canUndo }
    public var canRedo: Bool { undoLog.canRedo }

    /// Reverts the last create/rename/note/complete/delete/indent/outdent/move. Returns the ids
    /// it touched (empty = nothing to undo).
    @discardableResult public func undo() throws -> [TaskID] { try replay(redo: false) }
    @discardableResult public func redo() throws -> [TaskID] { try replay(redo: true) }

    private func replay(redo: Bool) throws -> [TaskID] {
        try db.write { db in
            guard let step = redo ? undoLog.popRedo() : undoLog.popUndo() else { return [] }
            for r in redo ? step.after : step.before { try r.write(db) }
            // positions come back from the snapshots, so no renumbering is needed
            undoLog.push(step, toUndo: redo, keepRedo: true)
            return step.after.map { TaskID($0.id) }
        }
    }

    /// Runs a user action and logs the row-level diff as one undo step.
    // ponytail: snapshots every row per action (O(n)); fine for thousands of tasks, switch to affected-id diffs beyond that.
    private func record<T>(_ body: (Database) throws -> T) throws -> T {
        try db.write { db in
            let before = try RowState.all(db)
            let result = try body(db)
            let after = try RowState.all(db)
            var b: [RowState] = [], a: [RowState] = []
            for (id, new) in after {
                if let old = before[id] { if old != new { b.append(old); a.append(new) } }
                else { var gone = new; gone.deletedAt = 1; b.append(gone); a.append(new) }  // created: undo = soft delete
            }
            if !a.isEmpty { undoLog.push(UndoStep(before: b, after: a), toUndo: true, keepRedo: false) }
            return result
        }
    }

    /// Open tasks whose title starts with `prefix` (case-insensitive), newest created first, with paths (D7).
    public func searchParents(prefix: String, limit: Int = 5) throws -> [ParentMatch] {
        let q = prefix.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let esc = q.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
        return try db.read { db in
            let all = try Row.fetchAll(db, sql: "SELECT * FROM task WHERE deletedAt IS NULL").map(TaskItem.init)
            let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
            let hits = try Row.fetchAll(db, sql: """
                SELECT * FROM task WHERE completedAt IS NULL AND deletedAt IS NULL AND title LIKE ? ESCAPE '\\'
                ORDER BY createdAt DESC, id DESC LIMIT ?
                """, arguments: [esc + "%", limit]).map(TaskItem.init)
            return hits.map { t in
                var path: [String] = []; var p = t.parentID
                while let id = p, let a = byID[id] { path.insert(a.title, at: 0); p = a.parentID }
                return ParentMatch(task: t, path: path)
            }
        }
    }

    // MARK: M4 reads

    /// Summary of any calendar day (04:00 boundary). `day` is a *calendar date* (any instant on it, e.g.
    /// `HistoryDay.day`), not "the logical day containing this instant": midnight of Nov 20 means the
    /// window Nov 20 04:00 ..< Nov 21 04:00. `finished` is newest first. `openCount` is the current open count.
    public func daySummary(for day: Date, calendar: Calendar = .current) throws -> DaySummary {
        try db.read { try Self.readDay($0, calendar.startOfDay(for: day), calendar) }
    }

    /// Finished-task counts for the 7 calendar days ending on `endingOn`'s date, oldest first.
    /// Pass `TaskStore.logicalDay(of: now, calendar)` for "this week" so 00:00-03:59 counts as yesterday.
    public func weekCounts(endingOn: Date, calendar: Calendar = .current) throws -> [DayCount] {
        try db.read { db in
            let last = calendar.startOfDay(for: endingOn)
            return try (0..<7).map { i in
                let d = calendar.startOfDay(for: calendar.date(byAdding: .day, value: i - 6, to: last)!)
                let (s, e) = Self.window(d, calendar)
                let n = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM task WHERE deletedAt IS NULL AND imported = 0 AND completedAt >= ? AND completedAt < ?",
                                         arguments: [s.timeIntervalSince1970, e.timeIntervalSince1970]) ?? 0
                return DayCount(day: d, count: n)
            }
        }
    }

    /// Local midnight of the day `instant` belongs to under the 04:00 boundary.
    public static func logicalDay(of instant: Date, _ calendar: Calendar = .current) -> Date { dayContaining(instant, calendar) }

    /// The next 04:00 strictly after `instant`: schedule one timer here to refresh "today" views.
    public static func nextDayBoundary(after instant: Date, calendar: Calendar = .current) -> Date {
        boundary(of: calendar.date(byAdding: .day, value: 1, to: dayContaining(instant, calendar))!, calendar)
    }

    /// Next open task after `id` in outline pre-order within `root` (nil = Home), skipping the Inbox node
    /// itself but not its children. Works even if `id` was just completed (uses its old position).
    /// `skippingSubtree`: ignore `id`'s own descendants (use when `id` is being completed).
    public func nextOpenTask(after id: TaskID, within root: TaskID? = nil, skippingSubtree: Bool = false) throws -> TaskItem? {
        try db.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM task WHERE deletedAt IS NULL ORDER BY position, id").map(TaskItem.init)
            let byParent = Dictionary(grouping: rows, by: { $0.parentID })
            var order: [TaskItem] = []
            func walk(_ p: TaskID?) { for t in byParent[p] ?? [] { order.append(t); walk(t.id) } }
            walk(root)
            let open = Set(try Self.readOutline(db, root: root).flatMap(Self.flatten).map(\.task.id))
            guard let i = order.firstIndex(where: { $0.id == id }) else { throw HushError.notFound(id) }
            let skip = skippingSubtree ? Set(try db.subtree(of: id.raw).map(TaskID.init)) : []
            return order[(i + 1)...].first { open.contains($0.id) && !$0.isInbox && !skip.contains($0.id) }
        }
    }

    /// Open tasks under `root` whose title contains `query` (case/diacritic-insensitive), outline order,
    /// each with the ancestor chain below `root` and the match ranges in `task.title`.
    public func find(_ query: String, root: TaskID? = nil) throws -> [FindMatch] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return try db.read { db in
            var out: [FindMatch] = []
            func walk(_ nodes: [OutlineNode], _ chain: [TaskItem]) {
                for n in nodes {
                    let r = Self.ranges(of: q, in: n.task.title)
                    if !r.isEmpty { out.append(FindMatch(task: n.task, ancestors: chain, ranges: r)) }
                    walk(n.children, chain + [n.task])
                }
            }
            walk(try Self.readOutline(db, root: root), [])
            return out
        }
    }

    /// History find: finished tasks whose title contains `query`, same grouping as `history`.
    public func findHistory(_ query: String, calendar: Calendar = .current) throws -> [HistoryDay] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return try db.read { try Self.readHistory($0, calendar: calendar, limit: Int.max) }.compactMap { d in
            let e = d.entries.filter { !Self.ranges(of: q, in: $0.task.title).isEmpty }
            return e.isEmpty ? nil : HistoryDay(day: d.day, entries: e)
        }
    }

    private static func ranges(of q: String, in s: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var from = s.startIndex
        while from < s.endIndex, let r = s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: from..<s.endIndex) {
            out.append(r); from = r.upperBound
        }
        return out
    }

    private static func flatten(_ n: OutlineNode) -> [OutlineNode] { [n] + n.children.flatMap(flatten) }

    private static func window(_ day: Date, _ cal: Calendar) -> (Date, Date) {
        (boundary(of: day, cal), boundary(of: cal.date(byAdding: .day, value: 1, to: day)!, cal))
    }

    private static func readDay(_ db: Database, _ day: Date, _ cal: Calendar) throws -> DaySummary {
        let (s, e) = window(day, cal)
        let all = try Row.fetchAll(db, sql: "SELECT * FROM task WHERE deletedAt IS NULL").map(TaskItem.init)
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        let done = all.filter { !$0.imported && ($0.completedAt ?? .distantPast) >= s && ($0.completedAt ?? .distantPast) < e }
            .sorted { ($0.completedAt!, $0.id.raw) > ($1.completedAt!, $1.id.raw) }
        let entries = done.map { t -> HistoryEntry in
            var path: [String] = []; var p = t.parentID
            while let id = p, let a = byID[id] { path.insert(a.title, at: 0); p = a.parentID }
            return HistoryEntry(task: t, path: path)
        }
        return DaySummary(day: day, doneCount: entries.count, finished: entries,
                          latestTitles: entries.prefix(3).map(\.task.title), openCount: try readOpenCount(db))
    }

    // MARK: Observation (callbacks delivered on the main queue)

    public func observeOutline(root: TaskID? = nil, onChange: @escaping @Sendable ([OutlineNode]) -> Void) -> Subscription {
        observe({ try Self.readOutline($0, root: root) }, onChange)
    }

    public func observeMenuBar(limit: Int = 5, onChange: @escaping @Sendable (MenuBarSnapshot) -> Void) -> Subscription {
        observe({ MenuBarSnapshot(recent: try Self.readRecent($0, limit: limit), openCount: try Self.readOpenCount($0)) }, onChange)
    }

    public func observeHistory(calendar: Calendar = .current, onChange: @escaping @Sendable ([HistoryDay]) -> Void) -> Subscription {
        observe({ try Self.readHistory($0, calendar: calendar, limit: Self.maxHistory) }, onChange)
    }

    public func observeToday(calendar: Calendar = .current, onChange: @escaping @Sendable (TodaySummary) -> Void) -> Subscription {
        let clock = now
        return observe({ try Self.readToday($0, now: clock(), calendar: calendar) }, onChange)
    }

    private func observe<T: Sendable>(_ read: @escaping @Sendable (Database) throws -> T,
                                      _ onChange: @escaping @Sendable (T) -> Void) -> Subscription {
        let c = ValueObservation.tracking(read).start(
            in: db, scheduling: .async(onQueue: .main),
            onError: { NSLog("Hush observation error: \($0)") },
            onChange: onChange)
        return Subscription { c.cancel() }
    }

    // MARK: Read implementations

    /// 04:00 on the given calendar day (via Calendar, so DST days are right).
    private static func boundary(of day: Date, _ cal: Calendar) -> Date {
        cal.date(bySettingHour: dayBoundaryHour, minute: 0, second: 0, of: cal.startOfDay(for: day))!
    }

    /// Local midnight of the day `t` belongs to under the 04:00 boundary.
    static func dayContaining(_ t: Date, _ cal: Calendar) -> Date {
        let midnight = cal.startOfDay(for: t)
        return t >= boundary(of: midnight, cal) ? midnight : cal.startOfDay(for: cal.date(byAdding: .day, value: -1, to: midnight)!)
    }

    private static func readOutline(_ db: Database, root: TaskID?) throws -> [OutlineNode] {
        let rows = try Row.fetchAll(db, sql: "SELECT * FROM task WHERE completedAt IS NULL AND deletedAt IS NULL ORDER BY position, id")
        let byParent = Dictionary(grouping: rows.map(TaskItem.init), by: { $0.parentID })
        func build(_ p: TaskID?) -> [OutlineNode] {
            (byParent[p] ?? []).map { OutlineNode(task: $0, children: build($0.id)) }
        }
        return build(root)
    }

    private static func readRecent(_ db: Database, limit: Int) throws -> [TaskItem] {
        try Row.fetchAll(db, sql: "SELECT * FROM task WHERE completedAt IS NULL AND deletedAt IS NULL AND isInbox = 0 ORDER BY createdAt DESC, id DESC LIMIT ?",
                         arguments: [limit]).map(TaskItem.init)
    }

    private static func readOpenCount(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM task WHERE completedAt IS NULL AND deletedAt IS NULL AND isInbox = 0") ?? 0
    }

    private static func readHistory(_ db: Database, calendar: Calendar, limit: Int) throws -> [HistoryDay] {
        let all = try Row.fetchAll(db, sql: "SELECT * FROM task WHERE deletedAt IS NULL").map(TaskItem.init)
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        let done = all.filter { $0.completedAt != nil && !$0.imported }
            .sorted { ($0.completedAt!, $0.id.raw) > ($1.completedAt!, $1.id.raw) }.prefix(limit)
        func path(_ t: TaskItem) -> [String] {
            var out: [String] = []; var p = t.parentID
            while let id = p, let a = byID[id] { out.insert(a.title, at: 0); p = a.parentID }
            return out
        }
        var days: [(Date, [HistoryEntry])] = []
        for t in done {
            let day = dayContaining(t.completedAt!, calendar)
            let e = HistoryEntry(task: t, path: path(t))
            if days.last?.0 == day { days[days.count - 1].1.append(e) } else { days.append((day, [e])) }
        }
        return days.map { HistoryDay(day: $0.0, entries: $0.1) }
    }

    private static func readToday(_ db: Database, now: Date, calendar: Calendar) throws -> TodaySummary {
        let d = try readDay(db, dayContaining(now, calendar), calendar)
        return TodaySummary(doneCount: d.doneCount, latestTitles: d.latestTitles, openCount: d.openCount)
    }
}

// MARK: - Internals

extension TaskItem {
    init(_ r: Row) {
        id = TaskID(r["id"])
        parentID = (r["parentId"] as Int64?).map(TaskID.init)
        position = r["position"]
        title = r["title"]
        note = r["note"]
        createdAt = Date(timeIntervalSince1970: r["createdAt"])
        completedAt = (r["completedAt"] as Double?).map { Date(timeIntervalSince1970: $0) }
        isInbox = (r["isInbox"] as Int) != 0
        collapsed = (r["collapsed"] as Int) != 0
        imported = (r["imported"] as Int) != 0
    }
}

private extension Database {
    func task(_ id: Int64) throws -> TaskItem {
        guard let r = try Row.fetchOne(self, sql: "SELECT * FROM task WHERE id = ? AND deletedAt IS NULL", arguments: [id])
        else { throw HushError.notFound(TaskID(id)) }
        return TaskItem(r)
    }

    func requireOpen(_ id: Int64) throws {
        let ok = try Bool.fetchOne(self, sql: "SELECT 1 FROM task WHERE id = ? AND completedAt IS NULL AND deletedAt IS NULL", arguments: [id]) ?? false
        if !ok { throw HushError.notFound(TaskID(id)) }
    }

    func openChildren(of parent: Int64?) throws -> [Int64] {
        try Int64.fetchAll(self, sql: "SELECT id FROM task WHERE parentId IS ? AND completedAt IS NULL AND deletedAt IS NULL ORDER BY position, id",
                           arguments: [parent])
    }

    func setOrder(parent: Int64?, ids: [Int64]) throws {
        for (i, id) in ids.enumerated() {
            try execute(sql: "UPDATE task SET parentId = ?, position = ? WHERE id = ?", arguments: [parent, i, id])
        }
    }

    /// id + all descendants (optionally only open / not-deleted ones).
    func subtree(of id: Int64, openOnly: Bool = false, notDeleted: Bool = false) throws -> [Int64] {
        var filter = ""
        if openOnly { filter = " WHERE completedAt IS NULL AND deletedAt IS NULL" }
        else if notDeleted { filter = " WHERE deletedAt IS NULL" }
        return try Int64.fetchAll(self, sql: """
            WITH RECURSIVE sub(id) AS (SELECT ? UNION SELECT t.id FROM task t JOIN sub ON t.parentId = sub.id)
            SELECT task.id FROM task JOIN sub ON task.id = sub.id\(filter) ORDER BY task.id
            """, arguments: [id])
    }

    func renumberParents(of ids: [Int64]) throws {
        let list = ids.map(String.init).joined(separator: ",")
        let parents = try Row.fetchAll(self, sql: "SELECT DISTINCT parentId FROM task WHERE id IN (\(list))")
        for p in parents { let pid: Int64? = p["parentId"]; try setOrder(parent: pid, ids: try openChildren(of: pid)) }
    }
}

// MARK: - Undo log (value-type snapshots)

private struct RowState: Equatable {
    var id: Int64, parentId: Int64?, position: Int, title: String, note: String
    var completedAt: Double?, deletedAt: Double?

    static func all(_ db: Database) throws -> [Int64: RowState] {
        let rows = try Row.fetchAll(db, sql: "SELECT id, parentId, position, title, note, completedAt, deletedAt FROM task")
        return Dictionary(uniqueKeysWithValues: rows.map { r in
            (r["id"] as Int64, RowState(id: r["id"], parentId: r["parentId"], position: r["position"], title: r["title"],
                                         note: r["note"], completedAt: r["completedAt"], deletedAt: r["deletedAt"]))
        })
    }

    func write(_ db: Database) throws {
        try db.execute(sql: "UPDATE task SET parentId = ?, position = ?, title = ?, note = ?, completedAt = ?, deletedAt = ? WHERE id = ?",
                       arguments: [parentId, position, title, note, completedAt, deletedAt, id])
    }
}

private struct UndoStep { var before: [RowState]; var after: [RowState] }

/// App-wide, in-memory, 100 steps. Mutated inside the db write queue; lock guards the `canUndo` reads.
private final class UndoLog: @unchecked Sendable {
    private let lock = NSLock()
    private var undo: [UndoStep] = [], redo: [UndoStep] = []
    var canUndo: Bool { lock.withLock { !undo.isEmpty } }
    var canRedo: Bool { lock.withLock { !redo.isEmpty } }
    func clear() { lock.withLock { undo = []; redo = [] } }
    func popUndo() -> UndoStep? { lock.withLock { undo.popLast() } }
    func popRedo() -> UndoStep? { lock.withLock { redo.popLast() } }
    /// toUndo: step goes on the undo stack (a new action, or a redo); else on the redo stack.
    func push(_ s: UndoStep, toUndo: Bool, keepRedo: Bool) {
        lock.withLock {
            if toUndo { undo.append(s); if undo.count > 100 { undo.removeFirst() }; if !keepRedo { redo = [] } }
            else { redo.append(s) }
        }
    }
}
