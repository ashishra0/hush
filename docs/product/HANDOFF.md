# Handoff: product direction + build tasks

Last updated 2026-11-30. Start a new session by reading this file first, then the two specs it links.

## Context

**Hush** is a native macOS outliner and todo app (Swift 6, SwiftUI + AppKit, SQLite via GRDB, menu bar app). The goal is to be **the best Mac alternative to WorkFlowy**: native, private and local, keyboard first, calm, and kind about finishing.

**Specs (source of truth):**
- `docs/product/behavioural-design.md`: the **Settle** direction (Today set, completion ring, settle, stillness, closure, reflection). Approved.
- `docs/product/interaction-system.md`: positioning against WorkFlowy, motion tokens, interactions for the whole app, keyboard map, roadmap.
- `docs/DESIGN.md`: existing design system (Geist tokens; `Sources/Hush/Theme.swift` is the source of truth).

**Paper file** "Hush · macOS todo":
- Page **11 · Behavioural design**:
  - A–C: the three directions
  - D: Settle
  - E–G: 12 lifecycle states
  - H: motion and accessibility spec
  - I: quick capture refined
  - J: capture interaction design
- Page **12 · Interaction system**:
  - K: positioning
  - O: motion tokens
  - L: outline interactions (15)
  - M: text, structure and switching (6)
  - N: every other surface (9)
