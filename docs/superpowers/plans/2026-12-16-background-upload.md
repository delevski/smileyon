# Uploads in the Background Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Uploading the picks goes on while the app is in the background, an interrupted upload continues by itself at the next app start, and no photo is uploaded twice because of an interruption (0.13.1+22, dev variant only).

**Architecture:** The upload loop stays on the main isolate in `AppState.uploadPicks`. It gains a per-photo seam, a save after every uploaded photo and a `upRun` flag that makes the next start continue. The foreground service that stage E builds for the scan is started and stopped around the loop; nothing new is added on the native side.

**Tech Stack:** Flutter 3.38.10, Dart, `shared_preferences`, the existing `ScanCache` / `LastRun`, and stage E's foreground service wrapper.

**Spec:** `docs/superpowers/specs/2026-12-16-background-upload-design.md` (on `main`). It extends `docs/superpowers/specs/2026-12-12-scan-speed-background-design.md` (on `scan-speed`), stage E.

## Preconditions (check before Task 1; stop and report when one fails)

- Branch `scan-speed` contains stage E's product step (0.13.0+21): a foreground service that starts with a scan and stops at its end. Tasks 1 and 2 do not need it; Task 3 does.
- No other session is working on `scan-speed` (`git status` clean in its worktree, no commit in the last hour by another session, the owner confirms).
- `main` is merged into `scan-speed` first, so the spec and this plan are on the branch.

## Global Constraints

- Work only on branch `scan-speed`, in its worktree. No push, no merge to `main`, no Cloud Build, no release build, no deploy.
- No APK for distribution. Device checks run by `flutter run` on the owner's phone, `.dev` variant (`CLAUDE.md`, "No APK and no Cloud Build per change").
- Never run `flutter` inside the worktree: tests and analysis run in a scratch project built as `CLAUDE.md` (Commands) describes. No new analyzer issue above the branch's baseline; every existing test keeps passing.
- No new package, no second service, no second notification channel. No change to `server/`.
- Server limits stay: 25 MB per file, 400 uploads per user per day, 2000 per day overall. Uploads go over mobile data as today.
- UI and notification text is Hebrew only; the exact strings are in the tasks and are used verbatim.
- Tests use fictional data only. Secrets, tokens and the owner's photos never enter a test, a log, the repo or a report.
- Code style: match the dense single-line style of `app/lib/main.dart`.

## Review Focus

1. Logout, or a token that changes, in mid-upload: the loop stops after the photo in flight, writes no object name under the other account and clears `upRun`. Test in Task 2.
2. A cache save that throws after an uploaded photo: the upload goes on with the next photo, and `busy` is released at the end. Test in Task 1.
3. `upRun` set at start but nothing to continue (no restored picks, photos gone from the gallery, every pick already uploaded, no token): the flag is cleared and no upload starts. Test in Task 2.
4. `upRun` and `upPending` both set at start: exactly one upload runs. Test in Task 2.
5. A second `uploadPicks` call while one runs (the button during an automatic continue): the second returns at once and one loop runs. Test in Task 1.
6. Cancel tapped twice, or after the last photo ended: one final line, no error, `busy` released. Test in Task 3.

---

### Task 1: Per-photo seam, one loop at a time, save after every uploaded photo

**Files:**
- Modify: `app/lib/main.dart` (`AppState.uploadPicks`)
- Create: `app/test/upload_test.dart`

**Interfaces:**
- Produces: `@visibleForTesting Future<String?> uploadOne(Pick p, String token)` on `AppState`: everything today's loop does for one pick (original file, size and extension check, `Api.upload`, the re-encode fallback), returning the object name or null. `uploadPicks()` keeps its signature and its final `upMsg` texts.

- [ ] **Step 1: Write the failing tests** in `app/test/upload_test.dart`. Build the state the way `app/test/scan_control_test.dart` does (a subclass of `AppState` with a real `ScanCache` in a temp directory and fictional picks restored into `results` and `cache.last`), overriding `uploadOne`:

```dart
test('each uploaded photo is saved before the next one starts', () async {
  // 3 picks; uploadOne returns 'o1','o2','o3' and, on its 2nd call, reads the cache file from disk
  expect(objOnDiskDuringSecond, 'o1');
  expect(await objsOnDisk(), ['o1', 'o2', 'o3']);
});
test('a pick that already has an object name is not uploaded again', () async {
  expect(calls, ['p2', 'p3']); // p1 came back from the cache with obj
});
test('a failing cache save does not stop the upload; busy is released', () async {
  expect(st.busy, isFalse); expect(st.upOk, 3);
});
test('a second uploadPicks while one runs returns at once', () async {
  final a = st.uploadPicks(), b = st.uploadPicks(); await Future.wait([a, b]);
  expect(calls.length, 3);
});
```

