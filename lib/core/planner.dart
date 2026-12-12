// Exact port of the Mac rules (src/services/planner.js + timezoneService.js + config/countries.js):
// recipient-local 9:00–11:30 window, weekends + country holidays, daily caps (new / follow-ups / total),
// minimum gap between two emails, replan follow-ups from the day the previous email REALLY went out.
import 'dart:convert';
import 'dart:math';
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

const _wd = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
final Random _rnd = Random();
double _rand(num a, num b) => a + _rnd.nextDouble() * (b - a);
int randInt(int a, int b) => (_rand(a, b + 1)).floor();
String _pad(int n) => n.toString().padLeft(2, '0');

class Country {
  final String id, iso, name, timezone;
  final List<String> holidays, weekendDays;
  final List<int> peak;
  Country(this.id, this.iso, this.name, this.timezone, this.holidays, this.weekendDays, this.peak);
  String get flag => iso.length == 2 ? String.fromCharCodes(iso.toUpperCase().codeUnits.map((c) => 127397 + c)) : '🌐';
}

class Geo {
  static bool _ready = false;
  static List<Country> countries = [];
  static List<String> defaultHolidays = [];
  static const _legacy = {'US-E': 'US', 'US-C': 'US', 'US-M': 'US', 'US-W': 'US', 'CA-E': 'CA', 'CA-W': 'CA', 'AU-E': 'AU', 'AU-W': 'AU'};

  static Future<void> init() async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    final j = jsonDecode(await rootBundle.loadString('assets/countries.json')) as Map<String, dynamic>;
    defaultHolidays = List<String>.from(j['defaultHolidays'] ?? []);
    countries = (j['countries'] as List).map((c) {
      return Country(c['id'], c['iso'], c['name'], c['timezone'], List<String>.from(c['holidays'] ?? []),
          List<String>.from(c['weekendDays'] ?? ['Sat', 'Sun']), List<int>.from(c['peakMorningWindow'] ?? [9, 0, 11, 30]));
    }).toList();
    _ready = true;
  }

  static Country? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final c in countries) {
      if (c.id == id) return c;
    }
    final mapped = _legacy[id] ?? id.split('-').first;
    for (final c in countries) {
      if (c.id == mapped) return c;
    }
    return null;
  }

  static Country? byTimezone(String? tzName) {
    for (final c in countries) {
      if (c.timezone == tzName) return c;
    }
    return null;
  }

  static tz.Location loc(String? name) {
    try {
      return tz.getLocation(name ?? 'America/New_York');
    } catch (_) {
      return tz.getLocation('America/New_York');
    }
  }
}

/// Local date key (YYYY-MM-DD) on THIS phone — same as the Mac's getDateKey (both run on Dhaka time).
String dateKey(DateTime d) {
  final l = d.toLocal();
  return '${l.year}-${_pad(l.month)}-${_pad(l.day)}';
}

tz.TZDateTime localParts(DateTime utc, String tzName) => tz.TZDateTime.from(utc, Geo.loc(tzName));

DateTime zonedToUtc(int y, int m, int d, int h, int mi, String tzName) => tz.TZDateTime(Geo.loc(tzName), y, m, d, h, mi).toUtc();

class _Day {
  final int y, m, d;
  final String wd;
  _Day(this.y, this.m, this.d, this.wd);
}

_Day _calendarDay(int y, int m, int d, int offset) {
  final dt = DateTime.utc(y, m, d + offset);
  return _Day(dt.year, dt.month, dt.day, _wd[dt.weekday % 7]);
}

String fmtLocal(DateTime utc, String tzName) {
  final l = localParts(utc, tzName);
  return '${DateFormat('EEE, MMM d, h:mm a').format(DateTime(l.year, l.month, l.day, l.hour, l.minute))} ${l.timeZoneName}';
}

String fmtMine(DateTime utc) => DateFormat('EEE d MMM · h:mm a').format(utc.toLocal());

String? _blockedReason(_Day day, Country? c, Map<String, dynamic> s) {
  if (s['skipWeekends'] != false) {
    final weekend = c?.weekendDays ?? const ['Sat', 'Sun'];
    if (weekend.contains(day.wd)) return 'weekend';
  }
  if (s['skipHolidays'] != false) {
    final ymd = '${day.y}-${_pad(day.m)}-${_pad(day.d)}';
    final md = '${_pad(day.m)}-${_pad(day.d)}';
    final customs = ((s['holidays'] as List?) ?? const []).map((e) => e.toString()).where((h) => !Geo.defaultHolidays.contains(h));
    final list = [...(c?.holidays ?? const <String>[]), ...customs];
    if (list.contains(ymd) || list.contains(md)) return 'holiday';
  }
  return null;
}

List<int> _window(Country? c) => c?.peak ?? const [9, 0, 11, 30];

Country? _resolve(String? countryId, String tzName) => Geo.byId(countryId) ?? Geo.byTimezone(tzName);

