# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 31 Dec 2026.

## Goal

`Tendance-Dec-30.ipa` on every Crew phone before the 4 January recap. It replaces the file of 29 December and is that app plus the real song search (#68, D57, D58).

## Running Chairs

- **Design Chair**, started 31 Dec: P36, the calmer app, step two (D66). Works in its own checkout, pushes to `claude/funny-davinci-oh6i9z`, opens one pull request. After it: Quality's review, green checks, merge.

## Open pull requests

- None after #71, the calmer app, step one (D60 to D65). All seven checks passed on `993110b`, the last commit with code; Quality: ready. The commit after it only changes this log. New app file: `ClassTracker-ipa` of build run 52912629677.

## Next step

1. The owner tries the new file: real songs first, then the rest of the phone checklist of 29 December. Faults they report: one Chair per area.
2. P36, step two, is being built (D66). P37, step three, waits for the owner's yes after that. Friends stay on the 30 December file until after the 4 January recap, unless the owner wants otherwise.
3. Small round: light-phone picture of the withdraw and decline questions on the bet page ("Not now" may be hard to read; `ProposalCard.swift:78`, `BetPaper.swift:149`), P30, P33, P34, P35, P38 to P40.
4. After that, no extras until four weeks of real use (D47).

## Only a real phone can show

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

- None that block the work.
