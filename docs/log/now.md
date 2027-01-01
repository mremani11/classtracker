# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 1 Jan 2027.

## Goal

Songs people know can be found, also by artist (D71), and the song page has no Earlier and Later buttons (D70): #73. Then one new app file for the owner, with step two of the calmer app (#72, merged) in it.

Friends get `Tendance-Dec-30.ipa` before the 4 January recap, unless the owner wants otherwise.

## Running Chairs

- Quality: checks the fix on #75, a season agreed right after signing must stay. The Data Chair handed it in and is done.

## Open pull requests

- #73, head `17f3f68`, with `main` merged in. Quality found `212d1c7` ready once a run has passed; the VP read the small Search key fix after it. Everything passed so far except the dark pictures (the simulator didn't answer, not the app): restarted on 1 Jan. Song pictures looked at, right.
- #74, head `f76b71e`: nightly run only while public and when `main` is new; app downloads only from `main`, kept 1 day. Read by the VP, fine; the two-phone test ran out of time and was restarted. Merge before the repo goes private, then see that `main`'s Build has the config and the download.
- #75, head `627d6d9`, based on #73, so merge that first: codes that can change and tidier Firestore rules (D72). Quality: rules fine, one app fix needed; it is in, read by the VP, and being checked. Pictures looked at on `8bdaa5a`, right. `testAMonday` failed once in the unit tests, also there: if it fails again it's real. The owner pastes `firebase/firestore.rules` once, before the new app.

## Next step

1. When the checks on #73 pass: look at the song pictures, merge, app file from `main`. Say what's new from #72 too, with the choices below. Then make the repo private again: the owner doesn't want it seen yet. Then merge the log branch `t3/log-songs-by-artist` with the features line for #73.
2. P37, step three of the calmer app, waits for the owner's yes.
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

- To choose, about step two: is the corner button on Home fine (D67), is it fine that badges wait until Wednesday behind an unopened recap (D68), and the wording of step two's new texts.
