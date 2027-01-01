# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 1 Jan 2027.

## Goal

Songs people know can be found, also by artist (D71), and the song page has no Earlier and Later buttons (D70): #73. Then one new app file for the owner. They already have step two of the calmer app (#72) from the other session.

Friends get `Tendance-Dec-30.ipa` before the 4 January recap, unless the owner wants otherwise.

## Running Chairs

- None. Quality found the fix on #75 ready (1 Jan), once its checks are green.

## Open pull requests

- #73, head `17f3f68`, with `main` merged in. Quality found `212d1c7` ready once a run has passed; the VP read the small Search key fix after it. Everything passed except the dark pictures. First the simulator didn't answer; then a tap on a cancelled class on Me did nothing (the Mac was very busy, load 120; same taps before and after worked; #73 doesn't touch Me). Restarted 1 Jan 20:20 UTC. If that tap fails again, suspect the app. Song pictures looked at, right.
- #74 is merged (1 Jan), reviewed by the Data Chair. When the nightly can't tell whether it's needed, it skips: the VP kept that, as test time is scarce once the repo is private. To see: `main`'s Build has the config and a 1-day download; the first night runs; a second on the same commit skips. Apps from the builds of #73 and #75 still hold the config: delete them once `main`'s app is saved. `docs/firebase.md` line 255 should say the config isn't for pull requests.
- #75, head `627d6d9`, based on #73, so merge that first: codes that can change and tidier Firestore rules (D72). Quality: rules fine, one app fix needed; it is in, and found ready by Quality at `627d6d9`. Pictures looked at on `8bdaa5a`, right. `testAMonday` failed once in the unit tests, also there: if it fails again it's real. The owner pastes `firebase/firestore.rules` once, before the new app.
- #76, step three of the calmer app, from the owner's other session, which reviews and merges it. It uses D74 and D75, so next free here: D76. It conflicts with #75 in `ScreenTourTests.swift`: whoever merges second solves it. Both log branches rewrite `now.md`: merge by hand.

## Next step

1. When the checks on #73 pass: look at the song pictures, merge, app file from `main`. Then make the repo private again, as the owner doesn't want it seen yet, but only when #75 and #76 need no more tests. Then merge the log branch `t3/log-songs-by-artist` with the features line for #73.
2. P37, step three of the calmer app, is built in the other session (#76).
3. Small round: light-phone picture of the withdraw and decline questions on the bet page ("Not now" may be hard to read; `ProposalCard.swift:78`, `BetPaper.swift:149`), P30, P33, P34, P35, P38 to P41.
4. After that, no extras until four weeks of real use (D47).

## Only a real phone can show

- Step two: the feel of page swipes and of dragging photos down, VoiceOver after photos close, song sound with the silent switch, tapping an alert while photos or the camera are open, a real Sunday to Monday on a slow connection, updating with real badges.
- Calmer app: camera from Home's button, VoiceOver order, Reduce Motion, tab swipes on a busy phone, pulling the Crew list, the signing line with notifications off, updating with real data, a photo that arrives while empty Stories are open.
- Real songs: search, sound, covers, the Apple Music link. The automatic tests use made-up songs.
- Alerts arriving on time, location over a whole locked class, sending in the background.
- P31: leaving the building completes a class after iOS closed the app.

## Tried and failed

- Private repo: the owner made it private on 31 Dec and GitHub then refused every check, since Mac test time is only free for public repos. Public again the same day, with the owner's yes.
- Songs from Apple's song search only: it knows a small part of many artists. 31 Dec, region CA: 5 songs by Nettspend, about 180 by looking up the artist. 200 results instead of 25 didn't help there.
- Made-up songs while example people are on: the song search looked broken to the owner. Fixed in #68.
- Colouring an alert's safe answer through UIKit's tint: iOS ignored it. Solved with one shared helper, `.questions`.
- Asking iOS at launch whether a location event woke the app: always empty in this kind of app. Replaced by our own check for a fresh exit.
- 30 Dec: picture runs failed on a different step each time (swipe, calendar question, photo picker), and a unit test on a fixed 0.4 s wait. The same code passed on later runs. GitHub's Macs look slow; likely the cause, not proven for every step. #69 repaired the first two, P35 is the rest.
- Picture test for #56: once the app never settled for 35 minutes. Cause unknown, not seen since. If it returns, suspect the app.

## Questions for the owner

- About step two: is the corner button on Home fine (D67), and is it fine that badges wait until Wednesday behind an unopened recap (D68).
