import 'package:flutter/cupertino.dart';
import 'package:permission_handler/permission_handler.dart';
import 'core/bg_service.dart';
import 'core/notify.dart';
import 'core/planner.dart';
import 'ui/app_model.dart';
import 'ui/compose_screen.dart';
import 'ui/people_screen.dart';
import 'ui/schedule_screen.dart';
import 'ui/settings_screen.dart';
import 'ui/today_screen.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Geo.init();
  await Notify.init();
  await BgService.configure();
  await BgService.ensureRunning();
  runApp(const OutreachApp());
}

class OutreachApp extends StatefulWidget {
  const OutreachApp({super.key});
  @override
  State<OutreachApp> createState() => _OutreachAppState();
}

class _OutreachAppState extends State<OutreachApp> {
  final model = AppModel();

  @override
  void initState() {
    super.initState();
    model.start();
    _requestPermissions();
  }

  Future<void> _requestPermissions() async {
    try {
      // 1. Android 13+ Notification permission
      if (await Permission.notification.isDenied) {
        await Permission.notification.request();
      }
      // 2. Battery optimization: crucial for 24/7 background running without sleeping
      if (!await Permission.ignoreBatteryOptimizations.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
      // 3. Make sure background engine is actively running
      await BgService.ensureRunning();
      BgService.kick();
      model.refresh(quiet: true);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final platformDark = MediaQueryData.fromView(View.of(context)).platformBrightness == Brightness.dark;
        final isDark = switch (model.themeMode) {
          'dark' => true,
          'light' => false,
          _ => platformDark,
        };
        return ModelScope(
          model: model,
          child: CupertinoApp(
            title: 'Editor Jisan Outreach',
            debugShowCheckedModeBanner: false,
            theme: CupertinoThemeData(
              brightness: isDark ? Brightness.dark : Brightness.light,
              primaryColor: Brand.orange,
              scaffoldBackgroundColor: isDark ? Brand.dark : const Color(0xFFF2F2F7),
              barBackgroundColor: isDark ? const Color(0xE6111318) : const Color(0xE6F7F7F9),
            ),
            home: const HomeTabs(),
          ),
        );
      },
    );
  }
}

class HomeTabs extends StatefulWidget {
  const HomeTabs({super.key});
  @override
  State<HomeTabs> createState() => _HomeTabsState();
}

class _HomeTabsState extends State<HomeTabs> {
  final controller = CupertinoTabController();

  @override
  Widget build(BuildContext context) {
    final m = ModelScope.of(context);
    final unread = m.snap.campaigns.where((c) => c['status'] == 'replied' && (c['reply_seen'] ?? 0) == 0).length;
    void go(int i) => setState(() => controller.index = i);
    return CupertinoTabScaffold(
      controller: controller,
      tabBar: CupertinoTabBar(
        activeColor: Brand.orange,
        items: [
          const BottomNavigationBarItem(icon: Icon(CupertinoIcons.gauge), label: 'Today'),
          const BottomNavigationBarItem(icon: Icon(CupertinoIcons.square_pencil), label: 'Compose'),
          BottomNavigationBarItem(icon: _badge(const Icon(CupertinoIcons.clock), m.snap.queue.length, Brand.orange.withValues(alpha: 0.0)), label: 'Schedule'),
          BottomNavigationBarItem(icon: _badge(const Icon(CupertinoIcons.person_2), unread, Brand.emerald), label: 'People'),
          BottomNavigationBarItem(icon: _badge(const Icon(CupertinoIcons.gear), 0, Brand.red, dot: m.syncState().color), label: 'Settings'),
        ],
      ),
      tabBuilder: (context, i) => CupertinoTabView(
        builder: (_) => switch (i) {
          0 => TodayScreen(goTab: go),
          1 => ComposeScreen(onScheduled: () => go(2)),
          2 => const ScheduleScreen(),
          3 => const PeopleScreen(),
          _ => const SettingsScreen(),
        },
      ),
    );
  }

  Widget _badge(Widget icon, int count, Color color, {Color? dot}) {
    return Stack(clipBehavior: Clip.none, children: [
      icon,
      if (count > 0 && color.a > 0)
        Positioned(
          right: -8,
          top: -4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(99)),
            child: Text('$count', style: const TextStyle(color: CupertinoColors.white, fontSize: 10, fontWeight: FontWeight.w700)),
          ),
        ),
      if (dot != null) Positioned(right: -3, top: -1, child: Dot(dot, size: 7, glow: false)),
    ]);
  }
}
