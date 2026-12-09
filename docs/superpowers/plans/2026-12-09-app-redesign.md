# SmileyON App Redesign ("אלבום חי") Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Restyle the Flutter app (0.8.3 → 0.9.0+12) to the approved "אלבום חי" direction: landing-page palette, photo-first dark screens, real motion, with no behaviour change.

**Architecture:** Replace the design system in `app/lib/ui.dart`, then restyle the build functions in `app/lib/main.dart` one stage at a time. `AppState` and every non-UI file stay untouched; the single approved exception is the look of the book cover in `app/lib/book.dart`. A widget-test harness with a fake `AppState` pins the existing behaviour and renders screenshots.

**Tech Stack:** Flutter 3.38.10 (`~/development/flutter/bin/flutter`), Dart 3.10, built-in animation APIs only (no new packages), `flutter_test` (SDK dev dependency).

**Spec:** `docs/superpowers/specs/2026-12-09-app-redesign-design.md` (Hebrew). Chosen mockup: middle phone (`.B`) in `.superpowers/brainstorm/24299-1796825598/content/directions.html`. Read both before any task.

## Global Constraints

- Worktree `/Users/corphd/Desktop/Or codes projects/smileyon-redesign`, branch `redesign`. Local commits only. **Never push, never run Cloud Build, never deploy** without the owner's explicit approval.
- Do not edit: `analyzer.dart`, `api.dart`, `prompt.dart`, `layout_fit.dart`, `layouts_data.dart`, the `AppState` class, the page engine in `pages.dart`, PDF export logic in `book.dart`, anything under `server/`, the landing branches.
- Every existing `onTap`/`onChanged`, every `busy`/`msg` condition and every Hebrew string keeps its meaning. UI text is Hebrew RTL only; no new English text; no emoji anywhere in the UI.
- No new entries under `dependencies:` in `app/pubspec.yaml`.
- Colours (exact): `kSun #FFD21F`, `kSun2 #FFE77A`, `kSunDeep #F2B600`, `kInk #1B1915`, `kCream #FFF8E6`, `kPaper #FFFFFF`, `kMut #655F53`, `kBad #D8452B`, `kOk #0E7C57`. Text on yellow is always `kInk`. No decorative gradients; the only gradient allowed is the darkening scrim under text on photos.
- Fonts: Fredoka (headings, big numerals, buttons), Heebo (body).
- Motion: `kOut = Cubic(.22,1,.36,1)`, `kSpring = Cubic(.34,1.56,.64,1)` (badges and selection ticks only). Press 100–120ms, component state 200–250ms, content entry 400–500ms with 50–60ms stagger (max 8 steps), stage/tab transition 350–450ms, Ken Burns 9–14s back and forth. Every animation honours `reduceMotion(context)`: jump to the end state, no loops.
- Version `0.9.0+12` in `app/pubspec.yaml`; header label `v0.9.0 (12)` in `main.dart`.
- Match the dense code style of each file (long lines, short identifiers).
- There is no `android/` in the repo. All commands run in the scratch project `~/development/smileyon_app` after syncing (see Task 1). `FL=~/development/flutter/bin/flutter`.
- Reporting: a web build or widget test is not a device test. Never report it as one.

## Review Focus

Conditions the spec implies that are most likely to bite a real user; each has a test in the task named.

1. Small phone (320×568 logical) and text scale 1.3: no `RenderFlex overflowed` on any stage or tab. (Task 7)
2. Reduced motion on: every screen builds, settles with `pumpAndSettle`, and no ticker keeps running. (Task 1 for components, Task 7 for screens)
3. Missing image bytes: `st.imgs[o] == null`, a year cover that fails to load, a year with zero picks: a colour surface or the existing empty text is shown, no exception. (Tasks 3, 5, 6)
4. Long Hebrew caption / long `st.msg` over a photo: ellipsised, still on a scrim, never overflowing. (Tasks 4, 5)
5. A user who already saved a cover colour index keeps that colour after the cover default changes. (Task 6)

## File Structure

