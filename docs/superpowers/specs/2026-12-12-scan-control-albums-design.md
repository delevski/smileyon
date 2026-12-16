# Scan on request, scan control and independent albums (app 0.12.0 and 0.13.0)

Full design, written on 12 December 2026 for the owner's approval. Nothing in it is built yet. It covers three pieces of work that ship separately:

| Stage | Version | Content |
|---|---|---|
| 0 | none | Bring the deployed server source into the repo (commit only, no deploy) |
| 1 | 0.12.0+19 | No automatic scan; pause, resume, cancel; checkpoint; progress and time left; screen stays on |
| 2 | 0.13.0+20 | Independent albums, a book per album, cart of albums, account sync |
| 3 | none | Feasibility report on scanning in the background (a document, no product code) |

All of it is app work (`app/`). No server deploy, no change to Gemini limits, no spend.

## Intent

The owner wants three things, in their words and order:

1. The app must never start a scan by itself, not even on first install. The customer chooses between the whole gallery and chosen years and confirms before anything runs.
2. Several albums are the centre of the product. A customer creates, names, edits and deletes albums, keeps them as drafts, makes a separate photo book from each, and puts albums in the cart to order one by one or together. Albums belong to the account and come back on another phone.
3. A long scan must be something the customer can live with: progress, time left, pause, resume, cancel, and it goes on from the same point after the app was closed. Later, as far as the operating system allows, it should run while the customer uses the phone for other things.

