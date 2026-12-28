# ClassDomain

Pure-Swift attendance, scoring, streak and badge rules for Class Tracker, plus the sync
boundary. Foundation only: no UIKit, SwiftUI, CoreLocation, SwiftData or Combine, so it
builds and tests on Linux (`.github/workflows/domain.yml`).

| Product | Contents |
| --- | --- |
| `ClassDomain` | `SessionSummary`, `SessionStatus`, `Member`, `FriendGroup`, `TermRange`, `Season`, `PresenceInterval`; `Attendance`, `Scoring`, `Streaks`, `Badges` |
| `ClassDomain` (social, `Sources/ClassDomain/Social/`) | `FeedItem`, `Reaction`, `Comment`, `SettingProposal` (= `AgreementProposal`), `Agreement`, `Cancellation`; rules in `Comments`, `Reactions`, `Proposals`, `Cancellations`, `Feed`; errors `SocialError`, `CommentValidationError` |
| `ClassSync` | `SyncService` protocol (one instance per Crew), `GroupSnapshot` (one stream with everything) and its shared command reducer (`GroupSnapshot+Social.swift`), `FakeSync` (in-memory actor), `SeedData` (deterministic fake history with a social week; `SeedData.crews` gives two Crews, or up to ten); several Crews in `Crews.swift`: `CrewList` (my Crews, the one shown, at most 10), `CrewFanout` (what each Crew gets of my sessions), `PhotoCrewChoice` (which Crews get a photo) |

## Social rules in one place

- **Comments:** ≤ 10 words; a word is a whitespace-separated token with a letter or digit that
  isn't part of an emoji (emoji and punctuation are free); ≤ 160 characters; no links (any
  `scheme://`, `www.`, or a bare domain like `foo.com`, any two-letter TLD included). **One
  comment per person per post**, ever (deleting doesn't free the slot); the photo's author may
  reply **once to each comment** (same text rules; system posts take no replies). Only the author
  edits or deletes (a tombstone); anyone in the group reports, once each. Typed errors:
  `SocialError.alreadyCommented`, `.notPostAuthor`, `.cannotReplyToThat`, `.alreadyReplied`.
- **Photo captions:** optional, one line, same rules as a comment (`Captions.validate`).
- **Reactions:** exactly one emoji (any emoji, on any kind of post: teasing ones like 😂 are fine);
  one of each emoji per member per item; tapping again removes it.
- **Agreement and season:** one proposal type for both. Applies when every current member has
  accepted; anyone can decline. Week lock: a proposal agreed at `t` takes effect at the Monday
  00:00 after the week containing `t` (local time), so nothing changes mid-week.
- **Cancellations:** for the poster's own session, from 7 days before to 24 h after it. Anyone else
  can challenge within 48 h of the post (the challenge is their vote to overturn). Voters: every
  member except the poster. Overturned only by a strict majority of those voters within 48 h of
  the challenge; ties, abstentions and timeouts keep it. Not overturned = excluded from scoring
  (`Cancellations.apply` sets `SessionSummary.isCancelled`).
- **Feed:** shows only items created in the current Mon–Sun local week. **Missed classes are
  never posted** (the board shows them), and neither are lost streaks.
- **How a class counts** (`SessionSummary.scoringState`, `AttendanceProof`): location (half the
  minutes) counts it as attended; an in-app photo taken in the photo window (5 min before start
  to 5 min after end) counts it as attended even with no location, and alone earns the
  **Verified ✓ seal** (`hasVerifiedSeal`). Late check-in and the 24 h Unverified rule are
  unchanged. Hours come only from measured location minutes, so a photo-only class adds 0 hours.
  With several Crews the photo goes only to the Crews its taker picks; the others get the fact
  (`classPhotoTaken`, no photo id), which counts exactly the same (`hasClassPhoto`). Each Crew gets
  the id its own copy of the photo has (`CrewFanout.summaries(_:photos:)`), never my archive's.
- **A result for every past class** (`Backfill`): each app open walks the timetable from the
  last run to now and gives every finished class with no result an Unsure (`unverified`) one,
  never for classes from before the class was added, and nothing on the first run.
- **Which weeks a class meets** (`MeetingRecurrence`): every week, every two weeks from an anchor
  week (counted in calendar weeks, so year ends and clock changes don't shift it), or exact dates.
- **When a class starts and ends** (`ClassTime`): by the clock, so 9:00 is 9:00 on the day the clocks
  change too. A time that comes twice is the first; a class at a time that's skipped keeps its length.
- **"Not on this week"** (`NotOnThisWeek`): one class, marked or undone until it ends. Excluded
  from every score, streak and badge like a cancellation, without a vote; no result, never Missed.
  `SessionSummary.notOnThisWeek` tells the Crew.
- **Breaks** (`ClassBreaks`): every class on some days off at once, as "Not on this week" marks that know
  their break. Never from before today, nor a class that has started or has a result; undone from now on only, and what
  another break covers stays off.
- **Alerts** (`AlertPlan`): when each comes (never in class or at night), how often "Were you there?" is asked,
  and which get one of iOS's 64 places.
- **Badges** (`BadgeKind`, `Badges`): Early bird = every class before 9:00 attended in a week with at
  least 2; Full month = every class of a calendar month, at least 8; Photo streak = a photo in 10
  attended classes in a row; Full house = a day on which at least 3 Crew members had class and
  nobody missed one (for those who had class). They never change a score. Up to 3 kinds are worn
  (`WornBadges`).
- **What location may say** (`LocationVerdict`): a class without a place, put back on after it
  started, or without readings for more than 15 minutes of it (`ReadingCoverage`), ends Unsure, never Missed.
- **Signature** (`SignatureStrokes`): the bet's finger signature, at most 8 000 bytes.
- Servers are not trusted: every `SyncService` runs commands through the `GroupSnapshot`
  reducer, which calls these rules, before writing anything.

Every rule that depends on time takes `now` and, where days or weeks matter, a `Calendar`.
Nothing reads the clock or `Calendar.current`.

Run the tests without a Mac:

```sh
docker run --rm -v "$PWD:/src:ro" swift:6.0 bash -c "cp -r /src /pkg && cd /pkg && swift test"
```
