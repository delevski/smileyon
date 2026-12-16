# Uploads in the background: design

Date: 16 December 2026. Status: waiting for the owner's approval.
An addition to `2026-12-12-scan-speed-background-design.md` (branch `scan-speed`), stage E. It does not change that document's order: stage D, then stage E (the background scan), then this.

## Why

The owner (16 December 2026): loading photos is very slow, and keeping the customer in front of an open app with the screen on is not acceptable; scans and uploads should run in a background service. Stage E of the scan-speed design already covers the scan. Uploading the picks is not covered: it runs only while the app is open, and it can take long (originals of up to 25 MB each, up to 15 picks per year).

## How uploading works today (read from `scan-speed` at 5f08923)

- `AppState.uploadPicks` (`app/lib/main.dart`) uploads the picks one after the other on the app's main isolate through `Api.upload` (resumable session opened by the server, 4 MB chunks straight to the bucket). A pick that already has an object name is skipped.
- The object names reach the saved last run (`LastRun` in `scan_cache.json`) only once, after the whole loop. If the process dies in mid-upload, the names of the photos already uploaded are lost: the next upload sends them again (a second copy in the bucket, and a second count against the 400 uploads per user per day).
- Nothing continues an interrupted upload. The customer has to press "העלו את הנבחרות" again. The `upPending` flag exists only for the return from Google sign-in.
- Nothing holds the process while the app is in the background, so Android may stop it or cut its network without notice.

## Goals

1. An upload goes on when the customer leaves the app or turns the screen off, with a notification that shows progress.
2. An upload that was cut (app swiped away, process killed, phone restarted) continues by itself the next time the app opens, from the next photo, without a button press.
3. No photo is uploaded twice because of an interruption.
4. The customer can cancel a running upload, also one that continued by itself (owner, 16 December 2026).

## Non-goals

- Uploading after the app was closed completely (see approach 2). The upload then waits for the next time the app opens.
- Any server change. The limits (25 MB per file, 400 uploads per user per day, 2000 per day overall) stay.
- A Wi-Fi only rule. Uploads go over mobile data as today (owner, 16 December 2026).
- iOS. It follows whatever stage E's iOS proposal concludes.

## Anti-goals

- A second service, a second notification channel or a second package next to stage E's.
- An upload that starts by itself when the customer never asked for one.
- An upload that goes on after logout, or under another account's token.
- Spend: nothing here may add a paid service or raise a limit.

## Approaches

1. **The stage E service also holds uploads (chosen by the owner, 16 December 2026).** The upload loop stays where it is, on the main isolate; the foreground service only keeps the process alive and shows progress. Small change, low risk, same limits as stage E: it ends when the activity is destroyed.
2. **A system background task (WorkManager) that uploads after the app is closed.** Survives a swipe and waits for the network by itself. Cost: the upload moves to a second isolate, with gallery access there and two processes' worth of code writing `scan_cache.json`. Several times the work, and a known source of corrupted state. Kept as a later option if customers are seen closing the app in mid-upload.
3. **No service, only not stopping when the app leaves the foreground.** Rejected: Android restricts background processes and their network without notice, and the customer sees no progress.

## Design

**Depends on stage E.** Built only after stage E's spike has shown that the service keeps the process working with the activity stopped and the screen off, and after stage E's product step exists. If the spike fails, this design is void and comes back to the owner.

**Service.** `uploadPicks` starts the same foreground service the scan uses and stops it on every exit (finished, failed, logged out, error). Notification text: `מעלה N מתוך M` while running; on finish one ordinary notification `ההעלאה הושלמה`, or `הועלו N תמונות, M נכשלו` when some failed. Tapping either opens the app. A scan and an upload never run together today (`busy`), so the service has one owner at a time.

**Which foreground service type.** Stage E reads Android's documentation for the type that fits on-device analysis. An upload is a network transfer, which may call for another declared type than analysis does; the plan for this work reads the documentation for Android 14 to 17 and states the type and its daily limits. Not assumed here.

**When the service cannot start** (notification permission refused, or the system refuses the start): the upload runs as today, in the open app only, and the screen says so in Hebrew. The exact line is the builder's, in the wording style of stage E's matching line for the scan.

**Saving as it goes.** After every uploaded photo its object name and time are written to the saved last run and the cache is saved (today: once, at the end). An interruption then loses at most the photo that was in flight.

**Continuing by itself.** A flag `upRun` in SharedPreferences is set when an upload starts and cleared when it ends in any way other than the process dying. On app start, after the picks are restored and with a token: when `upRun` is set and a restored pick has no object name, the upload starts again by itself, with the service, and skips what is saved. Without a token, or when the restored picks are all uploaded, the flag is cleared and nothing starts. Logout clears it. `upPending` (sign-in return) keeps its meaning.

**Cancel (added 16 December 2026, the owner's decision).** While an upload runs, the screen that shows its progress has a `ביטול` button and the service notification has a `ביטול` action. Cancel ends the loop after the photo in flight (its result is recorded if it arrives: the bytes were already sent), clears `upRun` so nothing continues by itself at the next start, stops the service and shows `ההעלאה בוטלה. הועלו N תמונות`. The uploaded photos stay uploaded; `העלו שוב` uploads the rest. Cancel is not logout: the account, the picks and the album stay.

**The photo in flight.** A photo whose upload was cut is uploaded again from its start; its partial resumable session is abandoned (the bucket's own lifecycle removes what is left; no server change).

## Verification (on the owner's phone, `.dev` variant, by `flutter run`; no APK)

Adding the service is native configuration, so it needs a new debug run, not a hot reload. With real picks and the owner signed in to the dev app:

1. Start an upload, leave the app, screen off: the count in the notification goes on, and the finished upload shows all picks as uploaded.
2. Swipe the app away in mid-upload, open it again: the upload continues by itself, and the bucket listing for that account holds each pick once.
3. Refuse the notification permission: the upload still works with the app open and shows the line.
4. Log out in mid-upload: the upload stops and nothing continues at the next start.
5. Cancel from the screen and, in another run, from the notification: the upload stops after the current photo, the line shows the count, nothing continues at the next start, and `העלו שוב` uploads the rest.

What stays untested is written in `CLAUDE.md` as untested.

## Versions and branches

On `scan-speed`, after stage E's product step (0.13.0+21), as 0.13.1+22, built by the session that owns that branch or handed to another one only when that branch is idle. Never two sessions on that branch at once.

## Calls made by the designer (not decided by the owner)

1. The flag name `upRun` and that it lives in SharedPreferences.
2. The notification texts above, and the cancel texts (`ביטול`, `ההעלאה בוטלה. הועלו N תמונות`).
2a. Cancel waits for the photo in flight to end; it does not abort the transfer (a 25 MB original can take a while on a slow network).
3. One cache save per uploaded photo (a save writes the whole file; with at most 15 picks per year this is a handful of saves per upload).
4. The upload continues by itself only when the app opens, never from a restart of the phone alone.
5. Version 0.13.1+22.

## Left to the builder

Where the service calls sit in `uploadPicks`, how the automatic continue is ordered against `restorePicks` and `_resumeUpload` in `init`, the Hebrew line for a service that could not start, and the test structure (fictional data only).
