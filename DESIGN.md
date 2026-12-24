# Pet Scheduler — Design Doc

> Status: draft v0.1 · Last updated: 2026-12-21
> Sections marked **[YOU]** are design calls for you to write or decide.

## 1. What is this?

A macOS menu bar app plus a desktop pet that:

1. tracks how long my tasks actually take,
2. auto-schedules my tasks into my calendar around my fixed events, and
3. keeps me from burning out, using a little pixel version of me whose stats (energy, hunger, …) reflect how my day is going.

**End vision:** a *proactive* app. I tell it what I have to do; it makes the plan for me, puts it in my Google Calendar, and keeps it up to date as things change. A cute pet companion motivates me ("Up next: 15-150 lab at 7pm 💪") without guilt.


## 2. Goals / non-goals

**Goals**
- Useful from day 1, even before the scheduler exists (time tracking + pet).
- Learn my real task durations instead of trusting my guesses.
- Make overload visible *before* it happens ("Thursday looks rough 😵").
- Reward balance, not raw hours worked.

**Non-goals (for now)**
- Phone app or widget
- Multiple users / syncing between machines
- Fancy art (placeholder sprites are fine until the logic works)

## 3. Design principles

1. **No guilt mechanics.** The pet never dies or gets punished. Worst case, it falls asleep and nudges me to rest.
2. **Balance wins.** Working 14 hours makes the pet *more* tired, not a higher score. Rest counts as playing well.
3. **Finishing early is rewarded.** Fights Parkinson's law (work expands to fill the time available).
4. **Prefer the cheap mistake.** When unsure, pick the error that costs less right now (see §5).

5. **Useful on day 1.** Every milestone leaves something I'd actually use.
6. **One tap or it won't happen.** Friction kills logging, and no logging means no data.
7. **The app suggests, I decide.** Never silently move things around in my calendar.

**Engineering principles**
1. **Core logic knows nothing about the UI.** Testable and explainable.
2. **Raw data is sacred, everything else is derived.** Store sessions, check-ins and guesses. Compute multipliers, energy and predictions from them, so changing a formula means recomputing from history, never losing data.
3. **Simple first, upgrade on evidence.** Multiplier → regression, greedy → solver, only when the simple version visibly fails.
4. **Inspectable.** A debug view explains *why* ("tired: 6h hard work, 1 break, 5h sleep").
5. **One source of truth.** The calendar owns events, and no copies drift in JSON.
6. **Log the why.** Every real decision goes in §10.
7. **Self-contained.** No third-party packages, no server, no account, no network. Everything works offline from local files. Integrations (calendar) are optional add-ons, never requirements.

## 4. Architecture

One Swift app with two clearly separated layers:

```
┌─────────────────────────── App ───────────────────────────┐
│  Core (pure Swift, no UI)          UI (SwiftUI)           │
│  - Task + Session storage          - Menu bar icon/panel  │
│  - Estimate learner (§5)    ───▶   - Desktop pet window   │
│  - Stats engine (§6)               - Start/stop buttons   │
│  - Scheduler (§7)                                         │
│  - Calendar sync (§8)                                     │
└───────────────────────────────────────────────────────────┘
```

- **Why one app, not two processes:** simpler. The UI observes Core state directly (SwiftUI `@Observable`), so there's no polling and no IPC. Core stays UI-free, so it's testable on its own and could be reused later.
- **Storage:** JSON files in `~/Library/Application Support/PetScheduler/`. Easy to inspect by hand, and good enough for one user. Switch to SQLite if it ever gets slow.
- **UI pieces:**
  - `MenuBarExtra`: a pet face icon that changes expression, plus a dropdown with stats, the current/next task, and start/stop + check-in buttons.
  - A transparent, borderless, always-on-top `NSWindow` for the desktop pet.

## 5. Time estimation

**The problem:** I'm bad at estimating (planning fallacy).

**Recording:** every task logs real **start/stop sessions**. Pausing and resuming is allowed, and actual time = sum of the sessions.

**Phase 1: calibration (weeks 1–2)**
- Schedule each task at **0.75× my guess**.
- **Why:** early in the semester the calendar is open, so running over is cheap. Free time is the real buffer. Tight blocks fight Parkinson's law, so the recorded times reflect how long things really take.
- **Risk:** guesses are probably already low, and 0.75× stacks on top of that, so expect big overruns. This is fine while the calendar is light.

