import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/bg_service.dart';
import '../core/data.dart';
import '../core/prefs.dart';

/// App-wide state for the UI: latest cloud snapshot + engine status. Refreshes every 30 s.
class AppModel extends ChangeNotifier {
  Snapshot snap = Snapshot.empty();
  Map<String, dynamic> engine = {};
  AppConfig cfg = AppConfig();
  bool loading = false;
  bool serviceRunning = false;
  bool batteryOptimizedOk = true;
  bool exactAlarmOk = true;
  String diagEvents = '';
  String themeMode = 'system'; // 'system' | 'light' | 'dark'
  Timer? _timer;
  StreamSubscription? _sub;

  Future<void> start() async {
    try {
      final p = await SharedPreferences.getInstance();
      themeMode = p.getString('oa_theme_mode') ?? 'system';
      notifyListeners();
    } catch (_) {}
    await refresh();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh(quiet: true));
    _sub = FlutterBackgroundService().on('update').listen((_) => refresh(quiet: true));
  }

  Future<void> setThemeMode(String mode) async {
    themeMode = mode;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('oa_theme_mode', mode);
    } catch (_) {}
  }

  Future<void> refresh({bool quiet = false}) async {
    if (loading) return;
    loading = true;
    if (!quiet) notifyListeners();
    try {
      cfg = await AppConfig.load();
      snap = await Repo.load();
      engine = await EngineState.read();
      serviceRunning = await BgService.isRunning();
      batteryOptimizedOk = await Permission.ignoreBatteryOptimizations.isGranted;
      exactAlarmOk = await BgService.exactAlarmOk();
      diagEvents = await BgService.diagEvents();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// green = synced, orange = working, red = offline / setup needed, grey = not connected
  ({Color color, String label, String sub}) syncState() {
    if (!cfg.cloudReady || snap.error == 'not_configured') return (color: CupertinoColors.systemGrey, label: 'Not connected', sub: 'Settings → Paste setup code');
    if (snap.error == 'schema_missing') return (color: const Color(0xFFFF3B30), label: 'Cloud needs setup', sub: 'Run the SQL once in Supabase');
    if (snap.error == 'offline') return (color: const Color(0xFFFF3B30), label: 'Offline', sub: 'Showing the last saved copy');
    if (loading) return (color: const Color(0xFFFD6339), label: 'Syncing…', sub: 'Talking to the cloud');
    final s = DateTime.now().difference(snap.fetchedAt).inSeconds;
    return (color: const Color(0xFF10B981), label: 'Synced', sub: s < 60 ? 'just now' : '${s ~/ 60} min ago');
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}

class ModelScope extends InheritedNotifier<AppModel> {
  const ModelScope({super.key, required AppModel model, required super.child}) : super(notifier: model);
  static AppModel of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<ModelScope>()!.notifier!;
}
