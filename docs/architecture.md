# How Tendance works

![Screens, stores and sync on the phone, Firebase in the middle, friends' phones on the other side](architecture.svg)

The thick line is how a class you photographed reaches your friends' boards.

## Follow one class photo

1. The camera saves the photo to `PhotoStore`. From here the class counts, even offline and before it's over.
2. `SessionAdapter` combines the timetable, class results and photos into your sessions.
3. `AppDataModel` updates your stats and publishes changed results to every Crew. A class with a photo goes out right away, so friends see it even if you never open the app after class. Deleting the class from your timetable that same day doesn't take it back.
4. If you tap **Post photo**, `SocialModel` sends a small copy, with its caption and song, only to the Crews you ticked. A Crew that hasn't loaded yet gets it too: the phone keeps the post until the server has it, also after a restart, and that Crew then counts as having it.
5. Firebase checks the security rules, stores it and updates every open phone in the Crew.
6. Each friend's phone works out scores, badges and recaps with the same `ClassDomain` rules.

## When a class changes its time

Classes that have been keep the time they had. A change ends the class's meetings and starts new ones under the same class id (`TimetableConversion.applyEdit`), so its streak and room go on, and "Not on" marks move along. When an import says the new times start later, the old meetings go on until the day before: the timetable then holds both (`TimetableConversion.periods`) and shows what's on now, with a line for what is coming. The room it has until then is kept beside the new one (`ClassRoomStore`, on this phone). The two meet at noon, not midnight, so the change is on one day in every time zone. Nothing about it is saved or sent in a new way.

Importing such a class again follows one rule, for each weekday apart (`TimetableMerge`): what was seen is on; after the last day the calendar says something about, the class goes on like that until the saved timetable changes that weekday.

## When saved data can't be read

Unreadable is never the same as empty: nothing may be saved over it.

- **Timetable:** no container (`TimetableStore`), so no screen can change it. `TimetableGate` says so and tries again.
- **App started before the first unlock after a restart:** saved settings read as if they were never saved. `TrackingEngine.isSavedDataUnread` holds back location, reminders and results until they can be read.
- **Days with another time than the rest of their class** (`timetable.dayTimes.v1` in the App Group, `TimetableDayTimesStore`): the timetable isn't shown or changed, and the tracker keeps the times it has. If they stay unreadable, the user can have them restored from the tracker's schedule; a copy is kept.
- **A class's earlier meetings** (`retiredMeetingsData`), which can also be those until a change: the tracker's copy is used, and what couldn't be read is kept before anything new is saved.
- **Timetable, photo list or answers and the alerts:** what depends on the unreadable part stays planned as it was (`ClassReminders.Plan.keeps`), and the same for breaks and for what the Crew last said. Breaks that can't be read can't be added to or undone, and the classes they took off stay off.
- **Results, answers, photos or the timetable's marks:** a class that was over before they were found unreadable is never Missed on this phone for want of a result (`LostResults`, `LostData`). It isn't counted here, unless there is proof, and nothing about it is sent. Crews keep what they already had: a class sent as Unsure before the loss does become Missed on their boards after 24 hours, unless I say within that time that I was there or that it was cancelled (Me asks). No badge for a period is newly earned with a lost class in it, on this phone; the ones I had stay (`Badges.afterLoss`). Friends' phones work out badges from what the Crew has. This stays so after new data has taken the place of what couldn't be read. The same goes for Me until my results are loaded (`ResultsState`).
- **A record the tracker never finished** (iOS closed the app) isn't lost. The tracker finishes the last two days; at every run `ResultBackfill` then finishes what is older, before it saves `lastRun` (up to when every class has its result). Both go by what was seen (`LocationVerdict`, `UnfinishedClass`), so it doesn't matter when the app is opened: half the class counts, anything else is Unsure and so Missed after 24 hours. When iOS starts the app because I leave the building (a region exit), the minutes since the last sighting before that are filled in (`TrackingEngine.noteLeft`). Not while the app runs, not when I opened it myself, and never over an answer, photo, cancellation, break or mark. An app with scenes gets no `launchOptions`, so it goes by whether it came on screen (`whyNotUsed`). Classes from before 28 December 2026 keep what they had: `estimated` (there until the end) in the last two days, unfinished and not counted before that. The day in the class's id decides, in every time zone.
- **Photo list and saved JSON that make no sense:** a copy is kept before anything new is saved (`PhotoStore.recoverIndex`, `SavedJSON`).

## Moving between the pages

- `Swiping` follows the finger over the whole app and decides once, when it starts, what moves: a page, or Stories down. The rules (`SwipeTarget`, `PageDrag`, `PageRow`) are pure and tested.
- There are three pages: Home, Crew (`BoardTab` in code, `TabRouter.Tab.board`) and Me. They are kept as they were left (`KeptPage`) and are in the window only while they can be seen.
- **Photos (`StoriesView`) have no tab.** They lie over the page they were opened from (`TabRouter.openStories`), without the bar, and are made afresh each time. Closing shows that page again. While the Crew on Home has photos, Home always has a way to them: the frame, the line below it, else a button in the frame's corner (`HomePhotosButton`). Without one the button is there only if they would offer another Crew (`Stories.nextCrew`).
- **Stories count as watched only once they have come to rest** (`Swiping.landed`). Closed before that, no photo is seen and no conversation is loaded.
- What comes by itself (a new badge, full screen or as a card) waits while Stories are on the screen (`ScreenTurn`, `BadgeCenter.standAside`).
- **Last week's recap goes before new badges, and one opening of the app has at most one full screen nobody asked for** (`OpeningTurn`, `RecapCenter.goesFirst`). A recap that was watched was that one. Badges without room stay new (`BadgeShelf.NewOnes.later`) and come up the next time the app opens; nothing extra is saved for it.
- **A Crew stays readable while it's being loaded in full.** The one coming on screen keeps its light copy and the one leaving keeps its last state (`SyncProvider.otherCrewSnapshots`), so the Crew page never empties. Those copies are only looked at: the bet's page and every signature go by the Crew's own full state. When that takes more than a few seconds the Crew page says "Loading…" in place of "Ends Sunday night".
- On the Crew page nothing slides from Crew to Crew: `PassingOver` draws both Crews' values in one place. What a tap opens is always the Crew whose name is picked (`openFromBoard`), and rows and the bet can't be tapped until the page has settled.

## Not in the picture

- **No server code.** Firebase stores data and checks who may read or write it; every score is worked out on the phones.
- **Fake data** (Debug settings) puts `FakeSync` in the place of `FirebaseSync`. The screens don't change. The song search stays real (Apple's); only the songs already on the example people's photos are made up, and Apple is never asked about those.
- **Location** (off by default) is read from 45 minutes before a class with a place until 5 minutes after it. Outside that, iOS watches the timetable's places as regions and wakes the app without a coordinate; there is no significant-change or visit monitoring any more. So a class can end Unsure when no region is entered or left in the 45 minutes before it: arriving earlier than that, or staying in one building through a long gap. While updates run, somebody sitting still sets off none, so the tracker stops and starts them every 5 minutes for a fresh reading (`freshReading`). Missed needs clear readings through the whole class, whatever else was seen (`ReadingCoverage`, `LocationVerdict`). A tap that asks for my location is the only other time it's read (`locationAfterTap`). `LogPrivacy` keeps coordinates and places out of the diagnostics log, and removes what older versions wrote.
- **Alerts** are all planned on the phone (`ClassReminders`): class starts, "Were you there?", the recap and the return after a break. iOS keeps 64 pending; `AlertPlan` divides 60 (up to 4 recaps and returns, up to 3 questions, the rest for class starts, nearest first), and moves all but class starts out of the way of classes and nights. The plan is made again at every launch, open, timetable save and change in my classes or Crew. `PhotoRouter` and `AlertRouter` open what was tapped.
- **Breaks** (`ClassBreaks`, `breaks.v1` in the App Group) stay on the phone. Their classes become ordinary "Not on this week" marks with a `breakID`, put on at every timetable save, so Crews get nothing new. Those are sent two weeks ahead (`CrewFanout.due`).
- **What stays on the phone:** location, places, original photos and the full timetable. Crews see the names and times of classes that have a result or are marked "Not on this week", and otherwise only how many classes I have on each of the next 35 days, with the phone's time zone and any stretches the app didn't run (`DueClasses`). The exact list is in [firebase.md](firebase.md), "Everything that leaves the phone".
- **No server also means that phones tidy up:** each deletes its own shared photos after the week of their recap, and what others left behind (`PhotoCleanup`). A phone's clock can be wrong, so that and the class counts also need the server's time (`ServerClock`).
- **Songs on photos** are found with Apple's free iTunes Search API. Apple gets what you type in the song search (or a part of it, or a song's or an artist's id) and the phone's region, without cookies or anything about you. Playing a clip and showing a cover load them from Apple. A post holds the title, artist, links (page, preview, cover) and where the clip starts, never the audio, and a link that isn't Apple's is never opened. `SongPlayback.isOn` turns all playing off; titles and links stay.
- **Builds:** GitHub Actions makes an unsigned `.ipa`; SideStore signs and installs it. The Firestore rules are pasted by hand ([firebase.md](firebase.md), step 5).
