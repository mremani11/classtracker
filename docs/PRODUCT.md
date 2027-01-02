# Tendance: product idea and design brief

_Last updated 21 Dec 2026. The name is "Tendance" ("attendance" without the "at"); the repo and older docs still say Class Tracker. This file is the current direction. Where it disagrees with `docs/HANDOFF.md`, this file wins._

## The idea in one sentence

**A school-only social app where small friend groups ("Crews") compete to show up to class. You take a photo in class to show you made it, your friends see it, every week the Crew crowns whoever showed up most, and a weekly recap and a yearbook are the payoff.**

## Who it's for

College students and their close friends: groups of about 3 to 12 people who already have a group chat (up to 30 per Crew, proposed). Later, bigger "Community" circles (for example a whole engineering program) may come, but **Crews come first**.

## What makes it different

| Compared with | Tendance |
|---|---|
| BeReal | A photo here means something: it shows you made it to class. There's comments, a scoreboard and friendly competition. |
| Instagram | It's not a full social network. Everyone is private, you only see your Crew, and everything revolves around one thing: showing up. |
| Habit and streak apps | It's social first: your friends see it, react to it, and compete with you. |

**Rule for every design decision: no clutter.** We are not building a full Instagram. Every screen should serve "show up, get seen, win the week".

## The core loop

1. **Class starts.** Your phone reminds you, on the Lock Screen or as a notification.
2. **Take a photo** with the in-app camera, with a one-line caption. That counts as going.
3. **Your Crew sees it** full screen from Home, reacts and comments.
4. **The Crew page updates**: you see your rank and the gap to the person just above you.
5. **Sunday night: the weekly recap.** Winner crowned, best photos, comebacks, new badges, and a new page in the yearbook. The feed wipes and a new week starts.

## How a class counts

| What happened | Result | What the Crew sees |
|---|---|---|
| In-app photo during class | Attended | The photo, "Verified ✓" |
| No photo, a friend confirms you were there | Attended | "Ria saw you" |
| No photo, you add a note | Attended | The note |
| Location is turned on and saw you there | Attended | That you went |
| No photo and nothing else yet | Unsure: the app asks "Were you there?", resolve within 24 h | Nothing until resolved |
| You didn't go | Missed | **Nothing is posted.** The Crew page shows it. |
| Field trip (see below) | Missed | Your field trip photos |
| "Not on this week" | Doesn't count for or against you | That you changed it |

