# Editable Captions and Full-Slot Photos Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every photo in a book page fills its layout slot, and every caption on a book page can be edited by the customer and is kept on the device.

**Architecture:** `fitBox` in `app/lib/layout_fit.dart` stops shrinking the box and only chooses the crop window (centred on faces); its cost gains a face-cut penalty so the automatic flow still prefers the least-crop layout. Customer captions are a map (uploaded object name -> text) on `BookCfg`, read through `AppState.captionFor`, edited from a pencil on each caption slot of `BookPageView`.

**Tech Stack:** Flutter/Dart, `shared_preferences`, `flutter_test`. No new dependency.

**Spec:** `docs/superpowers/specs/2026-12-10-captions-fill-design.md`

## Global Constraints

- App only (`app/`). No server change, no new package, no added Gemini call.
- UI strings are Hebrew, RTL. English text in the UI is a bug. Exact strings: `הוסיפו כיתוב`, `כיתוב לתמונה`, `שמירה`, `חזרה לכיתוב המקורי`, `הטקסט ארוך מדי למקום הזה`.
- The pencil and the placeholder never appear in the PDF.
- Test data is fictional demo data (`app/test/demo.dart`), labelled as such.
- Match the dense style of the file being edited (long lines, short names); do not reformat.
- Version `0.11.2+16` in `app/pubspec.yaml`; header label `v0.11.2 (16)` in `app/lib/main.dart` (currently `v0.11.1 (15)`, line ~694).
- Work on local branch `captions-fill`. Commit locally; never push (pushing needs the owner's fresh approval).
- Running tests: there is no Flutter project in the repo. `bash app/tool/sync.sh` copies `lib/`, `test/`, `assets/`, `pubspec.yaml` into `~/development/smileyon_app`; then run `~/development/flutter/bin/flutter test <file>` and `flutter analyze` **in that directory**. Sync again after every edit. Below, "T: `<file>`" means sync, then run that test file there.
- Nothing is tested on a device; reports must say so.

## Review Focus

1. Broken photo info (aspect 0, NaN or infinite) or a zero-size slot: `fitBox` must not throw and must return finite `ax`, `ay` in -1..1. Test in Task 1.
2. Faces wider or taller than the visible window (cannot fit): window centred on the faces, `cut` true, alignment still in -1..1. Test in Task 1.
3. A corrupt or non-map `b_caps` value in SharedPreferences: `BookCfg.load` ends with an empty map and the other settings loaded. Test in Task 2.
4. Layouts with several caption slots (`pp-08-alternate-2`, `pp-14-3-side-caps`): each pencil edits the caption of its own photo, not the first one. Test in Task 3.
5. Caption text with line breaks, one very long word, or mixed Hebrew and Latin: `captionFits` answers without throwing; a 5-line text does not fit. Test in Task 3.

---

### Task 1: Photos always fill the slot

**Files:**
- Modify: `app/lib/layout_fit.dart` (`Fit`, `kMaxCrop`, `fitBox`, `fitCost`)
- Create: `app/test/layout_fit_test.dart`

**Interfaces:**
- Produces: `class Fit { final Rect rect; final double ax, ay, crop; final bool cut; }` (`boxFrac` removed); `const double kCutPenalty = 8.0;`; `Fit fitBox(Rect slot, PhotoInfo info)` (signature unchanged); `double fitCost(Fit f)` = `f.crop + (f.cut ? kCutPenalty : 0)`. `kMaxCrop` is deleted. Callers in `pages.dart` and `book.dart` use only `rect`, `ax`, `ay` and need no edit.
- Why 8.0: a page has at most 4 photos and the flow compares `cost / n` plus bonuses below 0.2, so one cut face (>= 8/4 = 2) always loses to any candidate with none (< 1.2).

- [ ] **Step 1: Write the failing tests** in `app/test/layout_fit_test.dart`

```dart
const slotTall = Rect.fromLTWH(10, 20, 300, 600), slotWide = Rect.fromLTWH(0, 0, 600, 300);
test('the box is always the slot', () {
  for (final s in [slotTall, slotWide, const Rect.fromLTWH(0, 0, 400, 400)])
    for (final a in [0.4, 0.75, 1.0, 1.5, 2.5])
      for (final f in [null, const Rect.fromLTWH(0.0, 0.3, 0.2, 0.2), const Rect.fromLTWH(0.05, 0.1, 0.9, 0.5)])
        expect(fitBox(s, PhotoInfo(a, f)).rect, s);
});
test('no face: centred, crop is the lost area', () {
  final f = fitBox(slotTall, const PhotoInfo(2.0, null)); // slot 0.5, photo 2.0: a quarter of the width is visible
  expect(f.ax, 0); expect(f.ay, 0); expect(f.crop, closeTo(0.75, 1e-9)); expect(f.cut, isFalse);
});
test('a face that fits is kept inside the window', () {
  final f = fitBox(slotTall, const PhotoInfo(2.0, Rect.fromLTWH(0.80, 0.3, 0.10, 0.2))); // window 0.25 wide
  expect(f.cut, isFalse); expect(f.ax, greaterThan(0.5)); expect(f.ax, lessThanOrEqualTo(1));
});
test('faces wider than the window: cut, centred on them', () {
  final f = fitBox(slotTall, const PhotoInfo(2.0, Rect.fromLTWH(0.1, 0.3, 0.8, 0.2)));
  expect(f.cut, isTrue); expect(f.ax, closeTo(0, 1e-9));
});
test('same shape: nothing cropped', () { final f = fitBox(slotWide, const PhotoInfo(2.0, null)); expect(f.crop, closeTo(0, 1e-9)); });
test('a cut face costs more than any crop', () {
  final cut = fitBox(slotTall, const PhotoInfo(2.0, Rect.fromLTWH(0.1, 0.3, 0.8, 0.2))), plain = fitBox(slotTall, const PhotoInfo(2.5, null));
  expect(fitCost(cut), greaterThan(fitCost(plain) + 4));
});
test('broken input does not throw', () {
  for (final a in [0.0, double.nan, double.infinity, -1.0]) { final f = fitBox(slotTall, PhotoInfo(a, null)); expect(f.ax.isFinite && f.ay.isFinite && f.crop.isFinite, isTrue); }
  final z = fitBox(Rect.zero, const PhotoInfo(1.5, null)); expect(z.ax.isFinite && z.ay.isFinite && z.crop.isFinite, isTrue);
});
```

- [ ] **Step 2:** T: `test/layout_fit_test.dart`. Expected: compile failure (`cut` not defined).

- [ ] **Step 3: Rewrite `fitBox` and `fitCost`**

Box = `slot`. With `a` = photo aspect and `s` = slot aspect: when `a > s` the visible width fraction is `s / a` (height 1), otherwise the visible height fraction is `a / s`. `crop = 1 - vw * vh`. The window offset on the cropped axis is the face centre minus half the window, clamped to `0..1 - v` (centred without a face); keep the existing 0.04 face margin; `cut` is true when the margined face area is not inside the window on that axis. `ax`/`ay` map the offset to -1..1 as today. An aspect that is not finite or not positive, or a slot with a non-positive side, is treated as `kUnknown.aspect` / returns `Fit(slot, 0, 0, 0, false)`. Update the doc comment above `fitBox` (it still describes shrinking).

- [ ] **Step 4:** T: `test/layout_fit_test.dart` -> all pass. Then the full suite (`flutter test`) and `flutter analyze` -> no new failures; fix any test that relied on a shrunken box.

- [ ] **Step 5: Commit** `fix(app): photos always fill their layout slot, crop centred on faces`

---

### Task 2: Customer captions kept on the device

**Files:**
- Modify: `app/lib/book.dart` (`BookCfg`), `app/lib/main.dart` (`captionFor` ~line 353, `logout` ~line 211)
- Create: `app/test/captions_test.dart`

**Interfaces:**
- Produces on `BookCfg`: `Map<String, String> caps = {};` saved by `save()` / read by `load()` as one JSON string under the SharedPreferences key `b_caps`.
- Produces on `AppState`: `String agentCaption(String o)` (today's `captionFor` body); `String captionFor(String o)` = `book.caps[o] ?? agentCaption(o)`; `Future<void> setCaption(String o, String? text)`: `null` removes the entry, any string (also empty = "no caption") stores it trimmed; then `book.save()` and `notifyListeners()`.
- `logout()` also clears `book.caps` and saves the book.

- [ ] **Step 1: Write the failing tests** in `app/test/captions_test.dart` (use `SharedPreferences.setMockInitialValues`; build the state the way `redesign_test.dart` does with `demo(Stage.results, tab: 2)`, taking an object name `o` from its album)

```dart
test('caps round-trip through save and load', () async {
  SharedPreferences.setMockInitialValues({});
  final a = BookCfg()..caps['u/demo/1.jpg'] = 'כיתוב הדגמה'; await a.save();
  final b = BookCfg(); await b.load(); expect(b.caps, {'u/demo/1.jpg': 'כיתוב הדגמה'});
});
test('corrupt b_caps loads as empty, other settings still load', () async {
  for (final bad in ['{oops', '[1,2]', '{"a":5}']) {
    SharedPreferences.setMockInitialValues({'b_caps': bad, 'b_title': 'ספר הדגמה'});
    final b = BookCfg(); await b.load(); expect(b.caps, isEmpty); expect(b.title, 'ספר הדגמה');
  }
});
test('captionFor: customer text wins, null restores the agent caption, empty stays empty', () async {
  final agent = st.agentCaption(o); expect(st.captionFor(o), agent);
  await st.setCaption(o, '  טקסט של הלקוח  '); expect(st.captionFor(o), 'טקסט של הלקוח');
  await st.setCaption(o, ''); expect(st.captionFor(o), '');
  await st.setCaption(o, null); expect(st.captionFor(o), agent);
});
test('logout clears the customer captions', () async {
  await st.setCaption(o, 'טקסט של הלקוח'); await st.logout(); expect(st.book.caps, isEmpty);
  final b = BookCfg(); await b.load(); expect(b.caps, isEmpty);
});
```

(`'{"a":5}'`: non-string values are dropped, so the map is empty.)

- [ ] **Step 2:** T: `test/captions_test.dart`. Expected: compile failure (`caps` not defined).
- [ ] **Step 3: Implement** the members above. `load()` decodes inside try/catch and keeps only string values.
- [ ] **Step 4:** T: `test/captions_test.dart` -> pass; full suite and `flutter analyze` clean.
- [ ] **Step 5: Commit** `feat(app): customer captions stored on the device`

---

### Task 3: Pencil, caption sheet, version, docs

**Files:**
- Modify: `app/lib/pages.dart` (`BookPageView`, new `captionFits`), `app/lib/main.dart` (`_book` ~line 812, new `_editCaption`, header label), `app/pubspec.yaml`, `CLAUDE.md`
- Modify: `app/test/captions_test.dart` (widget tests)

**Interfaces:**
- Consumes: `AppState.captionFor`, `agentCaption`, `setCaption`, `BookCfg.caps` (Task 2).
- Produces in `pages.dart`: `bool captionFits(String text, Slot slot, double pageAspect)`: lays the text out with exactly `CaptionPainter`'s style at a reference page 1000 wide (`slotRect(slot, 1000, 1000 / pageAspect)`, font size 34) and returns true when it needs at most 4 lines and its height is at most the slot's height. Empty text fits.
- `BookPageView` gains `final void Function(int photoIdx, Slot slot)? onEditCaption;` (null = no pencil, as before).

**Behaviour:**
- `BookPageView` draws caption text with `CustomPaint(painter: CaptionPainter(t, w * 0.034))` instead of the `Text` widget, so the preview breaks lines exactly like the PDF.
- With `onEditCaption` set, each caption slot is one tap target with key `ValueKey('cap-edit-$idx')` (`idx` = the photo index the caption belongs to, the same index used to read `caps[idx]`) and shows `Icons.edit_rounded` at the slot's top-start corner, over the text, sized so it fits the narrowest slot (32% of the page width). An empty caption shows `הוסיפו כיתוב` in `kMut`.
- `_book` passes `onEditCaption: (i, s) => _editCaption(objs[i], s)`.
- `_editCaption(String obj, Slot slot)`: modal bottom sheet, RTL, bottom padding = `MediaQuery.viewInsetsOf(ctx).bottom`. Title `כיתוב לתמונה`; `TextField` (key `ValueKey('cap-field')`, initial text `captionFor(obj)`, 2 to 4 lines, `maxLength: 200`); while `!captionFits(text, slot, book.aspect)` the line `הטקסט ארוך מדי למקום הזה` shows and `שמירה` is disabled; `שמירה` calls `setCaption(obj, text)` and closes; `חזרה לכיתוב המקורי` appears only when `book.caps.containsKey(obj)`, calls `setCaption(obj, null)` and closes. Reuse `BrandButton` and the sheet look of `_pickLayout`.

- [ ] **Step 1: Write the failing tests** (append to `app/test/captions_test.dart`; host and viewport helpers as in the `book:` test of `redesign_test.dart`; swipe to page 1 the same way; set `st.book.pageLayouts = ['pp-02-photo-cap-bottom']` so page 1 has a caption)

```dart
test('captionFits', () {
  final s = layoutById('pp-02-photo-cap-bottom')!.slots.last; const a = 210 / 297;
  expect(captionFits('', s, a), isTrue); expect(captionFits('יום כיף בים', s, a), isTrue);
  expect(captionFits('א\nב\nג\nד\nה', s, a), isFalse);
  expect(captionFits('מילה ' * 80, s, a), isFalse);
  expect(() => captionFits('א' * 300, s, a), returnsNormally); expect(() => captionFits('Demo טקסט mixed 123', s, a), returnsNormally);
});
testWidgets('pencil edits the caption and the original comes back', (t) async {
  // open book tab, go to page 1
  expect(find.byIcon(Icons.edit_rounded), findsOneWidget);
  await t.tap(find.byKey(const ValueKey('cap-edit-0'))); await t.pumpAndSettle();
  expect(find.text('כיתוב לתמונה'), findsOneWidget); expect(find.text('חזרה לכיתוב המקורי'), findsNothing);
  await t.enterText(find.byKey(const ValueKey('cap-field')), 'טקסט של הלקוח'); await t.pump();
  await t.tap(find.text('שמירה')); await t.pumpAndSettle();
  expect(st.captionFor(objs[0]), 'טקסט של הלקוח');
  await t.tap(find.byKey(const ValueKey('cap-edit-0'))); await t.pumpAndSettle();
  await t.tap(find.text('חזרה לכיתוב המקורי')); await t.pumpAndSettle();
  expect(st.captionFor(objs[0]), st.agentCaption(objs[0]));
});
testWidgets('too long: message shown, save disabled', (t) async {
  // open the sheet as above
  await t.enterText(find.byKey(const ValueKey('cap-field')), 'א\nב\nג\nד\nה'); await t.pump();
  expect(find.text('הטקסט ארוך מדי למקום הזה'), findsOneWidget);
  expect(t.widget<BrandButton>(find.widgetWithText(BrandButton, 'שמירה')).onTap, isNull);
});
testWidgets('empty caption shows the placeholder', (t) async {
  // setCaption(objs[0], '') before pumping; page 1
  expect(find.text('הוסיפו כיתוב'), findsOneWidget);
});
testWidgets('two captions on a page: each pencil edits its own photo', (t) async {
  // pageLayouts = ['pp-08-alternate-2']; page 1 holds photos 0 and 1
  expect(find.byKey(const ValueKey('cap-edit-0')), findsOneWidget); expect(find.byKey(const ValueKey('cap-edit-1')), findsOneWidget);
  await t.tap(find.byKey(const ValueKey('cap-edit-1'))); await t.pumpAndSettle();
  await t.enterText(find.byKey(const ValueKey('cap-field')), 'השני'); await t.pump(); await t.tap(find.text('שמירה')); await t.pumpAndSettle();
  expect(st.captionFor(objs[1]), 'השני'); expect(st.book.caps.containsKey(objs[0]), isFalse);
});
test('the PDF path draws no pencil and no placeholder', () {
  final src = File('lib/book.dart').readAsStringSync();
  expect(src.contains('הוסיפו כיתוב'), isFalse); expect(src.contains('Icons.edit'), isFalse);
});
```

Note for the two-caption test: `_bestAssign` may swap the two photos between slots; assert through the keys (which carry the photo index), not through positions.

- [ ] **Step 2:** T: `test/captions_test.dart`. Expected: compile failure (`captionFits` not defined).
- [ ] **Step 3: Implement** `captionFits`, the `BookPageView` changes, `_editCaption` and the `_book` wiring as described under Behaviour.
- [ ] **Step 4:** T: `test/captions_test.dart` -> pass.
- [ ] **Step 5: Version and docs.** `app/pubspec.yaml` -> `version: 0.11.2+16`; header label -> `v0.11.2 (16)`. In `CLAUDE.md`: "Repo state" paragraph (branch `captions-fill` on top of `main` at 0.11.2+16, local, unpushed, not built, not run on a device) and the Flutter app paragraph about `book.dart` (photos always fill the slot with a face-centred crop and a face-cut penalty in the layout choice; customer captions in `BookCfg.caps` under `b_caps`, cleared on logout, pencil on caption slots, never in the PDF).
- [ ] **Step 6:** Full suite and `flutter analyze` -> clean (update any test that pins the old version label). Then render the book screenshot with fictional demo data: `flutter test test/shots_test.dart --update-goldens` and look at the `11_book` image: no white gaps around photos, pencil visible beside the caption.
- [ ] **Step 7: Commit** `feat(app): 0.11.2 pencil to edit captions on book pages`
