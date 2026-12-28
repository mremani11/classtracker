# Decisions

Newest first. "Owner" decided it unless the last column says otherwise. How the log is kept: [README](README.md).

| # | Date | Decision | Why, or what it replaces |
|---|---|---|---|
| D39 | 2026-12-28 | At most two "Were you there?" alerts a day, none after three unanswered in a row, and none of the new alerts during a class | VP's choice, told to the owner. The question on Me stays for every class |
| D38 | 2026-12-28 | A photo counts the class at once, for every Crew, also before class is over. Location can add minutes later, never take the class away | Friends saw the photo but not the result. Crews can now tell you're in class while it's on; told to the owner |
| D37 | 2026-12-28 | No guessing which results are missing. D29 waits for exact counts, see the open questions | The review showed the guess blames and crowns the wrong people |
| D36 | 2026-12-28 | Keep this log of decisions, features and plans, and work from it | So nothing depends on memory |
| D35 | 2026-12-28 | No $99 Apple developer account for now | Friends install with a computer and refresh every 7 days. No push, no install link, no widgets |
| D34 | 2026-12-28 | New users see things when they become useful: badges, yearbook, season. Developer screens are hidden from friends. An empty Home shows one next step | The app was a bit much at the start |
| D33 | 2026-12-28 | A break can be marked by dates, once for all classes. It doesn't count for or against you | Holidays counted as misses |
| D32 | 2026-12-28 | Alerts from the phone itself: "Were you there?" and "Your recap is ready". Class reminders reach further than 7 days | Nothing called people back |
| D31 | 2026-12-28 | The location screen must say exactly what happens, and coordinates are no longer kept in the log | The promise wasn't true |
| D30 | 2026-12-28 | "Not on this week" stays on trust, without a vote, but shows on the Board. Notes show there too | Friends can judge it themselves |
| D29 | 2026-12-28 | Someone who hasn't opened the app shows as "not in yet", not as 100% | Staying away flattered you |
| D28 | 2026-12-28 | Everyone in the bet had a perfect week: nobody is on the hook | Exception to D16: it punished the best week |
| D27 | 2026-12-28 | No classes that week: you sit out the bet | You came last without missing anything |
| D26 | 2026-12-28 | Same percentage, same rank. Minutes in class no longer break ties | Only people with location on had minutes. Replaces the tiebreak in D3 |
| D25 | 2026-12-28 | After locking the phone or leaving the app, a song waits for a tap | VP's choice, told to the owner: no sound in a quiet room |
| D24 | 2026-12-28 | Songs on photos, like the app Latent: real songs, up to 15 seconds of Apple's preview, playing on the photo | Built-in loops were dropped: "the song for this moment" is the point. **Accepted risk:** Apple allows previews only to promote its store. One switch turns the sound off |
| D23 | 2026-12-28 | Songs never start by themselves during one of your classes, over your own music, or with sound off or VoiceOver on | VP's choice, told to the owner |
| D22 | 2026-12-25 | Badges are one fixed set, each can be earned many times ("15×") | |
| D21 | 2026-12-25 | Swiping goes Home · Stories · Board · Me. In Stories only a tap changes the photo | Before, swiping skipped Stories |
| D20 | 2026-12-25 | Changing Crew on the Board looks clearly different from changing page. Highlights move with the finger everywhere | |
| D19 | 2026-12-24 | Home shows percentages next to both pictures ("11% behind Jo") | It used to count classes |
| D18 | 2026-12-24 | Every action answers with a message, a haptic or a visible wait | |
| D17 | 2026-12-24 | President, VP, four Chairs, workers. The owner talks only to the VP. The VP reviews and merges when checks are green | [CLAUDE.md](../../CLAUDE.md) |
| D16 | 2026-12-22 | If everyone in the bet ties, it's on everyone. The app never says "pays" | The bet can be anything. Exception: D28 |
| D15 | 2026-12-22 | Perfect week means all your classes together, not one course | |
| D14 | 2026-12-24 | Test classes don't count by default | |
| D13 | 2026-12-21 | A photo in class is how a class counts, and enough for "Verified" | Replaces location first |
| D12 | 2026-12-21 | Location is optional, off by default and not part of setup | |
| D11 | 2026-12-21 | The app is called Tendance. Groups are Crews, and you can be in several | Bundle ID and stored keys keep the old name |
| D10 | 2026-12-21 | Gym mode is cut: school only | |
| D9 | 2026-12-21 | Missed classes are never posted | They used to post by themselves |
| D8 | 2026-12-21 | The bet is optional and only for those who sign. Changes start the next Monday and need everyone in it | |
| D7 | 2026-12-21 | One comment per person per photo, 10 words, one reply from the photographer | "Make every word count" |
| D6 | 2026-12-21 | A field trip counts as missed. For private reasons the Crew only sees you're away | Otherwise it dodges the bet |
| D5 | 2026-12-21 | No answer within 24 hours counts as missed. A note or photo counts as attended | |
| D4 | 2026-12-21 | Photos only from the in-app camera, 5 minutes each side of class. No countdown or "late" label | |
| D3 | 2026-12-20 | Score is the percentage of your classes, per week, month and season | The tiebreak on hours is replaced by D26 |
| D2 | 2026-12-20 | A cancelled class can be challenged for 48 hours. The majority decides, a tie keeps it | |
| D1 | 2026-12-20 | No server and nothing paid. The owner pastes Firestore rules by hand | |

Before asking the owner again, check here. Ask first about: new Firestore rules, anything paid, scoring, deleting saved data, anything new leaving the phone, and what the product is.

## Open questions

| Question | Recommended | Since |
|---|---|---|
| Should shared photos be deleted from the database after the week ends? Today they only disappear from the screen | Yes, after the recap | 2026-12-28 |
| Should leaving a Crew delete your things, or let you choose? | Let people choose | 2026-12-28 |
| May phones share how many classes you have on each of the next 35 days (a number, no names or times), so a class without a result counts as missed after 24 hours? Needs a Firestore rule | Yes: it makes D29 exact | 2026-12-28 |
| Should someone whose app hasn't run for 35 days sit out? | Yes: a lost phone would lose the bet forever | 2026-12-28 |
| Hold back other extras until one real Crew has used the app for four weeks? | Yes: the core has to prove itself first | 2026-12-28 |
| Who may remove someone from a Crew? | Whoever made it | 2026-12-28 |
| Should sick days be excused by the Crew? | Not until a real Crew asks | 2026-12-21 |
| Can 1 of 1 beat 19 of 20? | Watch it during the four weeks | 2026-12-28 |
| "50% behind" or "1 class behind" early in the week? D19 chose percentages | Keep D19, watch it | 2026-12-28 |
| One challenge overturns a cancellation in a Crew of two | Leave it | 2026-12-21 |
