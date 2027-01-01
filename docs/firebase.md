# Firebase for the friends test week

Class Tracker uses Firebase only for the free friends test week (HANDOFF section 3). Phase 2 replaces it
with CloudKit. Everything here stays on the free **Spark** plan: no card, no Cloud Storage, no Functions.

- **Part A** is for the owner: set up Firebase once, from a Windows PC, in about 20 minutes.
- **Part B** is for developers: how the app, the data and the rules fit together.

---

## Part A: Set up Firebase (owner, Windows)

You need a Google account and admin access to the GitHub repo. Keep this page open next to the browser.

### 1. Create the project (free plan)

1. Go to <https://console.firebase.google.com> and sign in.
2. Click **Create a project** (or **Add project**).
3. Name it, e.g. `classtracker-friends`. Click **Continue**.
4. If it offers **Gemini** or **Google Analytics**, turn them **off**. The app doesn't use them. Click **Create project**.
5. When it's ready, click **Continue**. Bottom left should say **Spark** (no cost). Don't upgrade.

### 2. Add the iPhone app

1. On the project home page, click the **iOS** button (or the **+ Add app** button, then **iOS**).
2. **Apple bundle ID:** type exactly `com.classtracker.app`
3. App nickname: `Class Tracker`. Leave App Store ID empty.
4. Click **Register app**.
5. Click **Download GoogleService-Info.plist**. It goes to your **Downloads** folder. Keep it; you need it in step 6.
6. Skip the rest of that wizard (**Next**, **Next**, **Continue to console**). The app already has the code.

### 3. Turn on anonymous sign-in

Friends never make an account: each phone signs in invisibly.

1. Left menu: **Build** (or **Security**) → **Authentication** → **Get started**.
2. Tab **Sign-in method** → **Anonymous** → switch **Enable** on → **Save**.
3. Tab **Settings** → **User actions** → **Enable create (sign-up)** must be on (it is by default). → **Save**.

### 4. Create the database

1. Left menu: **Build** → **Firestore Database** → **Create database**.
2. If asked for an edition, pick **Standard**.
3. **Location:** pick the one closest to you (e.g. `eur3 (europe-west)` in Europe, `nam5 (us-central)` in the US).
   This can't be changed later.
4. Pick **Start in production mode**. Click **Create**.

### 5. Paste the security rules

The rules decide who can read and write what. Without them the app can't do anything.

1. Open the rules file from the repo: <https://github.com/mremani11/classtracker/blob/main/firebase/firestore.rules>
   and click the **Copy raw file** button (two squares icon, top right of the file).
2. In Firebase: **Firestore Database** → tab **Rules**.
3. Select everything in the editor (**Ctrl+A**), paste (**Ctrl+V**), click **Publish**.

Whenever a pull request changes `firebase/firestore.rules`, repeat this step after merging it.
If you forget, sessions still sync, but the feed, reactions, comments, proposals and cancellations
stay empty and every social action fails (the log shows `sync.listen_failed` / `sync.write_failed`).

Several Crews (stage 3) added two fields the old rules refuse: `hasClassPhoto` on summaries and
`profilePicture` on member docs. Until the new rules are pasted, the new app still works: profile
pictures stay on the phone that set them, and a session whose photo went to another Crew only (so it
carries `hasClassPhoto` instead of a photo id) isn't sent to this Crew yet; the app retries it on the
next reload and it goes through once the rules are pasted. Older app builds keep working before and
after the paste (they never write the new fields, and the new rules accept everything they write).