- `app/lib/ui.dart`: rewritten. Tokens, theme, all shared components and motion primitives.
- `app/lib/main.dart`: lines 212–575 (widgets) restyled. Lines 1–211 (`AppState` and helpers) untouched.
- `app/lib/book.dart`: only `kCoverColors` yellow entry, `BookCfg.color` default, `FrontPainter`/`SpreadPainter`/`SpinePainter` text font and emoji removal.
- `app/lib/pages.dart`: only the selection border colour of `LayoutThumb`, if it hard-codes the old pink.
- `app/assets/fonts/Fredoka.ttf`: new (OFL, variable font from the Google Fonts repository).
- `app/pubspec.yaml`: version, Fredoka font family, `flutter_test` under `dev_dependencies`.
- `app/test/demo.dart`: `DemoState` and fictional demo data (test-only, never shipped).
- `app/test/redesign_test.dart`: behaviour and layout tests.
- `app/test/shots_test.dart`: writes PNG screenshots of every stage/tab (golden files used as screenshots).
- `app/tool/sync.sh`: copies `lib/ pubspec.yaml assets/ test/` into the scratch project and runs `flutter pub get`.

---

### Task 1: Harness, fonts and the new design system

**Files:**
- Create: `app/tool/sync.sh`, `app/test/demo.dart`, `app/test/redesign_test.dart`, `app/assets/fonts/Fredoka.ttf`
- Modify: `app/pubspec.yaml`, `app/lib/ui.dart` (whole file), `app/lib/main.dart:212-575` (mechanical swaps only, so it compiles)

**Interfaces:**
- Produces in `test/demo.dart`:
  - `class DemoState extends AppState` overriding `init, login, skipLogin, logout, loadYears, scan, discover, scanAll, autoRun, rank, uploadPicks, loadAlbum, exportPdf, setPicks, pickTarget` so that none touches a plugin or the network; each appends its name to `final List<String> calls`. `setPicks` and `pickTarget` also set `picksPerYear` / `target` and notify.
  - `DemoState demo(Stage s, {int tab = 0})`: years 2024, 2023, 2022 with counts 847, 612, 430; `chosenYears = {2024, 2023}`; for `results`, 3 picks per year with scores 96, 91, 89 and fictional Hebrew captions; `album` of 9 object names with `imgs` filled, except one left `null`; `cart` of 2; `prog = 0.42`; `msg = 'מנתח 2024'`. Images are generated in code (solid colour PNG via the `image` package). Every caption is fictional.
  - `Widget host(AppState st, {Size size = const Size(390, 844), bool reduce = false, double textScale = 1})`: `MaterialApp` with `buildTheme()`, RTL, `MediaQuery` overrides, `home: Home(state: st)`.
- Produces in `ui.dart` (later tasks use exactly these):
  - colour constants listed in Global Constraints; `const Curve kOut`, `const Curve kSpring`
  - `TextStyle tx(double size, {int w = 500, Color? color, double h = 1.3})` (Heebo), `TextStyle dx(double size, {int w = 600, Color? color, double h = 1.05})` (Fredoka). A `null` colour means "inherit", so text follows the surface.
  - `ThemeData buildTheme()`; `bool reduceMotion(BuildContext c)`
  - `class Surface extends StatelessWidget { const Surface({required bool dark, required Widget child}) }`: animates background `kInk`/`kCream` over 300ms and sets `DefaultTextStyle` + `IconTheme` to white / `kInk`. `static bool darkOf(BuildContext c)`.
  - `Reveal({required Widget child, int i = 0, double dy = 0.05})`, `Rise(String text, {required TextStyle style, int i = 0, TextAlign? align})` (text slides up out of a clip), `Pressable({required Widget child, VoidCallback? onTap})`
  - `BrandButton(String label, {IconData? icon, VoidCallback? onTap, bool ghost = false})`: pill, yellow with ink text; ghost = outline in the surface's foreground colour; disabled = 40% opacity.
  - `Pill(String label, {required bool selected, required VoidCallback onTap, bool glass = false})`
  - `ScoreBadge(num score)`: yellow pill, ink Fredoka number. `Color scoreColor(num s)`: `>=85 kOk`, `>=70 kSunDeep`, else `kBad`.
  - `NavItem(IconData icon, String label, {int badge = 0})`, `GlassNav({required int index, required List<NavItem> items, required ValueChanged<int> onTap, int primary = 2})`: floating glass pill; item `primary` is drawn as the yellow button.
  - `StoryBars({required int count, required int active, required double value})`: bars before `active` full, `active` filled to `value`, later ones empty; fill colour `kSun`.
  - `KenBurns({required Widget child, Duration period = const Duration(seconds: 11), bool active = true})`: scale 1.02→1.18 with a 3% drift, reversing.
  - `Scrim({double from = 0.4})`: bottom-up `kInk` gradient to place under text on a photo.
  - `CountUp(int value, {required TextStyle style})`, `Wordmark({double size = 20})` ("smiley" + ink pill "ON" in yellow, LTR), `EmptyArt(IconData icon)` (line icon in a circle outline, no emoji), `Panel({required Widget child, EdgeInsetsGeometry padding})` (flat rounded container: white on cream, white 8% on ink, no shadow).
