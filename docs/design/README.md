# Tendance design

What the app should look like, for whoever builds it. Read in this order:

1. `docs/PRODUCT.md`: what the app is and its rules.
2. This file: the look, and one picture per screen.
3. `docs/BUILD-PLAN.md`: what the code does today, what has to change, and in what order.

| Folder | What's in it |
|---|---|
| `screens/` | A picture of every screen and state, 402 × 874 pt at 2x |
| `source/` | The HTML mockup behind each picture. **Read these for exact sizes, spacing, icon paths and copy.** Not meant to be run or shipped (`PickSong.html` does run: open it in a browser) |
| `brand/` | The logo mark, and app icons at 1024 px |

If a picture and the text disagree, `PRODUCT.md` wins on behaviour and the picture wins on looks.

## What is a stand-in in the mockups

There are no real photos in the mockups, so do not copy these literally:

- **The drawn classroom** (blue, orange, green or purple with a whiteboard and heads) stands for a real photo.
- **Flat coloured class squares** (BIO blue, ECON brown, STAT green, CHEM orange) on the calendar are also photos, drawn small. A class the user photographed shows **that photo**.
- **Round head-and-shoulders pictures** stand for uploaded profile pictures.
- The people, classes, captions and numbers are sample data. So is the fake phone wallpaper around the widgets.

## Colour

One accent, the same in light and dark. Only the background changes.

| Token | Dark | Light | Use |
|---|---|---|---|
| `accent` | `F2A27A` | `F2A27A` | Apricot. Buttons, "went" squares, badges for something new |
| `onAccent` | `5A1D11` | `5A1D11` | Brick. Text and icons on apricot, always |
| `accentLine` | `F2A27A` | `A8321F` | Thin lines, rings and small accent text (apricot is too pale on cream) |
| `background` | `141110` | `FBF4E8` | Screen |
| `card` | `1E1A17` | `F3E9D8` | Cards, rows |
| `bar` | `221D19` | `F1E6D3` | Tab bar, sheets |
| `raised` | `2E2722` | `E6D8C1` | Active tab, chips, buttons on cards |
| `line` | `5A4E44` | `B7A386` | Outlines, upcoming classes |
| `ink` | `F2ECE4` | `2A1B14` | Main text |
| `inkSoft` | `D9CFC3` | `4B382D` | Secondary text |
| `inkMute` | `B3A99D` | `6B5648` | Small labels |
| `inkFaint` | `8F8070` | `86725F` | Inactive tab icons only, not text |
| `missed` | `3C3D41` | `D8D9DD` | A missed class |
| `onMissed` | `C3C4C9` | `55575E` | The ✕ and text on it |
| `gold` | `E3B567` | `E3B567` | Field trips only (text on it: `2A1C04`), and the winner's ring |

- **Apricot means "you showed up" or "do this now".** Don't use it for decoration.
- **The selected tab is neutral** (`raised` behind it, `ink` icon), not apricot.
- **Missed is grey, never red and never a class colour.** Nothing about a miss looks like punishment.
- **Never colour alone.** Every status also has a shape: photo, logo mark, ✕, ? or an outline.
- Text over photos is white on a dark gradient (up to 80% black at the bottom), in both modes. The Home head-to-head, stories, reel and camera look the same in light and dark.
- Badge colours: Perfect week `E3B567`, Early bird `A9BAC2`, Comeback `F2A27A`, Getting better `C5CDA6`. Icons on them are dark.
- The bet has its own warm brown desk (`5B3D2E`), paper (`F3EBDD`) and pen ink (`24324F`). The yearbook is a printed object: cream paper, brick cover, same in light and dark.

## Type

| Face | Use |
|---|---|
| **Bricolage Grotesque** 600, tracking −0.02 em | Titles, captions on photos, numbers |
| **Figtree** 400 to 700 | Everything else |
| **Reenie Beanie** | Handwriting: the bet, yearbook notes, polaroid captions |
| **Alfa Slab One** | Yearbook and weekly page titles only |

All four are on Google Fonts under the SIL Open Font License. **They are not in the repo yet**: add the font files and their licence files to the app and register them under `UIAppFonts`. Use `Font.custom(_:size:relativeTo:)` so text grows with the user's text size.

