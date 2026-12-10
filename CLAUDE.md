# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

SmileyON: a Hebrew-first (RTL) photo-book product. It picks the best photos out of a user's gallery using cheap local analysis first, then a Gemini ranker on a small shortlist. Two independent codebases share one backend:

- `app/` — Flutter app (Android, iOS). On-device analysis, year and people flow, cover designer, PDF export.
- `server/` — a Next.js static export (the web wizard + admin panel) served by a hand-written Node HTTP server (`server.js`) that also implements every API. Runs on Cloud Run.

Everything runs on free tiers; cost guards are part of the design, not incidental (see "Limits").

Customer features live only in the native Flutter app. There is no customer website: the only web surface that is part of the product is the admin panel (admins only). The customer wizard in `server/app` is a leftover from the first demo, not a product to extend.

## Hard rules from the owner

These come from the owner's handoff notes (December 2026), not from the code. They override convenience.

- **No spend.** Free tier only, Google stack only (GCP, Gemini through the AI Studio free quota). Never enter or handle a payment card, never click "Upgrade", never move the GCP project to a paid plan. If any spend appears in billing, stop and tell the owner immediately. Store fees (Play Console, Apple developer) are the owner's decision.
- **Cost guards stay in the server**: 40 Gemini calls/day, 6/min. Do not raise or remove them.
- **The GitHub repo stays private.**
- **Pushing needs fresh approval every time.** An earlier approval does not carry over to the next push.
- **Secrets never appear** in code, the repo, chat or screenshots (Gemini key, OAuth client secret, keystore, tokens). Do not run commands that print them and do not read them off screenshots. They are read server-side only.
- **Never sign in to the owner's personal Google account.** It is used only by the owner as an end-user test login. A separate operator account owns the GCP project.
- **UI is Hebrew RTL. English text in the app UI is a bug.**
- **Demo data must be fictional and labelled as demo.**
- **Be honest about what is untested.** Nothing has been run on a real phone. Web builds of the UI with demo data are not device tests and must not be reported as such.
- Report to the owner in short Hebrew.

## Repo state versus what is deployed

`main` holds 0.8.3 (the 0.7.0-0.8.3 source is now committed). Branch `redesign` holds 0.9.0+12 (visual redesign, Fredoka + Heebo under `app/assets/fonts`). Branch `scan-cache` sits on top of `redesign` at 0.10.0+13 (on-device scan cache, sign-in at upload time, real weight for smile and open eyes). Branch `people` sits on top of `scan-cache` at 0.11.0+14 (on-device face recognition: people screen, people filter, no reference face sent to Gemini). The chain is `main` -> `redesign` -> `scan-cache` -> `people`; all of it is local and unpushed. `redesign` and `scan-cache` were not built in Cloud Build. `people` was built once as a probe (`app/cloudbuild.probe.yaml`, see Commands): the build succeeded and the APK was 114,286,463 bytes against 85,903,235 bytes for 0.10.0, before the two size changes described there; the final APK was not rebuilt or measured. None of it has run on a device: only unit and widget tests and web/test screenshots with fictional demo data exist. Locally, `image` newer than 4.7.2 fails to compile against the `archive` version that `pdf` allows, so the scratch project's lockfile pins `image` to 4.7.2; whether Cloud Build (which has no lockfile) hits the same failure was not checked. The deployed Cloud Run server may likewise be newer than `server/server.js` here. Before changing the app or the server, confirm the working copy matches the latest build; otherwise the change is built on stale code and will overwrite newer work.

The `landing-page` and `gh-pages` branches add a static pitch page under `landing/`, separate from the app and the server.

## Commands

There are no tests, no linter config and no CI for the server. The only automated check is the TypeScript compiler.

### server/

```bash
cd server
npm install
npm run dev                      # next dev: UI only. /api/* and /auth/* do NOT exist here
npx tsc --noEmit                 # type-check (strict)
npx next build && node server.js # full stack on :8080 (serves ./out + APIs)
```