Stages 5, 7 and 8 added fields the older rules refuse: `selfie` on photos, `notOn` on summaries,
`strokes` on signatures, `wornBadges` on member docs, `badge` and `badgeAt` on feed posts. Until the new
rules are pasted, a new build falls back, also when the app was closed before the server refused the
write: a photo is posted without its selfie, a signature (or the bet it was sent with) without its drawing
(only the date; a signature is written once, so the drawing can't be added later), a "Not on this week"
class isn't sent to the Crew yet (retried on each reload), worn badges are sent again on the next launch,
and a badge on a photo isn't saved. Older builds keep working before and after the paste. **So paste the
rules before anyone uses the new camera or signs the bet.**

Songs on photos added `song` to feed posts, which older rules refuse. Until the new rules are pasted, a photo
with a song is posted without it (its selfie stays), also when the app was closed before the server refused it, and
once the server has the photo the app can say so. That song can't be added later. An older build shows such a
post as a photo without a song, and everything else on it works; older builds keep posting before and after the paste.

Changing a Crew's invite code is refused by older rules. Until the new rules are pasted, the app says that the code
couldn't be changed and the one there is keeps working; removing somebody still works, without a new code. The new rules also
have a limit for every field. Older builds keep working before and after the paste: they send nothing over a limit. On
a build that can't change codes, an invite code saved before a change stays on the screen, but no longer works.

### 6. Turn the plist into one line of text (PowerShell)

1. Press **Start**, type `PowerShell`, open **Windows PowerShell**.
2. Paste this line and press **Enter** (it reads the file from Downloads and copies the result to the clipboard):

   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\Downloads\GoogleService-Info.plist")) | Set-Clipboard
   ```

   If Windows renamed the download (e.g. `GoogleService-Info (1).plist`), change the name in the line to match.
   Nothing prints: the text is now on your clipboard. It is long (a few thousand characters) and starts with `PD94`.

### 7. Add it to GitHub as a secret

1. Open <https://github.com/mremani11/classtracker/settings/secrets/actions>
   (repo → **Settings** → **Secrets and variables** → **Actions**).
2. Click **New repository secret**.
3. **Name:** `GOOGLE_SERVICE_INFO_PLIST_B64` (exactly this).
4. **Secret:** paste (**Ctrl+V**). Click **Add secret**.

### 8. Build and check

1. Repo → **Actions** → **Build** → **Run workflow** → branch `main` → **Run workflow**.
2. When it's green, open the run. In the **Archive unsigned .ipa** job, the step
   **Add Firebase config if the secret exists** should print `Plist bundle id:  com.classtracker.app`,
   and **Package ClassTracker.ipa** should print `Firebase config: included`. (Builds of pull requests have
   no config and no download.)
3. Download `ClassTracker-ipa` the same day (it's kept for one day; run the workflow again for a new one) and
   install it as usual (SideStore or Sideloadly).
4. On the phone: the first screen offers **Start a crew** and **I have a code**. If it only offers
   **Look around**, the build has no Firebase settings. (Already set up: Me → the button at the top right →
   **Join or start a Crew**.)

If the build fails at "does not decode to a valid plist", redo steps 6 and 7 (the secret can be overwritten:
click the secret's pencil icon, paste again, **Update secret**).

### If starting or joining a Crew doesn't work

**"This operation is restricted to administrators only"** (older builds) or **"Crews aren't switched on yet"**
(newer ones): Firebase refuses to make the phone's invisible account. Two settings can do this, both under
**Authentication**. Check both:

1. **Sign-in method** → **Anonymous** → **Enable** on → **Save**.
2. **Settings** → **User actions** → **Enable create (sign-up)** on → **Save**.

Make sure it's the project the app uses: the `PROJECT_ID` in the plist you downloaded (step 2), which the debug
screen also shows. Then tap the button again. No new
build, reinstall or restart is needed, and what was typed is still there. If it still says so after a minute,
the API key may be refused: see "SideStore and the bundle id" below.

What the app says, and where to look:

| On the phone | Look at |
| --- | --- |
| Crews aren't switched on yet | The two settings above; the API key; the Firestore database (step 4) |
| The server didn't allow that | The rules: paste them again (step 5) |
| You're offline, or the server can't be reached | The phone's connection. If that's fine: the database may be missing (step 4) or today's free limit may be used up. Firestore often reports both as "can't be reached" |
| Today's free limit is used up | Wait until midnight Pacific time |
| Too many tries from this network | Firebase limits new accounts per network and hour. Wait, or use mobile data |

Once you're past the joining screens, **Debug settings → Last Crew problem** has the exact code
(`AUTH-17085` is the message above; `-KEY` at the end means a refused API key) and what to do.

### Is the plist a secret? (honest answer)

Not really. The plist is Firebase's *client* configuration: a project id and an API key that **every**
Firebase app ships inside its app bundle. Anyone who has the `.ipa` can read it, and while the repo is
public anyone can download one from the Actions page (kept for one day). We keep it out of the repo mainly to keep it out of search engines and
code scanners, and to be able to swap projects without a commit.

What actually protects the data is **the rules** (step 5): only members of a circle can read it, and each
person can only write their own things. Someone with the plist but without your invite code can create an
empty circle of their own in your project and use up some of the free quota, nothing more. If that ever
happens, delete the project and redo this page with a new one (5 minutes plus a new build).

### SideStore and the bundle id

With a free Apple ID, SideStore changes the bundle id when it installs the app, e.g.
`com.classtracker.app` becomes `com.classtracker.app.ABCDE12345` (your team id at the end). Each friend's
phone gets a different one. You can see yours in **Settings → Debug settings → Bundle ID**.

Does that break Firebase? **No, as long as you leave the API key unrestricted by app**, which is the default:

- Firebase only prints a warning in the log when the bundle id differs from the plist's. It still starts.
- Firestore and anonymous sign-in don't check the bundle id. Access is decided by the rules.
- The one thing that would break it: restricting the API key to iOS apps in the Google Cloud console
  (APIs & Services → Credentials → the "iOS key" → **Application restrictions**). Leave that on **None**.
  If you ever turn it on, you must list every friend's bundle id from their Debug screen.

You do **not** need to register the changed bundle ids as extra apps in Firebase.

### Free tier: what fits

Spark plan limits per day: 50 000 document reads, 20 000 writes, 1 GiB stored.

- A phone only re-sends sessions that changed (it remembers what it already sent), so a normal day is a few
  writes per person. Each reaction, comment, vote or proposal is one write.
- Opening the app keeps one live connection; the first time it reads every session in the Crew on
  screen once (a few hundred reads for 5 friends over a term), then only changes. Feed posts, reactions
  and comments are read for this week and last week only (last week's for the weekly recap);
  cancellations, proposals and signatures (a handful) are read whole. Each other Crew costs about a
  hundred reads (this week only). Part B, "Reads", has the numbers for 1 and 10 Crews.
- Attendance goes to every Crew I'm in, so its writes scale with my Crews: about 3 a day per Crew, plus one for how
  many classes are coming and one when an old photo is deleted.
- A photo is at most 110 KB (130 KB with a selfie), so 1 GiB holds roughly 8 000 photos with a selfie, or 9 700 without.
  One posted to three Crews is stored three times. Photos leave the database after their week's recap ("Old photos"
  in Part B), so a Crew of 5 keeps about 3 weeks of them: some 10 MB. A friend's photo is downloaded once (one read)
  when it first shows in the Feed or on a profile, then kept on the phone (see "Photos" in Part B).

Usage is in the Firebase console under **Firestore Database → Usage**. If a limit is hit, sync pauses until
the next day (midnight Pacific time) and the app keeps working offline.

### Things to know

- **Reinstalling can make you a new person.** The invisible account lives in the phone's keychain, which
  usually survives a delete and reinstall with the same Apple ID, but not always (and never on a new phone).
  If it happens: join again with the code; your old sessions stay under your old name until someone
  removes them in the console.
- **The invite code is the only key.** Anyone with it can join. Share it only in the group chat.
- **Only whoever made a Crew can remove someone** (Settings → the Crew → Remove). The Crew gets a new invite code
  then, and old invites stop working. They can also change it at any time (**Change invite code**, under the invite code).
  Whoever made it and left can't remove anybody any more; then the owner can delete a
  member in the console: Firestore Database → Data → `groups` → the group → `members` → the person → delete document.
- **Up to 10 Crews per person.** Leaving one is quiet (nothing is posted) and leaves the others as
  they were. You choose whether your things there are deleted.

---

## Part B: How it works (developers)

### Switching

`App/AppDelegate` calls `FirebaseBootstrap.configureIfAvailable()` right after the tracker's `bootstrap()`.
It configures Firebase only if `GoogleService-Info.plist` is in the bundle; offline persistence is on
(`PersistentCacheSettings`, 100 MB). `SyncProvider` then picks the data source for `AppDataModel`:

| Debug "Use fake data" | Firebase in build | In a Crew | Home shows |
| --- | --- | --- | --- |
| on | any | any | seeded fake history (`SeedData.crews`: two fake Crews, or ten with `DataFlags.fakeCrewCount = 10`) |
| off | no | – | my tracked sessions + fake friends (`FakeSync`) |
| off | yes | no | my tracked sessions + fake friends (`FakeSync`) |
| off | yes | yes | my tracked sessions + the real Crew on screen (`FirebaseSync`) |

The social screens (Feed, the bet, comments, cancellations, profiles) follow the same switch through
`SocialModel`: fake data on → a seeded `FakeSync` per fake Crew; off → `SocialModel.liveSync`, which is
`SyncProvider.shared.firebaseSync` (nil, "No Crew yet", when not set up or not joined).

**Several Crews.** A person is in up to 10 Crews (`CrewList` in ClassSync). The list and the Crew on
screen are saved under the `crews.list` key; on first launch it is built from the old single-circle
key `circle.membership`, which is never rewritten or deleted (an older build still finds its circle).
Home, the Feed and the bet show one Crew at a time; the Crew switcher (shown only with 2+ Crews)
changes it. Attendance summaries go to every Crew; a class photo and its feed post go only to the
Crews ticked on the post screen (default: all; the last choice is remembered under
`crews.lastPhotoChoice`). A Crew's summary carries the id of the photo **in that Crew** (`photos/{id}`, the
one its feed post points at): the class's photo, or if that Crew didn't get that one, the earliest photo
of the class it did get. In a Crew that got none, the summary carries `hasClassPhoto: true` and no photo id
(`CrewFanout`), which scores the same (attended, Verified). My own sessions on my phone (Home, my calendar)
keep the archive's id (`PhotoRecord.id`), which means nothing to anyone else. Which Crews got a photo is kept on the
phone (`PhotoRecord.sharedCrewPhotoIDs`; photos shared before several Crews count as posted to the
first circle, `CrewPhotoSharing`).

**Listener sets.** `SyncProvider` caches one `FirebaseSync` per Crew. The Crew on screen gets the full
listener set; every other Crew a light one (`CrewListenerPlan`, table under "Reads" below), plus its
reactions and comments while its photos are being looked at (`SocialModel.followConversations(in:)`).
What a snapshot has is in `GroupSnapshot.loaded`: an empty list may mean "not loaded". Home
(`AppDataModel`) and `SocialModel` both observe the selected Crew's instance, so its listeners
(`SnapshotHub`) are attached once and feed both. Switching Crews attaches the new Crew's full set
(`useListenerSet`); the Crew it replaces keeps its full set for the rest of the run (at most the 2
most recently shown, `SyncProvider.keptFullSets`), so switching back and forth reads only changes.
Older ones drop back to light. Observers stay subscribed. In fake data mode every Crew's listeners
are removed. Joining, creating or leaving a Crew calls `AppDataModel.reload()`, which re-points
`SocialModel` too, so Home and the Feed switch without a relaunch.

Creating or joining a Crew switches "Use fake data" off. CI: the archive job, except for pull requests, decodes the
`GOOGLE_SERVICE_INFO_PLIST_B64` secret into `App/` before `xcodegen generate` (any file in `App/` becomes a
bundle resource); the test job never has it. `.gitignore` excludes `GoogleService-Info*.plist`.

### Code

| File | What |
| --- | --- |
| `Sync/FirebaseBootstrap.swift` | Configure only when the plist exists |
| `Sync/FirebaseSync.swift` | `SyncService` on Firestore; anonymous auth (`FirebaseIdentity`); the listeners; every command |
| `Sync/SharedPhotoCache.swift` | Pure: friends' photos kept in memory and in Caches/SharedPhotos |
| `Sync/SnapshotHub.swift` | Pure: `SnapshotAssembler` (joins the listeners) and `SnapshotHub` (latest snapshot, observers, commands) |
| `Sync/FirestoreSocialLayout.swift` | Pure: social doc ids, field mapping, minimal updates |
| `Sync/CircleService.swift` | Create / join / leave / rename; members listener |
| `ClassSync/SyncProblem.swift` | Pure: an error's code → the kind of problem, the words for it, and the owner's hint |
| `Sync/SyncTrouble.swift` | Every error on its way to a screen goes through here; keeps the last one's code for Debug; signs in once at a time (`SignIn`) |
| `Sync/SyncProvider.swift` | Which sync to use; one `FirebaseSync` per Crew; Crew state for the UI |
| `Sync/CrewListenerPlan.swift` | Pure: full vs light listener sets and their time bounds |
| `ClassSync/PendingWrites.swift` | Pure: writes the server hasn't answered yet, and what to do with a refused one |
| `ClassDomain/Songs/` | Pure: the song on a post, which part plays, which links are taken, which artist was typed (`ArtistSongs`), the order of found songs, and the switch that turns clips off (`SongPlayback.isOn`) |
| `ClassSync/Songs/` | Song search: the protocol, Apple's (limits, regions, an artist's songs, reading answers), a made-up one with a made-up tone, and `RealSongSearch`, the app's: it asks Apple, except for the made-up songs, which it knows by their exact links |
| `Sync/Songs/SongSearch.swift` | Which search to use, and the network session for Apple's |
| `Data/SongNotices.swift` | Photos that reached a Crew without their song, until a screen has said it |
| `Data/ReloadQueue.swift` | Pure: overlapping reloads publish in order, only the newest does |
| `Sync/FirestoreLayout.swift` | Pure: collection names, doc ids, field mapping, publish ledger, `CircleStore` (Crew list) |
| `Data/CrewPhotoSharing.swift` | Pure: which Crews got each class photo (from `PhotoStore`) |
| `Photos/ProfilePicture.swift` | Profile picture: square crop + JPEG ≤ 20 KB, kept in Application Support/Profile |
| `ClassDomain/Joining/InviteCode.swift` | Pure: invite codes, name rules |
| `ClassSync/JoinFlow.swift` | Pure: which joining screen comes next, a Crew being made (`CrewStart`), who sits where |
| `Data/JoinFlowModel.swift`, `Data/CrewActions.swift` | The joining screens' state, and what they ask of the server |
| `Features/Joining/` | Welcome, name, code, picture and name, seats, you're in, reminders |
| `Sync/FirestoreSelfTest.swift` | Debug-only offline Firestore round trips (sessions, photos, social), run by the unit tests |
| `Features/Circle/CircleView.swift` | Settings → Your Crews: code, members, leaving, and the way into another Crew |
| `firebase/firestore.rules` | Security rules (pasted by hand, Part A step 5) |
| `firebase/tests/` | Tests of the rules for songs, class counts, old photos, leaving, removing, invite codes, the bet and limits, on the Firestore emulator |

**Testing the rules.** `rules.yml` runs `firebase/tests` on GitHub when something in `firebase/` changes. Here it
needs Node 22 and Java 21 or later, and ports 8787, 4477 and 4577 free:

```
cd firebase/tests
npx -y firebase-tools@14.27.0 emulators:exec --project demo-tendance --only firestore "node songs.test.mjs && node crew.test.mjs && node limits.test.mjs"
```

It uses a made-up project and never touches the real one. The warning about a missing rules file is expected: the
test loads `firestore.rules` itself. `crew.test.mjs` can also try older rules (`RULES=<file> EXPECT=before`): then it
checks that they refuse only the new writes.

Writes (`publish`, `publishPhoto`, every social command, leave, rename) are offline-first: they go into
Firestore's local cache at once and are sent when online; the methods don't wait for the server. `PublishLedger` remembers what was
written so Home's frequent reloads don't rewrite unchanged sessions. Builds before 22 Dec 2026 sent the
archive's photo id instead of the Crew's. After the update, a Crew gets this week's classes with a photo
once more, with the right id (at most one write per such class per Crew: 12 for 12 classes with a photo in one
Crew, 120 in ten). Classes from before this Monday aren't written again only because their photo is said
differently (`CrewFanout.canStay`): friends' photos are shown for this week only, and both forms count the
same. Any other change to them still goes out, with the right id. Create and join need the network (they
check the code with the server first).

**Creating twice.** Offline, a write waits in Firestore's queue without an answer, and trying again would make
a second Crew. So `CircleService.create` saves what it's making first (`crews.starting`: group id, code, name),
waits 30 s for the answer, and on the next try reads the code from the server: it leads to that group (it
arrived: done, renamed if another name was typed), or to nothing (the same group is sent again under the same
id). A Crew that arrived after the app was closed is added when the app comes to the front
(`SyncProvider.finishStartedCrew`). A name typed later is saved with it (`CrewStart.wantedName`), and the Crew
gets it on arriving. Typing the name of a Crew I'm in already asks first (`JoinFlowModel.twin`): it can be one
that was found after its screen was closed. Until that is answered the name isn't sent, and doesn't go to a Crew
that arrives. Joining twice is refused by the rules, and then my own member doc, which
only a member may read, says that I'm in.

**Signing in failed.** That comes before anything is saved or sent, so there is no half-made Crew, and the next
try asks Firebase afresh. Two calls at the same moment share one sign-in (`SignIn`), so a phone can't become two
people.

**Errors in words.** `SyncTrouble` turns every error from Firebase or the system into a `SyncProblem`; the whole
error only goes to the log on the phone. Social commands don't wait for the server, so a write it refuses later
can't be said on the screen it came from: it is logged and shows under "Last Crew problem".

**The saved Crew list** is read again when the app comes to the front and before every change
(`SyncProvider.readSavedAgain`): the app can start before the phone is first unlocked, when nothing saved can be
read. Damaged data is copied to `<key>.unreadable` before it's replaced (`SavedJSON`).

### Social commands: rules run on the phone

The server enforces nothing but the security rules, so every social command in `FirebaseSync` runs
through the same reducer as `FakeSync` (`GroupSnapshot+Social.swift` in ClassSync, which calls the
pure rules in ClassDomain):

1. Sign in, and wait for the first snapshot of the Crew (from the cache this is instant; only a phone
   that never synced the Crew and is offline waits, up to 15 s, then gets "This Crew hasn't loaded
   yet"). In a Crew that isn't on screen, votes and everything about photos, reactions and comments work
   too; the bet and the season don't (`GroupSnapshot.loaded`, "Listener sets" above). A command never
   runs on a snapshot that lacks what it checks: the reducer throws `SocialError.notLoaded`.
2. Apply the command to the latest snapshot (`SnapshotHub.apply`, under a lock), as me, at the phone's
   clock and calendar. A broken rule throws `SocialError` and nothing is written.
3. Write only the objects the reducer returned, as the smallest change: a new doc, a delete, or an
   update of single fields and map entries (`commentUpdate`, `proposalUpdate`, `cancellationUpdate` in
   `FirestoreSocialLayout`). So a vote touches only `votes.<my uid>`, never anyone else's vote.

`publishPhoto` writes the photo and its feed post in one batch; the post goes through the reducer's
`addPost` first. `observeGroup()` and the commands share one listener pipeline per circle
(`SnapshotHub`); every observer gets the same snapshots.

**Photos.** `photoData(id)` (Feed cards, profile pins) returns the JPEG from `SharedPhotoCache` (memory,
then disk), else reads `photos/{id}` once (Firestore answers from its offline cache when it can) and caches
it. My own photos are cached when posted. Ids from other people are checked (`isValidDocID`) before they
reach Firestore.

A photo's selfie sits in the same doc and is cached next to it, so showing both is one read
(`selfieData(id)`); that a photo has none is remembered too. My own shared photos show the selfie the Crew
has, not the one in my archive, so I see it when a selfie was refused (`SocialModel.selfie`).

**Writes the server refuses.** Firestore keeps unsent writes across relaunches, but not their answer: a
write refused after the app was closed just disappears. So photos, drawn signatures and "Not on this
week" flags are also kept in `PendingWrites` (UserDefaults, `sync.pendingWrites.v1.<crew>.<uid>`) until
the server has them. The completion handler clears an entry; whatever is left is checked at launch and on
foreground (`SyncProvider.settlePendingWrites`: wait for Firestore's queue, then one read per entry), not on
other reloads. When the rules don't let me read the answer, the entry is forgotten after 5 such looks. Leaving
a Crew forgets its entries for good, also one being checked at that moment (`FirebaseSync.markLeft`). A
photo, signature or bet that isn't there is sent again under the same ids without its selfie or strokes,
at most twice (a photo with a song: first without the song only, so once more). A photo with a song that isn't
there at launch, without a refusal heard, may never have left the phone, so it first goes out whole once
more. A flag is forgotten by the publish ledger, so the next reload sends it again. If a photo is
still refused, it stops counting as posted to that Crew, and my summary there points at another photo of the
class the Crew has, or says `hasClassPhoto`. The JPEG comes from the phone's archive.

**Deleting a photo.** `SocialModel.deletePhoto` asks each of my Crews that has the photo, one by one
(`FirebaseSync.deletePhoto`), so one that fails keeps its copy and can be tried again. Per Crew it deletes
`feed/{id}` and `photos/{id}` (the selfie is in that doc) as two writes: the rules refuse deleting a doc that
isn't there. The deletion is kept in `PendingWrites` until the server has neither doc, also across a relaunch,
and is never given up. It takes the place of a post of that photo still waiting there, so a retried post
can't bring it back. The photo then no longer counts as posted (`PhotoStore.markNotShared`), and the next
reload publishes my summary with `hasClassPhoto: true` instead of the photo's id, or with another photo of that class the
Crew still has. The archive keeps the photo and its selfie. Friends' phones drop the post when the feed
listener reports it gone, together with their downloaded copy (`SharedPhotoCache`). Reactions and comments by
others stay in Firestore, as only their authors may touch them, but no screen shows them without the post. A
weekly page a friend's phone already saved keeps its photo of the week. No rule had to change.

**Old photos** (`PhotoCleanup`, `FirebaseSync.deleteOldPhotos`). There is no server, so phones clean up, on a reload:

- Each phone deletes its own `photos/{id}` once the week after the photo's week is over, a day and a half later for
  friends in other time zones: a photo of Monday 11 to Sunday 17 January goes from Tuesday 26 January 12:00. Until then
  the recap, the weekly page and Stories have it. The ids are remembered (`sync.photoCleanup.v1…`). Rules from before
  28 December 2026 allow this too.
- Nothing goes on the phone's word alone, since its clock can be wrong. The server's time (`ServerClock`) must also be past
  that moment, and the photo's `createdAt`, which the server set, before the week's end. One that was sent late goes a
  week or more later. Offline, or without an answer, nothing is deleted.
- Once a week each phone also looks for photos that arrived more than 15 days ago, whoever took them (someone left, or
  never opens the app), and deletes up to 50. The rules let any member do that after 14 days; older ones refuse.

Only the photo goes. Its feed post, caption, reactions, comments and the `photoId` on the summary stay, so scores,
seals and badges don't change. Nothing on a phone is deleted: my photos stay in my archive, and pages, yearbooks and
downloaded copies keep theirs. A phone that wasn't opened until after that has the recap without friends' photos.

**How many classes are coming** (`DueClasses`, `FirebaseSync.shareDue`). My member doc in each Crew has `due`: the day my
app last made results (`from`), my time zone, one digit per day for 35 days, and `away` (below). No names, no times. Which
time zone is shared is decided in one place (`DueClasses.sharedZone`). Off, test and
deleted classes aren't in it, nor a class added after it started. It's written when it changes, normally on the first
run of a day, after the summaries. It isn't written while the phone's clock is more than 12 hours off the server's or
can't be compared with it, nor when what was there before can't be read. Then it stays wanted, and goes out when a
listener hears from the server again or at the next reload. Home doesn't wait for any of this: only the results before it are in the reload's queue.

Every phone compares it with the summaries there (`GroupSnapshot.normalise`). For each class too few it adds one
without a name (`SessionSummary.isUnreported`), which is pending from the middle of its day until 24 hours after it (in its
owner's time zone) and then missed. So in the week of a friend further east, already over, a Sunday that still runs is pending.
A summary that arrives late takes its place. A standing cancellation and days before joining
don't count; a phone from before this, or a field that can't be read, gives nothing. A phone that is offline adds
nothing that wasn't a miss when it last heard from the server (`GroupSnapshot.heardUntil`): the result may have arrived
there since. Not knowing which class it was, it breaks no streak of one class, but gives no Full term badge either.

`from` is why this never contradicts "not knowing isn't missed": the number only speaks for days that phone hasn't
spoken about itself. When it runs again, `from` moves to today; within minutes after a
class that ended around midnight, to the day before, since that class has no result yet. For the days before `from`, only
its own summaries count, and a result it lost isn't in them: not counted, on friends' phones neither. An empty `days` means the timetable couldn't be read.

After 35 days without a run nobody knows about the classes, and that person sits out of the bet (`isAway`) until the
app runs. `away` keeps such stretches, so a week that ended in one stays the same afterwards: only those of the running
semester and of the last two to three weeks (`DueClasses.neededSince`; at most 12), as no screen looks further back: the
recaps shown are of last week. A month or season recap has no screen; it would ask about the period's last moment, so
before one is built to be opened later than about a week after it, this has to be kept longer. A stretch that ends after `from`
comes from a wrong clock and is dropped.

**Results made while the app isn't on screen** (only with location on) are sent at once (`BackgroundResults`), in the half
minute iOS gives. They take a turn between the reloads (`ReloadQueue.add`) and never stop one. That starts no listeners: one read, plus the writes. What doesn't get out waits in Firestore's queue.

**When a week is final.** Nothing is frozen: every phone works a week out from the same docs, so they always agree.
Sunday's classes settle on Monday at midnight in their owner's time zone. After that a week only changes when a phone that hadn't run
since sends its real results. The saved weekly page follows that until the end of the next week, a yearbook until 7 days
after the semester.

**Leaving** (`SyncProvider.leave`). Either way the Crew leaves the phone at once.

- *Keep them there:* only my member doc goes. My docs stay and nobody sees them; they're back when I join again.
- *Delete my things* (`CrewLeaving`): what to delete is saved first (`crews.leaving`). Then goes `due`, so
  that nothing new counts against me, then my feed posts, photos,
  reactions, comments, cancellations, summaries, my signature, and last my member doc.
  Offline or interrupted it goes on at the next launch or foreground; until then I'm still on the list. Joining again
  stops it, and the bet must be signed again. Rules from before 28 December 2026 refuse to delete comments (they get a tombstone) and
  cancellations. Then the rest goes, I leave the list, and the Crew stays in `crews.leaving`: it's tried again at each foreground
  (one refused read) until the new rules take it. Proposals, and my
  votes and reports on others' docs, always stay.

**A new invite code** (`SyncProvider.changeCode`). One transaction: the group's `inviteCode`, the new `inviteCodes` doc, and
the old one deleted. It needs the server, so there is always exactly one working code, and trying again after a lost
answer changes nothing twice. Members keep their `joinCode`, which is only checked when joining; their phones take the
new code from the group doc they listen to (`onInviteCode`). It costs 3 to 4 reads and 3 writes, plus one read on each
member's phone.

**Removing** (`SyncProvider.remove`). The Crew's creator deletes the member doc, in the same transaction as a new invite
code (one read and one write more). Their docs stay, unseen. The removed phone's
listeners are refused at the latest when it's opened next. It then reads its own member doc, and only a clear "doesn't
exist" from the server makes it forget the Crew and say so (`wasRemoved`): being refused alone never does, so a mistake
in the rules can't empty anybody's list. Under older rules that read is refused, and removing too. The notice offers to delete my
things there, by the same `CrewLeaving`: the rules let a former member find and delete their own photos, posts, comments,
reactions, cancellations, summaries and signature.

**Who is in the Crew** isn't known until the server has given this phone the list once (`GroupSnapshot.knowsMembers`):
just joined and offline there is only me in it, and Home doesn't say I'm alone.

**"Not on this week".** The mark is kept on the phone, inside the tracker's schedule
(`Schedule.notOn`). My summary for that class is published flagged to every Crew, also when the class is
still ahead: at once if it's less than two weeks away, otherwise by the first reload that is
(`CrewFanout.due`). The light listeners have no upper bound, so a break of two months sent in one go would be read again by
everybody at every cold open. The app reloads each time it's opened. **A phone that stays closed during a long
break** sends nothing more: for classes after those two weeks friends see no "Off", and they count for nothing, since
they aren't in the number of coming classes either. At the next open they are sent as off. Marks an older version sent
further ahead stay. Undoing it before the class ends deletes that summary from every Crew on the
next reload (`FirebaseSync.withdrawUndoneNotOn`: the publish ledger knows which ones were sent), unless
the class has a result by then, which overwrites it. The timetable itself never leaves the phone.

**Profile pins.** `setPinnedPhotos` runs the reducer's `setPinnedPhotos` and replaces `pinnedPhotos` on my
own member doc (newest first, one per photo, at most 200). The weekly pin cap (3) is the app's `PinPolicy`.
Pins are per Crew: only photos posted to that Crew.

**Profile pictures.** Taken with the camera or picked from the library, cropped square, 160 px, JPEG
≤ 20 KB (`ProfilePicture`). Kept on the phone and written as `profilePicture` (Bytes) on my member doc
in every Crew I'm in (and in a Crew I join later). Removing it deletes the field. Shown wherever an
avatar is; a member without one keeps the plain placeholder.

**Worn badges** work the same way: chosen on the phone (`crews.wornBadges`), written to my member doc in
every Crew and in a Crew I join later.

**Concurrent acceptances.** If the last two voters accept a proposal at the same moment, each phone
sees the other missing and neither closes it. Phones read such a proposal (open, but accepted by
every voter) as agreed at its latest acceptance, so all compute the same `effectiveFrom`
(`FirestoreLayout.settleRacedAcceptances`).

**Agreed proposals.** A phone goes by a proposal's `agreed` only if the acceptances of those who had to accept are in it
(`Proposals.confirmed`), once it has read the members, proposals and signatures. Members who joined, left or signed around
then don't undo it, and proposals agreed before this check keep their outcome.

**The bet (optional Agreement).** A new Crew has no Agreement (`agreement: ""`). Signing writes
`signatures/{my uid}` once; the signer is "in the bet" from the next Monday 00:00 (`effectiveFrom`,
computed on the signer's phone like a proposal's). Who must accept a proposal (`Bet.voters` in the
domain package):

| Situation | Agreement proposal | Season proposal |
| --- | --- | --- |
| At least one member signed | every signer (pending ones too) | every signer |
| Nobody signed yet | the proposer alone: it is agreed at once (next Monday) and the proposer's signature is written in the same batch | every member |

Members who haven't signed still show on the board but can neither accept nor decline (the proposer
can always withdraw). Signatures of people who left are ignored.

**Recaps.** Nothing is stored for recaps: each phone rebuilds them from the snapshot (`Recaps`,
`GroupSnapshot.recap`). Summaries are read whole; for the weekly recap's top posts the feed,
reactions and comments listeners read from *last* week's Monday, so last week's posts are still
there after the Sunday-night clear.

### Data layout (schemaVersion 1)

```
inviteCodes/{code}                       code: 6 chars, A-H J K M N P-Z 2-9
  groupId: string
  createdBy: uid
  createdAt: timestamp

groups/{groupId}                         auto id
  name: string (1–40)
  inviteCode: string                     its creator can change it, together with inviteCodes/
  createdBy: uid
  createdAt: timestamp
  agreement: string                      baseline, always ""; changes go through proposals/
  schemaVersion: 1

groups/{groupId}/members/{uid}           membership = this doc exists
  displayName: string (1–24)
  joinCode: string                       the code used to join; the rules check it
  joinedAt: timestamp
  profilePicture?: bytes                 square JPEG, app ≤ 20 KB, rules ≤ 30 000 bytes
  wornBadges?: [string]                  ≤ 3 BadgeKind raw values, in the order worn; absent = none
  due?: { from: "yyyyMMdd", zone: "America/Toronto", days: "02310…", away?: ["yyyyMMdd-yyyyMMdd"] }
                                         classes per day from `from` on: ≤ 35 digits; ≤ 12 stretches without a run

groups/{groupId}/summaries/{uid}_{occurrenceId}
  memberId: uid
  occurrenceId, classId, classLabel: string
  scheduledStart, scheduledEnd: timestamp
  minutesPresent: int
  status: "verified" | "estimated" | "lateCheckIn" | "unverified" | "missed"
  isTest, isCancelled: bool
  photoId?: string                       a photos/{id} in this group (the photo was posted here). Written by
                                         a build before 22 Dec 2026: the photographer's own archive id,
                                         which has no doc. It still means "photo taken"; show it as such
  hasClassPhoto?: true                   a class photo was taken but posted to other Crews only;
                                         only written when there is no photoId. Absent = false
  notOn?: true                           "Not on this week": counts neither way. Written together with
                                         isCancelled: true, so older builds leave it out of the score
                                         too; read back as not-on, not as cancelled. Absent = false
  resolutionNote?: string
  updatedAt: server timestamp
  schemaVersion: 1

groups/{groupId}/photos/{uid}_{uuid}
  memberId: uid
  jpeg: bytes                            app ≤ 110 KB, rules max 150 000 (Firestore docs max 1 MiB)
  selfie?: bytes                         small front-camera JPEG, ~20 KB, max 40 000
  takenAt: timestamp
  sessionId?, classId?: string
  createdAt: server timestamp
  schemaVersion: 1
```

**Everything that leaves the phone.** To each Crew I'm in, and nothing else of mine:

- *Me:* my name, the name of a Crew I make, profile picture, worn badges and pinned photos; when I joined and with which code; a random id Firebase
  gave this phone.
- *Each class with a result, or marked "Not on this week":* its name, ids, start and end, the result, minutes in class, whether there is a
  photo, and my note if I wrote one.
- *All other classes, as `due`:* the day the app last ran; the phone's time zone by name (like "America/Toronto", so a trip can
  show); how many classes I have on each of the next 35 days (0 to 9); and the first and last day of any period in which nothing
  was heard from the app after 35 days, this semester or in the last two to three weeks. No class names, times or places.
- *What I post:* photos with their selfie, time, class, caption, song and badge; reactions, comments and reports; cancellations, challenges
  and votes; suggested changes and my answers to them; my signature.

*The time request* (`ServerClock`): to compare the phone's clock, the app asks `https://firestore.googleapis.com/`, the server
Firestore already uses, for its headers and reads the date. The request has no content, no account, no Crew and no cookies. As with every
request, Google sees the phone's IP address and the standard headers iOS adds (the app's name and version, the iOS networking version
and the language). Once answered it isn't sent again until the app restarts.

