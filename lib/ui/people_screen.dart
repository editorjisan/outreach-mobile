import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';
import '../core/data.dart';
import '../core/planner.dart';
import 'app_model.dart';
import 'widgets.dart';

class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key});
  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  int filter = 0; // active, replied, done, all
  String q = '';

  @override
  Widget build(BuildContext context) {
    final m = ModelScope.of(context);
    final all = m.snap.campaigns;
    bool done(Map c) => ['completed', 'stopped', 'bounced'].contains(c['status']);
    var list = switch (filter) {
      0 => all.where((c) => c['status'] == 'active').toList(),
      1 => all.where((c) => c['status'] == 'replied').toList(),
      2 => all.where(done).toList(),
      _ => all,
    };
    if (q.isNotEmpty) {
      final s = q.toLowerCase();
      list = list.where((c) => '${c['prospect_name']} ${c['prospect_email']} ${c['original_subject']}'.toLowerCase().contains(s)).toList();
    }
    int count(bool Function(Map) f) => all.where(f).length;

    return CupertinoPageScaffold(
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          const CupertinoSliverNavigationBar(largeTitle: Text('People')),
          CupertinoSliverRefreshControl(onRefresh: m.refresh),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Column(children: [
                CupertinoSearchTextField(onChanged: (v) => setState(() => q = v)),
                const SizedBox(height: 10),
                CupertinoSlidingSegmentedControl<int>(
                  groupValue: filter,
                  children: {
                    0: Text('Active ${count((c) => c['status'] == 'active')}'),
                    1: Text('Replied ${count((c) => c['status'] == 'replied')}'),
                    2: Text('Done ${count(done)}'),
                    3: const Text('All'),
                  },
                  onValueChanged: (v) => setState(() => filter = v ?? 0),
                ),
              ]),
            ),
          ),
          if (list.isEmpty)
            SliverToBoxAdapter(child: CardBox(margin: const EdgeInsets.fromLTRB(16, 8, 16, 8), child: Text('No one here yet.', style: TextStyle(color: subText(context)))))
          else
            SliverToBoxAdapter(
              child: CardBox(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Column(children: [
                  for (var i = 0; i < list.length; i++) ...[
                    if (i > 0) Container(height: 0.5, color: hair(context)),
                    _row(context, m, list[i]),
                  ]
                ]),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 120)),
        ],
      ),
    );
  }

  Widget _row(BuildContext c, AppModel m, Map<String, dynamic> camp) {
    final steps = m.snap.stepsOf(camp['id']);
    final name = (camp['prospect_name'] ?? '').toString().isNotEmpty ? camp['prospect_name'].toString() : camp['prospect_email'].toString();
    final unread = camp['status'] == 'replied' && (camp['reply_seen'] ?? 0) == 0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(c).push(CupertinoPageRoute(builder: (_) => ModelScope(model: m, child: PersonScreen(id: camp['id'])))),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(children: [
          Avatar(camp['prospect_email'].toString(), name),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: unread ? FontWeight.w700 : FontWeight.w600))),
                if (unread) const Padding(padding: EdgeInsets.only(left: 6), child: Dot(Brand.orange, size: 8)),
              ]),
              Text(camp['original_subject'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: subText(c), fontSize: 12.5)),
              const SizedBox(height: 6),
              Row(children: [for (final s in steps) Padding(padding: const EdgeInsets.only(right: 4), child: Dot(_stepColor(s['status']), size: 7, glow: false))]),
            ]),
          ),
          _statusPill(camp['status'].toString()),
        ]),
      ),
    );
  }
}

Color _stepColor(String? s) => switch (s) {
      'sent' => Brand.emerald,
      'scheduled' => const Color(0xFF8E8E93),
      'sending' => Brand.orange,
      'failed' => Brand.red,
      _ => const Color(0x558E8E93),
    };

Widget _statusPill(String s) => switch (s) {
      'active' => const Pill('Active', color: Color(0xFF0A84FF)),
      'replied' => const Pill('Replied'),
      'bounced' => const Pill('Bounced', color: Brand.red),
      'stopped' => const Pill('Stopped', color: Color(0xFF8E8E93)),
      'completed' => const Pill('Finished', color: Color(0xFF8E8E93)),
      _ => Pill(s, color: const Color(0xFF8E8E93)),
    };

