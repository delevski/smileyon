import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show min;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;
import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'analyzer.dart';
import 'api.dart';
import 'bench.dart';
import 'bench_ui.dart';
import 'book.dart';
import 'cache.dart';
import 'face_model.dart';
import 'pages.dart';
import 'layouts_data.dart';
import 'people.dart';
import 'prompt.dart';
import 'scan_ui.dart';
import 'score.dart';
import 'ui.dart';
import 'layout_fit.dart';

void main() => runApp(const SmileyApp());

enum Stage { login, years, scanning, faces, ranking, results }

class Pick { final Shot s; final RankRow r; final Uint8List thumb; double score; Pick(this.s, this.r, this.thumb, this.score); String? obj; int? at; } // at: seconds when obj was uploaded; score is updated in place by [AppState.rescorePicks]

int nowSec() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

/// A fresh gallery listing merged with the known one: a photo already known keeps its Shot object (picks and analysis point at it); the others are also returned as [added].
({List<Shot> all, List<Shot> added}) mergeGallery(List<Shot> fresh, List<Shot> old) {
  final known = {for (final s in old) s.a.id: s}, added = <Shot>[], all = <Shot>[];
  for (final s in fresh) { final k = known[s.a.id]; if (k != null) { all.add(k); } else { all.add(s); added.add(s); } }
  return (all: all, added: added);
}

/// Device smile and eyes of [s] for scoring: with a chosen set in [people] and chosen faces in the photo, over those faces only (smile mean, eyes minimum; null when none of them has it); otherwise the shot's own values.
({double? smile, double? eyes}) faceSE(Shot s, People? people) {
  final fs = people == null ? const <FaceRec>[] : people.chosenFacesIn(s.a.id);
  if (fs.isEmpty) return (smile: s.smile, eyes: s.eyes);
  final sm = [for (final f in fs) if (f.smile != null) f.smile!], ey = [for (final f in fs) if (f.eyes != null) f.eyes!];
  return (smile: sm.isEmpty ? null : sm.reduce((a, b) => a + b) / sm.length, eyes: ey.isEmpty ? null : ey.reduce(min));
}

/// Pick of [s] from its cached agent record [r]. An agent row with faces 0 carries the server's 0 placeholders for smile and eyes: they are dropped (null), so the device values (see [faceSE]) or the agent score take their weight.
Pick _pickOf(Shot s, RankRec r, int i, Uint8List thumb, People? people) {
  final af = r.faces > 0, sm = af ? r.smile : null, ey = af ? r.eyes : null, d = faceSE(s, people);
  return Pick(s, RankRow(i, r.score, 0, r.faces, sm, ey, r.scene, r.caption, r.reason), thumb, finalScore(agentScore: r.score, agentSmile: sm, agentEyes: ey, devSmile: d.smile, devEyes: d.eyes, hasFaces: s.faces > 0 || af));
}

/// Ranking candidates of one year: analysed, not duplicate, at most 23.
/// Without a chosen set in [people] (or without [people]): by tech, blinks last (as in 0.10).
/// With one: only photos with a chosen person's face, taken in turn from each chosen person (fewest photos first); each person's photos by tech
/// from their chosen faces ([faceSE]), blinks of those faces last.
List<Shot> rankCandidates(List<Shot> analyzedOfYear, {People? people}) {
  final c = analyzedOfYear.where((s) => !s.dup).toList(), ch = people?.chosenIds() ?? const <int>{};
  if (people == null || ch.isEmpty) return orderCandidates(c..sort((a, b) => b.tech.compareTo(a.tech)), (s) => isBlink(s.faces, s.eyes), 23);
  final se = {for (final s in c) s: faceSE(s, people)}, tech = {for (final s in c) s: techScore(sharp: s.sharp, expo: s.expo, faces: s.faces, smile: se[s]!.smile, eyes: se[s]!.eyes, big: s.big)};
  final inP = {for (final s in c) s: people.peopleIn(s.a.id)};
  final lists = [for (final id in ch) [for (final s in c) if (inP[s]!.contains(id)) s]..sort((a, b) => tech[b]!.compareTo(tech[a]!))]..sort((a, b) => a.length.compareTo(b.length));
  return roundRobin([for (final l in lists) orderCandidates(l, (s) => isBlink(s.faces, se[s]!.eyes), l.length)], 23);
}

/// Picks of one year from the cached agent rows of [cands] ([thumbs] parallel to them). No record: skipped. Agent blinks (the agent saw a face and gave eyes < 30) drop while [keep] others remain.
/// With a chosen set in [people] the device smile and eyes come from the chosen faces ([faceSE]).
List<Pick> buildPicks(List<Shot> cands, List<Uint8List> thumbs, ScanCache c, String promptKey, {People? people, required int keep}) {
  final out = <Pick>[];
  for (int i = 0; i < cands.length; i++) {
    final s = cands[i], r = c.rank(s.a.id, promptKey); if (r == null) continue;
    out.add(_pickOf(s, r, i, thumbs[i], people));
  }
  out.sort((a, b) => b.score.compareTo(a.score));
  return dropAgentBlinks(out, (p) => p.r.faces > 0 && p.r.eyes != null && p.r.eyes! < 30, keep).take(keep).toList();
}

/// "New since the last scan" for one year: the newest created time among its analysed photos, 0 when none is analysed (then nothing counts as new).
int yearSince(List<PhotoRef> year, Set<String> analyzed) { var m = 0; for (final p in year) { if (p.created > m && analyzed.contains(p.id)) m = p.created; } return m; }

/// Picks of [last] rebuilt from the cache, in their saved order. A saved obj comes back only while it is live at [now] (see [liveObj]). Picks whose Shot, rank or thumbnail is missing are skipped, and so are years left empty.
Future<Map<int, List<Pick>>> restorePicks(LastRun last, Map<String, Shot> byId, ScanCache c, String promptKey, Future<Uint8List> Function(Shot) thumb, {required int now, People? people}) async {
  final out = <int, List<Pick>>{};
  for (final y in last.years) {
    final l = <Pick>[]; final lp = last.picks[y] ?? const <LastPick>[];
    for (int i = 0; i < lp.length; i++) {
      final s = byId[lp[i].id], r = c.rank(lp[i].id, promptKey); if (s == null || r == null) continue;
      Uint8List t; try { t = await thumb(s); } catch (_) { continue; }
      final o = liveObj(lp[i].obj, lp[i].at, now);
      l.add(_pickOf(s, r, i, t, people)..obj = o..at = o == null ? null : lp[i].at);
    }
    if (l.isNotEmpty) out[y] = l;
  }
  return out;
}

/// One run at a time: [run] refuses (returns false at once) while an earlier run is still going. Guards scans and rankings, so two taps never send the same photos to the agent twice.
class OneRun {
  bool _on = false;
  bool get on => _on;
  Future<bool> run(Future<void> Function() f) async {
    if (_on) return false;
    _on = true;
    try { await f(); } finally { _on = false; }
    return true;
  }
}

/// Analysed for scan planning: a valid scan record ([done]) and, while faces are measured ([faces]), a face entry ([hasFaces]) or an attempt this session ([tried]).
/// A photo analysed without the model, or whose faces were dropped, is analysed again; one whose faces could not be measured this session is not retried until the next session.
/// [failed]: the analysis of the photo failed this session, or failed in [kFailTries] scans ([ScanCache.gaveUp]), or its face detection failed in [kFailTries] scans
/// ([detGaveUp]): it counts as scanned, so it is not planned again and does not keep the coverage row up.
/// [retry]: its record says face detection failed and may be tried again ([detRetry]): analysed again in a later session (not again in the one that tried it).
bool isScanned(String id, {required Set<String> done, required bool faces, required bool Function(String) hasFaces, required Set<String> tried, bool failed = false, bool retry = false}) =>
    failed || (done.contains(id) && (tried.contains(id) || (!retry && (!faces || hasFaces(id)))));

/// Hebrew labels of the agent's scene words (server.js asks for "one lowercase word like beach/park/home/party/portrait/food/street"; the others are
/// common answers). A word not listed shows nothing (English on screen is a bug); a value already in Hebrew letters is shown as it is.
const Map<String, String> kSceneHe = {'beach': 'חוף', 'park': 'פארק', 'home': 'בית', 'party': 'מסיבה', 'portrait': 'דיוקן', 'food': 'אוכל', 'street': 'רחוב',
  'nature': 'טבע', 'city': 'עיר', 'wedding': 'חתונה', 'birthday': 'יום הולדת', 'travel': 'טיול', 'trip': 'טיול', 'hike': 'טיול', 'pool': 'בריכה', 'sea': 'ים', 'snow': 'שלג',
  'mountain': 'הרים', 'mountains': 'הרים', 'forest': 'יער', 'garden': 'גינה', 'restaurant': 'מסעדה', 'school': 'בית ספר', 'family': 'משפחה', 'holiday': 'חג', 'sport': 'ספורט',
  'sports': 'ספורט', 'concert': 'הופעה', 'event': 'אירוע', 'landscape': 'נוף', 'indoor': 'בפנים', 'outdoor': 'בחוץ', 'playground': 'גן שעשועים', 'pet': 'חיית מחמד', 'dog': 'כלב', 'cat': 'חתול', 'kids': 'ילדים'};
String sceneHe(String scene) { final k = scene.trim().toLowerCase(); final he = kSceneHe[k]; if (he != null) return he; return RegExp(r'^[\u0590-\u05FF ]+$').hasMatch(k) ? k.trim() : ''; }

/// The scan's one line about photos whose face detection failed ('' when none).
String detFailLine(int n) => n <= 0 ? '' : n == 1 ? 'זיהוי הפנים נכשל בתמונה אחת' : 'זיהוי הפנים נכשל ב-$n תמונות';

/// The scan's lines about how long the analysis took ('' when no photo was analysed): the total (the wall clock [wallMs] when given and positive, else the summed
/// parts) and the mean per photo, then where the work per photo went; the quick pass appears only when it ran. Seconds with one decimal.
String scanTimeLine(ScanTiming t, {int? wallMs}) {
  if (t.n <= 0) return '';
  String s(int ms) => (ms / 1000 / t.n).toStringAsFixed(1);
  final all = (wallMs != null && wallMs > 0) ? wallMs : t.base + t.quick + t.bigImg + t.bigDet + t.people, sec = (all / 1000).round(), q = t.quick > 0 || t.quickN > 0;
  return 'ניתוח ${t.n} תמונות ארך ${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')} דקות, ${s(all)} שניות לתמונה\n'
      'זמן עבודה לתמונה: הכנה ${s(t.base)}, ${q ? 'זיהוי מהיר ${s(t.quick)}, ' : ''}תמונה גדולה ${s(t.bigImg)}, זיהוי מדויק ${s(t.bigDet)}, אנשים ${s(t.people)}${q ? '. ${t.quickN} תמונות זוהו בשלב המהיר' : ''}';
}

/// The footnote lines of the reason screen about faces: found by the device (not measured when detection failed) and by the agent, the size of the
/// detection image (when known), and when detection failed the Hebrew line and the technical error text ([err], the one non-Hebrew text on screen).
({String counts, String? size, String? err}) whyFaceLines(Shot s, RankRow r) => (
      counts: 'פנים שזוהו: ${s.facesMeasured ? '${s.faces}' : 'לא נמדד'} (מכשיר), ${r.faces} (סוכן). חיוך לפי הסוכן: ${r.smile ?? 'לא נמדד'}, עיניים: ${r.eyes ?? 'לא נמדד'}',
      size: s.dw > 0 && s.dh > 0 ? 'זיהוי הפנים במכשיר רץ על תמונה ברוחב ${s.dw} ובגובה ${s.dh} פיקסלים' : null,
      err: s.detErr);

/// True when some of [years] has no analysed photo in [analyzed]: ranking alone would give that year nothing, a scan is needed first.
bool needsScan(Iterable<int> years, List<Shot> analyzed) { final have = {for (final s in analyzed) s.year}; return years.any((y) => !have.contains(y)); }

/// The slow People steps, run in another isolate on a copy: 0 [People.finish], 1 [People.recluster], 2 [People.merge] of [ids]. Returns the updated copy.
/// Top-level, so the isolate closure captures only these arguments.
Future<People> peopleOff(People p, int op, [Set<int> ids = const {}]) => Isolate.run(() {
      if (op == 0) { p.finish(); } else if (op == 1) { p.recluster(); } else { p.merge(ids); }
      return p;
    });

class AppState extends ChangeNotifier {
  Stage stage = Stage.login; String? token; bool welcomed = false; String msg = ''; double prog = 0; // welcomed: the first screen was passed once (SharedPreferences 'welcomed')
  List<Shot> all = []; Map<int, int> yearCounts = {}; final Set<int> chosenYears = {};
  List<Shot> analyzed = [];
  FaceStore? faceStore; final People _noPeople = People(); // faceStore is null in widget tests and when the face model or the store did not load
  /// The people found so far (an empty People without a store).
  People get people => faceStore?.people ?? _noPeople;
  bool peopleReady = false; // the face model and faces.json loaded: the people toggle can be offered
  /// The "filter by people" toggle, kept in faces.json. Always off without the model.
  bool get usePeople => peopleReady && people.on;
  ScanCache? cache; final Set<String> _done = {}; // cache is null in widget tests; _done = ids with analysis data (from the cache or this session)
  int newCount = 0; // photos added to the chosen years since the last scan
  bool ready = false; // false until init has decided the first stage: the shell then shows only the wordmark, no buttons
  bool _full = false, _listing = false; // _full: gallery access is full (not limited), so photos missing from a listing are really gone; _listing: a gallery re-list runs
  AppLifecycleListener? _life;
  final Map<int, List<Pick>> results = {}; bool picksFiltered = false; String upMsg = ''; bool busy = false; int upOk = 0; int? fYear; int facesSeen = 0; int tab = 0; List<String> album = []; final Map<String, Uint8List> imgs = {}; final Set<String> cart = {}; bool payOn = false; num payPrice = 0; String? payId; int? payAt; String paySt = ''; bool payBusy = false; String payMsg = ''; bool albumBusy = false; String albumMsg = ''; // picksFiltered: the picks on screen were ranked from a chosen set of people (the people row says so only then)

  Future<void> init() async {
    try { await prepare(); } catch (_) {} // a failing step must not leave the shell on the wordmark: the stage is still decided below (first screen without token/welcomed, else the years)
    _life ??= AppLifecycleListener(onResume: onResume, onStateChange: onLifecycle); // every state goes to the scan's hold ([onLifecycle]); onResume keeps its own work
    // the first screen only on a first open without an account; a stored token counts as welcomed. The process may have died while the browser was open: a pending upload of restored picks goes on.
    final go = stage == Stage.login && welcomed; if (go) stage = Stage.years;
    ready = true; notifyListeners();
    if (go) { await loadYears(); await _resumeUpload(); }
    notifyListeners();
  }
  /// The steps of [init] before the stage is decided: stored settings, book, scan cache, deep links. Each is guarded, so one failing step does not skip the others.
  @visibleForTesting Future<void> prepare() async {
    try { final sp = await SharedPreferences.getInstance(); token = sp.getString('token'); welcomed = token != null || (sp.getBool('welcomed') ?? false); picksPerYear = sp.getInt('picksPerYear') ?? 10; } catch (_) {}
    try { await book.load(); } catch (_) {}
    // a job in the file is a scan that did not finish (paused, or the process was killed while it ran): it is offered on the years screen ([jobLeftover]), nothing starts by itself
    try { final d = await docsDir(); cache = ScanCache('$d/scan_cache.json'); await cache!.load(); jobFile = ScanJobFile('$d/scan_job.json'); job = await jobFile!.load(); if (job?.st == 'run') job!.st = 'pause'; } catch (_) { cache = null; }
    if (Bench.enabled) { try { useBench(Bench(priv: Directory(await docsDir()), pub: await _extDir())); } catch (_) {} } // dev builds only: the scan benchmark (nothing of it runs until its screen is opened)
    try { final sp = await SharedPreferences.getInstance(); payId = sp.getString('payId'); payAt = sp.getInt('payAt'); paySt = sp.getString('paySt') ?? ''; } catch (_) {} // before the first link: a cold start through the return link needs the saved order
    try { if (_payExpired()) await _payDrop(); } catch (_) {}
    try { final first = await initialLink(); if (first != null) { if (_isPayLink(first)) { tab = 3; notifyListeners(); unawaited(checkPay(cancelled: first.queryParameters['c'] == '1')); } else { await _onLink(first); } } } catch (_) {} // a pay link must not hold start-up: the check runs on its own
    try { AppLinks().uriLinkStream.listen(_onLink); } catch (_) {}
    loadPay(); if (payId != null && token != null && (paySt == 'pending' || paySt == '')) checkPay(); // not awaited: the first screen never waits for the payment server
    _peopleLoad ??= loadPeople(); // not awaited: the first screen never waits for the model; a scan waits for it (see [_peopleUp])
  }
  /// The scan-speed benchmark of a dev build ([Bench.enabled]); always null in a release build. Opened by a long press on the version label.
  Bench? bench; bool _benchOn = false;
  /// Uses [b] as the benchmark and keeps the screen on while one of its runs is in progress ([keepAwake]).
  void useBench(Bench b) { if (!Bench.enabled) return; bench = b..addListener(_benchAwake); }
  void _benchAwake() { if (!Bench.enabled) return; final r = bench?.running ?? false; if (r == _benchOn) return; _benchOn = r; keepAwake(r); }
  /// The benchmark screen may open: nothing busy, no gallery listing, no scan or ranking alive (a paused scan holds the guard too).
  bool get benchOk => !busy && !_listing && !_job.on && !scanLive;
  /// The app's external files directory (the benchmark's export and hold file), or null.
  static Future<Directory?> _extDir() async { try { return await getExternalStorageDirectory(); } catch (_) { return null; } }
  /// The link the app was started with, or null. A seam for tests.
  @visibleForTesting Future<Uri?> initialLink() => AppLinks().getInitialLink();
  /// The app documents directory (scan cache, job file). A seam for tests.
  @visibleForTesting Future<String> docsDir() async => (await getApplicationDocumentsDirectory()).path;
  /// Starts the people load ([_loadPeople]). A seam for tests (no model there).
  @visibleForTesting Future<void> loadPeople() => _loadPeople();
  Future<void>? _peopleLoad; bool _peopleLate = false, _peopleDone = false; // _peopleLate: the app stopped waiting for the load, which then changes nothing when it ends; _peopleDone: the load ended (either way)
  /// Loads the face model once, then faces.json. Never throws; any failure leaves [peopleReady] false (the app behaves as without people).
  /// The model goes to [Analyzer.model] together with the store, so embeddings are measured in every scan from then on (filter on or off), and never when they could not be kept.
  Future<void> _loadPeople() async {
    FaceModel? m;
    try {
      m = await FaceModel.load(); if (!m.ok || _peopleLate) return;
      final fs = FaceStore('${(await getApplicationDocumentsDirectory()).path}/faces.json'); await fs.load(kFaceModelId); if (_peopleLate) return;
      Analyzer.model = m; m = null; faceStore = fs; peopleReady = true; rescorePicks(); notifyListeners(); // restored picks of a filtered run get their people scores
    } catch (_) {} finally { m?.close(); _peopleDone = true; _prune(); notifyListeners(); } // the gallery may have been listed (and the cache pruned) before the faces were there; a confirmed mass drop waits for this pass
  }
  /// The people load has ended (either way), was given up on, or never started: only then may the years screen say that people recognition is unavailable.
  bool get peopleDone => _peopleDone || _peopleLate || _peopleLoad == null;
  /// Waits for the people load started by [prepare], at most 20 seconds (with a line in [msg] meanwhile); after that the session goes on without people.
  Future<void> _peopleUp() async {
    final f = _peopleLoad; if (f == null || _peopleDone || _peopleLate) return;
    final m0 = msg; msg = 'מכין זיהוי אנשים...'; prepPeople = true; notifyListeners();
    try { await f.timeout(const Duration(seconds: 20)); } catch (_) {} finally { prepPeople = false; }
    if (!_peopleDone) _peopleLate = true;
    msg = m0; notifyListeners();
  }
  /// Return from Google sign-in: stores the token and stays on the same stage and tab (the first screen goes on to the years). The gallery loads only if it is not loaded yet; a pending upload goes on.
  bool _isPayLink(Uri u) => u.scheme == 'smileyon' && u.host == 'auth' && u.path == '/pay';
  /// A saved order that is still pending (or unknown) is re-checked at start and on resume only for 24 hours after it was started; a saved one without a start time counts as expired.
  bool _payExpired() => payId != null && (paySt == 'pending' || paySt == '') && (payAt == null || nowMs() - payAt! > 86400000);
  Future<void> _payDrop() async { payId = null; payAt = null; paySt = ''; final sp = await SharedPreferences.getInstance(); await sp.remove('payId'); await sp.remove('payAt'); await sp.remove('paySt'); notifyListeners(); }
  Future<void> _onLink(Uri u) async {
    if (u.scheme == 'smileyon' && u.host == 'auth' && u.path == '/pay') { tab = 3; notifyListeners(); await checkPay(cancelled: u.queryParameters['c'] == '1'); return; } // back from the payment page: only the saved order id counts, never the one in the link
    if (u.scheme != 'smileyon' || u.host != 'auth') return; final t = u.queryParameters['t']; if (t == null || t.isEmpty) return;
    token = t; welcomed = true; final sp = await SharedPreferences.getInstance(); await sp.setString('token', t); await sp.setBool('welcomed', true);
    if (stage == Stage.login) stage = Stage.years; ready = true; notifyListeners();
    if (all.isEmpty) await loadYears();
    // signed in from the album, book or cart: that tab now shows the account's photos. Not after an upload: it already filled the album, and a load running beside it would iterate the list the upload inserts into.
    final up = await _resumeUpload(); if (!up && tab >= 1 && album.isEmpty && !albumBusy) loadAlbum();
    notifyListeners();
  }
  @visibleForTesting Future<void> onLink(Uri u) => _onLink(u);
  /// With a token and the 'upPending' flag (the return from a sign-in asked for by an upload): clears the flag and uploads the picks on screen (if any).
  /// With the 'upRun' flag (an upload that was cut by the process dying, see [uploadPicks]): always clears it, and with a token and a pick on screen
  /// that has no object name yet, uploads; the picks already saved as uploaded are skipped. One upload for both flags. True when an upload ran.
  Future<bool> _resumeUpload() async {
    if (_uploading) return true; // an upload runs: its own 'upRun' stays (a sign-in link arriving meanwhile must not clear it)
    final sp = await SharedPreferences.getInstance(); final run = sp.getBool('upRun') ?? false, pend = sp.getBool('upPending') ?? false;
    if (run) await sp.remove('upRun');
    if (token == null || !(run || pend)) return false;
    if (pend) await sp.remove('upPending');
    final ps = results.values.expand((e) => e); if (pend ? ps.isEmpty : !ps.any((x) => x.obj == null)) return false;
    await uploadPicks(); return true;
  }
  @visibleForTesting Future<bool> resumeUpload() => _resumeUpload();
  /// A plain sign-in (first screen, album, book, cart): drops a pending upload left by a sign-in that never came back, so it cannot upload picks nobody asked for.
  Future<void> login() async { await (await SharedPreferences.getInstance()).remove('upPending'); await openSignin(); }
  /// Opens Google sign-in in the browser.
  Future<void> openSignin() async { await launchUrl(Uri.parse('$kBase/auth/app'), mode: LaunchMode.externalApplication); }
  /// Upload without an account: remembers the upload before the browser opens (Android may kill the app meanwhile), then signs in.
  Future<void> loginForUpload() async { await (await SharedPreferences.getInstance()).setBool('upPending', true); await openSignin(); }
  /// First screen primary action: never show it again, then on without Google. The stage changes first, so a second tap finds no first screen and does nothing.
  Future<void> start() async { if (stage != Stage.login) return; welcomed = true; stage = Stage.years; notifyListeners(); await (await SharedPreferences.getInstance()).setBool('welcomed', true); await loadYears(); notifyListeners(); }
  Future<void> skipLogin() async { stage = Stage.years; await loadYears(); notifyListeners(); }
  /// Drops the account and what came from the server; the stage, the picks and the on-device cache stay. Uploaded objects belong to the account, so every pick forgets its obj (also in the saved last run).
  Future<void> logout() async {
    token = null; payId = null; payAt = null; paySt = ''; payMsg = ''; // before the first wait: a running upload sees it at once and starts no further photo under this account (a payment check too)
    final sp = await SharedPreferences.getInstance(); await sp.remove('token'); await sp.remove('upRun'); await sp.remove('payId'); await sp.remove('payAt'); await sp.remove('paySt'); album = []; imgs.clear(); cart.clear(); upMsg = ''; upOk = 0; albumMsg = ''; book.caps.clear(); await book.save();
    for (final p in results.values.expand((e) => e)) { p.obj = null; p.at = null; }
    final c = cache; for (final l in c?.last?.picks.values.expand((e) => e) ?? const <LastPick>[]) { l.obj = null; l.at = null; }
    notifyListeners(); await c?.save();
  }

