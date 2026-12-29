# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 29 Dec 2026.

## Goal

One new app file with everything decided on 28 December, on every Crew phone before the 4 January recap.

## Running Chairs

None. Last hand-backs, all 29 Dec:

- Design (#63): tidy-up done.
- Quality (#63): "merge when green", at `dc8b594`.

## Open pull requests

- [#63](https://github.com/mremani11/classtracker/pull/63) design tidy-up (D46, P1, P2, P28), head `dc8b594`. Reviewed. Package tests pass; app tests, two phones, update test, pictures and app file still running.

Merged on 29 Dec: #61 (exact counts, photo clean-up, leaving and removing), #65 (unfinished classes).

## Next step

1. #63: when checks finish, confirm the alert colour test and "Two phones" are green. Look at the pictures: alerts, remove, leave, removed notice, photo delete, missed class without an answer, sitting out on the Board, dark mode. Then merge.
2. Take `ClassTracker-ipa` from that build. Check that merged `main` equals the tested code, and that the bundle ID and Firebase settings match the last file. Give it to the owner with a short phone checklist.
3. Log pull request: move D40–D46 to Built in `features.md`, clear what's fixed from `planned.md`, add the smaller rules from the #61, #63 and #65 hand-backs.
4. Small round: "Not now" in the withdraw and decline questions on the bet page may be hard to read on a light phone. Get one picture, fix if wrong. Then P30.
5. After that, no extras until four weeks of real use (D47).

## Tried and failed

- Colouring an alert's safe answer through UIKit's tint: iOS ignored it and the test failed on `15a7b2a`. Now one shared alert helper, not yet proven by a run. If it fails too, drop the colour and its test.
- "Two phones" on `15a7b2a`: the simulator timed out. No app fault found. If it happens again, look closer.
- Asking iOS at launch whether a location event woke the app: always empty in this kind of app. Replaced in #65 by our own check for a fresh exit. Only a real phone can prove it.
- Picture test for #56: once the app never settled for 35 minutes. Cause unknown, not seen since. If it returns, suspect the app.

## Questions for the owner

- None that block the work.
