import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'services.dart';
import 'ui/glass.dart';
import 'ui/pages_a.dart';
import 'ui/pages_b.dart';
import 'ui/pages_c.dart';

/// Single-instance lock: a heartbeat file in the app support directory.
/// Returns true when another fresh instance seems to be running.
Future<File?> _acquireLock() async {
  try {
    final dir = await getApplicationSupportDirectory();
    final lock = File('${dir.path}${Platform.pathSeparator}app.lock');
    if (await lock.exists()) {
      final content = await lock.readAsString();
      final ts = int.tryParse(content.split(':').last.trim()) ?? 0;
      final ageMs = DateTime.now().millisecondsSinceEpoch - ts;
      if (ageMs >= 0 && ageMs < 20000) {
        return null; // another instance is alive
      }
    }
    await lock.writeAsString('$pid:${DateTime.now().millisecondsSinceEpoch}');
    Timer.periodic(const Duration(seconds: 10), (_) async {
      try {
        await lock.writeAsString(
          '$pid:${DateTime.now().millisecondsSinceEpoch}',
        );
      } catch (_) {}
    });
    return lock;
  } catch (_) {
    // Never block startup because of the lock file itself.
    return File('');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final lock = await _acquireLock();
  if (lock == null) {
    runApp(const _AlreadyRunningApp());
    return;
  }
  final state = AppState();
  runApp(TelegramBotManagerApp(state: state));
  await state.init();
}

class _AlreadyRunningApp extends StatelessWidget {
  const _AlreadyRunningApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.smart_toy, size: 48),
              const SizedBox(height: 16),
              const Text(
                'برنامه در حال اجراست.\nفقط یک نمونه از مدیریت ربات می‌تواند هم‌زمان اجرا شود.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton(onPressed: () => exit(0), child: const Text('بستن')),
            ],
          ),
        ),
      ),
    );
  }
}

class TelegramBotManagerApp extends StatelessWidget {
  final AppState state;
  const TelegramBotManagerApp({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        return MaterialApp(
          title: 'Telegram Bot Manager',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: Brightness.dark,
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF2AABEE),
              brightness: Brightness.dark,
            ),
            scaffoldBackgroundColor: const Color(0xFF0B1020),
            fontFamily: 'Segoe UI',
          ),
          home: Directionality(
            textDirection: state.localeFa
                ? TextDirection.rtl
                : TextDirection.ltr,
            child: _Shell(state: state),
          ),
        );
      },
    );
  }
}

class _Shell extends StatefulWidget {
  final AppState state;
  const _Shell({required this.state});

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  int _index = 0;
  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final fa = state.localeFa;
    final items = <({IconData icon, String fa, String en})>[
      (icon: Icons.dashboard, fa: 'داشبورد', en: 'Dashboard'),
      (icon: Icons.menu, fa: 'منوها', en: 'Menus'),
      (icon: Icons.assignment, fa: 'فرم‌ها', en: 'Forms'),
      (icon: Icons.inbox, fa: 'پاسخ‌ها', en: 'Submissions'),
      (icon: Icons.people, fa: 'کاربران', en: 'Users'),
      (icon: Icons.code, fa: 'اسکریپت‌ها', en: 'Scripts'),
      (icon: Icons.send, fa: 'ارسال سریع', en: 'Quick Send'),
      (icon: Icons.settings, fa: 'تنظیمات', en: 'Settings'),
    ];
    final pages = <Widget>[
      DashboardPage(state),
      MenusPage(state),
      FormsPage(state),
      SubmissionsPage(state),
      UsersPage(state),
      ScriptsPage(state),
      SendPage(state),
      SettingsPage(state),
    ];

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF0B1020), Color(0xFF13203D), Color(0xFF1B1035)],
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _topBar(fa),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sidebar(items, fa),
                    Expanded(
                      child: state.ready
                          ? IndexedStack(index: _index, children: pages)
                          : Center(
                              child: state.initError.isEmpty
                                  ? const CircularProgressIndicator()
                                  : Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Text(
                                        'خطا در راه‌اندازی:\n${state.initError}',
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(bool fa) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final color = switch (state.status) {
          BotStatus.connected => Colors.greenAccent,
          BotStatus.connecting => Colors.amberAccent,
          BotStatus.disconnected => Colors.redAccent,
        };
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                const Icon(Icons.smart_toy, color: Color(0xFF2AABEE)),
                const SizedBox(width: 10),
                Text(
                  fa ? 'مدیریت ربات تلگرام' : 'Telegram Bot Manager',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (state.botUsername.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Text(
                    '@${state.botUsername}',
                    style: const TextStyle(color: Colors.white60),
                  ),
                ],
                const Spacer(),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Text(fa ? state.statusLabel : state.status.name),
                const SizedBox(width: 16),
                GlassButton(
                  label: fa ? 'شروع ربات' : 'Start Bot',
                  icon: Icons.play_arrow,
                  primary: true,
                  onPressed: state.polling ? null : () => state.startBot(),
                ),
                const SizedBox(width: 8),
                GlassButton(
                  label: fa ? 'توقف' : 'Stop',
                  icon: Icons.stop,
                  onPressed: state.polling ? () => state.stopBot() : null,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sidebar(
    List<({IconData icon, String fa, String en})> items,
    bool fa,
  ) {
    return Container(
      width: 205,
      margin: const EdgeInsets.fromLTRB(12, 12, 0, 12),
      child: GlassCard(
        padding: const EdgeInsets.all(8),
        child: ListView.builder(
          itemCount: items.length,
          itemBuilder: (context, i) {
            final item = items[i];
            final selected = i == _index;
            return ListTile(
              selected: selected,
              selectedTileColor: const Color(0xFF2AABEE)
                  .withValues(alpha: 0.18),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              leading: Icon(
                item.icon,
                color: selected ? const Color(0xFF2AABEE) : Colors.white70,
              ),
              title: Text(fa ? item.fa : item.en),
              onTap: () => setState(() => _index = i),
            );
          },
        ),
      ),
    );
  }
}
