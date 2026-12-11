import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'prefs.dart';

const String kDeviceId = 'android_worker_primary';
const String kAppVersion = '3.7.0';
const int kAppBuild = 49;
const String kBucket = 'email-attachments';

class SupaError implements Exception {
  final int status;
  final String message;
  SupaError(this.status, this.message);
  bool get schemaMissing => RegExp(r'PGRST20\d|does not exist|Could not find the (function|table)|schema cache').hasMatch(message);
  @override
  String toString() => 'Supabase $status: $message';
}

/// Plain REST client for Supabase (PostgREST + Storage) — same calls the Mac makes.
class Supa {
  final String url;
  final String key;
  Supa(this.url, this.key);

  static Supa? of(AppConfig c) => c.cloudReady ? Supa(c.url.replaceAll(RegExp(r'/+$'), ''), c.key) : null;

  Map<String, String> _h([String? prefer]) => {
        'apikey': key,
        'Authorization': 'Bearer $key',
        'Content-Type': 'application/json',
        if (prefer != null) 'Prefer': prefer,
      };

  Future<dynamic> _send(String method, String path, {Object? body, String? prefer, Duration timeout = const Duration(seconds: 20)}) async {
    final uri = Uri.parse('$url/rest/v1/$path');
    final req = http.Request(method, uri)..headers.addAll(_h(prefer));
    if (body != null) req.body = jsonEncode(body);
    // The timeout must cover the body too, not just the headers, or a stalled download hangs forever.
    final res = await req.send().then(http.Response.fromStream).timeout(timeout + const Duration(seconds: 10));
    if (res.statusCode >= 300) throw SupaError(res.statusCode, res.body.length > 300 ? res.body.substring(0, 300) : res.body);
    if (res.body.isEmpty) return null;
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  Future<List<Map<String, dynamic>>> select(String table, String query) async {
    final r = await _send('GET', '$table?$query');
    return (r as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> upsert(String table, List<Map<String, dynamic>> rows, {String onConflict = 'id'}) =>
      _send('POST', '$table?on_conflict=$onConflict', body: rows, prefer: 'resolution=merge-duplicates,return=minimal');

  Future<void> insert(String table, List<Map<String, dynamic>> rows) => _send('POST', table, body: rows, prefer: 'return=minimal');

  Future<void> patch(String table, String filter, Map<String, dynamic> values) =>
      _send('PATCH', '$table?$filter', body: values, prefer: 'return=minimal');

  Future<dynamic> rpc(String fn, Map<String, dynamic> args) => _send('POST', 'rpc/$fn', body: args);

  String publicFileUrl(String objectPath) =>
      '$url/storage/v1/object/public/$kBucket/${objectPath.split('/').map(Uri.encodeComponent).join('/')}';

  Future<Uint8List?> download(String objectPath) async {
    try {
      final r = await http.get(Uri.parse(publicFileUrl(objectPath))).timeout(const Duration(seconds: 60));
      return r.statusCode == 200 ? r.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> upload(String objectPath, Uint8List bytes, String contentType) async {
    final r = await http
        .post(Uri.parse('$url/storage/v1/object/$kBucket/${objectPath.split('/').map(Uri.encodeComponent).join('/')}'),
            headers: {'apikey': key, 'Authorization': 'Bearer $key', 'Content-Type': contentType, 'x-upsert': 'true'}, body: bytes)
        .timeout(const Duration(seconds: 120));
    if (r.statusCode >= 300) throw SupaError(r.statusCode, r.body);
  }
}

String nowIso() => DateTime.now().toUtc().toIso8601String();
String? isoOrNull(dynamic v) {
  if (v == null || v.toString().isEmpty) return null;
  final d = DateTime.tryParse(v.toString());
  return d?.toUtc().toIso8601String();
}

/// Random UUID v4 (no extra package needed).
String uuid4() {
  final r = List<int>.generate(16, (_) => _rng.nextInt(256));
  r[6] = (r[6] & 0x0f) | 0x40;
  r[8] = (r[8] & 0x3f) | 0x80;
  final h = r.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

final Random _rng = Random.secure();
