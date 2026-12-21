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
   **Add Firebase config if the secret exists** should print `Firebase project: classtracker-friends`
   (your project name), and **Package ClassTracker.ipa** should print `Firebase config: included`.
3. Download `ClassTracker-ipa`, install it as usual (SideStore or Sideloadly).
4. On the phone: **Settings** tab → **Your circle**. It should ask for your name, not say "Sync not set up".

If the build fails at "does not decode to a valid plist", redo steps 6 and 7 (the secret can be overwritten:
click the secret's pencil icon, paste again, **Update secret**).

### Is the plist a secret? (honest answer)

Not really. The plist is Firebase's *client* configuration: a project id and an API key that **every**
Firebase app ships inside its app bundle. Anyone who downloads the `.ipa` from the Actions page (the repo is
public, so: anyone) can read it. We keep it out of the repo mainly to keep it out of search engines and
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
- Opening the app keeps one live connection; the first time it reads every session in the circle once
  (a few hundred reads for 5 friends over a term), then only changes. Feed posts, reactions and comments
  are read for this week and last week only (last week's for the weekly recap); cancellations, proposals
  and signatures (a handful) are read whole.
- A photo is ~60 KB, so 1 GiB holds roughly 15 000 photos. A friend's photo is downloaded once (one read)
  when it first shows in the Feed or on a profile, then kept on the phone (see "Photos" in Part B).

Usage is in the Firebase console under **Firestore Database → Usage**. If a limit is hit, sync pauses until
the next day (midnight Pacific time) and the app keeps working offline.

### Things to know

- **Reinstalling can make you a new person.** The invisible account lives in the phone's keychain, which
  usually survives a delete and reinstall with the same Apple ID, but not always (and never on a new phone).
  If it happens: join again with the code; your old sessions stay under your old name until someone
  removes them in the console.
- **The invite code is the only key.** Anyone with it can join. Share it only in the group chat.
- **Nobody can kick someone out yet.** The owner can delete a member in the console:
  Firestore Database → Data → `groups` → the group → `members` → the person → delete document.

---

## Part B: How it works (developers)

### Switching

`App/AppDelegate` calls `FirebaseBootstrap.configureIfAvailable()` right after the tracker's `bootstrap()`.
It configures Firebase only if `GoogleService-Info.plist` is in the bundle; offline persistence is on
(`PersistentCacheSettings`, 100 MB). `SyncProvider` then picks the data source for `AppDataModel`:

| Debug "Use fake data" | Firebase in build | Joined a circle | Home shows |
| --- | --- | --- | --- |
| on | any | any | seeded fake history (`SeedData`) |
| off | no | – | my tracked sessions + fake friends (`FakeSync`) |
| off | yes | no | my tracked sessions + fake friends (`FakeSync`) |
| off | yes | yes | my tracked sessions + the real circle (`FirebaseSync`) |

The social screens (Feed, Agreement, comments, cancellations, profiles) follow the same switch through
`SocialModel`: fake data on → a seeded `FakeSync`; off → `SocialModel.liveSync`, which is
`SyncProvider.shared.firebaseSync` (nil, "No circle yet", when not set up or not joined).

**One listener set per circle.** `SyncProvider` caches one `FirebaseSync` per circle. Home
(`AppDataModel`) and `SocialModel` both observe that same instance, so its nine Firestore listeners
(`SnapshotHub`) are attached once and feed both. Joining or creating a circle, or leaving, calls
`AppDataModel.reload()`, which re-points `SocialModel` too, so Home and the Feed switch without a relaunch;
the old instance removes its listeners when both have let go of it.

Creating or joining a circle switches "Use fake data" off. CI: the archive job decodes the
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
| `Sync/SyncProvider.swift` | Which sync to use; circle state for the UI |
| `Sync/FirestoreLayout.swift` | Pure: collection names, doc ids, field mapping, publish ledger, `CircleStore` |
| `Sync/CircleNames.swift` | Pure: invite codes, name rules |
| `Sync/FirestoreSelfTest.swift` | Debug-only offline Firestore round trips (sessions, photos, social), run by the unit tests |
| `Features/Circle/CircleView.swift` | Settings → Your circle |
| `firebase/firestore.rules` | Security rules (pasted by hand, Part A step 5) |

Writes (`publish`, `publishPhoto`, every social command, leave, rename) are offline-first: they go into
Firestore's local cache at once and are sent when online; the methods don't wait for the server. `PublishLedger` remembers what was
written so Home's frequent reloads don't rewrite unchanged sessions. Create and join need the network (they
check the code with the server first).

### Social commands: rules run on the phone

The server enforces nothing but the security rules, so every social command in `FirebaseSync` runs
through the same reducer as `FakeSync` (`GroupSnapshot+Social.swift` in ClassSync, which calls the
pure rules in ClassDomain):

1. Sign in, and wait for the first snapshot of the circle (from the cache this is instant; only a phone
   that never synced the circle and is offline waits, up to 15 s, then gets "The circle hasn't loaded
   yet").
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

**Profile pins.** `setPinnedPhotos` runs the reducer's `setPinnedPhotos` and replaces `pinnedPhotos` on my
own member doc (newest first, one per photo, at most 200). The weekly pin cap (3) is the app's `PinPolicy`.

**Concurrent acceptances.** If the last two voters accept a proposal at the same moment, each phone
sees the other missing and neither closes it. Phones read such a proposal (open, but accepted by
every voter) as agreed at its latest acceptance, so all compute the same `effectiveFrom`
(`FirestoreLayout.settleRacedAcceptances`).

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
  inviteCode: string
  createdBy: uid
  createdAt: timestamp
  agreement: string                      baseline, always ""; changes go through proposals/
  schemaVersion: 1

groups/{groupId}/members/{uid}           membership = this doc exists
  displayName: string (1–24)
  joinCode: string                       the code used to join; the rules check it
  joinedAt: timestamp

groups/{groupId}/summaries/{uid}_{occurrenceId}
  memberId: uid
  occurrenceId, classId, classLabel: string
  scheduledStart, scheduledEnd: timestamp
  minutesPresent: int
  status: "verified" | "estimated" | "lateCheckIn" | "unverified" | "missed"
  isTest, isCancelled: bool
  photoId?: string                       a photos/{id} in this group
  resolutionNote?: string
  updatedAt: server timestamp
  schemaVersion: 1

groups/{groupId}/photos/{uid}_{uuid}
  memberId: uid
  jpeg: bytes                            ~60 KB, max 150 000 (Firestore docs max 1 MiB)
  takenAt: timestamp
  sessionId?, classId?: string
  createdAt: server timestamp
  schemaVersion: 1
```

Only summaries and photos leave the phone. No GPS, no place names or coordinates.

Social layer, all under `groups/{groupId}`. Times are the writer's clock (the reducer's `now`), not
server timestamps, so every phone replays the same rules on the same values.

```
feed/{uid}_{uuid}                        photo posts only; doc id = the photo's doc id
  authorId: uid
  type: "photo"                          other feed items are derived on each phone (FeedItem docs)
  photoId: string                        = the doc id
  sessionId?: string
  caption?: string                       one line, ≤ 10 words, no links (checked in the app)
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
  deletedAt?: timestamp                  tombstone, set once by the author (the slot stays used)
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

Reads (`observeGroup`): nine listeners feeding one assembler, attached once per circle.

| Listener | Reads | Why |
| --- | --- | --- |
| group doc, members | all | small |
| summaries | all | scoring covers the whole term |
| cancellations | all | a cancellation excludes its session from scoring forever, not just for 48 h |
| proposals | all | the settings in force are the baseline plus every agreed proposal |
| signatures | all | who is in the bet (one small doc per signer) |
| feed, reactions, comments | `createdAt` ≥ last Monday 00:00 − 2 days | the feed shows only this week (reacting and commenting need the item in this week's feed); the weekly recap ranks last week's posts |

The two-day slack covers friends a time zone or two away. A listener started last week keeps its
older start, which only means a few extra docs. If a social listener fails (rules not re-pasted), it
counts as empty so sessions still sync.

### What the rules enforce, and what they can't

Enforced:

- Only signed-in members (a `members/{uid}` doc exists) can read a group and everything under it.
- A non-member can read exactly one `inviteCodes/{code}` doc if they know the code; listing codes or groups
  is denied, so codes can't be enumerated by query.
- You can add only yourself as a member, and only with a code that points at that group. A group can only be
  created in one batch with its own code doc and its creator's member doc.
- You write only your own member doc (name and profile pins), summaries and photos (doc id starts
  with your uid, `memberId` is you). Summary fields are type- and range-checked; photos are capped at
  150 000 bytes.
- **Docs you author are yours alone.** Feed posts, reactions, comments, proposals and cancellations are
  created only with your uid as the id prefix and in the author field, and only you can delete your
  feed posts and reactions. A feed post must point at your own photo, written in the same batch.
- **Reactions are keyed by member:** you can only add, change or remove docs `{your uid}_…`.
- **Comments:** one per person per item, and one reply per comment: the doc ids are fixed
  (`{uid}_{itemId}`, `{uid}_re_{parentId}`), so a second write is an update and is refused. A reply
  must be on your own photo post (its item id starts with `photo:{your uid}_`) and point at someone
  else's live, top-level comment on the same item (one extra lookup). Only the author edits (text and
  `editedAt` only) or deletes (a tombstone, once, after which nothing changes); nobody can hard-delete.
  A report is an append: any member adds only `reports.<their uid>`, once.
- **Photo captions:** an optional string on your own feed post, length-capped.
- **Proposals:** each member writes only their own acceptance (`acceptances.<their uid>`). Only an open
  proposal changes, and it closes once: as agreed (with the acceptance), declined (`declinedBy` is you)
  or superseded. Agreement text and season are shape-checked.
- **Signatures:** you create only `signatures/{your uid}`, once, with `effectiveFrom` after `signedAt`;
  nobody edits one.
- **Cancellations:** the poster never challenges or votes. A challenge is set once, by someone else,
  carrying only their own vote to overturn; after that each member writes only `votes.<their uid>`.
- Invite codes and groups can't be deleted; codes can't be changed or reused.

Not enforced (and can't be with rules alone; the app enforces them through the shared reducer, so only a
modified app could break them):

- **Honesty of summaries.** A member can write any status and minutes for themselves. The data is only as
  true as the phone that sent it. (The same is true for CloudKit later.)
- **Time windows.** Rules can't trust the phone's clock, and offline writes legitimately arrive late, so
  they don't check: the 48 h challenge and voting windows, posting a cancellation from 7 days before to
  24 h after the class, that a reaction or comment is on an item in *this week's* feed, or the Monday
  `effectiveFrom`. Timestamps in social docs are the writer's clock.
- **"Everyone in the bet accepted."** Rules can't list the members or signers, so a modified app could
  mark a proposal agreed before every voter accepted, accept without having signed, or supersede one
  without proposing a newer one. They also can't check that a signature's `effectiveFrom` is really the
  next Monday, or that there was an Agreement to sign.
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
- **The code is the only gate.** Anyone who gets the code can join. There is no approval or kicking
  (the owner can delete member docs in the console).
- **Ex-members' data stays.** Leaving deletes only the member doc. Old summaries, photos and social docs
  stay in Firestore; the app hides their sessions and photo posts because it shows current members only.
  Rules can't cascade deletes.
- **No rate limits.** A member (or someone with the plist creating their own circle) can spend the free
  quota. Spark has no billing, so the worst case is sync pausing until the next day.
- **Display names** aren't unique and aren't verified.
- **Pins.** Rules only check that `pinnedPhotos` is a list of at most 200; they can't look inside each
  entry or enforce 3 new pins a week (the app does both).
- **Brute-forcing a code** by `get` is possible in principle (887 million codes, each try a billed read);
  the quota makes it impractical, not impossible.
- **Rule lookups** are capped at 10 per request (20 per batch); each write here uses at most 3
  (a reply: membership plus its parent comment).
