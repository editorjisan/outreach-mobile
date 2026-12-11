import 'package:flutter_test/flutter_test.dart';
import 'package:editor_jisan_outreach_engine/core/brain.dart';
import 'package:editor_jisan_outreach_engine/core/mailer.dart';
import 'package:editor_jisan_outreach_engine/core/planner.dart';
import 'package:editor_jisan_outreach_engine/core/prefs.dart';
import 'package:editor_jisan_outreach_engine/core/supa.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => Geo.init());

  final settings = <String, dynamic>{
    'dailySafeLimit': 30, 'dailyMaxNewLeads': 10, 'dailyMaxFollowups': 20,
    'jitterMinMinutes': 3, 'jitterMaxMinutes': 7, 'skipWeekends': true, 'skipHolidays': true, 'holidays': <String>[],
  };

  test('countries load like the Mac', () {
    expect(Geo.countries.length, greaterThan(100));
    expect(Geo.byId('US')!.timezone, 'America/New_York');
    expect(Geo.byId('US-E')!.id, 'US'); // legacy ids
  });

  test('window check: 10:00 New York on a Tuesday is allowed, 08:00 is not, Saturday is not', () {
    // Tue 2026-11-10 10:00 EST = 15:00 UTC
    expect(checkWindow(DateTime.utc(2026, 11, 10, 15, 0), 'America/New_York', 'US', settings).allowed, isTrue);
    expect(checkWindow(DateTime.utc(2026, 11, 10, 13, 0), 'America/New_York', 'US', settings).allowed, isFalse);
    expect(checkWindow(DateTime.utc(2026, 11, 14, 15, 0), 'America/New_York', 'US', settings).reason, contains('weekend'));
    // Thanksgiving 2026-11-26 is a US holiday
    expect(checkWindow(DateTime.utc(2026, 11, 26, 15, 0), 'America/New_York', 'US', settings).reason, contains('holiday'));
  });

  test('pickSlot always lands inside the 9:00–11:30 window on a working day, with gaps', () {
    final ctx = PlanContext(DateTime.utc(2026, 11, 9, 12, 0), settings);
    final slots = <Slot>[];
    for (var i = 0; i < 12; i++) {
      slots.add(ctx.pickSlot(tzName: 'Europe/London', countryId: 'GB', kind: 'followup'));
    }
    for (final s in slots) {
      expect(checkWindow(s.date, 'Europe/London', 'GB', settings).allowed, isTrue, reason: s.display);
    }
    final ms = slots.map((s) => s.date.millisecondsSinceEpoch).toList()..sort();
    for (var i = 1; i < ms.length; i++) {
      expect(ms[i] - ms[i - 1], greaterThanOrEqualTo(3 * 60 * 1000));
    }
  });

  test('replan counts from the real send day and keeps pinned steps', () {
    final ctx = PlanContext(DateTime.utc(2026, 11, 9, 12, 0), settings);
    final camp = {'prospect_timezone': 'America/New_York', 'prospect_country': 'US'};
    final steps = [
      {'id': 'a', 'step_number': 0, 'status': 'sent', 'sent_at': '2026-11-09T15:10:00Z', 'delay_days': 0},
      {'id': 'b', 'step_number': 1, 'status': 'scheduled', 'scheduled_at': '2026-11-11T15:00:00Z', 'gap_days': 2, 'delay_days': 2, 'manual_time': 0},
      {'id': 'c', 'step_number': 2, 'status': 'scheduled', 'scheduled_at': '2026-11-20T15:00:00Z', 'gap_days': 3, 'delay_days': 5, 'manual_time': 1},
    ];
    final moves = replanRemaining(campaign: camp, steps: steps, ctx: ctx);
    expect(moves.containsKey('b'), isTrue);
    expect(moves.containsKey('c'), isFalse);
    expect(moves['b']!.date.isAfter(DateTime.utc(2026, 11, 11, 4)), isTrue); // not before 2 local days later
  });

  test('templates: spintax + placeholders, INLINE_MEME kept', () {
    final out = parsePlaceholders('{Hi|Hi} {{first_name}}, {{INLINE_MEME}} {{channel}}', clientName: 'Marques Brownlee', company: '');
    expect(out, 'Hi Marques, {{INLINE_MEME}} your channel');
  });

  test('signature: added once, never twice', () {
    final body = '<div>Hello</div><div class="oa-sig">--<br>Kind regards</div>$kSigMarker';
    final html = appendSignature(body, {});
    expect('Kind regards'.allMatches(html).length, 1);
    final html2 = appendSignature('<div>Hello</div>', {});
    expect(html2, contains('Jubayer Ahamed Jisan'));
  });

  test('follow-up email: Re: subject + In-Reply-To + References chain (test mode, nothing sent)', () async {
    final cfg = AppConfig(url: 'http://127.0.0.1:1', key: 'k', accounts: const [SenderAccount('contact@editorjisanhq.com', 'x')], testMode: true);
    final res = await sendStep(
      campaign: {
        'id': '11111111-0000', 'prospect_email': 'p@example.com', 'prospect_name': 'Pat Doe', 'original_subject': 'Quick edit idea',
        'sender_account': 'contact@editorjisanhq.com', 'initial_message_id': '<first@editorjisanhq.com>',
        'references_chain': '["<first@editorjisanhq.com>","<second@editorjisanhq.com>"]',
      },
      step: {'step_number': 2, 'body_html': '<div>{Hey|Hey} {{first_name}}</div>', 'attachments_json': '[]'},
      settings: {},
      cfg: cfg,
      supa: Supa('http://127.0.0.1:1', 'k'),
    );
    expect(res.subject, 'Re: Quick edit idea');
    expect(res.inReplyTo, '<first@editorjisanhq.com>');
    expect(res.references, '<first@editorjisanhq.com> <second@editorjisanhq.com>');
    expect(res.messageId, matches(RegExp(r'^<jisan-[a-z0-9]+-[0-9a-f]{20}@editorjisanhq\.com>$')));
    expect(res.mode, 'test_mode');
  });

  test('setup code from the Mac is understood', () {
    const code = 'EJOA1:eyJ2IjoxLCJ1cmwiOiJodHRwczovL3h5ei5zdXBhYmFzZS5jbyIsImtleSI6ImFiYyIsInNlbmRlck5hbWUiOiJFZGl0b3IgSmlzYW4iLCJkZWZhdWx0U2VuZGVyIjoiY29udGFjdEBlZGl0b3JqaXNhbmhxLmNvbSIsImFjY291bnRzIjpbeyJlbWFpbCI6ImNvbnRhY3RAZWRpdG9yamlzYW5ocS5jb20iLCJwYXNzIjoiYWJjZCBlZmdoIn1dfQ==';
    final c = AppConfig.fromSetupCode(code, AppConfig())!;
    expect(c.url, 'https://xyz.supabase.co');
    expect(c.accounts.first.pass, 'abcdefgh');
    expect(c.defaultSender, 'contact@editorjisanhq.com');
  });

  test('brain: 2–3 memes per person, never follow-up 1, never two in a row when possible', () {
    final b = Brain({'memeFollowupsPerSequence': 2, 'memeFollowupsMax': 3});
    final seen = <int, int>{};
    for (var k = 0; k < 300; k++) {
      final s = b.pickMemeStages([1, 2, 3, 4, 5, 6, 7], (n) => n != 1);
      expect(s.length, inInclusiveRange(2, 3));
      expect(s.contains(1), isFalse);
      for (final n in s) {
        seen[n] = (seen[n] ?? 0) + 1;
      }
    }
    expect(seen[3]! + seen[6]!, greaterThan(seen[2]! + seen[4]!)); // research priors favour 3 and 6
  });

  test('brain: follow-up 1 gets a meme for about 10% of people', () {
    final b = Brain({'memeFollowupsPerSequence': 2, 'memeFollowupsMax': 3});
    var c = 0;
    for (var k = 0; k < 20000; k++) {
      final s = b.pickMemeStages([1, 2, 3, 4, 5, 6, 7], (n) => true);
      expect(s.length, inInclusiveRange(2, 3));
      if (s.contains(1)) c++;
    }
    expect(c / 20000, inInclusiveRange(0.08, 0.12));
  });

  test('brain: meme picture never repeats inside one thread; goodbye pool for the last follow-up', () {
    final pool = ['fu_01.jpg', 'fu_02.jpg', 'fu_03.jpg', 'fu_bye_01.jpg'];
    final used = <String>[];
    for (var k = 0; k < 3; k++) {
      final f = Brain.pickMemeImage(pool, false, used)!;
      expect(used.contains(f), isFalse);
      expect(f.startsWith('fu_bye_'), isFalse);
      used.add(f);
    }
    expect(Brain.pickMemeImage(pool, true, []), 'fu_bye_01.jpg');
  });

  test('brain: a version with replies wins more often than one without', () {
    final b = Brain({'followupInsights': {'variations': {'a': {'sent': 40, 'replies': 8}, 'b': {'sent': 40, 'replies': 0}}}});
    var a = 0;
    for (var k = 0; k < 200; k++) {
      final v = b.pickBest([{'id': 'a', 'used_count': 5}, {'id': 'b', 'used_count': 5}]);
      if (v!['id'] == 'a') a++;
    }
    expect(a, greaterThan(150));
  });
}