- Removed from `ui.dart`: `Blobs`, `GradientText`, `Floaty`, `Pulse`, `ProgressRing`, `RingPainter`, `SoftCard`, `FloatingNav`, `kPink`, `kCoral`, `kMint`, `kLilac`, `kMuted`, `kBrand`.

- [ ] **Step 1: Write `app/tool/sync.sh`**

```bash
#!/bin/bash
# Copies the app sources into the local scratch Flutter project (the repo has no android/ios scaffolding).
set -e
SRC="$(cd "$(dirname "$0")/.." && pwd)"; W="${SCRATCH:-$HOME/development/smileyon_app}"
rm -rf "$W/lib" "$W/test" "$W/assets" && cp -R "$SRC/lib" "$W/lib" && cp -R "$SRC/assets" "$W/assets" && cp "$SRC/pubspec.yaml" "$W/pubspec.yaml"
[ -d "$SRC/test" ] && cp -R "$SRC/test" "$W/test"
cd "$W" && "${FLUTTER:-$HOME/development/flutter/bin/flutter}" pub get > /dev/null && echo "synced to $W"
```

- [ ] **Step 2: Add Fredoka and bump the version.** Download the variable Fredoka TTF from the Google Fonts GitHub repository (`ofl/fredoka`), save as `app/assets/fonts/Fredoka.ttf`, and confirm with `file` that it is a TrueType font. In `pubspec.yaml`: `version: 0.9.0+12`, a second font family `Fredoka` pointing at it, and `dev_dependencies: flutter_test: sdk: flutter`.

- [ ] **Step 3: Write `test/demo.dart`** as specified in Interfaces.

- [ ] **Step 4: Write the failing tests in `test/redesign_test.dart`**

```dart
testWidgets('every stage builds in the new system', (t) async {
  for (final s in Stage.values) { await t.pumpWidget(host(demo(s), reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull); }
});
testWidgets('no emoji and no old palette in the tree', (t) async {
  final emoji = RegExp(r'[\u{1F300}-\u{1FAFF}☁✅]', unicode: true);
  for (final s in Stage.values) {
    await t.pumpWidget(host(demo(s), reduce: true)); await t.pumpAndSettle();
    for (final w in t.widgetList<Text>(find.byType(Text))) { expect(emoji.hasMatch(w.data ?? ''), isFalse, reason: w.data); }
  }
});
testWidgets('header shows the new version label', (t) async {
  await t.pumpWidget(host(demo(Stage.years), reduce: true)); await t.pumpAndSettle();
  expect(find.text('v0.9.0 (12)'), findsOneWidget);
});
testWidgets('StoryBars fills earlier bars and the active one to value', (t) async { /* pump StoryBars(count: 2, active: 1, value: .5); expect two FractionallySizedBox widthFactors 1.0 and 0.5 */ });
testWidgets('loops stop under reduced motion', (t) async {
  await t.pumpWidget(MediaQuery(data: const MediaQueryData(disableAnimations: true), child: const Directionality(textDirection: TextDirection.rtl, child: KenBurns(child: SizedBox()))));
  await t.pumpAndSettle(); expect(t.hasRunningAnimations, isFalse);
});
```

