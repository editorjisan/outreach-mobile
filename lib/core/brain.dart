// Phone copy of src/services/followupBrain.js — same decisions as the Mac:
//  * 2–3 meme follow-ups per person, stages weighted by research priors × learned reply rates
//  * versions rotate evenly; the ones that got replies win more often (Thompson sampling)
//  * a random picture from the memes/fu_* pool, never repeated inside one thread
// The learned numbers come from the Mac through the synced setting "followupInsights".
import 'dart:math';

final Random _r = Random();

const Map<int, double> kMemeStagePrior = {1: 0, 2: 0.15, 3: 0.35, 4: 0.15, 5: 0.25, 6: 0.35, 7: 0.1};
// Follow-up 1 has its own fixed chance instead of a weight (same as the Mac): 10%, nudged by replies (3–30%).
const double kFirstStageMemeChance = 0.10;
const double _defaultPrior = 0.2;
const double _priorSends = 30;

double _gauss() {
  var u = 0.0, v = 0.0;
  while (u == 0) {
    u = _r.nextDouble();
  }
  while (v == 0) {
    v = _r.nextDouble();
  }
  return sqrt(-2 * log(u)) * cos(2 * pi * v);
}

double _gamma(double k) {
  if (k < 1) return _gamma(k + 1) * pow(_r.nextDouble(), 1 / k);
  final d = k - 1 / 3, c = 1 / sqrt(9 * d);
  while (true) {
    double x, v;
    do {
      x = _gauss();
      v = 1 + c * x;
    } while (v <= 0);
    v = v * v * v;
    final u = _r.nextDouble();
    if (u < 1 - 0.0331 * pow(x, 4) || log(u) < 0.5 * x * x + d * (1 - v + log(v))) return d * v;
  }
}

double betaSample(double a, double b) {
  final x = _gamma(a);
  return x / (x + _gamma(b));
}

int _i(dynamic v) => int.tryParse('${v ?? 0}') ?? 0;

class Brain {
  final Map<String, dynamic> settings;
  Brain(this.settings);

  Map<String, dynamic> get _ins => (settings['followupInsights'] is Map) ? Map<String, dynamic>.from(settings['followupInsights']) : {};

  double _stageWeight(int stage) {
    final prior = kMemeStagePrior[stage] ?? _defaultPrior;
    if (prior <= 0) return 0;
    final st = (_ins['stages'] is Map ? _ins['stages']['$stage'] : null) as Map?;
    int g(String kind, String f) => st == null ? 0 : _i((st[kind] as Map?)?[f]);
    final base = 0.03 * _priorSends;
    final m = betaSample(1 + base + g('meme', 'replies'), 1 + _priorSends - base + g('meme', 'sent') - g('meme', 'replies'));
    final p = betaSample(1 + base + g('plain', 'replies'), 1 + _priorSends - base + g('plain', 'sent') - g('plain', 'replies'));
    final lift = (m / max(p, 1e-6)).clamp(0.3, 3.0);
    return prior * lift;
  }

  /// Which stages of ONE sequence get a meme version.
  Set<int> pickMemeStages(List<int> stages, bool Function(int) hasMeme) {
    final mn = max(0, _i(settings['memeFollowupsPerSequence'] ?? 2));
    final mx = max(mn, _i(settings['memeFollowupsMax'] ?? mn));
    final wanted = mn + _r.nextInt(mx - mn + 1);
    if (wanted <= 0) return {};
    final pool = <int, double>{};
    for (final n in stages.where(hasMeme)) {
      final w = _stageWeight(n);
      if (w > 0) pool[n] = w;
    }
    final chosen = <int>[];
    if (stages.contains(1) && hasMeme(1)) {
      final st = (_ins['stages'] is Map ? _ins['stages']['1'] : null) as Map?;
      num g(String kind, String k) => ((st?[kind] as Map?)?[k] ?? 0) as num;
      final m = (1 + g('meme', 'replies')) / (2 + g('meme', 'sent'));
      final p = (1 + g('plain', 'replies')) / (2 + g('plain', 'sent'));
      final chance = (kFirstStageMemeChance * (g('meme', 'sent') >= 20 ? m / max(p, 1e-6) : 1)).clamp(0.03, 0.3);
      if (_r.nextDouble() < chance) chosen.add(1);
    }
    bool draw(bool allowAdjacent) {
      final c = pool.entries.where((e) => !chosen.contains(e.key) && (allowAdjacent || chosen.every((x) => (x - e.key).abs() > 1))).toList();
      final total = c.fold<double>(0, (a, e) => a + e.value);
      if (c.isEmpty || total <= 0) return false;
      var t = _r.nextDouble() * total;
      for (final e in c) {
        t -= e.value;
        if (t <= 0) {
          chosen.add(e.key);
          return true;
        }
      }
      chosen.add(c.last.key);
      return true;
    }

    while (chosen.length < wanted && draw(false)) {}
    while (chosen.length < wanted && draw(true)) {}
    return chosen.toSet();
  }

  /// Even rotation (only versions used ≤ least-used + 2 compete), then best sampled reply rate wins.
  Map<String, dynamic>? pickBest(List<Map<String, dynamic>> candidates) {
    if (candidates.isEmpty) return null;
    final minUsed = candidates.map((v) => _i(v['used_count'])).reduce(min);
    final fresh = candidates.where((v) => _i(v['used_count']) <= minUsed + 2).toList();
    final vstats = _ins['variations'] is Map ? Map<String, dynamic>.from(_ins['variations']) : <String, dynamic>{};
    Map<String, dynamic>? best;
    var bestScore = -1.0;
    for (final v in fresh) {
      final s = vstats['${v['id']}'] as Map?;
      final sent = _i(s?['sent']), rep = _i(s?['replies']);
      final score = betaSample(1.0 + rep, 20.0 + sent - rep);
      if (score > bestScore) {
        bestScore = score;
        best = v;
      }
    }
    return best;
  }

  /// Random meme picture: "fu_bye_*" for the last follow-up, other "fu_*" for the rest, never one already used.
  static String? pickMemeImage(List<String> pool, bool isLastStage, List<String> exclude) {
    final bye = pool.where((f) => f.startsWith('fu_bye_')).toList();
    final normal = pool.where((f) => f.startsWith('fu_') && !f.startsWith('fu_bye_')).toList();
    var list = isLastStage && bye.isNotEmpty ? bye : normal;
    if (list.isEmpty) list = [...normal, ...bye];
    if (list.isEmpty) return null;
    final avail = list.where((f) => !exclude.contains(f)).toList();
    if (avail.isNotEmpty) list = avail;
    return list[_r.nextInt(list.length)];
  }
}
