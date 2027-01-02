# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 2 Jan 2027.

## Goal

The owner puts `Tendance-Jan-2.ipa` (`main` at `bec6433`: #73, #74, #75 and #78; all unit tests passed) on their phone, after pasting `firebase/firestore.rules`. Friends stay on `Tendance-Dec-30.ipa` until after the 4 January recap, unless the owner wants otherwise.

## Running Chairs

- None.

## Open pull requests

- None. #76, step three of the calmer app (D75), merged on 2 January after every check passed on `21eeb8a`. What came after that commit is log only. Next free decision is D79, next plan P47.

## Next step

1. `main`'s Build after #76: see that it says `Firebase config: included` and offers the app (kept 1 day). It is newer than `Tendance-Jan-2.ipa`; the rules are the same.
2. Show the owner where step three differs from the drawings, and its new texts with two alternatives each.
3. Wait for the owner: rules pasted, app installed, what they notice.
4. Make the repo private once no more tests are needed.
5. See the first nights of the new nightly: runs when `main` is new, skips a second night on the same commit.
6. Small round: light-phone picture of the withdraw and decline questions on the bet page ("Not now" may be hard to read; `ProposalCard.swift:78`, `BetPaper.swift:149`), P30, P33, P34, P35, P38 to P46.
7. After that, no extras until four weeks of real use (D47).

## Only a real phone can show

- Step three: the alerts question after the camera closes (tap, swipe, half swipe), real calendar and screenshot import, "Paste it" on a small phone with large text, VoiceOver on the first page, updating halfway through the old first start. Nobody has looked at its test pictures.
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
