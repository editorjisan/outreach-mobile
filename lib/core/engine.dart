// The 24/7 sender that runs inside the Android foreground service.
// Same behaviour as the Mac worker (src/workers/schedulerWorker.js):
//  * only sends when the cloud says the phone is the active sender (Worker Mode + Mac heartbeat)
//  * claim_step() before every send → the Mac and the phone can never send the same email twice
//  * reply check (IMAP) every 10 minutes and right before any follow-up
//  * recipient-local 9:00–11:30 window, weekends/holidays, daily limits, random 3–7 min gap
//  * after a send: thread chain + replan of later follow-ups + push notification
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:math';
import 'package:battery_plus/battery_plus.dart';
import 'package:enough_mail/enough_mail.dart';
import 'mailer.dart';
import 'notify.dart';
import 'planner.dart';
import 'prefs.dart';
import 'supa.dart';

class Engine {
  static bool _busy = false;
  static DateTime? _busySince;

  /// A whole cycle may never take longer than this. A half-dead mobile socket used to hang one
  /// SMTP/IMAP/HTTP call forever, which left _busy = true and every later cycle returned "busy":
  /// the engine looked alive but never sent anything again until the app was restarted.
  static const Duration maxCycle = Duration(minutes: 4);

  /// Loads the shared settings (safe keys) that the Mac pushes to Supabase.
  static Future<Map<String, dynamic>> loadSettings(Supa supa) async {
    final rows = await supa.select('settings', 'select=key,value');
    final out = <String, dynamic>{};
    for (final r in rows) {
      try {
        out[r['key']] = jsonDecode(r['value']);
      } catch (_) {}
    }
    await EngineState.setCache('settings', jsonEncode(out));
    return out;
  }

  static Future<void> heartbeat(Supa supa, {String status = 'online', String note = '', bool isSender = false}) async {
    int level = 100;
    bool charging = false;
    try {
      final b = Battery();
      level = await b.batteryLevel.timeout(const Duration(seconds: 3));
      final st = await b.batteryState.timeout(const Duration(seconds: 3));
      charging = st == BatteryState.charging || st == BatteryState.full;
    } catch (_) {}
    await supa.upsert('device_heartbeats', [
      {
        'device_id': kDeviceId,
        'device_name': 'Android phone',
        'platform': 'android',
        'battery_level': level,
        'is_charging': charging,
        'network_type': 'mobile/wifi',
        'last_heartbeat': nowIso(),
        'app_version': kAppVersion,
        'status': status,
        'is_sender': isSender,
        'note': note.length > 200 ? note.substring(0, 200) : note,
      }
    ], onConflict: 'device_id');
    await _uploadDiag(supa, level, charging);
    await _uploadPushToken(supa);
  }

  static String _sentToken = '';

