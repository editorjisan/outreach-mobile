// Data for the phone UI: read everything from Supabase (cached for offline viewing),
// create campaigns with the same plan rules as the Mac (src/routes/apiRoutes.js → buildPlan).
import 'dart:convert';
import 'dart:math';
import 'brain.dart';
import 'mailer.dart';
import 'planner.dart';
import 'prefs.dart';
import 'supa.dart';

class Snapshot {
  final List<Map<String, dynamic>> campaigns;
  final List<Map<String, dynamic>> steps;
  final List<Map<String, dynamic>> devices;
  final List<Map<String, dynamic>> logsToday;
  final Map<String, dynamic> settings;
  final String? activeSender;
  final DateTime fetchedAt;
  final bool fromCache;
  final String? error;
  Snapshot(this.campaigns, this.steps, this.devices, this.logsToday, this.settings, this.activeSender, this.fetchedAt, {this.fromCache = false, this.error});

  static Snapshot empty([String? error]) => Snapshot([], [], [], [], {}, null, DateTime.now(), fromCache: true, error: error);

  Map<String, dynamic>? campaign(String id) {
    for (final c in campaigns) {
      if (c['id'] == id) return c;
    }
    return null;
  }

  List<Map<String, dynamic>> stepsOf(String campaignId) =>
      steps.where((s) => s['campaign_id'] == campaignId && s['status'] != 'cancelled_user').toList()..sort((a, b) => (a['step_number'] as int).compareTo(b['step_number'] as int));

  List<Map<String, dynamic>> get queue {
    final active = campaigns.where((c) => c['status'] == 'active').map((c) => c['id']).toSet();
    return steps.where((s) => s['status'] == 'scheduled' && active.contains(s['campaign_id'])).toList()
      ..sort((a, b) => a['scheduled_at'].toString().compareTo(b['scheduled_at'].toString()));
  }

  Map<String, dynamic>? device(String prefix) {
    for (final d in devices) {
      if (d['device_id'].toString().startsWith(prefix)) return d;
    }
    return null;
  }

  bool alive(String prefix) {
    final d = device(prefix);
    if (d == null || d['status'] == 'offline') return false;
    final seen = DateTime.tryParse((d['server_seen_at'] ?? d['last_heartbeat']).toString());
    if (seen == null) return false;
    return DateTime.now().difference(seen).inSeconds < (prefix == 'mac' ? 120 : 300);
  }

  Map<String, dynamic> toJson() => {
        'campaigns': campaigns,
        'steps': steps,
        'devices': devices,
        'logsToday': logsToday,
        'settings': settings,
        'activeSender': activeSender,
        'fetchedAt': fetchedAt.toIso8601String(),
      };

  static Snapshot fromJson(Map<String, dynamic> j, {String? error}) {
    List<Map<String, dynamic>> l(String k) => ((j[k] ?? []) as List).map((e) => Map<String, dynamic>.from(e)).toList();
    return Snapshot(l('campaigns'), l('steps'), l('devices'), l('logsToday'), Map<String, dynamic>.from(j['settings'] ?? {}), j['activeSender'],
        DateTime.tryParse(j['fetchedAt'] ?? '') ?? DateTime.now(),
        fromCache: true, error: error);
  }
}

