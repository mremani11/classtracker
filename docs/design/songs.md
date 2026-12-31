# Songs on photos

How it looks, what it says and what each control does. What it's for and its rules are in `docs/PRODUCT.md`, "Songs on photos". Sizes are in `source/PickSong.html`: open `PickSong.html#part` or `#part,light` in a browser; the states are listed at the bottom of the file. Songs, artists and covers are invented.

Colours, fonts and icons are the app's own. Nothing new goes into the theme. Icon names below are SF Symbols, all in iOS 17.

## 1. Posting

[Before](screens/16-song-post.jpg) · [chosen](screens/16-song-post-chosen.jpg) · [long title](screens/16-song-post-chosen-long.jpg) · light: [before](screens/20-light-song-post.jpg), [chosen](screens/20-light-song-post-chosen.jpg)

- **"Add a song"** (`music.note`) is a small pill on the photo, above the caption. "Post photo" and the Crew buttons don't move, and nothing ever asks for a song.
- Only there when there is a caption field, so not without a Crew. Hidden while the caption is being typed.
- **Chosen:** the pill shows the cover, **title** · artist on one line, cut at the end. Tapping it opens "Choose the part" with this song; the arrow back there leads to the search. The ✕ beside it removes the song at once, without a question.
- No sound on this screen. While posting, the pill and ✕ are off like the caption. If posting fails, the song stays chosen.
- Pill 36 pt high, white at 18%, tap area 44 pt. At accessibility text sizes the title and artist go on two lines and the pill grows.

## 2. Finding a song

[Empty](screens/16-song-search.jpg) · [searching](screens/16-song-searching.jpg) · [results](screens/16-song-results.jpg) · [large text](screens/16-song-results-large-text.jpg) · [nothing found](screens/16-song-nothing-found.jpg) · [offline](screens/16-song-offline.jpg) · light: [empty](screens/20-light-song-search.jpg), [results](screens/20-light-song-results.jpg), [nothing found](screens/20-light-song-nothing-found.jpg), [offline](screens/20-light-song-offline.jpg)

A sheet like "Who sees this photo?" (`bar`, 34 pt corners), at full height. The ✕ or dragging down closes it and changes nothing. The keyboard is up when it opens (not drawn) and goes away when the list is scrolled.

- **Searches by itself** from 2 letters, about a third of a second after the last one, and at once on the keyboard's Search key. Apple allows about 20 searches a minute, so not on every letter. Earlier results stay, at half strength, until the new ones are there; "Searching…" is only for the first.
- **An artist's name finds that artist's songs** (D71), up to 200, not only the few in Apple's answer: the best known first, then songs they are a guest on, then clean versions, then what else was found. **With a title** ("artist title" or "title artist") that song comes first, also when Apple's song search finds nothing. The artist may be typed with a small mistake or, from five letters, in part. Songs of exactly that name stay above the artist's ("Hello", "Train Song"). It is one list, with nothing new on it.
- That takes a few more requests. The first songs wait for them at most a second; once they show, more songs only go under them. If looking further fails, the first songs are the answer; without any, it says "Songs can't be searched right now." with "Try again", never "No songs found". The Search key searches the same words again only when that failed or was cut short; the list then stays as it is, a preview plays on, and new songs go under it.
- **Order otherwise:** Apple's, but karaoke, tribute, instrumental, piano, lullaby, kids' and workout copies come after the other songs, unless that kind was typed ("wonderwall karaoke") or the artist who made it ("experience einaudi"). A song simply called "Karaoke" is no copy. None is left out.
- **A row:** cover 48 pt, title, `E` when explicit, artist. **Tapping the row chooses it** and opens "Choose the part". **The round button only plays** the preview (`play.fill`, `pause.fill`, with a ring for how far it is). One at a time; starting another, choosing or closing stops it.
- Songs without a preview are left out, unless clips are switched off (section 5).

| State | Words |
|---|---|
| Title / field | "Add a song" / "Title or artist" |
| Nothing typed | "The part you choose plays on your photo." |
| Searching | "Searching…" |
| Nothing found | "No songs found for “papr lantrens”." and "Check the spelling, or try the artist." |
| Offline | "You’re offline, so songs can’t be searched." and "You can post the photo without one." Button: "Try again" |
| Apple doesn't answer, or too many searches | "Songs can’t be searched right now." and "You can post the photo without one." Button: "Try again" |
| Under the results | "Previews provided courtesy of iTunes" |

## 3. Choosing the part

[Playing](screens/16-song-part.jpg) · [own music is on](screens/16-song-part-own-music.jpg) · [large text](screens/16-song-part-large-text.jpg) · [small iPhone](screens/16-song-part-small-iphone.jpg) · light: [playing](screens/20-light-song-part.jpg), [own music is on](screens/20-light-song-part-own-music.jpg)

In the same sheet. The strip is the whole preview, one tick per second; the frame is always 15 seconds, so there is one thing to do: slide it. The ticks are all the same height on purpose: they aren't a drawing of the sound, which would need the file saved.

- **Slide anywhere on the strip**, not only on the frame. It moves in whole seconds with a light tap each. Sound pauses while sliding and starts again at the new beginning if it was playing.
- **No buttons to move it** (D70), at any text size: only play, in the middle. VoiceOver moves the strip itself. The pictures still show "Earlier" and "Later" beside play.
- It starts at 0:00, or where it was when changing a song. The line shows what is playing; the part repeats.
- It starts playing by itself when it opens, except when nothing may start by itself (section 4). Then it waits with the play button.
- **"Use this part"** closes the sheet. The ✕ closes it without changing anything.
- A preview of 15 seconds or less: no strip or times, only play and "Use this part".
- Low screens (under 700 pt): cover 72 pt instead of 150. Accessibility text sizes: no cover, and the page scrolls with "Use this part" fixed at the bottom.

