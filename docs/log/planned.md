# Planned, not built

In the order we'd do it. When something starts, it moves to "Being built now" in [features.md](features.md). How the log is kept: [README](README.md).

**Size:** S is a small change, M is one normal round (build, review, test), L is several rounds.

## Next

| # | What | Why | Size | Waiting for |
|---|---|---|---|---|
| P3 | "You can miss 2 more" per course, only for yourself | Useful without a Crew | M | The four weeks of D47, and a design |
| P26 | Stop sending minutes in class to friends' phones: nothing shows or scores them any more | Privacy | S | Everyone on the new version |
| P4 | Small known faults, below | | S | A free Chair |
| P30 | Write "Crew" with a capital everywhere on screen | It is mixed now, in at least 11 places | S | A free Chair |
| P31 | Try on a real phone: does leaving the building complete a class after iOS closed the app? | Only a phone can show it | S | The owner, with the app file of 29 December |
| P32 | Watch the building with Apple's newer way (`CLMonitor`): the current one is on its way out from iOS 27.3 | Keeps working | M | A free Chair |
| P33 | Old wording in `docs/HANDOFF.md` and a comment in `DueClassesAdapter.swift` about unfinished classes | They describe the old rule | S | A free Chair |
| P34 | Find out why a page swipe (then to Stories, now only between the tabs) once stopped three quarters of the way in after a swipe, as if the finger were still down: test builds write down when a drag begins and ends | Twice, in the simulator (again on 31 Dec). A safety net is in (#71); the cause in iOS is still unknown | S | The App Chair |
| P35 | Tests: after a swipe, wait for the old page to go; call a page stuck after 10 seconds, not 5, and look once more first; give fixed waits more room; perhaps fail the two-phone test on a question from iOS it doesn't expect | Slow test computers still fail good code | S | The Quality Chair |
| P38 | When a Crew's photos can't be read, say so instead of "No photos yet this week": `FirebaseSync` now hands on an empty list | Unreadable is never empty | S | The Data Chair |
| P39 | "Your photos are here" starts at your oldest photo not watched yet, not the newest | The older ones are only a tap back | S | A free Chair |
| P40 | Pictures of the new Stories card at the largest text size and on a small iPhone | Not covered yet | S | The Quality Chair |
| P41 | Say so when a photo is refused for good after posting. Now it silently goes back to "Saved on this iPhone" | Older gap, found while building P36: nobody is told | S | Wording the owner picks; the Data Chair helps |
| P42 | A class that is in the picture twice, once with days and once without, stays one class when the day is filled in | It now leaves two classes with the same name; nothing is lost | S | `joinedByDay` runs only once, at the start of the check |
| P43 | "Use this day" scrolls into view by itself when the calendar opens in the timetable check | It can sit under the "Looks right" bar | S | |
| P44 | A test on the real screens: the camera cuts a badge short, a photo is sent, the alerts question is answered, no full-screen badge, next opening the badge | Each part is tested, never together | S | The Quality Chair |
| P45 | Opening Stories puts the alerts question aside too, as it does a badge | Both can want the screen in the same moment | S | The App Chair; `AlertsMoment`, `MainTabView` |
| P46 | Test whether a full-screen badge, the weekly recap and "You're no longer in …" still come after iOS refused to show them once; fix them if not | The alerts question stayed away after one refusal. Not proven for these three | S | The App Chair; `NewBadgeView.swift:41`, `MainTabView.swift:110`, `RemovedNotice.swift:28` |
| P29 | "Breaks" row in Settings that opens the timetable | Easier to find | S | A free Chair |

## Before people you don't know use it

| # | What | Size | Waiting for |
|---|---|---|---|
| P7 | Reports that reach someone, blocking, reporting a photo, hiding a comment on your photo | M | A design; new Firestore rules |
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
| P17 | Monthly recap | M | A design. If it can be opened long after the month, absences and the 35-day silences must be kept longer |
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
- Songs: a "without the song" message can appear for a photo deleted moments before.
- Friends' phones can show a perfect week for someone whose lost result never reached the Crew.
- If a photo couldn't be saved, "Were you there?" can still come for a class that already counts.
- Importing a timetable in a far time zone can lose a single "Not on this week" mark.
- Songs: sound from another app that mixes with others goes unnoticed once a clip is loaded or playing.
- Keyboard tests: a field that needs 5 to 12 seconds for the focus passes without a warning, and a broken test log could excuse a lost focus.
- Picture tests: in one run the app never seemed to settle for 35 minutes after a comment was posted. Not seen in two later runs. If it comes back, suspect the app.
- Bet page: "Not now" in the withdraw and decline questions may be hard to read on a light phone. Not confirmed: needs a picture.
- iOS 17: the safe answer in a question may keep the old colour. Not confirmed.
- Long one-word class names can end in "…" in seven-day weeks on small phones.
- Leaving the building isn't used if iOS stops the app in the first seconds after waking it.
- "1 d 23 h left" can break over two lines, and title-bar buttons still fade when they can't be used.
- Song search: another artist's ordinary cover can stand above the original, because nothing marks it as a copy. Typing the artist too helps. Putting originals first was left out: it would be a guess.
- Song search: very slow typing can use up the 18 searches a minute; then it says so until the minute is over.
- Song search: after several quick searches in one minute, looking up the artist is skipped. A little-known song by artist and title can then be missing until the minute is over.
- Song search: "og ginobili" without its artist isn't found, because Apple doesn't return it. Signs inside a title count as a space, so "fein" doesn't find "FE!N".
- Song search: on a slow connection an artist's songs can come below the first 25. Rows on screen are never moved.
- Changing tabs may feel jerky on some phones: not confirmed.
- Tabs: a quick flick whose end iOS loses can slide back, and the swipe after a stuck one might do nothing (P34).
- The Crew list can promise another Crew's recap that isn't there, or miss one, when a class was called off in only one of the Crews.
- "Play last week's recap" can't be reached when no Crew has a photo this week and the recap has left Home.
- An empty Home that asks for your classes can also show the "Photos" button, when another Crew has photos.
- "New bet, from Monday" stays on Home for the rest of that week, also after opening it. It is what `PRODUCT.md` says; perhaps not what we want.
- A season that two people accept last at the same moment can show as open again when someone else signs the bet later, until they accept too.
- A season agreed while one phone was offline for more than a day can be dropped, if someone in the bet hadn't accepted it. It can be proposed again.
- Votes and signatures made offline are lost when they reach the server more than a week late, or when the phone's clock is over two days ahead.
- Stories that are open and empty can miss a photo from a phone whose clock is ahead, until reopened.
- Going back in the first start can leave an empty Crew behind on the server.
- At the largest text on a small phone, an error under "Paste it" could push the field out of view while the keyboard is up. Not confirmed.

## Ideas we said no to

- Maps of friends, public feeds, followers: not what this is.
- Alerts that make people feel guilty after a miss.
