# HANDOFF: Class Tracker (iPhone attendance bet app)

You are starting the build of a native Swift iPhone app. Read this whole file before writing code.
Full spec (source of truth for product detail): https://claude.ai/artifact/4AmXL4LKuhU4QhjLsnUtgZ
Existing tracking code: `tracking-module/` (copy it into the repo; see "Starting code").

## 0. What changed (21 Dec 2026), read first

This file describes the first version of the app. It is still right about constraints, CI, sideloading, the
architecture and how the tracking engine works. **For what to build now, read these instead:**

1. `docs/PRODUCT.md`: the product and its rules. It overrides this file.
2. `docs/design/README.md`: how every screen looks.
3. `docs/BUILD-PLAN.md`: what to change in the code, in order.

What no longer applies below:

- The app is called **Tendance**. "Circles" are **Crews**, and a person can be in several.
- **Location is optional, off by default and not part of setup.** An in-class photo is how a class counts, and a
  photo alone is "Verified". Section 2's "Tracking (top priority)" only matters for people who turn location on.
- Gym mode is cut (Step 4 dropped).
- Missed classes are never posted.
- The build order in section 5 is done or replaced by `docs/BUILD-PLAN.md`.

## 1. The product in one paragraph

A small group of friends bets on who goes to class. The app logs class attendance **automatically**
from location (no opening the app at class time), scores each person weekly, monthly and over a season, and adds a
casual, cheeky social layer: in-class photos (BeReal style), a circle feed, streaks, badges and short
roasts. A separate gym mode logs gym visits for gym leaderboards. No money moves through the app.

## 2. Settled decisions (do not reopen without asking the owner)

**Tracking (top priority).** It must start with no manual app open. Layered design:
- Classic `CLCircularRegion` zones: one per classroom building (150 m), campus ring (~600 m), home ring, gym.
  Chosen over `CLMonitor` (developers report far fewer CLMonitor events on iOS 26). The test build A/B's both on one test place.
- ~~Significant-change and `CLVisit` monitoring.~~ Removed on 28 Dec 2026: the app doesn't follow anybody all day (`docs/PRODUCT.md`, "Location is optional").
- "Approach mode": low-power continuous updates on any wake within 45 min of a class, and during class.
- `CLServiceSession(authorization: .always)` re-created as the first thing on every launch.
- Swipe-away warning on `applicationWillTerminate`.
- Backup local reminder 10 min into each class, cancelled on arrival; one tap = Late check-in.
- Shortcuts-based tracking is rejected. A Shortcuts nudge may exist only as an optional extra, off by default.

**Statuses.** Verified, Estimated (no leave seen, capped at scheduled end), Late check-in, Unverified
(app knows it wasn't watching). Missed = app was watching and you stayed under half, or Unverified left
unresolved for 24 h after the scheduled end. Resolving an Unverified class (a note or an in-class photo)
counts it as attended, with no claimed minutes: its hours stay what the tracker measured (usually 0).
Never silently mark a class missed.

**Scoring.** Attended = stayed at least half the scheduled time (grace: 10 min before, 5 after count).
All minutes present count toward hours. Class score = attendance % (attended / scheduled, cancellations
excluded), tiebreak total hours. Three scoring periods, same score and tiebreaks: weekly winners (Mon to Sun
local time), a monthly winner (calendar month, local time), and a season: a user-set, named date range
(e.g. "Second semester", 6 Jan – 30 Apr) with its own standings and title. No season by default; for now
it is saved per phone, in Step 3 it becomes a group setting agreed like the Agreement.
Timetable edits apply from the next session that hasn't started (today, or tomorrow if today's session of
that class is already under way, counting the 10-minute grace). The home ring is optional and private.
Gym: visits of 15+ min count; score = number of visits, tiebreak total gym hours. Gym groups are separate from class groups.

