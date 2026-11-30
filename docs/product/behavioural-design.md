# Behavioural design: "Settle"

Status: **direction approved (Settle), 2026-11-27.** Not yet implemented. See §11 for decisions.
Design file: Paper › *Hush · macOS todo* › page **11 · Behavioural design** (boards A–H).

> Hush should make getting things done feel good without making productivity feel like an obligation.
> The reward is the progress itself, not a decorative layer on top of it.

---

## 0. TL;DR

Hush already gets most of this right: two-keystroke capture, Strike & Fold, the Closure card, the full-screen Reflection, and a week strip that calls quiet days "just quiet". The gaps are narrow and specific:

1. **There's no intent.** Nothing says "this matters today", so there's no goal for the gradient to pull toward, no meaningful "done for the day", and no graceful way to leave things unfinished.
2. **Finished work disappears too fast.** "Done means gone" makes the list feel light, but within a second the evidence of effort has gone to History. The only accumulation in view (Quiet Momentum) is off by default.
3. **Some moments are miscalibrated.** First launch shows "All clear." (praise for nothing), and capture has no confirmation that the task landed. There's also nothing for coming back after a break.

**Recommendation: *Settle*.** It combines Stillness (direction A) with the Ripple (direction C) micro-interaction and adds no new visual language:

- A small, optional **Today** set (⌘T, soft limit 3) sits at the top of Home.
- Completing a Today task sends **one ring** from its circle, then the row **settles** into a struck, faint line under Today. It doesn't fold away, so the day's evidence stays visible until 04:00.
- When the last chosen task settles, the window goes **still**: chrome fades, "That's today." It happens once a day, and any key brings everything back.
- Unfinished chosen tasks expire quietly at 04:00. The Closure card offers *Tomorrow* or *Let go*, and nothing is ever overdue.
- Reflection gets a **week** view (rest days, project milestones, an optional prompt). Everything is local, with no streaks, points or notifications.

---

## 1. Product and UX audit

### What exists (and should be preserved)

| Area | Today | Verdict |
|---|---|---|
| Capture | ⌘⇧Space panel, ↵ saves to Inbox, `/name` files under a parent, the user's app keeps focus | **Excellent.** Leave the flow untouched. |
| Outline | Keyboard-first, unlimited nesting, zoom, undo everything | **Excellent.** No changes to everyday task management. |
| Completion | *Strike & Fold*: accent fill + spring, strike, fold away, undo toast | **Good.** Strong base; it gains a ring and, inside Today, settles instead of folding. |
| Closure card (⌘D) | Count-based copy ("Steady progress."), 3 latest titles, ↵ Reflect | **Good.** Copy is warm and non-judgemental. It needs an "unfinished" section. |
| Reflection | Dark full-screen, day browse ←→, week dot strip, "Rest days are just quiet." | **Very good.** This is already the signature. Extend it to the week. |
| History (⌘Y) | Grouped by day, "A quiet day", restorable | Good. Keep. |
| Quiet Momentum | Toolbar marks + "N today", **default off** | Right instinct, wrong anchor: it counts everything, not what you chose. |
| Philosophy | README: "No streaks, points, badges, sounds or notifications." DESIGN: "NEVER: percentages, streaks, goals, comparisons…" | Keep almost all of it. This proposal bends two rules (see §11). |

### Friction and emotionally unrewarding moments

| # | Moment | Problem | Evidence |
|---|---|---|---|
| F1 | First launch | Empty outline says **"All clear. Nothing … is waiting on you. Enjoy it"**, praise before anything happened. There's no onboarding at all. | `OutlineView.swift:587`, no first-run code path |
| F2 | After capture | The panel just vanishes. Users re-open the outline to check it saved, which is exactly the trip capture exists to avoid. | `CapturePanel.swift` |
| F3 | Morning | 40 open tasks with equal weight. There's no way to say "these three, today", so starting means re-triaging the whole outline. | No date/priority field in `task` schema |
| F4 | Each completion | The row folds away in 280 ms. Nice, but the effort leaves no trace in view, and the only in-view tally is off by default. | DESIGN.md › Quiet Momentum |
| F5 | End of day | The Closure card celebrates what's done but says nothing about what's not, so unfinished work lingers as a vague weight. | `ClosureCard.swift` |
| F6 | Returning after days away | Nothing. The same undifferentiated list is now older, and this is where abandonment happens. | — |
| F7 | Finishing a big project | Completing "Launch v1.2" (14 steps over 9 days) looks identical to completing "Buy milk". | `complete()` returns a receipt; nothing reads it |
| F8 | Week | Reflection can browse days, but nothing frames the week, rest, or a project landing. | `ReflectionWindow.swift` |