- The camera works from 5 minutes before class until 5 minutes after it ends. The only exception is a field trip.
- A photo counts the class at once, for every Crew, also before the class is over. Location can add to that later, never take it away, and neither can deleting the class from your timetable.
- **Staying off the app hides nothing** (owner's decision, December 2026). Your phone shares with your Crews the day the app last ran; the phone's time zone by name (like "America/Toronto", so a trip can show); how many classes you have on each of the next 35 days (0 to 9); and the first and last day of any period in which nothing was heard from the app after 35 days, this semester or in the last two to three weeks. No class names, times or places are in it. A class nobody hears about counts as missed 24 hours after that day. If you did go and your phone sends it later, that sets it right. Classes that are off, and days before you joined, are never in it. A phone whose clock is wrong shares none of this until it's right. With location on, results made while the app is closed are sent then too; without it nothing runs until you open the app.
- Photos can only come from the in-app camera: no camera roll.
- You choose who sees a photo: all your Crews, or just some. A Crew that doesn't get the photo still sees that you went.
- A photo you didn't post, or that some Crews don't have, can still be posted from Me, on the photo itself, until the end of its week (Sunday night, like the feed). Also one you deleted from your Crews; it then starts without its old comments. It keeps the time it was taken, changes no score, and never goes to the same Crew twice. Posted offline, from here or from the camera, it goes out when there is a connection: a post from Sunday can arrive on Monday.

### Location is optional

- **Off by default, and the average user never sees it.** It isn't part of setup.
- It can be turned on in Settings. Then classes count without a photo.
- The app reads it only around class: from 45 minutes before (so that it's awake when class starts) until 5 minutes after. What it reads before the last 10 minutes is dropped unread. The rest of the day iOS itself watches the places in the timetable and only tells the app "reached" or "left"; without that nothing would wake the app before a class. Outside that it reads location only right after a tap that asks for it (the arrow on the map for a place, "Use my current location" for a test class), also with the setting off; that reading isn't kept. The Location screen says exactly this.
- **Location says Missed only about a class it really followed:** readings from start to end, never more than 15 minutes apart. Seen leaving isn't enough: you may have come back unseen. Without those readings, what it did see decides: half the class or more counts. Anything else is Unsure and the app asks. A reading too inaccurate to tell whether you were there says nothing. The price of not following you all day: get there more than 45 minutes early, or stay in one building through a long gap between classes, and nothing may wake the app, so the class can end Unsure although you were there. A photo or a note counts it. With "While Using" instead of "Always" that happens more often, and a class you really missed can then end Unsure as well: nobody was looking.
- **Not knowing is not Missed.** While your results are loading or when saved ones can't be read, a class shows as "not counted" on Me and doesn't count on your phone. A photo of it still counts. If saved results were lost, you can still say you were there, or that it was cancelled, for 24 hours after the class. After that the Crew page keeps what it already had, and that can be a miss. A class the Crew knew only by number stops counting there too as soon as your app runs again. A lost class never earns you a badge for a perfect or better week, month or term; badges you had stay.
- **An app that was closed hides no miss** (owner's decision, December 2026). A class the app was following and never finished, because iOS closed it, counts when location saw you there for at least half of it, whenever you open the app again. Two sightings up to 15 minutes apart count as there in between. When iOS wakes the app because you leave the building, up to an hour after class, you count as there until then; that needs location on "Always", and doesn't work if you swiped the app away. Nobody is taken as there until the end any more just because the app stopped. Otherwise the usual rule goes: no photo or answer within 24 hours is Missed, also for a week that's already past. Open the app later than that and the class itself says why. Weeks that were over by 28 December 2026 stay as they were ("not counted").
- It keeps when it checked and when you were in class, not where you were: no coordinate or place is saved or written in the diagnostics log. Turning location off also clears what the log had from it. The places you set stay.
- **Where you were never leaves the phone.** Friends see whether you went, never a map, place or coordinates. The number of minutes in class is sent to your Crews too, because older versions of the app score with it; no screen shows a friend's minutes.

## Field trips

- You can say you're missing class for a set of days (for example Wednesday to Friday for a festival) and still post photos of what you're doing.
- **Those classes count as missed.** Otherwise people could dodge the bet.
- Field trip photos carry their own label ("Festival, day 2 of 3"), aren't tied to class times and are never "Verified".
- For private reasons (sick, family, rather not say) the Crew only sees that you're away.
- _Proposed, not decided:_ the name "field trip"; a streak pauses instead of breaking; a Crew vote to excuse sick days.

## Timetable

- Import it from a **screenshot, Google Calendar, Apple Calendar or Outlook**, or type it in. The user checks the result before it's saved. The check asks one question at a time, only where the app isn't sure. Every class is in a list below it; a tap changes or removes it. Each answer can be undone. "Looks right" saves nothing while a question is open: it goes to the question.
- Labs can run every week or every 2 weeks. For awkward schedules, tap the exact days on a month calendar; the time is filled in from the timetable.
- A class can have a **different time (and room) on some of its days**: 8:30 on Tuesdays, 9:30 on Fridays. It stays one class.
- A class that gets **new times later in the term** stays one class too. After importing again, "Change mine" changes it from that day on; its streak, room, photos, results and "Not on this week" marks stay.
- A single class can be marked **"Not on this week"**. Crews can see that you changed it.
- **A break** ("No classes from … to …", up to 60 days) takes every class on those days off at once, for reading week or holidays. They count neither way, get no reminder and streaks wait; Crews see them as off, from two weeks before: the app sends the next ones each time it's opened. If it stays closed for longer than that, friends don't see the later classes as off until it's opened again; they don't count as missed either. It can't start before today, and a class that has started stays. Undo puts back what isn't over yet; one class in it can be put back on by itself. Where two breaks overlap, undoing one leaves the classes the other covers off. A class that already has a photo or another result is never taken off (nor by "Not on this week"). Classes added or imported later are off on those days too.

## Crews

- Everyone is private. You only get in by invite, and **being invited should feel like an honour.**
- Invite via the **iMessage share sheet** (link plus a 6-letter code as a fallback).
- Joining must be dead simple. A new member should never wonder what to do next.
- Leaving a Crew is quiet: no "X left" announcement. You choose: your photos, posts, comments, reactions, classes and signature there are deleted, or they stay, unseen, and are back if you join again. After deleting, joining again means starting with nothing and signing the bet again. Changes you suggested and your votes always stay. Offline, both happen once you're back online and open the app.
- **Whoever made the Crew can remove someone** (owner's decision, December 2026). That person's app says "You're no longer in …", and everything on their phone stays. It also offers to delete their photos, posts, comments, reactions, classes and signature there. The Crew gets a new invite code when that happens, so old invites stop working. Whoever made the Crew can also change the code themselves; everybody in it stays.
- **Shared photos leave the database** after the week in which their recap is there (owner's decision, December 2026). A phone's own clock is never enough for that: the server's time must say so too. Your own photos, your weekly pages and your yearbook stay on your phone.

## The bet (optional; called the Agreement in the code and older docs)

- A Crew **can** have a bet. It's optional; a Crew without one is just for fun.
- It can be **anything you type** (coffee, dishes, karaoke), so the design never depends on a fixed icon. The text shows up in handwriting on a sheet of paper, and everyone who's in signs it with a finger.
- **Whoever goes to class least is on the hook**, by percentage. If the lowest are tied, it's on all of them; if everyone in the bet ties, it's on everyone. Two exceptions (owner's decisions, December 2026):
  - **A perfect week** for everyone in the bet: nobody is on the hook, and the recap celebrates it.
  - **No class that counted that week: you sit out.** You're not on the hook, can't win, and aren't part of a tie. With fewer than two people left, nobody is on the hook.
  - **An app that hasn't run for 35 days: you sit out** until it runs again, because nobody knows about your classes any more. The recap, the Crew page and the bet's paper say that this is why.
- The app never says "pays" itself: the bet may have nothing to do with money.
- **Members who sign it are "in the bet"**. Non-signers still appear on the Crew page, just not in the bet.
- Changes need everyone in the bet to agree and take effect the following Monday.
- Cancellations: if a class is cancelled you can post it so it doesn't count. Anyone can challenge within 48 h and the Crew votes, at the bottom of Home, until you voted and went on. It shows who has voted, never which way.

## The feed

- **This week only.** It wipes every Sunday night; your own photos stay in your private calendar (week and month view). Friends only see your current week.
- **Photos, one friend after another**, not one class after another: Crew members may not share classes.
- **Chronological.** No algorithm in the live feed.
- **Posts:** in-class photos with a one-line caption (max 10 words), plus a few system posts (streak milestones, cancellations, bet changes, new member). **Missed classes are not posted.**
- **Reactions:** quick emoji, and teasing ones like 😂 are fine. You chose to be in the Crew.
- **Comments: one per person per post, max 10 words** (emoji don't count, no links). The post's author can reply once to each comment. It looks like a regular comment section. This is a selling point: make every word count.
- **A song on a photo** (optional; see below).
- You can delete your own photo, hide comments on your posts, and report anything.

### Songs on photos

Owner's decision, December 2026. When posting a photo you may add a real song and choose which part plays. The Crew hears that part while looking at the photo. The screens and exact words are in `docs/design/songs.md`.

- **Always optional.** A post without a song takes exactly as many taps as before.
- Search, covers and 30-second previews come from Apple. The part is 15 seconds of the preview (all of it when the preview is shorter).
- **Full screen:** the part starts by itself with its photo and repeats. It stops on the next photo, when the photos close, while something else covers them and in the background. **Home:** no song; tap the photo and it plays full screen.
- **It never gets in the way of real life:** the silent switch is respected, music you're already playing is never interrupted, turning the sound off is remembered, and nothing starts by itself while one of your classes is on.
- The search always finds real songs, also before you are in a Crew and while example people are shown. The example people's own songs are made up. Typing an artist's name finds that artist's songs, and with a title that song. Marked copies of a song, like karaoke or piano versions, come after the others unless you type that word or the name of the artist who made them.
- The label on the photo opens the song in Apple Music.
- If the song can't go along, the photo is still posted, and the app says so.
- Clips can be switched off. Then the label stays, without sound.

## Recaps and the yearbook (the hero feature)

The recap is the moment people screenshot and share, and it gives the weekly wipe a send-off.

- **Weekly reel (Sunday night):** full screen, tap through the best photo from Monday to Friday, ending on the winner and who the bet is on. It waits in Home's frame until you open it, and it goes first: see "One thing at a time". Photos are picked by reactions and comments, which is the only place engagement ranking exists; nobody sees "most engaged" labels.
- **Weekly yearbook page:** every Sunday adds one page with the photo of the week, the winner and a few awards.
- **The yearbook (end of semester):** all of it together. A cover, class awards for everyone, your own page with your numbers, every class you went to or missed, field trips, and notes from friends. This matters for keeping people over the summer break.
- **Monthly recap:** the same idea as the weekly one, bigger. In the earlier plan; not drawn yet.

## Motivation

- **The gap, not the rank.** Home says it in words, without a number: "Right behind Jo in Lab Rats" (D60). The percentages are on the Crew page, and "11% behind Jo" on a friend's page and on Me.
- **Comebacks.** Missing isn't the end: the next class attended after a miss earns comeback credit and a **Comeback badge**.
- **Streaks** per class, with "Best: 14 · back at it Thursday?" after a break.
- **Badges are rare, earned and visible to the Crew.** They show on your badges page, and on your own page when a friend opens it, nowhere else in the everyday screens (D62). A new one can go on your profile or on the photo that earned it. The set of badges is fixed, and each can be earned again and again: "15×" says how often (25 classes in a row are two times 10 in a row). The badges page shows the ones you have and the one you're closest to, with what's left to do. The first of a kind gets a full screen, one earned again only a small card with the new count (when they come: "One thing at a time"). Teasing ones are never something to aim for and never celebrated. You choose which ones to wear on your profile picture (up to 3 proposed). Examples: Perfect Week (every one of your classes that week, not just one course), 8 a.m. Warrior, Getting Better (most improved), Comeback. Light teasing badges are allowed in Crews, for example "Sleep-in Specialist" for missed 8 a.m.s.
- Weekly, monthly and season boards. The weekly one is loud; the season one is calmer.

## Notifications

From the phone itself, on by default:

- **A class starts:** it opens the camera, since the photo is how a class counts.
- **"Were you in BIO 201?"** 15 minutes after a class without a photo or a result, once per class. Between 22:00 and 8:00 it waits until 9:00. It goes once it's answered ("I missed it" too) or too late to answer. Not for classes that are off or cancelled.
- **Not too many of those** (decided December 2026): at most two a day, for the day's last classes without an answer, and none after three unanswered in a row until the app is opened again. On Me the question stays for every class.
- **"Your recap is ready"** on Monday at 8:45, only when there is one that hasn't been watched. The phone can only know that if the app was opened during that week.
- **"Classes are back tomorrow"** at 18:00 on the evening before the first class after a break.

**None of them comes while one of your classes is on**, except that a class starts: the others wait until it's over, or don't come.

iOS keeps at most 64 planned per app, so they're planned ahead, nearest first. With 15 classes a week that's about three and a half weeks of class reminders (at most 8 weeks for few classes); each opening adds more. An app that stays closed for longer goes quiet. Never guilt trips after a miss. Friend-driven ones ("Oscar just posted", "Vote needed") need real push notifications, so the $99 Apple Developer account.

## Tone

Playful and cheeky but honest. A group-chat joke, not a court. The app never silently marks you as missed and always shows the next chance.

## Not in scope

- **Gym mode: cut.** School only.
- Public feeds, followers, likes or counts on profiles.
- Maps of friends.
- Community (large) circles: later, after Crews work.

---

# Design

The chosen screens live on the design canvas, page "Chosen design": https://claude.ai/artifact/TqfcfrHm8E8zNPwCuhZutr (private to the owner). A copy for building from is in `docs/design/`: every screen as a picture, exact colours and sizes, and the logo.

## Platform and system

- **iPhone.** Frame 402 × 874 pt. The app also supports iOS 17.
- **Tabs (three, an icon with its word):** Home · Crew · Me (D66). Photos have no tab: they open full screen from Home. The camera isn't a tab either; while a class is on and has no photo yet, Home itself is the camera button, and the other two pages have a "Snap BIO 201" button just above the bar.
- **Swipe or tap** (owner's decision, December 2026): sideways goes Home · Crew · Me, in the order of the bar. While photos are open full screen a sideways swipe does nothing: a tap changes the photo, and the ✕ or dragging down closes them. A swipe never changes the Crew: the list behind its name does (D60).
- **Every action answers** (owner's decision, December 2026): a short message with a haptic when something worked or didn't, and something to see while it's under way.

## Visual style

| Element | Direction |
|---|---|
| Overall | Photo-led and dark first. Photos run to the edges; everything else stays quiet |
| Type | Bricolage Grotesque for titles and numbers, Figtree for everything else, a handwriting face for the bet and yearbook notes, a slab face for yearbook titles |
| Colour | One apricot accent with brick text on it, the same in light and dark; only the background changes (near-black brown or cream). Missed classes are grey, never a class colour. Status is never shown by colour alone: always an icon or shape too |
| Shape | Large, soft corners. Uploaded profile pictures, never initials |
| Tone of motion | Celebrate only winners and milestones; nothing punishing on a miss |
| Accessibility | Text scales to 200%; 44 × 44 pt tap targets; 4.5:1 contrast; Reduce Motion replaces confetti with fades |

## Screen by screen

**Home** (D60; pictures in `docs/design/calm`). One Crew at a time. From top to bottom: the Crew's name, a headline and a line about your classes, one big photo or the camera, and one line. No friends row, Crew cards, percentages or badges.

- **The Crew's name** opens the list of your Crews. An orange dot on it means another Crew has something new; the list says which one and what: a question that waits for you, last week's recap, or new photos. The recap is said there for as long as Home would show it: until you watched it, on Monday and Tuesday. The phone only loads this week of a Crew that isn't on screen, so it goes by your own classes: if none of yours counted last week, it can't know and doesn't say it. "Nothing new" is only said of a Crew whose bet and season have loaded; otherwise it's "No new photos". With one Crew there's no name on Home. "Start or join a Crew" is at the end of the list, behind "…" on the Crew page and in Settings. Choosing a Crew changes Home and the Crew page. A Crew you're no longer in gives way to the first one you have.
- **The frame** is the first of these that applies: the camera while a class is on (the round button is orange only then); your photo of it, with where it is ("Sent to Lab Rats", "Sent to Lab Rats, not to Roomies", or "Saved on this iPhone" when no Crew has it); the recap of last week; the newest photo you haven't seen ("3 new"); your own photos, when the day is done; the photo with the most reactions; words where the first photo will be. A photo opens the Crew's photos full screen.
- **A button in the corner of the frame** opens the photos when nothing else on Home does: "2 new", or "Photos" when you have seen them all. So it's there while the frame shows the camera or the recap, and over your own photo only when there is something new. Not when the line below already opens them ("Jo and Priya are already in"). In a Crew without a photo this week it's only there when the photos would offer another Crew, so that a photo you sent only to that one can be found.
- **The line below** is a question when one waits, one after another: a cancelled class to vote on, a change to the bet, a change to the season, an app that has to be refreshed in SideStore (only when notifications can't tell you, because they are off), missing classes, a location problem. Low Power Mode never stands there: it passes by itself and is only said in Settings. Otherwise it's who is already in this class, a badge you just earned, the invite, a new bet or season that everyone agreed to ("New bet, from Monday"; during the week it was agreed in, for the Crew on screen only), tomorrow's first class, or how you stand. That is in words, never a number and never mocking: ahead, right behind somebody, level, further back, just you, or no class counted yet.

An empty Home always has exactly one next step: join or start a Crew → add your classes (also when every term is over) → invite your Crew, while you're alone in the one shown and haven't sent the invite → your next class and when it is. While the people on screen are examples, the line always says so and leads to joining a Crew. While a class is on, the camera is the step. Classes that start later count as a timetable; classes you deleted don't count as an old term. When friends' photos are up but your classes are missing, the line asks for them. If the timetable can't be read, Home says so and nothing asks for classes; "Try again" on Me reads it again, or opens the Timetable screen that can mend it.

**One thing at a time** (D66). Opening the app never sets off a row of full screens nobody asked for. In this order:

1. **Last week's recap.** It waits in Home's frame until you open it, through Tuesday. As long as it waits, or last week is still coming in, no new badge comes up, not even the small card. On a very slow connection, when last week arrives later than the 12 seconds the app waits at most, a badge may come before the recap, but never together with it.
2. **One new badge, full screen.** At most one each time you open the app, and none right after you watched the recap. The next one comes the next time you open the app, for two weeks after it was earned; of many at once only the newest three wait like that. One that never got its turn is still on your badges page.
3. **The small card** for badges earned again only waits for the recap.

Votes, the bet and the season are never a screen of their own: they're questions in Home's line, one after another.

**Photos (Stories).** They open full screen, without the bar: from Home's photo, the button in its corner or the line below it, and from a friend's page. The ✕ or dragging down closes them, and you're back where you were. When Home's Crew has no photos this week and no other Crew has something to offer, Home has no way in. Tap through one friend after another. A photo is seen once you looked at it: a second on the screen, or sooner when you tap on, react or comment. Swiped past or closed before that, it stays new, on Home, in the list of Crews and in their order. Opened from Home they show the Crew on Home. At the end, or when that Crew has no photos, they offer another Crew: one with something new, else one with a photo of yours that this one didn't get, else, from a Crew without photos, one that has some. "No photos yet this week" is only said when none of your Crews has any. On the photo: who, when, their words, two quick reactions and the comments. No score or place. A photo with a song has a small note; tapping it shows the song, its sound button and the way to Apple Music.

**Comments.** The photo on top, reactions with the faces of who reacted, then the comments. The composer shows "6/10"; after you comment it becomes "You've commented · Edit".

**Camera.** One full view with a small selfie in the corner. **No countdown, no "late" label, no retake counter.** The caption is typed on the photo. Below it: All crews, or one button per Crew; with three or more Crews it becomes "All crews" and "Choose crews" with a tick list.

**Crew.** The page that used to be called Board. The Crew's name (opens the list of Crews), one short line, then one list: place, picture, name, percentage. You're in it once; your own row opens Me. The same percentage is the same place; minutes in class never break a tie. Without a class that counted there's a dash instead of a place. The line under the name says when a season change waits for your OK, and leads to it. Below the list hangs the bet, as a paper note; one that hasn't started says when it does.

**A friend's page.** Their week in photos, with the badges they wear. Under it, quietly, how their percentage came about: "8 of 9 · 2 notes · 1 off" (classes counted by a note, classes marked "Not on this week"), whether they sit out or aren't in the bet, how far ahead or behind they are, and what they wrote. The same about yourself is on Me.

**The bet.** A sheet of paper: type it, then everyone signs.

**Me.** A calendar of your week: a photo, the logo mark (went, no photo) or a grey ✕ (missed) for each class. "This week" and one count on top. The week opens first; the month is one tap away and only you can see it. Below it, rows for your timetable, badges and yearbook. "Were you there?" appears here, on the class itself. Tapping a class opens a card right under it, the same kind for every class: which one and when (start to end), how it stands and why, and what you can still do. An upcoming one offers "It's not on this week", "The class is cancelled" (from 7 days before it starts until 24 hours after it ends) and "Change the time"; one with a photo shows it, and a tap opens it; one that's off, "Undo" until it's over; a cancelled one, the note you wrote with it. The days of the month work the same way. When the timetable can't be opened, the title says "This week", not "No classes".

Things come in when they're useful: percentage and streaks from the first class that counts (a miss too), badges once you have one or one is at least half way (and two classes in), the yearbook when a season is finished. A week without classes says when the next one is; only someone without a timetable is asked for one.

**Settings.** One card: Name and picture, Timetable, Reminders, Location (off by default), Songs (sound in Stories, a tap switches it). "More" has the rest: Badges, joining or starting a Crew, one line when the app has to be refreshed in SideStore (a notification comes too, and Home says it when notifications are off), and the version. A location problem stands on top of Settings. Hold the version for two seconds to show or hide the test screens; they stay in sight while fake data was switched on by hand, test classes count, or a test class is saved. Everything about a Crew is on "Your Crews" (the Crew's name on Home, "..." on Crew, or Settings, More). "Season" is there: it comes in with your first class, or when a friend proposes one. Home and the Crew page say when one waits for your OK, and lead there.

**Outside the app.** Lock Screen card when a class starts, a widget with the latest photo, and widgets for who made it today and your rank.

**Welcome, invite and join.** The first start is two pages (D75). Page 1 says "Welcome to Tendance. Go to class with your friends." (D63), asks for your first name and has two ways in, "I have a code" and "Start a Crew"; typing the code or naming the Crew opens on the same page. Page 2 asks "When are your classes?": from your calendar, typed in, from a screenshot, or "Do this later". Somebody who has a name already isn't asked for it, and somebody with classes never sees page 2. Your picture is in Settings, and Home asks you to invite someone once you have classes. The iPhone's own questions come when they're needed: the calendar when you pick it, the camera at your first photo, class alerts once, after your first photo was sent. Until then there are no alerts, unless you turn them on in Settings. One link invites everyone; nobody types a friend's name.

## Reference apps to look at

| App | Look at | Take | Avoid |
|---|---|---|---|
| BeReal | Dual camera, feed card, Memories | Selfie inset, private archive | Late labels, retake counter |
| Locket | Widget, weekly Rollcall | Widget-first, weekly ritual | Confusing widget setup |
| Retro | Weekly recap, profile | Week-based layout, no public likes | Hard "post to see" gating |
| Duolingo | Leagues, streak animations, freezes | Zones, milestone-only celebrations | Paid streak repair |
| Apple Fitness | Sharing, competitions, rings | "Ahead/behind" copy, ring style | Copying the red/green/blue rings |
| Strava | Club feed, kudos, club board | One-tap kudos, club board | Maps, global leaderboards |
| Messages | Tapback reactions | Familiar reaction gesture | Unfamiliar custom gestures |
| Spotify Wrapped | Recap cards | Shareable, punchy data cards | Too many cards |

## Open questions

1. **Clearing the name:** Tendance still needs a trademark, App Store and domain check.
2. **A photo in every class is more effort than automatic attendance.** Will people keep it up? Ask reviewers.
3. **A photo proves less than location** (a ceiling looks the same anywhere). Fine for friends; revisit for Community circles.
4. **The one-tap "I'm here" check-in** from the earlier plan isn't in the new designs. Drop it, or keep it as a late check-in?
5. **Sick days** count as missed for now. Should a Crew be able to excuse them?
6. **2-person Crews and cancellation votes:** one challenge currently overturns a cancellation instantly. Keep, or require at least 2 votes?
7. **When to pay the $99:** recommended as soon as a non-technical friend joins the test (TestFlight, push notifications, tap-to-join links).
8. **Community circles:** what they look like (board and recap only, no raw feed?) is still to be designed.
