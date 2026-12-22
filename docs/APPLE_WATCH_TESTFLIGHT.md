# Recall Apple Watch companion

The first companion supports watchOS 10 or later, including Series 8 on watchOS 26.2.
The containing app retains iPhone and iPad support from released build 12 and uses the existing Recall account and backend.
No backend or SQL migration is required for this companion.

## Device compatibility

Released Recall 1.0.8 (12) supports both iPhone and iPad (`UIDeviceFamily [1, 2]`). Apple rejected build 17 with error 90101 because it removed iPad support. Build 18 restores both device families and the original iPad orientation settings. Use build 18 for upload.

The archive verifier compares against `mobile/release/ios-device-support-baseline.json`, extracted from released build 12. Update that baseline only from a confirmed released archive; changing it cannot bypass Apple's compatibility rules. Run `python3 tool/test_ios_device_support.py` to verify the regression checks.

## Included behavior

- Today lists pending actions due today or overdue, using the app's existing IST dates.
- Upcoming lists future individual alerts, including an active five-minute snooze.
- Full action text is readable in a scrolling detail screen.
- Mark completed immediately hides the action on Watch. The command is queued and the iPhone persists the existing notification completion intent, cancels its alert, and syncs to the backend when online.
- Remind in 5 minutes schedules through the existing iPhone notification scheduler. It preserves the action's due date and needs iPhone notification permission.
- New note uses watchOS's native text input/dictation. Send to iPhone stores an editable draft in the signed-in account. Tap the Watch note banner on iPhone, review names/dates, then save normally. Sending does not automatically save an extracted action.
- The Watch caches up to 40 pending actions, prioritizing today, future actions, overdue items, then unscheduled tasks. Very large lists are reduced to stay below a 50 KB snapshot budget; full action titles are retained.

## Connectivity and privacy

The Watch is a companion, not an independently authenticated app. Open Recall on the paired iPhone after installation and sign in, then tap Sync with iPhone on Watch. No session cookie, password, API secret, or login token is sent to the Watch.

Queued commands carry a random scope for the current sign-in. The iPhone rejects another account's commands and commands from a prior logout. New account snapshots clear the Watch's previous cached list, draft, and pending commands. Offline cached content cannot be remotely cleared until the devices communicate again.

Commands and drafts are persisted locally. Native files are protected until first unlock after restart and excluded from backup. Notes in iPhone secure storage are account scoped. Deleting the Recall account also removes its local Watch drafts and command history. There are at most 25 unacknowledged Watch commands. Notes and completions can queue while disconnected. Snoozes target five minutes from the Watch tap; if delivery takes longer than five minutes they are rejected with an explanatory message rather than scheduling an unexpected late alert. Open the iPhone app to process queued changes when background execution is unavailable.

## TestFlight installation

1. Upload the containing iPhone archive using Xcode Organizer, then wait for processing.
2. Add that build to the existing TestFlight testing group.
3. On the iPhone paired to the Watch, update Recall using TestFlight.
4. Open Recall and sign in. Enable Recall notifications on the iPhone.
5. Open the iPhone's Watch app. Under Available Apps, install Recall if it has not installed automatically.
6. Open Recall on Watch and tap Sync with iPhone.

Developer Mode is not needed for TestFlight distribution. The Watch and iPhone targets must have matching marketing versions/build numbers. The Watch bundle ID is `com.touchmarkdes.recall.watchkitapp`, under the existing Touchmark team `T2C2X8GFX7`. Automatic signing may require Xcode to register that additional identifier and create a provisioning profile.

## Physical-device acceptance checklist

Use a disposable account and test actions.

- Today/Upcoming: compare title, person, IST date, date-only state and alert time with iPhone.
- Long title: detail scrolls without cutting off the final words.
- Complete: action disappears, its iPhone alarm is cancelled, backend action becomes done after sync; refresh does not restore it.
- Snooze: a five-minute iPhone notification is scheduled without altering the action's due date. Lock the iPhone and wear the unlocked Watch to test notification mirroring; check Recall is enabled under Watch > Notifications.
- Offline: queue a note/completion, reconnect and open Recall on iPhone; each applies once. An offline snooze older than five minutes must show the expiry message.
- Dictation: dictate an English note with an Indian name, inspect the text, send it, then edit/review/save on iPhone. Cancel review and confirm the draft remains.
- Account isolation: sign out/in to another test account, sync and confirm the old list and commands are not visible/applied. Sign back into the first account to recover its unreviewed phone drafts.
- Existing iPhone behavior: signup/login, recording/review/save, complete/reopen and ordinary reminder delivery still work.

Simulator screen checks and mocked protocol tests do not establish physical WatchConnectivity or notification delivery. Confirm those using the TestFlight build before releasing publicly.

## Local checks and build

From `mobile`:

```sh
flutter analyze
flutter test
swiftc -module-cache-path /private/tmp/recall-swift-module-cache ios/WatchShared/WatchProtocol.swift tool/test_watch_protocol.swift -o /private/tmp/recall-watch-protocol-test
/private/tmp/recall-watch-protocol-test
bash tool/build_ios_release.sh --build-name=1.0.10 --build-number=18 --no-pub
```

Use a fresh build number if 18 has already been uploaded. The archive helper verifies compatibility with the released device-family baseline, opaque icons and native symbols; the companion checks also verify the embedded Watch app, matching versions, and its icon/symbols. Open `mobile/build/ios/archive/Runner.xcarchive` in Xcode Organizer for validation and upload.

For simulator-only screen checks, stop the installed Watch app and run `python3 tool/seed_watch_simulator.py WATCH_SIMULATOR_UDID`. This writes disposable sample data only inside that simulator's app container. It has no network calls, login credentials, or release-app test bypass. Repeat with `--signed-out` to verify the signed-out screen. Record local queue changes after tapping Complete/Snooze/Send; actual phone acknowledgements and alert delivery remain physical-device checks.