---

## 2. Emotional journey map

The loop is **Capture → Clarity → Action → Completion → Satisfaction → Reflection**. Each stage gets a feeling score: + high, · neutral, − low.

| Stage | Moment | Now | With Settle | Change |
|---|---|---|---|---|
| Capture | ⌘⇧Space, type, ↵ | + relief | + relief, **plus confirmation** | menu bar dot pulses once (F2) |
| Clarity | Opening Hush in the morning | − "where do I start?" | + "these three" | Today set, ⌘T (F3) |
| Action | Working through the list | · | · | unchanged on purpose |
| Completion | ⌘↵ | + crisp | + crisp, **lasting** | ring + settle within Today (F4) |
| Satisfaction | Last chosen task done | · nothing marks it | **++ stillness** | signature moment (§5) |
| Reflection | Evening ⌘D | + for done; unfinished ignored | + done; **unfinished released** | Tomorrow / Let go (F5) |
| Reflection | Weekly | · | + | week view, rest days, milestones (F8) |
| Return | After 3+ days | − nothing, or worse, an old list | + one-keystroke restart | Welcome back (F6) |

The main abandonment risks are F3 (the overwhelming morning) and F6 (coming back after a break). Both are clarity problems, not motivation problems. Better rewards won't fix them; lower re-entry cost will.

---

## 3. Research: what holds up, and what we will and won't use

Claims were checked against primary sources. Where a popular claim doesn't hold up, it's noted.

| Principle | Primary source | What it actually shows | How Hush uses it |
|---|---|---|---|
| **Goal-gradient** | Kivetz, Urminsky & Zheng (2006), *J. Marketing Research* 43(1):39–58 | Effort accelerates as people near a goal (coffee-card field study). | A **small, user-chosen** Today set makes "near the goal" real: 2 of 3 pulls you to 3 of 3. There's no goal on the whole outline, which would never feel near. |
| **Endowed / illusory progress** | Same paper; Nunes & Drèze (2006), *J. Consumer Research* 32(4) | Pre-filled progress (e.g. 2 free stamps) speeds completion. | **Rejected.** It's artificial progress, which the brief rules out. Guide tasks on first run are real actions and are never counted. |
| **Broken streaks demotivate** | Silverman & Barasch (2023), *J. Consumer Research* 49(6):1095–1117 | Highlighting intact streaks raises later engagement, while highlighting *broken* ones lowers it, more so when people blame themselves. The effect comes from how the log *represents* behaviour. | **No daily streaks.** The week strip shows what happened, never a chain to break. Rest days are labelled as chosen, which removes self-blame. |
| **Zeigarnik effect** (unfinished tasks are better remembered) | Ghibellini & Meier (2025), meta-analysis, *Humanities & Social Sciences Communications* 12:962 | **No general memory advantage** for unfinished tasks; the Zeigarnik effect "lacks universal validity". There *is* a reliable **Ovsiankina** effect: a tendency to *resume* interrupted tasks. | We don't use "open loops nag you" as a hook. We rely on resumption: Welcome back offers the last things you chose. |
| **Plans quiet unfinished goals** | Masicampo & Baumeister (2011), *JPSP* 101(4):667–683 | Making a specific plan for an unfinished goal removes its intrusive pull on attention. | "Tomorrow" / "Let go" at day's end is a tiny plan, and it lets the user close the day. |
| **Rewards and intrinsic motivation** | Deci, Koestner & Ryan (1999), *Psych. Bulletin* 125(6) meta-analysis | Expected, tangible, contingent rewards undermine intrinsic motivation; informational positive feedback doesn't. | No points or badges. Feedback is **informational** ("3 things you chose, done", "14 steps over 9 days"), never transactional. |
| **Self-determination theory** | Ryan & Deci (2000), *American Psychologist* 55(1) | Autonomy, competence and relatedness sustain motivation. | **Autonomy:** you choose Today, sound is opt-in, and everything is optional. **Competence:** the visible settled list. Relatedness is skipped on purpose: no social layer. |
| **Habit formation** | Lally et al. (2010), *Eur. J. Social Psychology* 40(6) | Automaticity took 18–254 days (median ~66). **Missing one day didn't materially affect** habit formation. | Supports flexible weekly rhythm over daily streaks. The cue (morning open, evening ⌘D) matters more than perfection. |
| **Progress principle** | Amabile & Kramer (2011), *The Progress Principle* (diary study, 12,000 entries) | Small wins on meaningful work are the strongest driver of a good workday. | The settled list is the small-wins log, written in the user's own words. |
| **Peak-end** | Fredrickson & Kahneman (1993), *JPSP* 65(1) | Memory of an episode is dominated by its peak and its end. | Invest in two moments: the **stillness** peak and the **closure** end. Leave the middle quiet. |
| **Hooked model** | Eyal (2014). This is a practitioner book, not primary research. | Trigger → action → *variable reward* → investment. | **Mostly rejected.** We keep a cheap action (capture) and a meaningful investment (your list). We drop variable rewards and external triggers because they maximise opens, which is not our goal. |