- [ ] **Step 5: Run and confirm failure.** `bash app/tool/sync.sh && cd ~/development/smileyon_app && $FL test`. Expected: FAIL (emoji found, version label missing, `StoryBars`/`KenBurns` undefined).

- [ ] **Step 6: Rewrite `ui.dart`** with the Interfaces above. Then make the minimum swaps in `main.dart` widgets so it compiles and passes: replace removed colours/components with the new ones, delete the `Blobs` layer, replace each emoji with a Material Rounded icon or `EmptyArt`, replace the header logo with `Wordmark` and the label `v0.9.0 (12)`, `FloatingNav` → `GlassNav`. Layouts stay as they are for now.

- [ ] **Step 7: Run.** `bash app/tool/sync.sh && cd ~/development/smileyon_app && $FL analyze && $FL test`. Expected: analyze reports no errors; all tests PASS.

- [ ] **Step 8: Commit.** `git add app docs && git commit -m "SmileyON 0.9.0: new design system (sun/ink/cream, Fredoka), test harness"`

---

### Task 2: App shell, surfaces and transitions

**Files:** Modify `app/lib/main.dart` (`_HomeState.build`, `_header`, `_title`); Test `app/test/redesign_test.dart`

**Interfaces:**
- Consumes: `Surface`, `GlassNav`, `Wordmark`, `Rise`, `kOut`.
- Produces in `main.dart`: top-level `bool darkFor(Stage s, int tab)`: tab 1 → true; tabs 2, 3 → false; tab 0 → true for `years, scanning, faces, ranking, results`, false for `login`. `_title(String t, {String? sub})` now renders the title with `Rise` in `dx(30)`.

- [ ] **Step 1: Failing tests**

```dart
test('darkFor follows the spec', () {
  expect(darkFor(Stage.login, 0), isFalse); expect(darkFor(Stage.results, 0), isTrue);
  expect(darkFor(Stage.results, 1), isTrue); expect(darkFor(Stage.results, 2), isFalse); expect(darkFor(Stage.results, 3), isFalse);
});
testWidgets('nav switches tabs through setTab and hides on login', (t) async {
  final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
  await t.tap(find.text('אלבום')); await t.pumpAndSettle(); expect(st.tab, 1);
  await t.tap(find.text('ספר')); await t.pumpAndSettle(); expect(st.tab, 2);
  await t.pumpWidget(host(demo(Stage.login), reduce: true)); await t.pumpAndSettle(); expect(find.byType(GlassNav), findsNothing);
});
testWidgets('logout is wired', (t) async {
  final st = demo(Stage.years)..token = 'x'; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
  await t.tap(find.text('יציאה')); expect(st.calls, contains('logout'));
});
```

- [ ] **Step 2: Run, confirm failure** (`darkFor` undefined).
- [ ] **Step 3: Implement.** Wrap the scaffold body in `Surface(dark: darkFor(st.stage, st.tab))`; `extendBody: true` so content runs under the glass nav; header transparent over content. Stage switch: outgoing fades and moves up 3%, incoming rises from 6%, 400ms `kOut`. Tab switch: cross-fade 350ms. Nav items keep labels `סריקה, אלבום, ספר, עגלה` and the cart badge; all four labels are always visible.
- [ ] **Step 4: Run** analyze + test. Expected: PASS.
- [ ] **Step 5: Commit.** `git commit -am "Redesign: shell, dark/light surfaces, glass nav, stage transitions"`

---

### Task 3: Login and years

**Files:** Modify `app/lib/main.dart` (`_login`, `_heroCard`, `_years`, `_yearRow`, new `_covers` cache in `_HomeState`); Test `app/test/redesign_test.dart`

**Interfaces:**
- Consumes: Task 1 components; `Analyzer.thumb(AssetEntity a, int px, {int q})` (existing, unchanged).
- Produces: `final Map<int, Uint8List?> _covers` in `_HomeState` (year → cover bytes; a key with `null` means "tried and failed") and `void _loadCovers()`, which for each year not yet in `_covers` takes the newest `Shot` of that year from `st.all` and calls `Analyzer.thumb(s.a, 600)` inside try/catch, then `setState`. Display only; it never writes to `AppState`. Task 4 reads `_covers`.