Never: where I was, my places, rooms, the timetable, photos I didn't post. Apple gets song searches, and Apple's own ids of songs and artists ("Songs").

Social layer, all under `groups/{groupId}`. Times are the writer's clock (the reducer's `now`), not
server timestamps, so every phone replays the same rules on the same values.

```
feed/{uid}_{uuid}                        photo posts only; doc id = the photo's doc id
  authorId: uid
  type: "photo"                          other feed items are derived on each phone (FeedItem docs)
  photoId: string                        = the doc id
  sessionId?: string
  caption?: string                       one line, ≤ 10 words, no links (checked in the app)
  song?: {                               set at creation only, never changed. Never the audio
    trackId: int                           Apple's id, to look the song up again
    title, artist: string                  one line, app ≤ 100 characters and 400 bytes, rules ≤ 400
    url: string                            its Apple Music page: https, music. or itunes.apple.com
    previewUrl?: string                    its preview: https, audio….itunes.apple.com. Absent = only the label
    artworkUrl?: string                    its cover, 150 px: https, ….mzstatic.com. Absent = no cover
    start: number                          where the clip starts, 0–15 s; it plays 15 s, or to the end of a
                                           shorter preview (`SongClip`)
    explicit: bool
  }
                                         a song that breaks any of this is read as no song,
                                         except a bad cover: that is read as no cover
  badge?: string                         a BadgeKind raw value; never at creation, set, changed or
                                         removed afterwards by the author
  badgeAt?: { x, y }                     where the badge's centre sits, 0–1 of the photo from its top left;
                                         only with a badge, written in the same update. Absent = the
                                         default corner. Nothing else about a post ever changes
  createdAt: timestamp                   when the photo was taken (decides its feed week)
  schemaVersion: 1

reactions/{uid}_{sha256(itemId \n emoji)}  one doc per member, item and emoji, keyed by the member
  itemId: string                         FeedItem.id ("photo:…", "cancellation:…", "agreement:…", "season:…")
  memberId: uid
  emoji: string
  createdAt: timestamp
  schemaVersion: 1

comments/{uid}_{itemId}                  my one comment on an item (one per person per post)
comments/{uid}_re_{parentCommentId}      the photographer's one reply to a comment on their photo
  itemId: string
  authorId: uid
  text: string                           ≤ 10 words, ≤ 160 characters, no links (checked in the app)
  replyTo?: string                       replies only: the parent comment's doc id
  createdAt: timestamp
  editedAt?: timestamp                   set by the author with the new text
  deletedAt?: timestamp                  tombstone, set once by the author (the slot stays used); the doc
                                         itself goes only when its author leaves with their things
  reports: { <uid>: timestamp }          each reporter adds only their own entry, once
  schemaVersion: 1

proposals/{uid}_{uuid}                   agreement and season changes
  proposerId: uid
  createdAt: timestamp
  type: "agreement" | "season"
  text?: string                          type agreement
  season?: { id, name, start, end } | null   type season; null = no season
  acceptances: { <uid>: timestamp }      each member adds only their own entry; the proposer's is there at creation
  outcome: "open" | "agreed" | "declined" | "superseded"   changes once, from open
  closedAt?, effectiveFrom?: timestamp   set when it closes (effectiveFrom: agreed only, next Monday 00:00)
  declinedBy?: uid
  schemaVersion: 1

signatures/{uid}                         the Agreement's signers ("in the bet"); written once, by that member
  signedAt: timestamp
  effectiveFrom: timestamp               the Monday 00:00 after signedAt (writer's calendar)
  strokes?: bytes                        the finger signature (SignatureStrokes.encoded(): points
                                         scaled to the unit square, 4 bytes each), app ≤ 8 000 bytes,
                                         rules ≤ 8 192. Absent = signed without drawing
  schemaVersion: 1

cancellations/{uid}_{uuid}
  posterId: uid
  sessionId, classId, classLabel: string   the poster's own session
  scheduledStart, scheduledEnd, postedAt: timestamp
  note?: string
  challenge?: { challengerId, challengedAt, reason? }   set once, by someone else than the poster
  votes?: { <uid>: { keep: bool, at: timestamp } }     each voter writes only their own entry
  schemaVersion: 1

members/{uid}
  pinnedPhotos?: [ { photoId, classLabel, takenAt, pinnedAt } ]   profile pins, newest first, ≤ 200;
                                         written whole by the member (photoId: a photos/{id} doc)
```