  Future<void> loadYears() async {
    msg = ''; final ps = await askGallery(); _full = ps.full; // limited access lists only the photos the user shared: nothing may be pruned then
    if (!ps.access) { msg = 'אין הרשאה לגלריה. אפשרו גישה לתמונות בהגדרות.'; notifyListeners(); return; }
    busy = true; notifyListeners(); all = await listGallery(); _applyCache(); yearCounts = {};
    for (final s in all) { yearCounts[s.year] = (yearCounts[s.year] ?? 0) + 1; }
    chosenYears..clear()..addAll((yearCounts.keys.toList()..sort((a, b) => b.compareTo(a))).take(6));
    if (results.isEmpty) { try { await restore(); } catch (_) {} } // the last picks come back first (stage results)
    busy = false; rescorePicks(); notifyListeners(); // a rescore held back by busy (the people loaded during the restore) runs now; no scan starts by itself: the customer asks for it on the years screen
  }
  /// The gallery permission, images only: the default (images and videos) needs READ_MEDIA_VIDEO, which the app does not declare; photo_manager then reports denied on Android 13 and limited on 14+ even with full access.
  /// [full] = full access (limited access lists only the photos the user shared). A seam for tests.
  @visibleForTesting Future<({bool access, bool full})> askGallery() async { final ps = await PhotoManager.requestPermissionExtend(requestOption: const PermissionRequestOption(androidPermission: AndroidPermission(type: RequestType.image, mediaLocation: false))); return (access: ps.hasAccess, full: ps.isAuth); }
  /// The gallery listing, newest first. A seam for tests.
  @visibleForTesting Future<List<Shot>> listGallery() => Analyzer.list();

  /// Re-reads the gallery, so photos taken while the app is open are seen. Known photos keep their Shot objects (picks stay valid); new ones get their cache record. The chosen years stay. A listing that comes back empty changes nothing.
  Future<void> _relist() async {
    if (_listing) return; _listing = true;
    try {
      final fresh = await listGallery(); if (fresh.isEmpty) return;
      _merge(fresh);
    } catch (_) {} finally { _listing = false; }
  }
  /// [fresh] (not empty) merged into [all] ([mergeGallery]): new photos get their cache record, the year counts are redone.
  void _merge(List<Shot> fresh) {
    final m = mergeGallery(fresh, all); all = m.all; final c = cache;
    _prune(); if (c != null) { for (final s in m.added) { final r = c.shot(s.a.id, s.a.modifiedDateSecond ?? 0); if (r != null) { s.apply(r); _done.add(s.a.id); } } }
    yearCounts = {}; for (final s in all) { yearCounts[s.year] = (yearCounts[s.year] ?? 0) + 1; }
  }
  /// [_relist] for a scan the user started: busy with a message meanwhile, so the scan buttons show as disabled; busy is reset whatever happens.
  Future<void> _relistShown() async {
    busy = true; msg = 'בודק תמונות חדשות בגלריה...'; notifyListeners();
    try { await _relist(); } finally { busy = false; msg = ''; rescorePicks(); notifyListeners(); }
  }
  /// Back in the foreground on the results: re-list the gallery and recount the new photos (no restore, no scan).
  Future<void> onResume() async { if (stage != Stage.results || busy || _listing) return; if (Bench.enabled && bench?.running == true) return; // no re-list or prune inside a benchmark measurement
    await _relist(); newCount = _countNew(); notifyListeners(); }

  /// Brings back the last picks (years, picks with their uploaded obj) from the cache. True when something came back; the stage is then results.
  Future<bool> restore() async {
    final c = cache, l = c?.last?.filter({for (final s in all) s.a.id}); if (c == null || l == null) return false;
    final byId = {for (final s in all) s.a.id: s};
    // scored as the run that made them: with the chosen people's faces when it was filtered and the filter is on. When the people have not loaded yet, they are scored without them and [rescorePicks] redoes it once the load ends.
    final wp = l.filtered && usePeople; // decided before the await: the people load may end meanwhile
    final r = await restorePicks(l, byId, c, shortKey(kPromptHe), (s) => _rankThumb(s.a), now: nowSec(), people: wp ? people : null); if (r.isEmpty) return false;
    _rescore = l.filtered && !wp;
    // every year of the last run that the gallery still has, also those that got no picks (agent out of quota), so "עדכנו" retries them
    chosenYears..clear()..addAll(l.years.where(yearCounts.containsKey))..addAll(r.keys); results..clear()..addAll(r); fYear = null; msg = ''; picksFiltered = l.filtered; // as stored with the run that made the picks (the people row also needs the filter on now)
    if (token != null) { for (final p in r.values.expand((e) => e)) { final o = p.obj; if (o != null) { cart.add(o); imgs[o] = p.thumb; } } }
    _recount(); _markDups(); newCount = _countNew(); stage = Stage.results; prog = 1;
    if (_rescore && peopleReady) rescorePicks(); // the load ended during the await above (held back while busy; loadYears runs it after)
    notifyListeners();
    return true;
  }

  bool _rescore = false; // restored picks of a filtered run were scored before the people loaded
  /// Restored picks of a filtered run, scored before the people loaded: their scores again from the cached agent rows and the chosen faces ([faceSE]), set in place on the same Pick
  /// objects (an upload holding them keeps writing obj to the picks on screen); order, uploads and thumbnails stay. Once: after the people load ends, or, when that finds busy or a run,
  /// after the holder of busy releases it (loadYears, re-list, upload, people steps); a scan or ranking clears it instead. Nothing when the filter is off or there are no picks. No ranking and no network.
  @visibleForTesting void rescorePicks() {
    if (!_rescore || busy || _job.on) return; _rescore = false; final c = cache; if (c == null || !usePeople || results.isEmpty) return;
    final pk = shortKey(kPromptHe);
    for (final p in results.values.expand((e) => e)) { final r = c.rank(p.s.a.id, pk); if (r != null) p.score = _pickOf(p.s, r, p.r.i, p.thumb, people).score; }
    notifyListeners();
  }

  /// Deletes the scan cache and the faces (after the user confirms) and starts over from the years screen; the next scan analyses from scratch.
  /// The people toggle and the sensitivity stay; chosen, hidden and merged people go with the faces.
  /// A people load still running is waited for first (bounded); without a store (no model, or the load was given up on), faces.json is cleared through a store of its own.
  /// Runs under the run guard, so no scan or ranking can start while the files are deleted; refused while one runs or while busy.
  /// Holds busy with a line for its whole run (it may wait for the people load), so the scan buttons and the toggle show as disabled; both are released on every exit.
  /// A scan that did not finish goes too (job and job file); a paused scan holds the guard, so the reset is refused then.
  Future<void> resetCache() async {
    if (busy) return;
    await _job.run(() async { busy = true; msg = 'מאפס את הסריקה...'; notifyListeners(); try { await _resetCache(); } finally { busy = false; msg = ''; notifyListeners(); } });
  }
  Future<void> _resetCache() async {
    job = null; await jobFile?.clear(); await cache?.clear(); _done.clear(); _tried.clear(); _failed.clear(); analyzed = []; facesSeen = 0; newCount = 0; _crops.clear();
    await _peopleUp();
    try {
      await (() async {
        final fs = faceStore ?? (_peopleLoad == null ? null : FaceStore('${(await getApplicationDocumentsDirectory()).path}/faces.json'));
        if (fs == null) return;
        if (faceStore == null) await fs.load(kFaceModelId); // only for its toggle and sensitivity
        final on = fs.people.on, sens = fs.people.sens; await fs.clear(); fs.people..on = on..sens = sens; await fs.save(kFaceModelId);
      })().timeout(const Duration(seconds: 20));
    } catch (_) {}
    stage = Stage.years; results.clear(); fYear = null; msg = ''; upMsg = ''; notifyListeners();
  }

  List<PhotoRef> _refs(int y) => [for (final s in all) if (s.year == y) (id: s.a.id, created: s.a.createDateSecond ?? 0)];
  /// Photos of the chosen years that are newer than the newest scanned photo of their year (see [yearSince]) and not scanned: the same set and rule the scan plans with ([_plan]).
  int _countNew() { final plan = _plan(); var n = 0; for (final y in chosenYears) { final ps = _refs(y); n += countNew(photos: ps, analyzed: plan, since: yearSince(ps, plan)); } return n; }

  /// Drops records of photos no longer in the gallery and fills every Shot that has a valid record.
  void _applyCache() {
    _done.clear(); _prune(); final c = cache; if (c == null) return;
    for (final s in all) { final r = c.shot(s.a.id, s.a.modifiedDateSecond ?? 0); if (r != null) { s.apply(r); _done.add(s.a.id); } }
  }
  /// Drops cached records and faces of photos no longer in the gallery. Only with full gallery access and a non-empty listing: an empty or limited listing does not mean the photos are gone.
  /// Safety net, one decision for both stores over the union of their photo ids ([pruneCheck]): a drop of more than half of them and more than 50 is blocked and its size kept in the
  /// scan cache; a later app start that sees a drop of the same size or larger again (full access, so the photos are really gone) prunes. After a prune that dropped something both files are saved.
  void _prune() {
    if (!_full || all.isEmpty) return; final ids = {for (final s in all) s.a.id}, c = cache, fs = peopleReady ? faceStore : null;
    final keys = {...?c?.shotIds, if (fs != null) ...fs.people.photoIds}, r = pruneCheck(keys, ids, blockedBefore: c?.pruneBlockedAtLoad ?? 0);
    if (!r.ok) { if (c != null && c.pruneBlocked != r.gone) { c.pruneBlocked = r.gone; unawaited(c.save()); } return; }
    if (!peopleDone && !pruneCheck(keys, ids).ok) return; // a drop allowed only by an earlier block waits until the people load has ended, so both stores are judged and pruned together
    final was = c?.pruneBlocked ?? 0; if (c != null) { c.pruneBlocked = 0; c.pruneBlockedAtLoad = 0; }
    c?.prune(ids); fs?.people.prune(ids);
    if (r.gone > 0 || was > 0) { if (c != null) unawaited(c.save()); if (fs != null) unawaited(fs.save(kFaceModelId)); }
  }
  /// After a successful analysis: no NaN/Infinity into the record, then mark it analysed and store it. Measured faces (an empty list too) go to the people.
  void _store(Shot s) {
    s.detFails = detFailCount(cache?.shot(s.a.id, s.a.modifiedDateSecond ?? 0), s.detErr); // the earlier record of this photo, before it is replaced
    if (!s.faceArea.isFinite) s.faceArea = 0; if (s.fb != null && s.fb!.any((v) => !v.isFinite)) s.fb = null;
    if (s.smile != null && !s.smile!.isFinite) s.smile = null; if (s.eyes != null && !s.eyes!.isFinite) s.eyes = null; s.score();
    _done.add(s.a.id); _tried.add(s.a.id); cache?.putShot(s.a.id, s.toRec());
    final fr = s.faceRecs; if (fr != null && peopleReady) people.add(s.a.id, fr);
  }
  final Set<String> _tried = {}; // analysed this session: a photo whose faces could not be measured is not planned again until the next session
  final Set<String> _failed = {}; // analysis failed this session (false or a throw): not planned again until the next session
  /// Scanned for planning, see [isScanned].
  /// The detection fields of a Shot count only with a record ([_done]): a Shot keeps them after its record went (full rescan, prune).
  bool _scanned(Shot s) { final d = _done.contains(s.a.id); return isScanned(s.a.id, done: _done, faces: peopleReady && (Analyzer.model?.ok ?? false), hasFaces: people.has, tried: _tried,
      failed: _failed.contains(s.a.id) || (cache?.gaveUp(s.a.id, s.a.modifiedDateSecond ?? 0) ?? false) || (d && detGaveUp(s.detErr, s.detFails)), retry: d && detRetry(s.detErr, s.detFails)); }
  /// Ids of every scanned photo: the set planning, [scannedCount] and the new-photos count all use.
  Set<String> _plan() => {for (final s in all) if (_scanned(s)) s.a.id};
  /// Scanned photos of the chosen years, as counted for planning.
  int get scannedCount => all.where((s) => chosenYears.contains(s.year) && _scanned(s)).length;
  /// All photos of the chosen years.
  int get scanTotal => all.where((s) => chosenYears.contains(s.year)).length;
  /// Duplicates among the analysed photos of each chosen year (a rank without them would treat every photo as unique).
  void _markDups() { for (final s in analyzed) { s.dup = false; } for (final y in chosenYears) { Analyzer.markDuplicates(analyzed.where((s) => s.year == y).toList()); } }
  /// analyzed = every Shot of the chosen years that has analysis data, old or new.
  void _recount() { analyzed = all.where((s) => chosenYears.contains(s.year) && _done.contains(s.a.id)).toList(); facesSeen = analyzed.where((s) => s.faces > 0).length; }

  final OneRun _job = OneRun(); // the scan or ranking running now, if any
  int picksPerYear = 10;
  /// The scan the customer asked for: set while it runs, while paused, and when it did not finish (see [jobLeftover]); saved in [jobFile] (null without a path, as in widget tests).
  ScanJobFile? jobFile; ScanJob? job;
  final BookCfg book = BookCfg(); bool pdfBusy = false; String pdfMsg = '';
  Future<void> exportPdf(List<String> objs) async {
    if (pdfBusy) return; pdfBusy = true; pdfMsg = 'מכין PDF, זה יכול לקחת דקה...'; notifyListeners();
    try { final ph = <Uint8List>[for (final o in objs) if (imgs[o] != null) imgs[o]!]; pdfMsg = await exportBookPdf(book, ph, [for (final o in objs) captionFor(o)]); }
    catch (e) { pdfMsg = 'הייצוא נכשל. נסו שוב עם פחות תמונות.'; }
    pdfBusy = false; notifyListeners();
  }
  /// The agent's caption of the pick uploaded as [o]; empty when no pick on screen has that object.
  String agentCaption(String o) { for (final l in results.values) { for (final p in l) { if (p.obj == o) return p.r.caption; } } return ''; }
  /// The caption printed for [o]: the customer's text when they wrote one (also an empty one), otherwise the agent's.
  String captionFor(String o) => book.caps[o] ?? agentCaption(o);
  /// Stores the customer's caption for [o]; null goes back to the agent's caption.
  Future<void> setCaption(String o, String? text) async { if (text == null) { book.caps.remove(o); } else { book.caps[o] = text.trim(); } notifyListeners(); await book.save(); }

  /// The photos of [years] a scan would analyse now: per year the new ones first, then a sample ([planScan]); up to 300 a year with the people filter ([f]), otherwise 120.
  List<String> _planYears(Iterable<int> years, bool f) {
    final plan = _plan(), out = <String>[];
    for (final y in years) { final refs = _refs(y); out.addAll(planScan(year: refs, analyzed: plan, since: yearSince(refs, plan), perYear: f ? 300 : 120)); }
    return out;
  }
  List<JobPhoto> get _gallery => [for (final s in all) (id: s.a.id, year: s.year, created: s.a.createDateSecond ?? 0)];
  /// What a scan of [mode] ('all' | 'years') would do now: photos to analyse, and photos of its scope (the whole gallery, or the chosen years) that are already scanned and are not analysed again. Changes nothing.
  ({int todo, int skipped}) scanPreview(String mode) {
    final plan = _plan(), yrs = mode == 'all' ? yearCounts.keys.toSet() : chosenYears.toSet();
    final todo = mode == 'all' ? jobTodo(ScanJob(m: 'all', y: const [], f: false, n: 0, t: 0), gallery: _gallery, scanned: plan).length : _planYears(chosenYears, usePeople).length;
    return (todo: todo, skipped: all.where((s) => yrs.contains(s.year) && plan.contains(s.a.id)).length);
  }
  /// Starts a confirmed scan of [mode]: 'years' = the chosen years (the planned photos are stored in the job), 'all' = every year (the job stores none: its to-do list is the gallery's unscanned photos, newest first).
  /// Refused while busy, listing, another run holds the guard (a paused scan holds it too), or a job exists (a leftover is continued or cancelled, never replaced).
  /// The guard is taken before anything changes: the re-list (photos taken since), the chosen years ('all': every year) and the job all happen inside it, so a refused start changes nothing.
  Future<void> startScan(String mode) async {
    if (_listing || busy || _job.on || job != null) return;
    if (Bench.enabled && bench?.running == true) return; // a benchmark run measures the analyser alone
    await _job.run(() async {
      await _relistShown();
      if (mode == 'all') { chosenYears..clear()..addAll(yearCounts.keys); }
      final f = usePeople, y = chosenYears.toList()..sort(), plan = _plan();
      final j = mode == 'all' ? ScanJob(m: 'all', y: y, f: f, n: 0, t: nowSec()) : ScanJob(m: 'years', y: y, f: f, ids: _planYears(y, f), n: 0, t: nowSec());
      j.n = jobTodo(j, gallery: _gallery, scanned: plan).length;
      job = j; await jobFile?.save(j);
      await _scanAll(own: true); // a throw inside keeps the job (paused) for the card; a cancel or a normal end deletes it
    });
  }
  /// Entry point of "start analysis" and "סרקו עוד": a scan of the chosen years, started without a question.
  Future<void> scan() => startScan('years');
  Future<void> scanMore() => startScan('years');

  /// A leftover job ([jobLeftover]): re-lists the gallery, then runs the loop on what is left of it, with the job's own years and people filter.
  /// Refused while busy, listing or a run holds the guard. When the gallery cannot be read (no access, or an empty listing) the job stays and [msg] says so.
  Future<void> continueJob() async {
    if (job == null || busy || _listing || _job.on) return;
    if (Bench.enabled && bench?.running == true) return; // also while a stopped run finishes its photo in flight
    await _job.run(() async {
      final j = job; if (j == null) return;
      var fresh = <Shot>[]; busy = true; _listing = true; msg = 'בודק תמונות חדשות בגלריה...'; notifyListeners();
      try { final ps = await askGallery(); _full = ps.full; if (ps.access) fresh = await listGallery(); } catch (_) {} finally { busy = false; _listing = false; msg = ''; }
      if (fresh.isEmpty) { msg = 'אין גישה לתמונות כרגע. הסריקה שלא הסתיימה נשמרה.'; notifyListeners(); return; }
      _merge(fresh);
      chosenYears..clear()..addAll(j.y.where(yearCounts.containsKey)); j.st = 'run'; await jobFile?.save(j);
      await _scanAll(own: true);
    });
  }