- [ ] **Step 1: Failing tests**

```dart
testWidgets('login keeps both actions', (t) async {
  final st = demo(Stage.login); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
  await t.tap(find.text('התחברות עם Google')); expect(st.calls, contains('login'));
  await t.tap(find.text('המשך בלי התחברות (ללא העלאה)')); expect(st.calls, contains('skipLogin'));
});
testWidgets('years: rows toggle, quick chips and actions are wired', (t) async {
  final st = demo(Stage.years); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
  await t.tap(find.text('2022')); await t.pump(); expect(st.chosenYears, contains(2022));
  await t.tap(find.text('2024')); await t.pump(); expect(st.chosenYears, isNot(contains(2024)));
  await t.tap(find.text('כל השנים')); await t.pump(); expect(st.chosenYears, {2024, 2023, 2022});
  await t.tap(find.text('נקה')); await t.pump(); expect(st.chosenYears, isEmpty);
  await t.tap(find.text('6')); expect(st.picksPerYear, 6);
  await t.ensureVisible(find.text('סריקה אוטומטית של כל הגלריה')); await t.tap(find.text('סריקה אוטומטית של כל הגלריה')); expect(st.calls, contains('autoRun'));
});
testWidgets('years: a cover that fails to load shows a colour surface', (t) async { /* DemoState shots have fake AssetEntity ids, so thumb() throws or returns null; expect no exception and the year numeral still visible */ });
```

- [ ] **Step 2: Run, confirm failure.**
- [ ] **Step 3: Implement login.** Top half: 3–4 tilted photo frames (white 5px border, radius 14, shadow) each filled by a `CustomPainter` scene drawn from palette colours (sun disc over a horizon line, hills; no emoji, no stock photos), drifting slowly (±6px, 6–8s, staggered, off under reduced motion). Bottom half on cream: headline `הספר הכי יפה,` / `בלי מאמץ` with `Rise` in `dx(34)`, the existing paragraph, both buttons.
- [ ] **Step 4: Implement years (dark).** Call `_loadCovers()` when `st.all` becomes non-empty. Each year row: 64×64 cover (radius 16) or a `kSun2` surface when missing, year in `dx(40, color: white)`, count in `tx(13)`, selection tick that scales in with `kSpring`, selected row gets a 2px `kSun` outline. Quick chips, the "תמונות לשנה" chips, the person-filter `Panel`, `החליפו`, the switch, `בחרו את הפנים`, the two scan buttons and `טען שוב / בקשת הרשאה` all keep their conditions; primary = `סריקה אוטומטית של כל הגלריה`, the rest ghost. The list scrolls; the action block stays pinned at the bottom above the nav.
- [ ] **Step 5: Run** analyze + test. Expected: PASS.
- [ ] **Step 6: Commit.** `git commit -am "Redesign: login collage and years screen with year covers"`

---

### Task 4: Scanning, ranking and faces

**Files:** Modify `app/lib/main.dart` (`_progress`, `_showPrompt`, `_faces`); Test `app/test/redesign_test.dart`

**Interfaces:** Consumes `StoryBars`, `Scrim`, `CountUp`, `_covers` (Task 3).

- [ ] **Step 1: Failing tests**

```dart
testWidgets('scanning shows real two-phase bars, percent, msg and steps', (t) async {
  final st = demo(Stage.scanning); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
  final b = t.widget<StoryBars>(find.byType(StoryBars)); expect([b.count, b.active, b.value], [2, 0, 0.42]);
  expect(find.text('42%'), findsOneWidget); expect(find.text('מנתח 2024'), findsOneWidget);
  expect(find.text('חדות וחשיפה בכל תמונה (על המכשיר)'), findsOneWidget);
  await t.tap(find.text('הנחיית הסוכן')); await t.pumpAndSettle(); expect(find.text('סגור'), findsOneWidget);
});
testWidgets('ranking activates the second bar', (t) async {
  await t.pumpWidget(host(demo(Stage.ranking), reduce: true)); await t.pumpAndSettle();
  expect(t.widget<StoryBars>(find.byType(StoryBars)).active, 1);
});
testWidgets('no ticker runs while scanning', (t) async {
  await t.pumpWidget(host(demo(Stage.scanning))); await t.pump(const Duration(seconds: 3)); expect(t.hasRunningAnimations, isFalse);
});
testWidgets('faces: tap picks, skip passes null', (t) async { /* tap first face → calls contains 'pickTarget' and st.target != null; tap 'דלגו: בלי סינון לפי אדם' → st.target == null */ });
testWidgets('a very long msg stays on one or two lines without overflow', (t) async { /* st.msg = 'א' * 200 at 320×568; expect takeException isNull */ });
```

