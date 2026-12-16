// Face detection on the large image (0.11.2): the pure rules around it, the failed-versus-zero distinction through the cache, the Hebrew scene labels
// and the reason screen footnote. ML Kit and the gallery cannot run here. Demo data only: fictional ids, images generated in code, made-up error texts.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/api.dart';
import 'package:smileyon_app/cache.dart';
import 'package:smileyon_app/face_align.dart';
import 'package:smileyon_app/main.dart';
import 'package:smileyon_app/ui.dart';
import 'demo.dart';

Uint8List jpg(int w, int h) => Uint8List.fromList(img.encodeJpg(img.Image(width: w, height: h), quality: 80));

RawFace rf(double l, double t, double r, double b, {double? smile, double? eyes}) {
  final Pt e1 = (x: l + (r - l) * 0.3, y: t + (b - t) * 0.4), e2 = (x: l + (r - l) * 0.7, y: t + (b - t) * 0.4);
  return (l: l, t: t, r: r, b: b, yaw: 0, eyeL: e1, eyeR: e2, nose: null, mouthL: null, mouthR: null, smile: smile, eyes: eyes);
}

Finder badge() => find.descendant(of: find.byType(ScoreBadge).first, matching: find.byType(Text));

void main() {
  setUpAll(loadFonts);
  test('kDetectPx 2048, accurate-mode minFaceSize 0.02', () { expect(kDetectPx, 2048); expect(kDetectMinFace, 0.02); });

  test('capPx: the wanted short side, never above the original short side (no upscaling), long side within kDetectMaxLong; unknown sizes keep the wanted size', () {
    expect(kDetectMaxLong, 3072);
    expect(capPx(2048, 4000, 3000), 2048); expect(capPx(2048, 3000, 4000), 2048); // 4:3: 2731x2048
    expect(capPx(2048, 4000, 2250), 1728); expect(capPx(2048, 2250, 4000), 1728); // 16:9: 3072x1728
    expect(capPx(2048, 9000, 2500), 853); // panorama: 3070x853, not 7373x2048
    expect(capPx(2048, 3000, 3000), 2048); // square
    expect(capPx(2048, 1600, 1200), 1200); expect(capPx(2048, 0, 0), 2048); expect(capPx(2048, 10, 10), 64);
    for (final (w, h) in [(4000, 3000), (4000, 2250), (9000, 2500), (3000, 3000), (12000, 1000)]) { final sh = capPx(2048, w, h); expect(sh * (w > h ? w / h : h / w), lessThanOrEqualTo(3072.0001), reason: '$w x $h'); }
  });

  test('jpegSize reads the frame header without decoding; non-JPEG or truncated bytes give null', () {
    expect(jpegSize(jpg(273, 205)), (w: 273, h: 205));
    expect(jpegSize(jpg(205, 273)), (w: 205, h: 273));
    expect(jpegSize(Uint8List.fromList(img.encodePng(img.Image(width: 4, height: 4)))), isNull);
    expect(jpegSize(Uint8List.fromList([0xFF, 0xD8, 0xFF])), isNull);
    final b = jpg(64, 48); expect(jpegSize(Uint8List.sublistView(b, 0, 20)), isNull);
  });

  test('faceSummary: no face gives 0 / null / null / 0 / null; with faces the count, prominent smile and eyes, and the largest box normalised by the detection image', () {
    final z = faceSummary(const [], 2731, 2048);
    expect([z.faces, z.smile, z.eyes, z.faceArea, z.fb], [0, null, null, 0, null]);
    final fs = [for (int i = 0; i < 6; i++) rf(200.0 + i * 400, 900, 282.0 + i * 400, 1000, smile: 0.8, eyes: 0.9)] + [rf(2300, 400, 2400, 520, smile: 0.2, eyes: 0.4)];
    final s = faceSummary(fs, 2731, 2048);
    expect(s.faces, 7);
    expect(s.fb, [2300 / 2731, 400 / 2048, 2400 / 2731, 520 / 2048]); expect(s.faceArea, closeTo(100 * 120 / (2731 * 2048), 1e-12));
    expect(s.smile, closeTo((0.8 * 6 + 0.2) / 7, 1e-9)); expect(s.eyes, 0.4); // every face is at least 40% of the largest: all are prominent
  });

  test('coordinates: a box found on the detection image crops the same place on the 640px thumbnail (normalised boxes, same aspect)', () {
    // a 2731x2048 "detection image" and an 853x640 "thumbnail" of the same fictional scene: a red square at the same relative place
    img.Image scene(int w, int h) { final im = img.Image(width: w, height: h); img.fill(im, color: img.ColorRgb8(20, 20, 200)); img.fillRect(im, x1: (w * 0.60).round(), y1: (h * 0.40).round(), x2: (w * 0.63).round(), y2: (h * 0.44).round(), color: img.ColorRgb8(230, 10, 10)); return im; }
    final big = scene(2731, 2048), fb = faceSummary([rf(2731 * 0.60, 2048 * 0.40, 2731 * 0.63, 2048 * 0.44)], big.width, big.height).fb!;
    final crop = img.decodeJpg(cropFaceBytes(Uint8List.fromList(img.encodeJpg(scene(853, 640), quality: 95)), fb)!)!;
    final c = crop.getPixel(crop.width ~/ 2, crop.height ~/ 2); expect(c.r, greaterThan(150)); expect(c.b, lessThan(100)); // the centre of the crop is the square
    final e = crop.getPixel(1, 1); expect(e.b, greaterThan(150)); // padding around it is background
  });

  test('cropPx: big enough for a face about 80 px wide, between 640 and 1536', () {
    expect(cropPx([0.1, 0.1, 0.4, 0.4]), 640); expect(cropPx([0.5, 0.5, 0.53, 0.55]), 1536); expect(cropPx([0.5, 0.5, 0.5625, 0.6]), 1280); expect(cropPx(const []), 640);
  });

  test('faceRecsOf: boxes normalised by the detection image, q in its pixels', () {
    final v = demoVector(0, 1), recs = faceRecsOf([rf(1000, 800, 1060, 870)], [0], [v], 2731, 2048, 50)!;
    expect(recs.single.b, [1000 / 2731, 800 / 2048, 1060 / 2731, 870 / 2048]); expect(recs.single.q, 60 * 50);
  });

  test('errText: a PlatformException as code: message without the class name; other errors with their type once; one line, at most 220 characters', () {
    expect(errText(PlatformException(code: 'FaceDetectorError', message: 'com.google.mlkit.common.MlKitException: demo\n failure')), 'FaceDetectorError: com.google.mlkit.common.MlKitException: demo failure');
    final t = errText(StateError('demo\n  failure ${'x' * 400}'));
    expect(t.startsWith('StateError: Bad state: demo failure xxx'), isTrue); expect(t.length, kErrChars); expect(kErrChars, 220); expect(t.contains('\n'), isFalse);
    expect(errText(TimeoutException('demo', const Duration(seconds: 30))).startsWith('TimeoutException after'), isTrue); // the type is not repeated
  });

  test('timeout breaker: two timeouts in a row skip detection for the rest of the scan; a result or another error ends the row', () {
    var k = 0;
    k = detTimeoutStreak(k, timedOut: true); expect(detSkip(k), isFalse);
    k = detTimeoutStreak(k, timedOut: false); expect(k, 0); // a successful detection (or another error) resets the row
    k = detTimeoutStreak(k, timedOut: true); k = detTimeoutStreak(k, timedOut: true); expect(detSkip(k), isTrue); expect(kDetTimeoutTrip, 2);
    expect(skipText('TimeoutException after 0:00:30.000000: demo'), 'skipped after timeouts: TimeoutException after 0:00:30.000000: demo');
    expect(skipText('y' * 400).length, kErrChars);
  });

  test('timeout breaker per slot: a hang on slot 1 trips the skip although slot 0 keeps succeeding', () {
    Analyzer.newScan(); expect(Analyzer.skipping, isFalse);
    Analyzer.noteDetection(1, timedOut: true); expect(Analyzer.skipping, isFalse);
    Analyzer.noteDetection(0, timedOut: false); expect(Analyzer.skipping, isFalse, reason: 'slot 0 succeeds in between');
    Analyzer.noteDetection(1, timedOut: true); expect(Analyzer.skipping, isTrue, reason: 'slot 1 timed out twice in a row: the rest of the scan skips detection');
    Analyzer.noteDetection(0, timedOut: false); expect(Analyzer.skipping, isTrue, reason: 'a later success on another slot does not lift it');
    Analyzer.resetTimeouts(); expect(Analyzer.skipping, isFalse, reason: 'cleared for every slot');
    Analyzer.noteDetection(0, timedOut: true); Analyzer.noteDetection(1, timedOut: true); expect(Analyzer.skipping, isFalse, reason: 'one timeout on each slot is no row');
    Analyzer.noteDetection(0, timedOut: true); expect(Analyzer.skipping, isTrue);
    Analyzer.newScan(); expect(Analyzer.skipping, isFalse);
  });

  group('failed versus zero through the cache', () {
    late Directory dir; late String path;
    setUp(() { dir = Directory.systemTemp.createTempSync(); path = '${dir.path}/scan_cache.json'; });
    tearDown(() { dir.deleteSync(recursive: true); });

    test('a photo whose detection failed comes back not measured with its error; one where it ran and found nobody comes back as 0 measured faces', () async {
      final c = ScanCache(path);
      final failed = demoShot(1, 2024)..faces = 0..smile = null..eyes = null..fb = null..dw = 2731..dh = 2048..detErr = 'PlatformException: PlatformException(FaceDetectorError, demo error text, null, null)'..detFails = 2;
      final none = demoShot(2, 2024)..faces = 0..smile = null..eyes = null..fb = null..dw = 2048..dh = 2731..detErr = null..detFails = 0;
      c.putShot('f', failed.toRec()); c.putShot('n', none.toRec()); await c.save();
      final d = ScanCache(path); await d.load();
      final f2 = demoShot(3, 2023)..apply(d.shot('f', failed.a.modifiedDateSecond ?? 0)!), n2 = demoShot(4, 2023)..apply(d.shot('n', none.a.modifiedDateSecond ?? 0)!);
      expect(f2.facesMeasured, isFalse); expect(f2.detErr, failed.detErr); expect(f2.detFails, 2); expect([f2.dw, f2.dh], [2731, 2048]);
      expect(n2.facesMeasured, isTrue); expect(n2.faces, 0); expect(n2.detFails, 0); expect([n2.dw, n2.dh], [2048, 2731]);
      final j = jsonDecode(File(path).readAsStringSync()) as Map; expect((j['shots'] as Map)['n'].containsKey('de'), isFalse); expect(j['an'], 4);
    });

    test('a 0.11.1 cache (analysis version 3) loads without throwing: records go, so every photo is analysed again; rankings, picks and the time stay', () async {
      File(path).writeAsStringSync(jsonEncode({'v': 1, 'an': 3, 't': 7, 'shots': {'a': {'m': 5, 'sh': 1, 'ex': 1, 'f': 0, 'h': 1, 'sm': null, 'ey': null, 'fa': 0, 'fb': null}}, 'fails': {'b': [5, 1]},
        'ranks': {'a': {'p': 'k', 's': 88, 'f': 1, 'sm': 70, 'ey': 90, 'sc': 'park', 'c': 'כיתוב הדגמה', 'r': ''}}, 'last': {'years': [2024], 'picks': {'2024': [{'id': 'a', 'obj': null}]}}}));
      final c = ScanCache(path); await c.load();
      expect(c.shotCount, 0); expect(c.fails('b', 5), 0); expect(c.rank('a', 'k')!.score, 88); expect(c.last!.years, [2024]); expect(c.since, 7);
    });
  });

  test('sceneHe: Hebrew for the contract words, nothing for unknown English, Hebrew passes through', () {
    expect([for (final w in ['beach', 'park', 'home', 'party', 'portrait', 'food', 'street']) sceneHe(w)], ['חוף', 'פארק', 'בית', 'מסיבה', 'דיוקן', 'אוכל', 'רחוב']);
    expect(sceneHe(' Park '), 'פארק'); expect(sceneHe('zoo-ish'), ''); expect(sceneHe(''), ''); expect(sceneHe('חוץ'), 'חוץ');
    for (final v in kSceneHe.values) { expect(RegExp(r'[A-Za-z]').hasMatch(v), isFalse, reason: v); }
  });

  test('quickOk: the quick pass settles a photo only when it found a face and every face it found is at least kQuickMinPx wide', () {
    RawFace f(double w) => (l: 10, t: 10, r: 10 + w, b: 10 + w, yaw: null, eyeL: null, eyeR: null, nose: null, mouthL: null, mouthR: null, smile: null, eyes: null);
    expect(kQuickMinPx, 100);
    expect(quickOk([]), false); // nobody found: the large image decides
    expect(quickOk([f(100)]), true); expect(quickOk([f(240), f(130)]), true);
    expect(quickOk([f(99.9)]), false); expect(quickOk([f(240), f(60)]), false); // a smaller face next to a close one: the large image
  });

  test('scanTimeLine: nothing when no photo was analysed; total, mean per photo, the parts and the quick-pass count in Hebrew', () {
    expect(scanTimeLine((n: 0, quickN: 0, base: 0, quick: 0, bigImg: 0, bigDet: 0, people: 0)), '');
    final l = scanTimeLine((n: 100, quickN: 40, base: 20000, quick: 5000, bigImg: 30000, bigDet: 60000, people: 10000));
    expect(l, 'ניתוח 100 תמונות ארך 2:05 דקות, 1.3 שניות לתמונה\nזמן עבודה לתמונה: הכנה 0.2, זיהוי מהיר 0.1, תמונה גדולה 0.3, זיהוי מדויק 0.6, אנשים 0.1. 40 תמונות זוהו בשלב המהיר');
    expect(RegExp('[A-Za-z]').hasMatch(l), false);
  });
  test('scanTimeLine takes the total from the wall clock and leaves the quick pass out when it did not run', () {
    const t = (n: 200, quickN: 0, base: 20000, quick: 0, bigImg: 34000, bigDet: 298000, people: 54000);
    expect(scanTimeLine(t, wallMs: 203000), 'ניתוח 200 תמונות ארך 3:23 דקות, 1.0 שניות לתמונה\nזמן עבודה לתמונה: הכנה 0.1, תמונה גדולה 0.2, זיהוי מדויק 1.5, אנשים 0.3');
  });
  test('scanTimeLine keeps the quick pass when it ran, and falls back to the summed parts without a wall time', () {
    const t = (n: 100, quickN: 25, base: 10000, quick: 10000, bigImg: 20000, bigDet: 60000, people: 20000);
    expect(scanTimeLine(t), 'ניתוח 100 תמונות ארך 2:00 דקות, 1.2 שניות לתמונה\nזמן עבודה לתמונה: הכנה 0.1, זיהוי מהיר 0.1, תמונה גדולה 0.2, זיהוי מדויק 0.6, אנשים 0.2. 25 תמונות זוהו בשלב המהיר');
    expect(scanTimeLine((n: 0, quickN: 0, base: 0, quick: 0, bigImg: 0, bigDet: 0, people: 0), wallMs: 5000), '');
  });

  test('detFailLine: nothing for 0, Hebrew for one and for many', () {
    expect(detFailLine(0), ''); expect(detFailLine(1), 'זיהוי הפנים נכשל בתמונה אחת'); expect(detFailLine(7), 'זיהוי הפנים נכשל ב-7 תמונות');
  });

  group('reason screen footnote', () {
    Future<Shot> open(WidgetTester t, void Function(Shot s, Pick p) set) async {
      phoneView(t); final st = demo(Stage.results); final p = st.results[2024]!.first; set(p.s, p);
      await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle(); await t.tap(badge()); await t.pumpAndSettle();
      return p.s;
    }

    testWidgets('detection ran: device and agent counts and the detection image size, no failure lines', (t) async {
      await open(t, (s, _) { s..faces = 0..dw = 2731..dh = 2048..detErr = null; });
      expect(find.textContaining('פנים שזוהו: 0 (מכשיר), 2 (סוכן)'), findsOneWidget);
      expect(find.text('זיהוי הפנים במכשיר רץ על תמונה ברוחב 2731 ובגובה 2048 פיקסלים'), findsOneWidget);
      expect(find.text('זיהוי הפנים במכשיר נכשל'), findsNothing); expect(find.text('פרטים טכניים:'), findsNothing);
    });

    testWidgets('detection failed: not measured, the Hebrew failure line and the labelled technical text', (t) async {
      const e = 'PlatformException: PlatformException(FaceDetectorError, demo error text for the test, null, null)';
      await open(t, (s, _) { s..faces = 0..smile = null..eyes = null..dw = 2731..dh = 2048..detErr = e; });
      expect(find.textContaining('פנים שזוהו: לא נמדד (מכשיר), 2 (סוכן)'), findsOneWidget);
      expect(find.text('זיהוי הפנים במכשיר נכשל'), findsOneWidget); expect(find.text('פרטים טכניים:'), findsOneWidget);
      expect(find.byKey(const ValueKey('why-det-err')), findsOneWidget); expect(find.text(e), findsOneWidget);
      expect(find.text('זיהוי הפנים במכשיר רץ על תמונה ברוחב 2731 ובגובה 2048 פיקסלים'), findsOneWidget);
    });

    testWidgets('a photo without a detection record (no size, no error) shows not measured, never 0', (t) async {
      await open(t, (s, _) { s..faces = 0..dw = 0..dh = 0..detErr = null; });
      expect(find.textContaining('פנים שזוהו: לא נמדד (מכשיר)'), findsOneWidget); expect(find.byKey(const ValueKey('why-det-size')), findsNothing); expect(find.text('זיהוי הפנים במכשיר נכשל'), findsNothing);
    });

    testWidgets('a 220-character technical text does not overflow at 320x568 with text scale 1.3', (t) async {
      const sz = Size(320, 568); phoneView(t, size: sz); final st = demo(Stage.results); final p = st.results[2024]!.first;
      p.s..dw = 2731..dh = 2048..detErr = errText(PlatformException(code: 'FaceDetectorError', message: 'demo ${'z' * 300}'));
      expect(p.s.detErr!.length, kErrChars);
      await t.pumpWidget(host(st, size: sz, reduce: true, textScale: 1.3)); await t.pumpAndSettle(); expect(t.takeException(), isNull);
      await t.drag(find.byKey(const ValueKey('hero-2024')), const Offset(0, -250)); await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(ScoreBadge), matching: find.byType(Text)).hitTestable().first); await t.pumpAndSettle(); expect(find.text('למה נבחרה?'), findsOneWidget);
      await t.drag(find.text('למה נבחרה?'), const Offset(0, -1500)); await t.pumpAndSettle();
      expect(t.takeException(), isNull); expect(find.byKey(const ValueKey('why-det-err')).hitTestable(), findsOneWidget);
    });

    testWidgets('detection failed before an image was read: no size line, still the failure', (t) async {
      await open(t, (s, _) { s..dw = 0..dh = 0..detErr = 'StateError: Bad state: no detection image from the gallery'; });
      expect(find.byKey(const ValueKey('why-det-size')), findsNothing); expect(find.text('זיהוי הפנים במכשיר נכשל'), findsOneWidget);
    });

    testWidgets('the scene shows in Hebrew next to the year; an unknown English word shows nothing', (t) async {
      for (final (sc, line) in [('park', 'שנה 2024 · פארק'), ('zoo', 'שנה 2024')]) {
        final st = demo(Stage.results); phoneView(t); final p = st.results[2024]!.first;
        st.results[2024]![0] = Pick(p.s, RankRow(p.r.i, p.r.score, 0, p.r.faces, p.r.smile, p.r.eyes, sc, p.r.caption, p.r.reason), p.thumb, p.score);
        await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle(); await t.tap(badge()); await t.pumpAndSettle();
        expect(find.text(line), findsOneWidget); expect(find.textContaining(sc), findsNothing);
        await t.binding.handlePopRoute(); await t.pumpAndSettle();
      }
    });
  });
}