  /// People filter of this run: the one its job started with (also through its ranking step), otherwise the toggle now. A leftover job does not count: it is not running.
  bool get _filtering => _runF ?? usePeople;
  bool? _runF; // the filter flag of the scan running now, until its ranking step ended

  /// The customer paused the scan / the app is in the background ([onLifecycle]). Two flags: the loop waits while either is set; releasing one never clears the other.
  bool paused = false, held = false;
  /// The scan waits for the people model ([_peopleUp]): the scan screen shows [msg] ("מכין זיהוי אנשים...") instead of the count.
  bool prepPeople = false;
  /// [etaLine] of the running scan; '' when paused or held, and before 20 photos of this run.
  String eta = '';
  bool _loopOn = false, _cancel = false; // _loopOn: a scan is alive from its start to the end of its analysis loop (pause and cancel act only then); _cancel: the customer cancelled it
  Completer<void>? _gate; // what a paused or held loop waits on; completed by resume, a released hold or cancel ([_open]), never twice
  int _holdN = 0; // raised when a hold begins: a photo whose analysis spanned a hold is thrown away and analysed again
  ScanJob? _cur; // the job of the running scan (persisted, or the transient one of a scan without a job)
  /// Photos of the job finished (analysed or failed): of the running scan, else of the leftover job; 0 without a job.
  int get scanDone => (_cur ?? job)?.d ?? 0;
  /// Photos of the job still to analyse (the to-do length when it was last built, minus those finished since).
  int get scanLeft { final j = _cur ?? job; return j == null ? 0 : (j.n - j.d).clamp(0, j.n); }
  /// A scan loop is alive (from its start to the end of its analysis loop): the only time pause and cancel act, so the scan screen offers them only then.
  bool get scanLive => _loopOn;
  /// A scan that did not finish and is not running (paused before the app was closed, killed, or ended by a throw): the card on the years screen offers to continue or cancel it.
  bool get jobLeftover => job != null && !_job.on;
  /// Pauses the running scan after the photo in work. Nothing without a live loop, when already paused, or once cancelled.
  void pauseScan() { if (!_loopOn || paused || _cancel) return; paused = true; eta = ''; notifyListeners(); }
  /// Continues a paused scan (a hold, if any, still holds it). Nothing without a live loop or when not paused.
  void resumeScan() { if (!_loopOn || !paused) return; paused = false; _open(); notifyListeners(); }
  /// Cancels the running scan (after the photo in work; what was analysed is kept, no ranking) or deletes a leftover job. Nothing otherwise (also not while a scan groups or ranks).
  Future<void> cancelScan() async {
    if (_loopOn) { if (_cancel) return; _cancel = true; _open(); notifyListeners(); return; }
    if (job == null || _job.on) return;
    job = null; await jobFile?.clear(); notifyListeners();
  }
  /// The app's lifecycle: paused, hidden or detached hold the scan (the system may stop the process at any moment); resumed releases the hold.
  /// inactive changes nothing (a permission dialog or the notification shade must not hold the scan).
  void onLifecycle(AppLifecycleState s) {
    // dev builds: the benchmark is told whether the app is in front; a run measured partly in the background would be wrong, so it is discarded and the
    // queue runs it again from its first photo once the app is back (after a full cool-down)
    if (Bench.enabled) bench?.setForeground(s == AppLifecycleState.resumed || s == AppLifecycleState.inactive);
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden || s == AppLifecycleState.detached) { if (!held) { held = true; _holdN++; eta = ''; notifyListeners(); } }
    else if (s == AppLifecycleState.resumed && held) { held = false; _open(); notifyListeners(); }
    if (s == AppLifecycleState.resumed && payId != null && paySt == 'pending') { if (_payExpired()) { unawaited(_payDrop()); } else { checkPay(); } } // not awaited: back from the payment page without the return link
  }
  // ---- payment (Z-Credit hosted page in the phone's browser; the server prices the order from the cart's object names) ----
  @visibleForTesting Future<({bool on, num price})?> payInfoCall() => Api.payInfo();
  @visibleForTesting Future<({int code, String? id, String? url})> payStartCall(String t, List<String> photos) => Api.payStart(t, photos);
  @visibleForTesting Future<({int code, String? st})> payStatusCall(String t, String id) => Api.payStatus(t, id);
  @visibleForTesting Future<bool> openUrl(Uri u) => launchUrl(u, mode: LaunchMode.externalApplication);
  @visibleForTesting Duration payWait = const Duration(seconds: 3);
  bool _payChecking = false, _payCancel = false;
  String get payPriceText => payPrice == payPrice.truncate() ? '${payPrice.truncate()}' : payPrice.toStringAsFixed(2);
  String payNo(String id) => id.substring(0, 8).toUpperCase();
  bool _payLoading = false;
  Future<void> loadPay() async { if (_payLoading) return; _payLoading = true; try { final r = await payInfoCall(); payOn = r?.on ?? false; payPrice = r?.price ?? payPrice; notifyListeners(); } finally { _payLoading = false; } } // one call at a time: the cart tab asks again while payment is off
  Future<void> startPay() async {
    final t = token; if (payBusy || t == null || cart.isEmpty || !payOn) return;
    payBusy = true; payMsg = ''; notifyListeners();
    try {
      final r = await payStartCall(t, cart.toList()); if (token != t) return; // logout or another account during the call: nothing is saved, no browser
      if (r.code == 200 && r.id != null && r.url != null) {
        payId = r.id; payAt = nowMs(); paySt = 'pending'; final sp = await SharedPreferences.getInstance(); await sp.setString('payId', r.id!); await sp.setInt('payAt', payAt!); await sp.remove('paySt');
        bool ok = false; try { ok = await openUrl(Uri.parse(r.url!)); } catch (_) {}
        if (!ok) payMsg = 'לא הצלחנו לפתוח את דף התשלום, נסו שוב';
      } else if (r.code == 503) { payOn = false; }
      else if (r.code == 429) { payMsg = 'יותר מדי ניסיונות היום, נסו שוב מחר'; }
      else { payMsg = 'לא הצלחנו לפתוח את דף התשלום, נסו שוב'; }
    } finally { payBusy = false; notifyListeners(); }
  }
  /// Asks the server for the saved order's state, up to 4 times [payWait] apart, until it is paid, in review or gone (404, 401). Still pending or no answer: pending (or cancel after a cancel link). A logout or another order during a wait ends it without writing.
  Future<void> checkPay({bool cancelled = false}) async {
    final t = token, id = payId; if (id == null || t == null) return;
    if (_payChecking) { if (cancelled) _payCancel = true; return; } // a cancel link during a running check: that check ends as cancel when still pending
    _payChecking = true;
    try {
      for (int i = 0; i < 4; i++) {
        if (i > 0) { await Future.delayed(payWait); if (token != t || payId != id) return; }
        final r = await payStatusCall(t, id); if (token != t || payId != id) return;
        if (r.code == 200 && (r.st == 'paid' || r.st == 'review')) { paySt = r.st!; await (await SharedPreferences.getInstance()).setString('paySt', paySt); notifyListeners(); return; }
        if (r.code == 404 || r.code == 401) { await _payDrop(); return; }
      }
      paySt = cancelled || _payCancel ? 'cancel' : 'pending'; notifyListeners();
    } finally { _payChecking = false; _payCancel = false; }
  }
  void _open() { final g = _gate; _gate = null; if (g != null && !g.isCompleted) g.complete(); }
  /// One photo's analysis (gallery and ML Kit plugins) on detector [slot] (each analysis running at the same time has a slot of its own). A seam for tests.
  @visibleForTesting Future<bool> analyzeShot(Shot s, {int slot = 0}) => Analyzer.analyze(s, slot: slot);
  /// Photos the scan loop analyses at once ([DetCfg.product]); tests set 1 for the one-at-a-time order.
  @visibleForTesting int scanPar = DetCfg.product.par;
  /// Keeps the screen on while photos are analysed (wakelock_plus); errors are swallowed (no plugin in tests).
  @visibleForTesting Future<void> keepAwake(bool on) async { try { if (on) { await WakelockPlus.enable(); } else { await WakelockPlus.disable(); } } catch (_) {} }
  @visibleForTesting int nowMs() => DateTime.now().millisecondsSinceEpoch;
  /// Detection timeouts of an earlier run (or before a pause or hold) do not skip this one. A seam for tests.
  @visibleForTesting void newScan() => Analyzer.newScan();
  /// Ends the detection timeout streak only (timing kept): after a pause or hold, and when a result is thrown away because a hold happened during it. A seam for tests.
  @visibleForTesting void resetTimeouts() => Analyzer.resetTimeouts();
  /// The ranking step of a scan. A seam for tests.
  @visibleForTesting Future<void> rankStep() => _rank();
  /// Stores one analysed photo ([_store]). A seam for tests.
  @visibleForTesting void storeShot(Shot s) => _store(s);
  /// Photos whose analysis failed this session. For tests.
  @visibleForTesting Set<String> get failedIds => Set.unmodifiable(_failed);

  /// A scan without a stored job (tests, and the same path as the people screen's rescan); never touches a leftover job. False when refused (another scan or ranking runs), when the scan failed, or when it was cancelled.
  Future<bool> scanAll() async { var ok = false; final ran = await _job.run(() async { ok = await _scanAll(); }); return ran && ok; }
  /// Analyses the to-do list of the job, groups the faces, then ranks. [own]: the run of [job] (only [startScan] and [continueJob] pass it), whose progress and state go to [jobFile];
  /// otherwise a transient job of the chosen years (300 a year with the people filter), and a leftover [job] stays as it is.
  /// With the filter of the run on and nobody chosen yet: the people screen opens (ranking waits for [confirmPeople]), or, when no person is shown, ranking runs unfiltered with a note.
  /// Up to [scanPar] photos are analysed at once, each on a detector slot of its own; a photo counts as done (job.d) only when its own analysis has finished, and everything after an
  /// analysis returns runs in one synchronous block. Before a photo starts: cancelled, the loop ends; paused or held, the photos in work finish first, then cache, faces and job are saved
  /// and the screen may sleep until resume, a released hold or cancel. A photo whose analysis spanned a hold is thrown away and analysed again first (the system may have stopped the
  /// plugins meanwhile). Cache and job are saved every 20 s ([saveDue]). Time left ([eta]) and the time line use the wall time between finished photos (pause and hold waits not counted).
  /// Cancel: what was analysed is kept (also the photos in work, which are awaited) and saved as at a normal end, the job is deleted, no ranking; back to the picks if any, otherwise the years. False.
  /// A throw (a cache save, planning) ends on the picks if there are any, otherwise on the years, with an error line, never on the scan screen; the job is kept (paused) so it can be continued. False.
  Future<bool> _scanAll({bool own = false}) async {
    stage = Stage.scanning; fYear = null; prog = 0; _rescore = false; _detNote = ''; _loopOn = true; _cancel = false; eta = ''; notifyListeners();
    final c = cache, fs = faceStore, failed = <Shot>[]; var detFailed = 0, wall = 0; // wall: active wall time of the analysis loop (waits not counted)
    try {
      try {
        _recount(); await _peopleUp(); newScan(); // timeouts of an earlier scan do not skip this one
        final plan = _plan(), j = own ? job! : ScanJob(m: 'years', y: chosenYears.toList(), f: usePeople, ids: _planYears(chosenYears, usePeople), n: 0, t: nowSec());
        _cur = j; _runF = j.f;
        final byId = {for (final s in all) s.a.id: s}, todo = [for (final id in jobTodo(j, gallery: _gallery, scanned: plan)) if (byId[id] != null) byId[id]!];
        j.n = j.d + todo.length; msg = countLine(j.d, j.n); prog = j.n == 0 ? 0 : j.d / j.n; notifyListeners();
        var lastSave = nowMs(), lastNote = lastSave - 250, lastDone = lastSave, done = 0; final pace = <int>[];
        if (todo.isNotEmpty) {
          await keepAwake(true);
          final par = scanPar < 1 ? 1 : scanPar, free = [for (var k = par - 1; k >= 0; k--) k], redo = <Shot>[], fly = <Future<void>>{}; var next = 0;
          // one photo on [slot]: its analysis, then everything after it in one synchronous block (two completions never interleave)
          Future<void> one(Shot s, int slot) async {
            final h = _holdN; var ok = false;
            try { ok = await analyzeShot(s, slot: slot); } catch (_) {} // a throw counts as a failed analysis
            free.add(slot);
            // the app went to the background meanwhile: the result is not trusted, the same photo again (first); a timeout it caused must not count towards the skip streak
            if (_holdN != h) { resetTimeouts(); redo.add(s); return; } // Analyzer.timing keeps the discarded photo's time (not subtracted)
            // a photo whose analysis fails (false or a throw) counts as tried for the session and is retried on at most 2 later scans (see [isScanned])
            // a throw while storing (the record, the people) counts as a failed analysis of that photo, so a continued job does not start with it again
            if (ok) { final had = _done.contains(s.a.id), hadT = _tried.contains(s.a.id); try { storeShot(s); } catch (_) { ok = false; if (!had) _done.remove(s.a.id); if (!hadT) _tried.remove(s.a.id); }
              if (ok) { if (s.detErr != null) detFailed++; if (!had) { analyzed.add(s); if (s.faces > 0) facesSeen++; } } }
            if (!ok) { _failed.add(s.a.id); failed.add(s); }
            final t = nowMs(); done++; j.d++; pace.add(t - lastDone); wall += t - lastDone; lastDone = t; if (pace.length > 30) pace.removeAt(0); // pace: wall time between finished photos
            eta = paused || held ? '' : etaLine(pace, todo.length - done, done); msg = countLine(j.d, j.n); prog = j.d / j.n;
            if (done == todo.length || t - lastNote >= 250) { lastNote = t; notifyListeners(); }
          }
          try {
            while (true) {
              if (_cancel) break;
              if (paused || held) {
                if (fly.isNotEmpty) { await Future.wait(fly.toList()); continue; } // the photos in work finish first (kept, or thrown away after a hold)
                if (c != null) await c.save(); if (fs != null && peopleReady) unawaited(fs.save(kFaceModelId));
                if (own) { j.st = paused ? 'pause' : 'run'; await jobFile?.save(j); }
                lastSave = nowMs(); await keepAwake(false); eta = ''; notifyListeners();
                while ((paused || held) && !_cancel) { final g = _gate = Completer<void>(); await g.future; } // checked again after every wake: a released hold does not end a pause
                if (_cancel) break;
                await keepAwake(true); resetTimeouts(); j.st = 'run'; lastDone = nowMs(); continue; // the plugins may have been stopped meanwhile: no timeout streak carries over (the run's timing goes on); the wait is not a slow photo
              }
              while (fly.length < par && (redo.isNotEmpty || next < todo.length)) {
                final s = redo.isNotEmpty ? redo.removeAt(0) : todo[next++]; late final Future<void> f; f = one(s, free.removeLast()).whenComplete(() => fly.remove(f)); fly.add(f);
              }
              if (fly.isEmpty) break;
              await Future.any(fly.toList());
              if (saveDue(nowMs(), lastSave)) { lastSave = nowMs(); final snap = own ? ScanJob.fromJson(j.toJson()) : null; if (c != null) await c.save(); if (fs != null && peopleReady) unawaited(fs.save(kFaceModelId)); if (snap != null) await jobFile?.save(snap); } // faces not awaited: its saves run in order; the job as it was before the cache copy was taken (the other analysis may finish during the cache write: d must not count a photo the cache file lacks)
            }
          } finally { try { if (fly.isNotEmpty) await Future.wait(fly.toList()); } finally { try { await Analyzer.closeExtra().timeout(const Duration(seconds: 5)); } catch (_) {} await keepAwake(false); } } // a cancel or a throw keeps what was in flight; a close that never answers (a hung native task) does not hold the scan's end
        }
      } finally { _loopOn = false; paused = false; eta = ''; _open(); }
      final cancelled = _cancel; _cancel = false;
      _detNote = cancelled ? '' : [detFailLine(detFailed), scanTimeLine(Analyzer.timing, wallMs: wall)].where((x) => x.isNotEmpty).join('\n'); // shown under the picks after the ranking (the photos themselves are analysed and can be picked; their faces are not measured)
      if (c != null && keepFailures(_tried.length)) { for (final s in failed) { c.putFail(s.a.id, s.a.modifiedDateSecond ?? 0); } } // counted towards giving up only when this session analysed something (_tried: successes only, see _store)
      if (c != null) { c.since = DateTime.now().millisecondsSinceEpoch ~/ 1000; await c.save(); }
      if (fs != null && peopleReady) { msg = 'מקבץ את האנשים שזוהו...'; notifyListeners(); try { fs.people = await peopleOff(fs.people, 0); } catch (_) {} await fs.save(kFaceModelId); }
      if (own) { job = null; await jobFile?.clear(); } // analysed and saved: the job is done (also when cancelled)
      newCount = _countNew();
      _markDups(); msg = '';
      if (cancelled) { stage = results.isNotEmpty ? Stage.results : Stage.years; prog = 0; notifyListeners(); return false; }
      if (_filtering && people.chosenIds().isEmpty) {
        if (people.shown().isNotEmpty) { peopleFrom = null; stage = Stage.faces; notifyListeners(); return true; }
        _note = 'לא נמצאו אנשים שמופיעים בכמה תמונות. הבחירה תיעשה מכל התמונות.';
      }
      stage = Stage.ranking; notifyListeners();
      await rankStep();
      return true;
    } catch (_) {
      _cancel = false; final k = own ? job : null; if (k != null) { k.st = 'pause'; await jobFile?.save(k); } // kept: the card offers to continue it
      msg = 'הסריקה נכשלה, נסו שוב'; stage = results.isNotEmpty ? Stage.results : Stage.years; prog = 0; notifyListeners(); return false;
    } finally { _cur = null; _runF = null; }
  }

  Future<void> setPicks(int n) async { picksPerYear = n; (await SharedPreferences.getInstance()).setInt('picksPerYear', n); notifyListeners(); }

  /// The screen the people screen was opened from (years or results), for its back action; null when it opened as a step of a scan.
  Stage? peopleFrom;
  /// Opens the people screen (from the years or the picks).
  void openPeople() { if (stage != Stage.faces) peopleFrom = stage; stage = Stage.faces; notifyListeners(); }
  /// Back from the people screen to where it was opened from, changing nothing. Not as a step of a scan (no [peopleFrom]), nor while something runs.
  void closePeople() { final f = peopleFrom; if (stage != Stage.faces || f == null || busy || _job.on) return; stage = f; peopleFrom = null; notifyListeners(); }
  /// System back on the people screen: like "חזרה" when it was opened from the years or the picks; as a step of a scan, to the picks still on screen (a scan started from the results) or else the years screen, with no ranking and no change to the choices
  /// (the analysed photos stay; a later scan or "המשך" goes on from there). Nothing while busy or while a run holds the guard.
  void backFromPeople() {
    if (stage != Stage.faces || busy || _job.on) return;
    if (peopleFrom != null) { closePeople(); return; }
    stage = results.isNotEmpty ? Stage.results : Stage.years; notifyListeners(); // a scan started from the picks goes back to them
  }
  /// "המשיכו בלי סינון": the filter turns off (the chosen set is kept). As a step of a scan, or from picks that were filtered, the picks are ranked without it; otherwise back to where the screen was opened from.
  /// The branch is decided before anything is awaited: going back leaves the people screen at once; ranking holds busy while the toggle is saved
  /// (so no other scan, ranking or people action starts in that gap) and releases it right before the guarded ranking starts.
  Future<void> skipPeople() async {
    if (stage != Stage.faces || busy || _job.on) return; final f = peopleFrom, was = usePeople && people.chosenIds().isNotEmpty, back = f == Stage.years || (f == Stage.results && !was);
    if (back) stage = f!; peopleFrom = null; busy = true; notifyListeners();
    try { await setUsePeople(false); } finally { busy = false; rescorePicks(); notifyListeners(); }
    if (!back) await rank();
  }
  /// The user's people choice: stored, the filter turns on (off when nobody is chosen), then the picks are ranked again from the analysed photos of the chosen years
  /// (no new analysis; after a scan this is its ranking step). When a chosen year has no analysed photo yet, the scan runs instead (it ranks at its end).
  /// Refused while a scan or ranking runs, so a second tap cannot start a second ranking.
  Future<void> confirmPeople(Set<int> ids) async {
    final fs = faceStore; if (fs == null || busy || _job.on) return;
    if (Bench.enabled && bench?.running == true) return; // its rescan would analyse beside a benchmark run
    await _job.run(() async {
      fs.people..choose(ids)..on = ids.isNotEmpty; unawaited(fs.save(kFaceModelId)); // saves run in order; the ranking need not wait for the file
      _recount();
      if (needsScan(chosenYears, analyzed)) { await _relistShown(); await _scanAll(); return; } // a transient scan: a leftover job is not touched (only startScan and continueJob run it)
      _markDups(); await _rank();
    });
  }
  Future<void> setUsePeople(bool v) async { final fs = faceStore; if (fs == null || !peopleReady || _job.on) return; fs.people.on = v; notifyListeners(); await fs.save(kFaceModelId); }
  /// Joins the people into one (kept as a user merge). Runs off the UI isolate: merging re-runs the merge pass over every person.
  Future<void> mergePeople(Set<int> ids) => _peopleStep('מאחד את האנשים שסומנו...', 2, ids);
  Future<void> hidePeople(Set<int> ids) async { final fs = faceStore; if (fs == null || busy || _job.on) return; fs.people.hide(ids); notifyListeners(); await fs.save(kFaceModelId); }
  Future<void> unhidePeople() async { final fs = faceStore; if (fs == null || busy || _job.on) return; fs.people.unhideAll(); notifyListeners(); await fs.save(kFaceModelId); }
  /// Sensitivity 0..2: every stored face is grouped again (off the UI isolate, with busy and a message), then saved.
  Future<void> setSens(int s) async { s = s.clamp(0, kSensAssign.length - 1); if (s == people.sens) return; await _peopleStep('מסדר מחדש את האנשים לפי הרגישות שנבחרה...', 1, const {}, sens: s); }
  /// A slow People step ([peopleOff] op) with busy and [m] meanwhile; the store's People is replaced by the result and saved. A failure leaves the people as they were.
  Future<void> _peopleStep(String m, int op, Set<int> ids, {int? sens}) async {
    final fs = faceStore; if (fs == null || busy || _job.on) return;
    busy = true; msg = m; notifyListeners();
    final old = fs.people.sens;
    try { if (sens != null) fs.people.sens = sens; fs.people = await peopleOff(fs.people, op, ids); await fs.save(kFaceModelId); }
    catch (_) { fs.people.sens = old; }
    finally { busy = false; msg = ''; rescorePicks(); notifyListeners(); }
  }
  /// Face crops (192px) of the people's covers by cover face key (two people may share an id across regroupings, never a cover key), from a gallery thumbnail big enough for the face (Analyzer.cropFace, 640 to 2048px);
  /// a cover that fails is left out. Crops are kept for the session by face key.
  Future<Map<String, Uint8List>> personCovers(List<Person> ps) async {
    final byId = {for (final s in all) s.a.id: s}, out = <String, Uint8List>{};
    for (final p in ps) {
      final k = _crops[p.cover]; if (k != null) { out[p.cover] = k; continue; }
      final i = p.cover.lastIndexOf('#'), s = i < 0 ? null : byId[p.cover.substring(0, i)], f = people.face(p.cover); if (s == null || f == null) continue;
      try { final b = await coverCrop(s, f.b); if (b != null) { _crops[p.cover] = b; out[p.cover] = b; } } catch (_) {}
    }
    return out;
  }
  /// The crop of one cover face box [b] in [s] (gallery plugin); a seam for tests.
  @visibleForTesting Future<Uint8List?> coverCrop(Shot s, List<double> b) => Analyzer.cropFace(s.a, b);
  final Map<String, Uint8List> _crops = {};
  String _note = ''; // shown after the next ranking when it has no error of its own
  String _detNote = ''; // [detFailLine] of the last scan, shown after its ranking below any other line


  /// Small JPEG for ranking: about 38KB at most, so a whole call stays far below the server body limit.
  Future<Uint8List> _rankThumb(AssetEntity a) async {
    final t = await Analyzer.thumb(a, 448, q: 70); if (t == null) return Uint8List(0);
    if (t.length * 4 ~/ 3 < 52000) return t;
    final im = img.decodeJpg(t) ?? img.decodeImage(t); if (im == null) return t;
    return Analyzer.jpeg(im, maxB64: 50000);
  }

  /// Sends the candidates in groups whose total payload stays under about 1MB; splits further on 413.
  Future<(int, List<RankRow>)> _rankBatched(List<Uint8List> thumbs, {int budget = 1000000}) async {
    final groups = <List<int>>[]; var cur = <int>[]; int sum = 0;
    for (int i = 0; i < thumbs.length; i++) {
      final sz = thumbs[i].length * 4 ~/ 3 + 8;
      if (cur.isNotEmpty && (sum + sz > budget || cur.length >= 23)) { groups.add(cur); cur = <int>[]; sum = 0; }
      cur.add(i); sum += sz;
    }
    if (cur.isNotEmpty) groups.add(cur);
    final all = <RankRow>[];
    for (final g in groups) {
      final (code, rows) = await Api.rank([for (final i in g) thumbs[i]], kPromptHe);
      if (code == 413 && budget > 150000 && g.length > 1) {
        final (c2, r2) = await _rankBatched([for (final i in g) thumbs[i]], budget: budget ~/ 2);
        if (c2 != 200) return (c2, all);
        for (final r in r2) { all.add(RankRow(g[r.i], r.score, r.match, r.faces, r.smile, r.eyes, r.scene, r.caption, r.reason)); }
        continue;
      }
      if (code != 200) return (code, all);
      for (final r in rows) { if (r.i < 0 || r.i >= g.length) continue; all.add(RankRow(g[r.i], r.score, r.match, r.faces, r.smile, r.eyes, r.scene, r.caption, r.reason)); }
    }
    return (200, all);
  }

  /// Per year: only candidates without a valid cached rank go to the agent; picks come from the cache. No call when nothing is missing.
  /// With the people filter, candidates and device smile/eyes come from the chosen people ([rankCandidates], [faceSE]); nothing about them is sent.
  /// Refused while another scan or ranking runs.
  Future<void> rank() => _job.run(_rank);
  Future<void> _rank() async {
    // obj (and upload time) of picks already uploaded and still live (this session or a restored/earlier run), so a rerun never uploads a photo twice; an expired obj is uploaded again
    final now = nowSec(), up = <String, LastPick>{for (final l in cache?.last?.picks.values.expand((e) => e) ?? const <LastPick>[]) if (liveObj(l.obj, l.at, now) != null) l.id: l, for (final p in results.values.expand((e) => e)) if (liveObj(p.obj, p.at, now) != null) p.s.a.id: LastPick(p.s.a.id, p.obj, p.at)};
    stage = Stage.ranking; results.clear(); fYear = null; _rescore = false; notifyListeners(); int done = 0; var err = ''; final note = _note, dn = _detNote; _note = ''; _detNote = '';
    String withDet(String m) => [m, dn].where((x) => x.isNotEmpty).join('\n');
    final c = cache ?? ScanCache(''), pk = shortKey(kPromptHe), pp = _filtering ? people : null; // null cache: an in-memory one for this run, never saved
    picksFiltered = pp != null && pp.chosenIds().isNotEmpty;
    final years = chosenYears.toList()..sort((a, b) => b.compareTo(a));
    // A throw anywhere below still ends on the results (with an error line), never on the ranking screen, which has no way out.
    try {
      for (final y in years) {
        msg = 'הסוכן בוחר את הטובות ביותר ל-$y'; prog = done / chosenYears.length; notifyListeners(); done++;
        final cands = rankCandidates(analyzed.where((s) => s.year == y).toList(), people: pp); if (cands.isEmpty) continue;
        final thumbs = <Uint8List>[];
        for (final s in cands) { thumbs.add(await _rankThumb(s.a)); }
        final ids = [for (final s in cands) s.a.id]; var miss = missingRanks(ids, c, pk); int code = 200;
        for (int a = 0; a < 4 && miss.isNotEmpty; a++) {
          (int, List<RankRow>) res; try { res = await _rankBatched([for (final i in miss) thumbs[i]]); } catch (_) { res = (0, <RankRow>[]); }
          for (final r in res.$2) { if (r.i < 0 || r.i >= miss.length) continue; c.putRank(ids[miss[r.i]], RankRec(p: pk, score: r.score, faces: r.faces, smile: r.smile, eyes: r.eyes, scene: r.scene, caption: r.caption, reason: r.reason)); }
          code = res.$1; if (code != 429 && code != 502) break; await Future.delayed(const Duration(seconds: 15)); miss = missingRanks(ids, c, pk);
        }
        if (code != 200) msg = err = code == 429 ? 'מגבלת הסוכן הושגה, נסו שוב בעוד דקה או מחר' : 'שגיאת שרת ($code)';
        if (!ids.any((id) => c.rank(id, pk) != null)) continue; // nothing usable for this year: skip it
        results[y] = [for (final p in buildPicks(cands, thumbs, c, pk, people: pp, keep: picksPerYear)) p..obj = up[p.s.a.id]?.obj..at = up[p.s.a.id]?.at];
      }
      final any = results.values.any((l) => l.isNotEmpty);
      msg = withDet(err.isNotEmpty ? err : picksFiltered && !any ? 'לא נמצאו תמונות של האנשים שנבחרו בשנים האלה' : note); // the progress line is not left on the picks
      final cc = cache;
      if (cc != null && any) { cc.last = LastRun(years, {for (final e in results.entries) e.key: [for (final p in e.value) LastPick(p.s.a.id, p.obj, p.at)]}, filtered: picksFiltered); await cc.save(); }
    } catch (_) { msg = withDet(err.isNotEmpty ? err : 'הבחירה נכשלה, נסו שוב'); }
    finally { stage = Stage.results; prog = 1; notifyListeners(); }
  }

  bool _uploading = false; // an upload loop runs: a second [uploadPicks] returns at once
  /// One pick's upload: the original when it is a known image type of at most 24 MB, otherwise (or when that fails) a copy re-encoded on the device, once. The object name, or null.
  @visibleForTesting Future<String?> uploadOne(Pick p, String token) async {
    final okExt = RegExp(r'\.(jpe?g|png|webp|heic|heif)$', caseSensitive: false); String? o; final a = p.s.a;
    try {
      final f = await a.originFile; var name = (await a.titleAsync).trim(); if (name.isEmpty) name = 'photo.jpg';
      if (f != null && okExt.hasMatch(name) && await f.length() <= 24 * 1024 * 1024) { o = await Api.upload(f, name, token, (_) {}); }
      if (o == null) {
        // fallback: re-encode on device (large, odd-format or extension-less originals) and retry once
        final b = await a.thumbnailDataWithSize(const ThumbnailSize(3000, 3000), quality: 90);
        if (b != null) {
          final base = name.replaceAll(RegExp(r'\.[A-Za-z0-9]{1,5}$'), '');
          final tmp = File('${Directory.systemTemp.path}/up_${DateTime.now().microsecondsSinceEpoch}.jpg'); await tmp.writeAsBytes(b);
          try { o = await Api.upload(tmp, '${base.isEmpty ? 'photo' : base}.jpg', token, (_) {}); } finally { try { await tmp.delete(); } catch (_) {} }
        }
      }
    } catch (_) {}
    return o;
  }
  /// Writes [p]'s object name into the saved last run and saves the cache, so an upload cut after this photo does not send it again. A failing save is swallowed: the upload goes on.
  Future<void> _savePick(Pick p) async {
    final cc = cache; if (cc == null) return;
    for (final l in cc.last?.picks.values.expand((e) => e) ?? const <LastPick>[]) { if (l.id == p.s.a.id) { l.obj = p.obj; l.at = p.at; } }
    try { await cc.save(); } catch (_) {}
  }
  Future<void> uploadPicks() async {
    if (token == null) { upMsg = 'להעלאה צריך להתחבר עם Google'; notifyListeners(); return; }
    if (_uploading) return;
    // t: the account this upload belongs to. After a logout or another sign-in the loop ends, and a result that arrives after that is dropped (never recorded under the other account).
    // 'upRun' stays set only when the process dies inside the loop: the next start then continues by itself ([_resumeUpload]).
    _uploading = true; busy = true; final t = token!, list = results.values.expand((e) => e).toList(); int ok = list.where((p) => p.obj != null).length, fail = 0; SharedPreferences? sp;
    try {
      sp = await SharedPreferences.getInstance(); await sp.setBool('upRun', true);
      for (int i = 0; i < list.length; i++) {
        if (token != t) break;
        if (list[i].obj != null) continue;
        upMsg = 'מעלה ${i + 1} מתוך ${list.length}'; notifyListeners();
        String? o; try { o = await uploadOne(list[i], t); } catch (_) {}
        if (token != t) break;
        if (o != null) { list[i]..obj = o..at = nowSec(); cart.add(o); imgs[o] = list[i].thumb; if (!album.contains(o)) album.insert(0, o); ok++; await _savePick(list[i]); } else { fail++; }
      }
    } finally { _uploading = false; busy = false; try { await sp?.remove('upRun'); } catch (_) {} }
    if (token != t) { notifyListeners(); return; }
    upOk = ok; rescorePicks(); upMsg = 'הועלו $ok תמונות' + (fail > 0 ? ', $fail נכשלו. לחצו "העלו שוב" לנסות את אלה שנכשלו' : '') + '. הן ממתינות בענן הפרטי שלכם.'; notifyListeners();
  }
  /// Loads the account's album. Stops cleanly when the account goes away meanwhile (logout): what comes back after that is dropped; albumBusy is always reset.
  Future<void> loadAlbum() async {
    final t = token; if (t == null) { albumMsg = 'כדי לראות את האלבום צריך להתחבר עם Google'; notifyListeners(); return; }
    albumBusy = true; albumMsg = ''; notifyListeners();
    try {
      final l = await Api.list(t); if (token != t) return;
      album = l; if (album.isEmpty) albumMsg = 'עוד אין תמונות באלבום. סרקו והעלו נבחרות.';
      notifyListeners();
      for (final o in List.of(album)) { if (token != t) break; if (imgs.containsKey(o)) continue; final b = await Api.get(t, o); if (b != null && token == t) { imgs[o] = b; notifyListeners(); } }
    } finally { albumBusy = false; notifyListeners(); }
  }
  void setTab(int t) { tab = t; if (t == 3 && !payOn) loadPay(); if (t >= 1 && token != null && album.isEmpty && !albumBusy) loadAlbum(); notifyListeners(); }
  void restart() { stage = Stage.years; results.clear(); upMsg = ''; notifyListeners(); }
}

