# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 31 Dec 2026.

## Goal

Songs people know can be found, also by artist (D71), and the song page has no Earlier and Later buttons (D70): #73. Then one new app file for the owner, with step two of the calmer app (#72, merged) in it.

Friends get `Tendance-Dec-30.ipa` before the 4 January recap, unless the owner wants otherwise.

## Running Chairs

- App: one small fix on #73 (the Search key must not stop a playing preview). Quality's second look at `212d1c7`: ready once a run has passed.

## Open pull requests

- #73, head `212d1c7`, with Quality's findings fixed and `main` merged in. No check has run on it: GitHub refuses to start any (see the questions).

## Next step

1. Quality's second look at #73, green checks, merge, app file from `main`. Say what's new from #72 too, with the choices below.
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

- Songs from Apple's song search only: it knows a small part of many artists. 31 Dec, region CA: 5 songs by Nettspend, about 180 by looking up the artist. 200 results instead of 25 didn't help there.
- Made-up songs while example people are on: the song search looked broken to the owner. Fixed in #68.
- Colouring an alert's safe answer through UIKit's tint: iOS ignored it. Solved with one shared helper, `.questions`.
- Asking iOS at launch whether a location event woke the app: always empty in this kind of app. Replaced by our own check for a fresh exit.
- 30 Dec: picture runs failed on a different step each time (swipe, calendar question, photo picker), and a unit test on a fixed 0.4 s wait. The same code passed on later runs. GitHub's Macs look slow; likely the cause, not proven for every step. #69 repaired the first two, P35 is the rest.
- Picture test for #56: once the app never settled for 35 minutes. Cause unknown, not seen since. If it returns, suspect the app.

## Questions for the owner

- **Blocks everything:** the repo went private on 31 Dec and the free test time is used up. Make it public again (free, recommended) or pay (about 90 Mac minutes, $6, for each full test)? Until then nothing is compiled, tested or made into an app file; `main` with #72 has no Build either.
- To choose, about step two: is the corner button on Home fine (D67), is it fine that badges wait until Wednesday behind an unopened recap (D68), and the wording of step two's new texts.