DateTime localDayStart(DateTime from, int days, String tzName) {
  final p = localParts(from, tzName);
  final day = _calendarDay(p.year, p.month, p.day, days);
  return zonedToUtc(day.y, day.m, day.d, 0, 0, tzName);
}

class Slot {
  final DateTime date;
  final String display;
  Slot(this.date, this.display);
  String get iso => date.toUtc().toIso8601String();
}

/// Effective combined daily caps across all active/draining mailboxes.
/// Prefers `combinedQuota` synced from Mac; falls back to legacy single-mailbox keys.
({int newLeads, int followups, int total}) effectiveCaps(Map<String, dynamic> settings) {
  int asInt(dynamic v, int f) => v == null ? f : (num.tryParse(v.toString())?.round() ?? f);
  final combined = settings['combinedQuota'];
  if (combined is Map) {
    return (
      newLeads: max(0, asInt(combined['newLeads'], 10)),
      followups: max(0, asInt(combined['followups'], 20)),
      total: max(1, asInt(combined['total'], 30)),
    );
  }
  return (
    newLeads: max(0, asInt(settings['dailyMaxNewLeads'], 10)),
    followups: max(0, asInt(settings['dailyMaxFollowups'], 20)),
    total: max(1, asInt(settings['dailySafeLimit'], 30)),
  );
}

/// Busy times + per-day counts, built from send_logs and the waiting queue (both devices).
class PlanContext {
  final DateTime now;
  final Map<String, dynamic> settings;
  late final int capTotal, capNew, capFollow, gapMs;
  final Map<String, List<int>> counts = {}; // dateKey -> [new, followups]
  final List<int> busy = [];

  PlanContext(this.now, this.settings) {
    final caps = effectiveCaps(settings);
    capTotal = caps.total;
    capNew = caps.newLeads;
    capFollow = caps.followups;
    gapMs = max(60, (_num(settings['jitterMinMinutes'], 3) * 60).floor()) * 1000;
  }

  static int _int(dynamic v, int f) => v == null ? f : (num.tryParse(v.toString())?.round() ?? f);
  static num _num(dynamic v, num f) => v == null ? f : (num.tryParse(v.toString()) ?? f);

  void bump(String key, String kind) {
    final c = counts.putIfAbsent(key, () => [0, 0]);
    if (kind == 'new') {
      c[0]++;
    } else {
      c[1]++;
    }
  }

  /// [logs]: {sent_at, step_number, sent_date_local}   [queue]: {id, step_number, scheduled_at}
  void load(List<Map<String, dynamic>> logs, List<Map<String, dynamic>> queue, {Set<String> exclude = const {}}) {
    for (final l in logs) {
      bump((l['sent_date_local'] ?? dateKey(DateTime.parse(l['sent_at']))).toString(), (l['step_number'] ?? 0) == 0 ? 'new' : 'followup');
      busy.add(DateTime.parse(l['sent_at']).millisecondsSinceEpoch);
    }
    for (final s in queue) {
      if (exclude.contains(s['id'])) continue;
      final t = DateTime.parse(s['scheduled_at']);
      bump(dateKey(t), (s['step_number'] ?? 0) == 0 ? 'new' : 'followup');
      busy.add(t.millisecondsSinceEpoch);
    }
  }

  bool capOk(int t, String kind) {
    final c = counts[dateKey(DateTime.fromMillisecondsSinceEpoch(t))] ?? [0, 0];
    if (c[0] + c[1] >= capTotal) return false;
    if (kind == 'new' && c[0] >= capNew) return false;
    if (kind != 'new' && c[1] >= capFollow) return false;
    return true;
  }

  bool free(int t) => !busy.any((b) => (b - t).abs() < gapMs);

  int? _place(int lo, int hi, String kind, bool spread) {
    if (hi - lo < 30000) return null;
    if (!spread) {
      var t = lo + (_rand(20, 120) * 1000).floor();
      var guard = 0;
      while (t <= hi && guard++ < 400) {
        if (free(t)) return capOk(t, kind) ? t : null;
        t += gapMs + (_rand(0, 60) * 1000).floor();
      }
      return null;
    }
    for (var i = 0; i < 80; i++) {
      final t = _rand(lo, hi).floor();
      if (capOk(t, kind) && free(t)) return t;
    }
    for (var t = lo; t <= hi; t += gapMs ~/ 2) {
      if (capOk(t, kind) && free(t)) return t;
    }
    return null;
  }

  Slot pickSlot({required String tzName, String? countryId, String kind = 'followup', DateTime? notBefore, bool spread = true, int maxDays = 90}) {
    final country = _resolve(countryId, tzName);
    final win = _window(country);
    final startMs = max(notBefore?.millisecondsSinceEpoch ?? 0, now.millisecondsSinceEpoch + 45000);
    final lp = localParts(DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true), tzName);
    for (var off = 0; off < maxDays; off++) {
      final day = _calendarDay(lp.year, lp.month, lp.day, off);
      if (_blockedReason(day, country, settings) != null) continue;
      final ws = zonedToUtc(day.y, day.m, day.d, win[0], win[1], tzName).millisecondsSinceEpoch + 90000;
      final we = zonedToUtc(day.y, day.m, day.d, win[2], win[3], tzName).millisecondsSinceEpoch - 90000;
      final t = _place(max(ws, startMs), we, kind, spread);
      if (t != null) {
        busy.add(t);
        bump(dateKey(DateTime.fromMillisecondsSinceEpoch(t)), kind);
        final d = DateTime.fromMillisecondsSinceEpoch(t, isUtc: true);
        return Slot(d, fmtLocal(d, tzName));
      }
    }
    final d = DateTime.fromMillisecondsSinceEpoch(startMs + 86400000, isUtc: true);
    return Slot(d, fmtLocal(d, tzName));
  }
}