**Social.** Home shows your own stats first (week %, hours, streaks, gym visits), then a very visible
comparison to your circle (rank, gap to the person above). Earnest per-class badges (10-day streak, perfect
week, full term). Circle feed: photos, events ("lost their streak", "didn't go to class today"),
cancellations/challenges, emoji reactions, comments capped at 10 words (emoji don't count, no links;
author can delete, anyone can report). Feed clears weekly. Photo nudge at a random time in class, only if
arrival was logged; no countdown; any time while in class. Photos only from the in-app camera.
Private archive keeps every photo forever; up to 3 new profile pins a week, pins never expire; profile shows
no likes or counts. Missed classes auto-post by default; opting out is allowed but shown on the leaderboard.
Each group has a free-text "Agreement" (stakes); anyone proposes a change, it applies only when everyone
agrees, and it locks once the week starts. Cancellations: anyone can challenge within 48 h, majority vote, ties keep it.

## 3. Constraints

- **No Mac.** The owner has a Windows PC, an iPhone and an iPad. Nothing can run or preview on Windows.
  Every test is a build installed on the phone. There is no debugger and no simulator.
- **Builds run on GitHub Actions macOS runners.** `xcodebuild` with signing off produces an unsigned `.ipa`.
  Because nobody can open Xcode, the project file must be **generated** (use XcodeGen with a checked-in
  `project.yml`; never hand-edit a `.pbxproj`).
- **Install by sideloading** with a free Apple ID: SideStore (installed via iloader) re-signs and auto-refreshes
  the 7-day signing; Sideloadly from Windows is the fallback. Free Apple ID limits: 3 sideloaded apps per phone
  (SideStore uses one), 10 App IDs per 7 days, **no iCloud, no push notifications**. Location Always, camera and
  local notifications all work.
- **Cost.** $0 until a friends test week is done; only then does someone pay the $99/yr Apple Developer Program.
- **Friends test week (phase 1b, free):** Firebase free tier as temporary sync (anonymous auth + group invite
  code; photos up to 110 KB stored inside Firestore docs, since Cloud Storage needs the paid plan). Friends install
  the same `.ipa` via iloader + SideStore with their own free Apple IDs.
