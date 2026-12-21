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
  writes per person.
- Opening the app keeps one live connection; the first time it reads every session in the circle once
  (a few hundred reads for 5 friends over a term), then only changes.
- A photo is ~60 KB, so 1 GiB holds roughly 15 000 photos.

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

Creating or joining a circle switches "Use fake data" off. CI: the archive job decodes the
`GOOGLE_SERVICE_INFO_PLIST_B64` secret into `App/` before `xcodegen generate` (any file in `App/` becomes a
bundle resource); the test job never has it. `.gitignore` excludes `GoogleService-Info*.plist`.

### Code

| File | What |
| --- | --- |
| `Sync/FirebaseBootstrap.swift` | Configure only when the plist exists |
| `Sync/FirebaseSync.swift` | `SyncService` on Firestore; anonymous auth (`FirebaseIdentity`); snapshot assembler |
| `Sync/CircleService.swift` | Create / join / leave / rename; members listener |
| `Sync/SyncProvider.swift` | Which sync to use; circle state for the UI |
| `Sync/FirestoreLayout.swift` | Pure: collection names, doc ids, field mapping, publish ledger, `CircleStore` |
| `Sync/CircleNames.swift` | Pure: invite codes, name rules |
| `Sync/FirestoreSelfTest.swift` | Debug-only offline Firestore round trip, run by the unit tests |
| `Features/Circle/CircleView.swift` | Settings → Your circle |
| `firebase/firestore.rules` | Security rules (pasted by hand, Part A step 5) |

Writes (`publish`, `publishPhoto`, leave, rename) are offline-first: they go into Firestore's local cache
at once and are sent when online; the methods don't wait for the server. `PublishLedger` remembers what was
written so Home's frequent reloads don't rewrite unchanged sessions. Create and join need the network (they
check the code with the server first).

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
  agreement: string                      "" until the proposals flow exists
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

**Planned** (social layer, Step 3; rules to be added with it), all under `groups/{groupId}`, members-only,
each person writing only their own docs:

```
feed/{itemId}                            photo posts, events ("lost their streak", missed class), cleared weekly
  authorId, kind, createdAt, weekStart, photoId?, sessionKey?, text?
feed/{itemId}/reactions/{uid}            one reaction per person per item: { emoji }
feed/{itemId}/comments/{commentId}       { authorId, text (≤ 10 words, no links), createdAt, reportedBy[] }
proposals/{proposalId}                   agreement changes: { authorId, text, createdAt, weekStart }
proposals/{proposalId}/votes/{uid}       { agree: bool }  applies when all members agree
challenges/{challengeId}                 cancellation challenges: { summaryKey, authorId, createdAt }
challenges/{challengeId}/votes/{uid}     { keep: bool }   majority within 48 h, ties keep it
```

### What the rules enforce, and what they can't

Enforced:

- Only signed-in members (a `members/{uid}` doc exists) can read a group, its members, summaries, photos.
- A non-member can read exactly one `inviteCodes/{code}` doc if they know the code; listing codes or groups
  is denied, so codes can't be enumerated by query.
- You can add only yourself as a member, and only with a code that points at that group. A group can only be
  created in one batch with its own code doc and its creator's member doc.
- You write only your own member doc (name only), summaries and photos (doc id starts with your uid,
  `memberId` is you). Summary fields are type- and range-checked; photos are capped at 150 000 bytes.
- Invite codes and groups can't be deleted; codes can't be changed or reused.

Not enforced (and can't be with rules alone):

- **Honesty of summaries.** A member can write any status and minutes for themselves. The data is only as
  true as the phone that sent it. (The same is true for CloudKit later.)
- **The code is the only gate.** Anyone who gets the code can join. There is no approval or kicking
  (the owner can delete member docs in the console).
- **Ex-members' data stays.** Leaving deletes only the member doc. Old summaries/photos stay in Firestore;
  the app hides them because it shows current members only. Rules can't cascade deletes.
- **No rate limits.** A member (or someone with the plist creating their own circle) can spend the free
  quota. Spark has no billing, so the worst case is sync pausing until the next day.
- **Display names** aren't unique and aren't verified.
- **Brute-forcing a code** by `get` is possible in principle (887 million codes, each try a billed read);
  the quota makes it impractical, not impossible.
- **Rule lookups** are capped at 10 per request (20 per batch); each write here uses at most 3.