**Phase 2: learned multiplier**
- Per task: `ratio = actual / guess`.
- Per tag (e.g. `15-122`, `reading`), blend the tag's history with my overall history, so a new tag doesn't swing wildly:
  `multiplier = (overall × k + tag_avg × n) / (k + n)`
  where n = number of finished tasks with that tag. Start with k = 5.
- Scheduled time = `guess × multiplier`.
- With enough history for a tag, suggest a default duration so I don't have to guess at all.

**Phase 2b: linear regression (once there are ~15–20 finished tasks)**
- Model: `log(actual) = a + b × log(guess)`
  - b ≈ my proportional error; a ≈ fixed overhead (startup and setup time).
  - The multiplier above is the special case with no overhead term.
  - Why log space: durations are positive, errors are multiplicative, and one disaster task shouldn't dominate.
- Closed form, no library: `b = cov(x, y) / var(x)`, `a = mean(y) − b × mean(x)`.
- Fall back to the blended multiplier until there's enough data.
- **Sparse data problem:** a weekly task gives only ~15 points per semester, too few for a regression per tag. So:
  - Fit **one global regression** over all tasks (enough data within 1–2 weeks).
  - Each tag gets an **offset** from the global prediction, shrunk toward 0 until it has data (partial pooling, same idea as the k-blend).
  - **Recurring tasks:** just use the average of the last 3 actual times. They're similar every week, so no regression is needed.
  - Use **broad tags** (`pset`, `reading`, `lab`) plus an optional course tag, and **keep history across semesters**.

**Manual overrides**
- I can edit any task's base/predicted time.
- The override changes the *prediction* only. Actual times are still recorded and still train the model.
- Two kinds: **"just this once"** (this instance) or **"change default"** (recurring task / tag going forward).
- The UI shows both: "You set: 2h · App predicts: 3.1h".
- Stretch: track whether my overrides or the app's predictions are more accurate.
- **[YOU]** How should the app tell recurring tasks from one-offs: I mark them, or it guesses from the name?
- Later: multiple regression with more features (time of day, hard/easy, Energy at start) → learn things like "40% slower after 10pm."
- **[YOU]** How many data points before trusting the regression over the multiplier? `___`

**Overruns**
- When a block ends and the task isn't done, ask "need more time?" and push the later blocks back.
- Reminder: at the end of week 2 (or after ~15 finished tasks), switch to Phase 2. **[YOU]** Automatic or manual switch?

## 6. Pet & stats

v1 has only **Energy** and **Hunger**. Mood, Focus and Progress come later.

| Stat | Range | Goes down when | Goes up when |
|---|---|---|---|
| Energy | 0–100 | hard work, late nights | sleep, breaks |
| Hunger | 0–100 (100 = full) | time since last meal | "ate" check-in |

**Energy is learned, not guessed.** It can't be measured directly, so:

1. **Measure: energy check-ins.** About 3 times a day, the pet asks "how's your energy?" and I answer 1–5 with one tap. Skipping is free.
   Energy is *defined* as "the rating the app predicts I'd give right now," which gives the scale a real meaning.
