# Interaction system: the best Mac alternative to WorkFlowy

Status: **design proposal, not implemented.** Companion to [behavioural-design.md](behavioural-design.md) (Settle).
Design file: Paper › *Hush · macOS todo* › page **12 · Interaction system** (boards K, O, L, M, N). Capture: page 11, boards I–J.

## 1. Positioning (board K)

**The outliner that also gets things done.** It's for people who live in an outline but want it native, private, and kind about finishing.

| Match (needed to switch) | Status | Beat (only a native Mac app) | Status |
|---|---|---|---|
| Infinite nesting, zoom, breadcrumb | have | Capture from any app in two keystrokes | have |
| Keyboard + undo for everything | have | Menu bar, instant launch, system text, VoiceOver | have |
| Find that filters the outline | have | One SQLite file, no account, no network | have |
| Import from WorkFlowy (OPML, pasted outline) | **P0** | Any task opens as a page with a note | in progress |
| Multi-select + bulk commands | **P0** | Focus mode | have |
| Jump to anything ⌘K · Move to… ⌘⇧M | **P0** | Settle: Today, completion, stillness | **P0** |
| Collapse/expand all · show done | **P0** | Closure + Reflection without streaks | have · extend |
| Export OPML / Markdown / text | **P0** | One motion system across every surface | **P0** |
| Formatting, links, #tags @people, dates | P1 | | |
| Mirrors, backlinks | P2 | | |

**Not now, on purpose:** boards, tables, calendar sync, sharing and collaboration, iPhone and sync (iCloud only if users ask), AI. Each one needs accounts, servers or a new surface. Hush wins by being the best single-person outliner on the Mac, not the widest.

WorkFlowy's own feature set (tags, dates, backlinks, mirrors, templates, boards, tables) comes from its [release notes](https://workflowy.com/whats-new/) and [product blog](https://blog.workflowy.com/category/product-update/). "Collapse all" being a user request comes from [G2 reviews](https://www.g2.com/products/workflowy-workflowy/reviews). Specific pain points for switchers (performance on large outlines, privacy) are **hypotheses** to test in beta interviews, not established facts.

## 2. Motion tokens (board O) → `Theme.Motion`

| Token | ms | Use |
|---|---|---|
| instant | 0 | selection, caret, typing, focus. A keystroke's direct result is never animated |
| quick | 80 | hover, chip/label crossfade |
| base | 120 | fills, fades, hints, toasts/menus entering |
| move | 180 | rows moving: reorder, indent, expand/collapse, panel resize |
| settle | 280 | completion only (Strike & Fold, Settle, ring) |
| scene | 320 | changing place: zoom, Focus, Reflection, page open |

Curves: **enter** cubic(.16,1,.3,1) · **exit** cubic(.7,0,.84,0) · **move** cubic(.65,0,.35,1) · **linear** (colour-only). Springs: **glide** (response .3, damping 1) for all layout, interruptible; **snap** (response .25, damping .6) reserved for the completion circle and the Today dot. Nothing else bounces.

**Laws**
1. **Input first.** State changes on keydown. Animation shows what already happened, and a second key retargets it rather than queueing behind it.
2. **Object permanence.** A row never teleports. Reorder, indent, zoom, filing and settle all show the path.
3. **Held keys go fast.** Key repeat drops to instant after the second repeat.
4. **Reduce Motion.** Movement becomes a 120 ms crossfade in place; colour and fill stay; springs become linear.

## 3. Outline (board L)

| # | Interaction | Keys | Spec | Status |
|---|---|---|---|---|
| 01 | Select & scroll | ↑↓ ⌘↑↓ | bg instant; scroll glide with 4-row margin | have |
| 02 | New / split / **merge** | ↵ ⌫ | row height 0 → 32 glide, caret live; ⌫ at start merges into the row above (children re-parent) | merge new |
| 03 | Indent / outdent | ⇥ ⇧⇥ | x ±24 glide; guide draws (base); impossible → 3 px nudge, 120 ms | have |
| 04 | Collapse / **all at level** | ⌘. ⌥⌘. ⌥-click | children height glide; chevron 90° base; count fades in; 15 ms stagger | all new |
| 05 | Zoom | ⌘] ⌘[ · click bullet · ⌘⌥←→ history | shared element: row title 14 → page title 36 (scene); siblings drift and fade; children 20 ms stagger | motion new |
| 06 | Reorder | ⌥⌘↑↓ | moving row lifts; both glide; **crosses parent boundaries** like WorkFlowy | boundary new |
| 07 | Drag & drop | pointer | lift scale 1.02, shadow, −1°; drop line start-dot shows depth; spring-load collapsed parents at 600 ms; Esc glides home | refined |
| 08 | **Multi-select** | ⇧↑↓ ⇧-click | one band within a single parent level; "N selected" pill; all commands apply; completes cascade 40 ms | new |
| 09 | Delete & undo | ⌘⌫ ⌘Z | fade then height glide; toast 4 s; undo reopens in place with 600 ms pulse | refined |
| 10 | Find | ⌘F | non-matches fade and collapse (base); count; `#tag` `is:today` `is:done` | refined |
| 11 | **Jump to anything** | ⌘K | palette, fuzzy title + path, recents when empty; ↵ reveal, ⌘↵ zoom | new |
| 12 | **Move to…** | ⌘⇧M | destination palette; ↵ top / ⌥↵ bottom; row exits; toast with ⌘↵ Go there | new |
| 13 | **Show done** | ⌘⇧D | done rows open in place, struck, faint, with day; per zoom level | new |
| 14 | **Copy/paste structure** | ⌘C ⌘V | indented text / Markdown lists / WorkFlowy → outline; rows drop in 20 ms stagger; one undo | new |
| 15 | Open as page | ⌘] ↗ | zoom scene + note editor fades in above steps | in progress |

