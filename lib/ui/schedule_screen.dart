import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';
import '../core/bg_service.dart';
import '../core/data.dart';
import '../core/planner.dart';
import 'app_model.dart';
import 'widgets.dart';

class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});
  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  int filter = 0; // 0 all, 1 new, 2 follow-ups

  @override
  Widget build(BuildContext context) {
    final m = ModelScope.of(context);
    var items = m.snap.queue;
    if (filter == 1) items = items.where((s) => s['step_number'] == 0).toList();
    if (filter == 2) items = items.where((s) => (s['step_number'] as int) > 0).toList();
    final failed = m.snap.steps.where((s) => s['status'] == 'failed').toList();

    final groups = <String, List<Map<String, dynamic>>>{};
    for (final s in items) {
      final d = DateTime.parse(s['scheduled_at']).toLocal();
      groups.putIfAbsent(_dayLabel(d), () => []).add(s);
    }

    return CupertinoPageScaffold(
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          const CupertinoSliverNavigationBar(largeTitle: Text('Schedule')),
          CupertinoSliverRefreshControl(onRefresh: m.refresh),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
              child: CupertinoSlidingSegmentedControl<int>(
                groupValue: filter,
                children: {0: Text('All ${m.snap.queue.length}'), 1: const Text('New'), 2: const Text('Follow-ups')},
                onValueChanged: (v) => setState(() => filter = v ?? 0),
              ),
            ),
          ),
          if (failed.isNotEmpty) ...[
            const SliverToBoxAdapter(child: SectionTitle('Needs attention')),
            SliverToBoxAdapter(
              child: CardBox(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Column(children: [
                  for (final s in failed)
                    _row(context, m, s, trailing: CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: () async {
                        await Repo.retryStep(s['id']);
                        BgService.kick();
                        if (context.mounted) toast(context, 'Back in the queue ✓');
                        m.refresh(quiet: true);
                      },
                      child: const Text('Retry', style: TextStyle(color: Brand.orange)),
                    )),
                ]),
              ),
            ),
          ],
          if (items.isEmpty)
            SliverToBoxAdapter(child: CardBox(margin: const EdgeInsets.fromLTRB(16, 12, 16, 12), child: Text('Nothing waiting to go out.', style: TextStyle(color: subText(context)))))
          else
            for (final e in groups.entries) ...[
              SliverToBoxAdapter(child: SectionTitle(e.key, trailing: Text('${e.value.length}', style: TextStyle(color: subText(context))))),
              SliverToBoxAdapter(
                child: CardBox(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(children: [
                    for (var i = 0; i < e.value.length; i++) ...[
                      if (i > 0) Container(height: 0.5, color: hair(context)),
                      _row(context, m, e.value[i]),
                    ]
                  ]),
                ),
              ),
            ],
          const SliverToBoxAdapter(child: SizedBox(height: 120)),
        ],
      ),
    );
  }

  String _dayLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = day.difference(today).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    if (diff < 0) return 'Overdue';
    return DateFormat('EEEE, d MMMM').format(d);
  }

  Widget _row(BuildContext c, AppModel m, Map<String, dynamic> s, {Widget? trailing}) {
    final camp = m.snap.campaign(s['campaign_id']) ?? {};
    final at = DateTime.parse(s['scheduled_at']);
    final tz = (camp['prospect_timezone'] ?? 'America/New_York').toString();
    final name = (camp['prospect_name'] ?? '').toString().isNotEmpty ? camp['prospect_name'].toString() : (camp['prospect_email'] ?? '').toString();
    final step = s['step_number'] as int;
    final country = Geo.byId(camp['prospect_country']?.toString());
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _open(c, m, s, camp),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(children: [
          Avatar((camp['prospect_email'] ?? '').toString(), name, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('${country?.flag ?? '🌐'}  ${step == 0 ? 'First email' : 'Follow-up $step'}${(s['manual_time'] ?? 0) == 1 ? ' · pinned' : ''}${s['error_message'] != null && s['status'] == 'failed' ? ' · ${s['error_message']}' : ''}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: subText(c), fontSize: 12.5)),
            ]),
          ),
          trailing ??
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(DateFormat('h:mm a').format(at.toLocal()), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                Text('their ${fmtLocal(at, tz).split(', ').last}', style: TextStyle(color: subText(c), fontSize: 11.5)),
              ]),
        ]),
      ),
    );
  }

  void _open(BuildContext c, AppModel m, Map<String, dynamic> s, Map<String, dynamic> camp) {
    showCupertinoModalPopup(
      context: c,
      builder: (ctx) => CupertinoActionSheet(
        title: Text((camp['prospect_email'] ?? '').toString()),
        message: Text(stripHtml((s['body_html'] ?? '').toString()), maxLines: 12, overflow: TextOverflow.ellipsis, textAlign: TextAlign.left),
        actions: [
          if (s['status'] == 'scheduled')
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () async {
                Navigator.pop(ctx);
                if (await confirm(c, 'Skip this email?', 'It will not be sent. The rest of the sequence stays.', ok: 'Skip', destructive: true)) {
                  await Repo.cancelStep(s['id']);
                  m.refresh(quiet: true);
                }
              },
              child: const Text('Skip this email'),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
      ),
    );
  }
}
