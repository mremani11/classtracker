# Class Tracker: tracking module

Swift source for the layered tracker described in the spec's "Automatic tracking" section.
Written 2026-12-20. **Not compiled yet:** there was no Mac or Swift toolchain available, so the first
GitHub Actions build will likely surface small compile errors to fix.

## Files

| File | What it does | Phase |
| --- | --- | --- |
| `App/Schedule.swift` | Places (buildings, gym, campus and home rings), weekly meetings, class occurrences | 1 |
| `App/TrackingStore.swift` | App Group storage, diagnostics log (JSON lines), visit records, heartbeat | 1 |
| `App/TrackingEngine.swift` | Regions, significant change, visits, approach and in-class tracking, leave detection, final statuses | 1 |
| `App/BackupReminders.swift` | Reminder 10 minutes into each class, cancelled on arrival; "I'm here" button | 1 |
| `App/HealthCheck.swift` | Checks Always, Precise, Background App Refresh, Low Power Mode, signing expiry on every wake | 1 |
| `App/AppDelegate.swift` | Launch wiring: the engine starts first, swipe-away warning, notification taps | 1 |
| `LocationPushExtension/LocationPushService.swift` | Takes a reading when a server push arrives, even if the app isn't running | 2 ($99) |
| `server/location-push-worker.js` | Cloudflare Worker cron that sends those pushes at class times | 2 ($99) |

## Info.plist (app target)

```xml
<key>UIBackgroundModes</key>
<array>
  <string>location</string>
  <!-- phase 2 only: <string>remote-notification</string> -->
</array>
<key>NSLocationWhenInUseUsageDescription</key>
<string>Class Tracker logs when you arrive at and leave your classes.</string>
<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
<string>Always lets Class Tracker log your classes without you opening the app.</string>
```

Do **not** add `NSLocationRequireExplicitServiceSession`; the classic APIs rely on the implicit session.

## Capabilities

- Phase 1 (free Apple ID): Background Modes > Location updates; App Groups (`group.com.example.classtracker`,
  change it). Try Time Sensitive Notifications; if free signing rejects it, remove it (reminders still work, they
  just don't break through Focus).
- Phase 2 ($99): add Push Notifications and Location Push Service Extension, plus the extension target.

## Wiring checklist

1. `@UIApplicationDelegateAdaptor(AppDelegate.self)` in the `App` struct.
2. Setup screen calls `requestPermissionsDuringSetup()`, then `requestAlwaysUpgrade()`, and won't finish until
   Always + Precise + Background App Refresh are all on.
3. Saving classes sets `TrackingEngine.shared.schedule`, which re-registers regions and reminders.
4. Test build: a "test class" toggle per meeting (`isTest`), and a log screen that shows and shares
   `TrackingLog.exportURL()`.
5. Test build A/B: also register one test place with `CLMonitor` and log its events next to the classic ones.

## Known limits (honest)

- A swiped-away app gets no background wake until reopened (Apple). The reminder covers it; the phase 2
  location push may too, which is untested.
- iOS keeps at most 64 pending local notifications per app, so reminders are scheduled 7 days ahead and topped up on each wake.
- Every number here (45 min approach window, 200 m worst accuracy, 3 min leave confirmation) is a starting
  guess to tune with the 12 tests in the spec.