`next.config.js` sets `output: 'export'`, so there are no Next API routes, no SSR and no server components with data. All backend logic is in `server.js`, which is plain CommonJS with zero npm dependencies (the production image copies only `out/` and `server.js`, no `node_modules`). Do not `require` a package from `server.js` without changing the Dockerfile.

Environment for `server.js`: `GEMINI_API_KEY`, `OAUTH_CLIENT_ID`, `OAUTH_CLIENT_SECRET`, `ADMIN_EMAILS`, `BUCKET`, `GOOGLE_CLOUD_PROJECT`, `DL_TOKEN`, `PORT`. Firestore and Cloud Storage calls authenticate through the GCE metadata server, so sync, upload and admin endpoints only work on Google Cloud. OAuth redirect URIs are built as `https://<host>`, so sign-in does not work on plain localhost. Without `GEMINI_API_KEY`, `/api/rank` returns 429 and clients fall back to technical scoring.

### app/

`app/` holds only `lib/`, `pubspec.yaml` and build scripts. There is no `android/` or `ios/` directory in the repo: `build.sh` runs `flutter create` into `/workspace/app`, copies `lib/` and `pubspec.yaml` over it, then `patch.py` edits the generated `AndroidManifest.xml`, Gradle file, `Info.plist` and `Podfile` (permissions, `smileyon://auth` deep link, minSdk 24, iOS 15.5, and `flutterLitert.bundleGpuAccelerator=false` in `android/gradle.properties`, added once, which stops `flutter_litert` from packaging its GPU accelerator library, unused by the app; the property is read in the package's own `android/build.gradle.kts`). `app/assets/models` holds the face model (see People). Native configuration changes therefore go into `patch.py`, never into generated files.

`build.sh` hard-codes `/workspace` paths and is meant to run in Cloud Build via `app/cloudbuild.yaml` (source root = `app/`), which publishes the APK and a project tarball to the GCS bucket. There is no local Android toolchain; release builds only happen in Cloud Build: from the `app/` contents, `gcloud builds submit --config cloudbuild.yaml . -q` against the project named in `server.js` (`PID`). A build takes 20-25 minutes, overwrites `apk/smileyon.apk` in the bucket, and the server's `/dl/<DL_TOKEN>/smileyon.apk` route serves it for sideloading. Verify with `gcloud builds list --limit 3` and a `curl -I` on the download link (expect 200).

`build.sh` builds `flutter build apk --release --target-platform android-arm,android-arm64` (the `noapk` argument still skips the APK step). x86_64 is dropped on purpose, to cut APK size after the face-recognition runtime was added (the probe APK grew from 85,903,235 to 114,286,463 bytes): the sideload APK therefore does not run on x86_64 emulators. `app/cloudbuild.probe.yaml` runs the same build but publishes nothing (no upload to the bucket): use it to test a risky dependency or Gradle change without touching the published APK. The patch step and the GPU property were checked locally against a scratch `flutter create` project (the property lands in `gradle.properties`, once); there is no Android toolchain here, so the APK was not rebuilt after these two changes.

Signing: the only key is a debug-style keystore kept in the bucket and restored by `build.sh` on every build, so that sideloaded updates install over each other. That is deliberate. It is not a Play upload key and must not be reused for Play, committed or copied out of GCP. No release keystore, Play Console account, Apple developer account or iOS build exists; a Play track needs a new release keystore (kept in Secret Manager or the bucket), Play App Signing and an AAB (`flutter build appbundle`), and starts with the owner's decision on the fee.

Local checks that work without a device: `flutter analyze` and `flutter test` (widget tests with fictional demo data; `test/shots_test.dart` renders screenshots only with `--update-goldens`). `flutter build web` was used earlier for screenshots, but `app/lib/analyzer.dart` now imports `dart:isolate`, which web builds do not support; whether a web build still works is unverified. To work locally, reproduce the same steps in a scratch directory (`flutter create --platforms=android,ios --org app.smileyon --project-name smileyon_app .`, copy `lib/` + `pubspec.yaml`, run `patch.py`, `flutter pub get`), then `flutter analyze` / `flutter run` there.

Every build must bump both the version and the versionCode (for example `0.8.0+8`) in `app/pubspec.yaml` and show the same value in the app header label in `app/lib/main.dart`, so the owner can see which build is installed.

### Deploying the server

Cloud Run service `smileyon` in `us-central1` (max-instances 1, concurrency 8, 512Mi, unauthenticated access allowed). `GEMINI_API_KEY` and `OAUTH_CLIENT_SECRET` are mounted from Secret Manager; `OAUTH_CLIENT_ID`, `BUCKET` and `DL_TOKEN` are plain env vars. Redeploy from `server/` with `gcloud run deploy smileyon --source . --region us-central1` plus the same flags and `--set-secrets` mapping. Read the live configuration first with `gcloud run services describe smileyon --region us-central1`: the flags above come from handoff notes and were not re-verified. The in-memory rate limits depend on max-instances staying at 1.

After any deploy or build, check cost: the GCP billing report must stay at zero spend and the Cloud Run root must return 200. User photos in the bucket are deleted automatically after 14 days (bucket lifecycle, configured outside this repo).

## Architecture

### Selection pipeline (the core idea, implemented twice)

1. **Local technical pass, no network.** Sharpness = Laplacian variance on a 160px grayscale copy, exposure = distance of mean luminance from 120 minus clipping, duplicate detection = 9x8 dHash + Hamming distance. Web: `server/lib/analyze.ts` + `select.ts` (`techScore`, `markDuplicates`). App: `app/lib/analyzer.dart`, which adds ML Kit face count, smile and eye-open probabilities. The app takes smile and eyes from the prominent faces only (`prominent` in `app/lib/score.dart`: faces with area >= 40% of the largest; smile = mean, eyes = the minimum over each face's min(left, right)); the face detector also returns landmarks (`enableLandmarks`), used to align face crops; a value ML Kit did not return stays null ("not measured"), never a made-up number. Pixel maths runs in `Isolate.run`, ML Kit and the gallery thumbnail on the UI isolate. `techScore` (`score.dart`) = 0.35 sharpness + 0.2 exposure + a face bonus (min(15, 6 + 3 x faces) + 15 x smile + 15 x eyes, an unknown value counts as 0.5) + 5 for a big photo, clamped to 0..100.
   **Face embeddings (app only).** With the face model loaded, the eligible faces of every analysed photo (640px thumbnail) are aligned to the 112x112 template and embedded. Eligible (`eligibleFaces`): box at least `kFaceMinWidth` (56px) wide, head yaw within `kFaceMaxYaw` (35 degrees; unknown yaw passes) and both eye landmarks found; at most the 6 widest faces per photo. Alignment (`face_align.dart`) is a least-squares similarity fit over the landmark points found (eyes required, nose and mouth corners used when present). Each face is embedded (`face_model.dart`, 128 floats) and stored per face (`FaceRec`: box, int8-quantised vector, smile, eyes, quality). Embeddings are measured in every scan once the model is loaded, whether the filter is on or off. Without the model, or when it fails, the app behaves as 0.10 without people. See "People" below.
   **Scan cache (app only).** `app/lib/cache.dart` (`ScanCache`) keeps one JSON file, `scan_cache.json` in the app documents directory: per-photo analysis records (`ShotRec`), agent rankings (`RankRec`, keyed by a hash of the prompt text; the `mt` match scores of 0.10 files are ignored), the last-scan time `since` (written and saved after each scan, but not read by the planner), and the last picks (`LastRun`: every year of the run, also years that got no picks, and per pick its uploaded object name with the upload time `at`; an object older than 13 days, or saved without a time, counts as gone because the bucket deletes originals after 14 days, so it is uploaded again). A photo whose analysis record is replaced with a different modified time (edited) loses its cached ranking. Saves are serialised. Records are pruned against the gallery only with full gallery access and a non-empty listing. It never leaves the device and nothing from it is sent to the server. When the stored `kAnalysisVersion` (currently 3) differs, only the per-photo analysis records are dropped (those photos are analysed again); the agent rankings, `since` and the last picks are kept. In addition, the "סריקה מלאה מחדש" action on the years screen (`AppState.resetCache`, after the confirmation "מחקו") clears it and returns to the years screen; nothing is scanned until the user chooses years and starts a scan. **Delta scans:** `planScan` analyses only photos not in the cache: those newer than that photo first (newest first, up to 500 per year), then a uniform sample of the rest (up to `perYear` = 120). "New" means created after the newest already-analysed photo of that year (`yearSince` in `main.dart`, not the cached `since`); a year with no analysed photo has no new photos and gets only the uniform sample. `countNew` feeds the "נוספו N תמונות חדשות" row on the results screen. The cache is null in widget tests (no path_provider).
2. **Shortlist.** Only the top non-duplicate candidates are sent out, downscaled (web: 24 photos at 224px; app: 23 per year at 512px, each under ~90KB base64).
3. **Gemini agent** via `POST /api/rank`. The system prompt comes from the client (editable in the web wizard); the server appends the JSON output contract, clamps every returned field and tells the model to ignore instructions inside images. The server still accepts an optional `ref` face crop (a `match` score per photo, used by the web wizard), but the app sends no `ref`: people are recognised on the device only.
4. **Final selection.** Web `runSelection` blends 35% technical + 65% AI score, then picks greedily with penalties for repeating a time bucket, scene or person, and produces a confidence score, warning flags, sections and captions. The app keeps `picksPerYear` per year (3, 6, 10 or 15; default 10). Candidates (`rankCandidates`): analysed, non-duplicate, by technical score, at most 23, with photos whose prominent-face eyes are below 0.35 (blink, `isBlink`) moved behind all others; with chosen people (the people filter), only photos with a chosen person's face, taken in turn from each chosen person (the one with fewest photos first, each person's photos by technical score computed from their chosen faces, blinks of those faces last). Only candidates without a cached agent ranking for the current prompt go to `/api/rank`; when nothing is missing there is no call at all, so the Gemini quota is spent less often, never more. Per photo, `finalScore` = 0.6 x agent score + 0.2 x smile + 0.2 x eyes when the photo has faces (smile and eyes from the agent, else the on-device value x 100, else the agent score), otherwise the agent score; with chosen people, device smile and eyes come from the chosen faces only (`faceSE`), and no match score exists. The agent call is the same as without the filter, so the number of Gemini calls does not grow. After sorting, `dropAgentBlinks` removes photos the agent flagged as blinks (faces and agent eyes < 30), lowest-ranked first, while more than `picksPerYear` remain. The reason screen shows `לא נמדד` for any score that is null.

The two implementations are not shared code and have drifted: duplicate thresholds differ (web: Hamming ≤ 6 within 400 days; app: ≤ 5 within 3 hours), the technical score formulas differ, and the Hebrew prompt is duplicated in `app/lib/prompt.dart` and `server/lib/select.ts`. A change to selection behaviour usually needs to be made in both places.

### server.js request routing

In order: APK download (`/dl/<DL_TOKEN>/smileyon.apk`) → `/auth/*` (Google OAuth) → `/api/*` except rank (session required) → `POST /api/rank` (no session, global rate limit only) → static files from `out/`.

- **Sessions are stateless**: an AES-256-GCM sealed blob whose key is derived from the OAuth client secret. Web gets it as the `sid` cookie (55 min, contains the Google access token used for the Photos Picker). The app flow (`/auth/app`) returns a 30-day token through the `smileyon://auth?t=` deep link and sends it as `Authorization: Bearer`; app tokens carry no Google access token, so `/api/picker/*` is web-only.
- **Per-user state** is one Firestore document `users/<sha256(email)[:40]>` holding a single JSON string (`{v:1,o:{...}}`, capped near 900KB). `/api/sync` PUT merges orders server-side so an order with a longer `history` wins; this is what keeps staff status changes from being overwritten by a stale client.
- **Originals** go to a private GCS bucket under `u/<uid>/`. `/api/up/start` opens a resumable session and the client uploads bytes straight to GCS in 4MB chunks; reads and deletes are proxied and owner-checked by prefix.
- **RBAC**: `admin | support | print | customer`. Admins come from `ADMIN_EMAILS`, other roles from Firestore `config/roles` (cached 30s). `/api/admin/*` edits orders inside the user documents and writes every action to the `audit` collection. `ORDER_STATES` is duplicated as `STATES` in `server/app/extra.tsx`.
- All rate limits and counters are in-process variables, which assumes a single Cloud Run instance.

### Web client (`server/app`, `server/lib`)

One client component, `app/page.tsx`, holds the whole app as a `view` state machine (`home | auth | projects | wizard | orders | account | admin | help`) plus a numbered wizard `step`. `app/extra.tsx` holds orders, account, help and both admin panels. Bilingual text is inline through `L(he, en)`; there is no i18n file.

- `lib/store.ts` is the persistence layer: `localStorage` keys prefixed `smy:`, with a debounced push of `SYNC_KEYS` to `/api/sync` and a merge-on-pull (`pullNow`). Thumbnails are stripped before sync; they are rebuilt on a new device by re-downloading originals.
- `lib/layout.ts` is the print engine: page templates, canvas rendering in millimetres (`BLEED`, `SLUG`, `SAFE`), cover spread with spine width, preflight checks (page count, effective DPI) and PDF assembly with `pdf-lib`. Pages are rasterised to JPEG, so text is baked into images. For Hebrew the front cover is on the right of the spread.
- `lib/analyze.ts` keeps full-size previews in the in-memory `BIG` map (lost on reload); `lib/pdfs.ts` is the same kind of in-memory cache for generated PDFs.
- Pricing, coupons, themes and the catalog live client-side in `store.ts` / `layout.ts`. Auth screens for email/phone and the Google chooser are simulations; only `/auth/login` is real. Payment is not connected.
- `lib/rank.ts` is not imported anywhere (leftover from the first demo).

### Flutter app (`app/lib`)

`main.dart` contains all UI and a single `AppState` (`ChangeNotifier`) driven by `Stage { login, years, scanning, faces, ranking, results }` and four tabs (scan, album, book, cart). The first screen offers "בואו נתחיל" without Google (`welcomed` in SharedPreferences; a stored token also counts as welcomed) or "כבר יש לי חשבון" to sign in; the gallery scan, ranking and the book need no account. Google sign-in is asked only when something needs the server: uploading the picks opens a bottom sheet whose button signs in, and the upload resumes after the `smileyon://auth` return (`upPending` flag, also after the process was killed); the album, book and cart tabs show a sign-in prompt when signed out. Logout drops the token and clears the album, the loaded images and the cart, and makes every pick (on screen and in the saved last run) forget its uploaded object name; the stage, the picks and the rest of the on-device cache stay. Until `init` has decided the first stage, the shell shows only the wordmark. On start, `restorePicks` reopens the last picks from the cache (stage results, with their uploaded object names while still live) when the photos are still in the gallery; uploaded objects go into the cart only with a token. The gallery is listed at start, and listed again at the start of every scan and of the automatic scan, and when the app returns to the foreground on the results (then only the new-photos count is updated). The "עדכנו" button on the new-photos row rescans (delta scan). **People flow:** `Stage.faces` is now the people screen (3-column grid of face circles, most photos first, with the photo count; select, "איחוד" merge after confirmation, "הסתרה", "בחרו הכול", the hidden ones, sensitivity "מפריד יותר / רגיל / מאחד יותר", "המשך עם N אנשים" and "המשיכו בלי סינון"). A person is shown from 3 faces. The years screen has the "סינון לפי אנשים" toggle (offered only when the model loaded). With the filter on, a scan analyses up to 300 photos per year (otherwise up to `perYear` = 120; the automatic run is excluded), groups the faces and, when nobody is chosen, opens the people screen, and ranking waits for the choice (`confirmPeople`; if no person is shown it ranks unfiltered with a note). The people screen also opens from the results ("בחרו אנשים" / "החליפו" on the people row) and from the years screen; the results then rank again from the analysed photos with no new analysis, except that when a chosen year has no analysed photo yet (`needsScan`) a scan runs first. The results show the people row, the "נסרקו N מתוך M תמונות" row with "סרקו עוד" while the filter is on and photos are not analysed yet, and the reason screen shows "מי בתמונה". The automatic whole-gallery run stays unfiltered. `book.dart` is the cover designer (`CustomPainter`s reused for on-screen preview and PDF rasterisation) and PDF export through the share sheet. The backend URL is the `kBase` constant in `api.dart`. UI strings are Hebrew only.

### People (on-device face recognition, app only)

- **Dependency and model.** `flutter_litert` (the only package added for this) runs `app/assets/models/mobile_facenet.tflite` (MobileFaceNet, Qualcomm AI Hub export v0.68.0, float, 3,988,392 bytes; source, hash and interface in `assets/models/SOURCE.txt`). Only `app/lib/face_model.dart` knows the file name, input layout, normalisation and output size; it creates a plain CPU interpreter and requests no GPU delegate. If the model fails to load, `peopleReady` stays false and the app works as without people (no toggle). If it loads but a run fails or hangs (30s timeout in `face_model.dart`), the model is marked not ok, `Analyzer.analyze` skips embedding, `peopleReady` stays true and the toggle is still offered; with the filter on, such a scan finds no faces, the people screen is skipped and ranking runs unfiltered with a note.
- **Clustering** (`app/lib/people.dart`, pure Dart): faces are assigned by cosine similarity of the int8-quantised vectors to the closest person centroid, or open a new person; assign thresholds per sensitivity are 0.60 / 0.52 / 0.45 (separate / normal / join more), merge threshold = assign threshold + 0.08. The thresholds are opening values, not tuned on real photos. The user's choices are kept as face keys (`assetId#index`), not person ids, so regrouping keeps them. `FaceStore` persists everything in `faces.json` in the app documents directory (loaded with the model id; another model id drops the faces and keeps only the sensitivity and the filter toggle). "סריקה מלאה מחדש" deletes the faces together with the scan cache.
- **Privacy.** No embedding, face crop or person identity is sent anywhere. The agent call carries no `ref`; the number of agent calls and the Gemini limits are unchanged.
- **Licence question: open.** The model's card states apache-2.0, but the licence of its training data is not cleared for commercial distribution. Whether the model may be shipped in a store build is not decided and needs a lawyer before any store distribution. No conclusion is recorded here; the model is replaceable through `face_model.dart` and `assets/models/` only.
- **Untested.** Nothing about people has run on a device. Owed on a real Android phone: the model loads and runs; accuracy on real family photos (grouping, merging, thresholds); scan time with landmarks enabled and embeddings on; on iOS, whether the thumbnail orientation matches the ML Kit coordinates. The widget tests and screenshots use synthetic vectors and painted fictional demo photos.

### Known mismatches between app and server

`app/lib/api.dart` calls `GET /api/up/list`, `GET /api/up/get?img=1` and `POST /api/handoff`. `server/server.js` in this repo has no `/api/up/list` or `/api/handoff` route and ignores `img=1`, so the album tab cannot work against this server source. The likely cause is that the deployed server is newer than this repo (see "Repo state versus what is deployed"); confirm before touching either side.

## Limits (deliberate cost guards)

`/api/rank`: 40 calls/day and 6/min globally, max 24 images, 1.5MB body, model `gemini-flash-lite-latest`. Uploads: 25MB per file, 400 per user per day, 2000 per day overall. Sync: 3000 writes/day. Picker image proxy: 150 per hour. The Gemini caps are fixed by the owner (see "Hard rules"); change the others only on request.

## Conventions

- The app UI is Hebrew RTL only. The leftover web wizard is bilingual through `L(he, en)`; keep that pattern if you must touch it.
- Photos are user content: only downscaled, re-encoded copies (EXIF stripped) go to Gemini, and the model must never name people (anonymous labels only).
- Existing code is dense: long single-line statements, short identifiers, several statements per line. Match the surrounding style in a file rather than reformatting it.
- Secrets live in Secret Manager; the signing keystore stays outside the repo.