---

## 4. Signature experience: three directions and a recommendation

Paper boards **A–D**.

| | A · Stillness | B · Momentum | C · Ripples | **D · Settle (recommended)** |
|---|---|---|---|---|
| Idea | Chrome quiets as chosen work gets done | Each task draws one stroke into a growing generative piece | Each completion sends a ring; rings form a "pond" of the day | Ring on completion → row settles under Today → stillness when the last chosen task settles |
| Reward is the progress itself? | Yes | No, it's an art object you feed | Partly; the pond is abstract | **Yes**: the settled list *is* the work |
| New visual language | None | A lot | Some | **None** (Geist tokens only) |
| Risk | Erases evidence; hides affordances | Rewards count over meaning; decorative | "Which ring was that?" | Stillness must wake instantly and never trap focus |
| Build cost | S | L | M | **M** |

**Why Settle.** It keeps Hush's existing identity: calm, typographic, accent used only at the moment of completion. It fixes the one real emotional gap (evidence disappears) using the user's own words instead of an abstraction. Every element is honest: the tally counts tasks *you* chose, and the stillness appears only after real work.

---

## 5. Prioritised feature proposals

### P0: core emotional experience

| # | Feature | Rationale | Cost | Paper |
|---|---|---|---|---|
| P0.1 | **Today set.** ⌘T toggles a task into Today (outline, capture, popover). Shown as a section at the top of Home. Soft limit: from the 4th, a faint hint "Three is plenty."; it isn't blocked. | Goal-gradient needs a near goal; fixes F3. Autonomy: fully optional, and the app works as today if you never press ⌘T. | M | 06 |
| P0.2 | **Settle completion.** Ring + settle in Today; elsewhere Strike & Fold gains only the ring. | Visible accomplishment (F4) and the progress principle. | S | D, 05 |
| P0.3 | **Stillness moment** when every chosen task is done, once per day. | The peak (peak-end); the product's signature. | S | 07 |
| P0.4 | **Closure card: unfinished section.** Chosen-but-open tasks get *Tomorrow* / *Let go*. Ignoring it is fine: the Today mark expires at 04:00. | Masicampo & Baumeister: a plan releases the pull. Closes the day without guilt (F5). | S | 09 |
| P0.5 | **Earned empty states + first run.** "All clear." only if something was finished today. First launch gets 3 dashed guide tasks (not counted). | Fixes F1; teaches by doing with no tour. | S | 01, 02 |
| P0.6 | **Capture confirmation.** Refine the existing "Saved to" pill (board I, D). The menu bar pulse is dropped because the pill already confirms the save. | Fixes F2 with no focus steal. | XS | 03, I |
| P0.7 | **Haptic on click-completion** (Force Touch trackpads). | Physical acknowledgement at the exact moment; costs nothing. | XS | H |

### P1: healthy gamification (all optional)