- [ ] **Step 2: Run them and see them fail.** Run in the scratch project: `flutter test test/upload_test.dart`. Expected: FAIL (`uploadOne` is not defined).

- [ ] **Step 3: Implement.** Move the body of the loop's `try` into `uploadOne`. In `uploadPicks`: return at once when an upload is already running (a private `_uploading` bool, set and cleared in `try`/`finally`); after each successful `uploadOne`, write that pick's `obj` and `at` into the matching `LastPick` of `cache.last` and `await cache.save()` inside its own `try`/`catch`; drop the copy loop at the end. `busy` is released in `finally`.

- [ ] **Step 4: Run the whole suite and the analyzer.** Expected: `upload_test.dart` passes, no other test changes result, no new analyzer issue.

- [ ] **Step 5: Commit.** `git commit -m "fix(app): each uploaded photo is saved at once; one upload loop at a time"`

---

### Task 2: `upRun` flag and continuing by itself at start

**Files:**
- Modify: `app/lib/main.dart` (`uploadPicks`, `init`, `_resumeUpload`, `logout`)
- Modify: `app/test/upload_test.dart`

**Interfaces:**
- Consumes: `uploadOne` and the `_uploading` guard from Task 1.
- Produces: SharedPreferences bool `upRun`: set when `uploadPicks` starts its loop, removed when the loop ends in any way inside the process. `_resumeUpload()` returns true when an upload ran, for either flag.

- [ ] **Step 1: Write the failing tests:**

```dart
test('upRun is set while uploading and removed at the end', () async { /* read inside uploadOne: true; after: null */ });
test('start with upRun, a token and a restored pick without obj: the upload continues by itself and skips saved ones', () async {
  SharedPreferences.setMockInitialValues({'upRun': true, 'token': 'demo-token', 'welcomed': true});
  await st.init(); expect(calls, ['p2', 'p3']); expect(sp.getBool('upRun'), isNull);
});
test('start with upRun and nothing to continue clears the flag and uploads nothing', () async {
  // four cases: no token; no restored picks; every pick has obj; the photos are gone from the gallery
  expect(calls, isEmpty); expect(sp.getBool('upRun'), isNull);
});
test('upRun and upPending together run one upload', () async { expect(calls.length, 3); });
test('logout in mid-upload stops after the photo in flight, saves nothing more and clears upRun', () async {
  // uploadOne's 2nd call awaits st.logout() before returning 'o2'
  expect(calls, ['p1', 'p2']); expect(await objsOnDisk(), isNot(contains('o2'))); expect(sp.getBool('upRun'), isNull);
});
```

- [ ] **Step 2: Run them and see them fail.** Expected: FAIL (the flag is never written; nothing continues).

- [ ] **Step 3: Implement.** `uploadPicks` captures the token at its start, sets `upRun` before the loop and removes it in `finally`; before each photo and before recording a result it compares `token` with the captured one and ends the loop when they differ (a result that arrives after that is dropped). `_resumeUpload` treats `upRun` like `upPending`: with a token and at least one pick without `obj` it clears both flags and calls `uploadPicks` once; otherwise it clears them and returns false. `logout` removes `upRun`.

- [ ] **Step 4: Run the whole suite and the analyzer.** Expected: all pass, no new analyzer issue.

- [ ] **Step 5: Commit.** `git commit -m "feat(app): an interrupted upload continues by itself at the next start"`

---

### Task 3: The stage E service around the upload, cancel, 0.13.1+22, device checks

**Files:**
- Modify: `app/lib/main.dart` (`uploadPicks`, the header version label)
- Modify: `app/pubspec.yaml` (`version: 0.13.1+22`)
- Modify: `app/patch.py` only if step 1 finds that an upload needs another declared service type
- Modify: `app/test/upload_test.dart`, and the tests that pin the version label
- Modify: `CLAUDE.md`

**Interfaces:**
- Consumes: Tasks 1 and 2 as built on branch `bg-upload` (`uploadOne`, `_uploading`, `upRun`, `resumeUpload`); merge that branch first.
- Produces: `void cancelUpload()` on `AppState`: asks the running loop to end after the photo in flight; a no-op when no upload runs.
- Consumes: stage E's service wrapper on `AppState` as it exists on the branch (its start, progress-text and stop calls, and its test seam). Read their names from the code; do not add a second wrapper. If stage E exposes no seam that tests can override, add one `@visibleForTesting` method around its calls and use it for both the scan and the upload.