class PersonScreen extends StatelessWidget {
  final String id;
  const PersonScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    final m = ModelScope.of(context);
    final camp = m.snap.campaign(id);
    if (camp == null) return const CupertinoPageScaffold(child: Center(child: Text('Not found')));
    final steps = m.snap.stepsOf(id);
    final tz = (camp['prospect_timezone'] ?? 'America/New_York').toString();
    final country = Geo.byId(camp['prospect_country']?.toString());
    final name = (camp['prospect_name'] ?? '').toString().isNotEmpty ? camp['prospect_name'].toString() : camp['prospect_email'].toString();
    if (camp['status'] == 'replied' && (camp['reply_seen'] ?? 0) == 0) {
      Repo.markReplySeen(id).then((_) => m.refresh(quiet: true)).catchError((_) {});
    }

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(middle: Text(name), previousPageTitle: 'People'),
      child: SafeArea(
        child: ListView(
          physics: const BouncingScrollPhysics(),
          children: [
            const SizedBox(height: 12),
            CardBox(
              child: Row(children: [
                Avatar(camp['prospect_email'].toString(), name, size: 52),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    Text(camp['prospect_email'].toString(), style: TextStyle(color: subText(context), fontSize: 13)),
                    const SizedBox(height: 4),
                    Text('${country?.flag ?? '🌐'} ${country?.name ?? tz} · from ${camp['sender_account']}', style: TextStyle(color: subText(context), fontSize: 12.5)),
                  ]),
                ),
                _statusPill(camp['status'].toString()),
              ]),
            ),
            if (camp['status'] == 'replied')
              CardBox(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('🔥 Reply', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text((camp['reply_snippet'] ?? '').toString()),
                  const SizedBox(height: 6),
                  Text('Open Gmail to answer. All remaining follow-ups were stopped.', style: TextStyle(color: subText(context), fontSize: 12.5)),
                ]),
              ),
            const SectionTitle('Sequence'),
            CardBox(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Column(children: [
                for (var i = 0; i < steps.length; i++) ...[
                  if (i > 0) Container(height: 0.5, color: hair(context)),
                  _stepRow(context, steps[i], tz),
                ]
              ]),
            ),
            if (camp['status'] == 'active')
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: CupertinoButton(
                  color: Brand.red.withValues(alpha: 0.12),
                  onPressed: () async {
                    if (await confirm(context, 'Stop $name?', 'No more emails will go to this person.', ok: 'Stop', destructive: true)) {
                      await Repo.stopCampaign(id);
                      await m.refresh(quiet: true);
                      if (context.mounted) toast(context, 'Stopped ✓');
                    }
                  },
                  child: const Text('Stop all follow-ups', style: TextStyle(color: Brand.red, fontWeight: FontWeight.w600)),
                ),
              ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  Widget _stepRow(BuildContext c, Map<String, dynamic> s, String tz) {
    final n = s['step_number'] as int;
    final status = s['status'].toString();
    final when = status == 'sent' && s['sent_at'] != null ? DateTime.parse(s['sent_at']) : DateTime.parse(s['scheduled_at']);
    final label = switch (status) {
      'sent' => 'Sent ${DateFormat('d MMM, h:mm a').format(when.toLocal())}${s['sent_by'] != null ? ' · by ${s['sent_by'].toString().startsWith('mac') ? 'Mac' : 'phone'}' : ''}',
      'scheduled' => 'Planned ${fmtMine(when)} · their ${fmtLocal(when, tz).split(', ').last}',
      'sending' => 'Sending now…',
      'failed' => 'Failed: ${s['error_message'] ?? ''}',
      _ => status.replaceAll('_', ' '),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 5), child: Dot(_stepColor(status), size: 9, glow: status == 'sending')),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(n == 0 ? 'First email' : 'Follow-up $n', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(label, style: TextStyle(color: subText(c), fontSize: 12.5)),
            const SizedBox(height: 4),
            Text(stripHtml((s['body_html'] ?? '').toString()), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: subText(c), fontSize: 12.5)),
          ]),
        ),
      ]),
    );
  }
}
