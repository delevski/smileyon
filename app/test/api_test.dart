import 'package:flutter_test/flutter_test.dart';
import 'package:smileyon_app/api.dart';

// Demo data only: fictional agent rows.
void main() {
  test('rows without a numeric index are skipped, never mapped to photo 0', () {
    final r = RankRow.parseRows([
      {'i': 1, 'score': 80, 'faces': 1, 'eyes': 70, 'caption': 'כיתוב הדגמה'},
      {'score': 99},
      {'i': '0', 'score': 98},
      {'i': null, 'score': 97},
      'junk',
      {'i': 2.0, 'score': 60},
    ]);
    expect(r.map((x) => x.i), [1, 2]); expect(r.first.score, 80); expect(r.first.eyes, 70); expect(r.first.smile, isNull);
  });
}
