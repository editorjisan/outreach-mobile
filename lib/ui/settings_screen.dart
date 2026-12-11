import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import '../core/bg_service.dart';
import '../core/data.dart';
import '../core/engine.dart';
import '../core/prefs.dart';
import '../core/supa.dart';
import '../core/updater.dart';
import 'app_model.dart';
import 'widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  bool batteryOk = false;
  bool notifOk = false;
  bool checkingUpdate = false;
  double? downloadProgress;
  String updateStatus = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPerms();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkPerms();
  }

  Future<void> _checkPerms() async {
    final b = await Permission.ignoreBatteryOptimizations.isGranted;
    final n = await Permission.notification.isGranted;
    if (mounted) setState(() { batteryOk = b; notifOk = n; });
  }

  @override
  Widget build(BuildContext context) {
    final m = ModelScope.of(context);
    final cfg = m.cfg;
    final st = m.syncState();
    final mode = (m.snap.settings['workerMode'] ?? 'auto').toString();

    return CupertinoPageScaffold(
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          const CupertinoSliverNavigationBar(largeTitle: Text('Settings')),
          SliverList(
            delegate: SliverChildListDelegate([
              CupertinoFormSection.insetGrouped(
                header: const Text('CLOUD SYNC'),
                footer: const Text('On your Mac: Settings → Cloud sync & devices → “Copy phone code”. Send it to yourself, copy it here, then tap Paste setup code.'),
                children: [
                  CupertinoFormRow(
                    prefix: Row(children: [Dot(st.color), const SizedBox(width: 10), Text(st.label, style: const TextStyle(fontWeight: FontWeight.w600))]),
                    child: Text(st.sub, style: TextStyle(color: subText(context), fontSize: 13)),
                  ),
                  _action(context, CupertinoIcons.doc_on_clipboard, 'Paste setup code', () => _paste(context, m)),
                  _action(context, CupertinoIcons.link, cfg.cloudReady ? 'Project: ${cfg.url.replaceFirst('https://', '')}' : 'Enter project URL & key', () => _manualCloud(context, m)),
                  _action(context, CupertinoIcons.arrow_2_circlepath, 'Sync now', () async {
                    BgService.kick();
                    await m.refresh();
                    if (context.mounted) toast(context, m.snap.error == null ? 'Synced ✓' : 'Could not reach the cloud', error: m.snap.error != null);
                  }),
                ],
              ),
              CupertinoFormSection.insetGrouped(
                header: const Text('APPEARANCE'),
                footer: const Text('Choose your preferred display style. System follows your Android phone theme automatically.'),
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: SizedBox(
                      width: double.infinity,
                      child: CupertinoSlidingSegmentedControl<String>(
                        groupValue: m.themeMode,
                        children: const {
                          'system': Padding(padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6), child: Text('System')),
                          'light': Padding(padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6), child: Text('Light ☀️')),
                          'dark': Padding(padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6), child: Text('Dark 🌙')),
                        },
                        onValueChanged: (v) {
                          if (v != null) m.setThemeMode(v);
                        },
                      ),
                    ),
                  ),
                ],
              ),
              CupertinoFormSection.insetGrouped(
                header: const Text('WHO SENDS EMAILS'),
                footer: Text(mode == 'auto'
                    ? 'Auto: your Mac sends while it is on. When the Mac has been off for 2 minutes, this phone takes over automatically — never both.'
                    : mode == 'mac_only'
                        ? 'Mac only: this phone never sends; it only syncs and shows.'
                        : 'Phone only: this phone sends 24/7; the Mac only syncs.'),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: CupertinoSlidingSegmentedControl<String>(
                      groupValue: mode,
                      children: const {'auto': Text('Auto'), 'mac_only': Text('Mac only'), 'android_only': Text('Phone only')},
                      onValueChanged: (v) async {
                        if (v == null) return;
                        try {
                          await Repo.setWorkerMode(v);
                          BgService.kick();
                          await m.refresh(quiet: true);
                          if (context.mounted) toast(context, 'Saved ✓ — the Mac follows in a few seconds');
                        } catch (e) {
                          if (context.mounted) showMessage(context, 'Could not save', e.toString());
                        }
                      },
                    ),
                  ),
                ],
              ),
              CupertinoFormSection.insetGrouped(
                header: const Text('SENDER ACCOUNTS'),
                footer: const Text('Gmail & Zoho App Passwords stay only on this phone. Every follow-up uses the same account as its first email.'),
                children: [
                  for (final a in cfg.accounts)
                    CupertinoFormRow(
                      prefix: Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(a.email, style: const TextStyle(fontWeight: FontWeight.w500)),
                          Text(
                            a.pass.isNotEmpty
                                ? '${a.effectiveSmtpHost} ✓${a.email == cfg.defaultSender ? ' · default' : ''}'
                                : 'No password',
                            style: TextStyle(color: a.pass.isNotEmpty ? Brand.emerald : Brand.orange, fontSize: 12),
                          ),
                        ]),
                      ),
                      child: CupertinoButton(padding: EdgeInsets.zero, onPressed: () => _editAccount(context, m, a), child: const Text('Edit')),
                    ),
                  _action(context, CupertinoIcons.add_circled, 'Add account', () => _editAccount(context, m, null)),
                ],
              ),
              CupertinoFormSection.insetGrouped(
                header: const Text('24/7 BACKGROUND ENGINE'),
                footer: const Text('Runs 24/7 even after phone reboots or swiping away from Recent Apps. Tip: Set Battery to "Allowed" and lock the app in your Recent Apps switcher.'),
                children: [
                  CupertinoFormRow(
                    prefix: const Text('Engine'),
                    child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Dot(m.serviceRunning ? Brand.emerald : Brand.red, size: 8),
                      const SizedBox(width: 8),
                      Text(m.serviceRunning ? 'Running' : 'Stopped', style: TextStyle(color: subText(context))),
                      CupertinoButton(
                        padding: const EdgeInsets.only(left: 10),
                        onPressed: () async {
                          await BgService.ensureRunning();
                          BgService.kick();
                          await m.refresh(quiet: true);
                        },
                        child: Text(m.serviceRunning ? 'Restart' : 'Start'),
                      ),
                    ]),
                  ),
                  CupertinoFormRow(
                    prefix: const Text('Battery: Unrestricted'),
                    helper: Text('On Android 14/15: tap the WORDS "Allow background usage" (not just the switch) → Unrestricted', style: TextStyle(color: subText(context), fontSize: 12)),
                    child: batteryOk
                        ? const Pill('Unrestricted ✓')
                        : CupertinoButton(
                            padding: EdgeInsets.zero,
                            onPressed: () async {
                              await Permission.ignoreBatteryOptimizations.request();
                              _checkPerms();
                            },
                            child: const Text('Set now', style: TextStyle(color: Brand.orange, fontWeight: FontWeight.w600)),
                          ),
                  ),
                  CupertinoFormRow(
                    prefix: const Text('Exact alarms'),
                    helper: Text('Lets the watchdog revive the engine in the background', style: TextStyle(color: subText(context), fontSize: 12)),
                    child: m.exactAlarmOk
                        ? const Pill('Allowed ✓')
                        : CupertinoButton(
                            padding: EdgeInsets.zero,
                            onPressed: () async {
                              await BgService.openExactAlarm();
                              m.refresh(quiet: true);
                            },
                            child: const Text('Allow', style: TextStyle(color: Brand.orange, fontWeight: FontWeight.w600)),
                          ),
                  ),
                  CupertinoFormRow(
                    prefix: const Text('Notifications'),
                    child: notifOk
                        ? const Pill('On ✓')
                        : CupertinoButton(
                            padding: EdgeInsets.zero,
                            onPressed: () async {
                              await Permission.notification.request();
                              _checkPerms();
                            },
                            child: const Text('Turn on', style: TextStyle(color: Brand.orange, fontWeight: FontWeight.w600)),
                          ),
                  ),
                  CupertinoFormRow(
                    prefix: const Text('Autostart (Infinix / OEM)'),
                    helper: Text('Infinix (Phone Master → Auto-start), Xiaomi, Vivo, Oppo, Samsung: turn ON for EJ Outreach & lock the app in Recents', style: TextStyle(color: subText(context), fontSize: 12)),
                    child: CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: BgService.openAutostart,
                      child: const Text('Open', style: TextStyle(color: Brand.orange, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  CupertinoFormRow(
                    prefix: const Text('App info'),
                    helper: Text('App battery usage → tap "Allow background usage" text → Unrestricted', style: TextStyle(color: subText(context), fontSize: 12)),
                    child: CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: BgService.openAppInfo,
                      child: const Text('Open', style: TextStyle(color: Brand.orange, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  if (m.diagEvents.isNotEmpty)
                    CupertinoFormRow(
                      prefix: const Text('Engine log'),
                      child: Text(m.diagEvents, textAlign: TextAlign.right, style: TextStyle(color: subText(context), fontSize: 11)),
                    ),
                  CupertinoFormRow(
                    prefix: const Text('Email sent alerts'),
                    helper: Text('Notify when Phone or Mac sends an outreach email', style: TextStyle(color: subText(context), fontSize: 12)),
                    child: CupertinoSwitch(
                      value: cfg.notifyOnSend,
                      activeTrackColor: Brand.orange,
                      onChanged: (v) async {
                        cfg.notifyOnSend = v;
                        await cfg.save();
                        await m.refresh(quiet: true);
                      },
                    ),
                  ),
                  _action(context, CupertinoIcons.envelope_badge, 'Check for replies now', () async {
                    toast(context, 'Checking…');
                    final c = await AppConfig.load();
                    final s = Supa.of(c);
                    if (s == null) return;
                    final r = await ImapChecker.run(c, s);
                    if (context.mounted) toast(context, r);
                    m.refresh(quiet: true);
                  }),
                  CupertinoFormRow(
                    prefix: const Text('Test mode'),
                    helper: Text('Builds every email but never really sends it', style: TextStyle(color: subText(context), fontSize: 12)),
                    child: CupertinoSwitch(
                      value: cfg.testMode,
                      activeTrackColor: Brand.orange,
                      onChanged: (v) async {
                        cfg.testMode = v;
                        await cfg.save();
                        await m.refresh(quiet: true);
                      },
                    ),
                  ),
                ],
              ),
              CupertinoFormSection.insetGrouped(
                header: const Text('SOFTWARE UPDATE'),
                footer: Text(updateStatus.isNotEmpty
                    ? updateStatus
                    : 'Auto-updates from GitHub Releases (editorjisan/outreach-mobile), just like FocusKiosk.'),
                children: [
                  CupertinoFormRow(
                    prefix: const Text('Installed version'),
                    child: Text('v$kAppVersion ($kAppBuild)', style: TextStyle(color: subText(context))),
                  ),
                  if (downloadProgress != null)
                    CupertinoFormRow(
                      prefix: const Text('Downloading APK…'),
                      child: Text('${(downloadProgress! * 100).round()}%', style: const TextStyle(color: Brand.orange, fontWeight: FontWeight.w600)),
                    )
                  else
                    _action(
                      context,
                      CupertinoIcons.cloud_download,
                      checkingUpdate ? 'Checking GitHub…' : 'Check for updates',
                      checkingUpdate ? () {} : () => _checkForUpdate(context),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 140),
                child: Text('Editor Jisan Outreach · Android v$kAppVersion\n${(m.engine['imapStatus'] ?? '').toString()}', style: TextStyle(color: subText(context), fontSize: 12)),
              ),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _action(BuildContext c, IconData icon, String label, VoidCallback onTap) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: CupertinoFormRow(
          prefix: Expanded(
            child: Row(
              children: [
                Icon(icon, size: 20, color: Brand.orange),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: const TextStyle(color: Brand.orange, fontWeight: FontWeight.w500, fontSize: 15),
                  ),
                ),
              ],
            ),
          ),
          child: const Icon(CupertinoIcons.chevron_forward, size: 16, color: CupertinoColors.systemGrey3),
        ),
      );

  Future<void> _paste(BuildContext c, AppModel m) async {
    final data = await Clipboard.getData('text/plain');
    final code = data?.text ?? '';
    final next = AppConfig.fromSetupCode(code, m.cfg);
    if (next == null) {
      if (c.mounted) showMessage(c, 'No setup code found', 'Copy the code on your Mac first (Settings → Cloud sync & devices → Copy phone code), then tap here again.');
      return;
    }
    await next.save();
    await BgService.ensureRunning();
    BgService.kick(imap: false);
    await m.refresh();
    if (c.mounted) showMessage(c, 'Connected ✓', 'Cloud + ${next.accounts.length} sender account${next.accounts.length == 1 ? '' : 's'} saved on this phone.');
  }

  Future<void> _manualCloud(BuildContext c, AppModel m) async {
    final url = TextEditingController(text: m.cfg.url);
    final key = TextEditingController(text: m.cfg.key);
    final ok = await showCupertinoDialog<bool>(
      context: c,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Supabase project'),
        content: Column(children: [
          const SizedBox(height: 10),
          CupertinoTextField(controller: url, placeholder: 'https://xxxx.supabase.co', autocorrect: false, keyboardType: TextInputType.url),
          const SizedBox(height: 8),
          CupertinoTextField(controller: key, placeholder: 'anon public key', autocorrect: false, obscureText: true),
        ]),
        actions: [
          CupertinoDialogAction(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          CupertinoDialogAction(isDefaultAction: true, onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;
    m.cfg.url = url.text.trim();
    m.cfg.key = key.text.trim();
    await m.cfg.save();
    BgService.kick();
    await m.refresh();
  }

  Future<void> _checkForUpdate(BuildContext c) async {
    setState(() {
      checkingUpdate = true;
      updateStatus = 'Checking GitHub for new release…';
    });
    try {
      final manifest = await OtaUpdater.checkForUpdate();
      if (!mounted) return;
      if (manifest == null) {
        setState(() {
          checkingUpdate = false;
          updateStatus = 'Could not read update manifest.';
        });
        return;
      }
      if (!manifest.hasUpdate) {
        setState(() {
          checkingUpdate = false;
          updateStatus = 'You are on the latest version (v$kAppVersion).';
        });
        if (c.mounted) toast(c, 'Already up to date ✓');
        return;
      }
      setState(() {
        checkingUpdate = false;
        updateStatus = 'Update available: v${manifest.versionName} (${manifest.versionCode})';
      });
      if (!c.mounted) return;
      final go = await showCupertinoDialog<bool>(
        context: c,
        builder: (ctx) => CupertinoAlertDialog(
          title: Text('Update v${manifest.versionName}'),
          content: Text(manifest.releaseNotes.isNotEmpty
              ? manifest.releaseNotes
              : 'A new version of EJ Outreach is ready to install.'),
          actions: [
            CupertinoDialogAction(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
            CupertinoDialogAction(isDefaultAction: true, onPressed: () => Navigator.pop(ctx, true), child: const Text('Install now')),
          ],
        ),
      );
      if (go != true || !mounted) return;
      setState(() {
        downloadProgress = 0.0;
        updateStatus = 'Downloading v${manifest.versionName}…';
      });
      await OtaUpdater.downloadAndInstall(
        manifest,
        onProgress: (p) {
          if (mounted) setState(() => downloadProgress = p);
        },
      );
      if (mounted) {
        setState(() {
          downloadProgress = null;
          updateStatus = 'Installer opened for v${manifest.versionName}.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          checkingUpdate = false;
          downloadProgress = null;
          updateStatus = 'Update check failed: $e';
        });
      }
    }
  }

  Future<void> _editAccount(BuildContext c, AppModel m, SenderAccount? a) async {
    final email = TextEditingController(text: a?.email ?? '');
    final pass = TextEditingController();
    final smtpHost = TextEditingController(text: a?.effectiveSmtpHost ?? 'smtp.gmail.com');
    final smtpUser = TextEditingController(text: a?.smtpUser ?? '');
    final senderName = TextEditingController(text: a?.senderName ?? '');
    final r = await showCupertinoDialog<String>(
      context: c,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(a == null ? 'Add sender account' : a.email),
        content: Column(children: [
          const SizedBox(height: 10),
          if (a == null) CupertinoTextField(controller: email, placeholder: 'jisan@editorjisan.com', keyboardType: TextInputType.emailAddress, autocorrect: false),
          if (a == null) const SizedBox(height: 8),
          CupertinoTextField(controller: pass, placeholder: a == null ? 'App Password' : 'New App Password (empty = keep)', obscureText: true, autocorrect: false),
          const SizedBox(height: 8),
          CupertinoTextField(controller: smtpHost, placeholder: 'SMTP host (smtp.gmail.com / smtppro.zoho.com)', autocorrect: false),
          const SizedBox(height: 8),
          CupertinoTextField(controller: smtpUser, placeholder: 'SMTP login user (optional, for Zoho alias)', autocorrect: false),
          const SizedBox(height: 8),
          CupertinoTextField(controller: senderName, placeholder: 'Display name (e.g. Jisan)', autocorrect: false),
        ]),
        actions: [
          if (a != null) CupertinoDialogAction(isDestructiveAction: true, onPressed: () => Navigator.pop(ctx, 'remove'), child: const Text('Remove')),
          if (a != null && a.email != m.cfg.defaultSender) CupertinoDialogAction(onPressed: () => Navigator.pop(ctx, 'default'), child: const Text('Make default')),
          CupertinoDialogAction(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          CupertinoDialogAction(isDefaultAction: true, onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Save')),
        ],
      ),
    );
    if (r == null) return;
    final list = [...m.cfg.accounts];
    if (r == 'remove') {
      list.removeWhere((x) => x.email == a!.email);
    } else if (r == 'default') {
      m.cfg.defaultSender = a!.email;
    } else {
      final e = (a?.email ?? email.text).trim().toLowerCase();
      if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(e)) return;
      final p = pass.text.replaceAll(RegExp(r'\s+'), '');
      final idx = list.indexWhere((x) => x.email == e);
      final prev = idx >= 0 ? list[idx] : null;
      final next = SenderAccount(
        e,
        p.isNotEmpty ? p : (prev?.pass ?? ''),
        smtpHost: smtpHost.text.trim().isNotEmpty ? smtpHost.text.trim() : (prev?.effectiveSmtpHost ?? 'smtp.gmail.com'),
        smtpPort: prev?.effectiveSmtpPort ?? 465,
        smtpSecure: prev?.smtpSecure ?? true,
        smtpUser: smtpUser.text.trim().toLowerCase(),
        imapHost: prev?.imapHost ?? '',
        senderName: senderName.text.trim(),
      );
      if (idx >= 0) {
        list[idx] = next;
      } else {
        list.add(next);
      }
      if (m.cfg.defaultSender.isEmpty) m.cfg.defaultSender = e;
    }
    m.cfg.accounts = list;
    await m.cfg.save();
    await m.refresh(quiet: true);
  }
}
