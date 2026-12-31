# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 31 Dec 2026.

## Goal

Songs people know can be found, also by artist (D66), and the song page loses its Earlier and Later buttons (D67). Then a new app file for the owner.

The owner has `Tendance-Dec-31.ipa`: main at `d3bd05c`, with the calmer app, step one (#71). Friends get `Tendance-Dec-30.ipa` before the 4 January recap, unless the owner chooses otherwise.

## Running Chairs

- App: song search by artist, and the two buttons.

## Open pull requests

None yet.

## Next step

1. Quality reviews the App Chair's pull request, then merge and make the app file. The owner goes on with the phone checklist.
2. The owner uses step one of the calmer app for a week, then decides about P36 (D64). Friends stay on the 30 December file until after the 4 January recap, unless the owner wants otherwise.
3. Small round: light-phone picture of the withdraw and decline questions on the bet page ("Not now" may be hard to read; `ProposalCard.swift:78`, `BetPaper.swift:149`), P30, P33, P34, P35, P38 to P40.
4. After that, no extras until four weeks of real use (D47).

## Only a real phone can show

- Calmer app: camera from Home's button, VoiceOver order, Reduce Motion, tab swipes on a busy phone, pulling the Crew list, the signing line with notifications off, updating with real data, a photo that arrives while empty Stories are open.
- Real songs: search, sound, covers, the Apple Music link. The automatic tests use made-up songs.
- Alerts arriving on time, location over a whole locked class, sending in the background.
- P31: leaving the building completes a class after iOS closed the app.

## Tried and failed

- Song search with 25 results of Apple's song search only: it knows a small part of many artists. Measured 31 Dec, region CA: Nettspend 5 songs by search, about 180 by looking up the artist; asking for 200 results didn't help there.
- Made-up songs while example people are on: the song search looked broken to the owner. Fixed in #68.
- Colouring an alert's safe answer through UIKit's tint: iOS ignored it. Solved with one shared helper, `.questions`.
- Asking iOS at launch whether a location event woke the app: always empty in this kind of app. Replaced by our own check for a fresh exit.
- 30 Dec: picture runs failed on a different step each time (swipe, calendar question, photo picker), and a unit test on a fixed 0.4 s wait. The same code passed on later runs. GitHub's Macs look slow; likely the cause, not proven for every step. #69 repaired the first two, P35 is the rest.
- Picture test for #56: once the app never settled for 35 minutes. Cause unknown, not seen since. If it returns, suspect the app.

## Questions for the owner

- None that block the work.
