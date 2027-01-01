# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 1 Jan 2027.

## Goal

`Tendance-Dec-30.ipa` on every Crew phone before the 4 January recap. It replaces the file of 29 December and is that app plus the real song search (#68, D57, D58).

## Running Chairs

P37, step three of the calmer app (D75), on `claude/funny-davinci-oh6i9z`, one pull request:
- App Chair: both halves are in #76 (89e1c64). The review's fixes are commit 12a8f0f, merged locally and NOT pushed: a push would cancel the Mac jobs running on 89e1c64. Push once, with the fixes for whatever those jobs show.
- Quality Chair: reviewed 89e1c64 and 12a8f0f: good to merge once every check is green. Likeliest to wobble: the tour's second "Set the day" straight after Undo.
- New key `alerts.asked`. Home asks for invites only once there are classes. About 20 new texts from Design, each with two alternatives, to show the owner.

## Open pull requests

Three from the owner's other session, with their own notes on `t3/log-songs-by-artist`. Not touched from here:
- #73 songs by artist, #74 less Mac time, #75 Crew codes and new Firestore rules (built on #73).
- That log branch uses D70 to D73, so here D74 and D75 follow. Both branches rewrite `now.md`: merge by hand.
- The repo goes private once #73 is merged, and Mac tests are then not free (D73 there). Step three's checks need it public.

## Next step

1. Both hand-backs, then the Quality Chair's review, green checks, merge, app file.
2. The owner has the app file of step two (build run 53035227258). Friends stay on the 30 December file until after the 4 January recap.
3. Small round: light-phone picture of the withdraw and decline questions on the bet page ("Not now" may be hard to read; `ProposalCard.swift:78`, `BetPaper.swift:149`), P30, P33, P34, P35, P38 to P41.
4. After that, no extras until four weeks of real use (D47).

## Only a real phone can show

- Step two: the feel of page swipes and of dragging photos down, VoiceOver after photos close, song sound with the silent switch, tapping an alert while photos or the camera are open, a real Sunday to Monday on a slow connection, updating with real badges.
- Calmer app: camera from Home's button, VoiceOver order, Reduce Motion, tab swipes on a busy phone, pulling the Crew list, the signing line with notifications off, updating with real data, a photo that arrives while empty Stories are open.
- Real songs: search, sound, covers, the Apple Music link. The automatic tests use made-up songs.
- Alerts arriving on time, location over a whole locked class, sending in the background.
- P31: leaving the building completes a class after iOS closed the app.

## Tried and failed

- Made-up songs while example people are on: the song search looked broken to the owner. Fixed in #68.
- Colouring an alert's safe answer through UIKit's tint: iOS ignored it. Solved with one shared helper, `.questions`.
- Asking iOS at launch whether a location event woke the app: always empty in this kind of app. Replaced by our own check for a fresh exit.
- 30 Dec: picture runs failed on a different step each time (swipe, calendar question, photo picker), and a unit test on a fixed 0.4 s wait. The same code passed on later runs. GitHub's Macs look slow; likely the cause, not proven for every step. #69 repaired the first two, P35 is the rest.
- Picture test for #56: once the app never settled for 35 minutes. Cause unknown, not seen since. If it returns, suspect the app.

## Questions for the owner

- None that block the work. Still open: is the corner button on Home fine (D67), and is it fine that badges wait until Wednesday behind an unopened recap (D68).