- [ ] **Step 2: Run, confirm failure.**
- [ ] **Step 3: Implement the progress screen (dark, edge to edge).** Background: the loaded year covers, switched by a static cross-fade every 4s driven by a `Timer` (no Ken Burns, no repeating controller; with no covers, plain `kInk`). Over it `Scrim`, `StoryBars(count: 2, active: scanning ? 0 : 1, value: st.prog)` at the top, the percent in `dx(88)`, the existing title, `st.msg`, the "נותחו … תמונות" line, the four existing steps with the same done/current logic on a translucent `Panel`, and the `הנחיית הסוכן` ghost button. The prompt dialog keeps its content in the new theme.
- [ ] **Step 4: Implement faces (dark).** 3-column grid of circular crops, staggered `Reveal`; on tap a `kSun` ring pops with `kSpring` before `st.pickTarget` runs (call it immediately; the ring is decoration, never a delay).
- [ ] **Step 5: Run** analyze + test. Expected: PASS.
- [ ] **Step 6: Commit.** `git commit -am "Redesign: scan progress with story bars, faces grid"`

---

### Task 5: Results feed and "למה נבחרה"

**Files:** Modify `app/lib/main.dart` (`_results`, `_pickCard`, `_why`, `_bar`); Test `app/test/redesign_test.dart`

**Interfaces:** Consumes `KenBurns`, `Scrim`, `ScoreBadge`, `Pill(glass: true)`, `CountUp`, `Rise`. Produces `final Map<Pick, Uint8List?> _heroes` in `_HomeState` (display-only larger thumbnail via `Analyzer.thumb(p.s.a, 1080)`, try/catch, fallback `p.thumb`).

- [ ] **Step 1: Failing tests**

```dart
testWidgets('results: year hero, moments line, rail and actions', (t) async {
  final st = demo(Stage.results); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
  expect(find.text('2024'), findsWidgets); expect(find.text('3 רגעים'), findsWidgets);
  await t.tap(find.widgetWithText(Pill, '2023')); await t.pumpAndSettle(); expect(st.fYear, 2023);
  await t.tap(find.text('העלו את הנבחרות')); expect(st.calls, contains('uploadPicks'));
});
testWidgets('tapping a pick opens the reason route with a Hero and closes on back', (t) async {
  await t.pumpWidget(host(demo(Stage.results), reduce: true)); await t.pumpAndSettle();
  await t.tap(find.byType(ScoreBadge).first); await t.pumpAndSettle();
  expect(find.text('למה נבחרה?'), findsOneWidget); expect(find.text('פירוט הציון'), findsOneWidget); expect(find.byType(Hero), findsWidgets);
  await t.pageBack(); await t.pumpAndSettle(); expect(find.text('למה נבחרה?'), findsNothing);
});
testWidgets('a year with zero picks shows the existing empty text', (t) async { /* st.results[2022] = []; expect 'לא נמצאו התאמות בשנה הזו' and no exception */ });
testWidgets('a 120-character caption is ellipsised on the rail', (t) async { /* 320×568; takeException isNull */ });
```

