# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 2 Jan 2027.

## Goal

One new app file for the owner, from `main` at `e835009`: songs by artist (#73), codes that can change and tidier Firestore rules (#75). Then the repo goes private again.

Friends stay on `Tendance-Dec-30.ipa` until after the 4 January recap, unless the owner wants otherwise.

## Running Chairs

P37, step three of the calmer app (D75), all in #76 on `claude/funny-davinci-oh6i9z`:
- On 83708c7 886 of 887 unit tests passed, #78's badge fix too. `testOneThatNeverAppearedComesLater` failed at "after all". Its pictures and two-phone jobs were cancelled by the next push; they passed on 6d62694.
- Now in: the App Chair's new alerts question, shown through UIKit (5603c3e, b8610d0). Never compiled before this push. Quality said yes to 5603c3e; b8610d0 closes its two gaps and is being reviewed.
- Full run on this head. Then merge.
- Nobody has looked at the pictures: GitHub's file storage is blocked from the cloud session.
- About 20 new texts, each with two alternatives, to show the owner.

## Open pull requests

- #76, and #78 (another session's). Next free decision is D79, next plan P47.

## Next step

1. `main`'s Build (run 53197180832): see that it says `Firebase config: included` and offers the app (kept 1 day), check it, save it as `Tendance-Jan-1.ipa`.
2. The owner pastes `firebase/firestore.rules` first, then installs the app. Old versions keep working with the new rules (tested).
3. Delete the two older app downloads, from the builds of #73 and #75.
4. #76: green checks, merge, app file. When it needs no more tests: make the repo private.
5. See the first nights of the new nightly: runs when `main` is new, skips a second night on the same commit.
6. Small round: light-phone picture of the withdraw and decline questions on the bet page ("Not now" may be hard to read; `ProposalCard.swift:78`, `BetPaper.swift:149`), P30, P33, P34, P35, P38 to P43.
7. After that, no extras until four weeks of real use (D47).

## Only a real phone can show

- Step two: the feel of page swipes and of dragging photos down, VoiceOver after photos close, song sound with the silent switch, tapping an alert while photos or the camera are open, a real Sunday to Monday on a slow connection, updating with real badges.
- Calmer app: camera from Home's button, VoiceOver order, Reduce Motion, tab swipes on a busy phone, pulling the Crew list, the signing line with notifications off, updating with real data, a photo that arrives while empty Stories are open.
- Changing a Crew's code, and joining with the new one.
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
- Dark pictures of #73 failed twice: the simulator didn't answer, then a tap on a cancelled class on Me did nothing on a very busy Mac (load 120). The same code passed in #75. If that tap fails again, suspect the app.
- The alerts question as a SwiftUI `.sheet`: after iOS refused it once, it didn't come back when its state was switched off and on (job 164831803461). Exact reason unknown. Now shown through UIKit, a new sheet for each try.

## Questions for the owner

- About step two: is the corner button on Home fine (D67), and is it fine that badges wait until Wednesday behind an unopened recap (D68).
