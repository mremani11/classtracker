# Build plan: from today's code to the Tendance design

_Written 21 Dec 2026 against `main` at 864d518. Most stages are built. What's built, decided and still to do is kept in [the log](log/README.md)._

The code on `main` works, but it was built for an older idea: location first, one group per person, standard iOS look. This file lists what has to change and the order to do it in.

- **Behaviour:** `docs/PRODUCT.md`
- **Look:** `docs/design/README.md`, with a picture of every screen
- **Constraints, CI and history:** `docs/HANDOFF.md` (its section 0 lists what no longer applies)
- **Sync and Firestore rules:** `docs/firebase.md`

## Rules while building

- One stage per pull request, or smaller. The app must build and be usable after each one.
- The owner has **no Mac**. Only CI can build. Every PR says what to install and what to tap on the phone.
- Keep the split that's there: rules are pure Swift in `Packages/ClassDomain` with tests, and screens never contain rules.
- **Do not change the bundle ID** (`com.classtracker.app`), the App Group, the target name or stored keys. Firebase and saved data depend on them. Only what people see becomes "Tendance".
- The repo is public according to the CI file: no keys, no personal data.
- Work on iOS 17. Use newer APIs only behind `#available`.

## Where the code disagrees with the decisions

Fix these on purpose. Following the existing code would bring back the old idea.

| Today | Decided | Where |
|---|---|---|
| Setup won't finish until location is "Always", precise, with background refresh on | Location isn't in setup at all. Setup only needs notifications, and even those can be skipped | `Features/Setup/SetupView.swift` |
| The app takes a location session at every launch | Only when the user turned location on in Settings | `TrackingEngine.bootstrap`, `App/AppDelegate.swift` |
| A red "Tracking needs a fix" banner and alerts whenever location isn't "Always" | Only if the user turned location on. Expiring signing can still warn | `Tracking/HealthCheck.swift`, `HomeTab`, `HomeView` |
| **With location never allowed, a class with no photo is never recorded.** `bootstrap` returns early, so `reconcile` never runs. Skipping looks like 100% | Every past class in the timetable gets a result, with or without location | See stage 2 |
| `reconcile` marks a class missed if the app was awake and didn't see you, and only looks back 2 days | Without location the app doesn't know: it's "Unsure", asks "Were you there?", and is missed after 24 h | `TrackingEngine.reconcile` |
| The Verified seal needs a photo **and** location | An in-class photo alone earns "Verified ✓" | `SessionSummary.hasVerifiedSeal` and its tests |
| Reminder at 10 minutes in: "Not seeing you in BIO", with an "I'm here" button that checks you in | At class start: "BIO 201 is on. Take a photo so it counts". Tapping opens the camera | `Tracking/BackupReminders.swift` |
| The random photo nudge needs an arrival from location | Replaced by the class-start reminder | `Photos/PhotoNudge.swift` |
| One circle per phone | Several Crews per person | `SyncProvider`, `CircleStore`, `CircleService` |
| `CircleService.leave` and words like "circle" and "Agreement" on screen | "Crew" and "the bet" on screen. Code names can stay | `Features/`, `CircleNames` |
| Tabs: Home, Feed, Timetable, Photos, Settings | Home, Crew, Me; photos open full screen from Home | `Features/Shell/MainTabView.swift` |
| System colours, SF font, teal, indigo and green tints | The tokens in the design README | Everywhere in `Features/` |

## What can be kept

Scoring, streaks, most badges, comments (one per person, 10 words, one reply), reactions, the bet's signing rules, cancellations and votes, recaps, the gap line, photo compression, private archive, Firebase sync and the 48 h challenge rule already exist and are tested. Most of them need a new screen, not new rules.

## Stages

### 1. Look and name
- Add the colour tokens (light and dark), the four fonts and shared parts: tab bar, primary button, photo header, avatar, calendar square, paper.
- App icon from `docs/design/brand/`. Display name, permission texts, notifications and invite text say Tendance.
- **Done when** the app builds with the new icon, name, colours and fonts on the existing screens, in light and dark, and with the largest text size.

### 2. Photo first, location optional
- Remove location from setup. Add the Location line in Settings, off by default, with the screen in the mockup. Turning it on asks for permission then.
- People who already have location working keep it on after updating.
- Produce a result for **every past class in the timetable** without needing location: a photo means attended, otherwise Unsure, and Missed 24 h after class. Do this from the timetable each time the app opens, back to the last time it ran, never before the class was added.
- Verified = in-class photo.
- Class-start reminder that opens the camera. Keep within iOS's limit of 64 pending notifications.
- **Tests:** location never allowed + no photo → Unsure → Missed after 24 h; app not opened for a week; photo only → attended and Verified; a class added mid-week creates no past misses.
- **Done when** a phone with location denied shows no red banners, and a skipped class ends up missed.

### 3. Several Crews
Do this before the new Home: most screens depend on it.
- Join up to several Crews; keep the existing one when updating. Decide how listeners are kept so 10 Crews don't cost 10 times the reads (see the free limits in `firebase.md`).
- My attendance goes to **all** my Crews. A photo goes to the Crews I pick.
- **Watch out:** today `photoID` being present is what counts a class as attended. A Crew that didn't get the photo must still see that I went, without a broken photo link. Send a separate "has class photo" fact.
- Profile pictures (none exist today): from the camera or library, small, shared with my Crews. The "in-app camera only" rule is for class photos, not this.
- **Done when** two phones share two Crews, and a photo sent to one Crew shows only "went" in the other.