/// Surface per screen: the album tab and every scan stage after login are dark (ink); login, book and cart are light (cream).
bool darkFor(Stage s, int tab) => tab == 1 ? true : (tab >= 2 ? false : s != Stage.login);
const double _kHead = 52;

class SmileyApp extends StatelessWidget {
  const SmileyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'SmileyON', debugShowCheckedModeBanner: false, locale: const Locale('he'), theme: buildTheme(),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Home(),
      );
}

class Home extends StatefulWidget { final AppState? state; final int startPage; const Home({super.key, this.state, this.startPage = 0}); @override State<Home> createState() => _HomeState(); }

class _HomeState extends State<Home> {
  late final AppState st = widget.state ?? AppState();
  bool _prepping = false;
  late final _pc = PageController(viewportFraction: 0.92, initialPage: widget.startPage);
  @override void initState() { super.initState(); if (widget.state == null) st.init(); }
  /// Year -> cover bytes for the years screen (display only, never written to AppState). A null value means "tried and failed".
  final Map<int, Uint8List?> _covers = {}; bool _coversBusy = false;
  Future<void> _loadCovers() async {
    if (_coversBusy) return; _coversBusy = true;
    try {
      for (final y in st.yearCounts.keys.toList()..sort((a, b) => b.compareTo(a))) {
        // Only on the years screen: a scan must not compete for the gallery. A later return to years resumes the missing ones. A year without shots is marked null so the trigger does not reschedule it.
        if (st.stage != Stage.years) break;
        if (_covers.containsKey(y)) continue;
        final ys = st.all.where((s) => s.year == y).toList(); if (ys.isEmpty) { setState(() => _covers[y] = null); continue; }
        final s = ys.reduce((p, q) => q.date.isAfter(p.date) ? q : p); Uint8List? b;
        try { b = await Analyzer.thumb(s.a, 600); } catch (_) { b = null; }
        if (!mounted) return; setState(() => _covers[y] = b);
      }
    } finally { _coversBusy = false; }
  }