Comments written before 21 Dec 2026 have `{uid}_{uuid}` ids and still load. Member docs may still
carry a retired `optedOutOfMissedPosts` field (missed classes are no longer posted): the app ignores
it, and the rules no longer let anyone change it.

### Reads

`observeGroup` runs one listener set per Crew (`CrewListenerPlan`), feeding one assembler: the full
set for the Crew on screen, the light set for each other Crew. Switching Crews swaps them.

| Listener | Full set (Crew on screen) | Light set (other Crews) | Why |
| --- | --- | --- | --- |
| group doc, members | all | all | small |
| summaries | all | `scheduledStart` ≥ this Monday 00:00 − 2 days | scoring covers the whole term; other Crews only show this week |
| cancellations | all | `scheduledStart` ≥ this Monday 00:00 − 6 days | a cancellation excludes its session from scoring forever, not just for 48 h; other Crews need this week's, and late last week's that can still be voted on |
| proposals | all | none | the settings in force are the baseline plus every agreed proposal |
| signatures | all | none | who is in the bet (one small doc per signer) |
| feed | `createdAt` ≥ last Monday 00:00 − 2 days | `createdAt` ≥ this Monday 00:00 − 2 days | the feed shows only this week; the weekly recap ranks last week's posts |
| reactions, comments | as the feed | none; `createdAt` ≥ this Monday 00:00 − 2 days while its photos are looked at | nobody else sees them |