class Repo {
  static Future<Snapshot> load() async {
    await Geo.init();
    final cfg = await AppConfig.load();
    final supa = Supa.of(cfg);
    if (supa == null) return Snapshot.empty('not_configured');
    try {
      final since = DateTime.now().toUtc().subtract(const Duration(days: 120)).toIso8601String();
      final results = await Future.wait([
        supa.select('campaigns', 'select=*&deleted=eq.false&order=updated_at.desc&limit=500'),
        supa.select('sequence_steps',
            'select=id,campaign_id,step_number,status,scheduled_at,local_scheduled_display,sent_at,subject,body_html,manual_time,error_message,sent_by,claimed_by,attachments_json&deleted=eq.false&updated_at=gte.$since&limit=4000'),
        supa.select('device_heartbeats', 'select=*'),
        supa.select('send_logs', 'select=step_number,device_id,sent_at&sent_date_local=eq.${dateKey(DateTime.now())}'),
        supa.select('settings', 'select=key,value'),
      ]);
      final settings = <String, dynamic>{};
      for (final r in results[4]) {
        try {
          settings[r['key']] = jsonDecode(r['value']);
        } catch (_) {}
      }
      String? sender;
      try {
        sender = (await supa.rpc('active_sender', {})).toString();
      } catch (_) {}
      final snap = Snapshot(results[0], results[1], results[2], results[3], settings, sender, DateTime.now());
      await EngineState.setCache('snapshot', jsonEncode(snap.toJson()));
      return snap;
    } catch (e) {
      final cached = await EngineState.cache('snapshot');
      final err = e is SupaError && e.schemaMissing ? 'schema_missing' : 'offline';
      if (cached != null) return Snapshot.fromJson(jsonDecode(cached), error: err);
      return Snapshot.empty(err);
    }
  }

  static Future<Supa> _supa() async {
    final s = Supa.of(await AppConfig.load());
    if (s == null) throw Exception('Connect the cloud first (Settings)');
    return s;
  }

  static Future<void> setWorkerMode(String mode) async {
    final supa = await _supa();
    await supa.upsert('settings', [
      {'key': 'workerMode', 'value': jsonEncode(mode), 'updated_at': nowIso(), 'updated_by': kDeviceId}
    ], onConflict: 'key');
  }

  static Future<void> stopCampaign(String id) async {
    final supa = await _supa();
    final now = nowIso();
    await supa.patch('campaigns', 'id=eq.$id', {'status': 'stopped', 'updated_at': now, 'updated_by': kDeviceId});
    await supa.patch('sequence_steps', 'campaign_id=eq.$id&status=in.(scheduled,queued)', {'status': 'cancelled_manual', 'updated_at': now, 'updated_by': kDeviceId});
  }

  static Future<void> markReplySeen(String id) async {
    final supa = await _supa();
    await supa.patch('campaigns', 'id=eq.$id', {'reply_seen': 1, 'updated_at': nowIso(), 'updated_by': kDeviceId});
  }

  static Future<void> cancelStep(String id) async {
    final supa = await _supa();
    await supa.patch('sequence_steps', 'id=eq.$id&status=eq.scheduled', {'status': 'cancelled_user', 'updated_at': nowIso(), 'updated_by': kDeviceId});
  }

  static Future<void> retryStep(String id) async {
    final supa = await _supa();
    await supa.patch('sequence_steps', 'id=eq.$id', {
      'status': 'scheduled',
      'attempts': 0,
      'error_message': null,
      'scheduled_at': nowIso(),
      'updated_at': nowIso(),
      'updated_by': kDeviceId
    });
  }

  // ---------------------------------------------------------------- variations (follow-up library)
  static Future<List<Map<String, dynamic>>> variations(Supa supa) =>
      supa.select('followup_variations', 'select=*&deleted=eq.false&order=stage_number.asc,used_count.asc');

  /// Same as pickNextVariationForStage on the Mac: least-used first, random inside that bucket, meme/plain kinds.
  static Map<String, dynamic>? pickVariation(List<Map<String, dynamic>> all, int stage, {Set<String> exclude = const {}, String kind = 'any', Brain? brain}) {
    var list = all.where((v) => v['stage_number'] == stage && (v['is_active'] ?? 1) == 1).toList()
      ..sort((a, b) => (a['used_count'] as int).compareTo(b['used_count'] as int));
    if (kind != 'any') {
      final wanted = list.where((v) => ((v['is_meme'] ?? 0) == 1 ? 'meme' : 'plain') == kind).toList();
      if (wanted.isNotEmpty) list = wanted;
    }
    if (exclude.isNotEmpty && list.any((v) => !exclude.contains(v['id'].toString()))) {
      list = list.where((v) => !exclude.contains(v['id'].toString())).toList();
    }
    if (list.isEmpty) {
      final any = all.where((v) => v['stage_number'] == stage).toList();
      return any.isNotEmpty ? any.first : null;
    }
    if (brain != null) {
      final best = brain.pickBest(list);
      if (best != null) return best;
    }
    final minUsed = list.first['used_count'];
    final bucket = list.where((v) => v['used_count'] == minUsed).toList();
    return bucket[Random().nextInt(bucket.length)];
  }