  /// Firebase push token → cloud (settings "androidFcmToken"), so the cloud timer can wake this phone.
  static Future<void> _uploadPushToken(Supa supa) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final t = p.getString('fcm_token') ?? '';
      if (t.isEmpty || t == _sentToken) return;
      await supa.upsert('settings', [
        {'key': 'androidFcmToken', 'value': jsonEncode(t), 'updated_at': nowIso(), 'updated_by': kDeviceId}
      ], onConflict: 'key');
      _sentToken = t;
    } catch (_) {}
  }

  /// Fast "I'm alive" report (one small request) for the few seconds the phone lets a frozen app run.
  static Future<void> quickHeartbeat() async {
    final cfg = await AppConfig.load();
    final supa = Supa.of(cfg);
    if (supa == null) return;
    final st = await EngineState.read();
    await heartbeat(supa, note: (st['note'] ?? '').toString(), isSender: st['activeSender'] == 'android');
  }

  static String _lastDiag = '';
  static DateTime _lastDiagAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Health report for the Mac (cloud setting "androidDiag"): guardian installed?, battery limits, restarts.
  static Future<void> _uploadDiag(Supa supa, int level, bool charging) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final raw = p.getString('oa_native_diag') ?? '{}';
      final d = Map<String, dynamic>.from(jsonDecode(raw));
      final key = jsonEncode({...d, 'at': null});
      if (key == _lastDiag && DateTime.now().difference(_lastDiagAt) < const Duration(minutes: 15)) return;
      d['appVersion'] = kAppVersion;
      d['battery'] = level;
      d['charging'] = charging;
      d['uploadedAt'] = nowIso();
      await supa.upsert('settings', [
        {'key': 'androidDiag', 'value': jsonEncode(d), 'updated_at': nowIso(), 'updated_by': kDeviceId}
      ], onConflict: 'key');
      _lastDiag = key;
      _lastDiagAt = DateTime.now();
    } catch (_) {}
  }

  /// One full cycle. Returns a short human note (also stored for the UI + notification).
  static Future<String> cycle({bool forceImap = false}) async {
    if (_busy) {
      final since = _busySince;
      if (since != null && DateTime.now().difference(since) < maxCycle + const Duration(seconds: 30)) return 'busy';
      // ignore: avoid_print
      print('[OA engine] previous cycle stuck since $since — starting a fresh one');
    }
    _busy = true;
    final startedAt = DateTime.now();
    _busySince = startedAt;
    try {
      return await _cycle(forceImap: forceImap).timeout(maxCycle, onTimeout: () async {
        const n = 'Network was stuck — cycle reset, retrying';
        await EngineState.merge({'note': n});
        return n;
      });
    } finally {
      // Only the newest cycle may clear the flag.
      if (_busySince == startedAt) {
        _busy = false;
        _busySince = null;
      }
    }
  }

  static Future<String> _cycle({bool forceImap = false}) async {
    // ignore: avoid_print
    print('[OA engine] cycle start');
    String note = '';
    try {
      await Geo.init();
      final cfg = await AppConfig.load();
      final supa = Supa.of(cfg);
      if (supa == null) {
        note = 'Cloud not connected — open Settings and paste the setup code from your Mac';
        await EngineState.merge({'note': note, 'online': false, 'lastCycleAt': nowIso()});
        return note;
      }
      final st = await EngineState.read();
      String sender;
      Map<String, dynamic> settings;
      try {
        await heartbeat(supa, note: (st['note'] ?? '').toString(), isSender: st['activeSender'] == 'android');
        settings = await loadSettings(supa);
        sender = (await supa.rpc('active_sender', {})).toString();
      } on SupaError catch (e) {
        note = e.schemaMissing ? 'Cloud tables missing — run supabase_schema.sql in Supabase once' : 'Cloud error: ${e.message}';
        await EngineState.merge({'note': note, 'online': false, 'lastCycleAt': nowIso()});
        return note;
      } catch (e) {
        note = 'Offline — will retry (${e.runtimeType})';
        await EngineState.merge({'note': note, 'online': false, 'lastCycleAt': nowIso()});
        return note;
      }
      await EngineState.merge({'online': true, 'activeSender': sender, 'lastCycleAt': nowIso(), 'workerMode': settings['workerMode'] ?? 'auto'});

      await _notifyRepliesFromCloud(supa);
      await _notifySendsFromCloud(supa, cfg);

      final iAmSender = sender == 'android';
      final lastImap = DateTime.tryParse((st['lastImapAt'] ?? '').toString());
      final imapDue = lastImap == null || DateTime.now().difference(lastImap).inMinutes >= 10;
      if (iAmSender && (forceImap || imapDue)) {
        await ImapChecker.run(cfg, supa);
      } else if (forceImap) {
        await ImapChecker.run(cfg, supa);
      }

      if (!iAmSender) {
        note = sender == 'mac' ? 'Standby — your Mac is sending. Synced ✓' : 'Standby — Worker Mode does not allow the phone to send';
        if (settings['workerMode'] == 'mac_only') note = 'Standby — Worker Mode is “Mac only”';
        return note;
      }
      if (!cfg.canSend && !cfg.testMode) return note = 'Phone is the sender, but no App Password is saved — Settings → Sender accounts';

      final pausedUntil = DateTime.tryParse((st['pausedUntil'] ?? '').toString());
      if (pausedUntil != null && pausedUntil.isAfter(DateTime.now())) return note = (st['pausedReason'] ?? 'Paused').toString();

      // Daily limits (counts every device's sends — send_logs is shared)
      final today = dateKey(DateTime.now());
      final logsToday = await supa.select('send_logs', 'select=step_number&sent_date_local=eq.$today');
      final total = PlanContext(DateTime.now(), settings);
      final sentTotal = logsToday.length;
      if (sentTotal >= total.capTotal) return note = 'Today\'s limit is full ($sentTotal/${total.capTotal}). Waiting for tomorrow.';

      // Random human gap between two emails
      var nextAllowed = DateTime.tryParse((st['nextAllowedAt'] ?? '').toString());
      if (nextAllowed == null) {
        final last = await supa.select('send_logs', 'select=sent_at&order=sent_at.desc&limit=1');
        final lastMs = last.isNotEmpty ? DateTime.parse(last.first['sent_at']).millisecondsSinceEpoch : 0;
        nextAllowed = DateTime.fromMillisecondsSinceEpoch(lastMs + humanJitterSeconds(_n(settings['jitterMinMinutes'], 3), _n(settings['jitterMaxMinutes'], 7)) * 1000);
        await EngineState.merge({'nextAllowedAt': nextAllowed.toUtc().toIso8601String()});
      }
      if (DateTime.now().isBefore(nextAllowed)) {
        return note = 'Resting ${nextAllowed.difference(DateTime.now()).inSeconds}s before the next email (random human-like gap)';
      }

      var candidates = await _dueSteps(supa);
      if (candidates.any((c) => (c['step_number'] ?? 0) > 0)) {
        // Never send a follow-up without checking for a fresh reply first
        final li = DateTime.tryParse(((await EngineState.read())['lastImapAt'] ?? '').toString());
        if (li == null || DateTime.now().difference(li).inMinutes >= 8) {
          await ImapChecker.run(cfg, supa);
          candidates = await _dueSteps(supa);
        }
      }
      if (candidates.isEmpty) return note = 'Nothing due right now';

      final notes = <String>[];
      for (final step in candidates) {
        final r = await _executeStep(step, settings, cfg, supa, logsToday);
        if (r.sent) {
          final gap = humanJitterSeconds(_n(settings['jitterMinMinutes'], 3), _n(settings['jitterMaxMinutes'], 7));
          await EngineState.merge({'nextAllowedAt': DateTime.now().add(Duration(seconds: gap)).toUtc().toIso8601String(), 'lastSentAt': nowIso()});
          return note = r.note;
        }
        notes.add(r.note);
        if (r.stop) break;
      }
      return note = notes.isNotEmpty ? notes.first : 'Nothing due right now';
    } catch (e) {
      final t = e.toString().toLowerCase();
      const net = ['clientexception', 'socketexception', 'connection abort', 'connection reset', 'connection refused', 'failed host lookup', 'network is unreachable', 'timed out', 'timeoutexception', 'handshake'];
      if (net.any(t.contains)) {
        // Phone offline / Private DNS down — nothing is lost, the next tick simply tries again.
        return note = 'No internet right now — will retry automatically';
      }
      return note = 'Engine error: $e';
    } finally {
      if (note.isNotEmpty && note != 'busy') await EngineState.merge({'note': note});
    }
  }

  static num _n(dynamic v, num f) => v == null ? f : (num.tryParse(v.toString()) ?? f);

  /// Due steps whose campaign is active and that are the next unsent step of their thread.
  static Future<List<Map<String, dynamic>>> _dueSteps(Supa supa) async {
    final now = nowIso();
    final rows = await supa.select('sequence_steps',
        'select=*,campaigns!campaign_id!inner(status,deleted)&status=eq.scheduled&deleted=eq.false&scheduled_at=lte.$now&campaigns.status=eq.active&campaigns.deleted=eq.false&order=scheduled_at.asc&limit=30');
    if (rows.isEmpty) return rows;
    final campIds = rows.map((r) => r['campaign_id']).toSet().join(',');
    final pending = await supa.select('sequence_steps', 'select=campaign_id,step_number&campaign_id=in.($campIds)&deleted=eq.false&status=in.(scheduled,sending,queued)');
    final ok = rows.where((s) => !pending.any((p) => p['campaign_id'] == s['campaign_id'] && (p['step_number'] as int) < (s['step_number'] as int))).toList();
    ok.sort((a, b) {
      final fa = (a['step_number'] as int) > 0 ? 0 : 1;
      final fb = (b['step_number'] as int) > 0 ? 0 : 1;
      if (fa != fb) return fa - fb;
      return a['scheduled_at'].toString().compareTo(b['scheduled_at'].toString());
    });
    return ok.take(15).toList();
  }

  static Future<PlanContext> _ctx(Supa supa, Map<String, dynamic> settings, {Set<String> exclude = const {}}) async {
    final since = DateTime.now().toUtc().subtract(const Duration(hours: 40)).toIso8601String();
    final logs = await supa.select('send_logs', 'select=sent_at,step_number,sent_date_local&sent_at=gte.$since');
    final queue = await supa.select('sequence_steps',
        'select=id,step_number,scheduled_at,campaigns!campaign_id!inner(status)&status=eq.scheduled&deleted=eq.false&campaigns.status=eq.active');
    return PlanContext(DateTime.now().toUtc(), settings)..load(logs, queue, exclude: exclude);
  }

  static Future<void> _reschedule(Supa supa, Map<String, dynamic> step, Map<String, dynamic> camp, Map<String, dynamic> settings, {DateTime? notBefore}) async {
    final ctx = await _ctx(supa, settings, exclude: {step['id']});
    final slot = ctx.pickSlot(
        tzName: (camp['prospect_timezone'] ?? 'America/New_York').toString(),
        countryId: camp['prospect_country'],
        kind: (step['step_number'] ?? 0) == 0 ? 'new' : 'followup',
        notBefore: notBefore);
    await supa.patch('sequence_steps', 'id=eq.${step['id']}&status=eq.scheduled',
        {'scheduled_at': slot.iso, 'local_scheduled_display': slot.display, 'updated_at': nowIso(), 'updated_by': kDeviceId});
  }

  static Future<_Exec> _executeStep(Map<String, dynamic> step, Map<String, dynamic> settings, AppConfig cfg, Supa supa, List<Map<String, dynamic>> logsToday) async {
    final campRows = await supa.select('campaigns', 'id=eq.${step['campaign_id']}');
    if (campRows.isEmpty) return _Exec(false, 'Campaign missing');
    var camp = campRows.first;
    final stepNo = (step['step_number'] ?? 0) as int;
    final isNew = stepNo == 0;
    final who = (camp['prospect_name'] ?? '').toString().isNotEmpty ? camp['prospect_name'] : camp['prospect_email'];

    // Daily caps
    final ctx = PlanContext(DateTime.now(), settings);
    final newSent = logsToday.where((l) => (l['step_number'] ?? 0) == 0).length;
    final folSent = logsToday.length - newSent;
    String? cap;
    if (logsToday.length >= ctx.capTotal) {
      cap = 'Today\'s total limit is full (${logsToday.length}/${ctx.capTotal})';
    } else if (isNew && newSent >= ctx.capNew) {
      cap = 'Today\'s new-email limit is full ($newSent/${ctx.capNew})';
    } else if (!isNew && folSent >= ctx.capFollow) {
      cap = 'Today\'s follow-up limit is full ($folSent/${ctx.capFollow})';
    }
    if (cap != null) {
      final now = DateTime.now();
      await _reschedule(supa, step, camp, settings, notBefore: DateTime(now.year, now.month, now.day + 1).toUtc());
      return _Exec(false, '$cap — moved to the next day');
    }

    // Recipient's morning window (pinned custom times skip this, like on the Mac)
    if ((step['manual_time'] ?? 0) != 1) {
      final win = checkWindow(DateTime.now(), (camp['prospect_timezone'] ?? 'America/New_York').toString(), camp['prospect_country'], settings);
      if (!win.allowed) {
        await _reschedule(supa, step, camp, settings);
        return _Exec(false, '${win.reason} — moved to their next morning');
      }
    }

    // Master lock
    final claimed = await supa.rpc('claim_step', {'p_step_id': step['id'], 'p_device': kDeviceId});
    if (claimed != true) return _Exec(false, 'Another device has this email (or the person replied)', stop: false);

    // Freshest thread chain after the claim
    camp = (await supa.select('campaigns', 'id=eq.${step['campaign_id']}')).first;
    if (camp['status'] != 'active') {
      await supa.rpc('release_step', {'p_step_id': step['id'], 'p_device': kDeviceId});
      return _Exec(false, '$who is already ${camp['status']}');
    }

    SendResult res;
    try {
      res = await sendStep(campaign: camp, step: step, settings: settings, cfg: cfg, supa: supa);
    } catch (e) {
      await supa.rpc('release_step', {'p_step_id': step['id'], 'p_device': kDeviceId});
      final msg = e.toString();
      final isAuth = RegExp(r'535|auth|Username and Password|invalid credentials', caseSensitive: false).hasMatch(msg);
      if (isAuth) {
        await EngineState.merge({
          'pausedUntil': DateTime.now().add(const Duration(minutes: 30)).toUtc().toIso8601String(),
          'pausedReason': 'Gmail rejected the login. Check the App Password in Settings. Sending is paused for 30 minutes.'
        });
        return _Exec(false, 'Gmail rejected the login — paused 30 min', stop: true);
      }
      // Network drops (Android Doze socket abort / Wi-Fi blip) are temporary: retry in 5 min (up to 12 tries), same as Mac.
      final isNetwork = RegExp(
        r'connection (lost|abort|closed|reset)|errno\s*=\s*103|socketexception|timeoutexception|timed? ?out|handshake|broken pipe|network is unreachable|failed host lookup|econnreset|econnaborted|etimedout',
        caseSensitive: false,
      ).hasMatch(msg);
      final attempts = ((step['attempts'] ?? 0) as int) + 1;
      if (isNetwork && attempts < 12) {
        await supa.patch('sequence_steps', 'id=eq.${step['id']}&status=eq.scheduled', {
          'attempts': attempts,
          'error_message': msg,
          'scheduled_at': DateTime.now().add(const Duration(minutes: 5)).toUtc().toIso8601String(),
          'updated_at': nowIso(),
          'updated_by': kDeviceId
        });
        return _Exec(false, 'Network hiccup, will retry in 5 min: $msg');
      }
      if (attempts >= 3) {
        await supa.patch('sequence_steps', 'id=eq.${step['id']}',
            {'status': 'failed', 'attempts': attempts, 'error_message': msg, 'updated_at': nowIso(), 'updated_by': kDeviceId});
      } else {
        await supa.patch('sequence_steps', 'id=eq.${step['id']}&status=eq.scheduled', {
          'attempts': attempts,
          'error_message': msg,
          'scheduled_at': DateTime.now().add(Duration(minutes: attempts * 15)).toUtc().toIso8601String(),
          'updated_at': nowIso(),
          'updated_by': kDeviceId
        });
      }
      return _Exec(false, 'Send failed: $msg');
    }

    final sentAt = nowIso();
    await supa.patch('sequence_steps', 'id=eq.${step['id']}', {
      'status': 'sent',
      'sent_at': sentAt,
      'message_id': res.messageId,
      'in_reply_to': res.inReplyTo,
      'references_header': res.references,
      'subject': res.subject,
      'error_message': null,
      'sent_by': kDeviceId,
      'updated_at': sentAt,
      'updated_by': kDeviceId,
    });

    List<String> chain = [];
    try {
      chain = List<String>.from(jsonDecode((camp['references_chain'] ?? '[]').toString()));
    } catch (_) {}
    if (!chain.contains(res.messageId)) chain.add(res.messageId);
    final steps = await supa.select('sequence_steps', 'select=*&campaign_id=eq.${camp['id']}&deleted=eq.false');
    final remaining = steps.where((s) => ['scheduled', 'queued'].contains(s['status'])).length;
    await supa.rpc('oa_push_campaigns', {
      'p_rows': [
        {
          ...camp,
          'initial_message_id': (camp['initial_message_id'] ?? '').toString().isNotEmpty ? camp['initial_message_id'] : res.messageId,
          'references_chain': jsonEncode(chain),
          'current_step': max<int>((camp['current_step'] ?? 0) as int, stepNo),
          'status': remaining == 0 ? 'completed' : 'active',
          'updated_at': sentAt,
          'updated_by': kDeviceId,
        }..remove('server_updated_at')
      ]
    });
    final logId = uuid4();
    await supa.insert('send_logs', [
      {
        'id': logId,
        'campaign_id': camp['id'],
        'step_id': step['id'],
        'step_number': stepNo,
        'recipient_email': camp['prospect_email'],
        'subject': res.subject,
        'message_id': res.messageId,
        'in_reply_to': res.inReplyTo,
        'sender_account': res.fromEmail,
        'delivery_mode': res.mode,
        'sent_date_local': dateKey(DateTime.now()),
        'sent_at': sentAt,
        'device_id': kDeviceId,
      }
    ]);

    // Follow-ups now count from the day this email REALLY went out
    try {
      final sentSteps = steps.map((s) => s['id'] == step['id'] ? {...s, 'status': 'sent', 'sent_at': sentAt} : s).toList();
      final waitingIds = sentSteps.where((s) => s['status'] == 'scheduled').map((s) => s['id'] as String).toSet();
      final ctx2 = await _ctx(supa, settings, exclude: waitingIds);
      final moves = replanRemaining(campaign: camp, steps: sentSteps, ctx: ctx2);
      for (final e in moves.entries) {
        await supa.patch('sequence_steps', 'id=eq.${e.key}&status=eq.scheduled',
            {'scheduled_at': e.value.iso, 'local_scheduled_display': e.value.display, 'updated_at': nowIso(), 'updated_by': kDeviceId});
      }
    } catch (_) {}

    await EngineState.addToSet('oa_notified_sends', [logId]);
    if (cfg.notifyOnSend) {
      await Notify.sent(who.toString(), res.subject, stepNo, test: res.mode == 'test_mode', via: 'Phone');
    }
    return _Exec(true, '${res.mode == 'test_mode' ? 'Test mode: built (not sent)' : 'Sent'} ${isNew ? 'first email' : 'follow-up $stepNo'} to $who');
  }

  /// Replies found by the Mac (or this phone) → one push notification each.
  static Future<void> _notifyRepliesFromCloud(Supa supa) async {
    final since = DateTime.now().toUtc().subtract(const Duration(days: 7)).toIso8601String();
    final rows = await supa.select('campaigns', 'select=id,prospect_name,prospect_email,reply_snippet&status=eq.replied&deleted=eq.false&replied_at=gte.$since');
    final seen = await EngineState.stringSet('oa_notified_replies');
    final st = await EngineState.read();
    final firstRun = st['repliesPrimed'] != true;
    final fresh = rows.where((r) => !seen.contains(r['id'])).toList();
    if (!firstRun) {
      for (final r in fresh) {
        final who = (r['prospect_name'] ?? '').toString().isNotEmpty ? r['prospect_name'] : r['prospect_email'];
        await Notify.reply(who.toString(), (r['reply_snippet'] ?? '').toString());
      }
    }
    await EngineState.addToSet('oa_notified_replies', fresh.map((r) => r['id'] as String));
    if (firstRun) await EngineState.merge({'repliesPrimed': true});
  }

  /// Emails sent by the Mac → optional notification on the phone (toggled in Settings).
  static Future<void> _notifySendsFromCloud(Supa supa, AppConfig cfg) async {
    try {
      final since = DateTime.now().toUtc().subtract(const Duration(hours: 24)).toIso8601String();
      final rows = await supa.select(
        'send_logs',
        'select=id,recipient_email,subject,step_number,device_id,delivery_mode,sent_at&sent_at=gte.$since&order=sent_at.asc&limit=50',
      );
      final seen = await EngineState.stringSet('oa_notified_sends');
      final st = await EngineState.read();
      final firstRun = st['sendsPrimed'] != true;
      final fresh = rows.where((r) => !seen.contains(r['id'])).toList();
      if (!firstRun && cfg.notifyOnSend) {
        for (final r in fresh) {
          if (r['device_id'] == kDeviceId) continue; // phone already notified locally
          final who = (r['recipient_email'] ?? 'Prospect').toString();
          final subj = (r['subject'] ?? '').toString();
          final stepNo = int.tryParse('${r['step_number'] ?? 0}') ?? 0;
          final isTest = r['delivery_mode'] == 'test_mode';
          await Notify.sent(who, subj, stepNo, test: isTest, via: 'Mac');
        }
      }
      if (fresh.isNotEmpty) {
        await EngineState.addToSet('oa_notified_sends', fresh.map((r) => r['id'].toString()));
      }
      if (firstRun) await EngineState.merge({'sendsPrimed': true});
    } catch (_) {}
  }
}

