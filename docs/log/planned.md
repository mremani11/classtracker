# Planned, not built

In the order we'd do it. When something starts, it moves to "Being built now" in [features.md](features.md). How the log is kept: [README](README.md).

**Size:** S is a small change, M is one normal round (build, review, test), L is several rounds.

## Next

| # | What | Why | Size | Waiting for |
|---|---|---|---|---|
| P1 | Tidy the design: faces visible on the Board, a smaller vote card on Home, season settings off the bet page, readable disabled buttons, one back button, one set of badge drawings, "Were you there?" pointing at the right class, the same card for every class on Me | Design audit | M | Owner's go; fair bet and first day to merge (same screens) |
| P2 | Stories swiped past aren't marked as seen | A photo is used up without being looked at | S | Owner's go; songs to merge |
| P3 | "You can miss 2 more" per course, only for yourself | Useful without a Crew | M | Owner's go and a design |
| P25 | Exact missing results: someone who stays off the app no longer looks perfect | D29, D37 | M | Owner's yes to sharing daily class counts; one Firestore rule. Designed |
| P26 | Stop sending minutes in class to friends' phones: nothing shows or scores them any more | Privacy | S | Everyone on the new version |
| P27 | Shorter setup: ask for the picture later, reminders at the end of the import, invite after adding classes | First-day work | M | Owner's go |
| P4 | Small known faults, below | | S | A free Chair |

## Before people you don't know use it

| # | What | Size | Waiting for |
|---|---|---|---|
| P5 | Delete your things when you leave a Crew, and correct what the leave message says | M | Owner: see open questions |
| P6 | Remove someone from a Crew, and change its code | M | Owner; new Firestore rules |
| P7 | Reports that reach someone, blocking, reporting a photo, hiding a comment on your photo | M | A design; new Firestore rules |
| P8 | Tighter limits in the Firestore rules | M | New Firestore rules |
| P9 | Shared photos deleted after their week | S | Owner: deletes saved data |
| P10 | Privacy page in plain words | S | |
| P11 | Apple's official badge next to a song, or no sound, for the App Store | S | Needed only for the App Store |

## Later

| # | What | Size | Waiting for |
|---|---|---|---|
| P12 | A friend confirms you were there | M | New Firestore rules. Designed |
| P13 | Field trips | L | New Firestore rules. Designed, D6 |
| P14 | A streak or goal the whole Crew shares | M | A design; after the four weeks |
| P15 | Invite shows who saved your seat and who's in the Crew; limit of 30 people | M | New Firestore rules. Designed |
| P16 | Notes from friends in the yearbook | M | New Firestore rules |
| P17 | Monthly recap | M | A design |
| P18 | Badge counts and history kept on a new phone | M | An idea for how, without accounts |
| P19 | Bigger Community circles | L | Crews to work first |

## Needs the $99 account (no for now, D35)

| # | What |
|---|---|
| P20 | Install from a link (TestFlight), no refresh every 7 days |
| P21 | Real push: "Oscar just posted", "Vote needed" |
| P22 | Invite links that open the app |
| P23 | Widgets and the Lock Screen card (widgets could be tried without it, may not survive sideloading) |
| P24 | Sign in with Apple, so a lost phone doesn't lose the account |

## Small known faults

- Import: a new lab with the same name as a lecture that already has two times can't be kept apart.
- Import: a once-a-week class that moves weekday can keep its old day; a reading week saved as two series can lose the streak.
- First import: messages after it are incomplete.
- First setup: closing the app at one exact moment can still make two Crews.
- A season saved while the Crew is still loading stays private.
- Badges: friends never see Full term; Full houses can drop when someone leaves; Early bird follows the viewer's time zone.
- Posting: a selfie can be lost when the app closes at the exact moment of posting a photo without a song.
- Just joined and offline: Home can say you're alone in the Crew until the server answers (after #51, Data Chair).
- Songs: a "without the song" message can appear for a photo deleted moments before.
- Changing tabs may feel jerky on some phones: not confirmed.

## Ideas we said no to

- Maps of friends, public feeds, followers: not what this is.
- Alerts that make people feel guilty after a miss.
