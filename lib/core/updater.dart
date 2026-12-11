import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'supa.dart';

const String kOtaManifestUrl =
    'https://raw.githubusercontent.com/editorjisan/outreach-mobile/main/update_manifest.json';

class OtaManifest {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final String releaseNotes;

  const OtaManifest({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.releaseNotes,
  });

  bool get hasUpdate => versionCode > kAppBuild;

  static OtaManifest? fromJson(Map<String, dynamic> j) {
    final vc = int.tryParse((j['versionCode'] ?? '0').toString()) ?? 0;
    final vn = (j['versionName'] ?? '').toString().trim();
    final url = (j['apkUrl'] ?? '').toString().trim();
    if (vc <= 0 || url.isEmpty) return null;
    return OtaManifest(
      versionCode: vc,
      versionName: vn.isNotEmpty ? vn : 'v$vc',
      apkUrl: url,
      releaseNotes: (j['releaseNotes'] ?? '').toString().trim(),
    );
  }
}

class OtaUpdater {
  static const MethodChannel _ch = MethodChannel('oa/keepalive');

  static Future<OtaManifest?> checkForUpdate() async {
    final uri = Uri.parse('$kOtaManifestUrl?t=${DateTime.now().millisecondsSinceEpoch}');
    final res = await http.get(uri).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Manifest HTTP ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return OtaManifest.fromJson(data);
  }

  static Future<void> downloadAndInstall(
    OtaManifest manifest, {
    void Function(double progress)? onProgress,
  }) async {
    final cacheDir = (await _ch.invokeMethod<String>('cacheDir')) ?? '';
    if (cacheDir.isEmpty) throw Exception('Could not access cache folder');

    final apkPath = '$cacheDir/outreach-update-${manifest.versionCode}.apk';
    final file = File(apkPath);
    if (await file.exists()) await file.delete();

    final req = http.Request('GET', Uri.parse(manifest.apkUrl));
    final streamed = await req.send().timeout(const Duration(seconds: 30));
    if (streamed.statusCode != 200) {
      throw Exception('APK download HTTP ${streamed.statusCode}');
    }

    final total = streamed.contentLength ?? 0;
    var received = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0 && onProgress != null) {
          onProgress((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (onProgress != null) onProgress(1.0);
    await _ch.invokeMethod('installApk', {'path': apkPath});
  }
}
