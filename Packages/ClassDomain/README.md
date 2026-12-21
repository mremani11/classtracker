# ClassDomain

Pure-Swift attendance, scoring, streak and badge rules for Class Tracker, plus the sync
boundary. Foundation only: no UIKit, SwiftUI, CoreLocation, SwiftData or Combine, so it
builds and tests on Linux (`.github/workflows/domain.yml`).

| Product | Contents |
| --- | --- |
| `ClassDomain` | `SessionSummary`, `SessionStatus`, `Member`, `FriendGroup`, `TermRange`, `Season`, `PresenceInterval`; `Attendance`, `Scoring`, `Streaks`, `Badges` |
| `ClassSync` | `SyncService` protocol, `FakeSync` (in-memory actor), `SeedData` (deterministic fake history) |

Every rule that depends on time takes `now` and, where days or weeks matter, a `Calendar`.
Nothing reads the clock or `Calendar.current`.

Run the tests without a Mac:

```sh
docker run --rm -v "$PWD:/src:ro" swift:6.0 bash -c "cp -r /src /pkg && cd /pkg && swift test"
```