  static Set<int> pickMemeStages(List<Map<String, dynamic>> all, List<int> stages, int wanted) {
    final withMeme = stages.where((n) => all.any((v) => v['stage_number'] == n && (v['is_active'] ?? 1) == 1 && (v['is_meme'] ?? 0) == 1)).toList()..shuffle();
    final chosen = <int>[];
    for (final n in withMeme) {
      if (chosen.length >= wanted) break;
      if (chosen.every((c) => (c - n).abs() > 1)) chosen.add(n);
    }
    for (final n in withMeme) {
      if (chosen.length >= wanted) break;
      if (!chosen.contains(n)) chosen.add(n);
    }
    return chosen.toSet();
  }

  static String renderVariation(Map<String, dynamic>? v, int stage, Map<String, dynamic> settings, String name, String company,
      {List<String> memePool = const [], List<String>? usedMemes, bool isLastStage = false}) {
    // (v carries its own id, so its own picture is found first)
    var html = parsePlaceholders((v?['body_html'] ?? '').toString(), clientName: name, company: company, portfolio: (settings['portfolioDomain'] ?? 'editorjisan. com').toString());
    if (html.contains('{{INLINE_MEME}}')) {
      final used = usedMemes ?? <String>[];
      // this version's own picture (fu_v<id>.*) wins; otherwise a random one from the pool
      final vid = v?['id']?.toString();
      final own = vid == null ? null : memePool.where((f) => RegExp('^fu_v$vid\\.').hasMatch(f)).firstOrNull;
      final poolFile = own ?? Brain.pickMemeImage(memePool, isLastStage, used);
      String tag = '';
      if (poolFile != null) {
        used.add(poolFile);
        tag = '<div><img src="/memes/${Uri.encodeComponent(poolFile)}" alt="" style="width: 420px;"></div>';
      } else {
        final memes = settings['stepMemes'];
        final file = memes is Map ? memes['$stage'] : null;
        if (file != null) tag = '<img src="/memes/${Uri.encodeComponent(file.toString())}" style="width: 380px;">';
      }
      html = html.replaceAll('{{INLINE_MEME}}', tag);
    }
    return html;
  }

  /// Meme pictures available to every device (memes/fu_*.jpg, uploaded by the Mac).
  static Future<List<String>> memePool(Supa supa) async {
    try {
      final rows = await supa.select('meme_library', 'select=filename&deleted=eq.false&filename=like.fu_*');  // includes fu_v<id> pictures
      return rows.map((r) => r['filename'].toString()).toList();
    } catch (_) {
      return [];
    }
  }

  /// Plain text from the phone composer → the same Gmail-style HTML the Mac editor makes.
  static String textToHtml(String text) {
    String esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
    final linkRe = RegExp(r'(https?://[^\s<]+)');
    return text.split('\n').map((l) {
      if (l.trim().isEmpty) return '<div><br></div>';
      final e = esc(l).replaceAllMapped(linkRe, (m) => '<a href="${m.group(1)}">${m.group(1)}</a>');
      return '<div>$e</div>';
    }).join();
  }

