import 'dart:async';
import 'dart:ui';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'engine.dart';
import 'notify.dart';
import 'prefs.dart';

/// Always-on Android foreground service (type dataSync) that starts again after a reboot.
/// Battery: one light cycle every 75 s (heartbeat + queue check), IMAP every 10 minutes.
@pragma('vm:entry-point')
class BgService {
  static const int notificationId = 7331;
  static const Duration cycleEvery = Duration(seconds: 75);

  static Future<void> configure() async {
    await Notify.init();
    final service = FlutterBackgroundService();
    await service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: bgServiceOnStart,
        autoStart: true,
        autoStartOnBoot: true,
        isForegroundMode: true,
        notificationChannelId: Notify.engineChannel.id,
        initialNotificationTitle: 'Editor Jisan Outreach',
        initialNotificationContent: 'Starting the 24/7 engine…',
        foregroundServiceNotificationId: notificationId,
        foregroundServiceTypes: [AndroidForegroundType.dataSync],
      ),
      iosConfiguration: IosConfiguration(autoStart: false, onForeground: bgServiceOnStart),
    );
  }

  static Future<bool> isRunning() => FlutterBackgroundService().isRunning();

  static Future<void> ensureRunning() async {
    final s = FlutterBackgroundService();
    if (!await s.isRunning()) await s.startService();
  }

  /// Ask the running service to do a cycle right now (e.g. after "Sync now" / new campaign).
  static void kick({bool imap = false}) => FlutterBackgroundService().invoke('kick', {'imap': imap});

  // Phone-maker settings (Autostart / App info) — needed on Xiaomi, Vivo, Oppo, Realme, Samsung…
  static const _ch = MethodChannel('oa/keepalive');
  static Future<String> brand() async {
    try {
      return (await _ch.invokeMethod<String>('brand')) ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> openAutostart() async {
    try {
      await _ch.invokeMethod('openAutostart');
    } catch (_) {}
  }

  static Future<void> openAppInfo() async {
    try {
      await _ch.invokeMethod('openAppInfo');
    } catch (_) {}
  }

  static Future<bool> exactAlarmOk() async {
    try {
      return (await _ch.invokeMethod<bool>('exactAlarmOk')) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> openExactAlarm() async {
    try {
      await _ch.invokeMethod('openExactAlarm');
    } catch (_) {}
  }

  static Future<String> diagEvents() async {
    try {
      return (await _ch.invokeMethod<String>('diagEvents')) ?? '';
    } catch (_) {
      return '';
    }
  }
}

/// Entry point of the background isolate (top-level so release builds can find it).
@pragma('vm:entry-point')
Future<void> bgServiceOnStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  // ignore: avoid_print
  print('[OA engine] background isolate started');
  try {
    await Notify.init().timeout(const Duration(seconds: 5));
  } catch (_) {}

  service.on('stop').listen((_) => service.stopSelf());

  Future<void> run({bool imap = false}) async {
    final note = await Engine.cycle(forceImap: imap);
    // ignore: avoid_print
    print('[OA engine] $note');
    if (note == 'busy') return;
    final st = await EngineState.read();
    final sender = st['activeSender'];
    final timeNow = DateTime.now();
    final hh = timeNow.hour % 12 == 0 ? 12 : timeNow.hour % 12;
    final mm = timeNow.minute.toString().padLeft(2, '0');
    final ampm = timeNow.hour >= 12 ? 'PM' : 'AM';
    final timeStr = '$hh:$mm $ampm';
    final title = st['online'] == true
        ? (sender == 'android' ? '🟢 Phone sending · $timeStr' : sender == 'mac' ? '🟢 Synced · Mac sending · $timeStr' : '🟢 Synced · $timeStr')
        : '🔴 Offline · $timeStr';
    if (service is AndroidServiceInstance) {
      service.setForegroundNotificationInfo(title: title, content: note);
    }
    service.invoke('update', {'note': note, 'at': DateTime.now().toIso8601String()});
  }

  Future<void> safeRun({bool imap = false}) async {
    try {
      await run(imap: imap);
    } catch (e) {
      // ignore: avoid_print
      print('[OA engine] cycle crashed: $e');
    }
  }

  service.on('kick').listen((e) async {
    // A wake-up from a frozen state (XOS Hiber) only lasts ~5 s: report "online" first, then do the full cycle.
    if (e?['quick'] == true) {
      try {
        await Engine.quickHeartbeat().timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    await safeRun(imap: e?['imap'] == true);
  });
  // Start the timer first, so one bad first cycle can never stop all later ones.
  Timer.periodic(BgService.cycleEvery, (_) => safeRun());
  await safeRun();
}
