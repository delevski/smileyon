// DEMO DATA for widget tests and screenshots. Every name, caption and image here is fictional; images are solid colour PNGs generated in code.
// Nothing here touches a plugin or the network. This file lives under test/ and never ships in the APK.
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photo_manager/photo_manager.dart';
import 'package:smileyon_app/analyzer.dart';
import 'package:smileyon_app/api.dart';
import 'package:smileyon_app/face_model.dart';
import 'package:smileyon_app/main.dart';
import 'package:smileyon_app/people.dart';
import 'package:smileyon_app/ui.dart';

/// AppState whose every side-effecting method only records its name in [calls].
class DemoState extends AppState {
  DemoState() { ready = true; } // demo screens are already decided
  final List<String> calls = [];
  @override Future<void> init() async => calls.add('init');
  @override Future<void> login() async => calls.add('login');
  @override Future<void> skipLogin() async => calls.add('skipLogin');
  @override Future<void> start() async => calls.add('start');
  @override Future<void> loginForUpload() async => calls.add('loginForUpload');
  @override Future<void> logout() async => calls.add('logout');
  @override Future<void> loadYears() async => calls.add('loadYears');
  @override Future<void> scan() async => calls.add('scan');
  @override Future<bool> scanAll() async { calls.add('scanAll'); return true; }
  @override Future<void> startScan(String m) async => calls.add('startScan:$m');
  @override Future<void> rank() async => calls.add('rank');
  @override Future<void> uploadPicks() async => calls.add('uploadPicks');
  @override Future<void> loadAlbum() async => calls.add('loadAlbum');
  @override Future<void> exportPdf(List<String> objs) async => calls.add('exportPdf');
  @override Future<void> setPicks(int n) async { calls.add('setPicks'); picksPerYear = n; notifyListeners(); }
  @override Future<bool> restore() async { calls.add('restore'); return false; }
  @override Future<void> resetCache() async => calls.add('resetCache');
  @override Future<void> scanMore() async => calls.add('scanMore');
  @override void pauseScan() => calls.add('pauseScan');
  @override void resumeScan() => calls.add('resumeScan');
  @override Future<void> continueJob() async => calls.add('continueJob');
  @override Future<void> cancelScan() async => calls.add('cancelScan');
  /// Demo: a scan loop is alive (pause and cancel are offered while it is).
  bool demoLive = true;
  @override bool get scanLive => demoLive;
  @override void openPeople() { calls.add('openPeople'); super.openPeople(); }
  @override Future<void> setUsePeople(bool v) async { calls.add('setUsePeople'); people.on = v; notifyListeners(); }
  @override Future<void> confirmPeople(Set<int> ids) async { calls.add('confirmPeople'); people..choose(ids)..on = ids.isNotEmpty; notifyListeners(); }
  @override Future<void> mergePeople(Set<int> ids) async { calls.add('mergePeople'); people.merge(ids); notifyListeners(); }
  @override Future<void> hidePeople(Set<int> ids) async { calls.add('hidePeople'); people.hide(ids); notifyListeners(); }
  @override Future<void> unhidePeople() async { calls.add('unhidePeople'); people.unhideAll(); notifyListeners(); }
  @override Future<void> setSens(int s) async { calls.add('setSens'); people.sens = s; people.recluster(); notifyListeners(); }
  /// Sizes of the personCovers batches, in order.
  final List<int> coverBatches = [];
  @override Future<Map<String, Uint8List>> personCovers(List<Person> ps) async { calls.add('personCovers'); coverBatches.add(ps.length); return {for (final p in ps) p.cover: demoPng(p.id + 3, w: 40, h: 40)}; }
  /// Demo: the people load is still running (the real state has a load future for this).
  bool demoLoading = false;
  @override bool get peopleDone => !demoLoading;
  /// Demo values for the scan coverage row of the results (null: the real count from the gallery).
  int? demoScanned, demoTotal;
  @override int get scannedCount => demoScanned ?? super.scannedCount;
  @override int get scanTotal => demoTotal ?? super.scanTotal;
}

/// Photo counts of the five fictional demo people (see [demoPeople]).
const kDemoCounts = [87, 54, 31, 12, 4];

/// Five fictional demo people in 87, 54, 31, 12 and 4 photos, from synthetic vectors (see demoVector); the one in 4 photos is hidden, nobody is chosen.
/// Demo person k is in the photos demo-(100+j) for j below its count, so the demo results picks (demo-109..114) have people in them. Never saved: the store has no path.
FaceStore demoPeople() {
  final f = FaceStore(''), pp = f.people;
  for (int j = 0; j < kDemoCounts.first; j++) {
    final ks = [for (int k = 0; k < kDemoCounts.length; k++) if (j < kDemoCounts[k]) k];
    pp.add('demo-${100 + j}', [for (int i = 0; i < ks.length; i++) FaceRec(b: [0.04 + i * 0.19, 0.2, 0.2 + i * 0.19, 0.5], e: quantize(demoVector(ks[i], j)), smile: 0.8, eyes: 0.9, q: 100.0 - i)]);
  }
  pp.finish(); pp.hide({for (final p in pp.shown()) if (p.photos == kDemoCounts.last) p.id});
  return f;
}

/// Fictional demo people: the synthetic faces of [shots] grouped (see demoVector). Never saved: the store has no path.
FaceStore demoFaces(List<Shot> shots) { final f = FaceStore(''); for (final s in shots) { f.people.add(s.a.id, s.faceRecs!); } f.people.finish(); return f; }

const _palette = [Color(0xFFE9A23B), Color(0xFF3E7CB1), Color(0xFF7FB069), Color(0xFFD9724B), Color(0xFF8E6C8A), Color(0xFF4F9D9A), Color(0xFFC9B37E), Color(0xFF6B7FD7), Color(0xFFB5555B), Color(0xFF5C8A5A)];

