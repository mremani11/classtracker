# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 1 Jan 2027.

## Goal

The owner puts `Tendance-Jan-1.ipa` (`main` at `e835009`: #73, #74 and #75) on their phone, after pasting `firebase/firestore.rules`. Friends stay on `Tendance-Dec-30.ipa` until after the 4 January recap, unless the owner wants otherwise.

## Running Chairs

- Quality (continued): looks at the second round of #78.

## Open pull requests

- #78, from the App Chair: Head `aca5c96`. Its second round: the test for a badge making way for Stories used a width left over from the test before it, and the app had a small gap when Stories are open before the tabs are first drawn. Both fixed, 0 of 24 whole runs failed. Merge when Quality says READY and the checks are green. A badge put aside just as it came up could stay away until the app was opened again. The weak spot is real and its new test proves it (old code 10 of 10 failed, new 0 of 20), but it is probably rare on a phone: `testAMonday` failed often mostly because of its own timing (24 of 80, now 0 of 120).
- #76, step three of the calmer app, from the owner's other session, which reviews and merges it. It uses D74 and D75; here D76 and D77 are taken, so next is D78. It has to take in `main`: one conflict with #75 in `ScreenTourTests.swift`, and the log files by hand. Its alerts question (`Features/Shell/AlertsMoment.swift`) seems to have the same weak spot as #78, from reading, not tested; the owner is asked to pass that on.

## Next step

1. Merge #78 (`main`'s unit tests are red only for that), then a new app file the same day, checked. One file together with #76 if that lands soon.
2. When #76 and the badge fix need no more tests: make the repo private.
3. See the first nights of the new nightly: runs when `main` is new, skips a second night on the same commit.
4. Small round: light-phone picture of the withdraw and decline questions on the bet page ("Not now" may be hard to read; `ProposalCard.swift:78`, `BetPaper.swift:149`), P30, P33, P34, P35, P38 to P41.
5. After that, no extras until four weeks of real use (D47).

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

## Questions for the owner

- About step two: is the corner button on Home fine (D67), and is it fine that badges wait until Wednesday behind an unopened recap (D68).