  /// Builds the full plan (first email + every follow-up) — preview before scheduling.
  static Future<Plan> buildPlan({
    required String email,
    required String name,
    required String company,
    required Country country,
    required String subject,
    required String bodyText,
    required String senderAccount,
    bool asap = false,
  }) async {
    final supa = await _supa();
    final settings = await _settings(supa);
    final vars = await variations(supa);
    final ctx = await _ctx(supa, settings);
    final tzName = country.timezone;
    final sig = signatureBlock(settings);

    final body0 = parsePlaceholders('${textToHtml(bodyText)}<div><br></div>$sig', clientName: name, company: company);
    final s0 = ctx.pickSlot(tzName: tzName, countryId: country.id, kind: 'new', spread: !asap);
    final plan = Plan(email: email, name: name, company: company, country: country, subject: subject, senderAccount: senderAccount, settings: settings, variations: vars);
    plan.steps.add(PlanStep(0, subject.trim(), body0, s0, 0, 0, null, false, ''));

    final stages = stageConfig(settings);
    final brain = Brain(settings);
    final pool = await memePool(supa);
    plan.memePool = pool;
    final usedMemes = <String>[];
    bool hasMeme(int n) => vars.any((v) => v['stage_number'] == n && (v['is_active'] ?? 1) == 1 && (v['is_meme'] ?? 0) == 1);
    final memeStages = brain.pickMemeStages(stages.map((s) => s['stage']!).toList(), hasMeme);
    var prev = s0.date;
    var cumulative = 0;
    for (final st in stages) {
      final n = st['stage']!;
      final v = pickVariation(vars, n, kind: memeStages.contains(n) ? 'meme' : 'plain', brain: brain);
      final gap = randInt(st['minDays']!, st['maxDays']!);
      cumulative += gap;
      final slot = ctx.pickSlot(tzName: tzName, countryId: country.id, kind: 'followup', notBefore: localDayStart(prev, gap, tzName));
      prev = slot.date;
      final raw = renderVariation(v, n, settings, name, company, memePool: pool, usedMemes: usedMemes, isLastStage: n == stages.length);
      final attRaw = v?['attachments_json'];
      final attStr = attRaw is String ? attRaw : jsonEncode(attRaw ?? []);
      plan.steps.add(PlanStep(n, ensureRe(subject), raw, slot, cumulative, gap, v?['id']?.toString(), (v?['is_meme'] ?? 0) == 1,
          (v?['title'] ?? '').toString(), attachments: attStr));
    }
    return plan;
  }

  /// Picks another random version for one follow-up (the 🔀 button).
  static void shuffle(Plan plan, int index) {
    final ps = plan.steps[index];
    final v = pickVariation(plan.variations, ps.stepNumber, exclude: {if (ps.variationId != null) ps.variationId!}, kind: ps.isMeme ? 'meme' : 'plain', brain: Brain(plan.settings));
    if (v == null) return;
    final usedElsewhere = plan.steps
        .where((x) => x != ps)
        .expand((x) => RegExp(r'/memes/(fu_[^"' "'" r'?\s)]+)').allMatches(x.body).map((m) => Uri.decodeComponent(m.group(1)!)))
        .toList();
    final raw = renderVariation(v, ps.stepNumber, plan.settings, plan.name, plan.company,
        memePool: plan.memePool, usedMemes: usedElsewhere, isLastStage: ps.stepNumber == plan.steps.length - 1);
    ps.body = raw;  // follow-ups go without the signature
    ps.variationId = v['id']?.toString();
    ps.title = (v['title'] ?? '').toString();
    final attRaw = v['attachments_json'];
    ps.attachments = attRaw is String ? attRaw : jsonEncode(attRaw ?? []);
  }

