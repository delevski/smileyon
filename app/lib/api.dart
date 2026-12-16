import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

const String kBase = 'https://smileyon-702159901876.us-central1.run.app';

class RankRow {
  final int i, score, match, faces;
  final int? smile, eyes; // null = the agent did not return it
  final String scene, caption, reason;
  RankRow(this.i, this.score, this.match, this.faces, this.smile, this.eyes, this.scene, this.caption, this.reason);
  static RankRow fromJson(Map o) {
    int n(dynamic v) => (v is num) ? v.toInt() : 0; int? q(dynamic v) => (v is num) ? v.toInt() : null;
    return RankRow(n(o['i']), n(o['score']), n(o['match']), n(o['faces']), q(o['smile']), q(o['eyes']), '${o['scene'] ?? ''}', '${o['caption'] ?? ''}', '${o['reason'] ?? ''}');
  }
  /// Agent rows; a row that is not an object or has no numeric "i" is skipped (it cannot be tied to a photo).
  static List<RankRow> parseRows(List arr) => [for (final o in arr) if (o is Map && o['i'] is num) RankRow.fromJson(o)];
}

class Api {
  /// Same guarded Gemini selection agent as the web app. Returns (httpStatus, rows).
  /// No reference face is ever sent: people are recognised on the device only.
  static Future<(int, List<RankRow>)> rank(List<Uint8List> images, String prompt) async {
    final body = <String, dynamic>{
      'images': images.map(base64Encode).toList(),
      'prompt': prompt,
      'lang': 'he',
      'person': false,
    };
    final r = await http.post(Uri.parse('$kBase/api/rank'), headers: {'content-type': 'application/json'}, body: jsonEncode(body)).timeout(const Duration(seconds: 90));
    if (r.statusCode != 200) return (r.statusCode, <RankRow>[]);
    return (200, RankRow.parseRows(jsonDecode(r.body)['results'] as List));
  }

  static Future<List<String>> list(String token) async {
    try { final r = await http.get(Uri.parse('$kBase/api/up/list'), headers: {'authorization': 'Bearer $token'}).timeout(const Duration(seconds: 25)); if (r.statusCode != 200) return []; return ((jsonDecode(r.body)['items'] as List).map((e) => '${e['o']}')).toList(); } catch (_) { return []; }
  }
  static Future<Uint8List?> get(String token, String obj) async {
    try { final r = await http.get(Uri.parse('$kBase/api/up/get?img=1&o=${Uri.encodeQueryComponent(obj)}'), headers: {'authorization': 'Bearer $token'}).timeout(const Duration(seconds: 60)); return r.statusCode == 200 ? r.bodyBytes : null; } catch (_) { return null; }
  }
  static Future<String?> handoff(String token) async {
    try { final r = await http.post(Uri.parse('$kBase/api/handoff'), headers: {'authorization': 'Bearer $token'}).timeout(const Duration(seconds: 20)); if (r.statusCode != 200) return null; return jsonDecode(r.body)['url'] as String?; } catch (_) { return null; }
  }

  // Z-Credit hosted checkout. The app never sends an amount: only the cart's object names; the server prices the order. Each call catches every error (code 0 = no answer).
  static Future<({bool on, num price})?> payInfo() async {
    try { final r = await http.get(Uri.parse('$kBase/api/pay/info')).timeout(const Duration(seconds: 20)); if (r.statusCode != 200) return null; final j = jsonDecode(r.body); if (j is! Map || j['on'] is! bool || j['price'] is! num) return null; return (on: j['on'] as bool, price: j['price'] as num); } catch (_) { return null; }
  }
  static Future<({int code, String? id, String? url})> payStart(String token, List<String> photos) async {
    try { final r = await http.post(Uri.parse('$kBase/api/pay/start'), headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'}, body: jsonEncode({'photos': photos})).timeout(const Duration(seconds: 20)); if (r.statusCode != 200) return (code: r.statusCode, id: null, url: null); final j = jsonDecode(r.body); return (code: 200, id: j is Map ? j['id'] as String? : null, url: j is Map ? j['url'] as String? : null); } catch (_) { return (code: 0, id: null, url: null); }
  }
  static Future<({int code, String? st})> payStatus(String token, String id) async {
    try { final r = await http.get(Uri.parse('$kBase/api/pay/status?o=${Uri.encodeQueryComponent(id)}'), headers: {'authorization': 'Bearer $token'}).timeout(const Duration(seconds: 20)); if (r.statusCode != 200) return (code: r.statusCode, st: null); final j = jsonDecode(r.body); return (code: 200, st: j is Map ? j['st'] as String? : null); } catch (_) { return (code: 0, st: null); }
  }

  /// Resumable chunked upload of the original to the private bucket (server opens the session). Returns object name or null.
  static Future<String?> upload(File f, String name, String token, void Function(double) onProg) async {
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final size = await f.length();
      final s = await http.post(Uri.parse('$kBase/api/up/start'), headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'}, body: jsonEncode({'name': name, 'size': size}));
      if (s.statusCode != 200) return null;
      final j = jsonDecode(s.body); final session = j['uri'] as String; final obj = j['obj'] as String;
      const ch = 4 * 1024 * 1024; final raf = await f.open(); int off = 0;
      try {
        while (off < size) {
          final n = (size - off) < ch ? (size - off) : ch; await raf.setPosition(off); final bytes = await raf.read(n); bool ok = false;
          for (int a = 0; a < 4 && !ok; a++) {
            try {
              final rq = await hc.putUrl(Uri.parse(session)); rq.followRedirects = false;
              rq.headers.set('Content-Range', 'bytes $off-${off + n - 1}/$size'); rq.contentLength = n; rq.add(bytes);
              final rs = await rq.close(); await rs.drain(); final c = rs.statusCode;
              if (c == 308 || c == 200 || c == 201) ok = true;
            } catch (_) {}
            if (!ok) await Future.delayed(Duration(milliseconds: 600 * (a + 1)));
          }
          if (!ok) return null; off += n; onProg(off / size);
        }
      } finally { await raf.close(); }
      return obj;
    } catch (_) { return null; } finally { hc.close(); }
  }
}
