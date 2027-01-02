# Decisions

Newest first. "Owner" decided it unless the last column says otherwise. How the log is kept: [README](README.md).

| # | Date | Decision | Why, or what it replaces |
|---|---|---|---|
| D78 | 2027-01-01 | Class alerts are asked about once, after the first sent photo; before that there are none unless someone turns them on in Settings, and swiping the question away counts as "Not now". It may come in an opening that already had a badge or the recap; after it, no full-screen badge comes in that opening. Going back in the first start renames only a Crew made there; a Crew from older screens keeps its name | VP, details of D75. Someone who said "Not now" before may be asked once more |
| D77 | 2027-01-01 | The nightly test run only happens while the repo is public and `main` has something new. If it can't tell, it skips. Only builds of `main`, or ones started by hand, make an app to install, and GitHub keeps it for one day | VP, with D73: test time is scarce once the repo is private. Tests on a pull request stay the same |
| D76 | 2027-01-01 | A changed bet or a season counts only when everyone who had to accept it did. Joining, leaving or sitting out later doesn't change that. A season the app closed as agreed stays agreed, also when people signed minutes before | VP, details of D8 and D72 |
| D75 | 2027-01-01 | Step three of the calmer app is built: the shorter first start, one question at a time when checking a timetable, and the shorter Settings list. The iPhone asks for the camera at the first photo and for alerts after it | Owner: "go ahead with it" |
| D74 | 2027-01-01 | The new texts of step two stay as built ("Photos", "See the Crew", "Back to Crew" and the rest of the list shown to the owner) | Owner, from a list with two alternatives for each |
| D73 | 2026-12-31 | The repo is private, and public only while tests run | Owner: it isn't finished and won't be open source. Tests on a Mac are only free for public repos |
| D72 | 2026-12-31 | A Crew's code can change: whoever made the Crew can do it, and it changes by itself when they remove someone. Everything in the Firestore rules gets a type and a size. Test classes never count for a Crew | Owner said yes to one round with one new set of rules. The details are the VP's |
| D71 | 2026-12-31 | Typing an artist's name finds that artist's songs, not only the few Apple's song search returns. Artist and title in either order puts that song first. Songs found later only go underneath. The Search key repeats the same words only when the last search failed or was cut short | Owner: known artists didn't show up |
| D70 | 2026-12-31 | Choosing the part of a song has no Earlier and Later buttons: you drag. VoiceOver can still move it | Owner: useless |
| D69 | 2026-12-31 | While photos are open full screen a sideways swipe does nothing: a tap changes the photo, the ✕ or dragging down closes them. Between tabs, swiping goes Home · Crew · Me | VP, detail of D66. Replaces the order in D21 |
| D68 | 2026-12-31 | Last week's recap goes before new badges. Badges wait until it is opened, or until Wednesday. At most one full screen comes up unasked per opening of the app, and a recap you just watched counts as that one; other badges come later, within two weeks. On a very slow connection (last week later than 12 seconds) a badge may come before the recap, never together with it | VP, detail of D66. Someone who never opens the recap sees no new badge before Wednesday |
| D67 | 2026-12-31 | Home has a small button in the corner of its picture ("Photos", or "2 new") when neither the picture nor the line below it opens the photos. In a Crew without photos this week it is only there when another Crew has something to offer; nothing to offer, or not loaded yet, means no button | VP, details of D65 and D66. Not in the drawings: without a Stories tab there would be no way in. The owner still has to see it |
| D66 | 2026-12-31 | Step two of the calmer app is built now: three tabs with words under the icons, Home, Crew and Me. Photos open full screen from Home and have no tab. The page "Board" is called "Crew" on screen. Sunday's messages come one at a time. Step three still waits for the owner's yes | Owner, after seeing step one on the phone next to the drawings. Replaces the week of waiting in D64 and the four tabs in D21 |
| D65 | 2026-12-31 | Stories opened from Home show the Crew on Home. At the end, or when it has no photos, they offer a Crew with something new, else one with a photo of yours that this Crew didn't get, else, from a Crew without photos, one that has some. "No photos yet this week" is only said when none of your Crews has any. "Your photo is here" opens at your newest photo, and what you just watched isn't offered again. | Detail of D60. The dot for another Crew's recap goes by your own classes: no extra Firestore reads to load last week for every Crew |
| D64 | 2026-12-31 | The calmer app comes in three steps. Step one takes things away and is built now. Steps two (three tabs, Sunday's messages one at a time) and three (shorter first start and timetable check) wait until the owner has used step one for a week | Owner. Taking away fits D47, which stops extras |
| D63 | 2026-12-31 | The first page says "Welcome to Tendance" with "Go to class with your friends." under it, and keeps its picture | Owner: no taglines |
| D62 | 2026-12-31 | Badges stay close to how they were: what you wear, what you have and how often, and only the one you're closest to. They show on your picture on the badges page and on your own page when a friend opens it, nowhere else | Owner. They showed in about ten places. The set of D22 stays |
| D61 | 2026-12-31 | The Board is one list: place, picture, name, percentage. Notes, "off" and "not in the bet" move to the friend's page, still visible to everyone in the Crew. Stories show no score or place | Owner. Changes where D28 to D30 show things, not the rules |
| D60 | 2026-12-31 | Home shows one Crew at a time, with its name at the top. Tapping it opens the list of your Crews, on Home and on the Board alike, and that is the only way to change Crew. Home says the race in words ("Right behind Jo"), without a percentage | Owner: too much at once, and other Crews were hard to find. Replaces D19, and the Crew swipe on the Board in D20 and D21. Swiping between tabs stays for now |
| D59 | 2026-12-30 | The picture tour waits up to 60 seconds for the phone's calendar question and allows it; if it never comes, that is a failure. It swipes once: slow is fine, but a page that stands still for 5 seconds while the app answers is a failure that says where | VP, from #69. Slow test computers failed good code, and a second swipe would hide a real fault |
| D58 | 2026-12-30 | Marked copies of a song (karaoke, tribute, instrumental, piano, lullaby, kids', workout) come after the others, unless you type that kind or the artist who made it. A song simply called "Karaoke" is no copy. Nothing is hidden. The example people's songs stay made up, and Apple is never asked about them | VP, details of D57 |
| D57 | 2026-12-30 | The song search always searches Apple's real songs, also while example people or fake data are on. Only the automatic tests use made-up songs | Owner: "I want actual songs". It searched seven made-up ones until you joined a Crew |
| D56 | 2026-12-29 | A shared photo is only deleted when the server's clock also says it's old. A phone with a wrong clock or unreadable data shares no counts. Someone who was removed is told, and can still delete their own things. The app always says why someone sits out | VP, from the review of #61. Details of D41 to D45 |
| D55 | 2026-12-29 | Every class on Me opens the same card, right under its row; a photo opens from the card. One back arrow, one set of badges, and a button that can't be used is neutral, never faded. In iOS's own questions only the answer that deletes or leaves is red | VP, details of D46 |
| D54 | 2026-12-29 | A photo in Stories is seen after a second on the screen, or sooner when you tap on, react or comment. Seasons are only in Settings, not on the bet's page | VP, details of D46 |
| D53 | 2026-12-29 | The half-class rule of D40 goes for every class the app didn't finish, however soon it is opened again. When iOS wakes the app because you leave the building, the minutes since you were last seen count too, up to an hour after class. Any answer, photo, note, cancellation or break wins over that. Classes before 28 December 2026 keep the old rule | VP, from the reviews. Details of D40 |
| D52 | 2026-12-29 | Besides the counts of D41, phones share with their Crews: the day the app last ran, the time zone by name, and the first and last day of any 35 days or more without the app, this semester or in the last two to three weeks | Owner. Without them a skipped class can't be told from a class that has its result, and days end at the wrong moment for friends elsewhere |
| D51 | 2026-12-28 | First day: one next step per Crew on screen. Deleted classes don't count as an old term. Test screens stay visible while fake data or a test class is on. A badge shows up when you're half way to it | Details of D34 |
| D50 | 2026-12-28 | Songs: after headphones come out or a call, silence until a tap or until Stories or the song sheet opens anew. Nothing starts by itself over any other app's sound, or when the timetable can't be read | Details of D23 and D25 |
| D49 | 2026-12-28 | Not knowing is not missed. Results that aren't loaded, can't be read or were never finished show as "not counted". For 24 hours you can still say you were there; after that a Crew keeps what it had. A lost class earns no new badge for its period, and hours a Crew already has are never taken away | VP, from the reviews of #56 |
| D48 | 2026-12-28 | Location says Missed only when it watched the whole class. A break never touches a class with a result, and undoing one leaves the classes another break covers. "Off" marks go out 14 days ahead. "I missed it" is remembered, and can be undone within 24 hours. Deleting a class on a day its photo counts keeps that day | VP, from the reviews. Details of D31, D33, D38 |
| D47 | 2026-12-28 | No other extras until one real Crew has used the app for four weeks | The core has to prove itself first |
| D46 | 2026-12-28 | The design tidy-up goes ahead (P1), and Stories you only swiped past stay unseen (P2) | |
| D45 | 2026-12-28 | Only whoever made a Crew can remove someone from it | |
| D44 | 2026-12-28 | Leaving a Crew lets you choose whether your things there are deleted | They used to stay without saying so |
| D43 | 2026-12-28 | Shared photos are deleted from the database after the week's recap | They only disappeared from the screen |
| D42 | 2026-12-28 | Someone whose app hasn't run for 35 days sits out of the bet | A lost phone would lose it forever |
| D41 | 2026-12-28 | Phones share how many classes you have on each of the next 35 days: a number, no names or times. A class without a result then counts as missed after 24 hours | Makes D29 exact, replaces the wait in D37 |
| D40 | 2026-12-28 | A class the app never finished tracking counts when location saw you there for at least half of it. Otherwise the normal rule goes: no photo or answer within 24 hours is missed, also for a past week | Skipping a class and staying off the app no longer hides the miss |
| D39 | 2026-12-28 | At most two "Were you there?" alerts a day, none after three unanswered in a row, and none of the new alerts during a class | VP's choice, told to the owner. The question on Me stays for every class |
| D38 | 2026-12-28 | A photo counts the class at once, for every Crew, also before class is over. Location can add minutes later, never take the class away | Friends saw the photo but not the result. Crews can now tell you're in class while it's on; told to the owner |
| D37 | 2026-12-28 | No guessing which results are missing. D29 waits for exact counts: D41 | The review showed the guess blames and crowns the wrong people |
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
| D21 | 2026-12-25 | Swiping goes Home · Stories · Board · Me. In Stories only a tap changes the photo | Before, swiping skipped Stories. On the Board, D60 |
| D20 | 2026-12-25 | Changing Crew on the Board looks clearly different from changing page. Highlights move with the finger everywhere | The part about Crews is replaced by D60 |
| D19 | 2026-12-24 | Home shows percentages next to both pictures ("11% behind Jo") | It used to count classes. Replaced by D60 |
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
| Should sick days be excused by the Crew? | Not until a real Crew asks | 2026-12-21 |
| Can 1 of 1 beat 19 of 20? | Watch it during the four weeks | 2026-12-28 |
| One challenge overturns a cancellation in a Crew of two | Leave it | 2026-12-21 |