Why now: from 0.11.2 the detection is accurate but slow (the owner's report of 12 December), and the first screen of a new install starts a 300-photos-a-year scan nobody asked for, which with a signed-in account also uploads its picks.

## Decisions the owner made in this conversation

- **Restore on a new phone is structure only.** Album name, photo list, book design and captions are synced. A photo comes back when it is still in the bucket (under 14 days) or is found in the new phone's gallery; otherwise it is shown as missing. No change to the 14-day deletion, no extra storage.
- **An album is a list of references to gallery photos**, not a list of uploaded objects. Upload happens only on an explicit action.
- **Album sync uses the existing `/api/sync` endpoint with the merge done in the app.** No server change and no deploy in this work. A server-side merge can be added later without changing the app's data.

## Current state (review of the code on `main`, 0.11.4+18)

Branches: every local branch is contained in `main` (`captions-fill-pre-rebase` is a pre-rebase backup of commits that are in `main`; `landing-page` and `gh-pages` are the separate pitch page). `main` equals `origin/main`. Cloud Build shows a successful build on 12 December 2026 at 11:41 UTC; that it is 0.11.4 was not verified, and no device report on 0.11.4 exists.

| Requirement | Today | Gap |
|---|---|---|
| No automatic scan | `AppState.loadYears` calls `_autoRun()` on a first start (`autoDone` flag unset, gallery not empty, no picks restored). `_autoRun` scans 300 photos of every year, ranks, and with a token uploads the picks and opens the book tab. | Remove. Also removes an upload nobody asked for. |
| Whole gallery or chosen years | Years screen: "start analysis" for chosen years (sample of 120 a year, 300 with the people filter) and the button `סריקה אוטומטית של כל הגלריה` (sample of 300 a year). No confirmation step. | Two explicit choices, each behind a confirmation that says how many photos will be analysed. "Whole gallery" must mean every photo. |
| Reuse of analysis | `ScanCache` (`scan_cache.json`): per-photo records, agent rankings, last picks. Planning skips scanned photos (`isScanned`, `planScan`). | Keep as is. |
| Checkpoint | The cache is saved every 50 photos of the scan loop, faces every 200. Nothing records that a scan was running. | A kill loses up to 49 analyses and the fact that a scan was under way. |
| Pause, resume, cancel | None. The scan screen has no way out. | New. |
| Progress | `מנתח תמונה i מתוך n` and a bar. | Add percent and time left. |
| Screen stays on | Not handled. | New (one small package). |
| No parallel scans | `OneRun` guard (`_job`) around scan and ranking; `busy`. | Keep; resume goes through the same guard. |
| Albums | `album` is a flat list of the account's uploaded objects (`/api/up/list`), one `BookCfg` in SharedPreferences, `cart` is a set of object names, captions are keyed by object name. The book tab needs a token and uploaded photos. | No album entity exists. |
| Orders | Cart button `המשך להזמנה (בקרוב)`, disabled. No payment. | Unchanged in this work (see Non-goals). |
| Server parity | The deployed revision (`smileyon-00012`, 30 November 2026) has `/api/up/list`, `/api/handoff`, `/auth/handoff`, `/album` and handles `img=1`; `server/server.js` in the repo (159 lines) lacks them. The deployed source archive was read from the project's Cloud Run sources bucket: only `server.js` differs (163 lines). `/api/sync` exists in both. | Stage 0. |

## Goals

- A fresh install lists the gallery and waits. No analysis, ranking or upload starts without a tap on a confirmation.
- A scan of thousands of photos can be paused, resumed, cancelled, and continued after the app was closed or killed, without analysing any photo twice.
- Albums exist without a scan and without an account; a scan never creates one.
- One photo can be in many albums at no extra storage; deleting an album touches nothing else.
- Signed-in customers get their albums back on another phone, as far as the photos are reachable there.
- Nothing a customer has today is lost by upgrading: the scan cache, people choices, the last picks, the book design, and the captions written on the last run's picks all survive (see "Upgrade from 0.12" for the one exception).

## Non-goals

- No payment, no order records, no change to the admin panel. The cart button stays `בקרוב`.
- No server deploy. No new server endpoint. No change to bucket lifecycle.
- No background service in 0.12 or 0.13 (stage 3 is a report).
- No drag-to-reorder of photos inside an album in 0.13: the order is the order of adding (my call, see "Calls made by the designer").
- No change to the selection pipeline, detection settings, `kAnalysisVersion`, `kFaceModelId` or the Gemini prompt.
- No change to the leftover web wizard.

## Anti-goals

- Any scan, ranking or upload that starts without an explicit confirmation, including a resume after a restart.
- A photo analysed twice because of a pause, a resume or a kill.
- A photo recorded as "detection failed" because the app was in the background while it was being analysed.
- Face data, embeddings or person identities leaving the device. Photos uploaded as a side effect of anything.
- English text in the UI (the one kept exception, the technical error text on the reason screen, is unchanged).
- A second scan engine beside the existing one.

## Constraints

- Free tier only; Gemini caps (40 a day, 6 a minute) untouched. Whole-gallery ranking makes at most one agent call per year that has no cached ranking, as the automatic run did; years the quota does not reach get no picks and `עדכנו` retries them (existing behaviour).
- The repo is public: stage 0 commits server source, so it must be checked for secrets and real user data first.
- Every Cloud Build run, every push and every deploy needs the owner's fresh approval. This design asks for none of them.
- Cloud Build has no lockfile: a new package is pinned to an exact version.
- Hebrew RTL UI. Dense code style of the existing files.
- **Base of the work** (owner's decision, 12 December 2026): `main` at 0.11.4+18 plus the uncommitted change to `app/patch.py` that adds a local test variant (debug and profile builds get the application id suffix `.dev` and the label `SmileyON בדיקה`, so `flutter run` from the Mac installs a separate app beside the release one; the release build is unchanged). That change is committed first, as its own commit, before stage 1.
- **A phone is connected to the Mac** (owner's statement). Device checks in this work run on the local test variant. They are reported as what they are: a debug build of a separate app with its own empty data, signed with the Mac's debug key; not the release APK, and not an upgrade over the owner's installed data. Release behaviour and the upgrade path stay untested until a Cloud Build APK is installed and reported on.

## Approaches

### What an album is

| | A. References to gallery photos (chosen) | B. List of uploaded objects (today's model, made plural) |
|---|---|---|
| Account needed | no, for a draft | yes, for every added photo |
| Upload | only on an explicit action | on every add |
| After 14 days | album intact, originals on the phone | objects gone, upload again |
| Code change | the book reads gallery photos instead of bucket objects | small |
| New phone | matched by file name, date and size; else missing | only what is still in the bucket |

B was dropped because it contradicts "no upload without an explicit action" and drafts without an account. A third option, keeping originals in the bucket for good, was ruled out by the owner's choice of structure-only restore.

### How albums reach the account

| | A. Merge in the app over `/api/sync` (chosen) | B. Merge in the server | C. A Firestore document per album with its own endpoints |
|---|---|---|---|
| Server change | none | `server.js`, a deploy | new routes, a deploy |
| Two phones writing at once | the later write wins for the whole document; the losing phone merges and writes again on its next sync | safe | safe |
| Complexity | low | low | high |

A was chosen because it needs no production change. B stays open as a later hardening step. C adds machinery nothing here needs.

### How a scan resumes

| | A. A saved scan job plus the existing cache (chosen) | B. A persisted queue with per-photo state |
|---|---|---|
| What is stored | scope, mode, counts, and for a sampled scan its planned ids | every planned photo with a status |
| Resume | plan again, minus what the cache already has | read the queue |
| Risk | the job file and the cache are two files | a second source of truth beside the cache |

A was chosen: the cache already knows which photos are analysed, so the job only has to say what was asked for.

## Architecture

```mermaid
flowchart TB
  subgraph Device
    G[Gallery<br/>photo_manager] --> AN[Analyzer<br/>pixel stats, ML Kit, face model]
    AN --> SC[(scan_cache.json<br/>analysis, rankings, last picks)]
    AN --> FS[(faces.json<br/>faces, people, choices)]
    SJ[(scan_job.json<br/>the scan asked for)] <--> SCN[Scan controller<br/>in AppState]
    SCN --> AN
    SC --> RK[Ranking<br/>candidates, final score]
    RK --> PK[Picks on the results screen]
    PK -- "add to album (explicit)" --> AL[(albums.json<br/>albums, book design, captions, cart flag)]
    G -- "add from gallery (explicit)" --> AL
    AL --> BK[Book<br/>pages, cover, PDF]
    AL --> CT[Cart<br/>albums]
  end
  RK -- "shortlist thumbnails" --> RANK["/api/rank (Gemini)"]
  AL -- "upload (explicit, signed in)" --> UP["/api/up/* (bucket, 14 days)"]
  AL <-- "album structure (signed in)" --> SY["/api/sync (Firestore document)"]
```

Five things are kept apart, each with its own store and no back references:

| Layer | Store | Knows about |
|---|---|---|
| Scan | `scan_job.json` | scope and progress of the scan asked for |
| Analysis results | `scan_cache.json`, `faces.json` | photos, never albums |
| Albums | `albums.json` | photo references, never analysis records |
| Book | inside its album | the album's photos and captions |
| Cart, orders | a flag on the album; orders not built | albums |

A scan ends on the picks, as today. Picks become part of an album only when the customer adds them.

## Stage 0: server source parity

- Copy `server.js` from the deployed source archive over `server/server.js`. The builder fetches it read-only with the operator's `gcloud`: bucket `run-sources-<project id>-us-central1`, folder `services/smileyon/`, the newest zip (30 November 2026 15:44 UTC, 68,705 bytes), and first confirms with `gcloud run revisions describe` that the serving revision was built from that archive. Nothing is written to the cloud project.
- Before the commit: read the whole diff, and check the file for secrets and real user data (the repo is public). Secrets are expected to be absent, since they are mounted from Secret Manager; that expectation is checked, not assumed.
- `npx tsc --noEmit` and `npx next build` in `server/` still pass.
- Update CLAUDE.md: the "Known mismatches" section goes away or is corrected to what the diff shows.
- No deploy. The live service is not touched.

## Stage 1: scan on request and scan control (0.12.0+19)

### Entry

- `loadYears` no longer calls `_autoRun`. `_autoRun`, `autoRun`, `autoMode`, the `autoDone` preference (left in storage, never read) and the upload and tab jump after the automatic run are removed.
- First start: first screen, `בואו נתחיל`, gallery permission, the years screen. Listing the gallery is not a scan.
- The years screen offers two actions:
  - `סריקת השנים שנבחרו`: as today, a sample per chosen year (120, or 300 with the people filter), `סרקו עוד` continues.
  - `סריקת כל הגלריה`: every year, every photo not yet scanned, no cap.
- Each opens a confirmation sheet before anything runs: how many photos will be analysed, how many are already analysed and will be skipped, and for a whole-gallery scan a line that it can take long and can be paused. Buttons `התחילו` and `ביטול`.
- The people filter follows its toggle in both modes (there is no unattended run left to exclude).
- `עדכנו` on the new-photos row and `סרקו עוד` are scans the customer taps for; they start without the sheet, as today.

### Scan job (the checkpoint)

`scan_job.json` in the app documents directory, written through a small class in `cache.dart` (pure Dart, unit tested):

| Field | Meaning |
|---|---|
| `m` | mode: `all` or `years` |
| `y` | the years of the scan |
| `f` | people filter was on when it started |
| `ids` | for `years` only: the planned photo ids (at most 300 a year) |
| `n` | photos planned when the job started |
| `d` | photos of the job finished so far (analysed or failed) |
| `st` | `run` or `pause` |
| `t` | start time, seconds |

- The file is written when a scan starts, on pause, on a lifecycle change to background, and together with every cache save. It is deleted when the scan finishes (before ranking) and on cancel.
- **To-do list of a run or a resume:** for `all`, every photo of the gallery that is not scanned (`_scanned`); for `years`, the stored ids that are still in the gallery and not scanned. So a resumed sampled scan does not plan a fresh sample, and no photo is analysed twice. Progress shown is `d` of `n`, with `n` lowered when photos of the job have left the gallery.
- **Cache saves during a scan** move from every 50 photos to at most 20 seconds apart, and always on pause, cancel and backgrounding. Faces are saved on the same occasions. A kill then loses at most about 20 seconds of analysis; those photos are simply analysed again.
- **A job found at app start** (the app was closed or killed) is never resumed by itself. The years screen shows a card `סריקה שלא הסתיימה · נותחו D מתוך N` with `המשיכו` and `בטלו`. While that card is shown, starting another scan first asks to cancel it.

### States

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Confirm: tap a scan action
  Confirm --> Idle: ביטול
  Confirm --> Running: התחילו
  Running --> Paused: השהיה
  Running --> Held: app goes to the background
  Held --> Running: app returns
  Paused --> Running: המשך
  Running --> Idle: ביטול (analysed photos kept, no ranking)
  Paused --> Idle: ביטול
  Running --> Grouping: last photo
  Grouping --> Ranking
  Ranking --> Results
  Running --> Leftover: process killed
  Paused --> Leftover: app closed
  Held --> Leftover: process killed
  Leftover --> Running: המשיכו (after restart)
  Leftover --> Idle: בטלו
```

- **Pause** takes effect after the photo in work: cache, faces and job are saved, the screen lock is released, the scan screen shows `הסריקה מושהית` with `המשך` and `ביטול`. The other tabs stay usable.
- **Cancel** asks once (`לבטל את הסריקה? התמונות שכבר נותחו נשמרות`), saves, deletes the job and returns to the picks if any are on screen, otherwise to the years screen. No ranking runs.
- **Background (Held):** when the app leaves the foreground the loop stops after the photo in work and continues by itself when the app returns, unless the customer had paused. A photo whose analysis was in flight across a background period is not stored and not counted as failed; it is analysed again. This protects the 30-second detection timeout from being tripped by a suspended process.
- **Resume** (from pause, hold or a leftover job) calls `Analyzer.newScan()`, so earlier timeouts do not skip detection.
- Pause, resume and cancel all run under the existing `OneRun` guard and `busy` rules: one scan at most, and no ranking, people step or cache reset beside it.

### What the customer sees while scanning

```
        סורקים את הגלריה

   ▓▓▓▓▓▓▓▓░░░░░░░░░░░░░░░░   34%
   נותחו 1,768 מתוך 5,200 תמונות
   נשארו בערך 48 דקות

   [  השהיה  ]      [  ביטול  ]

   המסך נשאר דולק בזמן הסריקה
```

- Percent and counts come from the job (`d`, `n`).
- Time left = mean wall time of the last 30 photos x photos left. It is shown only after 20 photos of the current run, rounded to minutes (`פחות מדקה` at the end), and hidden while paused. It is an estimate and says `בערך`.
- The screen is kept on from the start of the loop until it ends, pauses, is held or is cancelled, on every exit path (`finally`). Package `wakelock_plus`, pinned to an exact version that resolves with Flutter 3.38.10; it needs no permission.
- UI updates from the loop are at most four a second, and nothing in a build method walks the whole gallery list per frame; with 20,000 photos the tabs must stay responsive. If saving the cache of a large gallery is felt as a stutter, its JSON encoding moves to an isolate (builder's call after measuring in a unit test with a synthetic 20,000-record cache).

### Kept as is

`Analyzer`, `planScan`, `isScanned`, failure and retry rules, the people flow, ranking, the results screen, restoring the last picks, `סריקה מלאה מחדש` (which also deletes a leftover job), the timing line after a scan.

## Stage 2: albums (0.13.0+20)

### Data model

```mermaid
erDiagram
  ACCOUNT ||--o{ ALBUM : "owns (synced)"
  ALBUM ||--|| BOOK : has
  ALBUM ||--o{ ALBUM_PHOTO : lists
  ALBUM_PHOTO }o--|| GALLERY_PHOTO : "refers to (by match key)"
  GALLERY_PHOTO ||--o| ANALYSIS : "scan cache record"
  GALLERY_PHOTO ||--o| UPLOAD : "bucket object, 14 days"
  ALBUM ||--o| CART_ENTRY : "in cart flag"
```

`albums.json` in the app documents directory, written by `AlbumStore` in a new file `app/lib/albums.dart` (pure Dart apart from the file itself; saves serialised like `ScanCache`):

**Album**

| Field | Meaning | Synced |
|---|---|---|
| `id` | random, 16 hex characters | yes |
| `name` | shown name | yes |
| `ct`, `ut` | created, last changed (milliseconds) | yes |
| `del` | 0, or the time it was deleted (kept 90 days so the deletion reaches other phones) | yes |
| `cart` | in the cart | yes |
| `book` | title, subtitle, spine text, colour, format, spine on, style, page layouts (today's `BookCfg` fields) | yes |
| `ph` | list of album photos, in order | yes |
| `acct` | opaque account tag, empty for a draft made signed out | no |

**Album photo**

| Field | Meaning | Synced |
|---|---|---|
| `k` | random key inside the album, 8 hex characters | yes |
| `name`, `ct`, `w`, `h` | file name, creation seconds, pixel size: the match key | yes |
| `obj`, `at` | uploaded object name and upload time, when uploaded | yes |
| `acap` | the agent's caption at the time the photo was added, may be empty | yes |
| `cap` | the customer's caption; absent means "use the agent's", empty means "no caption" | yes |
| `gid` | this phone's gallery id of the photo | no |

- An album never stores image bytes. The same gallery photo in three albums is three small records.
- **Upload index:** `ups` in the same file maps a match key to `obj` and `at`, so a photo that is in several albums is uploaded once. Objects older than 13 days count as gone (same rule as the last picks).
- **Deleting an album** sets `del` and empties `ph`. It deletes nothing in the gallery, in other albums or in the bucket; bucket objects expire by the 14-day rule.
- **Resolving a photo on screen:** by `gid` when that asset exists and its name and date agree; otherwise by match key over the listed gallery (an index built once per listing); otherwise, signed in and with a live `obj`, the downscaled image from `/api/up/get?img=1`; otherwise a `חסרה` tile. A missing photo stays in the album and takes no book slot.

### Screens

The four tabs stay: scan, albums, book, cart.

```
  האלבומים שלי                     [+ אלבום חדש]
 ┌──────────┐ ┌──────────┐ ┌──────────┐
 │  תמונה   │ │  תמונה   │ │    +     │
 │ טיול 2026│ │ יום הולדת│ │ אלבום    │
 │ 42 · טיוטה│ │ 18 · בעגלה│ │  חדש     │
 └──────────┘ └──────────┘ └──────────┘
```

- **Albums tab:** cards with a cover photo (the first resolvable photo), name, photo count and state (`טיוטה`, `בעגלה`). Works signed out. `אלבום חדש` asks for a name and opens the empty album.
- **Album screen:** name with a pencil (rename), the photo grid, `הוסיפו תמונות`, remove a photo (select, then `הסרה`), `פתחו את הספר`, `הוסיפו לעגלה` / `הסירו מהעגלה`, `העלאה לענן`, and `מחיקת האלבום` behind a confirmation that names the album.
- **Adding photos** has two sources: the picks on the results screen (the results screen gets `הוסיפו לאלבום`, which adds every pick on screen, of every year shown, to an existing album or a new one in one tap; there is no selection mode on the results, and unwanted photos are removed inside the album; designer's call), and a gallery picker inside the album (photos by year, thumbnails loaded as they scroll, multi-select). A photo already in the album is not added twice.
- **Book tab:** the book of the album that is open (the last opened one after a restart). It reads photos through the resolver above, so it works signed out and after the bucket copies expired. `flowPages`, `BookPageView`, the cover painters, `exportBookPdf`, `fitBox` and the caption sheet are reused; they already take photo bytes and caption texts and need no album knowledge. Captions and page layouts are read from and written to the album instead of the single `BookCfg`.
- **Cart tab:** a list of the albums in the cart, each with a checkbox, cover, name, page count; a line with how many are ticked; the button `המשך להזמנה (בקרוב)`, still disabled. Ordering one album or several is the choice of ticks; nothing is sent.
- **Upload** moves from the results screen to the album (`העלאה לענן`): it uploads the album's photos that have no live object, with the existing upload code (original file, re-encode fallback) and the existing sign-in sheet; `upPending` carries the album id across the sign-in return. Nothing else uploads photos.

### Upgrade from 0.12 (no data loss)

Run once, when `albums.json` does not exist:

- If the cache holds last picks with uploaded objects, or the customer changed the book design or wrote captions: create one album named `הספר שלי` with the existing book design, the uploaded picks of the last run as its photos (gallery id, match key, `obj`, `at`, the agent caption from the cached ranking) and the written captions (today keyed by object name) attached to those photos. It is put in the cart when the old cart was not empty.
- Otherwise no album is created.
- The old SharedPreferences keys (`b_*`) are left in place and never read again, so a downgrade still finds them.
- The upgrade is local only: no network, no sign-in needed. Bucket objects that belong to no pick of the last run are left alone and expire by themselves (within 14 days); the old flat "my album" grid is gone, and a caption written on such an object is no longer shown (it stays in the old `b_caps` key). This is the one thing the upgrade does not carry over (designer's call: bringing them in would need the network and a match back to gallery photos for objects that expire anyway). The server's `/album` page still shows those objects while they live.

### Sync

```mermaid
sequenceDiagram
  participant A as App
  participant S as /api/sync
  A->>S: GET (token)
  S-->>A: document {v, o: {..., albums}}
  A->>A: merge by album id, later "ut" wins, deletions carried
  A->>A: save albums.json
  A->>S: PUT whole document, every other key of "o" unchanged
  S-->>A: ts
```

- Only when signed in. Pull and merge at sign-in, at app start with a token, and when the albums tab opens; push 5 seconds after the last change, and never while a pull is in flight.
- The document keeps its format: albums live under `o.albums`. Every other key the app received is written back untouched (the server's own merge of `orders` keeps working: an incoming document without changes to orders keeps the stored ones).
- Merge rule: per album id the copy with the later `ut` wins as a whole; `gid` values of this phone are carried over by photo key `k`; a deletion older than 90 days is dropped from the list.
- A payload over 800 KB is not sent and the albums tab says the albums are too large to sync (about 5,000 album photos; not expected).
- Failures are quiet: the albums tab shows `לא סונכרן, ננסה שוב` and the next change or app start retries.
- **Accounts on one phone** (designer's call): the app stores an opaque tag of the signed-in account (a hash of the email from `/api/me`, never the email) and remembers the tag of the last account after logout. Rules: an album made signed out has no tag and is adopted (tagged, then pushed) by the first account that signs in. A tagged album keeps its tag for good. Logout keeps every album on the phone, shown and editable, and makes their photos forget `obj` and `at`, as picks do today; today's clearing of album, cart and captions at logout goes away. When account B signs in, albums tagged A stay in the file, are not shown, are never pushed to B and are never adopted; they show again when B logs out or A signs in. Signed out, the albums shown are the untagged ones and those of the last account.
- **What leaves the device with sync:** album names, book texts, captions, and per photo its file name, date and size. No image, no face data, no person identity. The albums tab says so in one line (`האלבומים נשמרים בחשבון שלכם, בלי התמונות עצמן`).

## Stage 3: background scan feasibility (report)

A document under `docs/superpowers/specs/`, no product code. It must answer:

- **Android:** whether the existing engine (ML Kit plugin, photo_manager, the face model) keeps working with the app in the background under a foreground service with a progress notification; the service type and permissions Android 14 and 15 require and their time limits; the notification permission on Android 13+; what `patch.py` would add; what a Play listing would have to declare.
- **iOS:** what the system allows (short background time after leaving the app, deferred processing tasks the system schedules on its own terms) and what follows for the product; the expected answer is foreground scanning with resume, stated with its sources.
- **Measurements:** battery, memory, heat and time per photo cannot be measured without a phone. The report defines the protocol (same gallery, screen on against background, the numbers from the 0.12 timing line and from Android's battery screen) and is completed with the owner's numbers.
- If a trial build is needed, it is a probe build that publishes nothing, and it needs the owner's approval first.
- A recommendation: build it, build it for Android only, or not yet.

## Reused as is

`Analyzer` and the whole detection path; `ScanCache`, `planScan`, `isScanned`, failure rules; `OneRun`; `FaceStore`, `People`; ranking and the results screen; the upload routine and the sign-in sheet; `flowPages`, `BookPageView`, cover painters, `exportBookPdf`, `fitBox`, `captionFits`, the caption sheet; `/api/sync`, `/api/up/start`, `/api/up/get`.

## Risks, limits, dependencies

- **Device testing is partial.** Unit and widget tests use fictional demo data. On the connected phone, with the local test variant, each stage is checked by hand before it is called done: the screen staying on, pause and resume, behaviour when leaving and returning mid-scan, resume after a kill, time-left accuracy, responsiveness with the owner's real gallery size, album photo matching after a reinstall. Not coverable this way: the release build, and the upgrade of real 0.11 and 0.12 data (the test variant starts empty).
- **Whole-gallery duration is unknown.** No per-photo time has been reported from the phone yet. The 0.11.4 timing line gives it; if a scan of the owner's gallery takes many hours, stage 3 becomes urgent.
- **Background on Android without a service:** the system may freeze or kill the process at any time. Stage 1 makes that safe (nothing lost beyond about 20 seconds) but not continuous.
- **Photo matching on a new phone** uses file name, date and pixel size. A photo renamed or re-saved by a transfer tool will not match and shows as missing; two different photos with the same name, second and size would be confused (unlikely).
- **Sync races:** two phones changing albums within the same seconds: the later write replaces the document, the other phone repairs it on its next sync. An album edited on both phones at once keeps the later edit only.
- **The leftover web wizard** writes the same document from its own keys and would drop `albums` if the same account used it. The phone's copy puts them back on its next sync. A server-side merge (approach B) closes this; it needs a deploy and is not part of this work.
- **New package** `wakelock_plus`: its first compile is the local test build on the connected phone. Cloud Build has no lockfile, so the version is pinned exactly; the release compile is still a Cloud Build run, which needs approval.
- **Stage 0 on a public repo:** the deployed source is committed only after the secret and user-data check.
- **Gemini quota:** a whole-gallery scan of many years asks for one ranking per year; with 40 calls a day shared by everyone, some years may wait for `עדכנו`.

## Tests

- Stage 1: unit tests for the job file (round trip, to-do of a resumed `all` and `years` job, a photo that left the gallery, no photo planned twice), the time-left function, the save cadence; flow tests that a first start runs no scan, that a leftover job is offered and not started, that pause, cancel and hold leave the cache and job as described, and that a photo in flight across a hold is not stored as failed.
- Stage 2: unit tests for `AlbumStore` (create, rename, add, remove, delete, same photo in two albums, upload index reuse), the upgrade from 0.12 data, the merge (later edit wins, deletion carried, local `gid` kept, other document keys untouched, another account's albums hidden); widget tests for the albums tab, the album screen, the book of an album and the cart, with fictional demo data.
- Every stage: `flutter analyze`, `flutter test`, the existing tests still pass, and the hand checks on the connected phone listed under Risks, with what was and was not seen written down. For stage 0, `npx tsc --noEmit` and `npx next build`.

## Calls made by the designer (for the owner to check)

1. "Whole gallery" analyses every photo; "chosen years" keeps today's sample per year with `סרקו עוד`.
2. The people filter follows its toggle in a whole-gallery scan too.
3. A scan found unfinished at app start waits for `המשיכו`; it never continues by itself. Leaving the app mid-scan holds it, and it continues by itself on return.
4. Cancel keeps what was analysed and does not rank.
5. Upload moves from the results screen to the album; the results screen adds all its picks to an album in one tap instead.
6. The cart holds albums with ticks; the order button stays `בקרוב` and no order record is created.
7. No drag-to-reorder inside an album in 0.13.
8. The old flat grid of uploaded objects is replaced by the albums list; only uploaded picks of the last run move into the first album, and captions written on older uploaded objects are no longer shown.
9. Sync sends file names, dates and sizes of album photos to the account's document.
10. Albums made signed out are adopted by the first account that signs in; logout keeps albums on the phone, visible; another account never sees or receives them.
11. The job is its own small file, not a field of the scan cache.
12. One package is added: `wakelock_plus`, pinned.

## Left to the builder

- Exact Hebrew wording beyond the strings given here, icons, spacing, motion, within the existing design language.
- The pinned `wakelock_plus` version.
- Whether cache encoding moves to an isolate (after the synthetic measurement).
- Thumbnail sizes for album covers, the gallery picker and book pages (not smaller than what the book uses today).
- Internal names and the split of new code between `main.dart` and new files, keeping pure logic in files that unit tests can import.
- CLAUDE.md updates for each stage.