Usual sizes: screen title 38, photo caption 29, section title 24 to 25, card title 18 to 22, body 15 to 17, small label 13 to 14. Nothing under 13. Big score numbers 52 to 84.

## Shape, spacing and touch

- Side margin 16 to 20 pt. Gaps between cards 10 pt.
- Corners: photo header 34 (bottom only), sheets 34 (top only), cards 24, calendar squares about 16 to 18, buttons and the tab bar are full pills.
- Primary button 52 pt high. Every tap target at least 44 × 44 pt.
- Tab bar: floating pill, 60 pt high, 24 pt from the bottom, four icons without labels (give each a VoiceOver label): **Home, Stories, Board, Me**.
- No drop shadows except on paper things (the bet, polaroids).

**Tidied up in December 2026** (owner's decision D46). Where a picture differs, this counts:

- **One way back:** the plain arrow (`PlainIconButton`, 44 × 44 pt), also on pages with iOS's own title bar (`.plainBack()`). No circle, no glass, no "Back" next to it. While leaving would lose something, "Cancel" is in its place.
- **iOS's own questions:** the safe answer ("Cancel", "Stay") is `ink`, so that only an answer that deletes something or removes someone is red. Every `.alert` is asked through `.questions { … }` (`ThemeRoot.swift`).
- **A button that can't be used** isn't faded: a full one gets `raised` with `inkMute` text (4.9 : 1 light, 6.4 : 1 dark); on a coloured card only its outline and words are left, in the card's small-text colour.
- **One set of badge drawings** (`BadgeSquare`), with the icon colour of `BadgeTone`, at every size.

## Logo

`brand/mark.svg`: a dot and a tall bar. It reads as a "d" and as a person with their hand up. The name is set next to it in lowercase Bricolage Grotesque 600: **tendance**.

- One colour only: brick on apricot or cream, apricot on dark.
- **Never mirror it, rotate it, or place two facing each other.**
- App icon: `brand/app-icon-1024.png` (default) and `brand/app-icon-dark-1024.png` (dark variant). Both are square and opaque; iOS rounds the corners.

## Calendar squares (Me, a friend's page)

| State | Looks like |
|---|---|
| Went, with a photo | The photo, class name at the bottom |
| Went, no photo | Apricot, brick logo mark, class name |
| A friend confirmed it | The friend's picture on `raised`, class name and ✓ |
| Missed | Grey, ✕, class name |
| Unsure | Apricot **outline**, "?", class name |
| Upcoming | Thin outline, class name |
| Not on this week | Faint, "Off" |
| On a field trip | The trip photo running down the whole day; gold outline for today |

**Month:** one square per day. A photo wins; no photo but went is apricot with the mark; only a **fully** missed day is grey. A day with a photo and a miss keeps the photo and gets a small grey ✕ in the corner. Only the user sees their month.

The name keeps 8 pt from the border on each side. A longer name goes to the next line; a long word gets a little less room and then smaller letters, and is never broken in two, also with seven days next to each other. All squares in a row are as high as the highest.

## Motion

Celebrate winners, new badges and milestones only. Nothing happens on a miss. With Reduce Motion on, use fades. Highlights glide (see below). Stories and the reel advance on tap; don't put a visible countdown on them.

## Feedback and swiping

Decided by the owner in December 2026, after trying the app on a phone. The pictures don't show these.

- **Message pill** (`Feedback`): clear of the fixed buttons (above the tab bar and Snap; under the ✕ and the bin in Stories and comments), the colours of the question cards (`ink` behind, `background` text), an apricot ✓ or a plain "!", at most a few words, gone after about 2 seconds (longer for a problem). With a haptic and read out by VoiceOver. Slides in; fades with Reduce Motion. A mistake in a field stays next to that field instead.
- **Pressed:** everything tappable dims to 70% and shrinks to 97% (`.pressable`); it only dims with Reduce Motion.
- **One way to say it:** percentages in the Board's head to head and rows, on Home, on Me and on a friend's page. Two people who would show the same number without being level get a decimal (88.9% and 89.5%).
- **Waiting:** the button that started it shows a spinner or says so ("Saving…"), and can't be tapped twice.
- **Sideways:** Home · Stories · Board · Me follow the finger. What has its own sideways move keeps it: rows of names or faces, and Home's photo until its last one. The first and last page give a little and come back.
- **Stories:** opened by a tap they come up from below over the tab; dragged down they follow the finger, shrink a little and show that tab. Past 140 pt or with a flick they close, else they go back. A photo changes with a tap only, never with a drag, whichever way. In the light look the clock is hidden (not on an iPhone SE, where the pages would jump): it would be black on black.
- **From Crew to Crew on the Board:** the page never moves. The title, the names, the cards and the paper stay; faces fade into each other, bars grow or shrink, and names and numbers leave upwards while the new ones come from below, all as far as the finger is. What is the same in both Crews doesn't move. Extra rows fold away.
- **One highlight that glides:** the bar's follows the finger from icon to icon and lights up each one it passes; a tap glides it too. It arrives on Stories before the bar slips away, and the bar is back as soon as a finger moves Stories. The line under a Crew name (Home, Board, comments) and under Week or Month glides too, and so does the filling of "how often" and of the bet ideas.
- **Reduce Motion:** pages, Stories and highlights fade instead of sliding, and words fade in their place.

## Screens

### Home
| Picture | State |
|---|---|
| [01-home](screens/01-home.jpg) | Newest unseen photo on top, friends, one card per Crew, "Snap BIO 201" only while a class is on |
| [01-home-lab-rats](screens/01-home-lab-rats.jpg), [01-home-roomies](screens/01-home-roomies.jpg) | One Crew picked: only its photos and people |
| [01-home-all-caught-up](screens/01-home-all-caught-up.jpg) | Nothing unseen: the most-reacted photo of the day |
| [01-home-someone-passes-you](screens/01-home-someone-passes-you.jpg) | A friend just passed you. **Now differs:** both pictures fill the top, half and half as on the Board, with percentages instead of 9 and 8 |
| [01-home-sunday-recap](screens/01-home-sunday-recap.jpg) | Sunday night: the recap takes the top |
| [01-home-ten-crews](screens/01-home-ten-crews.jpg), [list](screens/01-home-ten-crews-list.jpg) | Many Crews: names slide sideways, the arrow opens the list |
| [08-cancelled-vote](screens/08-cancelled-vote.jpg), [done](screens/08-cancelled-vote-done.jpg) | Vote card. Shows how many voted, never which way. **Now smaller than drawn** (D46), so the photos stay the main thing: picture 36, title 18, buttons 44 high, padding 14 |
| [07-friend-confirms](screens/07-friend-confirms.jpg), [done](screens/07-friend-confirms-done.jpg) | A friend asks you to confirm they were there |

**The Crew cards now differ from the pictures** (owner's decision, December 2026): under the name stand my picture and % and those of the person next to me, then "11% behind Jo" instead of "1 behind Jo". Level with several: their pictures over each other. Alone in a Crew: only me.

The Crew names are plain text on the photo with a short line under the selected one, which glides. No pills, no bar. An apricot dot means unseen photos.

### Stories and comments
[Stories](screens/02-stories.jpg): one friend after another, not one class after another. Tap right for next, left for back; a sideways swipe leaves Stories.
[Comments](screens/02-comments.jpg) → [typing](screens/02-comments-typing.jpg) (shows 6/10 words) → [done](screens/02-comments-done.jpg) ("You've commented · Edit").

### Board
[Board](screens/03-board.jpg): you against the person next to you, then the list, then the bet as a strip of paper. **The header now always shows %**, not classes as drawn. The header is 320 pt high, so that both faces are free: names above, numbers below, worn badges one under the other along the outer edges, and the shade no higher than the words need. In a row, the name and the bar share the first line and how the score came about has the second one to itself, so every row is as high as the next. With very large text those words go under the whole row. Tap someone for [their page](screens/03-friend-page.jpg) (this week only).

### Me
[Week](screens/04-me-week.jpg) opens first, [month](screens/04-me-month.jpg) is one tap away.
**Every class opens the same kind of card** (D46), right under the row it's in, with the pointer on its class and an `ink` outline around it: "BIO, Monday", "9:00 – 9:50", your photo as wide as the card and 220 pt high (a tap opens it), how it stands and why, what you wrote with a cancellation, and what can still be done. The card is `ink`; only "Were you there?" is apricot, because it waits for you. The rest of the week moves down under it (in the pictures the card is under the whole week). A day of the month opens the same cards under its list; a day with nothing but photos opens the photos.
Tap an upcoming class: [the choices](screens/04-class-not-on.jpg) → [done, with Undo](screens/04-class-not-on-done.jpg).
Tap an unsure class: [Were you there?](screens/07-were-you-there-1.jpg) → [Who saw you?](screens/07-were-you-there-2-who-saw-you.jpg) → [waiting](screens/07-were-you-there-3-waiting.jpg) → [Ria saw you](screens/07-were-you-there-4-confirmed.jpg). "Write a note instead" also settles it.

On my own photo, next to "Delete from Crews": "Post to Crews" (or the name of the only Crew without it) while it can still be posted. It opens the posting screen below, with a ✕ instead of the arrow back.

### Camera
[Taking it](screens/05-camera.jpg) → [caption and Crews](screens/05-camera-post.jpg). With three or more Crews: [two buttons](screens/05-camera-post-ten-crews.jpg) and a [tick list](screens/05-camera-choose-crews.jpg). No countdown, no "late" label, no retake counter.

### Songs on photos
[Add a song](screens/16-song-post.jpg) → [search](screens/16-song-results.jpg) → [choose the part](screens/16-song-part.jpg) → [chosen](screens/16-song-post-chosen.jpg) → [in Stories](screens/16-song-stories.jpg) and [on Home](screens/16-song-home.jpg). Every state, the exact words and what each button does: **[songs.md](songs.md)**.

### Weekly recap
[Reel](screens/06-reel.jpg) (Monday to Friday) → [winner](screens/06-reel-winner.jpg) → [weekly page](screens/06-week-page.jpg).

### The bet
[Write it](screens/08-bet-write.jpg) → [sign it with a finger](screens/08-bet-sign.jpg) → [signed](screens/08-bet-signed.jpg). The text is anything people type; never add an icon for it. Seasons aren't on this page: they are in Settings, "Season".

### Timetable
[Import](screens/09-timetable-1-import.jpg) → [check what was found](screens/09-timetable-2-check.jpg) → [pick exact lab days](screens/09-timetable-3-lab-days.jpg).

### Badges and settings
[New badge](screens/10-badge-new.jpg), [on the photo](screens/10-badge-on-photo.jpg), [shelf](screens/10-badge-shelf.jpg). What the pictures don't show (owner, December 2026):

- **The shelf is the whole set**, three next to each other in a fixed order: earned ones in colour, the others as a dashed outline with their progress. There is no separate "Still to get" list. The teasing badge is only there once earned, last.
- **How often:** "15×" in a small `ink` pill on the badge's top right corner, on the shelf, on Me and on a friend's page. Nothing for one earned once. VoiceOver: "Perfect week, 15 times". Not on the badges on a picture: too small to read there. With very large text the row on Me and a friend's page goes two by two.
- **Earned again:** a card in the message pill's colours at the top for about 4 seconds ("Perfect week again. That's 15×"), one card however many came. A tap opens the shelf. No confetti, no full screen. Never over Stories: it leaves when they come in, and one not seen yet waits until they're gone.

[Settings](screens/11-settings.jpg), [Location](screens/11-location.jpg) (reached only from Settings, off by default).

### Field trips
[Plan](screens/12-trip-plan.jpg), [private reason](screens/12-trip-plan-private.jpg), [your week](screens/12-trip-week.jpg), [camera](screens/12-trip-camera.jpg), [post](screens/12-trip-camera-post.jpg), [what friends see](screens/12-trip-friend-view.jpg), [yearbook page](screens/12-trip-yearbook.jpg).

### Yearbook
[Cover](screens/13-yearbook-1-cover.jpg), [awards](screens/13-yearbook-2-awards.jpg), [your page](screens/13-yearbook-3-you.jpg), [every class](screens/13-yearbook-4-every-class.jpg), [notes](screens/13-yearbook-5-notes.jpg).

### Outside the app
[Lock Screen](screens/14-lock-screen.jpg), [photo widget](screens/14-widget-photo.jpg), [Crew and rank widgets](screens/14-widget-crew-rank.jpg).

### Light mode
[Home](screens/20-light-home.jpg), [Board](screens/20-light-board.jpg), [Me week](screens/20-light-me-week.jpg), [Me month](screens/20-light-me-month.jpg), [posting](screens/20-light-camera-post.jpg). Other screens weren't drawn in light: use the light column of the colour table.

### Welcome, invite and join
The idea: **the logo is a seat.** The bar is the chair and the dot is a person. A free seat has a dashed circle where the dot goes; taking the seat puts your picture there and completes the logo. No illustrated people.

Invited: [the message](screens/15-message.jpg) → [the invite](screens/15-invite.jpg) → [your picture and name](screens/15-your-picture.jpg) → [picture taken](screens/15-your-picture-done.jpg) → [you're in](screens/15-you-are-in.jpg) → timetable import.
Starting a Crew: [welcome](screens/15-welcome.jpg) → [name it](screens/15-start-name-crew.jpg) → your picture and name → [save some seats](screens/15-save-seats.jpg) → [after sending](screens/15-save-seats-sent.jpg) → timetable import.
By code: [empty](screens/15-code-empty.jpg), [filled](screens/15-code.jpg) → the invite. Full Crew: [every seat is taken](screens/15-crew-full.jpg).
All states are in `source/PickSeat.html` and `source/PickSeatLight.html`.

- **Motion:** when the picture lands, the dot drops in from the top with one small bounce (about 0.7 s), with a light haptic. With Reduce Motion it just appears.
- In light mode the big mark is brick `5A1D11`, as the logo rules say. Buttons stay apricot.
- The picture in the dot is always round and keeps the logo's curved gap. This is the only place the dot may be a photo.
- Someone who already has a name and picture skips that step.
- The grid on "Save some seats" shows the first 20 seats and fills as people join.

Light mode: [welcome](screens/20-light-welcome.jpg), [name](screens/20-light-start-name-crew.jpg), [picture](screens/20-light-your-picture.jpg), [picture taken](screens/20-light-your-picture-done.jpg), [seats](screens/20-light-save-seats.jpg), [sent](screens/20-light-save-seats-sent.jpg), [invite](screens/20-light-invite.jpg), [code](screens/20-light-code.jpg), [in](screens/20-light-you-are-in.jpg), [full](screens/20-light-crew-full.jpg).

## The first day

What Home and Me show while there's nothing in them yet. All states run in `source/PickFirstDay.html`.

[Add your classes](screens/17-first-day-classes.jpg) → [invite](screens/17-first-day-invite.jpg) → [the next class](screens/17-first-day-next-class-alone.jpg) → [it's on](screens/17-first-day-class-is-on.jpg).
Also: [with two Crews](screens/17-first-day-next-class.jpg), [with ten](screens/17-first-day-next-class-ten-crews.jpg), [large text](screens/17-first-day-classes-large-text.jpg), [no Crew](screens/17-first-day-no-crew.jpg), [a new term](screens/17-first-day-new-term.jpg), [nothing coming up](screens/17-first-day-nothing-coming.jpg), [Me](screens/17-first-day-me.jpg), [Me when classes start later](screens/17-first-day-me-starts-later.jpg). Light mode has the same names with `20-light-`.

- **One step, one apricot button.** Nothing to do now: no button. While a class is on, the Snap button is the button.
- The top is brick `5A1D11` in light and dark, as high as a photo (452 pt) and higher with large text. White text, button 52 pt.
- The picture is made of shapes the app already has: the squares of Me, the seats, a frame where the photo will be. Lines apricot at 62%, dashed. Nothing in it can be tapped.
- A Crew with only you: a `card` with your seat and free ones, no "#1" and no "–". No empty tiles with lines through them.
- What comes in later on Me fades in. Which step comes when: `docs/PRODUCT.md`, "Home" and "Me".

## Not designed yet

- The question about reminders after the first class was added: one sentence, "Turn on reminders", "Not now".
- Monthly and season recaps, and Crew settings (members, leaving, renaming).
- Error states, and empty ones other than the first day. Until they're drawn: one plain sentence saying what's missing and one button that fixes it, on the normal background. No illustrations.