"Not on this week" marks lie ahead of the light window, at most two weeks (`CrewFanout.due`): during a break
of a whole Crew that is up to 24 docs more per member (12 classes a week) in each set, instead of ~100 for a
break of 60 days.

The two-day slack covers friends a time zone or two away. A listener started last week keeps its
older start, which only means a few extra docs. If a social listener fails (rules not re-pasted), it
counts as empty so sessions still sync.

**Read estimate per app open.** Firestore bills one read per doc a listener returns when it is
attached, then one per changed doc. While the app runs (and after a short trip to the background:
the same query resumed within 30 minutes) only changes are read. A cold start, or coming back after
more than 30 minutes away, is billed like a brand-new query: every doc in each listener's result
again, even though the docs are in the phone's cache. That is the "cold open" below.
Assumptions: a Crew of 5, 12 classes a week each, week 8 of a term, ~6 photos a week each, a typical
amount of reactions and comments.

| Listener | Full set | Light set |
| --- | --- | --- |
| group doc + members | 1 + 5 | 1 + 5 |
| summaries | ~480 (5 × 12 × 8) | ~70 (this week, plus slack) |
| cancellations + proposals + signatures | ~15 | ~2 (cancellations only) |
| feed | ~60 (two weeks) | ~30 |
| reactions + comments | ~140 | – (~70 while its photos are looked at) |
| **one Crew** | **~700** | **~107** (~177 with its photos open) |