  /// Screen title; [n] adds ' · n' as a running number.
  Widget _title(String t, {String? sub, int? n}) => Builder(builder: (c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (n == null) Rise(t, style: dx(30, h: 1.15)) else Row(mainAxisSize: MainAxisSize.min, children: [Rise(t, style: dx(30, h: 1.15)), Text(' · ', style: dx(30, h: 1.15, color: fgOf(c).withValues(alpha: 0.35))), CountUp(n, style: dx(30, h: 1.15))]),
        if (sub != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(sub, style: tx(13.5, color: fgOf(c).withValues(alpha: 0.62), h: 1.4))),
      ]));

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: st, builder: (c, _) {
        // init has not decided the first stage yet: the surface with the wordmark only, nothing to tap
        if (st.stage != Stage.faces) _sel = null; // the people screen starts from the chosen people each time it opens
        if (!st.ready) return const Scaffold(backgroundColor: kCream, body: Surface(dark: false, child: Center(child: Wordmark(size: 28))));
        Widget body; String key;
        switch (st.stage) {
          case Stage.login: body = _login(); key = 'login'; break;
          case Stage.years: body = _years(); key = 'years'; break;
          case Stage.scanning: case Stage.ranking: body = _progress(); key = 'prog'; break;
          case Stage.faces: body = _faces(); key = 'faces'; break;
          case Stage.results: body = _results(); key = 'res'; break;
        }
        // Stage switch: the incoming stage rises from 6% below, the outgoing one fades while drifting 3% up (400ms). Tab switch: plain cross-fade (350ms).
        final rm = reduceMotion(c), sk = ValueKey(key), edge = key == 'prog' || key == 'res';
        final login = st.stage == Stage.login, dark = darkFor(st.stage, st.tab);
        // extendBody: the surface runs under the floating glass nav. Pages stop at the nav's top edge (Scaffold reports the nav as bottom padding), so no control sits under it; the transparent header floats over the top.
        // Edge-to-edge stages (scan progress, results) fill the whole screen instead and get the header and nav heights as MediaQuery padding to place their own content.
        return Scaffold(
          backgroundColor: dark ? kInk : kCream, extendBody: true,
          body: Surface(dark: dark, child: Builder(builder: (c) {
            final pad = MediaQuery.paddingOf(c), ins = EdgeInsets.only(top: pad.top + _kHead, bottom: pad.bottom);
            Widget inset(Widget w, [EdgeInsets more = EdgeInsets.zero]) => Padding(padding: ins + more, child: MediaQuery.removePadding(context: c, removeTop: true, removeBottom: true, child: w));
            // Each page carries its own SurfaceTone, so while it animates out it keeps its colours and only the shell background cross-fades.
            // A page on its way out also ignores taps and turns its Heroes off: two results pages can be mounted for a moment, and a tap there would push the reason route with duplicate Hero tags.
            Widget leaving(Widget w, Animation<double> a) => ListenableBuilder(listenable: a, child: w, builder: (_, ch) { final out = a.status == AnimationStatus.reverse || a.status == AnimationStatus.dismissed; return HeroMode(enabled: !out, child: IgnorePointer(ignoring: out, child: ch)); });
            final scanBody = AnimatedSwitcher(duration: rm ? Duration.zero : const Duration(milliseconds: 400), switchInCurve: kOut, switchOutCurve: kOut,
                transitionBuilder: (w, a) => FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: Offset(0, w.key == sk ? 0.06 : -0.03), end: Offset.zero).animate(a), child: leaving(w, a))),
                child: KeyedSubtree(key: sk, child: SurfaceTone(dark: darkFor(st.stage, 0), child: edge ? MediaQuery(data: MediaQuery.of(c).copyWith(padding: ins), child: body) : inset(body, const EdgeInsets.fromLTRB(20, 8, 20, 8)))));
            // The album grid scrolls under the nav: it keeps the nav height as MediaQuery bottom padding and pads its own scroll end.
            final album = Padding(padding: EdgeInsets.only(top: pad.top + _kHead), child: MediaQuery.removePadding(context: c, removeTop: true, child: _album()));
            final pages = <Widget>[scanBody, album, inset(_book()), inset(_cart())];
            final tabs = AnimatedSwitcher(duration: rm ? Duration.zero : const Duration(milliseconds: 350), switchInCurve: kOut, switchOutCurve: kOut,
                transitionBuilder: (w, a) => FadeTransition(opacity: a, child: leaving(w, a)), child: KeyedSubtree(key: ValueKey(st.tab), child: SurfaceTone(dark: darkFor(st.stage, st.tab), child: pages[st.tab])));
            return Stack(children: [
              Positioned.fill(child: tabs),
              Positioned(top: pad.top, left: 0, right: 0, height: _kHead, child: _header(c)),
            ]);
          })),
          bottomNavigationBar: login ? null : SafeArea(child: GlassNav(index: st.tab, onTap: st.setTab, dark: dark, items: [
            const NavItem(Icons.auto_awesome_rounded, 'סריקה'),
            const NavItem(Icons.photo_library_rounded, 'אלבום'),
            const NavItem(Icons.menu_book_rounded, 'ספר'),
            NavItem(Icons.shopping_bag_rounded, 'עגלה', badge: st.cart.length),
          ])),
        );
      });

  // Transparent header, coloured by the surface beneath it: wordmark, build label, logout.
  Widget _header(BuildContext c) { final fg = fgOf(c); return Padding(padding: const EdgeInsets.fromLTRB(20, 4, 12, 0), child: Row(children: [
        const Wordmark(size: 20),
        const SizedBox(width: 10),
        if (Bench.enabled) GestureDetector(key: const ValueKey('bench-open'), behavior: HitTestBehavior.opaque, onLongPress: _openBench, child: Text('v0.12.2 (21)', style: tx(11.5, w: 500, color: fg.withValues(alpha: 0.5))))
        else Text('v0.12.2 (21)', style: tx(11.5, w: 500, color: fg.withValues(alpha: 0.5))),
        const Spacer(),
        if (st.token != null) Pressable(onTap: st.logout, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10), child: Text('יציאה', style: tx(14, w: 600, color: fg.withValues(alpha: 0.72))))),
      ])); }

  /// Dev builds only: the benchmark screen, when nothing scans, ranks or lists.
  void _openBench() { if (!Bench.enabled) return; final b = st.bench; if (b == null || !st.benchOk) return; Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BenchScreen(bench: b, people: BenchPeople(st, () => st.peopleDone, () => st.peopleReady)))); }

  // Gallery tile: square photo, radius 6. Selected: 3px sun border inside the tile and a tick that springs in. No bytes yet: faint sun surface (spinner unless reduced motion). Undecodable bytes: icon placeholder.
  Widget _tile(String o, {bool sel = false, VoidCallback? onTap, int i = 0}) => Builder(builder: (c) {
        final b = st.imgs[o], fg = fgOf(c), rm = reduceMotion(c), d = rm ? Duration.zero : const Duration(milliseconds: 220);
        return Reveal(i: i % 9, dy: 0.03, child: Pressable(onTap: onTap, child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Stack(fit: StackFit.expand, children: [
          b != null ? Image.memory(b, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => ColoredBox(color: fg.withValues(alpha: 0.08), child: Icon(Icons.image_not_supported_rounded, size: 22, color: fg.withValues(alpha: 0.45))))
              : ColoredBox(key: ValueKey('missing-$o'), color: kSun2.withValues(alpha: 0.15), child: rm ? null : const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: kSun)))),
          IgnorePointer(child: AnimatedOpacity(opacity: sel ? 1 : 0, duration: d, curve: kOut, child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: kSun, width: 3))))),
          PositionedDirectional(top: 7, end: 7, child: AnimatedScale(key: ValueKey('tick-$o'), scale: sel ? 1 : 0, duration: rm ? Duration.zero : const Duration(milliseconds: 320), curve: kSpring,
              child: Container(width: 22, height: 22, decoration: const BoxDecoration(color: kSun, shape: BoxShape.circle), child: const Icon(Icons.check_rounded, size: 15, color: kInk)))),
        ]))));
      });

  Widget _empty(IconData icon, String t, String sub) => Builder(builder: (c) => Center(child: Padding(padding: const EdgeInsets.all(32), child: Reveal(child: Column(mainAxisSize: MainAxisSize.min, children: [
        EmptyArt(icon), const SizedBox(height: 20),
        Text(t, textAlign: TextAlign.center, style: dx(20, w: 600)), const SizedBox(height: 8),
        Text(sub, textAlign: TextAlign.center, style: tx(14, color: fgOf(c).withValues(alpha: 0.62), h: 1.45)),
      ])))));

  /// A tab that needs the account, signed out: the tab's empty art and text, and the Google sign-in. Scrolls when the space is short (small phone, large text).
  Widget _signedOut(IconData icon, String t, String sub) => LayoutBuilder(builder: (c, k) => SingleChildScrollView(child: ConstrainedBox(constraints: BoxConstraints(minHeight: k.maxHeight), child: Center(child: Padding(padding: const EdgeInsets.all(32), child: Reveal(child: Column(mainAxisSize: MainAxisSize.min, children: [
        EmptyArt(icon), const SizedBox(height: 20),
        Text(t, textAlign: TextAlign.center, style: dx(20, w: 600)), const SizedBox(height: 8),
        Text(sub, textAlign: TextAlign.center, style: tx(14, color: fgOf(c).withValues(alpha: 0.62), h: 1.45)), const SizedBox(height: 20),
        BrandButton('התחברות עם Google', icon: Icons.login_rounded, onTap: st.login),
      ])))))));

  /// Upload without an account: a short sheet; its button closes it and signs in, and the upload goes on after the return from the browser.
  void _askSignin() {
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: SafeArea(top: false, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('כדי לשמור את הנבחרות בענן הפרטי שלכם צריך להתחבר עם Google', style: dx(20, w: 600, h: 1.3)),
      const SizedBox(height: 18),
      BrandButton('התחברות עם Google', icon: Icons.login_rounded, onTap: () { Navigator.pop(ctx); st.loginForUpload(); }),
    ]))))));
  }

  // Album (dark): title, then an almost edge-to-edge 3px grid that scrolls under the glass nav; 'רענון' floats as a frosted pill just above the nav.
  Widget _album() => Builder(builder: (c) {
        final nav = MediaQuery.paddingOf(c).bottom, fg = fgOf(c);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 14), child: _title(st.album.isEmpty ? 'האלבום שלי' : 'האלבום שלי · ${st.album.length}', sub: 'נשמר בענן פרטי של Google, רק אתם רואים. נמחק אוטומטית אחרי 14 יום. לחצו על תמונה כדי להוסיף לעגלה ולספר.')),
          if (st.albumBusy) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 10), child: ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(minHeight: 3))),
          if (st.albumMsg.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 10), child: Text(st.albumMsg, style: tx(13, color: fg.withValues(alpha: 0.62)))),
          Expanded(child: Stack(children: [
            Positioned.fill(child: st.token == null ? Padding(padding: EdgeInsets.only(bottom: nav), child: _signedOut(Icons.photo_library_outlined, 'עוד אין תמונות', 'העלו תמונות נבחרות מלשונית הסריקה והן יופיעו כאן.')) : st.album.isEmpty && !st.albumBusy ? Padding(padding: EdgeInsets.only(bottom: nav + 66), child: _empty(Icons.photo_library_outlined, 'עוד אין תמונות', 'העלו תמונות נבחרות מלשונית הסריקה והן יופיעו כאן.'))
                : GridView.count(crossAxisCount: 3, mainAxisSpacing: 3, crossAxisSpacing: 3, padding: EdgeInsets.fromLTRB(3, 0, 3, nav + 78), children: [for (int i = 0; i < st.album.length; i++) _tile(st.album[i], i: i, sel: st.cart.contains(st.album[i]), onTap: () { final o = st.album[i]; st.cart.contains(o) ? st.cart.remove(o) : st.cart.add(o); st.notifyListeners(); })])),
            if (st.token != null) Positioned(bottom: nav + 10, left: 0, right: 0, child: Center(child: ClipRRect(borderRadius: BorderRadius.circular(99), child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: DecoratedBox(decoration: BoxDecoration(color: kInk.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(99)), child: SizedBox(width: 132, child: BrandButton('רענון', icon: Icons.refresh_rounded, ghost: true, onTap: st.albumBusy ? null : st.loadAlbum))))))),
          ])),
        ]);
      });

  // Cover on cream: spine + front, a soft two-layer shadow.
  static final _soft = [BoxShadow(blurRadius: 32, offset: const Offset(0, 16), color: kInk.withValues(alpha: 0.16)), BoxShadow(blurRadius: 4, offset: const Offset(0, 1), color: kInk.withValues(alpha: 0.08))];
  Widget _coverPreview() {
    final b = st.book;
    return Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 22), child: Center(child: AspectRatio(aspectRatio: b.aspect * 1.05,
        child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), boxShadow: _soft),
            child: ClipRRect(borderRadius: BorderRadius.circular(4), child: Row(children: [
              Expanded(flex: 1, child: SizedBox.expand(child: CustomPaint(painter: SpinePainter(b)))),
              Expanded(flex: 20, child: SizedBox.expand(child: CustomPaint(painter: FrontPainter(b)))),
            ]))))));
  }

  Widget _label(String t) => Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(t, style: dx(17, w: 600)));

  void _editCover() {
    final b = st.book;
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: StatefulBuilder(builder: (ctx, set) {
      void upd(VoidCallback f) { f(); b.save(); st.notifyListeners(); set(() {}); }
      final d = reduceMotion(ctx) ? Duration.zero : const Duration(milliseconds: 220);
      return Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(ctx).viewInsets.bottom + 20), child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('עיצוב כריכה', style: dx(26, w: 600)),
        const SizedBox(height: 18),
        Center(child: SizedBox(height: 190, child: AspectRatio(aspectRatio: b.aspect, child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), boxShadow: _soft), child: ClipRRect(borderRadius: BorderRadius.circular(4), child: CustomPaint(painter: FrontPainter(b))))))),
        const SizedBox(height: 22),
        TextFormField(initialValue: b.title, decoration: const InputDecoration(labelText: 'כותרת'), onChanged: (v) => upd(() => b.title = v)),
        const SizedBox(height: 10),
        TextFormField(initialValue: b.subtitle, decoration: const InputDecoration(labelText: 'כותרת משנה'), onChanged: (v) => upd(() => b.subtitle = v)),
        const SizedBox(height: 10),
        TextFormField(initialValue: b.spine, decoration: const InputDecoration(labelText: 'כיתוב לשדרה (ריק = הכותרת)'), onChanged: (v) => upd(() => b.spine = v)),
        const SizedBox(height: 24),
        _label('עיצוב רקע'),
        Wrap(spacing: 8, runSpacing: 8, children: [for (int i = 0; i < kCoverStyles.length; i++) Pill(kCoverStyles[i], selected: b.style == i, onTap: () => upd(() => b.style = i))]),
        const SizedBox(height: 24),
        _label('צבעים'),
        // Swatch ring: ink, set off from the swatch by a gap, so it reads on every colour (yellow and black included).
        Wrap(spacing: 6, runSpacing: 6, children: [for (int i = 0; i < kCoverColors.length; i++) Pressable(onTap: () => upd(() => b.color = i), child: AnimatedContainer(key: ValueKey('swatch-$i'), duration: d, curve: kOut, width: 54, height: 54, padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: b.color == i ? kInk : Colors.transparent, width: 2.5)),
            child: DecoratedBox(decoration: BoxDecoration(color: kCoverColors[i].bg, shape: BoxShape.circle, border: Border.all(color: kInk.withValues(alpha: 0.12))), child: Center(child: Text('א', style: dx(17, w: 600, color: kCoverColors[i].fg))))))]),
        const SizedBox(height: 24),
        SegmentedButton<int>(showSelectedIcon: false, segments: const [ButtonSegment(value: 0, label: Text('A4 לאורך')), ButtonSegment(value: 1, label: Text('ריבוע 21x21'))], selected: {b.fmt}, onSelectionChanged: (s) => upd(() => b.fmt = s.first)),
        const SizedBox(height: 6),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: b.spineOn, onChanged: (v) => upd(() => b.spineOn = v), title: Text('כיתוב על השדרה', style: tx(15, w: 600))),
        const SizedBox(height: 10),
        BrandButton('סיום', onTap: () => Navigator.pop(ctx)),
      ])));
    })));
  }

  void _pickLayout(int pageIdx, List<Uint8List?> photos, List<String> caps) {
    final b = st.book; final pool = poolFor(b.fmt);
    final cur = flowPages(b.pageLayouts, b.fmt, photos, caps, b.aspect);
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: SizedBox(height: MediaQuery.of(ctx).size.height * 0.7, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 6), child: Text('סידור עמוד ${pageIdx + 1}', style: dx(24, w: 600))),
      Expanded(child: GridView.count(crossAxisCount: 3, padding: const EdgeInsets.fromLTRB(16, 10, 16, 24), mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.72, children: [
        for (final l in pool) LayoutThumb(layout: l, aspect: b.aspect, selected: cur[pageIdx].layout.id == l.id, onTap: () {
          final eff = cur.map((p) => p.layout.id).toList(); eff[pageIdx] = l.id; b.pageLayouts = eff; b.save(); st.notifyListeners(); Navigator.pop(ctx);
        }),
      ])),
    ]))));
  }

  /// Caption editor for the photo uploaded as [obj], whose caption is printed in [slot]. Saving is blocked while the text would not be printed whole.
  void _editCaption(String obj, Slot slot) {
    final b = st.book; final ctl = TextEditingController(text: st.captionFor(obj));
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: StatefulBuilder(builder: (ctx, setS) {
      final ok = captionFits(ctl.text, slot, b.aspect);
      return Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('כיתוב לתמונה', style: dx(24, w: 600)),
        const SizedBox(height: 12),
        TextField(key: const ValueKey('cap-field'), controller: ctl, minLines: 2, maxLines: 4, maxLength: 200, autofocus: true, onChanged: (_) => setS(() {})),
        if (!ok) Padding(padding: const EdgeInsets.only(top: 4), child: Text('הטקסט ארוך מדי למקום הזה', style: tx(13, w: 600, color: kBad))),
        const SizedBox(height: 12),
        BrandButton('שמירה', icon: Icons.check_rounded, onTap: ok ? () { st.setCaption(obj, ctl.text); Navigator.pop(ctx); } : null),
        if (b.caps.containsKey(obj)) TextButton(onPressed: () { st.setCaption(obj, null); Navigator.pop(ctx); }, child: Text('חזרה לכיתוב המקורי', style: tx(14, w: 700))),
      ]));
    })));
  }

  // Book (cream): the two actions, the status line in Fredoka, then a page carousel: cover first, pages on white with a soft shadow, caption and 'סידור עמוד' under each page.
  Widget _book() {
    if (st.token == null) return _signedOut(Icons.menu_book_outlined, 'הספר ריק', 'הוסיפו תמונות מהאלבום.');
    final objs = (st.cart.isNotEmpty ? st.cart.toList() : st.album).where((o) => st.imgs[o] != null).toList();
    final b = st.book; final photos = <Uint8List?>[for (final o in objs) st.imgs[o]]; final caps = <String>[for (final o in objs) st.captionFor(o)];
    final flow = flowPages(b.pageLayouts, b.fmt, photos, caps, b.aspect);
    if (!_prepping && photos.any((p) => p != null && infoOf(p) == null)) { _prepping = true; prepInfos(photos).then((_) { _prepping = false; if (mounted) st.notifyListeners(); }); }
    return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: Row(children: [
        Expanded(child: BrandButton('עיצוב כריכה', icon: Icons.palette_rounded, ghost: true, onTap: _editCover)),
        const SizedBox(width: 10),
        Expanded(child: BrandButton('ייצוא PDF', icon: Icons.picture_as_pdf_rounded, onTap: (objs.isEmpty || st.pdfBusy) ? null : () => st.exportPdf(objs))),
      ])),
      if (st.pdfBusy) const Padding(padding: EdgeInsets.fromLTRB(20, 12, 20, 0), child: ClipRRect(borderRadius: BorderRadius.all(Radius.circular(8)), child: LinearProgressIndicator(minHeight: 3))),
      if (st.pdfMsg.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(20, 10, 20, 0), child: Text(st.pdfMsg, style: tx(13, color: kMut, h: 1.4))),
      Padding(padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 12, 0), child: Row(children: [
        Expanded(child: Text(objs.isEmpty ? 'הספר ריק. הוסיפו תמונות מהאלבום.' : 'כריכה + ${flow.length} עמודים · ${objs.length} תמונות', style: dx(18, w: 600))),
        if (b.pageLayouts.isNotEmpty) TextButton(onPressed: () { b.pageLayouts = []; b.save(); st.notifyListeners(); }, child: Text('סידור אוטומטי', style: tx(14, w: 700))),
      ])),
      Expanded(child: PageView.builder(controller: _pc, itemCount: flow.length + 1, itemBuilder: (c, i) {
        if (i == 0) return _coverPreview();
        final k = i - 1;
        return Padding(padding: const EdgeInsets.fromLTRB(8, 14, 8, 10), child: Column(children: [
          Expanded(child: Center(child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), boxShadow: _soft), child: BookPageView(page: flow[k], photos: photos, caps: caps, aspect: b.aspect, onEditCaption: (i, s) { if (i < objs.length) _editCaption(objs[i], s); })))),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: Text('עמוד ${k + 1} מתוך ${flow.length} · ${flow[k].layout.name}', style: tx(13, w: 600, color: kMut), overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 8),
            SizedBox(width: 164, child: BrandButton('סידור עמוד', icon: Icons.dashboard_customize_rounded, ghost: true, onTap: () => _pickLayout(k, photos, caps))),
          ]),
        ]));
      })),
    ]);
  }

  // Cart (cream): title with a running count, the same 3px grid, the disabled checkout pinned above the nav.
  Widget _cart() => Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title('עגלה', n: st.cart.length, sub: 'הסרה: לחיצה על תמונה.'),
        const SizedBox(height: 16),
        Expanded(child: st.token == null ? _signedOut(Icons.shopping_bag_outlined, 'העגלה ריקה', 'בחרו תמונות באלבום והן יופיעו כאן.') : st.cart.isEmpty ? _empty(Icons.shopping_bag_outlined, 'העגלה ריקה', 'בחרו תמונות באלבום והן יופיעו כאן.') : GridView.count(crossAxisCount: 3, mainAxisSpacing: 3, crossAxisSpacing: 3, padding: const EdgeInsets.only(bottom: 12), children: [for (int i = 0; i < st.cart.length; i++) _tile(st.cart.elementAt(i), i: i, onTap: () { st.cart.remove(st.cart.elementAt(i)); st.notifyListeners(); })])),
        if (st.payId != null && st.paySt != '') _payCard(),
        if (st.payMsg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(st.payMsg, style: tx(13.5, color: kBad, h: 1.4))),
        if (!st.payOn && st.token != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('התשלום לא זמין כרגע', style: tx(13.5, color: kInk.withValues(alpha: 0.62), h: 1.4))),
        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: BrandButton(st.payOn ? 'המשך להזמנה · ${st.payPriceText} ₪' : 'המשך להזמנה', key: const ValueKey('pay-go'), onTap: st.token != null && st.cart.isNotEmpty && st.payOn && !st.payBusy ? _payTap : null)),
      ]));

  /// The saved order's state under the grid: paid, in review, still being checked (with "check again") or not completed.
  Widget _payCard() {
    final id = st.payId!, no = st.payNo(id), ps = st.paySt;
    final t = ps == 'paid' ? 'התשלום התקבל. מספר הזמנה: $no' : ps == 'review' ? 'התשלום התקבל ונבדק אצלנו. מספר הזמנה: $no' : ps == 'pending' ? 'התשלום בבדיקה' : 'התשלום לא הושלם';
    return Padding(padding: const EdgeInsets.only(top: 8), child: DecoratedBox(key: const ValueKey('pay-card'), decoration: BoxDecoration(color: kInk.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(14)),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), child: Row(children: [
          Expanded(child: Text(t, style: tx(14, color: kInk, h: 1.4))),
          if (ps == 'pending') TextButton(key: const ValueKey('pay-again'), onPressed: () => st.checkPay(), child: Text('בדקו שוב', style: dx(15, color: kInk))),
        ]))));
  }
  void _payTap() {
    if (st.paySt != 'paid' && st.paySt != 'review') { st.startPay(); return; }
    showDialog(context: context, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(title: Text('כבר שילמתם על הזמנה. להזמין ספר נוסף?', style: dx(22, color: kInk, h: 1.25)),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text('ביטול', style: dx(16, color: kInk))), TextButton(onPressed: () { Navigator.pop(c); st.startPay(); }, child: Text('כן', style: dx(16, color: kInk)))])));
  }

  // Login: a painted collage of tilted frames (no photos exist before permission), then an editorial headline, the paragraph and both actions on cream.
  Widget _login() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: LayoutBuilder(builder: (c, k) {
          final w = k.maxWidth, h = k.maxHeight, u = (h / 400).clamp(0.6, 1.3).toDouble();
          Widget at(double x, double y, Widget f) => Positioned(left: w * x, top: h * y, child: f);
          return Stack(clipBehavior: Clip.none, children: [
            at(0.55, 0.05, _heroCard(0.11, 2, 140 * u, 170 * u, 3)),
            at(-0.02, 0.14, _heroCard(-0.13, 1, 140 * u, 172 * u, 1)),
            at(0.58, 0.56, _heroCard(-0.07, 3, 132 * u, 150 * u, 2)),
            at(0.20, 0.27, _heroCard(0.035, 0, 196 * u, 240 * u, 0, badge: true)),
          ]);
        })),
        const SizedBox(height: 8),
        Align(alignment: AlignmentDirectional.centerStart, child: Rise('הספר הכי יפה,', i: 1, style: dx(34, h: 1.12))),
        Align(alignment: AlignmentDirectional.centerStart, child: Stack(clipBehavior: Clip.none, children: [
          PositionedDirectional(start: -4, end: -6, bottom: 3, height: 15, child: _Mark(i: 3)),
          Rise('בלי מאמץ', i: 2, style: dx(34, h: 1.12)),
        ])),
        const SizedBox(height: 14),
        Reveal(i: 3, child: Text('האפליקציה סורקת את הגלריה במכשיר, מזהה פנים וחדות, מקבצת לפי שנים ובוחרת את התמונות הטובות ביותר. רק המועמדות המסוננות נשלחות.', style: tx(15, color: kMut, h: 1.5))),
        const SizedBox(height: 24),
        Reveal(i: 4, child: BrandButton('בואו נתחיל', icon: Icons.auto_awesome_rounded, onTap: st.start)),
        const SizedBox(height: 10),
        Reveal(i: 5, child: BrandButton('כבר יש לי חשבון, התחברות עם Google', ghost: true, onTap: st.login)),
        const SizedBox(height: 8),
      ]);

  /// One tilted frame of the login collage: white 5px border, radius 14, soft shadow, a painted palette scene inside. Drifts ±6px.
  Widget _heroCard(double rot, int scene, double w, double h, int i, {bool badge = false}) => _Drift(i: i, child: Transform.rotate(angle: rot, child: Container(width: w, height: h, padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(color: kPaper, borderRadius: BorderRadius.circular(14), boxShadow: [BoxShadow(color: kInk.withValues(alpha: 0.10), blurRadius: 6, offset: const Offset(0, 2)), BoxShadow(color: kInk.withValues(alpha: 0.16), blurRadius: 28, offset: const Offset(0, 16))]),
      child: Stack(fit: StackFit.expand, children: [
        ClipRRect(borderRadius: BorderRadius.circular(9), child: CustomPaint(key: const ValueKey('scene'), painter: _Scene(scene))),
        if (badge) const PositionedDirectional(bottom: 8, end: 8, child: ScoreBadge(96)),
      ]))));

  Widget _years() {
    final ys = st.yearCounts.keys.toList()..sort((a, b) => b.compareTo(a)); final mut = kPaper.withValues(alpha: 0.62);
    if (st.all.isNotEmpty && !_coversBusy && ys.any((y) => !_covers.containsKey(y))) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _loadCovers(); });
    // Everything scrolls except the two scan buttons, pinned above the nav. "בחרו את הפנים" sits inside the person-filter card it belongs to; "נקה" is a link beside the title.
    // A short ink fade above the pinned block lets the list run out softly instead of being cut; the list's end padding clears the fade.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: Stack(children: [Positioned.fill(child: ListView(padding: const EdgeInsets.only(top: 4, bottom: 36), children: [
      if (st.jobLeftover) _jobCard(),
      Stack(children: [_title('בחרו שנים', sub: st.all.isEmpty ? null : 'בגלריה ${Analyzer.total} תמונות, ${st.all.length} מתאימות לניתוח' + (Analyzer.skipSmall + Analyzer.skipShot > 0 ? ' (דולגו ${Analyzer.skipSmall} קטנות מדי ו-${Analyzer.skipShot} צילומי מסך)' : '') + '. סרטונים לא נכללים.'),
        PositionedDirectional(end: 0, top: 2, child: Pressable(onTap: () { st.chosenYears.clear(); st.notifyListeners(); }, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8), child: Text('נקה', style: tx(14, w: 700, color: kSun))))),
      ]),
      const SizedBox(height: 16),
      if (st.msg.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(st.msg, style: tx(13.5, w: 600, color: kBad))),
      if (st.busy) const Padding(padding: EdgeInsets.only(bottom: 10), child: ClipRRect(borderRadius: BorderRadius.all(Radius.circular(8)), child: LinearProgressIndicator(minHeight: 4))),
      Wrap(spacing: 8, runSpacing: 8, children: [
        Pill('כל השנים', selected: ys.isNotEmpty && st.chosenYears.length == ys.length, onTap: () { st.chosenYears..clear()..addAll(ys); st.notifyListeners(); }),
        Pill('שנה אחרונה', selected: ys.isNotEmpty && st.chosenYears.length == 1 && st.chosenYears.contains(ys.first), onTap: () { st.chosenYears..clear()..addAll(ys.take(1)); st.notifyListeners(); }),
        Pill('3 שנים אחרונות', selected: ys.length > 1 && st.chosenYears.length == 3 && ys.take(3).every(st.chosenYears.contains), onTap: () { st.chosenYears..clear()..addAll(ys.take(3)); st.notifyListeners(); }),
      ]),
      const SizedBox(height: 18),
      for (int i = 0; i < ys.length; i++) _yearRow(ys[i], i),
      const SizedBox(height: 14),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 8, children: [ // wraps on narrow phones and large text instead of overflowing
        Padding(padding: const EdgeInsetsDirectional.only(end: 12), child: Text('תמונות לשנה:', style: tx(14, w: 700))),
        for (final n in const [3, 6, 10, 15]) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill('$n', selected: st.picksPerYear == n, onTap: () => st.setPicks(n))),
      ]),
      const SizedBox(height: 16),
      Builder(builder: (_) { // the people toggle; on with a chosen set: their faces and "החליפו"; on with nobody chosen and people found: "בחרו אנשים"
        final ch = st.usePeople ? _chosen() : const <Person>[], pick = st.usePeople && ch.isEmpty && st.people.shown().isNotEmpty;
        // While the model is still loading the toggle is off and disabled with no line under it; "unavailable" only once the load has ended without it.
        final line = !st.peopleReady ? (st.peopleDone ? 'זיהוי אנשים לא זמין במכשיר הזה' : null) : !st.usePeople ? 'כבוי: נבחרות הטובות ביותר מכולם' : ch.isEmpty ? 'האנשים ייבחרו אחרי הסריקה' : 'נבחרות רק תמונות של האנשים שבחרתם';
        return Panel(padding: const EdgeInsetsDirectional.fromSTEB(18, 10, 8, 10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('סינון לפי אנשים', style: tx(15, w: 700)),
              if (line != null) ...[const SizedBox(height: 2), Text(line, style: tx(12.5, color: mut))],
            ])),
            Switch(value: st.usePeople, onChanged: st.peopleReady && !st.busy && st.job == null ? st.setUsePeople : null),
          ]),
          if (ch.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
            Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: _faceRow(ch, _countPeople(ch.length), key: const ValueKey('people-row')))),
            TextButton(onPressed: st.busy ? null : st.openPeople, style: TextButton.styleFrom(foregroundColor: kSun), child: Text('החליפו', style: tx(13, w: 700))),
          ])),
          if (pick) Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed: st.busy ? null : st.openPeople, style: TextButton.styleFrom(foregroundColor: kSun), child: Text('בחרו אנשים', style: tx(13, w: 700)))),
        ]));
      }),
      const SizedBox(height: 8),
      Center(child: TextButton(onPressed: st.busy ? null : _confirmReset, style: TextButton.styleFrom(foregroundColor: kPaper.withValues(alpha: 0.62)), child: Text('סריקה מלאה מחדש', style: tx(13.5, w: 600)))),
      ])),
        Positioned(left: 0, right: 0, bottom: 0, height: 28, child: _pinFade('years-fade')),
      ])),
      const SizedBox(height: 6),
      Padding(padding: const EdgeInsets.only(bottom: 8), child: BrandButton('סריקת כל הגלריה', key: const ValueKey('scan-all'), icon: Icons.bolt_rounded, onTap: st.busy || st.all.isEmpty || st.job != null ? null : () => _askScan('all'))),
      BrandButton('סריקת השנים שנבחרו', key: const ValueKey('scan-years'), ghost: true, icon: Icons.tune_rounded, onTap: st.chosenYears.isEmpty || st.busy || st.all.isEmpty || st.job != null ? null : () => _askScan('years')),
      if (st.jobLeftover) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_jobNote, key: const ValueKey('job-note'), style: tx(12.5, h: 1.4, color: mut))),
      if (st.all.isEmpty && !st.busy) TextButton(onPressed: st.loadYears, style: TextButton.styleFrom(foregroundColor: kSun), child: Text('טען שוב / בקשת הרשאה', style: tx(14, w: 600))),
    ]);
  }

  static const _jobNote = 'יש סריקה שלא הסתיימה. המשיכו או בטלו אותה כדי להתחיל סריקה אחרת.';
  /// The card at the top of the years screen (and on the picks) for a scan that did not finish: what was done, "המשיכו" continues it, "בטלו" asks (same dialog as the scan screen) and then deletes the job. Reads the job and cached counters only.
  Widget _jobCard() { final j = st.job; if (j == null) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(bottom: 16), child: Panel(key: const ValueKey('job-card'), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('סריקה שלא הסתיימה', style: dx(22, w: 600, h: 1.2)),
      const SizedBox(height: 4),
      Text(countLine(j.d, j.n), style: tx(14.5, h: 1.5, color: kPaper.withValues(alpha: 0.78))),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: BrandButton('המשיכו', key: const ValueKey('job-resume'), icon: Icons.play_arrow_rounded, onTap: st.busy ? null : st.continueJob)),
        const SizedBox(width: 10),
        Expanded(child: BrandButton('בטלו', key: const ValueKey('job-drop'), ghost: true, onTap: st.busy ? null : _confirmCancel)),
      ]),
    ])));
  }

  /// Asks before a scan is cancelled (scan screen "ביטול" and the card's "בטלו" share it): "ביטול הסריקה" calls cancelScan, "המשיכו לסרוק" closes the dialog.
  void _confirmCancel() => showDialog(context: context, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(title: Text('לבטל את הסריקה? התמונות שכבר נותחו נשמרות.', style: dx(22, color: kInk, h: 1.25)),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text('המשיכו לסרוק', style: dx(16, color: kInk))), TextButton(onPressed: () { Navigator.pop(c); st.cancelScan(); }, child: Text('ביטול הסריקה', style: dx(16, color: kBad)))])));

  /// The confirmation before a scan of [mode] ('all' | 'years'): what will be analysed and what is skipped; "התחילו" starts it, "ביטול" closes the sheet.
  void _askScan(String mode) {
    final all = mode == 'all', p = st.scanPreview(mode), title = all ? 'סריקת כל הגלריה' : 'סריקת השנים שנבחרו';
    showModalBottomSheet(context: context, isScrollControlled: true, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: SafeArea(top: false, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: dx(24, w: 600, h: 1.2)),
      const SizedBox(height: 10),
      Text(p.todo == 0 ? 'כל התמונות כבר נותחו. הבחירה תיעשה מהן.' : 'ינותחו ${p.todo} תמונות', style: tx(16, w: 600, h: 1.5)),
      if (p.skipped > 0) Text('${p.skipped} תמונות כבר נותחו ולא ינותחו שוב', style: tx(14.5, h: 1.55)),
      if (all) Text('סריקה של כל הגלריה יכולה לקחת זמן רב. אפשר להשהות ולהמשיך בכל רגע.', style: tx(14.5, h: 1.55)),
      const SizedBox(height: 18),
      BrandButton('התחילו', key: const ValueKey('scan-go'), icon: Icons.play_arrow_rounded, onTap: () { Navigator.pop(ctx); st.startScan(mode); }),
      const SizedBox(height: 4),
      TextButton(onPressed: () => Navigator.pop(ctx), child: Text('ביטול', style: dx(16))),
    ]))))));
  }

  /// Escape hatch for a misleading cache: asks first, then deletes every saved scan result and returns to the years screen.
  void _confirmReset() => showDialog(context: context, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(title: Text('לסרוק הכול מחדש?', style: dx(24, color: kInk, h: 1.2)),
      content: Text('כל תוצאות הסריקה שנשמרו במכשיר יימחקו. אחר כך בוחרים שנים וסורקים מחדש.', style: tx(14.5, color: kInk, h: 1.55)),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text('ביטול', style: dx(16, color: kInk))), TextButton(onPressed: () { Navigator.pop(c); st.resetCache(); }, child: Text('מחקו', style: dx(16, color: kBad)))])));

  /// Short ink fade (transparent to solid ink) that sits right above a pinned block, so scrolling content fades out instead of being cut.
  static Widget _pinFade(String k) => IgnorePointer(child: DecoratedBox(key: ValueKey(k), decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kInk.withValues(alpha: 0), kInk]))));

  /// Year row on ink: big white Fredoka numeral and count on the start side, the year's cover (newest photo) on the end side with a spring tick on its corner.
  /// Selected: 2px sun outline and full strength; unselected rows step back (numeral and cover at reduced opacity).
  Widget _yearRow(int y, int i) {
    final sel = st.chosenYears.contains(y), rm = reduceMotion(context), d = rm ? Duration.zero : const Duration(milliseconds: 220), cov = _covers[y];
    final fall = ColoredBox(key: ValueKey('cover-$y'), color: kSun2, child: CustomPaint(painter: _Scene(4, seed: y)));
    return Reveal(i: i, dy: 0.03, child: Padding(padding: const EdgeInsets.only(bottom: 10), child: Pressable(onTap: () { sel ? st.chosenYears.remove(y) : st.chosenYears.add(y); st.notifyListeners(); }, child: AnimatedContainer(
      key: ValueKey('row-$y'), duration: d, curve: kOut, padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 12, 12),
      decoration: BoxDecoration(color: kPaper.withValues(alpha: sel ? 0.09 : 0.04), borderRadius: BorderRadius.circular(26), border: Border.all(color: sel ? kSun : kPaper.withValues(alpha: 0.08), width: 2)),
      child: Row(children: [
        Expanded(child: AnimatedOpacity(opacity: sel ? 1 : 0.5, duration: d, curve: kOut, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$y', style: dx(40, color: kPaper)),
          const SizedBox(height: 3),
          Text('${st.yearCounts[y]} תמונות בגלריה', style: tx(13, color: kPaper.withValues(alpha: 0.66))),
        ]))),
        SizedBox(width: 72, height: 72, child: Stack(clipBehavior: Clip.none, children: [
          Positioned(left: 4, top: 4, child: AnimatedOpacity(opacity: sel ? 1 : 0.42, duration: d, curve: kOut, child: ClipRRect(borderRadius: BorderRadius.circular(16), child: SizedBox(width: 64, height: 64,
              child: cov != null ? Image.memory(cov, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => fall) : fall)))),
          Positioned(left: -4, top: -4, child: Container(width: 26, height: 26, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: kPaper.withValues(alpha: sel ? 0 : 0.5), width: 1.5)))),
          Positioned(left: -4, top: -4, child: AnimatedScale(scale: sel ? 1 : 0, duration: rm ? Duration.zero : const Duration(milliseconds: 360), curve: kSpring,
              child: Container(width: 26, height: 26, decoration: BoxDecoration(color: kSun, shape: BoxShape.circle, border: Border.all(color: kInk, width: 2)), child: const Icon(Icons.check_rounded, size: 16, color: kInk)))),
        ])),
      ])))));
  }

  /// Scan progress, edge to edge on ink. Behind: the chosen years' covers that the years screen already loaded (no gallery calls here), swapped by a static cross-fade; no Ken Burns and no spinner, because analysis runs on the UI isolate.
  /// On top: two story bars that mirror the real phase (on-device analysis, then the agent), the phase chip, the giant percent, title, msg, counts, the four steps and the prompt button, all on the scrim.
  Widget _progress() {
    final scanning = st.stage == Stage.scanning, ys = st.chosenYears.toList()..sort((a, b) => b.compareTo(a));
    var cov = [for (final y in ys) if (_covers[y] != null) MapEntry(y, _covers[y]!)];
    if (cov.isEmpty) cov = [for (final e in _covers.entries) if (e.value != null) MapEntry(e.key, e.value!)];
    final w = kPaper.withValues(alpha: 0.72);
    // Scanning: the counts of the running scan (or of the transient one without a stored job); with none known yet, the loop's own prog and msg. Ranking keeps prog.
    final tot = st.scanDone + st.scanLeft, pc = scanning && tot > 0 ? pct(st.scanDone, tot) : (st.prog * 100).round();
    Widget step(String t, bool done, bool cur, int i, bool sm) => Reveal(i: i + 3, dy: 0.03, child: Padding(padding: EdgeInsets.symmetric(vertical: sm ? 4 : 7), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      AnimatedSwitcher(duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 250), child: done ? Container(key: const ValueKey('d'), width: 22, height: 22, decoration: const BoxDecoration(color: kSun, shape: BoxShape.circle), child: const Icon(Icons.check_rounded, size: 15, color: kInk))
          : Container(key: ValueKey(cur ? 'c' : 'p'), width: 22, height: 22, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cur ? kSun : kPaper.withValues(alpha: 0.3), width: cur ? 2.5 : 1.5)),
              child: cur ? Container(width: 8, height: 8, decoration: const BoxDecoration(color: kSun, shape: BoxShape.circle)) : null)),
      const SizedBox(width: 12), Expanded(child: Padding(padding: const EdgeInsets.only(top: 1), child: Text(t, style: tx(sm ? 12.5 : 13.5, w: cur ? 700 : 500, color: cur ? kPaper : (done ? w : kPaper.withValues(alpha: 0.45)))))),
    ])));
    return Builder(builder: (c) {
      final ins = MediaQuery.paddingOf(c), top = ins.top - _kHead;
      return Stack(children: [
        Positioned.fill(child: _Backdrop(key: const ValueKey('prog-bg'), covers: cov)),
        // Scrims, so the text reads on any photo (a white one included): a top one under the header and story bars (0.66 ink, fading out below the bars),
        // a soft full-height one for depth, and a local one that travels with the text block (see below).
        Positioned(top: 0, left: 0, right: 0, height: ins.top + 76, child: IgnorePointer(child: DecoratedBox(key: const ValueKey('prog-top'), decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kInk.withValues(alpha: 0.66), kInk.withValues(alpha: 0.6), kInk.withValues(alpha: 0)], stops: const [0, 0.6, 1]))))),
        const Positioned.fill(child: Scrim(from: 0.2)),
        Positioned(top: top + 8, left: 14, right: 14, child: StoryBars(count: 2, active: scanning ? 0 : 1, value: st.prog)),
        // The text block sits low; on short screens it tightens and scrolls from the top, so the percent always shows first.
        // The text block carries its own scrim: a 96px fade from clear to 0.66 ink above it, then 0.66 to 0.9 ink behind it, edge to edge and down to the screen bottom, so every line sits on at least 0.66 ink whatever the photo.
        Positioned.fill(top: ins.top, child: LayoutBuilder(builder: (c, k) { final pv = EdgeInsets.fromLTRB(20, 8, 20, ins.bottom + 10), sm = k.maxHeight < 560; return SingleChildScrollView(padding: pv, child: ConstrainedBox(constraints: BoxConstraints(minHeight: k.maxHeight - pv.vertical), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.end, children: [Stack(clipBehavior: Clip.none, children: [
          Positioned(left: -pv.left, right: -pv.right, top: -96, bottom: -pv.bottom, child: IgnorePointer(child: Column(children: [
            SizedBox(height: 96, child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kInk.withValues(alpha: 0), kInk.withValues(alpha: 0.66)])), child: const SizedBox.expand())),
            Expanded(child: DecoratedBox(key: const ValueKey('prog-scrim'), decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kInk.withValues(alpha: 0.66), kInk.withValues(alpha: 0.9)])), child: const SizedBox.expand())),
          ]))),
          Column(key: const ValueKey('prog-text'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Reveal(child: ClipRRect(borderRadius: BorderRadius.circular(99), child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10), child: Container(padding: const EdgeInsets.fromLTRB(11, 6, 11, 6), color: kPaper.withValues(alpha: 0.16),
              child: Text(scanning ? 'שלב 1 מתוך 2 · ניתוח במכשיר' : 'שלב 2 מתוך 2 · בחירת הסוכן', style: tx(12, w: 600, color: kPaper, h: 1)))))),
          const SizedBox(height: 6),
          Text.rich(TextSpan(children: [TextSpan(text: '$pc', style: dx(sm ? 68 : 88, color: kPaper, h: 1)), TextSpan(text: '%', style: dx(sm ? 34 : 44, color: kSun, h: 1))]), key: scanning ? const ValueKey('scan-pct') : null, textDirection: TextDirection.ltr),
          if (scanning) ...[
            Padding(padding: const EdgeInsets.only(top: 6, bottom: 10), child: ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(key: const ValueKey('scan-bar'), value: pc / 100, minHeight: 6, color: kSun, backgroundColor: kPaper.withValues(alpha: 0.18)))),
            Rise(st.paused ? 'הסריקה מושהית' : st.scanLive ? 'סורקים את הגלריה' : 'מסיימים את הסריקה', i: 1, style: dx(sm ? 20 : 24, w: 600, color: kPaper, h: 1.2)),
            const SizedBox(height: 6),
            if (tot > 0 && !st.prepPeople && (st.scanLive || st.msg.isEmpty)) Text(countLine(st.scanDone, tot), style: tx(14.5, w: 500, color: kPaper.withValues(alpha: 0.9))) else Text(st.msg, maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(14.5, w: 500, color: kPaper.withValues(alpha: 0.9))),
            if (st.eta.isNotEmpty && st.scanLive && !st.paused) Padding(padding: const EdgeInsets.only(top: 3), child: Text(st.eta, key: const ValueKey('scan-eta'), style: tx(13.5, w: 600, color: kSun))),
            if (st.scanLive) ...[
              SizedBox(height: sm ? 12 : 16),
              Row(children: [
                Expanded(child: st.paused ? BrandButton('המשך', key: const ValueKey('scan-resume'), icon: Icons.play_arrow_rounded, onTap: st.resumeScan) : BrandButton('השהיה', key: const ValueKey('scan-pause'), icon: Icons.pause_rounded, onTap: st.pauseScan)),
                const SizedBox(width: 10),
                Expanded(child: BrandButton('ביטול', key: const ValueKey('scan-cancel'), ghost: true, onTap: _confirmCancel)),
              ]),
              if (!st.paused) Padding(padding: const EdgeInsets.only(top: 8), child: Text('המסך נשאר דולק בזמן הסריקה', style: tx(12.5, color: kPaper.withValues(alpha: 0.6)))),
            ],
          ] else ...[
          Rise('הסוכן עובד על המכשיר שלכם', i: 1, style: dx(sm ? 20 : 24, w: 600, color: kPaper, h: 1.2)),
          const SizedBox(height: 6),
          Text(st.msg, maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(14.5, w: 500, color: kPaper.withValues(alpha: 0.9))),
          if (st.analyzed.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text('נותחו ${st.analyzed.length} תמונות, ב-${st.facesSeen} מהן זוהו פנים', style: tx(13, color: kPaper.withValues(alpha: 0.6)))),
          ],
          SizedBox(height: sm ? 12 : 18),
          Panel(padding: EdgeInsets.fromLTRB(16, sm ? 6 : 9, 16, sm ? 6 : 9), child: Column(children: [
            step('חדות וחשיפה בכל תמונה (על המכשיר)', !scanning, scanning, 0, sm),
            step('כפילויות ותמונות דומות (על המכשיר)', !scanning, scanning, 1, sm),
            step('פנים, חיוך ועיניים פקוחות (ML Kit על המכשיר)', !scanning, scanning, 2, sm),
            step('בחירת הטובות ביותר לכל שנה (סוכן Gemini, רק מועמדות מסוננות)', false, !scanning, 3, sm),
          ])),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: BrandButton('הנחיית הסוכן', icon: Icons.psychology_rounded, ghost: true, onTap: _showPrompt)),
        ])])]))); })),
      ]);
    });
  }

  void _showPrompt() => showDialog(context: context, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(title: Text('הנחיית הסוכן', style: dx(24, color: kInk, h: 1.2)), content: SingleChildScrollView(child: Text(kPromptHe, style: tx(14.5, color: kInk, h: 1.55))), actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text('סגור', style: dx(16, color: kInk)))])));

  /// People marked on the people screen, kept as face keys (each person's cover when it was marked) and mapped to the current person ids on every build,
  /// so a regrouping (sensitivity) or a merge that changes the ids keeps the marks on the same people. Null while the screen is not shown (it starts from the chosen people each time it opens).
  Set<String>? _sel;
  /// Face crops of the people by cover key, for every face circle. Each cover is asked for once ([_wantFaces]); one that fails stays a neutral circle.
  final Map<String, Uint8List> _fc = {}; final Set<String> _fcAsked = {}; final List<Person> _fcQ = []; bool _fcBusy = false; final ValueNotifier<int> _fcRev = ValueNotifier(0);
  /// Covers that failed, with the gallery list's length at that moment: asked again once the list has changed (a cover asked for before the gallery was listed, as the chosen people's row on the first screens is, has no photo to cut from yet).
  final Map<String, int> _fcFail = {};
  /// Queues the covers of [ps] not asked for yet and loads them after this frame, in [AppState.personCovers] calls of at most 6, each followed by a rebuild of the circles. Safe to call from build.
  void _wantFaces(Iterable<Person> ps) {
    for (final p in ps) { final f = _fcFail[p.cover]; if (_fcAsked.add(p.cover)) { _fcQ.add(p); } else if (f != null && f != st.all.length) { _fcFail.remove(p.cover); _fcQ.add(p); } }
    if (_fcQ.isEmpty || _fcBusy) return; _fcBusy = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _pumpFaces());
  }
  Future<void> _pumpFaces() async {
    try {
      while (_fcQ.isNotEmpty && mounted) {
        final b = _fcQ.take(6).toList(), n = st.all.length; _fcQ.removeRange(0, b.length); Map<String, Uint8List> m = const {};
        try { m = await st.personCovers(b); } catch (_) {}
        for (final p in b) { final x = m[p.cover]; if (x != null) { _fc[p.cover] = x; } else { _fcFail[p.cover] = n; } }
        if (mounted) _fcRev.value++;
      }
    } finally { _fcBusy = false; }
  }
  @override void dispose() { _fcRev.dispose(); super.dispose(); }

  static String _photosHe(int n) => n == 1 ? 'תמונה אחת' : '$n תמונות';

  /// Round face crop of [p], [size] across; until it loads (or when it cannot) a neutral circle with a person icon. Display only: the label belongs to whoever holds it.
  Widget _faceDot(Person p, double size) => ValueListenableBuilder<int>(valueListenable: _fcRev, builder: (c, _, __) {
        final b = _fc[p.cover], fg = fgOf(c);
        final none = Container(key: const ValueKey('face-none'), width: size, height: size, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle, color: fg.withValues(alpha: 0.1)), child: Icon(Icons.person_rounded, size: size * 0.56, color: fg.withValues(alpha: 0.55)));
        return b == null ? none : ClipOval(key: const ValueKey('face-img'), child: SizedBox(width: size, height: size, child: Image.memory(b, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => none)));
      });

  /// A short row of small face circles: as many whole circles as fit, at most five, then '+N' for the rest. Read out as [label]. Needs a bounded width.
  Widget _faceRow(List<Person> ps, String label, {Key? key, double size = 28}) => Semantics(key: key, label: label, excludeSemantics: true, child: LayoutBuilder(builder: (c, k) {
        final one = size + 7, plus = MediaQuery.textScalerOf(c).scale(13) * 2.4; // a circle with its ring and gap; room for '+N'
        var n = min(5, ps.length); if (n < ps.length || n * one > k.maxWidth) n = min(n, ((k.maxWidth - plus) / one).floor()); n = n.clamp(0, ps.length);
        _wantFaces(ps.take(n));
        return Row(mainAxisSize: MainAxisSize.min, children: [
          for (int i = 0; i < n; i++) Padding(padding: const EdgeInsetsDirectional.only(end: 4), child: Container(padding: const EdgeInsets.all(1.5), decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: kSun, width: 1.5)), child: _faceDot(ps[i], size))),
          if (ps.length > n) Padding(padding: const EdgeInsetsDirectional.only(start: 2), child: Text('+${ps.length - n}', textDirection: TextDirection.ltr, maxLines: 1, style: tx(13, w: 700))),
        ]);
      }));
  /// The chosen people that are shown, for the people rows.
  List<Person> _chosen() => [for (final p in st.people.shown()) if (p.chosen) p];
  static String _countPeople(int n) => n == 1 ? 'נבחר אדם אחד' : 'נבחרו $n אנשים';

  /// One person of the people grid: the face circle with a hairline (selected: sun ring and a check that springs in), the photo count below. At least 80px square to tap.
  Widget _personCell(Person p, int i, bool sel, VoidCallback? onTap) {
    final rm = reduceMotion(context), d = rm ? Duration.zero : const Duration(milliseconds: 220);
    return Semantics(button: true, selected: sel, enabled: onTap != null, label: 'אדם, ${_photosHe(p.photos)}${sel ? ', נבחר' : ''}', excludeSemantics: true, child: Pressable(key: ValueKey('person-$i'), onTap: onTap, child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(width: 84, height: 84, child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(child: Padding(padding: const EdgeInsets.all(5), child: _faceDot(p, 74))),
        Positioned.fill(child: IgnorePointer(child: AnimatedContainer(key: ValueKey('person-ring-$i'), duration: d, curve: kOut, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: sel ? kSun : kPaper.withValues(alpha: 0.16), width: sel ? 3 : 1))))),
        PositionedDirectional(top: 0, end: 0, child: AnimatedScale(key: ValueKey('person-tick-$i'), scale: sel ? 1 : 0, duration: rm ? Duration.zero : const Duration(milliseconds: 320), curve: kSpring,
            child: Container(width: 24, height: 24, decoration: BoxDecoration(color: kSun, shape: BoxShape.circle, border: Border.all(color: kInk, width: 2)), child: const Icon(Icons.check_rounded, size: 15, color: kInk)))),
      ])),
      const SizedBox(height: 6),
      Text(_photosHe(p.photos), maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(13, w: 600, color: kPaper.withValues(alpha: sel ? 0.95 : 0.7))),
    ]))));
  }

  /// People screen on ink: title, a 3-column grid of the shown people (most photos first), hidden people, sensitivity and the actions scroll; the confirm and "without filter" buttons are pinned.
  /// While busy (regrouping, merging) every action is off and the progress line shows above the buttons. Back only when it was opened from the years or the picks.
  Widget _faces() {
    final pp = st.people, ps = pp.shown(), ids = {for (final p in ps) p.id}, busy = st.busy, hid = pp.shown(hidden: true).length;
    int? idOf(String k) { final f = pp.face(k); return f != null && ids.contains(f.p) ? f.p : null; }
    final sel = _sel ??= {for (final p in ps) if (p.chosen) p.cover}; sel.removeWhere((k) => idOf(k) == null); // hidden or gone: no longer marked
    final on = {for (final k in sel) idOf(k)!}, n = on.length;
    _wantFaces(ps);
    void mark(Person p) => setState(() { if (on.contains(p.id)) { sel.removeWhere((k) => idOf(k) == p.id); } else { sel.add(p.cover); } });
    const sens = ['מפריד יותר', 'רגיל', 'מאחד יותר'];
    // System back never leaves the app from here: it goes where [AppState.backFromPeople] says (nothing while busy).
    return PopScope(canPop: false, onPopInvokedWithResult: (did, _) { if (!did) st.backFromPeople(); }, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: ListView(key: const ValueKey('people-list'), padding: const EdgeInsets.only(top: 4, bottom: 16), children: [
        if (st.peopleFrom != null) Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(onPressed: busy ? null : st.closePeople, style: TextButton.styleFrom(foregroundColor: kPaper.withValues(alpha: 0.8)), icon: const Icon(Icons.arrow_back_rounded, size: 20), label: Text('חזרה', style: tx(14, w: 600)))),
        _title('מי יהיה באלבום?', sub: 'הזיהוי נעשה במכשיר בלבד'),
        const SizedBox(height: 18),
        for (int r = 0; r < ps.length; r += 3) Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (int j = r; j < r + 3; j++) Expanded(child: j < ps.length ? Center(child: _personCell(ps[j], j, on.contains(ps[j].id), busy ? null : () => mark(ps[j]))) : const SizedBox.shrink()),
        ])),
        if (hid > 0) Center(child: TextButton(onPressed: busy ? null : st.unhidePeople, style: TextButton.styleFrom(foregroundColor: kSun), child: Text('הציגו $hid מוסתרים', style: tx(14, w: 700)))),
        const SizedBox(height: 12),
        Text('רגישות', style: tx(14, w: 700)),
        const SizedBox(height: 8),
        IgnorePointer(ignoring: busy, child: Opacity(opacity: busy ? 0.4 : 1, child: Wrap(spacing: 8, runSpacing: 8, children: [for (int i = 0; i < sens.length; i++) Pill(sens[i], selected: pp.sens == i, onTap: () => st.setSens(i))]))),
        const SizedBox(height: 18),
        Wrap(spacing: 8, runSpacing: 8, children: [
          BrandButton('איחוד', ghost: true, icon: Icons.merge_rounded, onTap: busy || n < 2 ? null : () => _confirmMerge(on)),
          BrandButton('הסתרה', ghost: true, icon: Icons.visibility_off_rounded, onTap: busy || n < 1 ? null : () => st.hidePeople({...on})),
          BrandButton('בחרו הכול', ghost: true, icon: Icons.done_all_rounded, onTap: busy || ps.isEmpty ? null : () => setState(() => sel..clear()..addAll([for (final p in ps) p.cover]))),
        ]),
      ])),
      // Busy: a running bar and the msg line; under reduced motion a still hourglass instead of the bar.
      if (busy) Padding(key: const ValueKey('people-busy'), padding: const EdgeInsets.only(top: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!reduceMotion(context)) const ClipRRect(borderRadius: BorderRadius.all(Radius.circular(8)), child: LinearProgressIndicator(minHeight: 4)),
        Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
          if (reduceMotion(context)) const Padding(padding: EdgeInsetsDirectional.only(end: 8), child: Icon(Icons.hourglass_top_rounded, size: 18, color: kSun)),
          Expanded(child: Text(st.msg.isEmpty ? 'רגע...' : st.msg, maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(13, w: 600, color: kPaper.withValues(alpha: 0.8)))),
        ])),
      ])),
      Padding(padding: const EdgeInsets.only(top: 8), child: BrandButton(n == 0 ? 'המשך' : n == 1 ? 'המשך עם אדם אחד' : 'המשך עם $n אנשים', key: const ValueKey('people-go'), onTap: n == 0 || busy ? null : () => st.confirmPeople({...on}))),
      Center(child: TextButton(onPressed: busy ? null : st.skipPeople, style: TextButton.styleFrom(foregroundColor: kPaper.withValues(alpha: 0.72)), child: Text('המשיכו בלי סינון', style: tx(14, w: 600)))),
    ]));
  }

  /// Asks before merging the marked people into one.
  void _confirmMerge(Set<int> ids) => showDialog(context: context, builder: (c) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(title: Text('לאחד את ${ids.length} האנשים שסומנו לאדם אחד?', style: dx(22, color: kInk, h: 1.25)),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text('ביטול', style: dx(16, color: kInk))), TextButton(onPressed: () { Navigator.pop(c); st.mergePeople({...ids}); }, child: Text('אחדו', style: dx(16, color: kInk)))])));

  /// One score row of the reason screen: label, a bar that fills in a 60ms stagger ([i]) in the existing [scoreColor], and the value. A null value (not measured) shows 'לא נמדד' instead of an empty bar.
  Widget _bar(String t, num? v, {String? suffix, int i = 0}) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
        SizedBox(width: 142, child: Text(t, style: tx(13, color: kMut))),
        if (v == null) Expanded(child: Text('לא נמדד', style: tx(13, color: kMut))) else ...[Expanded(child: _Fill(v: (v / 100).clamp(0.0, 1.0).toDouble(), color: scoreColor(v), i: i)),
        SizedBox(width: 44, child: Text(suffix ?? '${v.round()}', textAlign: TextAlign.end, style: dx(15, w: 600, color: kInk)))],
      ]));

  /// "למה נבחרה": a transparent route that slides up over a dimmed barrier (not a bottom sheet, so the photo can fly in as a Hero from the rail card).
  /// Closes on the barrier, the close button and system back. Every number and formula below is unchanged; only the presentation moved.
  void _why(Pick p, int y) {
    final peers = st.analyzed.where((s) => s.year == y && !identical(s, p.s)).toList();
    int minD = 64; for (final o in peers) { final d = Analyzer.hd(o.hash, p.s.hash); if (d < minD) minD = d; }
    final uniq = peers.isEmpty ? 100 : (minD * 100 / 12).clamp(0, 100);
    final s = p.s; final r = p.r, fl = whyFaceLines(s, r), inPic = st.people.peopleIn(s.a.id), who = [for (final x in st.people.shown()) if (inPic.contains(x.id)) x]; // who: the shown people in the photo
    final d = reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 420);
    Navigator.of(context).push(PageRouteBuilder<void>(opaque: false, barrierDismissible: true, barrierColor: kInk.withValues(alpha: 0.55), barrierLabel: 'סגור', transitionDuration: d, reverseTransitionDuration: d,
      transitionsBuilder: (_, a, __, ch) => SlideTransition(position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: kOut, reverseCurve: kOut.flipped)), child: ch),
      pageBuilder: (c, _, __) {
        final sz = MediaQuery.sizeOf(c), bot = MediaQuery.paddingOf(c).bottom;
        return Directionality(textDirection: TextDirection.rtl, child: Align(alignment: Alignment.bottomCenter, child: SizedBox(width: sz.width, height: sz.height * 0.88, child: ClipRRect(borderRadius: const BorderRadius.vertical(top: Radius.circular(28)), child: Material(type: MaterialType.transparency, child: Surface(dark: false, child: Stack(children: [
          SingleChildScrollView(padding: EdgeInsets.fromLTRB(20, 58, 20, 24 + bot), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(height: (sz.height * 0.36).clamp(180.0, 340.0), child: Hero(tag: p, child: ClipRRect(borderRadius: BorderRadius.circular(24), child: Image.memory(_heroes[p] ?? p.thumb, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => Image.memory(p.thumb, fit: BoxFit.cover))))),
            const SizedBox(height: 18),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Directionality(textDirection: TextDirection.ltr, child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [CountUp(p.score.round(), style: dx(44, color: kInk, h: 1)), Text(' / 100', style: tx(14, color: kMut))])),
              const SizedBox(width: 14),
              Expanded(child: Padding(padding: const EdgeInsets.only(bottom: 3), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(r.caption, maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(16, w: 700, h: 1.25)), Text('שנה $y${sceneHe(r.scene).isNotEmpty ? ' · ${sceneHe(r.scene)}' : ''}', style: tx(12.5, color: kMut))]))),
            ]),
            if (who.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 16), child: Row(children: [
              Text('מי בתמונה', style: tx(13, w: 700, color: kMut)), const SizedBox(width: 10),
              Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: _faceRow(who, who.length == 1 ? 'אדם אחד' : '${who.length} אנשים', key: const ValueKey('why-people'), size: 34))),
            ])),
            const SizedBox(height: 22),
            Text('למה נבחרה?', style: dx(20, color: kInk)),
            const SizedBox(height: 6),
            Text(r.reason.isNotEmpty ? r.reason : 'הסוכן לא החזיר נימוק לתמונה הזו.', style: tx(15, h: 1.55)),
            const SizedBox(height: 22),
            Text('פירוט הציון', style: dx(20, color: kInk)),
            const SizedBox(height: 6),
            Container(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), decoration: BoxDecoration(color: kPaper, borderRadius: BorderRadius.circular(22)), child: Column(children: [
              _bar('ציון הסוכן (Gemini)', r.score, i: 0),
              _bar('חדות (מכשיר)', s.sharp, i: 2),
              _bar('חשיפה (מכשיר)', s.expo, i: 3),
              _bar('חיוך (מכשיר)', s.smile == null ? null : s.smile! * 100, i: 4),
              _bar('עיניים פקוחות (מכשיר)', s.eyes == null ? null : s.eyes! * 100, i: 5),
              _bar('ייחודיות (מכשיר)', uniq, i: 6),
              _bar('ציון סופי', p.score, i: 7),
            ])),
            const SizedBox(height: 12),
            Text(fl.counts, key: const ValueKey('why-faces'), style: tx(12.5, color: kMut, h: 1.45)),
            if (fl.size != null) Text(fl.size!, key: const ValueKey('why-det-size'), style: tx(12.5, color: kMut, h: 1.45)),
            if (fl.err != null) ...[
              Text('זיהוי הפנים במכשיר נכשל', key: const ValueKey('why-det-failed'), style: tx(12.5, w: 700, color: kBad, h: 1.45)),
              Text('פרטים טכניים:', style: tx(11, color: kMut, h: 1.4)),
              Directionality(textDirection: TextDirection.ltr, child: Text(fl.err!, key: const ValueKey('why-det-err'), textAlign: TextAlign.left, style: tx(10.5, color: kMut, h: 1.35))), // the only non-Hebrew text: the diagnostic from the phone
            ],
            const SizedBox(height: 4),
            Text('הציון הסופי = ציון הסוכן. הנתונים מהמכשיר נשלחו לסינון המועמדות בלבד.', style: tx(12.5, color: kMut, h: 1.45)),
          ])),
          // Grab bar and close button on a cream band, so the photo scrolls under them.
          Positioned(top: 0, left: 0, right: 0, height: 50, child: ColoredBox(color: kCream, child: Stack(children: [
            Align(alignment: const Alignment(0, -0.5), child: Container(width: 40, height: 4, decoration: BoxDecoration(color: kInk.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(9)))),
            PositionedDirectional(end: 10, top: 6, child: Semantics(button: true, label: 'סגור', excludeSemantics: true, child: Pressable(key: const ValueKey('why-close'), onTap: () => Navigator.of(c).maybePop(), child: Container(width: 40, height: 40, alignment: Alignment.center, decoration: BoxDecoration(color: kInk.withValues(alpha: 0.07), shape: BoxShape.circle), child: const Icon(Icons.close_rounded, size: 22, color: kInk))))),
          ]))),
        ])))))));
      }));
  }

  /// Pick -> larger thumbnail (about 1080px) for each year's hero. Display only, never written to AppState; null means "tried and failed" and the hero keeps Pick.thumb.
  final Map<Pick, Uint8List?> _heroes = {}; bool _heroesBusy = false;
  Future<void> _loadHeroes() async {
    if (_heroesBusy) return; _heroesBusy = true;
    try {
      for (final y in st.results.keys.toList()..sort((a, b) => b.compareTo(a))) {
        // Only while the results screen is up, only the first pick of each year, newest year first.
        if (st.stage != Stage.results) break;
        final l = st.results[y]; if (l == null || l.isEmpty || _heroes.containsKey(l.first)) continue;
        final p = l.first; Uint8List? b;
        try { b = await Analyzer.thumb(p.s.a, 1080); } catch (_) { b = null; }
        if (!mounted) return; setState(() => _heroes[p] = b);
      }
    } finally { _heroesBusy = false; }
  }

  static const double _kRail = 166, _kOver = 48, _kGap = 30;

  /// Results feed, edge to edge on ink. One vertical scroll: the person row, then per year a section (hero photo of the first pick at 55% of the screen in Ken Burns under a scrim, giant year, "N רגעים",
  /// then a rail of the picks that overlaps the bottom of the photo), then the upload card. Pinned: glass year chips under the header, the upload and restart buttons above the nav.
  Widget _results() {
    final allYs = st.results.keys.toList()..sort((a, b) => b.compareTo(a));
    final ys = st.fYear == null ? allYs : allYs.where((y) => y == st.fYear).toList();
    final firsts = {for (final y in allYs) if (st.results[y]!.isNotEmpty) st.results[y]!.first};
    _heroes.removeWhere((k, _) => !firsts.contains(k));
    if (!_heroesBusy && st.stage == Stage.results && firsts.any((p) => !_heroes.containsKey(p))) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _loadHeroes(); });
    return Builder(builder: (c) {
      final ins = MediaQuery.paddingOf(c), top = ins.top + 50, heroH = (MediaQuery.sizeOf(c).height * 0.55).roundToDouble(), up = st.upOk == 0 && st.upMsg.isNotEmpty;
      final hs = [for (int i = 0; i < ys.length; i++) (i == 0 ? top : 0.0) + (st.results[ys[i]]!.isEmpty ? 190.0 : heroH - _kOver + _kRail + _kGap)];
      final head = Padding(padding: EdgeInsets.fromLTRB(16, top, 16, 0), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _personRow(),
        if (st.usePeople && !st.busy && st.job == null && st.scannedCount < st.scanTotal) _scanMoreRow(),
        if (st.newCount > 0 && !st.busy && st.job == null) Padding(padding: const EdgeInsets.only(top: 8), child: Container(key: const ValueKey('new-row'), padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 4), constraints: const BoxConstraints(minHeight: 46), decoration: BoxDecoration(color: kInk.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(16)),
            child: Row(children: [const Icon(Icons.add_photo_alternate_rounded, size: 18, color: kSun), const SizedBox(width: 8), Expanded(child: Text('נוספו ${st.newCount} תמונות חדשות', maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(13.5, w: 600, color: kPaper))),
              TextButton(onPressed: st.scan, style: TextButton.styleFrom(foregroundColor: kSun), child: Text('עדכנו', style: tx(13, w: 700)))]))),
        // a scan that did not finish: "עדכנו" and "סרקו עוד" would be refused while it exists, so its card (continue or cancel) and the years screen's note stand in for them
        if (st.jobLeftover) ...[const SizedBox(height: 8), _jobCard(), Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_jobNote, key: const ValueKey('job-note'), style: tx(12.5, h: 1.4, color: kPaper.withValues(alpha: 0.78))))],
        if (st.msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Container(padding: const EdgeInsets.fromLTRB(14, 10, 14, 10), decoration: BoxDecoration(color: kInk.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(16)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.error_outline_rounded, size: 18, color: kBad), const SizedBox(width: 8), Expanded(child: Text(st.msg, style: tx(13.5, w: 600, color: kPaper)))]))),
      ]));
      Widget fade(List<double> a, List<double> at) => IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [for (final v in a) kInk.withValues(alpha: v)], stops: at))));
      return _Feed(key: ValueKey('feed-${st.fYear}'), heights: hs, builder: (act, px) => Stack(children: [
        // End padding: at full scroll the last rail (pills and captions) clears the pinned fade by 20px, so nothing of it stays under the actions.
        Positioned.fill(child: ListView(padding: EdgeInsets.only(bottom: ins.bottom + (up ? 130 : 96)), children: [
          Stack(children: [if (ys.isNotEmpty) _section(ys[0], 0, hs[0], heroH, top, act), head]),
          for (int i = 1; i < ys.length; i++) _section(ys[i], i, hs[i], heroH, 0, act),
          if (st.upOk > 0) Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: Reveal(child: Panel(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Container(width: 26, height: 26, decoration: const BoxDecoration(color: kSun, shape: BoxShape.circle), child: const Icon(Icons.check_rounded, size: 17, color: kInk)), const SizedBox(width: 10), Expanded(child: Padding(padding: const EdgeInsets.only(top: 2), child: Text(st.upMsg, style: tx(15, w: 700, color: kPaper))))]),
            const SizedBox(height: 8),
            Text('התמונות המקוריות נשמרות בענן פרטי של Google (Cloud Storage) תחת החשבון שלכם. רק אתם רואים אותן, והן נמחקות אוטומטית אחרי 14 יום.', style: tx(13, color: kPaper.withValues(alpha: 0.66), h: 1.45)),
            const SizedBox(height: 14),
            BrandButton('צפו באלבום באפליקציה', icon: Icons.photo_library_rounded, ghost: true, onTap: () => st.setTab(1)),
          ])))),
        ])),
        // Pinned: a short scrim under the header and chips (it deepens once the feed scrolls, so rails passing under the chips stay quiet), the year chips, a scrim under the actions, the upload line, the actions.
        Positioned(top: 0, left: 0, right: 0, height: top + 36, child: ValueListenableBuilder<double>(valueListenable: px, builder: (_, v, __) { final k = (v / 240).clamp(0.0, 1.0); return fade([0.62 + 0.3 * k, 0.45 + 0.43 * k, 0], const [0, 0.62, 1]); })),
        Positioned(top: ins.top + 2, left: 0, right: 0, height: 40, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
          Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill('כל השנים', glass: true, selected: st.fYear == null, onTap: () { st.fYear = null; st.notifyListeners(); })),
          for (final y in allYs) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Pill('$y', glass: true, selected: st.fYear == y, onTap: () { st.fYear = y; st.notifyListeners(); })),
        ])),
        Positioned(bottom: 0, left: 0, right: 0, height: ins.bottom + (up ? 150 : 112), child: KeyedSubtree(key: const ValueKey('res-fade'), child: fade(const [0, 0.92, 0.96], const [0, 0.4, 1]))),
        if (up) Positioned(left: 20, right: 20, bottom: ins.bottom + 70, child: Text(st.upMsg, maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(13, w: 500, color: kPaper.withValues(alpha: 0.82)))),
        Positioned(left: 16, right: 16, bottom: ins.bottom + 8, child: Row(children: [Expanded(child: BrandButton(st.upOk > 0 ? 'העלו שוב' : 'העלו את הנבחרות', icon: Icons.cloud_upload_rounded, onTap: st.busy ? null : (st.token == null ? _askSignin : st.uploadPicks))), const SizedBox(width: 8), BrandButton('מחדש', ghost: true, onTap: st.restart)])),
      ]));
    });
  }

  /// People row on a frosted strip over the first photo. When the picks were ranked from a chosen set ([AppState.picksFiltered]) and the filter is on: their faces and "החליפו";
  /// otherwise "ללא סינון לפי אנשים", and with at least two shown people "בחרו אנשים".
  Widget _personRow() => ClipRRect(borderRadius: BorderRadius.circular(20), child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: Container(
      constraints: const BoxConstraints(minHeight: 46), padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 4), decoration: BoxDecoration(color: kInk.withValues(alpha: 0.32), border: Border.all(color: kPaper.withValues(alpha: 0.14)), borderRadius: BorderRadius.circular(20)),
      child: Builder(builder: (_) { final ch = st.usePeople && st.picksFiltered ? _chosen() : const <Person>[]; return Row(children: [
        if (ch.isEmpty) Expanded(child: Text('ללא סינון לפי אנשים', maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(13, w: 500, color: kPaper.withValues(alpha: 0.86))))
        else ...[
          Text('מסוננות לפי', maxLines: 1, style: tx(13, w: 500, color: kPaper.withValues(alpha: 0.86))),
          const SizedBox(width: 8),
          Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: _faceRow(ch, _countPeople(ch.length), key: const ValueKey('people-row'), size: 24))),
        ],
        if (st.peopleReady && (ch.isNotEmpty || st.people.shown().length >= 2)) TextButton(onPressed: st.busy ? null : st.openPeople, style: TextButton.styleFrom(foregroundColor: kSun), child: Text(ch.isNotEmpty ? 'החליפו' : 'בחרו אנשים', style: tx(13, w: 700))),
      ]); }))));

  /// With the people filter on and photos of the chosen years not analysed yet: how many were, and "סרקו עוד". Hidden while busy or while a job exists ([AppState.startScan] would refuse).
  Widget _scanMoreRow() => Padding(padding: const EdgeInsets.only(top: 8), child: Container(key: const ValueKey('more-row'), padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 4), constraints: const BoxConstraints(minHeight: 46), decoration: BoxDecoration(color: kInk.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(16)),
      child: Row(children: [const Icon(Icons.image_search_rounded, size: 18, color: kSun), const SizedBox(width: 8), Expanded(child: Text('נסרקו ${st.scannedCount} מתוך ${st.scanTotal} תמונות', maxLines: 2, overflow: TextOverflow.ellipsis, style: tx(13.5, w: 600, color: kPaper))),
        TextButton(onPressed: st.scanMore, style: TextButton.styleFrom(foregroundColor: kSun), child: Text('סרקו עוד', style: tx(13, w: 700)))])));

  /// One year of the feed, [h] tall. [lead] is extra photo height above the hero (the first section runs up under the header, chips and person row). Ken Burns runs only while [act] points at this section.
  Widget _section(int y, int si, double h, double heroH, double lead, ValueListenable<int> act) {
    final ps = st.results[y]!; final mut = kPaper.withValues(alpha: 0.62);
    if (ps.isEmpty) return SizedBox(height: h, child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 30), child: Align(alignment: AlignmentDirectional.bottomStart, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Rise('$y', style: dx(72, color: kPaper.withValues(alpha: 0.38), h: 1)),
      const SizedBox(height: 8),
      Text('לא נמצאו התאמות בשנה הזו', style: tx(14.5, color: mut)),
    ]))));
    final p = ps.first;
    return SizedBox(height: h, child: Stack(children: [
      Positioned(top: 0, left: 0, right: 0, height: lead + heroH, child: GestureDetector(onTap: () => _why(p, y), child: Stack(key: ValueKey('hero-$y'), fit: StackFit.expand, children: [
        ColoredBox(color: kInk, child: ValueListenableBuilder<int>(valueListenable: act, child: Image.memory(_heroes[p] ?? p.thumb, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => Image.memory(p.thumb, fit: BoxFit.cover)),
            builder: (_, a, ch) => KenBurns(key: ValueKey('kb-$y'), active: a == si, child: ch!))),
        const Scrim(from: 0.36),
      ]))),
      PositionedDirectional(start: 20, end: 20, bottom: _kRail + _kGap + 14, child: IgnorePointer(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (si == 0) Padding(padding: const EdgeInsets.only(bottom: 8), child: ClipRRect(borderRadius: BorderRadius.circular(99), child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10), child: Container(padding: const EdgeInsets.fromLTRB(11, 6, 11, 6), color: kPaper.withValues(alpha: 0.18), child: Text('הנבחרות שלכם', style: tx(12, w: 600, color: kPaper, h: 1)))))),
        Rise('$y', style: dx(92, color: kPaper, h: 1)),
        const SizedBox(height: 2),
        Row(children: [
          Text(ps.length == 1 ? 'רגע אחד' : '${ps.length} רגעים', style: tx(15, w: 600, color: kPaper.withValues(alpha: 0.92))),
          if (si == 0) ...[Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Container(width: 4, height: 4, decoration: BoxDecoration(color: kSun, shape: BoxShape.circle))), Flexible(child: Text('לחצו לפירוט הציון', maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(13, color: mut)))],
        ]),
      ]))),
      Positioned(top: lead + heroH - _kOver, left: 0, right: 0, height: _kRail, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 20), clipBehavior: Clip.none, children: [for (int i = 0; i < ps.length; i++) _pickCard(ps[i], y, i)])),
    ]));
  }

  /// Rail card 108x138, radius 20: score pill, cloud mark once uploaded, the year's top pick outlined in sun; caption on one line below. The photo is the Hero into "למה נבחרה".
  Widget _pickCard(Pick p, int y, int i) => Reveal(i: i, dy: 0.04, child: Padding(padding: const EdgeInsetsDirectional.only(end: 10), child: SizedBox(width: 108, child: Pressable(onTap: () => _why(p, y), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: 108, height: 138, decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), boxShadow: [BoxShadow(color: kInk.withValues(alpha: 0.85), blurRadius: 26, spreadRadius: -12, offset: const Offset(0, 14))]), child: Stack(fit: StackFit.expand, children: [
          Hero(tag: p, child: ClipRRect(borderRadius: BorderRadius.circular(20), child: Image.memory(p.thumb, fit: BoxFit.cover, gaplessPlayback: true))),
          if (i == 0) IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: kSun, width: 3)))),
          if (p.obj != null) PositionedDirectional(top: 7, end: 7, child: Container(padding: const EdgeInsets.all(4), decoration: BoxDecoration(color: kInk.withValues(alpha: 0.6), shape: BoxShape.circle), child: const Icon(Icons.cloud_done_rounded, size: 14, color: kPaper))),
          PositionedDirectional(bottom: 7, start: 7, child: ScoreBadge(p.score)),
        ])),
        const SizedBox(height: 6),
        // Flexible: at large text scales the caption is clipped inside the fixed rail height instead of overflowing it.
        Flexible(child: Text(p.r.caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx(12.5, w: 600, color: kPaper.withValues(alpha: 0.86)))),
      ])))));
}