Words: "Choose the part" · "0:08 to 0:23" · "Slide to the 15 seconds you want." · "Use this part" · "Previews provided courtesy of iTunes". When the person's own music is on and they tap play, that last line becomes "Your own music is on. Pause it to hear this."

## 4. On the photo

[Stories](screens/16-song-stories.jpg) · [sound off](screens/16-song-stories-sound-off.jpg) · [in class](screens/16-song-stories-in-class.jpg) · [long title](screens/16-song-stories-long-title.jpg) · [with a badge](screens/16-song-stories-badge.jpg) · [large text](screens/16-song-stories-large-text.jpg) · Home: [silent](screens/16-song-home.jpg), [playing](screens/16-song-home-playing.jpg), [large text](screens/16-song-home-large-text.jpg), [light](screens/20-light-song-home.jpg)

One shared view, the **song row**: a 44 pt pill (cover, title over artist, "Apple Music ↗") and a 44 pt sound button right after it. White on the photo's dark film, so the same in light and dark. Long names are cut at the end; "Apple Music" never is. They don't scroll by. At accessibility sizes the three lines stand under each other and the title may take 2 lines.

**The whole pill opens the song in Apple Music.** "Apple Music ↗" is a stand-in: see "Apple's rules" below.

**In Stories a small note in the header now shows and hides this row** (D60); it is there only when the photo has a song. **The row is the last line of the header**, under the name. Everything there already makes room for the header through `headerBottom`: the areas for back and next start below it, and so do the selfie, the badge and the messages. So a tap for the next photo can't hit the song. Keep the photo's own rule for the row's two buttons too: a swipe that starts on them changes the page and must not count as a tap (`dragEndedAt`).

**No longer on Home** (D60): the photo there opens Stories, where a small note shows the song. What follows was the old Home. It was the last line on the top photo, under "4 minutes ago, verified ✓", also on "All caught up". The rest of the photo still opens Stories; a swipe that starts on the row still changes the photo.

### The sound button

| Button | When | A tap |
|---|---|---|
| `speaker.wave.2.fill` | Stories, sound on | Turns the sound off, remembered for every photo |
| `speaker.slash.fill` | Stories, sound off | Turns it on again, remembered, and plays |
| `play.fill` / `pause.fill` | Home, always. Stories when nothing may start by itself | Plays or stops this photo only. Nothing is remembered |

- **Nothing may start by itself** while one of my classes is on, while my own music is playing, and with VoiceOver on (it would talk over the reading). In Stories this wins over the speaker, on or off.
- Tapping play while my own music is on: a message pill, "Your own music is on. Pause it to hear this."
- The clip also pauses while Comments or the delete question is open and goes on after. On Home it stops on another photo, another tab, in Stories, and when the photo is scrolled away.
- **Back in the app:** after Control Center or a notification the clip goes on by itself. After the background (another app, a locked phone) nothing starts by itself, also not on the next photo: the button is `play.fill` until a tap, or until Stories are opened anew.
- It fades in and out over about 0.2 seconds.
- The silent switch can't be read by an app, so no words about it.
- No song in Comments, the calendar, the recap or the yearbook.

## 5. Small messages

In the usual message pill (`Feedback`).

| When | What it shows |
|---|---|
| The photo went out, the song didn't ([dark](screens/16-song-posted-without.jpg), [light](screens/20-light-song-posted-without.jpg)) | "Posted to Lab Rats, without the song": the usual words plus ", without the song", with the "!" |
| I tap play and it doesn't work ([picture](screens/16-song-stories-cant-play.jpg)) | "This song can’t be played right now", with the "!" |
| It should start by itself and can't | No message. The button is `play.fill`; a tap tries again |
| [Clips are switched off](screens/16-song-label-only.jpg) | The pill without a button. In the search: no play buttons and no iTunes line, "The song’s name shows on your photo." when nothing is typed, and tapping a row chooses it at once, without "Choose the part" |

## VoiceOver

| Where | It says |
|---|---|
| Pill while posting | "Add a song, button". Chosen: "Song: Paper Lanterns by The Night Porters, button", hint "Changes the part or the song". ✕: "Remove song" |
| A result | "Paper Moon Motel, Odette Vale, explicit, button", hint "Chooses this song". Its play button: "Play preview of Paper Moon Motel" / "Stop preview" |
| Finished searching | Announces "6 songs found", or the words for the state |
| The strip | One adjustable element, "Part of the song", value "second 8 to second 23 of 30". Swiping up or down moves 1 second |
| Pill on a photo | "Song: Paper Lanterns by The Night Porters, link", hint "Opens Apple Music". With "explicit" after the title when it is |
| Sound button | "Song sound", value "on" or "off". As play button: "Play song" / "Stop song" |
| Home's top photo | It is one element today, which hides what's inside. Add "with the song Paper Lanterns by The Night Porters" to its words and two actions: "Play song" / "Stop song", "Open in Apple Music" |

With Reduce Motion the ring and the line jump once a second instead of gliding, and the sheet's two pages fade.

## Apple's rules

From the terms of the [iTunes Search API](https://performance-partners.apple.com/search-api), read on 28 December 2026:

- **A badge approved by Apple** must be near the clip and link to the song. The pictures only have words in that place. Use Apple's own small "Listen on Apple Music" artwork there, unchanged, from its [marketing tools](https://marketing.services.apple/apple-music-identity-guidelines); never draw one.
- **"Provided courtesy of iTunes"** must be with the previews. It is in the search and on "Choose the part", not on the photo itself.
- **Stream only:** previews may not be saved or cached.
- Previews may only be used to promote the song, "not for entertainment purposes". Whether a song on a friend's photo fits that is a question for the owner, not for the design.
