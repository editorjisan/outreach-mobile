import 'dart:ui' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Phone notifications: replies (high priority) and sent emails (quiet).
class Notify {
  static final FlutterLocalNotificationsPlugin _p = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  static const engineChannel = AndroidNotificationChannel(
    'oa_engine_live',
    'Background engine',
    description: 'The always-on sender (keeps running so emails go out while your Mac is off)',
    importance: Importance.defaultImportance,
    playSound: false,
    enableVibration: false,
    showBadge: false,
  );
  static const replyChannel = AndroidNotificationChannel('oa_replies', 'Replies',
      description: 'Someone replied — their follow-ups were stopped', importance: Importance.max);
  static const sentChannel = AndroidNotificationChannel('oa_sent', 'Sent emails', description: 'Each outreach email sent by Phone or Mac', importance: Importance.defaultImportance);

  static Future<void> init() async {
    if (_ready) return;
    await _p.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
    final android = _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(engineChannel);
    await android?.createNotificationChannel(replyChannel);
    await android?.createNotificationChannel(sentChannel);
    _ready = true;
  }

  static Future<void> reply(String who, String snippet) async {
    await init();
    await _p.show(
      id: who.hashCode & 0x7fffffff,
      title: '🔥 $who replied',
      body: snippet.isEmpty ? 'Their remaining follow-ups were stopped.' : snippet,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(replyChannel.id, replyChannel.name,
            channelDescription: replyChannel.description, importance: Importance.max, priority: Priority.max, color: const Color(0xFFFD6339)),
      ),
    );
  }

  static Future<void> sent(String who, String subject, int step, {bool test = false, String? via}) async {
    await init();
    final viaTag = (via != null && via.isNotEmpty) ? ' · via $via' : '';
    final nid = (DateTime.now().millisecondsSinceEpoch ^ who.hashCode ^ step) & 0x7fffffff;
    await _p.show(
      id: nid,
      title: '${test ? '🧪 Test — ' : '📤 '}${step == 0 ? 'First email' : 'Follow-up $step'} → $who$viaTag',
      body: subject.isEmpty ? 'Outreach email sent' : subject,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(sentChannel.id, sentChannel.name, channelDescription: sentChannel.description, color: const Color(0xFFFD6339)),
      ),
    );
  }
}