  /// Saves the plan to the cloud → the Mac shows it within ~20 s, and whichever device is the sender sends it.
  static Future<String> schedule(Plan plan) async {
    final supa = await _supa();
    final dup = await supa.select('campaigns', 'select=id&status=eq.active&deleted=eq.false&prospect_email=ilike.${Uri.encodeComponent(plan.email)}');
    if (dup.isNotEmpty && !plan.allowDuplicate) throw DuplicateCampaign();
    final now = nowIso();
    final campId = uuid4();
    String fin(String html) => withMarker(parsePlaceholders(html, clientName: plan.name, company: plan.company, spintax: false));
    await supa.rpc('oa_push_campaigns', {
      'p_rows': [
        {
          'id': campId,
          'prospect_email': plan.email,
          'prospect_name': plan.name,
          'prospect_channel': plan.company,
          'prospect_country': plan.country.id,
          'prospect_timezone': plan.country.timezone,
          'sender_account': plan.senderAccount,
          'original_subject': plan.subject.trim(),
          'initial_body_html': fin(plan.steps.first.body),
          'status': 'active',
          'current_step': 0,
          'references_chain': '[]',
          'initial_message_id': '',
          'created_at': now,
          'updated_at': now,
          'updated_by': kDeviceId,
        }
      ]
    });
    final rows = <Map<String, dynamic>>[];
    for (final s in plan.steps) {
      if (s.skip) continue;
      rows.add({
        'id': uuid4(),
        'campaign_id': campId,
        'step_number': s.stepNumber,
        'delay_days': s.delayDays,
        'gap_days': s.gapDays,
        'subject': s.subject,
        'body_html': fin(s.body),
        'include_meme': 0,
        'attachments_json': s.attachments,
        'variation_id': s.variationId,
        'status': 'scheduled',
        'scheduled_at': s.slot.iso,
        'local_scheduled_display': s.slot.display,
        'manual_time': 0,
        'created_at': now,
        'updated_at': now,
        'updated_by': kDeviceId,
      });
    }
    try {
      await supa.rpc('oa_push_steps', {'p_rows': rows});
    } catch (e) {
      if (RegExp(r'42804|22P02|boolean', caseSensitive: false).hasMatch(e.toString())) {
        final boolRows = rows.map((r) => {...r, 'include_meme': r['include_meme'] == 1 || r['include_meme'] == true}).toList();
        await supa.upsert('sequence_steps', boolRows);
      } else {
        rethrow;
      }
    }
    // usage counters (so the next person gets different versions)
    final used = plan.steps.where((s) => !s.skip && s.variationId != null).map((s) => s.variationId!).toSet();
    for (final v in plan.variations.where((v) => used.contains(v['id'].toString()))) {
      await supa.patch('followup_variations', 'id=eq.${v['id']}',
          {'used_count': ((v['used_count'] ?? 0) as int) + 1, 'last_used_at': now, 'updated_at': now, 'updated_by': kDeviceId});
    }
    return campId;
  }

  static Future<Map<String, dynamic>> _settings(Supa supa) async {
    final rows = await supa.select('settings', 'select=key,value');
    final out = <String, dynamic>{};
    for (final r in rows) {
      try {
        out[r['key']] = jsonDecode(r['value']);
      } catch (_) {}
    }
    return out;
  }

  static Future<PlanContext> _ctx(Supa supa, Map<String, dynamic> settings) async {
    final since = DateTime.now().toUtc().subtract(const Duration(hours: 40)).toIso8601String();
    final logs = await supa.select('send_logs', 'select=sent_at,step_number,sent_date_local&sent_at=gte.$since');
    final queue = await supa.select('sequence_steps', 'select=id,step_number,scheduled_at,campaigns!campaign_id!inner(status)&status=eq.scheduled&deleted=eq.false&campaigns.status=eq.active');
    return PlanContext(DateTime.now().toUtc(), settings)..load(logs, queue);
  }
}

class DuplicateCampaign implements Exception {}

class PlanStep {
  final int stepNumber;
  String subject;
  String body;
  Slot slot;
  final int delayDays;
  final int gapDays;
  String? variationId;
  final bool isMeme;
  String title;
  String attachments;
  bool skip = false;
  PlanStep(this.stepNumber, this.subject, this.body, this.slot, this.delayDays, this.gapDays, this.variationId, this.isMeme, this.title, {this.attachments = '[]'});
}

class Plan {
  final String email, name, company, subject, senderAccount;
  final Country country;
  final Map<String, dynamic> settings;
  final List<Map<String, dynamic>> variations;
  final List<PlanStep> steps = [];
  bool allowDuplicate = false;
  List<String> memePool = const [];
  Plan({required this.email, required this.name, required this.company, required this.country, required this.subject, required this.senderAccount, required this.settings, required this.variations});
}