| # | Feature | Rationale | Cost | Paper |
|---|---|---|---|---|
| P1.1 | **Week view in Reflection** (↑ from a day): headline, "N things across D days", strip with per-dot hover titles, finished projects. | Weekly reflection; competence without comparison. | M | 11 |
| P1.2 | **Rest days.** ⌘D → "Rest day" (or plan ahead in Reflection). Labelled "rest" in the strip. | Planned rest; removes the self-blame that makes broken streaks hurt (Silverman & Barasch). | S | 11 |
| P1.3 | **Project milestone.** Completing a parent with ≥5 finished steps shows its arc: steps, days, first step. | The milestone that matters is the user's own project, not an arbitrary count. | S | 12 |
| P1.4 | **Welcome back** after ≥3 days without opening the outline: offer the last chosen tasks. | Ovsiankina resumption; lowers re-entry cost (F6). | S | 10 |
| P1.5 | **Opt-in completion sound** (one soft tick; Today tasks step up a note). | Some people love it, so it's opt-in. Off by default to keep the promise. | S | H |
| P1.6 | **Weekly rhythm (opt-in, off)**: "days I'd like to show up: N per week". Shown only as a quiet line in the week view, "4 of 4". It never shows a shortfall. | Flexible consistency (Lally) without daily punishment. | S | — |
| P1.7 | Reflection prompt: "What's one thing from this week you're glad you did?", free text, local. | Reflection that builds meaning, not metrics. | S | 11 |

Lifetime counts (100, 500, 1,000 finished) appear as one quiet line in Reflection. They're never a pop-up and never a badge.

### P2: personal intelligence (local, rule-based, no AI)

All computed on-device from the SQLite file. No model, no network.

| # | Feature | Rule | Guardrail |
|---|---|---|---|
| P2.1 | **Realistic Today size** | If ≥2 of the last 5 Today sets left more than half unfinished, the ⌘T hint becomes "You usually finish about 2." | Suggestion only, shown at most once per day. |
| P2.2 | **Recurring friction** | A task that has been chosen for Today 3+ times without completion gets an inline suggestion: "Break it down? ⇥ to add a first step." | Never says "you keep failing". Suggests one action. |
| P2.3 | **Improvement vs. self** | In the week view, if this week beats your 8-week median, add "More than a usual week for you." | **Upward only.** A slower week says nothing (no downward comparison, per Silverman & Barasch). |
| P2.4 | **Your hours** | In Reflection, "You tend to finish things in the morning." from the completedAt distribution, after 4+ weeks of data. | Descriptive, never prescriptive, and never pushes notifications. |

Out of scope: AI task generation, auto-prioritisation, chat. These add complexity without reducing cognitive load.

---

## 6. State designs (Paper boards E, F, G)

| # | State | Key decision |
|---|---|---|
| 01 | First run | "A quiet place for what's on your mind." + 3 dashed guide rows (⌘↵, ⌘⇧Space, ⌘T). Not counted anywhere; they disappear when done. |
| 02 | Empty workspace | "Nothing here yet." + keycaps. "All clear." is reserved for empty-after-work. |
| 03 | Quick capture | Unchanged flow; ⌘T chip in the footer; panel drops 6 px on save; menu bar dot pulses. |
| 04 | First completion ever | Full Settle + a one-time line: "Done things rest here until tomorrow. After that they live in History, ⌘Y." No congratulations. |
| 05 | Subsequent completions | Strike & Fold + ring outside Today. Rings dampen to 60% after 3 in 2 s. |
| 06 | Partial progress | Tally "1 of 3" counts chosen only. Unplanned completions also settle, in a lighter tone ("also done"). No percentage. |
| 07 | Chosen tasks all done | **Stillness**: "That's today. Three things you chose, done." Others can wait. Any key wakes. Once per day. |
| 08 | Everything done | "All clear. Nothing is waiting on you. N things settled today." Typographic and still; no burst. |
| 09 | Unfinished at end of day | Closure card lists chosen-but-open tasks: *Tomorrow* / *Let go*. "It'll keep. Nothing is lost." |
| 10 | Returning after days away | "Welcome back. Everything is where you left it." Offers the last chosen tasks. Never counts missed days. |
| 11 | Weekly reflection | "A full week. 31 things across 5 days. One project finished." Strip with rest label. Optional prompt. |
| 12 | Milestone | Project title struck at 28 pt, "14 steps over 9 days. The first was 'Write the spec', on 18 November." |

