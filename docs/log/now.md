# Now

Where the work stands. The VP overwrites this file, never adds to it. 60 lines at most.
Lasting things belong in the other log files. Updated: 29 Dec 2026, evening.

## Goal

Everything decided on 28 December on every Crew phone before the 4 January recap. It is built and merged; now it has to be installed and tried.

## Running Chairs

None.

## Open pull requests

None. Merged on 29 Dec: #61, #65, #63. All checks green, pictures looked at in light and dark.

## Next step

1. Owner installs `Tendance-Dec-29.ipa` (built from `dc8b594`, same app code as `main`) and goes through the phone checklist. The Crew updates before 4 January.
2. Faults the owner reports: one Chair per area.
3. Small round: get a light-phone picture of the withdraw and decline questions on the bet page ("Not now" may be hard to read), fix if wrong. Together with P30 and P33.
4. After that, no extras until four weeks of real use (D47).

## Only a real phone can show

- Songs, alerts arriving on time, location over a whole locked class, sending in the background.
- P31: leaving the building completes a class after iOS closed the app.

## Tried and failed

- Colouring an alert's safe answer through UIKit's tint: iOS ignored it. Solved with one shared helper, `.questions`, proven by a test and by pictures.
- Asking iOS at launch whether a location event woke the app: always empty in this kind of app. Replaced by our own check for a fresh exit.
- "Two phones" timed out once in the simulator on `15a7b2a`; passed on the next run. No app fault found.
- Picture test for #56: once the app never settled for 35 minutes. Cause unknown, not seen since. If it returns, suspect the app.

## Questions for the owner

- None that block the work.