- [ ] **Step 1: Read Android's documentation** on foreground service types for Android 14 to 17: which declared type a user-started network upload needs, whether it may share the type stage E declared for the scan, and the daily time limits. Write the answer, with the page titles and dates read, into the task report. When another type is needed, declare it through `app/patch.py` (added once, as the other entries are) and say in the report why a new debug run is required.

- [ ] **Step 2: Write the failing tests** (the service seam overridden to record calls):

```dart
test('the service starts before the first photo, shows progress per photo and stops at the end', () async {
  expect(svc, ['start', 'מעלה 1 מתוך 3', 'מעלה 2 מתוך 3', 'מעלה 3 מתוך 3', 'stop']);
  expect(notes.last, 'ההעלאה הושלמה');
});
test('with failures the final notification counts them', () async { expect(notes.last, 'הועלו 2 תמונות, 1 נכשלו'); });
test('the service stops on every exit: logout in mid-upload, a throw, nothing to upload', () async { expect(svc.last, 'stop'); });
test('when the service cannot start the upload still runs and the screen says so', () async {
  expect(calls.length, 3); expect(st.upMsg, contains('ההעלאה ממשיכה רק כשהאפליקציה פתוחה'));
});
test('cancel ends the loop after the photo in flight, records it, clears upRun and stops the service', () async {
  // cancelUpload() is called while the 2nd photo uploads
  expect(calls, ['p1', 'p2']); expect(await objsOnDisk(), ['o1', 'o2', null]);
  expect(st.upMsg, 'ההעלאה בוטלה. הועלו 2 תמונות'); expect(sp.getBool('upRun'), isNull); expect(svc.last, 'stop'); expect(st.busy, isFalse);
  expect(await st.resumeUpload(), isFalse); // nothing continues by itself
});
test('after a cancel, uploadPicks uploads the rest', () async { expect(calls, ['p1', 'p2', 'p3']); });
test('cancel twice, and cancel with no upload running, do nothing more', () async { expect(st.upMsg, 'ההעלאה בוטלה. הועלו 2 תמונות'); });
testWidgets('the picks screen shows ביטול only while an upload runs; the notification action calls cancelUpload', (t) async { /* find.text('ביטול') */ });
```

- [ ] **Step 3: Run them and see them fail.**

- [ ] **Step 4: Implement** the calls in `uploadPicks` (start before the loop, progress text with `upMsg`, stop in `finally`, the final notification after the loop) and the fallback line. Cancel: a private flag set by `cancelUpload()` and read before each photo; the `ביטול` button next to the upload progress on the picks screen (shown only while an upload runs) and the `ביטול` action on the service notification both call it. While an upload runs, the `מחדש` action on the picks is disabled (a deferred minor of the Tasks 1-2 review: it cleared the screen under a running upload). Bump the version in `pubspec.yaml` and the header label to `v0.13.1 (22)`.

- [ ] **Step 5: Run the whole suite and the analyzer.** Expected: all pass, no new analyzer issue.

- [ ] **Step 6: Device checks** on the owner's phone, `.dev` variant, by `flutter run -d <device-id>` from the scratch project (a new debug run when `patch.py` changed; otherwise hot restart, because `init` must run again). The owner taps; the agent reads over adb. Record what was seen for each:
  1. Upload started, app left, screen off: the notification count goes on; at the end every pick has an object name.
  2. App swiped away in mid-upload, opened again: the upload continues by itself; the account's listing holds each pick once.
  3. Notification permission refused: the upload works with the app open and shows the line.
  4. Logout in mid-upload: it stops; nothing continues at the next start.
  5. Cancel from the screen, and in another run from the notification: it stops after the current photo and shows the count; nothing continues at the next start; `העלו שוב` uploads the rest.
  A check that could not be done is written down as not done, never as passed.

- [ ] **Step 7: Update `CLAUDE.md`**: the upload section of "Flutter app" (seam, save per photo, `upRun`, the service, the strings), "Repo state" (0.13.1+22, where it lives, not built), and what stays untested.

- [ ] **Step 8: Commit.** `git commit -m "feat(app): 0.13.1+22 uploads run under the background service"`

---

## Designer's calls in this plan (for the owner to correct)

1. The Hebrew line when the service cannot start: `ההעלאה ממשיכה רק כשהאפליקציה פתוחה`.
2. Tasks 1 and 2 may be built before stage E exists (they do not touch the service) and bring their gain, no double upload and automatic continue, on their own; they then ship with whatever version the branch has at that time, and only Task 3 carries 0.13.1+22.
3. A photo whose result arrives after logout is dropped, not recorded; its object stays in the bucket until the bucket's 14-day lifecycle removes it.