2. **Model (linear in the unknown rates, so it's linear regression):**
   `energy = start + s × sleep_last_night − h × hard_hours − e × easy_hours + r × breaks` (counted since waking)
   - The inputs come from the time tracker for free. The output is the check-in rating.
   - The fitted coefficients h, e, r, s *are* my personal drop and restore rates.
3. **Thresholds**, two options:
   - From ratings: tired = predicted rating ≤ 2, exhausted ≤ 1.
   - From performance (stretch): find the predicted-energy level where my actual/predicted task-time ratio jumps. That's my real "tired" point.
4. **Before there's data:** rough defaults (about 16 waking hours drains me to "tired"). Replaced by the fit after about 2 weeks of check-ins, the same calibrate-then-learn pattern as task times.

- **Risk:** annoying check-ins → I stop doing them → no data. Keep them to one tap and about 3 a day.
- **Confounding caveat:** I take breaks *because* I'm tired, so the fitted break coefficient may come out negative. It measures correlation, not the causal effect of a break.
- **Default constants (in code, `StatsEngine.swift`):** awake 3.75/h, hard work +4/h, easy work +1.5/h, break +5 (max 6), hungry after 6h → 0. Thresholds: exhausted < 20, hungry < 30, tired < 40.
- **[YOU]** Starting default guesses: hard-work drain `___`/h, easy `___`/h, break restore `___`.
- **[YOU]** Hunger: keep it simple and time-based (no fitting needed)? Hungry after `___`h without a meal.

**Zero-tap check-ins (2026-12-21):** tapping Ate/Break/Woke up was too much friction, so:
- **Woke up:** detected when I come back to the Mac after 4h+ away, ending between 4:00 and 14:00.
- **Break:** 10+ min away from the Mac, unless most of it was inside a calendar event (class ≠ rest).
- **Ate:** can't be detected, so hunger resets at assumed mealtimes (12:30, 18:30). A logged meal also counts.
- Auto-detected events are stored with `auto: true` (raw data, distinguishable from taps). The manual buttons moved to a "Fix" menu for corrections; only the energy 1–5 row stays visible.
- Logic: `PetCore/ActivityInference.swift` (pure, tested) + `PetScheduler/IdleMonitor.swift` (polls Mac idle time every 30s, detects sleep via big gaps between polls and wake notifications).
- Known gaps: reading or working on paper away from the Mac looks like a "break"; a running task timer keeps counting while I'm away.

**Pet states (v1):** fine 😊 · tired 😴 · hungry 🍔 · exhausted 😵

**[YOU] Missing check-ins:** what happens to the pet if I don't check in for 3 days?

**Class time drains energy:** hours spent in calendar events (classes, meetings) since waking count as a feature (`busyHours`): default drain 2.5/h, and fitted from check-ins later. Each energy check-in stores the busy hours *at that moment* (raw data), because past calendar events aren't kept by the app.

## 7. Scheduler

- **Proactive:** the plan is recomputed on every change (task added, finished, override, calendar change), never on a button press only.
- **Hard constraints:** no overlap with fixed events (with a gap before and after); work only within the day window; deadlines met; daily cap on hard work = tracked + planned hard minutes per day.
- **Settings (defaults, editable in the app):** day 9:00–23:00, hard-work cap 5h/day, blocks 25–90 min, 10 min gaps, plan 7 days ahead.
- **Soft constraints (later):** keep meals and breaks; put hard tasks in my best focus hours (**[YOU]** when? `___`); spread work evenly.
- **v1 algorithm:** greedy. Earliest deadline first, placing each task in the earliest free slot that respects the caps. Remaining time = predicted − already tracked. Never schedules after a deadline; overdue tasks go ASAP with a gentle note.
- **Infeasible schedule:** warn early ("can't fit X before Thu without breaking your cap"). Never quietly cram.
- **Later:** score-based local search, or a constraint solver.
- **Open question:** when does greedy fail once the daily cap is involved? (From our earlier chat. Try to find an example.)

## 8. Calendar integration

- **Sync rule:** on every plan change (debounced), delete the "Pet Scheduler" calendar's events that haven't ended yet and rewrite the plan. Past blocks stay as history. Never touches other calendars.
- **Which calendars count as busy:** chosen in settings; by default all except Pet Scheduler, birthdays and subscribed calendars.
- **Permission is asked only when I tap "Connect Google Calendar"**, never as a surprise popup on launch.
- **Where the plan goes (2026-12-23):** a picker ("Plan goes to") lists every writable calendar; my pick always wins. With no pick, the app auto-finds a pet-looking calendar (name matched loosely: "Pet Schedular" counts) in a synced account, else creates "Pet Scheduler" (Google usually refuses, so it lands in iCloud, and the UI says so with a "Create one in Google Calendar" button).
- **Safety:** the app only ever deletes or skips events it wrote itself (notes marker `pet-scheduler-task:`), so the plan can share a calendar with real events.
- **No Google account on the Mac:** the Calendar section says so, explains Calendar app → Settings → Accounts → + → Google, and gives the "Safari as default browser" workaround (the Google sign-in sheet fails with Chrome as default).

- **The calendar is optional.** The app has its own built-in timeline where I can enter fixed events (classes, meetings) by hand, so it works with no calendar at all.
- Core talks to an `EventSource` protocol with two implementations:
  - `LocalTimeline`: events stored in the app's own JSON (the default).
  - `EventKitSource` (**the main way I'll use it**: reads my Google Calendar and writes blocks to it): Apple's built-in calendar framework.
  - Setup: System Settings → Internet Accounts → Google → turn on Calendars. Blocks then sync to Google Calendar on my phone and the web. If my Google account is added to the macOS Calendar app, it reads and writes those events. No OAuth, no Google API, no third-party code.
- When sync is on, scheduled blocks go in a separate calendar ("Pet Scheduler") so they're easy to tell apart, hide, or wipe.
- **Distribution note:** sharing without a Gatekeeper warning needs notarization (paid Apple Developer account). Until then, friends open it with right-click → Open.

## 8b. Notion import

**Goal:** I keep my tasks in my Notion "Tasks Tracker" database; the app pulls them in and auto-plans them into Google Calendar. One direction only: **Notion → app → Google Calendar**. Nothing is written back to Notion (the calendar already shows the plan; simpler is better).

- **Notion is the source of truth** for task fields. The app owns time tracking, predictions and the plan. Notion-linked tasks have no "Edit…" in the app (the next sync would undo it); overrides still work, since they're prediction-only.
- **Setup:** create an internal integration at notion.so/profile/integrations, copy its API key, and add the integration to the database (••• → Connections). Paste the key; the app lists the databases the key can see (`POST /v1/search`) and preselects one named like "task". No link needed. The key lives in the macOS Keychain.
- **Other people's databases:** each column is found by its usual name, then by type + a name hint, then by type (title; status or a done checkbox; date preferring due/deadline; a number named like hours/estimate/time, "min" = minutes; select named effort/size; multi-select named type/tag/class). Done = status named Done/Complete/Completed/Finished.
- **When:** on launch, every 5 minutes, and on "Sync now".
- **Mapping:**

| Notion property | App |
|---|---|
| Task name | title (empty names skipped) |
| Status (Done group) | completed. Moving it back out of Done reopens it |
| Due date | due. A date with no time = end of that day |
| Approx Hours Left | the guess, **taken once at import** |
| Effort level (Small/Medium/Large) | fallback guess if hours are empty: 30m / 1h30 / 3h; none of either → 1h |
| Task type | tags |
| Priority, Description, Assignee, files | ignored |

- **Hours left changes later:** the guess is never rewritten (it's training data: guess vs. actual). Instead the change becomes a just-this-once override = time tracked so far + hours left.
- **Page removed / trashed in Notion:** the app task is deleted if I never tracked time on it; if I did, it's kept and unlinked (becomes a normal app task), so its sessions survive.
- **Difficulty** (hard/easy) isn't in Notion; imported tasks default to hard and can't be changed yet.
- **Learning-science note:** auto-scheduled blocks I didn't choose are easier to ignore (implementation intentions work partly because I commit to the time). Mitigation: a 2-minute morning look at the plan, moving what doesn't fit.

## 9. Milestones

| # | Milestone | Done when |
|---|---|---|
| 1 | Menu bar skeleton | The menu bar icon shows a face picked from hard-coded state |
| 2 | Time tracker | I can add a task with a guess, start/stop it, and sessions save to disk |
| 3 | Stats v1 | Energy + Hunger computed from sessions and check-ins; the face reacts |
| 4 | Desktop pet | A transparent window with a sprite that swaps between 4 states |
| 5 | Estimate learner | Shows my multiplier per tag and suggests durations |
| 6 | Local timeline | I can enter fixed events in the app; it shows today's free slots |
| 7 | Scheduler v1 | Greedy schedule shown on the app's own timeline |
| 7b | Google Calendar sync | EventKit reads fixed events and writes blocks to a "Pet Scheduler" calendar |
| 7c | Pet as motivator | Speech bubble with what's up next / focus / gentle break nudges |
| 8 | Polish | Animations, pixel art, overflow blocks, unlockables |

Built so far (2026-12-21): 1–4, the estimator logic of 5, 7, 7b and 7c. Skipped 6 (local timeline), since the calendar covers it.

## 10. Decision log

| Date | Decision | Why |
|---|---|---|
| 2026-12-21 | macOS menu bar + desktop pet, in SwiftUI | Most native; WidgetKit can't animate |
| 2026-12-21 | Proactive: replan on every change; plan written to Google Calendar | End vision: tell it the tasks, it makes and maintains the plan |
| 2026-12-21 | Class/meeting hours drain energy; busy hours stored on each check-in | Lectures are tiring too; the calendar's past isn't kept, so record the feature when it's observed |
| 2026-12-21 | Pet lives at desktop level (behind windows), app has a normal window + Dock icon | Widget feel without WidgetKit's no-animation limit; opens like a normal app |
| 2026-12-21 | Record start/stop sessions from day 1 | Real data drives everything else |
| 2026-12-21 | 0.75× calibration phase at semester start | Overruns are cheap early; gives honest data |
| 2026-12-21 | Learned per-tag multiplier, blended with overall history | Corrects the planning fallacy automatically |
| 2026-12-21 | No-guilt pet design | A burnout tool shouldn't create stress |
| 2026-12-21 | EventKit over the Google API (tentative) | Avoids OAuth |
| 2026-12-21 | Global log-regression + per-tag offsets (partial pooling) | Weekly tasks give too little data to fit each tag separately |
| 2026-12-21 | Self-contained: no packages, server, account or network; calendar sync is opt-in | Easier to adopt and use; fewer things break |
| 2026-12-21 | Edit Google Calendar via EventKit (not the Google API); app data in one local folder | Writes to Google Calendar with no OAuth or Cloud project; local disk is fine |
| 2026-12-21 | Infer wake-ups/breaks from Mac idle time; assume mealtimes | Manual Ate/Break/Woke up taps were too much friction |
| 2026-12-21 | Manual overrides change predictions, never training data | My knowledge beats the model sometimes, but the data should stay honest |
| 2026-12-23 | "Change default" overrides apply to recurring tasks only (by title), not tags | A tag default would drown out what the app learns about that tag |
| 2026-12-23 | Check-in undo is a 10s toast, no history list | Catches mis-taps; simplest |
| 2026-12-23 | Themes + the pet can be hidden (in app / on desktop) | Make it nice to look at, and let it be a plain planner when I want |
| 2026-12-23 | Show "Your day" (up since, hard/easy work, breaks, class time) as plain numbers just for me | Real measurements are fun to see; it's the *guessed* stats (energy, hunger) that broke immersion |
| 2026-12-23 | Day can end after midnight (up to 4am); 1am counts toward the evening's hard cap | Bug: couldn't plan past midnight |
| 2026-12-23 | Hide energy + hunger (bars, check-ins, "Why?"); pet stays happy. Code + data kept behind `PetFeatures.showStats` | The app is "an autoplanner + a pet that motivates you". Stats the app can't really know (assumed mealtimes) broke immersion. Burnout guard = the scheduler's daily hard cap + gaps + overload warnings. Next: drive the pet's mood from the plan (on track / block starting / behind / done for the day) |
| 2026-12-23 | Look: cozy pixel (picked from 4 mockups: cozy pixel, soft pastel, retro LCD, native). Pets: cat, duck, mouse, selectable | A scene the pet lives in gives identity; pixel art is the easiest style to draw myself later |
| 2026-12-23 | Pull tasks from Notion (one-way, token in Keychain). Reverses "no account or network" for this opt-in feature | I already keep tasks in Notion; one place to capture beats two |

## 11. Open questions

- [x] Energy/hunger formulas and thresholds (§6): defaults set in `StatsEngine.swift`; tune after real use
- [ ] Missing check-in behavior (§6)
- [x] Daily hard-work cap: 5h default, editable in Plan settings
- [ ] Focus hours (§7)
- [ ] Automatic or manual switch from calibration to learned mode (§5)
- [ ] Should "easy" vs "hard" be set per task, or per tag?
- [ ] Pet art: draw my own (Aseprite/Piskel) or use placeholders?
- [ ] Should the plan skip calendar events marked "free" or ones I declined?
- [x] Undo for mis-tapped check-ins; editing a task after creating it (2026-12-23)

## 12. Implementation notes (build log)

> For future sessions: what exists, where it lives, and what's still rough.
> Built 2026-12-21. Code was written by Claude (main session + parallel subagents for core / UI).

### How to build and run
- Command Line Tools only, no Xcode. Swift 6.3 toolchain, Swift 5 language mode, macOS 14+.
- `./scripts/install.sh`: release build → `.app` (with icon) → `/Applications/PetScheduler.app` → launch. **Re-run after every change.**
- `./scripts/run.sh`: dev build into `dist/` and launch.
- `swift run PetCoreChecks`: the check suite (193 checks). XCTest and swift-testing are unavailable without Xcode, so it's a hand-rolled harness.
- The bare debug binary can't use the calendar (no Info.plist). Always test calendar stuff through the bundle.
- Data: `~/Library/Application Support/PetScheduler/data.json`. UI prefs (pet position, busy calendars, sync toggle) live in UserDefaults.

### File map
| File | What it does |
|---|---|
| `PetCore/Models.swift` | Raw data types (tasks, sessions, check-ins, `AppData`) + derived types (`PetStats`, `Prediction`). New fields must be **optional**, or old data.json files fail to decode. |
| `PetCore/Store.swift` | `@Observable @MainActor` owner of `AppData`; every action saves and then **replans**. Holds `fixedEvents` (from the calendar, not persisted) and `plan` (derived, not persisted). |
| `PetCore/Estimator.swift` | §5 prediction chain: recurring last-3 → calibration 0.75× (14 days or manual end) → log-regression + shrunk tag offsets (≥15 tasks) → blended multiplier (k=5) → 1.5× with no history. Override wins but `appMinutes` is still reported. |
| `PetCore/StatsEngine.swift` | §6 energy/hunger/mood. Features: awake, hard, easy, breaks, busy (class) hours. Default model until 20 check-ins, then ridge regression (6×6 normal equations). All constants are `public static let` at the top. |
| `PetCore/Planning.swift` | Planner types: `FixedEvent`, `PlanSettings`, `PlannedBlock`, `PlanWarning`, `Plan`. |
| `PetCore/Scheduler.swift` | §7 greedy earliest-deadline-first planner. The top comment has a worked example where greedy fails but a valid plan exists. Block IDs are deterministic (task + chunk index). |
| `PetScheduler/PetSchedulerApp.swift` | App entry: main `Window` (Dock icon while open, `.accessory` when closed) + `MenuBarExtra`; `AppDelegate` owns Store, Ticker (15s clock), DesktopPetController, CalendarService. |
| `PetScheduler/MenuPanel.swift` | Reusable sections; 340pt menu bar panel and a 2-column main window (`MainWindowContent`). |
| `PetScheduler/PlanSections.swift` | Today timeline, gentle warnings, calendar status/connect row, Plan settings. |
| `PetScheduler/CalendarService.swift` | EventKit: permission only on button tap; reads busy calendars → `store.setFixedEvents`; writes the plan to the "Pet Scheduler" calendar (debounced 2s, skipped if unchanged; deletes not-yet-ended pet events, rewrites, keeps past ones as history). |
| `PetScheduler/DesktopPet.swift` | 240×190 transparent panel at **desktop level** (behind windows), draggable, speech bubble, right-click → Hide. |
| `PetCore/NotionImport.swift` + `PetScheduler/NotionService.swift` | §8b Notion pull. Core: link → database ID, query JSON → `NotionTask`, `merge` into AppData (pure, checked). App: HTTP (`POST /v1/databases/{id}/query`, API version 2022-06-28, paginated), secret in Keychain (`PetScheduler.notion`), DB ID in UserDefaults, 5-min poll. UI: `NotionSection` in PlanSections.swift. |
| `PetCore/ActivityInference.swift` + `PetScheduler/IdleMonitor.swift` | Zero-tap check-ins: Mac idle gaps → automatic wake-ups/breaks (§6). |
| `PetScheduler/PetMessages.swift` | Pure function picking the pet's line by priority (exhausted > hungry > focus > start nudge > up next > tired > idle). |
| `PetScheduler/AddTaskForm.swift`, `Formatting.swift` | Task form (accepts "90", "1h30", "1.5h"…), also used pre-filled for **Edit…** (`AddTaskForm(editing:onDone:)`), and display helpers. |
| `PetScheduler/Theme.swift` | Themes (Cozy, Meadow, Sakura, Night, Plain): background with a faint pixel-dot texture, card, ink, accent, room wall/floor; `.themed(_:)` applies one to the panel/window and forces light/dark so stock controls stay readable. `AppearanceSection` = theme swatches + show pet in app / on desktop + pet picker. Prefs: `app.theme`, `pet.showInApp`. |
| `PetScheduler/PixelPet.swift` | Cozy pixel pets (2026-12-23): `PetSpecies` (Pip the cat, Dabble the duck, Squeak the mouse), each a 16×14 palette-letter grid; the face (eyes, cheeks, mouth) is drawn per mood on top, so every species gets every mood. `PetRoomView` = the panel header scene (window day/night, plant, desk). Choice stored in UserDefaults `pet.species`; picker in the panel + desktop pet right-click → Change pet. |
| `scripts/` | `bundle.sh` (Info.plist with LSUIElement + calendar usage string, ad-hoc codesign), `make-icon.swift`, `install.sh`, `run.sh`. |

### Non-obvious decisions made while building
- **Default energy drain** is 3.75/awake hour (not 2.5), so 16 awake hours lands right at "tired" (40). Class time drains 2.5/h on top of that.
- **Busy hours are stored on each energy check-in**, because the fitted model needs them later and the app doesn't keep past calendar events.
- **Google calendar creation:** Google usually refuses calendars created from Mac apps, so the user makes one on calendar.google.com and picks it (or names it like "Pet Scheduler" for auto-detect). "Synced account" = any CalDAV/Exchange source except iCloud (school Google accounts like @andrew.cmu.edu have neither "google" nor "gmail" in their name).
- **Repeating events** get IDs of `eventID@startEpoch`, since every occurrence shares one event ID.
- **Turning off "Put my plan in Google Calendar"** removes the upcoming pet blocks; past ones stay.
- **Performance (2026-12-23):** ~108 MB memory, ~1–3% CPU idle with the window open. All pet motion runs on one 0.4s tick (`PetClock`); a SwiftUI `repeatForever` bob had cost 7–17% CPU because it redraws at 60fps forever. Don't add continuous SwiftUI animations to always-visible views.
- **Days past midnight:** `dayEndHour` up to 28 (4am). Times before the overflow belong to the previous "plan day" (`planDay` = startOfDay(t − overflow)), for windows and the hard cap; at 00:30 yesterday's window is still open.
- **The scheduler reserves gaps on both sides of blocks**; horizon = today + 6 days; leftover chunks under 5 min are dropped.
- **Dock icon only while the window is open**; the pet keeps living in the menu bar and on the desktop.
- **Editing a task** (`Store.updateTask`) changes only title/guess/tags/difficulty/due/recurring; sessions, override and dates stay. Unchanged rounded guesses keep their exact value.
- **Undo:** `logEnergy`/`log` return the new check-in's id; `removeCheckIn(id:)` deletes it. The toast lives in `CheckInSection` (10s), only for manual taps.
- **Override kinds:** "just this once" = `task.overrideMinutes`; "change default" = `AppData.recurringDefaults[normalize(title)]` (recurring tasks only). Precedence: override > default > app prediction; `appMinutes` is always the app's own. Setting a default clears that task's one-time override. Renaming a recurring task copies its default to the new title (but its recurring *history* is still keyed by the old title).

### Not verified yet (nobody has seen it on screen)
- Panel and main-window layout, the speech bubble, dragging the pet, whether clicks pass through the pet window's transparent areas.
- The real EventKit flow: the permission prompt, reading Google events, writing blocks, and whether they show up on phone/web.
- Whether the panel's "on appear" refresh fires every time the menu bar panel opens.
- macOS may re-ask for calendar permission after each rebuild (ad-hoc signature changes).
- 2026-12-23 setup rework: the plan-calendar picker, the yellow "no Google account" / "not in Google" hints, and the Notion key → Find my databases → picker flow.
- Notion import against the real API: connecting, the error messages (401/404), and that imported tasks then show up as blocks in Google Calendar.
- 2026-12-23 additions: the inline Edit form fits the 340pt panel (esp. with Due on); Return saves the edit instead of the bottom Add button; the Undo line doesn't clip; the override editor's segmented picker + "For every …" caption fit; the longer "You set … (your default) · App predicts …" detail line wraps OK.

### Next up (wishlist)
- Pause the running task timer automatically when I'm away from the Mac.
- Meal times editable in settings (stored already as `assumedMealHours`, no UI yet).
- Renaming a recurring task loses its last-3 history (keyed by title); maybe give recurring tasks a stable series id.
- Skip "free" or declined events when deciding what's busy.
- A lighter replan signal (the plan is recomputed on every save today; the sync compares blocks so it's harmless, just wasteful).
- Notifications when a block starts (UserNotifications; may need a proper signature).
- Milestone 8 polish: pixel-art pet, overflow blocks, unlockables.
- Estimator UI: show per-tag multipliers and "your guesses vs. the app's" accuracy.
