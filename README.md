# Pet Scheduler

A macOS menu bar app + desktop pet that tracks how long tasks really take, learns my estimation habits, and keeps me from burning out. Design: [DESIGN.md](DESIGN.md).

No Xcode needed — just the Command Line Tools (`xcode-select --install`).

## Run

```sh
./scripts/install.sh      # build, install to /Applications, launch (re-run after changes)
./scripts/run.sh          # dev: build into dist/ and launch from there
```

Open it from Launchpad/Spotlight like any app: you get a window + Dock icon. Close the window and the pet keeps living in the menu bar and on the desktop. Quit from the panel. To start at login: System Settings → General → Login Items → add Pet Scheduler.

## Develop

```sh
swift build                    # debug build
swift run PetCoreChecks        # core logic checks (estimator, stats)
```

## Layout

| Path | What |
|---|---|
| `Sources/PetCore/` | Pure logic: models, storage, estimator, stats. No UI imports. |
| `Sources/PetScheduler/` | SwiftUI menu bar panel + desktop pet window. |
| `Sources/PetCoreChecks/` | Test runner (XCTest isn't available without Xcode). |
| `scripts/` | Bundle into a signed `.app`. |

## Data

Everything lives in `~/Library/Application Support/PetScheduler/data.json` (human-readable). Delete that folder to reset.