- Paper tokens were synced to `Theme.swift` on 2026-11-27 (Geist, #0070F3, neutral selection, plus hover and reflection).

**Decisions made**
- Direction: **Settle** (approved).
- Completion sound: **kept, opt-in, off by default.** The README's "No sounds" promise needs a qualifier when it ships.
- The Today set has a soft limit: a hint appears from the 4th task, with no hard cap.
- Stillness is on by default, with a kill criterion (behavioural-design §9).
- Inside Today, finished tasks stay visible until 04:00. Elsewhere the existing Strike & Fold stays as is. The README's "Done means gone" needs a qualifier.
- Accent blue (#0070F3) is used only for completion (fill, ring, newest tally mark) and the caret and focus ring. The Today chip is neutral.
- No streaks, points, badges, guilt copy, notifications or AI. All metrics stay local; Hush has no analytics.

**Working tree caveat:** uncommitted page-note work ("expand a task into a page") is in `OutlineModel.swift`, `OutlineView.swift`, `OutlineWindow.swift`, `AppDelegate.swift`, `Theme.swift`, `TaskStore.swift`, `TaskStoreTests.swift` and `CORE-API.md`. Commit or stash it before editing those files. Phase 1 capture work only touches `CapturePanel.swift` and `Theme.swift`.

**Code facts used by the specs**
- `CapturePanel.swift`:
  - The draft survives 60 s after Esc (`draftTTL`).
  - ⌥↵ saves and keeps the panel open, with no pill.
  - The "Saved to" pill scales .96 → 1 in 180 ms, holds 0.9 s, then fades out in 150 ms.
  - A failed save only calls `NSLog`.
  - The panel appears and resizes with no animation.
- `TaskStore`: `create`, `move`, `extract(_:into:note:)`, `complete` / `undoComplete`, `daySummary`, `weekCounts`, `nextOpenTask`, `find`. The day boundary is 04:00 (`logicalDay`).
- The page-note feature zooms into a task with ⌘]. ⌘O opens the outline, so don't reuse it.
- Test hook: launch with `HUSH_OPEN=outline,capture,closure,reflection,…`.

## Tasks

Status legend: `[ ]` todo, `[~]` in progress, `[x]` done. Each phase ships on its own.

### Phase 1 · Feel (no schema change)
- [x] Add `Theme.Motion`: durations instant 0 / quick 80 / base 120 / move 180 / settle 280 / scene 320; curves enter, exit, move, linear; springs glide (.3, 1) and snap (.25, .6); a Reduce Motion mapping.
- [x] **Capture panel** (board I + J cards 01–06, 08, 10, 12):
  - [x] 2 × 26 accent caret; soft blink that pauses while typing.
  - [x] Footer: one keycap style (18 h, Geist Mono 11); input row 72 h, footer 44 h.
  - [x] Save hint at 45% until the first non-space character; hints are clickable.
  - [x] Destination chip (hover state, menu of recent parents) and live `/` preview; `/query` shown ink-faint; Esc peels one layer at a time.
  - [x] Open: fade with y −4 and scale .98 over 140 ms; input live on frame 0.
  - [x] Save lifts the panel away; cancel only fades it (100 ms).
  - [x] Details expand downward with a spring; top edge stays fixed.
  - [x] Long titles wrap to 3 lines; counter appears at ≤ 50 characters left.
  - [x] "Draft restored · ⌘⌫ clear" note.
  - [x] Save failure: "Couldn't save. Your text is still here." with ↵ Try again.
  - [x] Pill: "Saved to ‹parent›" (adds "· Today" once phase 3 lands).
- [x] **Completion ring** on every completion: r 8 → 28, opacity .45 → 0, 240 ms; damped after 3 completions within 2 s; omitted under Reduce Motion. Click haptic (`.levelChange`) on pointer completion.
- [x] **Earned empty states:** "All clear." only if something was finished today; otherwise "Nothing here yet." with keycaps. First run gets 3 dashed guide tasks that are never counted.
- [x] **Outline motion** (board L): zoom shared-element title, indent and reorder glide, collapse glide with chevron rotation, delete fade-then-collapse with undo pulse (600 ms), Find narrowing, unified toast (one slot, replace motion, 4 s, pauses on hover).
- [x] Held-key rule: animations go instant after the 2nd key repeat.

### Phase 2 · Switch (no schema change)
- [x] Import OPML (titles, `_note`, `_complete` → History) with a preview sheet and one undo; drop a file on the window or use Settings › Import.
- [x] Paste indented text, Markdown lists or WorkFlowy copies as structure; ⌘C copies as indented text plus OPML.
- [x] Export (⌘⇧E): Markdown, OPML or text; scope = current zoom or selection.
- [x] ⌫ at the start of a row merges it into the row above (children re-parent).
- [x] ⌥⌘↑↓ crosses parent boundaries.
- [x] Collapse or expand all at a level (⌥⌘. or ⌥-click a chevron).
- [ ] Multi-select (⇧↑↓, ⇧-click; one parent level); all commands apply; "N selected" pill.
- [ ] ⌘K jump to anything (fuzzy title and path; recents when empty; ↵ reveal, ⌘↵ zoom).
- [ ] ⌘⇧M Move to… (↵ top, ⌥↵ bottom; toast with ⌘↵ Go there).
- [ ] Validate with 5–8 WorkFlowy users importing their real outlines.

### Phase 3 · Settle (new migration: `task.todayOn TEXT` day key)
- [ ] Store: `setToday`, `today()` observation, tests, `CORE-API.md`.
- [ ] ⌘T in the outline, capture (chip) and popover; Today section at the top of Home; soft-limit hint.
- [ ] Settle completion inside Today (row settles under Today, ink-faint, until 04:00); "2 of 3" tally.
- [ ] Stillness ("That's today.") once a day; any key wakes it.
- [ ] Closure card: unfinished chosen tasks get Tomorrow or Let go (T / L keys); marks draw in.
- [ ] Welcome back after 3+ days away.
- [ ] Opt-in completion sound (Settings).
- [ ] Update README qualifiers ("Done means gone", "No sounds").

### Phase 4 · Rich
- [ ] Show done (⌘⇧D) per zoom level.
- [ ] #tags and @people (autocomplete, click to filter, rename from ⌘K); dates ("fri", "in 2w"; offered in Today's morning pick; never red).
- [ ] ⌘B / ⌘I / ⌘U formatting and links (stored as Markdown; hairline underline).
- [ ] Find operators: `#tag`, `is:today`, `is:done`.
- [ ] Hold ⌘ for 600 ms to show contextual hints; searchable ⌘/ sheet.
- [ ] Popover shows Today; menu bar dot fills while Today has open tasks.
- [ ] Reflection: ←→ slide, ↑ week view, dot hover titles, rest days (schema `v3`: `day(dayKey, rest, note)`), weekly prompt, project milestone.
- [ ] History restore runs in reverse with a toast; Focus shared-element entry; Settings shortcut-conflict detection.

### Phase 5 · Later
- [ ] Mirrors (⌥⌘V, halo circle) and backlinks, only if users ask.
- [ ] P2 rule-based suggestions (realistic Today size, recurring friction, upward-only improvement), after 4+ weeks of beta data.

## Next step
Phase 1 is code-complete on branch `phase-1-feel` (2026-12-01). It still needs a hands-on pass, because motion can't be checked from screenshots: zoom, indent/outdent, impossible-indent nudge, reorder, collapse, delete/undo pulse, Find narrowing, toast replace, held ⇥/⌥⌘↑↓, plus the capture panel and the completion ring.

Deferred, with their limits:
- Capture: suggestion-row stagger, `/query` width collapse, hint crossfade; recent parents last only until Hush quits.
- Outline: 15 ms collapse stagger and 20 ms zoom-children stagger; keyboard reorder doesn't lift; delete is a simultaneous fade and collapse, not fade-then-collapse.
- Popover completion has no ring until the Phase 4 popover rework.
- First-run guide rows teach ↵, ⌘↵ and capture; swap one for ⌘T in Phase 3.

Released as **v0.2.0** (2026-12-01; see CHANGELOG.md, including Future releases). Phase 2 progress: OPML import done (test hook `HUSH_IMPORT=<file.opml>`). Imported done items are flagged (`imported`, migration `v2-imported`) and skipped by day counts, week counts and History; use their real completion dates if a file ever carries them. Paste (⌘V: indented text, Markdown, `[x]`, OPML), copy (⌘C: text + OPML) and export (⌘⇧E: Markdown/OPML/text, zoom or selected task) done; export covers open tasks only until Show done (Phase 4). ⌫ merge (`TaskStore.merge`), ⌥⌘↑↓ across parents (stays inside the zoom) and ⌥⌘. / ⌥-click level collapse (siblings of the row) done. Next: multi-select, ⌘K, ⌘⇧M.