| My Crews | Reads per cold open | And looking at photos in every Crew | Same with full sets everywhere |
| --- | --- | --- | --- |
| 1 | ~700 | ~700 | ~700 |
| 10 (the most) | ~700 + 9 × 107 ≈ 1 660 | + 9 × 70 ≈ 2 300 | ~7 000 |

Going back to a Crew's photos within 30 minutes reads only what changed. So somebody in ten Crews who opens
the app cold three times a day and looks at every Crew's photos each time uses about 7 000 reads, 14 % of
the free daily allowance. A write still waiting from an earlier run costs one read to check.

Switching Crews: the first switch to a Crew in a run costs its full set, about 700 reads (its light
set's docs are billed again: the full set's queries are different ones). Switching back to one of
the last 2 shown costs only changes, because their full sets stay attached.

**The limit, plainly.** Spark allows 50 000 reads a day for the whole project, shared by everyone.
That is about 70 cold opens a day with 1 Crew each, or about 30 with 10 Crews each (about 20 when they
also look at photos in all ten; plus ~700 per first switch). 10 friends opening cold 3 times a day use ~21 000 with 1 Crew each, and ~50 000,
the whole allowance, with 10 Crews each (~70 000 with all their photos). Past it, sync pauses until midnight Pacific time; the app
keeps working offline and catches up the next day. The friends test (a handful of people, one or two
Crews each) is far below it; a large web of Crews would need the paid plan or a leaner design. Writes:
attendance goes to every Crew, so ~3 summary writes a day per person per Crew, 10 Crews ≈ 30 a day
per person, far below 20 000.

**What class counts and old photos add**, per person per day in a Crew of 5:

| | Before | Now |
| --- | --- | --- |
| Writes per Crew | ~3 summaries, ~2 for a photo and its post | + 1 class count, ~1 deleted photo |
| Reads per Crew | ~700 per cold open (~107 for a light Crew) | + up to 4 a day while the app is open (friends' counts), + 1 a week, + at most 1 per deleted photo |
| Reads, not per Crew | | + 1 each time results are sent in the background (location on) |

A cold open costs the same: the count is in a doc that's read anyway. The first run after the update deletes all my old
photos (a read and a write each, once). Leaving with my things costs a read and a write per doc, about 200 each after 8 weeks.

### What the rules enforce, and what they can't

Enforced:

- Only signed-in members (a `members/{uid}` doc exists) can read a group and everything under it.
- A non-member holding a code sees the group id, who made the Crew (a uid) and when; not its name, its
  members or how many there are. So the app can't show the Crew before joining, nor say that it's full.
- A non-member can read exactly one `inviteCodes/{code}` doc if they know the code; listing codes or groups
  is denied, so codes can't be enumerated by query.
- You can add only yourself as a member, and only with that group's code of today. A group can only be
  created in one batch with its own code doc and its creator's member doc.
- You write only your own member doc (name, profile pins, profile picture, worn badges and class counts), summaries
  and photos (doc id starts with your uid, `memberId` is you). Summary fields are type- and
  range-checked (`hasClassPhoto` and `notOn` must be bools); photos are capped at 150 000 bytes, their
  selfies at 40 000, profile pictures at 30 000 bytes (all must be Bytes); removing the picture is
  allowed. Worn badges are at most 3 short words. Class counts are at most 35 digits, a day, a time zone and 12 pairs of
  days: there's no room for a class name.
- **Only a Crew's creator, while in it, deletes somebody else's member doc.** You can always delete your own, and read your own
  even when it isn't there.
- **Photos:** you delete your own at any time; any member deletes one that arrived over 14 days ago. When it arrived
  (`createdAt`) must be the server's own time, so no photo can be dated out of reach. Every version of the app has sent it that
  way, also for photos taken offline.
- **Somebody who left or was removed** can read and delete their own photos, summaries, feed posts, reactions, comments and
  cancellations, by a query for theirs only. Nothing else in the Crew, and they can't add or change anything.
- **Docs you author are yours alone.** Feed posts, reactions, comments, proposals and cancellations are
  created only with your uid as the id prefix and in the author field, and only you can delete your
  feed posts, reactions, comments and cancellations. Nobody deletes a proposal. A feed post must point at your own photo, written in the same batch.
  Afterwards only its `badge` and the badge's place (`badgeAt`, two numbers from 0 to 1, only with a
  badge) can change, and only by you.
