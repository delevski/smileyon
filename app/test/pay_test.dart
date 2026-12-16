import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smileyon_app/main.dart';
import 'demo.dart';

// Demo data only: fictional token, object names and pay URLs.
const kId = 'abababababababababab', kMsg = 'לא הצלחנו לפתוח את דף התשלום, נסו שוב';

/// The real AppState and its real payment logic; the three server calls and the browser are scripted.
class PayState extends AppState {
  PayState() { ready = true; token = 'demo-token'; cart.addAll(['u/demo/a.jpg', 'u/demo/b.jpg']); payOn = true; payPrice = 149; payWait = Duration.zero; }
  ({bool on, num price})? info = (on: true, price: 149);
  ({int code, String? id, String? url}) startReply = (code: 200, id: kId, url: 'https://pay.test/s/S1');
  final List<({int code, String? st})> statusReplies = [];
  final List<Uri> opened = []; bool openOk = true; bool openThrows = false;
  int infoCalls = 0, startCalls = 0, statusCalls = 0; List<String>? sent; Completer<void>? hold; Future<void> Function()? onStatus;
  @override Future<({bool on, num price})?> payInfoCall() async { infoCalls++; return info; }
  @override Future<({int code, String? id, String? url})> payStartCall(String t, List<String> photos) async { startCalls++; sent = photos; final h = hold; if (h != null) await h.future; return startReply; }
  @override Future<({int code, String? st})> payStatusCall(String t, String id) async { statusCalls++; final f = onStatus; if (f != null) await f(); return statusReplies.isEmpty ? (code: 0, st: null) : statusReplies.removeAt(0); }
  int clock = 1000000; @override int nowMs() => clock;
  Uri? first; @override Future<Uri?> initialLink() async => first;
  @override Future<bool> openUrl(Uri u) async { if (openThrows) throw Exception('demo'); opened.add(u); return openOk; }
}

