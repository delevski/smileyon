import 'dart:async';
import 'package:flutter/widgets.dart' show AppLifecycleState;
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
  @override Future<bool> openUrl(Uri u) async { if (openThrows) throw Exception('demo'); opened.add(u); return openOk; }
}

Future<SharedPreferences> _sp() => SharedPreferences.getInstance();
({int code, String? st}) _r(int c, [String? s]) => (code: c, st: s);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
    SharedPreferences.setMockInitialValues({'token': 'demo-token', 'payId': kId}); final st = PayState(); st.statusReplies.add(_r(200, 'paid'));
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
    final st = PayState()..payId = kId..paySt = 'pending'; st.statusReplies.add(_r(200, 'paid'));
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
}