- **Reactions are keyed by member:** you can only add, change or remove docs `{your uid}_…`.
- **Comments:** one per person per item, and one reply per comment: the doc ids are fixed
  (`{uid}_{itemId}`, `{uid}_re_{parentId}`), so a second write is an update and is refused. A reply
  must be on your own photo post (its item id starts with `photo:{your uid}_`) and point at someone
  else's live, top-level comment on the same item (one extra lookup). Only the author edits (text and
  `editedAt` only) or deletes (a tombstone, once, after which nothing changes; or the whole doc, which the app does only when they leave or were removed).
  A report is an append: any member adds only `reports.<their uid>`, once.
- **Photo captions:** an optional string on your own feed post, length-capped.
- **Songs on photos:** optional, on your own feed post, at creation only. No other fields, lengths capped, the start
  from 0 to 15, and links only to Apple's hosts over https, so a post can't make a phone contact another server.
  Phones check the same when reading (`PostSong`, `AppleLinks`).
- **Proposals:** each member writes only their own acceptance (`acceptances.<their uid>`). Only an open
  proposal changes, and it closes once: as agreed (with the acceptance), declined (`declinedBy` is you)
  or superseded. Agreement text and season are shape-checked.
  Proposing, accepting and agreeing are dated at most 7 days back, and `effectiveFrom` at most 8 days after `closedAt`.
- **Signatures:** you create only `signatures/{your uid}`, once, with `effectiveFrom` at most 8 days after `signedAt`
  and at most 8 192 bytes of strokes; nobody edits one.
- **Cancellations:** the poster never challenges or votes. A challenge is set once, by someone else,
  carrying only their own vote to overturn; after that each member writes only `votes.<their uid>`.
- **Invite codes:** only whoever made the Crew, while in it, changes its code, and only in one write that adds the new code and
  deletes the old one. Groups can't be deleted.
- **Sizes and types.** Every field has a type and a limit, and unknown fields are refused. `createdAt` of groups, codes and
  photos, `joinedAt` and a summary's `updatedAt` are the server's time; a phone's own times are at most 2 days ahead.

Not enforced (and can't be with rules alone; the app enforces them through the shared reducer, so only a
modified app could break them):

- **Honesty of summaries and class counts.** A member can write any status, minutes and number of classes for themselves. The data is only as
  true as the phone that sent it. (The same is true for CloudKit later.)
- **Time windows.** Rules can't trust the phone's clock, and offline writes legitimately arrive late, so
  they don't check: the 48 h challenge and voting windows, posting a cancellation from 7 days before to
  24 h after the class, that a reaction or comment is on an item in *this week's* feed, or that
  `effectiveFrom` is a Monday. Timestamps in social docs are the writer's clock, within the limits above.
- **Who has a say in a proposal.** Rules can't list the members or signers. Phones check the acceptances when reading
  (`Proposals.confirmed`, above).
- **Item existence.** Rules don't check that a reaction's or comment's `itemId` is a real feed item
  (most items are derived on the phone and have no doc).
- **Reply targets on old comments.** A comment written before the fixed ids existed (`{uid}_{uuid}`)
  doesn't stop its author from adding a second one under the new id; the app still refuses it.
- **Text and emoji rules** (comments and captions: 10 words, no links; reactions: one emoji): only length
  caps, set 4× the app's limits because rules may count UTF-8 bytes where the app counts characters.
- **Vote eligibility beyond the poster.** Ex-members' votes and acceptances stay in the docs; the app
  ignores them (the domain counts current members only).
- **Concurrent closes.** Two phones closing the same proposal at once: the server takes the first and
  rejects the second (it is no longer open). Two last acceptances at once: settled when reading (above).
- **The code is the only gate.** Anyone who gets the code can join; there is no approval. Whoever made the Crew can change it.
- **Ex-members' data stays**, unless they chose to delete it when leaving or in the notice that they were removed. Photos go after two weeks all the same. Old summaries and social docs
  stay in Firestore; the app hides their sessions and photo posts because it shows current members only.
  Rules can't cascade deletes.
- **No rate limits.** A member (or someone with the plist creating their own circle) can spend the free
  quota. Spark has no billing, so the worst case is sync pausing until the next day.
- **Display names** aren't unique and aren't verified.
- **Pins.** Rules only check that `pinnedPhotos` is a list of at most 200; they can't look inside each
  entry or enforce 3 new pins a week (the app does both).
- **Profile pictures** are only size- and type-checked: rules can't see that the bytes are a JPEG,
  or that it's square.
- **Badges.** Rules can't check that you earned the badges you wear or put on a photo, only that they
  look like badge names (the app ignores names it doesn't know).
- **Songs.** Rules can't check that the title belongs to the preview or the page, or that the song exists.
- **"Not on this week".** Rules can't check when a class was marked or undone (the app: until it
  ends), so like the rest of a summary it is as honest as the phone. The Crew sees the flag.
- **Selfies and strokes** are only size- and type-checked, like profile pictures.
- **The class-photo fact.** `hasClassPhoto` is as honest as the phone that sent it, like the rest of
  a summary. Rules can't check it was sent only where there is no `photoId`.
- **The Crew limit (10)** is the app's: rules can't count one person's member docs across groups.
- **Brute-forcing a code** by `get` is possible in principle (887 million codes, each try a billed read);
  the quota makes it impractical, not impossible.
- **Rule lookups** are capped at 10 per request (20 per batch); each write here uses at most 3
  (a reply: membership plus its parent comment).

### Shared API added for stages 4-8

Landed before those stages were split up, so they don't change the shared models, the sync code or the
rules. Call these; if something is missing, say so rather than editing `ClassSync`, `Sync/`,
`firebase/` or the timetable models. Social calls on `SocialModel` return nil when done, otherwise the
message to show. They work the same with real and with fake data.

**Stage 4 (Home, Stories, Board, Me)**

| Call | For |
| --- | --- |
| `SocialModel.crewChoices`, `.crewSnapshots[crewID]` | "All": every Crew's latest state, the one on screen included. A real Crew is missing until loaded. Those not on screen have this week only: `feed(at:calendar:)`, `Scoring.weeklyLeaderboard` on `.summaries`, `.cancellations` with `cancellationStatus(_:at:)` for the vote card. Not the bet, the season or recaps |
| `GroupSnapshot.loaded` | `.conversations` missing: reactions and comments aren't loaded (don't show "no comments"). `.bet` missing: the same for the bet and the season |
| `SocialModel.followConversations(in:)` | Loads a Crew's reactions and comments while its photos are open: `.task(id: crewID) { await social.followConversations(in: crewID) }`. It runs until cancelled, then releases them |
| `toggleReaction(_:on:in:)`, `comment(_:on:in:)`, `reply(_:to:in:)`, `editComment(_:text:in:)`, `deleteComment(_:in:)`, `reportComment(_:in:)`, `vote(_:keep:in:)`, `challenge(_:reason:in:)`, `image(_:in:)`, `selfie(_:in:)`, `photoCaption(memberID:photoID:sessionID:in:)` | On `SocialModel`. `in:` is a Crew's id; leave it out for the Crew on screen. Take the `FeedEntry` from that Crew's snapshot |
| `SocialModel.name(_:)`, `.member(_:)`, `.profilePicture(_:)`, `.wornBadges(_:)` | Find people in any of my Crews |
| `DataFlags.fakeCrewCount = 10`, then `AppDataModel.shared.reload()` | Ten fake Crews, for the long list (`SeedData.crews`) |
| `CrewScreens.current(_:in:)` | A photo as one Crew has it now; nil when that Crew doesn't (any more). Never show or answer another Crew's copy under its name |
| `SocialModel.postCancellationEverywhere(_:)` | "Cancelled", to every Crew that doesn't have it. It can take 15 s to fail, long after the Crew on screen has it: present `PostCancellationView` from a view that stays |
| `NotOnThisWeekStore.classes(in:)` | My classes in a week as `PlannedClass`, upcoming and marked ones too (same ids as the summaries). Read `AppDataModel.shared.lastLoaded` in the same view so it redraws after a change |
| `NotOnThisWeekStore.set(_:for:)` | "It's not on this week" (`true`) and Undo (`false`), by class id. Offer it while `PlannedClass.canChangeNotOn(at:)` |
| `SessionSummary.photoID` | In a Crew's snapshot: the same id as in that Crew's feed (`FeedItem` `.photo(photoID:…)`), also for my own classes. In `AppDataModel.mySessions`: my archive's id (`PhotoStore.record(id:)`). A friend on an older build still sends an id that matches nothing: show "went" |
| `SessionSummary.notOnThisWeek` | The "Off" square, and "changed" on a friend's page. Its `scoringState` is `.cancelled`; check the flag first |
| `Motivation.entryAbove`, `.classesBehindAbove`, `.classesBehind` | "1 behind Jo" / "2 ahead" |
| `BadgeTone.of(_:)`, `BadgeCopy` | Drawing a badge |
| `FeedItem.badge`, `.shownBadgePosition` | The badge on a photo and where its centre goes (0–1 of the photo). Draw it with `SharedPhotoView(badge:)`, or `BadgeOnPhoto` for a picture at hand |
| `WornBadgesAvatar(memberID:name:size:)` | A round picture of 64 pt and up with the badges its owner wears; smaller ones stay a plain `MemberAvatar`. `WornBadgesRow` for a picture that fills its frame |

