# Pet Scheduler

A macOS menu bar app and desktop pet that plans your tasks into Google Calendar, learns how long things *actually* take you, and nudges you to rest before you burn out.

You tell it what you have to do (in the app or in Notion). It fits the work around your classes and meetings, writes the plan into your calendar, and replans whenever something changes. A small pet on your desktop says what's up next, and gets tired when you do.

> Early, personal project. It works end to end on my Mac; expect rough edges.
> Full design and decision log: [DESIGN.md](DESIGN.md).

## Features

- **Auto-planning.** An earliest-deadline-first scheduler places tasks into free time around your calendar, respects a daily cap on hard work, and warns you early when something won't fit ("can't fit X before Thu").
- **Google Calendar sync.** Reads your busy calendars and writes the plan to a calendar you choose. It only ever changes events it created.
- **Notion import.** Pulls tasks from a Notion database every 5 minutes. It works with your own column names (it finds the title, status, due date and estimate columns by type).
- **Learns your estimates.** Tracks real time per task (start/stop) and corrects your guesses. It starts with a calibration phase, then fits a log-space regression with per-tag offsets (partial pooling), so a new tag doesn't swing wildly. Recurring tasks use their recent history.
- **Overrides that don't lie to the model.** "Just this once" or "change default" for recurring tasks. The app still shows what it would have predicted, and overrides never touch the training data.
- **Energy model.** Energy and hunger come from awake time, hard vs. easy work, breaks and class hours. Wake-ups and breaks are inferred from Mac idle time, so there's nothing to log by hand.
- **No guilt.** The pet never dies or punishes you. At worst it falls asleep and suggests a break.
- **Local first.** No account and no server. Your data is one JSON file on your Mac, and the Notion key is stored in the macOS Keychain.

## Install

Needs macOS 14+ and Apple's Command Line Tools. You do **not** need the Xcode app.

```sh
xcode-select --install          # once: installs the Command Line Tools only (Swift + git), not Xcode
git clone https://github.com/nluo2031/schedular.git
cd schedular
./scripts/install.sh            # builds, installs to /Applications, launches
```

Open it from Launchpad or Spotlight. Closing the window keeps the pet running in the menu bar and on the desktop. To start it at login, go to System Settings → General → Login Items and add Pet Scheduler.

## Setup

### Google Calendar (about 2 min)

1. **Add your Google account to the Mac:** open the Calendar app → Settings → Accounts → **+** → Google, and tick Calendars.
   *If the Google sign-in page won't load ("This site can't be reached"), set Safari as your default browser for a minute (System Settings → Desktop & Dock), then try again.*
2. **Make a calendar for the plan:** on [calendar.google.com](https://calendar.google.com/calendar/u/0/r/settings/createcalendar), create a new calendar, e.g. "Pet Scheduler". (Google won't let Mac apps create one.)
3. In the app, click **Connect Google Calendar** and allow access. Then choose your new calendar under **Plan goes to**.
4. Under **Plan settings → Busy calendars**, tick the calendars with your classes and events.

The app tells you in yellow if something's off, for example if there's no Google account or the plan calendar isn't in Google.

### Notion (optional, about 1 min)

1. Go to [notion.so/profile/integrations](https://www.notion.so/profile/integrations) → **New integration** → pick your workspace → Save. Copy the API key (`ntn_…`).
2. Open your task database in Notion → **•••** → **Connections** → add that integration.
3. In the app, click **Import tasks from Notion…**, paste the key, click **Find my databases**, pick yours, and click **Connect**.

Notion stays the place you edit tasks. The app only reads from it, and the plan appears in Google Calendar.

## How it works

```
 Notion ──(pull, 5 min)──┐
                         ▼
 App tasks ──► Store (data.json) ──► Estimator ──► Scheduler ──► Google Calendar
                    ▲                                  ▲
         time tracking, check-ins           busy events (EventKit)
```

- **Store:** every action saves, then replans. Raw data (tasks, sessions, check-ins) is kept as is; everything else (predictions, plan, energy) is recomputed from it.
- **Estimator:** the prediction chain is recurring history → calibration (0.75× for the first 2 weeks) → regression with tag offsets once there's enough data → blended multiplier → 1.5× with no history.
- **Scheduler:** greedy, earliest deadline first, over a 7-day horizon, with buffers between blocks and a daily cap on hard work.
- **Calendar:** EventKit talks to the same calendar database as the Calendar app, and macOS syncs it to Google. No OAuth and no Google API.

## Develop

```sh
swift build                 # debug build
swift run PetCoreChecks     # 190 checks for the core logic
./scripts/run.sh            # build into dist/ and launch (calendar needs the .app bundle)
```

XCTest isn't available without Xcode, so `PetCoreChecks` is a small hand-rolled test harness.

| Path | What |
|---|---|
| `Sources/PetCore/` | Pure logic, no UI: models, store, estimator, stats, scheduler, Notion parsing and merging |
| `Sources/PetScheduler/` | SwiftUI app: menu bar panel, main window, desktop pet, EventKit and Notion services |
| `Sources/PetCoreChecks/` | The check suite |
| `scripts/` | Bundle into a signed `.app`, generate the icon, install |

## Data and privacy

- Your tasks and history: `~/Library/Application Support/PetScheduler/data.json`. It's human-readable; delete the folder to reset.
- UI preferences: `defaults read local.petscheduler`.
- Notion API key: the macOS Keychain (`PetScheduler.notion`). Never written to disk or the repo.
- Network: only `api.notion.com`, and only if you connect Notion.
