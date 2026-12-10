import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smileyon_app/book.dart';
import 'package:smileyon_app/main.dart';
import 'demo.dart';

// Demo data only: fictional object names, captions and painted demo photos.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Demo state on the book tab; the first album photos are tied to the 2024 demo picks, so they carry an agent caption.
  DemoState book() { final st = demo(Stage.results, tab: 2); for (int i = 0; i < 3; i++) { st.results[2024]![i].obj = st.album[i]; } return st; }

  group('stored captions', () {
    test('caps round-trip through save and load', () async {
      final a = BookCfg()..caps['u/demo/1.jpg'] = 'כיתוב הדגמה'; await a.save();
      final b = BookCfg(); await b.load(); expect(b.caps, {'u/demo/1.jpg': 'כיתוב הדגמה'});
    });
    test('corrupt b_caps loads as empty, other settings still load', () async {
      for (final bad in ['{oops', '[1,2]', '{"a":5}', '"x"', '']) {
        SharedPreferences.setMockInitialValues({'b_caps': bad, 'b_title': 'ספר הדגמה'});
        final b = BookCfg(); await b.load(); expect(b.caps, isEmpty, reason: bad); expect(b.title, 'ספר הדגמה');
      }
    });
    test('captionFor: customer text wins, null restores the agent caption, empty stays empty', () async {
      final st = book(), o = st.album[0]; final agent = st.agentCaption(o);
      expect(agent, 'צחוק של בוקר'); expect(st.captionFor(o), agent);
      await st.setCaption(o, '  טקסט של הלקוח  '); expect(st.captionFor(o), 'טקסט של הלקוח');
      await st.setCaption(o, ''); expect(st.captionFor(o), '');
      await st.setCaption(o, null); expect(st.captionFor(o), agent);
    });
    test('a saved caption survives a restart', () async {
      final st = book(), o = st.album[0]; await st.setCaption(o, 'טקסט של הלקוח');
      final b = BookCfg(); await b.load(); expect(b.caps[o], 'טקסט של הלקוח');
    });
    test('setCaption notifies', () async {
      final st = book(); int n = 0; st.addListener(() => n++); await st.setCaption(st.album[0], 'א'); expect(n, greaterThan(0));
    });
    test('logout clears the customer captions', () async {
      final st = AppState()..token = 'demo-token'; await st.setCaption('demo/photo_0.jpg', 'טקסט של הלקוח');
      await st.logout(); expect(st.book.caps, isEmpty);
      final b = BookCfg(); await b.load(); expect(b.caps, isEmpty);
    });
  });
}