**Stage 5 (camera)**

| Call | For |
| --- | --- |
| `PhotoBudget.maxSelfieBytes`, `.targetSelfieBytes`, `.check(main:selfie:)` | Compress the selfie to about 20 KB, never over 40 000 bytes |
| `PhotoStore.add(_:occurrence:takenAt:selfie:)` | Keeps both. A selfie over the cap is dropped, so check first |
| `SocialModel.publishPhoto(_:caption:song:to:)` | It sends the record's selfie along |
| `PhotoStore.selfieData(for:)`, `SocialModel.selfie(_:)` | Showing it: the archive / a shared photo. The views are `SelfieInset` and, loading by itself, `PhotoSelfie` |
| `PhotoRouter.shared.show(occurrenceID:)` | The one way to the camera. It closes whatever is open first; a recap or new badge it closes hasn't been seen and comes back |

**Songs on photos**

| Call | For |
| --- | --- |
| `SongSearch.current` | The search to use, `search(_:early:)`: always Apple's real songs, also with fake data; only UI tests search made-up ones. Copies (karaoke, piano, lullaby…) come last (`SongOrder`). An artist's songs take up to 5 more requests (9 when nothing was found yet); `early` gets the first answer meanwhile, and `isCutShort` says that searching again may find more. Wait 0.35 s after typing; cancel the last search; show nothing for `CancellationError`, and `message` with `hint` under it for a `SongSearchError` |
| `PostSong(_:start:previewLength:)`, `SongClip.latestStart(previewLength:)` | The picked song and part. Pass the length the player measured |
| `FeedItem.song`, `PostSong.clip(previewLength:)` | The label, the link (`link`) and what plays |
| `SongSearch.current.audioURL(for:)`, `.freshAudioURL(for:)` | What the player opens for a post's song; nil = only the label. If it won't play, ask the second once |
| `SongSearch.current.coverData(for:)` | The picture for `Song.artwork`, `.largeArtwork` and `PostSong.artwork`. Not `AsyncImage`: Apple is never asked for a made-up song on an example person's photo |
| `SongNotices.shared.posts`, `.said(_:)` | Photos that arrived without their song, one entry per photo with its Crew ids. Say it with `PhotoPosting.doneWithoutSong(_:)` ("Posted to Lab Rats, without the song"), then call `said`. Deleting the photo or leaving the Crew removes its entry |

**Stage 7 (timetable)**

| Call | For |
| --- | --- |
| `TimetableEntry.recurrence` | `.weekly`, `.everyTwoWeeks(anchor:)` (any day in one of its weeks) or `.exactDates(_:)`; days are `CalendarDay(date, calendar:)`. Exact dates replace `weekdays`, but the term still bounds them, so widen the term to cover every date |
| `TimetableConversion.applyEdit`, `TimetableClass(entry:)` / `.update(from:)`, `TimetableSync.push` | Saving, as before. **An editor must start from `existing.entry.recurrence`**: a new `TimetableEntry` defaults to weekly |
| `TimetableEntry.placeID = ClassMeeting.noPlaceID` (the default), `.hasPlace` | A class without a place (every import). It is never tracked: with location on or off it follows the photo path (Unsure, then Missed after 24 h). Show "No place", not "Unknown place" |
| `MeetingRecurrence.includes(_:calendar:)` | Drawing the month calendar |
| `NotOnThisWeekStore.mark(_:)`, `.undo(_:)`, `.isMarked(_:)`, `.canChange(_:)` | "It's not on this week" and Undo on my real timetable (also while fake data is on). Throws `NotOnThisWeekError` (`message` is ready to show) once the class is over |

**Stage 8 (bet, recap, badges)**

| Call | For |
| --- | --- |
| `SignatureStrokes(strokes:)` | From the finger: points divided by the box's width and height |
| `Bet.paper(for:settings:at:)` | The bet to show me: the one my signature is for, or would be for. If a change is agreed for Monday, whoever hasn't signed sees that one. `Bet.textToSign(_:)` is the text a signature put down now is for |
| `SocialModel.proposeAgreement(_:strokes:seen:)` | Write, sign, send: proposes the text and stores my drawing on the signature it makes. Pass strokes only when `signature(myID)` is nil, else it is refused ("You already signed") and nothing is proposed. **Signing the first bet? Always pass `seen:`**, the text on my screen, also without strokes: if someone else is in the bet by now it is refused (`SocialError.notTheFirstBet`) and nothing is stored. Leave it out for a change |
| `SocialModel.signAgreement(strokes:seen:)` | Signs; thins the drawing if it's too long. Signing again with a drawing is refused, a signature never changes. **Always pass `seen:`**, the text on my screen: if my signature would be for another bet by now it is refused (`SocialError.betChanged`) and nothing is stored |
| `AgreementSignature.strokes` | Drawing it; nil = signed without one |
| `Badges.earned(by:sessions:terms:calendar:at:crew:joined:)`, `.tallies(_:)`, `.joined(_:)` | The shelf (`HomeStats.badges` has mine), and how often each. Pass `crew:` and `joined:` for Full house and Getting better |
| `WornBadges.maxWorn`, `.validate(_:earned:)`, `SocialModel.setWornBadges(_:)` | Wearing up to 3, in every Crew |
| `SocialModel.setPostBadge(_:at:on:in:)` | A badge on my own photo, in every Crew that has it, also last week's photo; `at:` a `BadgePosition(x:y:)` (0–1 of the photo, the badge's centre; nil = the default corner). A nil badge removes both |
| `RecapCenter.onHome(now:)`, `.open(_:)`, `.close()` | Last week's recap: it waits on top of Home, for the Crew on screen only, until it's watched or its week isn't the last one any more. Waiting and open are two states (`RecapTurn`) |
| `BadgeCenter.look()`, `ScreenTurn.current` | A new badge's moment comes by itself, so only when nothing else is on screen, after last week's recap and one per opening of the app (`OpeningTurn`). Anything new that covers the screen by itself must ask the same |

Below the app layer, `SyncService` has the same calls for one Crew: `publishPhoto(_:selfie:metadata:)`,
`selfieData(_:)`, `proposeAgreement(_:strokes:seen:)`, `signAgreement(strokes:seen:)`, `setWornBadges(_:)`,
`setPostBadge(_:at:on:)` and `unpublish(_:)`; `FakeSync` implements them all. `seen` is checked in the
reducer against what this phone has at that moment, and nothing about it is written to Firestore. The
calls without `seen` still exist and check nothing.

What `seen` can't catch: two phones that are both offline, or haven't heard of each other's last change
yet. Each signs what it shows, both writes are accepted, and on Monday the bet that was agreed last
applies to both signatures.