/// Scroll of the results feed: maps the offset to the section that sits at 40% of the viewport ([heights] are the sections' fixed heights) and hands it to [builder], so only that section's Ken Burns runs; [px] is the raw offset.
/// A new feed (another year filter) gets a new state, which starts at the first section.
class _Feed extends StatefulWidget { final List<double> heights; final Widget Function(ValueListenable<int> act, ValueListenable<double> px) builder; const _Feed({super.key, required this.heights, required this.builder}); @override State<_Feed> createState() => _FeedState(); }
class _FeedState extends State<_Feed> {
  final ValueNotifier<int> act = ValueNotifier(0); final ValueNotifier<double> px = ValueNotifier(0);
  @override void dispose() { act.dispose(); px.dispose(); super.dispose(); }
  bool _on(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final f = n.metrics.pixels + n.metrics.viewportDimension * 0.4; double acc = 0; int a = 0;
    for (int i = 0; i < widget.heights.length; i++) { a = i; acc += widget.heights[i]; if (f < acc) break; }
    act.value = a; px.value = n.metrics.pixels; return false;
  }
  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(onNotification: _on, child: widget.builder(act, px));
}

/// Score bar of the reason screen: fills from empty to [v] (0-1) over 650ms with [kOut], starting 250ms + 60ms x [i] after it appears. Full at once under reduced motion.
class _Fill extends StatefulWidget { final double v; final Color color; final int i; const _Fill({required this.v, required this.color, required this.i}); @override State<_Fill> createState() => _FillState(); }
class _FillState extends State<_Fill> with SingleTickerProviderStateMixin {
  late final int d = 250 + 60 * widget.i; late final AnimationController c = AnimationController(vsync: this, duration: Duration(milliseconds: 650 + d));
  late final Animation<double> a = CurvedAnimation(parent: c, curve: Interval(d / (650 + d), 1, curve: kOut)); bool started = false;
  @override void didChangeDependencies() { super.didChangeDependencies(); if (reduceMotion(context)) { c.value = 1; started = true; } else if (!started) { started = true; c.forward(); } }
  @override void dispose() { c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: a, builder: (_, __) => ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: widget.v * a.value, minHeight: 8, color: widget.color, backgroundColor: kInk.withValues(alpha: 0.08))));
}