class _Exec {
  final bool sent;
  final String note;
  final bool stop;
  _Exec(this.sent, this.note, {this.stop = false});
}

/// Port of src/services/imapService.js — replies stop follow-ups, bounces too.
class ImapChecker {
  static Future<String> run(AppConfig cfg, Supa supa) async {
    await EngineState.merge({'lastImapAt': nowIso()});
    final accounts = cfg.accounts.where((a) => a.pass.isNotEmpty).toList();
    if (accounts.isEmpty) return 'No mailbox password saved';
    final camps = await supa.select('campaigns',
        'select=id,prospect_email,prospect_name,initial_message_id,references_chain,status,created_at&status=in.(active,completed)&deleted=eq.false');
    if (camps.isEmpty) return 'No active people to watch';
    int replies = 0, bounces = 0;
    final errors = <String>[];
    final seenMailboxes = <String>{};
    for (final acc in accounts) {
      final imapHost = acc.effectiveImapHost;
      final imapUser = acc.effectiveSmtpUser;
      final mbKey = '${imapHost.toLowerCase()}|${imapUser.toLowerCase()}';
      if (!seenMailboxes.add(mbKey)) continue;
      final client = ImapClient(isLogEnabled: false);
      try {
        await client.connectToServer(imapHost, 993, isSecure: true, timeout: const Duration(seconds: 30));
        await client.login(imapUser, acc.pass).timeout(const Duration(seconds: 30));
        await client.selectInbox().timeout(const Duration(seconds: 30));
        final since = DateTime.now().subtract(const Duration(days: 14));
        const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
        final crit = 'SINCE ${since.day}-${months[since.month - 1]}-${since.year}';
        final search = await client.uidSearchMessages(searchCriteria: crit).timeout(const Duration(seconds: 45));
        var uids = search.matchingSequence?.toList() ?? <int>[];
        if (uids.length > 100) uids = uids.sublist(uids.length - 100);
        final doneKey = 'oa_imap_${imapHost}_$imapUser';
        final done = await EngineState.stringSet(doneKey);
        final todo = uids.where((u) => !done.contains('$u')).toList();
        for (var i = 0; i < todo.length; i += 15) {
          final chunk = todo.sublist(i, min(i + 15, todo.length));
          final fetched = await client
              .uidFetchMessages(MessageSequence.fromIds(chunk, isUid: true), 'BODY.PEEK[]')
              .timeout(const Duration(seconds: 60));
          for (final msg in fetched.messages) {
            final r = await _inspect(msg, acc.email, camps, supa);
            replies += r[0];
            bounces += r[1];
          }
          await EngineState.addToSet(doneKey, chunk.map((u) => '$u'), keep: 1500);
        }
        await client.logout().timeout(const Duration(seconds: 10));
      } catch (e) {
        errors.add('${acc.email}: $e');
        try {
          await client.logout().timeout(const Duration(seconds: 5));
        } catch (_) {}
        try {
          await client.disconnect();
        } catch (_) {}
      }
    }
    final status = errors.length == accounts.length
        ? 'IMAP error: ${errors.join(' · ')}'
        : 'Replies checked ${fmtMine(DateTime.now().toUtc())} ($replies replies, $bounces bounces)';
    await EngineState.merge({'imapStatus': status});
    return status;
  }

