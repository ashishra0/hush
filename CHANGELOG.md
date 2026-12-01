# Changelog

Hush follows [Semantic Versioning](https://semver.org). Dates are when the version was tagged.

## 0.2.0 · 2026-12-01

### Added
- **Bring your outline from WorkFlowy.** Import OPML by dropping the file on the outline or from Settings › Import. A preview shows what arrives and where; one ⌘Z undoes it. Items already done there are kept but never counted toward any day or listed in History.
- **Paste and copy structure.** ⌘V turns indented text, Markdown lists (`[ ]` / `[x]`) or OPML into rows right after the selected one. ⌘C copies a branch as indented text plus OPML.
- **Export** (⇧⌘E) the current zoom or the selected task as Markdown, OPML or plain text.
- **Merge.** ⌫ at the start of a row joins it to the row above; its children follow.
- **Move across parents.** ⌥⌘↑↓ at the edge of a parent crosses into the neighbouring parent, as in WorkFlowy.
- **Collapse a whole level** with ⌥⌘. or ⌥-click on a chevron.
- **Expand a task into a page** (⌘]): a note editor above its steps; ⌥↵ turns a line into a step.
- **Completion ring** on every completion (outline and Focus), quieter after a burst, and a click haptic on pointer completion.
- **Earned empty states.** "All clear." only after you've finished something today; otherwise "Nothing here yet." First run shows three guide rows that are never stored or counted.

### Changed
- **One motion system** (`Theme.Motion`). Indent, outdent, reorder, collapse, delete and undo glide; zoom morphs the row title into the page title; impossible moves nudge; undo highlights the restored row; Find narrows smoothly; one toast slot. Held keys go instant after the second repeat. Reduce Motion is respected throughout.
- **Quick Capture refined.** Slim accent caret; titles wrap to three lines with a character counter; a destination chip with a live `/` preview and recent parents; Esc removes a `/query` before closing; the panel drops in, lifts away on save and fades on cancel; "Draft restored · ⌘⌫ clear"; a failed save keeps your text with ↵ Try again.

### Database
- Migration `v2-imported` adds `task.imported`. It runs automatically on first launch; existing tasks are unchanged.

## 0.1.0

First open-source release: menu bar capture, keyboard outline, History, Focus, Daily Closure, Reflection.

## Future releases

Planned, in order. The detailed specs live in [docs/product](docs/product/HANDOFF.md).

**Switch (rest of phase 2)**
- Multi-select (⇧↑↓, ⇧-click) with every command applying to the selection and an "N selected" pill.
- ⌘K jump to anything: fuzzy title and path, recents when empty, ↵ reveal, ⌘↵ zoom.
- ⇧⌘M Move to…: destination palette, ↵ top / ⌥↵ bottom, toast with ⌘↵ Go there.
- Beta round with 5–8 WorkFlowy users importing their real outlines.

**Settle (phase 3)**
- A Today set: ⌘T in the outline, capture and popover; a Today section on Home with a soft hint from the 4th task.
- Finished Today tasks settle in place until 04:00 instead of folding away, with a "2 of 3" tally.
- Stillness ("That's today.") once a day when the last chosen task settles; any key wakes it.
- Closure card offers Tomorrow or Let go for unfinished Today tasks; Welcome back after 3+ days away.
- Opt-in completion sound (off by default), with the README's "Done means gone" and "No sounds" qualified.

**Rich (phase 4)**
- Show done (⇧⌘D) per zoom level; export of done tasks.
- #tags and @people, dates ("fri", "in 2w"), ⌘B / ⌘I / ⌘U and links, Find operators (`#tag`, `is:today`, `is:done`).
- Hold ⌘ for contextual hints; searchable ⌘/ sheet.
- Popover shows Today; menu bar dot while Today has open tasks; completion ring in the popover.
- Reflection: ←→, week view, rest days, weekly prompt; History restore animation; shortcut-conflict detection.

**Later (phase 5, only if users ask)**
- Mirrors and backlinks; rule-based suggestions after 4+ weeks of beta data.

**Polish carried over from 0.2.0**
- Capture: suggestion-row stagger, `/query` width collapse, hint crossfade; recent parents remembered across launches.
- Outline: collapse and zoom stagger; keyboard reorder lift; delete fades before it collapses.
- Use real completion dates when an imported file carries them.