/// Slow vertical float of ±6px, back and forth (6-8s per leg, phase staggered by [i]). Holds still at rest position under reduced motion.
/// Scan backdrop: year covers swapped every 4s by a Timer and a one-off cross-fade (the incoming cover fades in over the outgoing one), so nothing animates between swaps.
/// Plain ink with no covers; one cover or reduced motion: no timer, the first cover stays.
class _Backdrop extends StatefulWidget { final List<MapEntry<int, Uint8List>> covers; const _Backdrop({super.key, required this.covers}); @override State<_Backdrop> createState() => _BackdropState(); }
class _BackdropState extends State<_Backdrop> {
  Timer? _t; int _i = 0;
  void _sync() { final run = widget.covers.length > 1 && !reduceMotion(context); if (run && _t == null) { _t = Timer.periodic(const Duration(seconds: 4), (_) { if (mounted) setState(() => _i++); }); } else if (!run) { _t?.cancel(); _t = null; } }
  @override void didChangeDependencies() { super.didChangeDependencies(); _sync(); }
  @override void didUpdateWidget(_Backdrop old) { super.didUpdateWidget(old); _sync(); }
  @override void dispose() { _t?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    if (widget.covers.isEmpty) return const ColoredBox(color: kInk, child: SizedBox.expand());
    final e = widget.covers[_i % widget.covers.length], k = ValueKey('bg-${e.key}');
    return ColoredBox(color: kInk, child: AnimatedSwitcher(duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 1200), switchInCurve: Curves.easeInOut,
        layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, if (cur != null) cur]), transitionBuilder: (w, a) => w.key == k ? FadeTransition(opacity: a, child: w) : w,
        child: Image.memory(e.value, key: k, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const SizedBox.expand())));
  }
}

