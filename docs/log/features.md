# Features

What's in the app. How the log is kept: [README](README.md). Behaviour in detail: [PRODUCT.md](../PRODUCT.md).

## Being built now

Nothing at the moment.

## Built

| Area | Feature | Date | PR |
|---|---|---|---|
| **Counting** | Results for every class, with or without location; "Were you there?" within 24 h | 2026-12-22 | #15 |
| | Weekly, monthly and season scores, streaks, half-attended rule | 2026-12-20 | #2, #7 |
| | "Not on this week" | 2026-12-22 | #19, #22 |
| | Cancelled class, challenge and vote | 2026-12-21 | #10 |
| | Optional location tracking, off by default | 2026-12-22 | #1, #15 |
| | Test classes don't count | 2026-12-26 | #30, #44 |
| | Fair scoring: same % is the same place, no classes means sitting out, nobody on the hook in a perfect week, notes and "off" on the Board. Weeks ended by 28 December 2026 keep the old rules | 2026-12-28 | #54 |
| | A photo counts the class at once, in every Crew | 2026-12-28 | #58 |
| | "Not counted" when a result isn't known, instead of Missed | 2026-12-28 | #56 |
| | Honest location: Missed only after watching the whole class, no coordinates in the log | 2026-12-28 | #53 |
| | Exact missing results: phones share how many classes there are on each of the next 35 days, and a class nobody hears about counts as missed after 24 hours | 2026-12-29 | #61 |
| | Sitting out of the bet after 35 days without the app, with the reason on screen | 2026-12-29 | #61 |
| | A class the app never finished tracking gets its result; leaving the building can complete it | 2026-12-29 | #65 |
| **Camera** | In-app camera with a selfie in the corner, caption, choice of Crews | 2026-12-22 | #5, #21 |
| | Sharper photos, tap to focus, no Snap button once there's a photo | 2026-12-24 | #36 |
| | Post a photo later, until Sunday | 2026-12-25 | #40 |
| | Delete a posted photo | 2026-12-24 | #32 |
| **Crews** | Join with a code, several Crews, profile pictures | 2026-12-22 | #8, #17 |
| | Welcome and joining screens | 2026-12-24 | #34 |
| | Clear errors and a retry when a Crew action fails | 2026-12-24 | #37 |
| | Leaving asks whether your things there are deleted or kept; whoever made a Crew can remove someone, who is told | 2026-12-29 | #61 |
| | A Crew's invite code can be changed, and changes by itself when someone is removed (D72) | 2027-01-01 | #75 |
| | Changes to the bet and seasons are checked by every phone (D76) | 2027-01-01 | #75 |
| **Social** | Stories, reactions, comments of 10 words, report a comment (the report reaches nobody yet) | 2026-12-22 | #12, #24 |
| | A photo you only swiped past stays new | 2026-12-29 | #63 |
| | Friend page | 2026-12-22 | #10, #24 |
| **Board and bet** | Board with you against the person next to you | 2026-12-22 | #24 |
| | The bet on paper, signed with a finger, weekly renewal | 2026-12-22 | #13, #23 |
| **Recap** | Weekly reel, winner, weekly page | 2026-12-22 | #23 |
| | Yearbook at the end of a semester | 2026-12-24 | #33 |
| **Songs** | Song on a photo: search, choose the part, hear it in Stories and on Home | 2026-12-28 | #48, #49, #51 |
| | The search always finds real songs, also before you are in a Crew; marked copies come last | 2026-12-30 | #68 |
| | Songs are found by artist too, also little-known ones; the part is chosen by dragging only (D70, D71) | 2027-01-01 | #73 |
| **First day** | Empty Home shows one next step; badges, yearbook and season wait until they are useful; test screens hidden | 2026-12-28 | #55 |
| **Badges** | Badge shelf, wear up to 3, put one on a photo | 2026-12-22 | #23 |
| | Earn the same badge again, with a count | 2026-12-26 | #42 |
| | A badge that was put aside just as it came up comes back in the same opening, once nothing else is on screen; it also makes way for Stories that were open first | 2027-01-02 | #78 |
| **Timetable** | Import from a screenshot or calendars; every 2 weeks; exact days | 2026-12-22 | #22 |
| | Another time on some days; clearer Google Calendar help | 2026-12-24 | #38 |
| | Breaks by dates: classes are off, streaks wait | 2026-12-28 | #56 |
| | Importing changed times keeps the class's history | 2026-12-26 | #43 |
| **Reminders** | When a class starts, up to 7 days ahead | 2026-12-22 | #15 |
| | More alerts that call people back, set further ahead | 2026-12-28 | #56 |
| **Navigation** | Swipe through Home, Stories, Board and Me; Crews change in place | 2026-12-26 | #39, #45 |
| **Look** | Name, icon, colours, fonts, light and dark | 2026-12-22 | #14 |
| | Calmer app, step one: Home shows one Crew, one headline, one picture and one line; a waiting question takes the line until it is answered. A list of Crews replaces the cards and the Board swipe. The Board is one list with the bet as a note; details are on a friend's page and Me (D60 to D64) | 2026-12-31 | #71 |
| | Stories of a Crew without photos name that Crew and lead to the one that has yours; empty Stories fill up when a photo arrives (D65) | 2026-12-31 | #71 |
| | Three tabs with words (Home, Crew, Me); photos open full screen from Home; Sunday's messages one at a time (D66 to D69) | 2026-12-31 | #72 |
| | Design tidy-up: Board faces, smaller vote card, one class card on Me, seasons only in Settings, one back arrow, readable disabled buttons, red only for the answer that deletes or removes | 2026-12-29 | #63 |
| **Safety of data** | Unreadable saved data is never taken for empty | 2026-12-24 | #30, #31 |
| | Shared photos leave the server after the week's recap; everything on the phone stays | 2026-12-29 | #61 |
| | The Firestore rules give everything a type and a size; pictures from a Crew are shrunk while opening; test classes never reach a Crew (D72) | 2027-01-01 | #75 |
| **Testing** | Two simulated phones, pictures of every screen, update over the old version | 2026-12-23 | #18, #41, #46, #50, #57. Light and dark pictures run separately since #56 |
| **Calmer app, step three** | First start in two pages: your name with a code or a new Crew, then your classes. The picture is in Settings, and Home asks for invites only once there are classes (P37, D75, D78) | 2027-01-01 | #76 |
| | The iPhone asks about alerts once, after the first photo was sent. If something else opens in that moment it comes later, and only a button or a swipe counts as an answer. It comes again if iOS refused to show it or threw its screen away (P37, D78) | 2027-01-01 | #76 |
| | Checking a timetable: one question at a time, only where the app isn't sure. All classes are in a list below, nothing is saved while a question is open, and every answer can be undone (P37) | 2027-01-01 | #76 |
| | A class found without a day is asked about. Before, it disappeared without a word | 2027-01-01 | #76 |
| | Settings has five rows and "More". Songs are switched there; everything about a Crew, its season too, is on "Your Crews" (P37) | 2027-01-01 | #76 |
| | Fixed: a new badge could stay away until the app was opened again (#78) | 2027-01-01 | #76 |

## Removed or dropped

| Feature | Date | Why |
|---|---|---|
| Gym mode | 2026-12-21 | D10 |
| Missed classes posted by themselves | 2026-12-21 | D9 |
| Built-in music loops | 2026-12-28 | Never built; real songs instead, D24 |
| "I'm here" button | 2026-12-22 | The photo or a note does this |