## 4. Text, structure, switching (board M)

| # | Feature | Spec | Priority |
|---|---|---|---|
| 01 | Formatting & links | ⌘B ⌘I ⌘U; paste URL over selection links it; bare URLs auto-link; hairline underline (no blue); stored as Markdown | P1 |
| 02 | #tags @people | ink-mute text, no pills or colours; autocomplete by use; click → Find; rename from ⌘K | P1 |
| 03 | Dates | "fri", "in 2w", "4 dec" → dashed suggestion, ⇥ accepts; mono weekday on the right; offered in Today's morning pick; **no red, no overdue, no notifications** | P1 |
| 04 | **Import from WorkFlowy** | drop OPML or Settings › Import; preview (items, depth, notes, done → History); top-level rows drop in, 30 ms stagger; one undo | **P0** |
| 05 | Export | ⌘⇧E · Markdown / OPML / text; scope = zoom or selection; toast + Show in Finder | **P0** |
| 06 | Mirrors | ⌥⌘V; mirror circle gets a hairline halo; complete either → both rings | P2 |

## 5. Every other surface (board N)

| # | Surface | Key interactions |
|---|---|---|
| 01 | Menu bar popover | shows Today when set; ↑↓, ⌘↵ completes with ring; stays open; icon dot filled while Today has open tasks |
| 02 | History ⌘Y | sticky day headers; ⌘R restore = completion in reverse; toast "Restored to … · Go there" |
| 03 | Closure card ⌘D | marks grow 40 ms apart in completion order; ←→ + T / L for Tomorrow / Let go |
| 04 | Reflection | ←→ days slide ∓24 + crossfade; ↑ week view (headline shrinks into its strip column); dot hover = task title |
| 05 | Focus ⌘⇧F | shared element: row title 14 → 44 centred (scene); others 10% ghosts; Esc shrinks back |
| 06 | Settings ⌘, | live keycaps while recording; known system conflicts named in plain words; sound toggle plays the tick; appearance crossfade 200 ms |
| 07 | Shortcuts | hold ⌘ 600 ms → 3 contextual keycap hints on the selected row; ⌘/ sheet searchable |
| 08 | Toast | one slot, bottom-centre; replace = old lifts, new rises; 4 s, hover pauses; every action has a key |
| 09 | Launch & return | < 300 ms to menu bar; ⌘O restores zoom, selection, scroll; 10k-row outline opens < 150 ms |

## 6. New keyboard map (additions)

`⌘K` jump · `⌘⇧M` move to · `⌘T` today · `⌘⇧D` show done · `⌥⌘.` collapse/expand all at level · `⌘⌥← / →` zoom history · `⇧↑↓` extend selection · `⌘⇧E` export · `⌘B ⌘I ⌘U` format · `⌥⌘V` paste as mirror (P2) · hold `⌘` hints.
No conflicts with existing bindings (⌘D today card, ⌘Y history, ⌘F find, ⌘⇧F focus, ⌘O outline, ⌘/ sheet). `⌘T` overrides the standard "Show Fonts", which Hush doesn't use.

## 7. Roadmap

| Phase | Theme | Scope | Data model |
|---|---|---|---|
| 1 | **Feel** | `Theme.Motion`; apply to zoom, indent, reorder, collapse, delete/undo, toast, find; capture refinements (boards I–J); completion ring | none |
| 2 | **Switch** | OPML + pasted-outline import, export, copy structure, ⌫ merge, reorder across boundaries, collapse all, multi-select, ⌘K, ⌘⇧M | none (uses `move`, `create`, `extract`) |
| 3 | **Settle** | Today, Settle, stillness, closure unfinished section (behavioural-design §10 steps 3–6) | `todayOn` |
| 4 | **Rich** | show done, tags, dates, formatting & links, hold-⌘ hints, popover Today, Reflection week | tags/dates parsed from title, maybe an index table |
| 5 | Later | mirrors, backlinks | mirror table |

Phases 1–2 need no schema change and deliver the "feels better than WorkFlowy" and "can switch in a minute" promises first. Validate with 5–8 WorkFlowy users importing their real outline at the end of phase 2.