/// One face of the faces grid: a round crop with a hairline; a tap pops a sun ring and a tick with the spring curve, then [onTap] runs in the same tap.
class _Drift extends StatefulWidget { final int i; final Widget child; const _Drift({required this.i, required this.child}); @override State<_Drift> createState() => _DriftState(); }
class _DriftState extends State<_Drift> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: Duration(milliseconds: 6000 + widget.i * 650));
  @override void didChangeDependencies() { super.didChangeDependencies(); if (reduceMotion(context)) { c..stop()..value = 0.5; } else if (!c.isAnimating) { c.value = (widget.i * 0.29) % 1; c.repeat(reverse: true); } }
  @override void dispose() { c.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => AnimatedBuilder(animation: c, child: widget.child, builder: (_, ch) => Transform.translate(offset: Offset(0, (Curves.easeInOut.transform(c.value) - 0.5) * 12), child: ch));
}

/// Highlighter stroke behind a headline word: sweeps in from the start edge after the word has risen.
class _Mark extends StatefulWidget { final int i; const _Mark({this.i = 0}); @override State<_Mark> createState() => _MarkState(); }
class _MarkState extends State<_Mark> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(milliseconds: 500)); bool started = false;
  @override void didChangeDependencies() { super.didChangeDependencies(); if (reduceMotion(context)) { c.value = 1; started = true; return; } if (!started) { started = true; Future.delayed(Duration(milliseconds: 55 * widget.i.clamp(0, 8) + 200), () { if (mounted) c.forward(); }); } }
  @override void dispose() { c.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => AnimatedBuilder(animation: c, builder: (_, __) => FractionallySizedBox(alignment: AlignmentDirectional.centerStart, widthFactor: kOut.transform(c.value), heightFactor: 1, child: const DecoratedBox(decoration: BoxDecoration(color: kSun, borderRadius: BorderRadius.all(Radius.circular(4))))));
}

/// Flat palette landscapes for the login collage and the cover fallback (no photos, no emoji, no gradients).
/// 0 low sun over the sea, 1 meadow, 2 night with a crescent, 3 dunes, 4 year-cover fallback (sun2 sky, sun position follows [seed]).
class _Scene extends CustomPainter {
  final int kind; final int seed;
  const _Scene(this.kind, {this.seed = 0});
  @override
  void paint(Canvas cv, Size s) {
    final w = s.width, h = s.height; Paint f(Color c) => Paint()..color = c..isAntiAlias = true;
    Path hill(double y0, double ya, double yb, double y1) => Path()..moveTo(0, h * y0)..cubicTo(w * 0.3, h * ya, w * 0.6, h * yb, w, h * y1)..lineTo(w, h)..lineTo(0, h)..close();
    void sky(Color c) => cv.drawRect(Offset.zero & s, f(c));
    switch (kind) {
      case 0:
        sky(kSun2); final hz = h * 0.64;
        cv.drawCircle(Offset(w * 0.6, hz - w * 0.02), w * 0.2, f(kSunDeep));
        cv.drawPath(Path()..moveTo(0, hz)..lineTo(0, h * 0.5)..quadraticBezierTo(w * 0.16, h * 0.47, w * 0.34, hz)..close(), f(kMut));
        cv.drawRect(Rect.fromLTRB(0, hz, w, h), f(kInk));
        for (int k = 0; k < 4; k++) { final y = hz + h * (0.05 + k * 0.07), hw = w * (0.17 - k * 0.035); cv.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(w * 0.6 - hw, y, w * 0.6 + hw, y + h * 0.022), const Radius.circular(9)), f(kSunDeep.withValues(alpha: 0.9 - k * 0.18))); }
      case 1:
        sky(kCream); cv.drawCircle(Offset(w * 0.3, h * 0.27), w * 0.14, f(kSun));
        cv.drawPath(hill(0.58, 0.46, 0.66, 0.52), f(Color.alphaBlend(kOk.withValues(alpha: 0.5), kCream)));
        cv.drawPath(hill(0.8, 0.62, 0.7, 0.66), f(kOk));
      case 2:
        sky(kInk); final m = Offset(w * 0.66, h * 0.3), r = w * 0.15;
        cv.drawCircle(m, r, f(kSun2)); cv.drawCircle(m + Offset(-r * 0.5, -r * 0.22), r * 0.88, f(kInk));
        for (final p in const [Offset(.2, .18), Offset(.38, .1), Offset(.14, .4), Offset(.86, .5), Offset(.48, .34)]) { cv.drawCircle(Offset(w * p.dx, h * p.dy), w * 0.012, f(kPaper.withValues(alpha: 0.8))); }
        cv.drawPath(hill(0.68, 0.54, 0.74, 0.6), f(kMut));
        cv.drawPath(hill(0.86, 0.74, 0.8, 0.78), f(Color.alphaBlend(kInk.withValues(alpha: 0.45), kMut)));
      case 3:
        sky(kSunDeep); cv.drawCircle(Offset(w * 0.46, h * 0.4), w * 0.17, f(kSun2));
        cv.drawPath(hill(0.66, 0.5, 0.7, 0.56), f(kSun));
        cv.drawPath(hill(0.76, 0.86, 0.62, 0.72), f(kBad));
      default:
        sky(kSun2); cv.drawCircle(Offset(w * (0.3 + (seed % 4) * 0.13), h * 0.4), w * 0.17, f(kSunDeep));
        cv.drawPath(hill(0.74, 0.56, 0.8, 0.66), f(kInk.withValues(alpha: 0.88)));
    }
  }
  @override
  bool shouldRepaint(_Scene o) => o.kind != kind || o.seed != seed;
}