- [ ] **Step 2: Run, confirm failure.**
- [ ] **Step 3: Implement the feed (dark, edge to edge, one vertical scroll).** Order: person-filter row (scrolls), then per year a section: hero of the first pick at 55% of screen height inside `KenBurns(active: section is on screen)` with `Scrim`, year in `dx(92)` via `Rise`, `'${n} רגעים'`; below it a horizontal rail of pick cards (108×138, radius 20, `ScoreBadge`, caption one line, the first card outlined in `kSun`, the cloud icon when `p.obj != null`). At the end the upload card (`Panel`, check icon instead of the emoji, same texts and the `צפו באלבום באפליקציה` button). Pinned: glass year chips at the top; `העלו את הנבחרות`/`העלו שוב` and `מחדש` at the bottom above the nav. `st.msg` and `st.upMsg` keep their conditions.
- [ ] **Step 4: Implement the reason screen.** Replace `showModalBottomSheet` in `_why` with `Navigator.push(PageRouteBuilder(opaque: false, barrierDismissible: true, barrierColor: kInk at 55%, …))` sliding up over 420ms `kOut`: a cream sheet with top radius 28 covering about 88% of the height, a close icon button, the photo large inside `Hero(tag: p)` (same tag on the rail card), `CountUp` score in `dx(44)`, the existing texts, and `_bar` rows that fill with a 60ms stagger using `scoreColor`. All numbers and formulas in `_why` stay exactly as they are.
- [ ] **Step 5: Run** analyze + test. Expected: PASS.
- [ ] **Step 6: Commit.** `git commit -am "Redesign: results feed with Ken Burns heroes, reason screen with Hero"`

---

### Task 6: Album, cart, book tab, sheets and the cover

**Files:** Modify `app/lib/main.dart` (`_tile`, `_empty`, `_album`, `_cart`, `_book`, `_coverPreview`, `_editCover`, `_pickLayout`), `app/lib/book.dart` (`kCoverColors`, `BookCfg.color`, text drawing in `FrontPainter`/`SpinePainter`/`SpreadPainter`), `app/lib/pages.dart` (`LayoutThumb` selection colour only); Test `app/test/redesign_test.dart`

**Interfaces:** Consumes Task 1 components. Produces: `kCoverColors[5]` becomes `CoverColors(Color(0xFFFFD21F), Color(0xFF1B1915), 'צהוב')`; `BookCfg.color` default becomes `5`. List order and length are unchanged.

- [ ] **Step 1: Failing tests**

```dart
test('cover default is sun yellow, saved index still wins', () async {
  expect(BookCfg().cc.bg, const Color(0xFFFFD21F)); expect(kCoverColors.length, 8); expect(kCoverColors[0].name, 'ורוד');
  SharedPreferences.setMockInitialValues({'b_color': 0}); final b = BookCfg(); await b.load(); expect(b.color, 0);
});
test('cover painters draw no emoji', () { /* paint FrontPainter and SpreadPainter into a PictureRecorder; read book.dart source and expect it contains no character in U+1F300–U+1FAFF */ });
testWidgets('album: tap toggles cart; a missing image shows a placeholder', (t) async {
  final st = demo(Stage.results, tab: 1); final n = st.cart.length; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
  await t.tap(find.byType(Image).last); await t.pump(); expect(st.cart.length, isNot(n)); expect(t.takeException(), isNull);
  await t.tap(find.text('רענון')); expect(st.calls, contains('loadAlbum'));
});
testWidgets('cart: tap removes, checkout stays disabled', (t) async { /* tab 3: tap first tile → cart shrinks; 'המשך להזמנה (בקרוב)' has onTap == null */ });
testWidgets('book: cover editor and layout picker open, export is wired', (t) async {
  final st = demo(Stage.results, tab: 2); await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle();
  await t.tap(find.text('ייצוא PDF')); expect(st.calls, contains('exportPdf'));
  await t.tap(find.text('עיצוב כריכה')); await t.pumpAndSettle(); expect(find.text('כותרת משנה'), findsOneWidget); expect(find.text('סיום'), findsOneWidget);
});
testWidgets('empty album and empty cart show EmptyArt and the existing texts', (t) async { /* 'עוד אין תמונות', 'העגלה ריקה' */ });
```