  static Future<List<int>> _inspect(MimeMessage msg, String me, List<Map<String, dynamic>> camps, Supa supa) async {
    final from = (msg.from?.isNotEmpty == true ? msg.from!.first.email : '').toLowerCase().trim();
    if (from == me.toLowerCase()) return [0, 0];
    final subject = (msg.decodeSubject() ?? '').trim();
    String text = '';
    try {
      text = (msg.decodeTextPlainPart() ?? '').trim();
    } catch (_) {}
    final inReplyTo = (msg.getHeaderValue('in-reply-to') ?? '').trim();
    final refs = (msg.getHeaderValue('references') ?? '').split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    final when = (msg.decodeDate() ?? DateTime.now()).toUtc().toIso8601String();

    final isBounce = RegExp(r'mailer-daemon|postmaster|mail delivery subsystem', caseSensitive: false).hasMatch(from) ||
        RegExp(r'delivery status notification|undeliverable|failure notice|returned mail', caseSensitive: false).hasMatch(subject);
    if (isBounce) {
      var n = 0;
      for (final c in camps) {
        if (c['status'] == 'bounced') continue;
        final email = (c['prospect_email'] ?? '').toString().toLowerCase();
        final mid = (c['initial_message_id'] ?? '').toString();
        final hit = text.toLowerCase().contains(email) || (mid.isNotEmpty && (text.contains(mid) || inReplyTo == mid || refs.contains(mid)));
        if (!hit) continue;
        await _mark(supa, c['id'], {
          'status': 'bounced',
          'bounced_at': when,
          'bounce_reason': 'Mailer-Daemon Bounce ($subject): ${text.length > 180 ? text.substring(0, 180) : text}',
        }, 'cancelled_bounce');
        c['status'] = 'bounced';
        n++;
      }
      return [0, n];
    }

    var n = 0;
    for (final c in camps) {
      if (c['status'] == 'replied' || c['status'] == 'bounced') continue;
      List<String> known = [];
      try {
        known = List<String>.from(jsonDecode((c['references_chain'] ?? '[]').toString()));
      } catch (_) {}
      final mid = (c['initial_message_id'] ?? '').toString();
      if (mid.isNotEmpty && !known.contains(mid)) known.add(mid);
      final byThread = (inReplyTo.isNotEmpty && known.contains(inReplyTo)) || refs.any(known.contains);
      // same address only counts if the message is newer than this sequence (old emails must not stop a new one)
      final started = DateTime.tryParse((c['created_at'] ?? '').toString());
      final msgAt = msg.decodeDate() ?? DateTime.now();
      final bySender = from.isNotEmpty && from == (c['prospect_email'] ?? '').toString().toLowerCase().trim() &&
          (started == null || !msgAt.isBefore(started.subtract(const Duration(minutes: 1))));
      if (!byThread && !bySender) continue;
      var snippet = text.split('\n').where((l) => !l.trim().startsWith('>')).join(' ');
      if (snippet.length > 240) snippet = snippet.substring(0, 240);
      await _mark(supa, c['id'], {
        'status': 'replied',
        'reply_seen': 0,
        'replied_at': when,
        'reply_from': from,
        'reply_subject': subject,
        'reply_snippet': snippet.isEmpty ? '(Prospect replied to thread)' : snippet,
      }, 'cancelled_reply');
      c['status'] = 'replied';
      final who = (c['prospect_name'] ?? '').toString().isNotEmpty ? c['prospect_name'] : c['prospect_email'];
      await Notify.reply(who.toString(), snippet);
      await EngineState.addToSet('oa_notified_replies', [c['id'] as String]);
      n++;
    }
    return [n, 0];
  }

  static Future<void> _mark(Supa supa, dynamic campaignId, Map<String, dynamic> fields, String cancelStatus) async {
    final now = nowIso();
    await supa.patch('campaigns', 'id=eq.$campaignId', {...fields, 'updated_at': now, 'updated_by': kDeviceId});
    await supa.patch('sequence_steps', 'campaign_id=eq.$campaignId&status=in.(scheduled,queued)',
        {'status': cancelStatus, 'updated_at': now, 'updated_by': kDeviceId});
  }
}