### 4. The three tabs
- **Home, Crew, Me**, and the photos and their comments full screen (D66), from the pictures, using the fake data mode first. Extend the fake data to two Crews, and to ten for the long list.
- Stories go person by person, unseen first, and remember what's been seen on this phone.
- Timetable and Settings move under Me. The debug and test screens stay reachable from Settings in test builds.
- **Done when** each screen matches its picture side by side in light and dark, and works with VoiceOver and Reduce Motion.

### 5. Camera
- Back photo with a selfie in the corner. Use both cameras at once where the phone allows it, otherwise take them one after the other.
- Store both, so the selfie can stay a separate rounded inset. Firestore documents allow 150 KB per photo today; keep the total small.
- Caption typed on the photo, then the Crew choice: buttons for up to two Crews, a tick list from three.

### 6. "Were you there?" and friends confirming
New: nothing for this exists.
- Ask a friend → they see a card on Home → "Yes, saw them" counts the class and shows "Ria saw you". "Not sure" lets you ask someone else. A note also counts it, as today.
- A confirmation needs its own record that only the asked friend can answer, and new Firestore rules. The 24 h limit still applies.
- **Tests:** can't confirm yourself; only the person asked can answer; a late answer doesn't count.

### 7. Timetable
- **Every 2 weeks**, **exact days**, and **"Not on this week"** (doesn't count either way, and the Crew sees it was changed). Today only weekly classes exist.
- Import from a **screenshot** with Apple's on-device text recognition; nothing is uploaded. Always show the "We found 5 classes" check screen before saving.
- Import from **calendars** through iOS calendar access, which also covers Google and Outlook accounts already on the iPhone. This is simpler than separate sign-ins, so do it first. The Google and Outlook rows can explain how to add the account.

### 8. The bet, weekly recap, badges
- Bet on paper with a finger signature (stored as strokes or a small image; today only the date is stored).
- Weekly reel, winner and weekly page. The recap data already exists.
- Badge shelf, wear up to 3 on the profile picture, put a new badge on the photo that earned it. Missing badges: Early bird, Full month, Photo streak, Full house.

### 9. Field trips
New: nothing for this exists.
- Pick days and a reason. Those classes **count as missed**.
- The camera works all day on those days. Photos carry the trip label, are never Verified and never count as attending.
- For Sick, Family and Rather not say, the Crew sees only that you're away. **Don't send the reason at all.**

### 10. Yearbook and widgets
- Yearbook at the end of a semester. Weekly pages have to be saved as they happen, because the feed is wiped.
- Widgets: latest photo, who made it today, your rank. They need a widget extension and shared storage. **Test early whether this survives free sideloading:** SideStore may change the App Group, and extensions use up app IDs.
- The Lock Screen card as drawn needs push to start on its own. Until the paid developer account, use a normal notification with the same words.

### 11. Welcome, invite and join
Designed: see "Welcome, invite and join" in `docs/design/README.md`. Needs stage 3 (several Crews, profile pictures).

_Built: everything that works with the Firestore rules of 24 Dec 2026. **Still to do, with new rules:** the
invite screen (who saved you a seat, the Crew and its people), the limit of 30 with "Every seat is taken", and
links instead of the code._
- Replaces the setup screen and the "Your circle" create and join screens. Notifications are asked for after the timetable is added, not at the start.
- **One link for everyone.** The person inviting never types a friend's name.
- **The invite must work before you're a member.** Today someone with a code can only read the group ID and who created it. To show "Jo saved you a seat, 5 friends in Lab Rats", the invite needs a small preview: Crew name, who invited you, and how many people are in it. Friends' pictures are only visible to people holding the code. Never put any of this in the public link preview: the message card shows only the mark and "Jo saved you a seat".
- `createdBy` is who made the Crew, not who sent the invite. Any member can invite, so the link has to say who sent it.
- **Limit: 30 people per Crew** (proposed). There is no limit today. Enforce it when joining, including two people taking the last seat at once.
- **Links that open the app** need the paid developer account and a web page. Until then, share text with the code: "Jo saved you a seat in Lab Rats. Open Tendance and type K7M 4QX". Codes keep the current 6 characters.
- Installing the app loses the link, so the welcome screen must always offer "I have a code". Offer to paste it; don't read the clipboard without a tap.
- **Tests:** wrong code; full Crew; already a member; joining while offline; leaving and coming back.
- **Done when** a friend goes from the message to "You're in" on their own phone without help.

## Defaults to use where the owner hasn't decided

Build these, and list them in the PR so the owner can object.

| Question | Default |
|---|---|
| Field trip name | "Field trip", as drawn |
| Streak during a field trip | Pauses, as drawn |
| A Crew excusing sick days | Not built |
| "I'm here" button | Removed: the photo, a friend or a note does this |
| Badges worn at once | 3 |
| Cancellation vote in a 2-person Crew | Leave as it is |
| Monthly and season recaps | Keep the data, hide the screens until they're drawn |
| Bet changes and other system posts | Small line in Stories' first card or on Home; no design yet, so ask before inventing a screen |
| Hours and minutes in class | Keep the data, don't show them. They never break a tie (owner's decision, December 2026) |

Ask the owner before: adding any paid service, changing how scoring works, deleting saved data, or sending anything new off the phone.

## After Firestore rules change

`firebase/firestore.rules` is not deployed by CI. The owner pastes it into the Firebase console by hand (`docs/firebase.md`, step 5). Say so clearly in every PR that touches it, and make sure an old app version doesn't break in between.