/// Solid colour PNG (demo image).
Uint8List demoPng(int n, {int w = 60, int h = 80}) {
  final c = _palette[n % _palette.length]; final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8((c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round()));
  return Uint8List.fromList(img.encodePng(im));
}

/// Fictional demo person (0..4) of the first face in shot [n]: uneven, so the demo people have different photo counts. Further faces in the shot are the next people.
const _who = [0, 1, 0, 2, 0, 1, 3, 0, 1, 2, 4, 0];

/// Synthetic demo embedding (not from any face): demo person [p] owns one of five disjoint blocks of dimensions, plus a small deterministic wobble from [n].
Float32List demoVector(int p, int n) {
  final v = Float32List(kFaceDim); double ss = 0;
  for (int j = 0; j < kFaceDim; j++) { v[j] = (j ~/ 25 == p % 5 ? 1.0 : 0.0) + 0.05 * math.sin(n * 7 + j * 3); ss += v[j] * v[j]; }
  final norm = math.sqrt(ss); for (int j = 0; j < kFaceDim; j++) { v[j] /= norm; }
  return v;
}

Shot demoShot(int n, int year) {
  final s = Shot(AssetEntity(id: 'demo-$n', typeInt: 1, width: 4000, height: 3000), DateTime(year, 1 + n % 12, 1 + n % 27));
  s..sharp = 70 + n % 25..expo = 65 + n % 30..faces = 1 + n % 3..smile = 0.6 + (n % 4) / 10..eyes = 0.8..tech = 70.0 + n % 20..hash = n * 7919..thumb = demoPng(n)..faceCrop = demoPng(n + 3, w: 40, h: 40);
  s.faceRecs = [for (int k = 0; k < s.faces; k++) FaceRec(b: [0.1 + k * 0.3, 0.2, 0.3 + k * 0.3, 0.5], e: quantize(demoVector(_who[n % _who.length] + k, n)), smile: s.smile, eyes: s.eyes, q: (128.0 - k * 20) * s.sharp)];
  return s;
}

// Fictional captions (demo).
const _caps = {2024: ['צחוק של בוקר', 'יום בים', 'רגע מתוק'], 2023: ['פיקניק בפארק', 'עוגת יום הולדת', 'שקיעה על החוף'], 2022: ['טיול ביער', 'ארוחת שישי', 'קפיצה לבריכה']};

/// Demo state at stage [s]: years 2024/2023/2022 (847/612/430 photos), 2024 and 2023 chosen, album of 9 (one image still missing), cart of 2.
DemoState demo(Stage s, {int tab = 0}) {
  final st = DemoState()..stage = s..tab = tab..prog = 0.42..msg = (s == Stage.scanning || s == Stage.ranking) ? 'מנתח 2024' : '';
  if (s != Stage.login) st.token = 'demo-token';
  st.yearCounts = {2024: 847, 2023: 612, 2022: 430};
  st.chosenYears..clear()..addAll([2024, 2023]);
  int n = 0;
  st.all = [for (final y in [2024, 2023, 2022]) for (int i = 0; i < 4; i++) demoShot(n++, y)];
  if (s != Stage.login && s != Stage.years) { st.analyzed = st.all.where((x) => st.chosenYears.contains(x.year)).toList(); st.facesSeen = st.analyzed.where((x) => x.faces > 0).length; }
  st..faceStore = demoPeople()..peopleReady = true;
  if (s == Stage.results) {
    const scores = [96, 91, 89];
    for (final y in [2024, 2023]) {
      st.results[y] = [for (int i = 0; i < 3; i++) Pick(demoShot(100 + y % 10 * 3 + i, y), RankRow(i, scores[i], 0, 2, 80, 90, 'חוץ', _caps[y]![i], 'נימוק לדוגמה: חיוך פתוח, עיניים פקוחות ותאורה טובה (נתוני הדגמה).'), demoPng(y + i), scores[i].toDouble())];
    }
  }
  st.album = [for (int i = 0; i < 9; i++) 'demo/photo_$i.jpg'];
  for (int i = 0; i < 9; i++) { if (i != 4) st.imgs[st.album[i]] = demoPng(20 + i); }
  st.cart.addAll(st.album.take(2));
  return st;
}

/// Loads the real Heebo and Fredoka (flutter_test otherwise draws every glyph as a square), so text widths and overflows match the app. Call from setUpAll.
Future<void> loadFonts() async {
  for (final f in const ['Heebo', 'Fredoka']) { await (FontLoader(f)..addFont(rootBundle.load('assets/fonts/$f.ttf'))).load(); }
}

/// MaterialApp around [Home] with the real theme, RTL and MediaQuery overrides (phone [size], reduced motion, text scale).
Widget host(AppState st, {Size size = const Size(390, 844), bool reduce = false, double textScale = 1}) => Directionality(textDirection: TextDirection.rtl, child: OverflowBox(
    alignment: Alignment.topCenter, minWidth: size.width, maxWidth: size.width, minHeight: size.height, maxHeight: size.height,
    child: MaterialApp(debugShowCheckedModeBanner: false, locale: const Locale('he'), theme: buildTheme(),
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(size: size, disableAnimations: reduce, textScaler: TextScaler.linear(textScale)), child: Directionality(textDirection: TextDirection.rtl, child: w!)),
        home: Home(key: ObjectKey(st), state: st))));

/// Sizes the test view to the phone (default 800x600 would leave the bottom nav off-screen, so taps on it miss). Resets after the test.
void phoneView(WidgetTester t, {Size size = const Size(390, 844)}) { t.view.physicalSize = size; t.view.devicePixelRatio = 1; addTearDown(t.view.reset); }