Copy rules for every state: no exclamation marks, no "streak", "behind", "missed", "overdue" or "only". Name the work, not the user.

---

## 7. Micro-interaction and animation spec (Paper board H)

| Moment | Property | Timing | Curve | Reduce Motion |
|---|---|---|---|---|
| Circle fill | fill blue-700, scale 1 → 1.12 → 1 | 0–90 ms | spring (response .25, damping .6) | fill only |
| Ripple ring | one 1.5 px ring, r 8 → 28, opacity .45 → 0 | 0–240 ms | cubic-bezier(.16, 1, .3, 1) | omitted |
| Strike | draws L → R | 30–150 ms | easeInOut | instant with fill |
| Settle (Today) | row moves to top of Settled; text → ink-faint | 240–520 ms | spring (response .35, damping 1) | 150 ms crossfade in place |
| Fold (elsewhere) | existing Strike & Fold | 160–280 ms | easeInOut | 150 ms fade |
| Tally mark | scaleY 0 → 1, accent → ink-mute | +90 ms / 600 ms | easeOut, then linear | colour only |
| Stillness | chrome + outline → 0 after a 400 ms hold | 900 ms | easeInOut | 150 ms fade |
| Wake | any key / scroll / pointer move | 200 ms | easeOut | instant |
| Capture saved | panel y +6 & fade; menu bar dot accent pulse | 140 / 200 ms | easeIn / easeOut | fade, no pulse |
| Milestone | title fade + scale .98 → 1 | 320 ms | easeOut | fade |

- **Rapid completions:** queue as today. Each plays its ring, but after 3 within 2 s the ring amplitude drops to 60%, so it never becomes a light show.
- **Haptic:** `NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)`, only on pointer completion.
- **Sound (opt-in):** one ~80 ms soft tick, quiet. In Today, the pitch rises a step per chosen task (max 3). It respects "Play user interface sound effects", and nothing plays on capture, stillness or milestones.
- **Accent budget:** blue-700 stays confined to completion fill, ring, newest tally mark and capture pulse. This matches the existing rule ("caret, focus ring, drop line, completion fill only") with the ring added as part of completion.

---

### Quick capture refinements (Paper board I)

| Issue in current build | Change |
|---|---|
| System caret is taller than the 22 pt glyphs and starts above cap height | 2 × 26 accent caret, centered on the 30 px line (custom field editor insertion point) |
| Footer mixes SF Symbol, boxed keycaps with tiny glyphs, medium-weight "Save" | One keycap style: 18 h, Geist Mono 11, 6 pt to its label, 20 pt between pairs; labels 12 ink-faint |
| "Save" looks active on an empty field | Save at 45% until the first character, then ink (120 ms) |
| "Inbox" reads as a static label | Destination is a ghost chip (tray icon, chevron) that previews the `/` match live: "Work › Launch v1.2" |
| No Today affordance | "Today" chip, toggled by ⌘T or a click: neutral fill + ink dot, never accent; resets each capture |
| `/query` looks like part of the title | `/query` rendered ink-faint; hints switch to ↑↓ Choose · ↵ File here; first Esc clears the query |
| Saved pill only says the destination name | "Saved to ‹parent› · Today", check circle = completion fill; 160 ms in, 1.2 s hold, 200 ms out |

Input row 72 h, footer 44 h (was ~equal). All values from the synced Paper tokens.

### Quick capture interaction spec (Paper board J)

Rules: input is live on frame 0 and keys pressed mid-animation are never dropped; **save lifts away, cancel only fades**; motion under 200 ms, no overshoot except the Today dot.

**↵ Save:** caret hides at 0 ms · panel y −6, scale .98, opacity → 0 (0–120 ms, easeIn) · focus returns to the previous app at 120 ms · pill in 180 ms (scale .96 → 1), hold 0.9 s, out 150 ms · VoiceOver "Saved to ‹parent›, for today". ⌘⇧Space during the hold dismisses the pill and opens a fresh panel. RM: 100 ms fades.