Future<SharedPreferences> _sp() => SharedPreferences.getInstance();
({int code, String? st}) _r(int c, [String? s]) => (code: c, st: s);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('startPay sends the cart, saves the order and opens the page', () async {
    final st = PayState(); await st.startPay();
    expect(st.sent!.toSet(), st.cart); expect(st.opened, [Uri.parse('https://pay.test/s/S1')]);
    expect(st.payId, kId); expect((await _sp()).getString('payId'), kId); expect(st.paySt, 'pending'); expect(st.payBusy, isFalse);
  });

  test('startPay twice at once makes one session', () async {
    final st = PayState(); st.hold = Completer(); final a = st.startPay(), b = st.startPay(); st.hold!.complete(); await a; await b;
    expect(st.startCalls, 1);
  });

  test('startPay does nothing signed out, with an empty cart or with payment off', () async {
    var st = PayState()..token = null; await st.startPay(); expect(st.startCalls, 0);
    st = PayState()..cart.clear(); await st.startPay(); expect(st.startCalls, 0);
    st = PayState()..payOn = false; await st.startPay(); expect(st.startCalls, 0);
  });

  test('startPay failures show the message and save nothing', () async {
    for (final c in [0, 400, 502]) { final st = PayState()..startReply = (code: c, id: null, url: null); await st.startPay(); expect(st.payMsg, kMsg); expect(st.payId, isNull); expect(st.opened, isEmpty); expect(st.payBusy, isFalse); }
    var st = PayState()..startReply = (code: 429, id: null, url: null); await st.startPay(); expect(st.payMsg, 'יותר מדי ניסיונות היום, נסו שוב מחר');
    st = PayState()..startReply = (code: 503, id: null, url: null); await st.startPay(); expect(st.payOn, isFalse);
    st = PayState()..openOk = false; await st.startPay(); expect(st.payMsg, kMsg); expect(st.payId, kId);
    st = PayState()..openThrows = true; await st.startPay(); expect(st.payMsg, kMsg); expect(st.payId, kId); expect(st.payBusy, isFalse);
  });

  test('startPay clears an old saved paid state', () async {
    SharedPreferences.setMockInitialValues({'paySt': 'paid'}); final st = PayState()..paySt = 'paid'; await st.startPay();
    expect(st.paySt, 'pending'); expect((await _sp()).getString('paySt'), isNull);
  });

  test('checkPay: paid is saved', () async {
    final st = PayState()..payId = kId; st.statusReplies.addAll([_r(200, 'pending'), _r(200, 'paid')]); await st.checkPay();
    expect(st.paySt, 'paid'); expect((await _sp()).getString('paySt'), 'paid'); expect(st.statusCalls, 2);
  });

  test('checkPay: review is saved', () async {
    final st = PayState()..payId = kId; st.statusReplies.add(_r(200, 'review')); await st.checkPay();
    expect(st.paySt, 'review'); expect((await _sp()).getString('paySt'), 'review');
  });

  test('checkPay: still pending after 4 tries', () async {
    final st = PayState()..payId = kId; st.statusReplies.addAll([for (int i = 0; i < 4; i++) _r(200, 'pending')]); await st.checkPay();
    expect(st.paySt, 'pending'); expect(st.statusCalls, 4); expect(st.payId, kId);
  });

  test('checkPay: no network keeps the order', () async {
    final st = PayState()..payId = kId; st.statusReplies.addAll([for (int i = 0; i < 4; i++) _r(0)]); await st.checkPay();
    expect(st.paySt, 'pending'); expect(st.payId, kId); expect(st.statusCalls, 4);
  });

  test('checkPay: 404 drops the saved order', () async {
    SharedPreferences.setMockInitialValues({'payId': kId, 'paySt': 'pending'}); final st = PayState()..payId = kId..paySt = 'pending'; st.statusReplies.add(_r(404)); await st.checkPay();
    final sp = await _sp(); expect(st.payId, isNull); expect(st.paySt, ''); expect(sp.containsKey('payId'), isFalse); expect(sp.containsKey('paySt'), isFalse); expect(st.statusCalls, 1);
  });

  test('checkPay: 401 drops the saved order', () async {
    final st = PayState()..payId = kId; st.statusReplies.add(_r(401)); await st.checkPay(); expect(st.payId, isNull); expect(st.paySt, '');
  });

  test('checkPay: a second check while one runs does nothing', () async {
    final st = PayState()..payId = kId; final h = Completer<void>(); st.onStatus = () => h.future; st.statusReplies.add(_r(200, 'paid'));
    final a = st.checkPay(); await st.checkPay(); h.complete(); await a; expect(st.statusCalls, 1);
  });

  test('checkPay: a logout during the wait writes nothing', () async {
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId}); final st = PayState()..payId = kId;
    st.onStatus = () => st.logout(); st.statusReplies.addAll([_r(200, 'paid'), _r(200, 'paid')]); await st.checkPay();
    final sp = await _sp(); expect(st.payId, isNull); expect(st.paySt, ''); expect(sp.containsKey('paySt'), isFalse); expect(sp.containsKey('payId'), isFalse);
  });

  test('pay link opens the cart and checks', () async {
    final st = PayState()..payId = kId; st.statusReplies.add(_r(200, 'paid'));
    await st.onLink(Uri.parse('smileyon://auth/pay?o=cdcdcdcdcdcdcdcdcdcd'));
    expect(st.tab, 3); expect(st.paySt, 'paid'); expect(st.token, 'demo-token');
  });

  test('cancel link with a pending order shows cancel', () async {
    final st = PayState()..payId = kId; st.statusReplies.addAll([for (int i = 0; i < 4; i++) _r(200, 'pending')]);
    await st.onLink(Uri.parse('smileyon://auth/pay?o=$kId&c=1')); expect(st.paySt, 'cancel'); expect(st.payId, kId);
  });

  test('pay link without a saved order does nothing', () async {
    final st = PayState(); await st.onLink(Uri.parse('smileyon://auth/pay?o=$kId')); expect(st.statusCalls, 0); expect(st.token, 'demo-token');
  });

  test('sign-in link still works', () async {
    final st = PayState()..all = [demoShot(0, 2024)]; await st.onLink(Uri.parse('smileyon://auth?t=demo2')); expect(st.token, 'demo2');
  });

  test('a saved pending order is checked at start', () async {
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId, 'payAt': 1000000}); final st = PayState(); st.statusReplies.add(_r(200, 'paid'));
    await st.prepare(); await Future.delayed(Duration.zero); await Future.delayed(Duration.zero);
    expect(st.payId, kId); expect(st.statusCalls, greaterThanOrEqualTo(1)); expect(st.infoCalls, 1);
  });

  test('a saved paid order is not checked at start', () async {
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId, 'paySt': 'paid'}); final st = PayState(); await st.prepare(); await Future.delayed(Duration.zero);
    expect(st.paySt, 'paid'); expect(st.statusCalls, 0);
  });

  test('loadPay: a failure leaves payment off', () async {
    final st = PayState()..info = null; await st.loadPay(); expect(st.payOn, isFalse);
    st.info = (on: true, price: 149.9); await st.loadPay(); expect(st.payOn, isTrue); expect(st.payPrice, 149.9);
  });

  test('resuming with a pending order checks it', () async {
    final st = PayState()..payId = kId..paySt = 'pending'..payAt = 1000000; st.statusReplies.add(_r(200, 'paid'));
    st.onLifecycle(AppLifecycleState.resumed); await Future.delayed(Duration.zero); await Future.delayed(Duration.zero);
    expect(st.paySt, 'paid'); expect(st.held, isFalse);
  });

  test('logout clears the payment', () async {
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId, 'paySt': 'paid'}); final st = PayState()..payId = kId..paySt = 'paid'..payMsg = 'x'; await st.logout();
    final sp = await _sp(); expect(st.payId, isNull); expect(st.paySt, ''); expect(st.payMsg, ''); expect(sp.containsKey('payId'), isFalse); expect(sp.containsKey('paySt'), isFalse);
  });

  test('payPriceText and payNo', () {
    final st = PayState(); st.payPrice = 149; expect(st.payPriceText, '149'); st.payPrice = 149.0; expect(st.payPriceText, '149'); st.payPrice = 149.9; expect(st.payPriceText, '149.90');
    expect(st.payNo(kId), 'ABABABAB');
  });

  // ---- fixes from the review of the payment state ----
  test('cold start through the cancel link ends as cancel', () async {
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId, 'payAt': 1000000}); final st = PayState(); st.first = Uri.parse('smileyon://auth/pay?o=$kId&c=1');
    st.statusReplies.addAll([for (int i = 0; i < 8; i++) _r(200, 'pending')]); await st.prepare(); await Future.delayed(const Duration(milliseconds: 20));
    expect(st.paySt, 'cancel'); expect(st.payId, kId);
  });

  test('cold start with a pay link does not wait for the check', () async {
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId, 'payAt': 1000000}); final st = PayState(); st.first = Uri.parse('smileyon://auth/pay?o=$kId&c=1');
    final h = Completer<void>(); st.onStatus = () => h.future; st.statusReplies.addAll([for (int i = 0; i < 8; i++) _r(200, 'pending')]);
    var done = false; final f = st.prepare().then((_) => done = true); await Future.delayed(const Duration(milliseconds: 20));
    expect(done, isTrue); expect(st.tab, 3); expect(st.statusCalls, 1); expect(st.paySt, isNot('cancel'));
    h.complete(); await f; await Future.delayed(const Duration(milliseconds: 20)); expect(st.paySt, 'cancel');
  });

  test('payAt: saved by startPay, 23 h old is checked, 25 h old is dropped, none is dropped', () async {
    final s0 = PayState(); await s0.startPay(); expect((await _sp()).getInt('payAt'), 1000000);
    const h = 3600000;
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId, 'payAt': 1000000}); var st = PayState()..clock = 1000000 + 23 * h; st.statusReplies.add(_r(200, 'paid'));
    await st.prepare(); await Future.delayed(Duration.zero); await Future.delayed(Duration.zero); expect(st.statusCalls, 1); expect(st.payId, kId);
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId, 'payAt': 1000000}); st = PayState()..clock = 1000000 + 25 * h;
    await st.prepare(); await Future.delayed(Duration.zero); await Future.delayed(Duration.zero);
    var sp = await _sp(); expect(st.statusCalls, 0); expect(st.payId, isNull); expect(st.paySt, ''); expect(sp.containsKey('payId'), isFalse); expect(sp.containsKey('payAt'), isFalse);
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId}); st = PayState();
    await st.prepare(); await Future.delayed(Duration.zero); await Future.delayed(Duration.zero); expect(st.statusCalls, 0); expect(st.payId, isNull);
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId, 'paySt': 'paid'}); st = PayState()..clock = 1000000 + 99 * h; await st.prepare(); expect(st.payId, kId); expect(st.paySt, 'paid');
    SharedPreferences.setMockInitialValues({'payId': kId, 'payAt': 1000000}); st = PayState()..payId = kId..paySt = 'pending'..payAt = 1000000..clock = 1000000 + 25 * h;
    st.onLifecycle(AppLifecycleState.resumed); await Future.delayed(Duration.zero); await Future.delayed(Duration.zero); expect(st.statusCalls, 0); expect(st.payId, isNull);
  });

  test('a cancel link during a running check keeps its flag', () async {
    final st = PayState()..payId = kId; final h = Completer<void>(); var n = 0; st.onStatus = () async { if (n++ == 0) await h.future; };
    st.statusReplies.addAll([for (int i = 0; i < 4; i++) _r(200, 'pending')]); final a = st.checkPay(); await Future.delayed(Duration.zero);
    await st.checkPay(cancelled: true); h.complete(); await a; expect(st.paySt, 'cancel');
  });

  test('startPay saves nothing and opens nothing when the account changed during the call', () async {
    final st = PayState(); st.hold = Completer(); final a = st.startPay(); await Future.delayed(Duration.zero); st.token = 'other-token'; st.hold!.complete(); await a;
    expect(st.payId, isNull); expect(st.opened, isEmpty); expect((await _sp()).getString('payId'), isNull); expect(st.payBusy, isFalse);
  });

  test('opening the cart tab asks for the payment info again only while it is off', () async {
    final st = PayState()..payOn = false; st.setTab(3); st.setTab(3); await Future.delayed(Duration.zero); await Future.delayed(Duration.zero);
    expect(st.infoCalls, 1); expect(st.payOn, isTrue); st.setTab(3); await Future.delayed(Duration.zero); expect(st.infoCalls, 1);
    final off = PayState()..payOn = false..info = null; off.setTab(3); await Future.delayed(Duration.zero); await Future.delayed(Duration.zero); expect(off.infoCalls, 1);
  });

  // ---- the cart screen ----
  Future<void> cartOf(WidgetTester t, PayState st) async { phoneView(t); st..stage = Stage.results..tab = 3; await t.pumpWidget(host(st, reduce: true)); await t.pumpAndSettle(); }

  testWidgets('cart button shows the price and starts the payment', (t) async {
    final st = PayState(); await cartOf(t, st); expect(find.text('המשך להזמנה · 149 ₪'), findsOneWidget);
    expect(find.textContaining('בקרוב'), findsNothing); expect(find.textContaining('עוד לא מחוברים'), findsNothing);
    await t.tap(find.byKey(const ValueKey('pay-go'))); await t.pumpAndSettle(); expect(st.startCalls, 1);
  });

  testWidgets('cart button is disabled signed out, with an empty cart, off, or busy', (t) async {
    for (final f in <void Function(PayState)>[(s) => s.token = null, (s) => s.cart.clear(), (s) => s.payBusy = true]) {
      final st = PayState(); f(st); await cartOf(t, st); await t.tap(find.byKey(const ValueKey('pay-go')), warnIfMissed: false); await t.pumpAndSettle(); expect(st.startCalls, 0);
    }
    final st = PayState()..payOn = false; await cartOf(t, st); expect(find.text('התשלום לא זמין כרגע'), findsOneWidget); expect(find.text('המשך להזמנה'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('pay-go'))); await t.pumpAndSettle(); expect(st.startCalls, 0);
  });

  testWidgets('status card texts', (t) async {
    final st = PayState()..payId = kId..paySt = 'paid'; await cartOf(t, st); expect(find.text('התשלום התקבל. מספר הזמנה: ABABABAB'), findsOneWidget);
    st.paySt = 'review'; st.notifyListeners(); await t.pumpAndSettle(); expect(find.text('התשלום התקבל ונבדק אצלנו. מספר הזמנה: ABABABAB'), findsOneWidget);
    st.paySt = 'cancel'; st.notifyListeners(); await t.pumpAndSettle(); expect(find.text('התשלום לא הושלם'), findsOneWidget);
    st.paySt = 'pending'; st.notifyListeners(); await t.pumpAndSettle(); expect(find.text('התשלום בבדיקה'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('pay-again'))); await t.pumpAndSettle(); expect(st.statusCalls, greaterThanOrEqualTo(1));
    st.paySt = ''; st.notifyListeners(); await t.pumpAndSettle(); expect(find.byKey(const ValueKey('pay-card')), findsNothing);
  });

  testWidgets('a second order after a paid one asks first', (t) async {
    final st = PayState()..payId = kId..paySt = 'paid'; await cartOf(t, st);
    await t.tap(find.byKey(const ValueKey('pay-go'))); await t.pumpAndSettle(); expect(find.text('כבר שילמתם על הזמנה. להזמין ספר נוסף?'), findsOneWidget);
    await t.tap(find.text('ביטול')); await t.pumpAndSettle(); expect(st.startCalls, 0);
    await t.tap(find.byKey(const ValueKey('pay-go'))); await t.pumpAndSettle(); await t.tap(find.text('כן')); await t.pumpAndSettle(); expect(st.startCalls, 1);
  });

  testWidgets('a failure message is shown', (t) async {
    final st = PayState()..payMsg = kMsg; await cartOf(t, st); expect(find.text(kMsg), findsOneWidget);
  });

  testWidgets('no overflow at 390 px with the card, the message and the button', (t) async {
    final st = PayState()..payId = kId..paySt = 'review'..payMsg = kMsg; await cartOf(t, st); expect(t.takeException(), isNull);
    st.paySt = 'pending'; st.notifyListeners(); await t.pumpAndSettle(); expect(t.takeException(), isNull);
  });
}
