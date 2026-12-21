# Class Tracker: product idea and design brief

_Last updated 21 Dec 2026. This file is the current direction. Where it disagrees with `docs/HANDOFF.md`, this file wins._

## The idea in one sentence

**A school-only social app where small friend groups ("Crews") compete to show up to class. Your phone logs attendance automatically from location; an in-class photo is optional and earns a "Verified" seal; every week the Crew crowns whoever showed up most, and a weekly highlights recap is the payoff.**

## Who it's for

College students and their close friends: groups of about 3 to 12 people who already have a group chat. Later, bigger "Community" circles (for example a whole engineering program) may come, but **Crews come first**.

## What makes it different

| Compared with | Class Tracker |
|---|---|
| BeReal | You can't fake effort here: attendance is logged for you. Photos are optional bragging rights, not a daily chore. There's comments, a scoreboard and friendly competition. |
| Instagram | It's not a full social network. Everyone is private, you only see your Crew, and everything revolves around one thing: showing up. |
| Habit and streak apps | It's social first: your friends see it, react to it, and compete with you. |

**Rule for every design decision: no clutter.** We are not building a full Instagram. Every screen should serve "show up, get seen, win the week".

## The core loop

1. **Go to class.** Your phone notices you're there; no need to open the app.
2. **Optionally snap a photo** in the in-app camera during class, with a one-line caption. Photo plus location = **Verified ✓**.
3. **Your Crew sees it** in the feed, reacts and comments.
4. **The board updates**: you see your rank and the gap to the person just above you.
5. **Sunday night: the weekly recap.** Winner crowned, best posts, comebacks, new badges. The feed wipes and a new week starts.

## How a class counts

| What happened | Result | What the Crew sees |
|---|---|---|
| Location saw you there (no photo) | Attended | "Attended" status |
| In-app photo during class (no location) | Attended | The photo, plus "Attended" |
| Location **and** photo | Attended | The photo with a **Verified ✓** seal |
| Tapped "I'm here" on the reminder | Late check-in | Status only |
| App wasn't watching (phone off, etc.) | Needs proof, resolve within 24 h with a note or photo | Nothing until resolved |
| You didn't go | Missed | **Nothing is posted.** The board shows it. |

- The camera works from 5 minutes before class until 5 minutes after it ends.
- Photos can only come from the in-app camera: no camera roll.
- **Location never leaves the phone.** Friends only ever see a status, never a map, place or coordinates.

## Crews

- Everyone is private. You only get in by invite, and **being invited should feel like an honour.**
- Invite via the **iMessage share sheet** (link plus a 6-letter code as a fallback).
- Joining must be dead simple. A new member should never wonder what to do next.
- Leaving a Crew is quiet: no "X left" announcement.

## The Agreement (optional bet)

- A Crew **can** have an Agreement, the stakes (for example "lowest % buys coffee"). It's optional; a Crew without one is just for fun.
- The Agreement is posted in the Crew; **members who sign it are "in the bet"**. Non-signers still appear on the board, just not in the bet.
- Changes need everyone in the bet to agree and take effect the following Monday.
- Cancellations: if a class is cancelled you can post it so it doesn't count. Anyone can challenge within 48 h and the Crew votes.

## The feed