| # | Interaction | Spec | New vs. today |
|---|---|---|---|
| 01 | Summon | opacity/y −4/scale .98 → 1, 140 ms easeOut; caret solid on frame 0; shortcut again toggles closed | today: appears with no transition |
| 02 | Caret | 2 × 26 (ascender + descender); solid while typing, soft 1 s blink resumes 500 ms after last key; no blink under RM | today: system caret, ~44 px at 2× |
| 03 | Ready to save | Save hint .45 → 1 and keycap border hairline → ink, 120 ms, on first non-space; hints clickable | new |
| 04 | Long titles | wrap to 3 lines then scroll; height spring (.3, 1), top fixed; counter at ≤ 50 left, ink at 0; extra keys ignored (no shake/red); paste trimmed with "Trimmed to 500" for 2 s | today: single line, silent limit |
| 05 | Filing `/` | list height 0 → n×32, rows +20 ms stagger; ↑↓ chip crossfade 80 ms; ↵ collapses `/query` width 120 ms, chip preview → set with a 400 ms ink ring; no match → "No project called 'xyz'", ↵ saves as written | today: suggestions, no preview |
| 06 | Destination chip | hover surface-sunk 80 ms; click → menu of Inbox + 4 recent parents, 120 ms fade; returns caret to where it was | new |
| 07 | Today toggle ⌘T | dot 0 → 1.3 → 1 spring (.22, .55); fill + label 120 ms; shows "3rd"; from the 4th "3 is plenty" (soft limit); VO "Today, on" | new (needs step 3) |
| 08 | Details ⇥ | height spring, top fixed; note fades in +40 ms; title → ink-mute; hints crossfade 100 ms; ⇧⇥ collapses only if note empty | today: expands instantly |
| 09 | Batch ⌥↵ | old line up −10 and out 140 ms, placeholder "Next for ‹parent›…" in from +8; destination locked; session tally; Esc with empty field closes with one pill "3 saved to ‹parent›" | today: resets silently, no pill |
| 10 | Cancel & draft | Esc fades only, 100 ms; Esc peels layers (/query → menu → panel); reopen < 60 s restores text with "Draft restored · ⌘⌫ clear" for 2 s | today: draft restores silently |
| 11 | Paste a list | 2+ non-empty lines → preview rows (bullets/checkboxes/numbering stripped, max 50); ↵ "Save 3" via `extract()`, ⌥↵ keeps as one title; one undo | new |
| 12 | Save failed | panel stays, footer "Couldn't save. Your text is still here." + "↵ Try again"; draft kept past 60 s; second failure offers Show in Finder; no red, no shake | today: NSLog only |

## 8. Edge cases and accessibility