class WindowCheck {
  final bool allowed;
  final String reason;
  WindowCheck(this.allowed, this.reason);
}

/// Is [date] inside the recipient's allowed window (working day, not a holiday, inside their morning)?
WindowCheck checkWindow(DateTime date, String tzName, String? countryId, Map<String, dynamic> settings) {
  final country = _resolve(countryId, tzName);
  final p = localParts(date.toUtc(), tzName);
  final day = _Day(p.year, p.month, p.day, _wd[p.weekday % 7]);
  final blocked = _blockedReason(day, country, settings);
  final win = _window(country);
  final mins = p.hour * 60 + p.minute;
  final hhmm = '${_pad(p.hour)}:${_pad(p.minute)}';
  if (blocked != null) return WindowCheck(false, 'It is a $blocked for them (${day.wd} ${p.year}-${_pad(p.month)}-${_pad(p.day)})');
  if (mins < win[0] * 60 + win[1] || mins > win[2] * 60 + win[3]) return WindowCheck(false, 'Outside their morning window (it is $hhmm for them)');
  return WindowCheck(true, 'Inside their morning window');
}

/// Random human gap in seconds (same as generateHumanJitterSeconds on the Mac).
int humanJitterSeconds(num minMinutes, num maxMinutes) {
  final minSec = max(60, (minMinutes * 60).floor());
  final maxSec = max(minSec + 60, (maxMinutes * 60).floor());
  return (minSec + _rnd.nextDouble() * (maxSec - minSec + 1)).floor();
}

/// Stage gap config: [{stage, minDays, maxDays}]
List<Map<String, int>> stageConfig(Map<String, dynamic> settings) {
  final raw = settings['stageConfig'];
  const def = [[2, 3], [2, 3], [3, 4], [3, 4], [4, 5], [4, 6], [5, 7]];
  if (raw is List && raw.isNotEmpty) {
    var i = 0;
    return raw.take(10).map((c) {
      i++;
      final mn = max(1, int.tryParse('${c['minDays']}') ?? 2);
      return {'stage': i, 'minDays': mn, 'maxDays': max(mn, int.tryParse('${c['maxDays']}') ?? 3)};
    }).toList();
  }
  var i = 0;
  return def.map((d) {
    i++;
    return {'stage': i, 'minDays': d[0], 'maxDays': d[1]};
  }).toList();
}

/// Re-plan the still-waiting follow-ups of one campaign so they count from the last email REALLY sent.
/// Returns {stepId: Slot} for the steps that move. Pinned (manual_time) steps are left alone.
Map<String, Slot> replanRemaining({
  required Map<String, dynamic> campaign,
  required List<Map<String, dynamic>> steps,
  required PlanContext ctx,
}) {
  final waiting = steps.where((s) => s['status'] == 'scheduled' && (s['step_number'] ?? 0) > 0).toList()
    ..sort((a, b) => (a['step_number'] as int).compareTo(b['step_number'] as int));
  if (waiting.isEmpty) return {};
  final sent = steps.where((s) => s['status'] == 'sent').toList()..sort((a, b) => (b['step_number'] as int).compareTo(a['step_number'] as int));
  var base = sent.isNotEmpty && sent.first['sent_at'] != null ? DateTime.parse(sent.first['sent_at']).toUtc() : DateTime.now().toUtc();
  var prevDelay = sent.isNotEmpty ? (sent.first['delay_days'] ?? 0) as int : 0;
  final tzName = (campaign['prospect_timezone'] ?? 'America/New_York').toString();
  final out = <String, Slot>{};
  for (final step in waiting) {
    if ((step['manual_time'] ?? 0) == 1) {
      base = DateTime.parse(step['scheduled_at']).toUtc();
      prevDelay = (step['delay_days'] ?? prevDelay) as int;
      continue;
    }
    num gap = step['gap_days'] != null ? (step['gap_days'] as num) : max(1, ((step['delay_days'] ?? 0) as int) - prevDelay);
    if (gap < 1) gap = 2;
    final notBefore = localDayStart(base, gap.round(), tzName);
    final slot = ctx.pickSlot(tzName: tzName, countryId: campaign['prospect_country'], kind: 'followup', notBefore: notBefore);
    out[step['id'] as String] = slot;
    base = slot.date;
    prevDelay = (step['delay_days'] ?? (prevDelay + gap.round())) as int;
  }
  return out;
}