- [ ] **Step 2: Run, confirm failure.**
- [ ] **Step 3: Cover.** In `book.dart`: update entry 5 and the default as in Interfaces; remove the `'😊'` draw call in `FrontPainter`; change `'SmileyON 😊'` to `'SmileyON'` in `SpreadPainter`; add `fontFamily: 'Fredoka'` to the title, subtitle and spine text styles (page captions in `pages.dart` are not touched). Nothing else in the file changes.
- [ ] **Step 4: Album (dark) and cart (light).** Grid with 3px gaps and radius 6; selected = 3px `kSun` inset border plus a tick that scales in with `kSpring`; missing bytes = `kSun2` at 15% with a spinner (existing condition); decode error = icon placeholder. Titles via `_title`; cart title number through `CountUp`. Empty states use `EmptyArt(Icons.photo_library_outlined)` / `EmptyArt(Icons.shopping_bag_outlined)`.
- [ ] **Step 5: Book tab and sheets (light).** Cover and pages on cream with a soft shadow; the two top buttons, the status line, `סידור אוטומטי`, the page caption and `סידור עמוד` keep their conditions. Both bottom sheets keep every field and callback; colour swatches get a `kInk` ring when selected (yellow is invisible on a yellow swatch); `LayoutThumb` selection colour → `kInk` if it was pink.
- [ ] **Step 6: Run** analyze + test. Expected: PASS.
- [ ] **Step 7: Commit.** `git commit -am "Redesign: album, cart, book tab and sheets; cover defaults to sun yellow, no emoji"`

---

### Task 7: Whole-app checks, screenshots and report

**Files:** Create `app/test/shots_test.dart`; Modify `app/test/redesign_test.dart`, `CLAUDE.md` (the "Repo state" paragraph only)

- [ ] **Step 1: Add the cross-screen tests**

```dart
for (final size in const [Size(320, 568), Size(390, 844)]) for (final scale in const [1.0, 1.3])
  testWidgets('no overflow at $size x$scale', (t) async {
    for (final s in Stage.values) for (final tab in [0, 1, 2, 3]) {
      if (s == Stage.login && tab != 0) continue;
      await t.pumpWidget(host(demo(s, tab: tab), size: size, textScale: scale, reduce: true)); await t.pumpAndSettle(); expect(t.takeException(), isNull, reason: '$s tab $tab');
    }
  });
testWidgets('reduced motion: nothing keeps animating on any screen', (t) async { /* same loop with reduce: true; expect t.hasRunningAnimations isFalse */ });
test('no English UI strings were added', () { /* read lib/main.dart and lib/ui.dart; every string literal passed to Text/label that contains [A-Za-z]{3,} must be one of the allow-list: 'SmileyON', 'smiley', 'ON', 'Google', 'PDF', 'Gemini', 'ML Kit', 'A4', 'Cloud Storage', 'v0.9.0 (12)', font family names */ });
```

- [ ] **Step 2: Run and fix** until `$FL analyze` is clean and `$FL test` passes.
- [ ] **Step 3: Screenshots.** `shots_test.dart` loads Heebo and Fredoka with `FontLoader`, pumps each stage and each tab at 390×844 with motion on (`pump(const Duration(seconds: 2))`), and calls `expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/<name>.png'))`. Run `$FL test --update-goldens test/shots_test.dart`, then open each PNG and compare it with the chosen mockup: palette, Fredoka numerals, scrim under every text on a photo, glass nav, no leftover pink/gradient/emoji. Fix what differs. The `shots/` folder is not committed.
- [ ] **Step 4: Try the web build for motion review.** In a copy of the scratch project run `$FL create --platforms=web .` and `$FL build web -t test/demo_main.dart` (a small entry that runs `host(demo(Stage.results))` with a visible "הדגמה" banner). If the plugins block compilation, stop there and record it; the golden screenshots remain the evidence. Do not spend more than one attempt on making the web build work.
- [ ] **Step 5: Update `CLAUDE.md`.** Correct the "Repo state" paragraph: `main` holds 0.8.3; branch `redesign` holds 0.9.0+12, not built in Cloud Build and not tested on a device.
- [ ] **Step 6: Commit.** `git add app CLAUDE.md && git commit -m "SmileyON 0.9.0+12: redesign checks, screenshot harness"`
- [ ] **Step 7: Report to the owner in short Hebrew:** what changed, the screenshots, what was verified (analyze, widget tests, rendered screenshots with fictional demo data) and what was not (no real phone, no Cloud Build, scan-screen performance on a device unknown), and ask whether to run a Cloud Build. No push, no build before the answer.