**Edge cases**
- **Undo (⌘Z) after settle:** the row returns to its open place in Today; the tally decrements without animation.
- **Completing a Today parent with children:** it settles as one row with "+N steps" in ink-faint; the children don't individually settle.
- **A chosen task deleted or moved:** it leaves Today silently; the tally recalculates.
- **Day boundary at 04:00 while the window is open:** settled rows fold into History with the existing Fold, Today marks expire, and Stillness resets. If the user is mid-edit, wait until the edit ends.
- **Completing outside Today while Today is fully done:** no second stillness that day.
- **Today empty all day:** no tally and no stillness; the Closure card works exactly as today.
- **Hundreds of completions in a day:** the settled list collapses to "and N more" after 8 rows (same as Reflection's cap of 12).
- **Clock or timezone changes:** use the existing `TaskStore.logicalDay` everywhere and store `todayOn` as a day key, not a timestamp.
- **Restore from History:** the task returns open, not chosen.
- **Multiple displays / outline not frontmost:** stillness only plays if the outline window is key. Otherwise the user sees the end state next time, without animation.

**Accessibility**
- VoiceOver announcement on completion: "Done: ‹title›. 2 of 3 for today." (`NSAccessibility.post(.announcementRequested)`). On stillness: "That's today."
- Stillness never moves keyboard focus, never hides the focus ring once woken, and is never a modal.
- Status never relies on colour alone: there's the strike, the filled circle and the section position. Increase Contrast raises settled rows from ink-faint to ink-mute.
- Reduce Motion is respected everywhere (see table). Reduce Transparency has no effect, since there's no blur.
- ⌘T and all new actions are keyboard reachable and listed in the Shortcuts sheet (⌘/).
- Guide tasks are announced as "Guide: …" so screen reader users know they're not their own.

---

## 9. Success metrics and validation hypotheses

Hush has no analytics and stays that way. Validation uses: (a) a **local stats screen** in a debug build, computed from the user's own SQLite file; (b) a **voluntary export** beta testers can choose to send; (c) a **short diary study** with 8–12 people over 3 weeks; (d) a weekly 3-question in-app check-in (beta only, dismissable).

| Hypothesis | Metric (local) | Target | Counter-metric (must not worsen) |
|---|---|---|---|
| H1: A chosen Today set makes starting easier | Time from first outline open to first completion | −25% vs. baseline week | Captures per day |
| H2: Settle makes progress feel visible | Diary: "I could see what I got done today" (1–7) | +1.0 | Session count per day (should **not** rise; we're not optimising opens) |
| H3: Today sets drift toward realistic sizes | Share of Today sets fully completed | ≥ 50% by week 3 | Avg. Today size not collapsing to 1 |
| H4: Unfinished work is released, not carried as guilt | Diary: "I ended the day feeling okay about what's left" | +1.0 | Number of tasks "let go" then deleted (shouldn't spike) |
| H5: Coming back is cheap | Return-after-3-days → completion within 24 h | ≥ 60% | — |
| H6: Gamification stays optional | % users who never press ⌘T but keep using Hush | stays healthy (no drop in their completion rate) | — |

**Kill criteria:** if testers describe Stillness as "the app disappeared" or "annoying" in more than 2 of 10 diaries, make it opt-in. If H2 doesn't move, revert Settle to Fold and keep only the ring.

---

## 10. Incremental roadmap

Each step ships alone, is behind no flag unless noted, and leaves the app coherent.

| Step | Scope | Touches | Size |
|---|---|---|---|
| 1 | Earned empty state + first-run guide tasks; capture pulse; click haptic | `OutlineView`, `CapturePanel`, `AppDelegate` (status item), `TaskStore` (guide flag) | S |
| 2 | Ripple ring on all completions (+ Reduce Motion path) | `OutlineView` completion animation | S |
| 3 | **Today data model**: migration `v2` adds `todayOn TEXT` (day key) to `task`; `setToday(_:_:)`, `today()` observe API; tests | `TaskStore`, `Models`, `TaskStoreTests`, `CORE-API.md` | M |
| 4 | Today section in Home + ⌘T in outline/capture/popover; tally; Settle motion | `OutlineModel`, `OutlineView`, `CapturePanel`, `PopoverView` | M |
| 5 | Stillness moment | `OutlineWindow`, `OutlineView` | S |
| 6 | Closure card unfinished section (Tomorrow / Let go) | `ClosureCard`, `TaskStore` | S |
| 7 | Reflection week view + rest days (migration `v3`: `day(dayKey, rest, note)`) + milestone | `ReflectionWindow`, `TaskStore` | M |
| 8 | Welcome back; opt-in sound; weekly rhythm (Settings) | `OutlineView`, `SettingsWindow` | S |
| 9 | P2 rule-based suggestions, after 4+ weeks of beta data validate the thresholds | `TaskStore` queries | M |

Steps 1–2 need no product decisions and can start right away. Steps 3–5 are the core bet, so validate H1–H3 after step 5 before investing in 7–9.

---

## 11. Decisions

| # | Decision | Status |
|---|---|---|
| 1 | Direction: **Settle** | Approved |
| 2 | Opt-in completion sound (P1.5). README "No sounds" becomes "no sounds unless you turn them on" when it ships | Approved |
| 3 | Paper tokens synced to `Theme.swift` (Geist, #0070F3, neutral selection; adds hover, reflection) | Done |
| 4 | Inside Today, done settles until 04:00; elsewhere Fold is unchanged (README "Done means gone" gets a qualifier) | Default, part of Settle |
| 5 | Today: soft hint from the 4th task, no hard cap | Default (recommended); revisit if H3 fails |
| 6 | Stillness on by default, governed by the kill criterion in §9 | Default (recommended) |