- **Phase 2 ($99):** same workflow signs and uploads to TestFlight (App Store Connect API key), CloudKit sync
  replaces Firebase (each member's own zone, shared read-only via CKShare), and the Location Push Service
  Extension is added. Not before.
- **GitHub Actions minutes:** public repos are free; a private repo gets roughly 190 macOS minutes a month.
  Keep builds lean (cache SPM, build only on push to main or manual dispatch).

## 4. Architecture

- Swift, SwiftUI, SwiftData (local store is the source of truth, works offline). Deployment target iOS 17;
  `CLServiceSession` is already guarded with `#available(iOS 18, *)`.
- **Tracking engine** (`TrackingEngine`, existing code) owns all location work and writes `VisitRecord`s
  plus a JSON-lines diagnostics log into App Group storage. Screens read from it; they never talk to CoreLocation.
- **Attendance/scoring** is pure Swift with no UI or I/O, so it can be unit-tested on the CI runner
  (`xcodebuild test` on a simulator destination works there even though the owner can't run one).
- **Sync behind one protocol**, `SyncService` (publish my session summaries, photos, reactions, comments,
  votes; observe the group). Implementations: `FakeSync` (in-memory, seeded data, now), `FirebaseSync`
  (friends week), `CloudKitSync` (phase 2). Screens and scoring must not know which is plugged in.
- **Only summaries leave the phone**: class label, date, scheduled minutes, minutes stayed, status, photo.
  Raw GPS points never leave the device.
- Suggested folders: `App/` (entry, AppDelegate), `Tracking/` (existing module), `Domain/` (models, scoring,
  streaks, badges), `Sync/`, `Features/<Screen>/`, `Debug/` (log screen, test toggles), `Tests/`.

### Tracking design in brief (code already written)

| Piece | File | Notes |
| --- | --- | --- |
| Places, meetings, occurrences | `Schedule.swift` | Grace windows live here |
| Storage, diagnostics log, heartbeat | `TrackingStore.swift` | App Group, falls back to app storage if the group is missing |
| Wakes, approach/in-class tracking, leave detection, reconcile | `TrackingEngine.swift` | Leave = 2 readings outside, 3 min apart; ignore accuracy worse than 200 m |
| Backup reminders | `BackupReminders.swift` | iOS caps 64 pending notifications: schedule 7 days ahead, top up on wake |
| Health checks | `HealthCheck.swift` | Always, Precise, Background App Refresh, Low Power, signing expiry |
| Launch wiring | `AppDelegate.swift` | `bootstrap()` must stay the first call |
| Location push (phase 2) | `LocationPushExtension/`, `server/` | Do **not** add to the phase 1 target |

Info.plist and capability details are in `tracking-module/README.md`. Key points: `UIBackgroundModes` =
`location` only in phase 1; do **not** add `NSLocationRequireExplicitServiceSession`; Max 20 regions per app
(home, campus, gym take 3; one per building; swap in today's and tomorrow's if more).

## 5. Build order with acceptance checks

Work in small PRs. After each step the owner installs the build on their iPhone; write down in the PR
exactly what they should tap and look for.

### Step 1: CI pipeline + bare tracking test app

1. Repo skeleton, `project.yml` (XcodeGen), app target `ClassTracker`, a unit test target, `.gitignore`.
2. `.github/workflows/build.yml`: macOS runner, select a current Xcode (check the runner image's installed
   list rather than guessing), install XcodeGen, `xcodegen generate`, then
   `xcodebuild archive ... CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO`, copy the `.app` into
   `Payload/`, zip to `ClassTracker.ipa`, upload as an artifact. Second job (or step): run unit tests on a simulator.
3. Copy `tracking-module/App/*.swift` into `Tracking/`. Fix compile errors (expect some: this code has
   never been compiled). Keep behaviour; log anything you change in the PR.
4. Bare test UI only: setup screen (notifications, When In Use then Always, checks Precise + Background App
   Refresh, refuses to finish until all are on), a screen to add a **test class** at the current location or a
   typed lat/long with any schedule (e.g. "starts in 20 min", `isTest = true`), a red health banner, and a
   **log screen** that lists `TrackingLog` lines and shares the file (`ShareLink`).
5. Debug-only A/B: also register one test place with `CLMonitor` and log its events beside the classic ones.
6. Tag readings with `sourceInformation?.isSimulatedBySoftware` into the log and `usedSimulatedLocation`.

**Accept when:**
- [ ] A push to `main` produces a downloadable `ClassTracker.ipa`; the workflow is green; unit tests run.
- [ ] The `.ipa` installs through SideStore (or Sideloadly) on the owner's iPhone and launches.
- [ ] Setup ends with Always + Precise; the log shows `launch`, `health` and region registration lines.
- [ ] The owner can run the spec's home/GeoPort tests (below) and export the log.

**Home / GeoPort test plan (from the spec).** Test classes at home, a library or café; simulated location from
Windows with GeoPort (or `pymobiledevice3`) over USB, Developer Mode on, optionally walking a GPX route.
Run tests 1 to 12: arrival in background (logged within 2 min); arrival after restart; overnight; swipe-away
before class (no wake, reminder at 10 min, tap gives Late check-in); swipe-away mid-class (warning at once);
Low Power Mode; Background App Refresh off (alert); Precise off (alert); walk out early (leave within 3 min);
full 75-min class (minutes correct, note battery); classic vs `CLMonitor` for a week; real campus buildings if open.
Test 13 (location push) waits for phase 2. Tune the 45 min / 200 m / 3 min numbers from the results.

### Step 2: The real screens, on fake data

Build the product UI against `FakeSync` and a seeded fake history (several weeks, a few friends, mixed statuses),
switchable to live tracker data with a debug toggle.

- **Timetable entry:** add a class (name, map pin + radius default 150 m via MapKit search/pin, weekday(s),
  start/end, term dates); one building shared by many classes = one region. Saving writes
  `TrackingEngine.shared.schedule`. Edits apply to future sessions only.
- **Scoring + stats:** pure functions for attended, minutes, %, weekly/monthly/season scores, tiebreaks, per-class streaks,
  badges, with unit tests covering the spec's example (10:05 to 10:50 in a 10:00 to 10:50 class = 45/50 = 90%),
  the half rule, grace windows, Estimated capping, and the 24 h Unverified to Missed rule.
- **Home:** own stats first, then circle rank and gap; red banner from health checks.
- **Session detail:** status with an honest explanation; resolve an Unverified class with a note or photo.
- **Camera check-in + archive:** in-app AVFoundation camera only (no picker), only while inside the class region
  during class; stamp time and class; compress (up to 800 KB for the archive, a variant up to 110 KB for Firebase). Private archive grid,
  pin up to 3 per week to profile. Random photo-nudge time picked when the schedule is saved (local notification).
- Keep the debug log screen reachable from settings.

**Accept when:**
- [ ] The owner can enter their real timetable on the phone and it survives relaunch.
- [ ] Scoring tests pass on CI; home, stats, streaks and badges render from fake data with no crashes.
- [ ] A real test class flows from tracker to home stats with the right status.
- [ ] Camera works only in class; photos land in the archive; the pin cap holds.

### Step 3: Social, then friends week (Firebase)

Feed, reactions, 10-word comments, agreement proposals, cancellations + challenges + votes, missed-class
auto-post with opt-out flag, weekly feed clearing. Then `FirebaseSync` (Firebase iOS SDK via SPM, anonymous
auth, invite codes). **Accept when** two phones with separate free Apple IDs see each other's sessions, photos
and comments, and scoring matches on both.

### Step 4: Gym

Saved gym place (no schedule), auto-logged sessions (15 min minimum) reusing the engine, gym groups and
leaderboard. **Accept when** a GeoPort or real 20-min gym stay logs one session and a 10-min one logs none.

### Later (phase 2, after the $99)

Signing + TestFlight upload in the same workflow, iCloud + `CloudKitSync`, push notifications for roasts
(mutable), Location Push Service Extension + scheduler and an opt-in "share my location with my circle during
class" switch, then test 13.

## 6. Known risks

- **The tracking module has never been compiled.** Expect errors (Swift 6 concurrency in particular:
  `@MainActor` engine with `nonisolated` delegate methods, `MainActor.assumeIsolated` in the AppDelegate).
  Fix minimally and keep the design.
- **Swipe-away limit.** Apple confirms a force-quit app gets no background wakes until reopened. Phase 1
  answer: instant warning + backup reminder + Late check-in. Location push (phase 2) may cover it; unproven.
- **Everything is unproven on a device** until tests 1 to 12 pass. iOS 26 reports: `CLMonitor` and `CLVisit` less reliable.
- **No debugger.** The diagnostics log is the only window into behaviour; log every wake, reason and event.
- **Sideloading fragility.** A missed SideStore refresh stops the app; Apple can break sideloading tools.
  SideStore may rewrite the bundle ID and App Group ID; the storage falls back to app-local files, so don't
  depend on the group in phase 1.
- **Free signing may reject some entitlements** (e.g. Time Sensitive Notifications). Remove them if install fails.
- **Region limits and indoor GPS** in big buildings (20 regions max, lagging events); tune radius in test 12.
- **CI minutes** on a private repo are limited; avoid building on every commit to every branch.
- **Spec drift:** where the spec's build-architecture section says sessions become "missed" with no visit, the
  four-status rule in section 2 here wins.

## 7. Working rules for you (Claude Code)

- Ask before changing a settled decision in section 2 or adding a paid service.
- Every PR says what to install and what to check on the phone, in plain steps.
- Prefer small, testable pure-Swift logic; unit-test it on CI since nothing runs locally.
- Never commit secrets (Firebase config for a private test is OK only in a private repo; App Store Connect keys go in GitHub Secrets).
