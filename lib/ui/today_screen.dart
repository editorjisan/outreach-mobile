import 'package:flutter/cupertino.dart';
import 'package:permission_handler/permission_handler.dart';
import '../core/bg_service.dart';
import '../core/planner.dart';
import 'app_model.dart';
import 'widgets.dart';

class TodayScreen extends StatelessWidget {
  final void Function(int tab) goTab;
  const TodayScreen({super.key, required this.goTab});

  @override
  Widget build(BuildContext context) {
    final m = ModelScope.of(context);
    final snap = m.snap;
    final st = m.syncState();
    final s = snap.settings;
    int n(String k, int f) => int.tryParse('${s[k] ?? f}') ?? f;
    final newSent = snap.logsToday.where((l) => (l['step_number'] ?? 0) == 0).length;
    final folSent = snap.logsToday.length - newSent;
    final unread = snap.campaigns.where((c) => c['status'] == 'replied' && (c['reply_seen'] ?? 0) == 0).length;
    final next = snap.queue.take(4).toList();
    final failed = snap.steps.where((x) => x['status'] == 'failed').length;
    final mode = (s['workerMode'] ?? 'auto').toString();

    return CupertinoPageScaffold(
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: const Text('Outreach'),
            trailing: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () {
                BgService.kick();
                m.refresh();
              },
              child: m.loading ? const CupertinoActivityIndicator() : const Icon(CupertinoIcons.arrow_clockwise),
            ),
          ),
          CupertinoSliverRefreshControl(onRefresh: () async {
            BgService.kick();
            await m.refresh();
          }),
          SliverList(
            delegate: SliverChildListDelegate([
              // 24/7 background battery exemption warning if not granted yet
              if (!m.batteryOptimizedOk)
                CardBox(
                  onTap: () async {
                    await Permission.ignoreBatteryOptimizations.request();
                    m.refresh(quiet: true);
                  },
                  child: Row(children: [
                    const Icon(CupertinoIcons.battery_charging, color: Brand.orange, size: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Battery still Optimized — set Unrestricted', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        const SizedBox(height: 2),
                        Text('Tap here → if "Allow background usage" opens, tap the TEXT on the left (not just the switch) and choose Unrestricted.', style: TextStyle(color: subText(context), fontSize: 12)),
                      ]),
                    ),
                    const Pill('Fix', color: Brand.orange),
                  ]),
                ),
              if (!m.exactAlarmOk)
                CardBox(
                  onTap: () async {
                    await BgService.openExactAlarm();
                    m.refresh(quiet: true);
                  },
                  child: Row(children: [
                    const Icon(CupertinoIcons.alarm, color: Brand.orange, size: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Allow Alarms & reminders', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        const SizedBox(height: 2),
                        Text('Lets the watchdog restart the engine if the phone clears it.', style: TextStyle(color: subText(context), fontSize: 12)),
                      ]),
                    ),
                    const Pill('Allow', color: Brand.orange),
                  ]),
                ),
              // Sync status
              CardBox(
                onTap: () => goTab(4),
                child: Row(children: [
                  Dot(st.color, size: 12),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(st.label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                      Text(st.sub, style: TextStyle(color: subText(context), fontSize: 13)),
                    ]),
                  ),
                  if (snap.fromCache && snap.error == 'offline') const Pill('Offline copy', color: Brand.orange),
                ]),
              ),
              if (m.cfg.testMode)
                CardBox(
                  onTap: () => goTab(4),
                  child: Row(children: [
                    const Text('🧪', style: TextStyle(fontSize: 22)),
                    const SizedBox(width: 12),
                    Expanded(child: Text('Test mode is ON — emails are built and marked sent, but NOT really sent. Turn it off in Settings.', style: TextStyle(color: Brand.orange, fontWeight: FontWeight.w600, fontSize: 13.5))),
                  ]),
                ),
              if (unread > 0)
                CardBox(
                  onTap: () => goTab(3),
                  child: Row(children: [
                    const Text('🔥', style: TextStyle(fontSize: 22)),
                    const SizedBox(width: 12),
                    Expanded(child: Text('$unread new repl${unread == 1 ? 'y' : 'ies'} — their follow-ups were stopped', style: const TextStyle(fontWeight: FontWeight.w600))),
                    const Icon(CupertinoIcons.chevron_right, size: 18),
                  ]),
                ),
              if (failed > 0)
                CardBox(
                  onTap: () => goTab(2),
                  child: Row(children: [
                    const Icon(CupertinoIcons.exclamationmark_triangle_fill, color: Brand.red),
                    const SizedBox(width: 12),
                    Expanded(child: Text('$failed email${failed == 1 ? '' : 's'} could not be sent — tap to retry', style: const TextStyle(fontWeight: FontWeight.w600))),
                  ]),
                ),

              const SectionTitle('Who is sending'),
              CardBox(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Column(children: [
                  _deviceRow(context, 'Mac', CupertinoIcons.desktopcomputer, snap.alive('mac'), snap.activeSender == 'mac', snap.device('mac')),
                  Container(height: 0.5, color: hair(context)),
                  _deviceRow(context, 'This phone', CupertinoIcons.device_phone_portrait, m.serviceRunning, snap.activeSender == 'android' && snap.queue.any((s) => DateTime.parse(s['scheduled_at']).isBefore(DateTime.now())), snap.device('android')),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: Text(
                      mode == 'auto'
                          ? 'Auto: the Mac sends while it is on. If it is off for 2 minutes, this phone takes over.'
                          : mode == 'mac_only'
                              ? 'Mac only: this phone just syncs and shows everything.'
                              : 'Phone only: this phone sends 24/7, the Mac only syncs.',
                      style: TextStyle(color: subText(context), fontSize: 12.5),
                    ),
                  ),
                ]),
              ),

              const SectionTitle('Today'),
              CardBox(
                child: Column(children: [
                  Meter('New', newSent, n('dailyMaxNewLeads', 10)),
                  Meter('Follow-ups', folSent, n('dailyMaxFollowups', 20)),
                  Meter('Total', snap.logsToday.length, n('dailySafeLimit', 30)),
                  if ((m.engine['note'] ?? '').toString().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(children: [
                        Icon(CupertinoIcons.bolt_fill, size: 14, color: subText(context)),
                        const SizedBox(width: 6),
                        Expanded(child: Text(m.engine['note'].toString(), style: TextStyle(color: subText(context), fontSize: 12.5))),
                      ]),
                    ),
                ]),
              ),

              SectionTitle('Next up', trailing: GestureDetector(onTap: () => goTab(2), child: const Text('See all', style: TextStyle(color: Brand.orange, fontSize: 14)))),
              if (next.isEmpty)
                CardBox(child: Text('Nothing waiting. Write a new email in Compose.', style: TextStyle(color: subText(context))))
              else
                CardBox(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(children: [
                    for (var i = 0; i < next.length; i++) ...[
                      if (i > 0) Container(height: 0.5, color: hair(context)),
                      _nextRow(context, m, next[i]),
                    ]
                  ]),
                ),
              const SizedBox(height: 120),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _deviceRow(BuildContext c, String name, IconData icon, bool alive, bool sending, Map<String, dynamic>? d) {
    final bat = d?['battery_level'];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        Icon(icon, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Text(name, style: const TextStyle(fontWeight: FontWeight.w600)), const SizedBox(width: 8), Dot(alive ? Brand.emerald : Brand.red, size: 8)]),
            Text(
              d == null ? 'Not connected yet' : '${alive ? 'Online' : 'Offline'}${name != 'Mac' && bat != null ? ' · 🔋 $bat%' : ''}${(d['note'] ?? '').toString().isNotEmpty ? ' · ${d['note']}' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: subText(c), fontSize: 12.5),
            ),
          ]),
        ),
        sending ? const Pill('Sending') : Pill(alive ? 'Ready' : 'Standby', color: alive ? Brand.emerald : subText(c)),
      ]),
    );
  }

  Widget _nextRow(BuildContext c, AppModel m, Map<String, dynamic> s) {
    final camp = m.snap.campaign(s['campaign_id']) ?? {};
    final at = DateTime.parse(s['scheduled_at']);
    final tz = (camp['prospect_timezone'] ?? 'America/New_York').toString();
    final name = (camp['prospect_name'] ?? '').toString().isNotEmpty ? camp['prospect_name'].toString() : (camp['prospect_email'] ?? '').toString();
    final step = s['step_number'] as int;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        Avatar((camp['prospect_email'] ?? '').toString(), name, size: 34),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(step == 0 ? 'First email' : 'Follow-up $step', style: TextStyle(color: subText(c), fontSize: 12.5)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(fmtMine(at), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          Text('their ${fmtLocal(at, tz).split(', ').last}', style: TextStyle(color: subText(c), fontSize: 11.5)),
        ]),
      ]),
    );
  }
}
