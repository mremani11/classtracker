# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 31 Dec 2026.

## Goal

`Tendance-Dec-30.ipa` on every Crew phone before the 4 January recap. It replaces the file of 29 December and is that app plus the real song search (#68, D57, D58).

## Running Chairs

Design (fresh, 31 Dec 05:55 UTC): on #71 the two-phone test failed at phase 7-A on `982a07d`, "Can't see my photo in Stories". Phases 1 to 6 and the other six checks passed. Find the cause, app or test, and fix it.
Quality said yes to #71 at `5d623d1` from the code only; the fix needs a new look by Quality. Phase 8 hasn't run with the new Home yet.

Small points from it, for `planned.md` on merge:
- A quick flick whose end iOS loses can slide back; the swipe after a stuck one might do nothing (P34). Look for `DRAG WITHOUT AN END` in the light log: the safety net stepped in.
- The Crew list can promise another Crew's recap that isn't there, or miss one, when a class was called off in only one of the Crews.
- "New bet, from Monday" stays on Home for the rest of that week, also after opening it.

## Open pull requests

- #71, the calmer app, step one (D60 to D64, `docs/design/calm`), branch `claude/funny-davinci-oh6i9z`, checks red on the two-phone test (see above). On `486740b` four checks failed: old wording in the tests, a stuck swipe to Stories (P34, a safety net is in, cause unknown) and a test that scrolled a page that was too short. After green and Quality's yes: merge.

## Next step

1. The owner tries the new file: real songs first, then the rest of the phone checklist of 29 December. Faults they report: one Chair per area.
2. Step one of the calmer app: review, green checks, merge, new app file. The owner uses it for a week (D64). It should not replace the 30 December file before the 4 January recap unless the owner wants that.
3. Small round: light-phone picture of the withdraw and decline questions on the bet page ("Not now" may be hard to read; `ProposalCard.swift:78`, `BetPaper.swift:149`), P30, P33, P34, P35.
4. After that, no extras until four weeks of real use (D47).

## Only a real phone can show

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

- None that block the work.