- **This week only.** It wipes every Sunday night; your own photos stay forever in your private archive.
- **Chronological.** No algorithm in the live feed.
- **Posts:** in-class photos with a one-line caption (max 10 words), plus a few system posts (streak milestones, cancellations, Agreement changes, new member). **Missed classes are not posted.**
- **Reactions:** quick emoji, and teasing ones like 😂 are fine. You chose to be in the Crew.
- **Comments: one per person per post, max 10 words** (emoji don't count, no links). The post's author can reply once to each comment. This is a selling point: make every word count.
- You can delete your own photo, hide comments on your posts, and report anything.

## Weekly and monthly recaps (the hero feature)

The recap is the moment people screenshot and share, and it gives the weekly wipe a send-off.

- **Weekly recap (Sunday night):** the winner crowned, the stake reminder ("☕ Sam's buying"), **top posts of the week** (picked by reactions and comments, which is the only place engagement ranking exists; nobody sees "most engaged" labels), the biggest comeback, longest streak, new badges.
- **Monthly recap:** the same idea, bigger.
- **Season recap:** at the end of a user-set season (for example "Second semester, Jan–Apr"), a multi-card recap. This matters for keeping people over the summer break.

## Motivation

- **The gap, not the rank.** Home says "1 class behind Jo · 3 left this week", so nobody feels they're out of it.
- **Comebacks.** Missing isn't the end: the next class attended after a miss earns comeback credit and a **Comeback badge**.
- **Streaks** per class, with "Best: 14 · back at it Thursday?" after a break.
- **Badges are rare, earned and visible to the Crew.** Examples: Perfect Week, 8 a.m. Warrior, Getting Better (most improved), Comeback. Light teasing badges are allowed in Crews, for example "Sleep-in Specialist" for missed 8 a.m.s.
- Weekly, monthly and season boards. The weekly one is loud; the season one is calmer.

## Notifications

Friend-driven only: "Oscar just posted", "Vote needed", "Weekly results are in". Never guilt trips after a miss. _(Real push notifications need the $99 Apple Developer account; until then the app can only use local reminders.)_

## Tone

Playful and cheeky but honest. A group-chat joke, not a court. The app never silently marks you as missed and always shows the next chance.

## Not in scope

- **Gym mode: cut.** School only.
- Public feeds, followers, likes or counts on profiles.
- Maps of friends.
- Community (large) circles: later, after Crews work.

---

# Design factors for mockups

## Platform and system

- **iPhone, native iOS look.** Use Apple's iOS 27 Figma kit (Liquid Glass). Frame 402 × 874 pt. The app also supports iOS 17, so an opaque non-glass fallback should still look fine.
- **Tabs (four):** Home · Feed (named after your Crew) · Board · Me. The camera is **not** a tab; when a class is live, a glass "In BIO 201 · Snap a photo" button sits just above the tab bar.
- **Presentation:** camera is full-screen; comments and reaction picker are half-height sheets; profiles, Agreement, archive and settings push in.

## Visual style

| Element | Direction |
|---|---|
| Type | SF Pro for everything; SF Pro Rounded Heavy for big numbers (%, rank, streaks, winner screens) |
| Colour | Dark-mode first (light mode too). One loud accent (electric lime, hot coral or violet). Status is never shown by colour alone: always an icon or shape too |
| Playful layer | Sticker-style badges and stamps, slightly rotated; cheeky microcopy; confetti only for winners and milestones |
| Haptics | Success tap on Verified; light tap on reactions; nothing punishing on a miss |
| Accessibility | Text scales to 200%; 44 × 44 pt tap targets; 4.5:1 contrast; Reduce Motion replaces confetti with fades |

## Screen by screen

**Home: you first, then the gap.**
Greeting and next-class chip ("BIO 201 · 10:00") → your week % as a big ring or number ("8 of 9 classes") → small stats strip (hours, best streak) → **the comparison card** (rank chip "#2 of 6", Crew avatars in rank order, "1 class behind Jo · ends Sun 11:59 pm"), which is the emotional centre → today's classes with status capsules; "Needs proof" rows have a one-tap "Add note or photo".

**Camera.**
Full screen, rear photo with a small selfie in the top-left corner (BeReal-style). **No countdown, no "late" label, no retake counter.** Class name at the top; a "Verified ✓" capsule when location confirms you're there. After the shot: one-line caption, "Pin to profile (2 of 3 left this week)", Post. Small text: "Visible to your Crew until Sunday · kept in your archive".

**Feed.**
Title "This week", subtitle "Resets Sunday night". Sticky day headers. Posts from the same class slot can group under one header ("BIO 201 · 4 of 5 in class"). **Photo card:** avatar, name, "BIO 201 · 9:04", 3:4 photo with selfie inset, Verified seal bottom-left, caption, reaction row, comment pill. **System posts** are quieter: shorter tinted cards with an icon instead of an avatar. Empty state: "Nobody's posted yet. Suspicious."

**Reactions and comments.**
Reaction pills show the emoji plus tiny stacked avatars of who reacted (faces, not numbers). Long-press a photo for a quick row of six emoji, iMessage-style. The comment sheet opens half height; the composer shows "7/10 words" (orange at 9, red at 10, Send disabled). Because it's one comment per person, after you comment the composer becomes "You've commented · edit or delete". Author replies sit indented under each comment.

**Board.**
Week / Month / Season switch and "Ends Sun 11:59 pm". Weekly: a small podium for the top 3 (crown on #1), then the full list: rank, avatar, name, %, thin bar, movement ("▲2"). Your row is highlighted with the gap line under it. People in the bet are marked; the stake shows as a band at the bottom ("☕ buys coffee", in a neutral colour, not red). Season view is calmer, with "Most improved" and "Comeback" mini-awards.

**Agreement and votes.**
"Our Agreement" card with the text and the avatars of everyone who signed, plus "Locked until Mon". "Sign" button for people not yet in. Proposals show before/after and "4 of 6 agreed · waiting on Sam, Ria". Cancellation vote card: the claim in plain words ("Maya says ECON on Tue was cancelled"), a fixed "Closes Thu 9:00" label (not a ticking timer), two option bars, who has voted as avatars **without showing which way**, and the rule in small print.

**Me (profile).**
Big avatar, name, courses. Three big stats ("92% · 6-week streak · 3 weeks won"), "Pinned" row of up to 3 photos per week, badge shelf (sticker art with dates), history by week. **No likes or counts anywhere.** The private archive looks different (lock icon, darker background, "Only you can see this").

**Invite and onboarding.**
Order: one values screen ("A game among friends to help you show up") → create or join a Crew → timetable → permissions last. **The invite screen is the hero:** big iMessage share button, code as a fallback, a circle graphic with empty seats ("Waiting for 2 more"). The location permission screen explains: checked only around class times, friends see a status only, and photos always work as an alternative. The first feed view shows a welcome card friends can react to.

**Weekly recap.**
On the first open after Sunday night: full-screen takeover. Winner with crown and confetti, a cheeky line, the stake ("☕ Sam's buying"), top posts, biggest comeback, longest streak, new badges, "See the board". A shareable card for Instagram stories or iMessage. Month and season recaps are longer, multi-card versions.

**Extras worth sketching.**
A Home Screen widget (Crew avatars with today's status dots plus the latest photo) and a Live Activity during class ("In BIO 201 · 4 of 5 here").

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

1. **2-person Crews and cancellation votes:** one challenge currently overturns a cancellation instantly. Keep, or require at least 2 votes?
2. **Photo-only attendance:** a photo proves less than location (a ceiling looks the same anywhere). Fine for friends; revisit for Community circles.
3. **When to pay the $99:** recommended as soon as a non-technical friend joins the test (TestFlight, push notifications, tap-to-join links).
4. **Community circles:** what they look like (board and recap only, no raw feed?) is still to be designed.
