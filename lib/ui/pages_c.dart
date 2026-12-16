import 'dart:convert';

import 'package:flutter/material.dart';

import '../models.dart';
import '../services.dart';
import 'glass.dart';
import 'pages_a.dart' show saveTextFile, pickTextFile;

// ---------------------------------------------------------------------------
// Users
// ---------------------------------------------------------------------------

class UsersPage extends StatefulWidget {
  final AppState state;
  const UsersPage(this.state, {super.key});

  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  String _query = '';
  int? _selectedId;
  AppState get state => widget.state;

  List<UserRecord> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return state.users;
    return state.users.where((u) {
      return u.displayName.toLowerCase().contains(q) ||
          u.username.toLowerCase().contains(q) ||
          u.phone.contains(q) ||
          u.tags.toLowerCase().contains(q) ||
          '${u.userId}'.contains(q);
    }).toList();
  }

  Future<void> _exportUsers(List<UserRecord> list, String name) async {
    final ok = await saveTextFile(
      context,
      name,
      const JsonEncoder.withIndent('  ')
          .convert(list.map((u) => u.toJson()).toList()),
    );
    if (ok && mounted) showSnack(context, 'خروجی کاربران ذخیره شد. ✅');
  }

  Future<void> _importUsers() async {
    final content = await pickTextFile(context);
    if (content == null) return;
    try {
      final decoded = jsonDecode(content) as List;
      var count = 0;
      for (final raw in decoded.whereType<Map>()) {
        final user = UserRecord.fromJson(Map<String, dynamic>.from(raw));
        await state.saveUser(user);
        count++;
      }
      await state.refreshUsers();
      if (mounted) showSnack(context, '$count کاربر وارد شد. ✅');
    } catch (e) {
      if (mounted) showSnack(context, 'فایل کاربران معتبر نیست: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final filtered = _filtered;
        final selected = state.users
            .where((u) => u.userId == _selectedId)
            .firstOrNull;
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionTitle(
                'کاربران',
                subtitle:
                    '${state.users.length} کاربر — داده‌ها فقط روی همین سیستم ذخیره می‌شوند',
                trailing: Wrap(
                  spacing: 8,
                  children: [
                    GlassButton(
                      label: 'خروجی همه (JSON)',
                      icon: Icons.download,
                      onPressed: () => _exportUsers(state.users, 'users.json'),
                    ),
                    GlassButton(
                      label: 'ورود JSON',
                      icon: Icons.upload,
                      onPressed: _importUsers,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                decoration: const InputDecoration(
                  labelText: 'جستجو (نام، یوزرنیم، شماره، تگ، آیدی)',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 3,
                      child: GlassCard(
                        padding: const EdgeInsets.all(8),
                        child: filtered.isEmpty
                            ? const Center(
                                child: Text(
                                  'کاربری نیست. وقتی کسی به ربات پیام بدهد اینجا اضافه می‌شود.',
                                ),
                              )
                            : ListView.builder(
                                itemCount: filtered.length,
                                itemBuilder: (context, i) {
                                  final user = filtered[i];
                                  return ListTile(
                                    selected: user.userId == _selectedId,
                                    selectedTileColor: const Color(0xFF2AABEE)
                                        .withValues(alpha: 0.15),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    leading: CircleAvatar(
                                      child: Text(
                                        user.displayName.isEmpty
                                            ? '?'
                                            : user.displayName.characters.first,
                                      ),
                                    ),
                                    title: Text(user.displayName),
                                    subtitle: Text(
                                      [
                                        if (user.username.isNotEmpty)
                                          '@${user.username}',
                                        if (user.phone.isNotEmpty) user.phone,
                                        if (user.tags.isNotEmpty) user.tags,
                                        'id: ${user.userId}',
                                      ].join(' • '),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onTap: () => setState(
                                      () => _selectedId = user.userId,
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 2,
                      child: selected == null
                          ? const GlassCard(
                              child: Center(
                                child: Text('یک کاربر را انتخاب کنید.'),
                              ),
                            )
                          : _UserDetail(
                              state: state,
                              user: selected,
                              onDeleted: () =>
                                  setState(() => _selectedId = null),
                              onExport: () => _exportUsers([
                                selected,
                              ], 'user-${selected.userId}.json'),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _UserDetail extends StatefulWidget {
  final AppState state;
  final UserRecord user;
  final VoidCallback onDeleted;
  final VoidCallback onExport;
  const _UserDetail({
    required this.state,
    required this.user,
    required this.onDeleted,
    required this.onExport,
  });

  @override
  State<_UserDetail> createState() => _UserDetailState();
}

class _UserDetailState extends State<_UserDetail> {
  late final TextEditingController _firstName;
  late final TextEditingController _phone;
  late final TextEditingController _tags;

  @override
  void initState() {
    super.initState();
    _firstName = TextEditingController(text: widget.user.firstName);
    _phone = TextEditingController(text: widget.user.phone);
    _tags = TextEditingController(text: widget.user.tags);
  }

  @override
  void didUpdateWidget(_UserDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user.userId != widget.user.userId) {
      _firstName.text = widget.user.firstName;
      _phone.text = widget.user.phone;
      _tags.text = widget.user.tags;
    }
  }

  @override
  void dispose() {
    _firstName.dispose();
    _phone.dispose();
    _tags.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final created = DateTime.fromMillisecondsSinceEpoch(user.createdAt);
    return GlassCard(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              user.displayName,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            SelectableText(
              'user_id: ${user.userId}\nchat_id: ${user.chatId}\n'
              'یوزرنیم: ${user.username.isEmpty ? '—' : '@${user.username}'}\n'
              'شماره: ${user.phone.isEmpty ? '—' : user.phone}'
              '${user.phone.isNotEmpty ? (user.phoneIsOwn ? ' (شماره خودش)' : ' (مخاطب دیگر)') : ''}\n'
              'لوکیشن: ${user.lat == null ? '—' : '${user.lat}, ${user.lng}'}\n'
              'عضویت: ${created.year}-${created.month.toString().padLeft(2, '0')}-${created.day.toString().padLeft(2, '0')}',
              style: const TextStyle(color: Colors.white70),
            ),
            if (user.settings.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                'داده‌های اختصاصی (اسکریپت/تنظیمات):',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              SelectableText(
                const JsonEncoder.withIndent('  ').convert(user.settings),
                style: const TextStyle(
                  fontFamily: 'Consolas',
                  fontSize: 12,
                  color: Colors.white60,
                ),
              ),
            ],
            const Divider(height: 28),
            TextField(
              controller: _firstName,
              decoration: const InputDecoration(
                labelText: 'نام',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _phone,
              decoration: const InputDecoration(
                labelText: 'شماره تلفن',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tags,
              decoration: const InputDecoration(
                labelText: 'تگ‌ها (با ویرگول جدا کنید)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                GlassButton(
                  label: 'ذخیره تغییرات',
                  icon: Icons.save,
                  primary: true,
                  onPressed: () async {
                    user.firstName = _firstName.text.trim();
                    user.phone = _phone.text.trim();
                    user.tags = _tags.text.trim();
                    await widget.state.saveUser(user);
                    if (context.mounted) showSnack(context, 'ذخیره شد. ✅');
                  },
                ),
                GlassButton(
                  label: 'خروجی JSON',
                  icon: Icons.download,
                  onPressed: widget.onExport,
                ),
                GlassButton(
                  label: 'حذف کاربر',
                  icon: Icons.delete_outline,
                  onPressed: () async {
                    final ok = await confirmDialog(
                      context,
                      'حذف کاربر',
                      '«${user.displayName}» و وضعیت فرمش حذف شوند؟',
                    );
                    if (!ok) return;
                    await widget.state.deleteUser(user.userId);
                    widget.onDeleted();
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Scripts (JavaScript editor)
// ---------------------------------------------------------------------------

/// Lightweight JS syntax highlighting without extra dependencies: a
/// [TextEditingController] that colors tokens via one regex in
/// [buildTextSpan]. Editing, selection and undo behave exactly like a
/// plain controller; partial/unterminated code simply stays uncolored
/// instead of crashing. Groups: 1 comment, 2 string, 3 number,
/// 4 keyword, 5 bridge/built-in API, 6 function call.
class JsCodeController extends TextEditingController {
  JsCodeController({super.text});

  static final RegExp _token = RegExp(
    r"(//[^\n]*|/\*[\s\S]*?\*/)"
    r"|('(?:\\.|[^'\\\n])*'|"
    r'"(?:\\.|[^"\\\n])*"|'
    r'`(?:\\.|[^`\\])*`)'
    r'|(\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b)'
    r'|\b(const|let|var|function|return|if|else|for|while|do|switch|case|'
    r'break|continue|new|typeof|instanceof|in|of|try|catch|finally|throw|'
    r'async|await|class|extends|this|null|undefined|true|false)\b'
    r'|\b(sendMessage|sendFile|editMessage|getUserData|setUserData|'
    r'showMenu|startForm|log|storage|event|console|JSON|Math|Object|'
    r'Array|String|Number|Boolean|Promise|Date)\b'
    r'|(\b[A-Za-z_$][\w$]*(?=\s*\())',
  );

  static const _commentColor = Color(0xFF7A8699);
  static const _stringColor = Color(0xFF9ECE6A);
  static const _numberColor = Color(0xFFFF9E64);
  static const _keywordColor = Color(0xFFC792EA);
  static const _bridgeColor = Color(0xFF4FC3F7);
  static const _callColor = Color(0xFF82AAFF);

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    if (text.isEmpty) return TextSpan(style: base, text: text);
    final spans = <TextSpan>[];
    var last = 0;
    for (final match in _token.allMatches(text)) {
      if (match.start > last) {
        spans.add(TextSpan(text: text.substring(last, match.start)));
      }
      final tokenStyle = switch (match) {
        _ when match.group(1) != null => const TextStyle(
          color: _commentColor,
          fontStyle: FontStyle.italic,
        ),
        _ when match.group(2) != null => const TextStyle(color: _stringColor),
        _ when match.group(3) != null => const TextStyle(color: _numberColor),
        _ when match.group(4) != null => const TextStyle(color: _keywordColor),
        _ when match.group(5) != null => const TextStyle(
          color: _bridgeColor,
          fontWeight: FontWeight.w600,
        ),
        _ => const TextStyle(color: _callColor),
      };
      spans.add(TextSpan(text: match.group(0), style: tokenStyle));
      last = match.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last)));
    }
    return TextSpan(style: base, children: spans);
  }
}

class ScriptsPage extends StatefulWidget {
  final AppState state;
  const ScriptsPage(this.state, {super.key});

  @override
  State<ScriptsPage> createState() => _ScriptsPageState();
}

class _ScriptsPageState extends State<ScriptsPage> {
  String? _selectedId;
  final _codeController = JsCodeController();
  final _nameController = TextEditingController();
  final _descController = TextEditingController();

  AppState get state => widget.state;
  ScriptRecord? get _selected => state.scriptById(_selectedId ?? '');

  @override
  void dispose() {
    _codeController.dispose();
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  void _select(ScriptRecord script) {
    setState(() {
      _selectedId = script.id;
      _nameController.text = script.name;
      _descController.text = script.description;
      _codeController.text = script.code;
    });
  }

  Future<void> _saveSelected() async {
    final script = _selected;
    if (script == null) return;
    script.name = _nameController.text.trim().isEmpty
        ? 'اسکریپت بدون نام'
        : _nameController.text.trim();
    script.description = _descController.text;
    script.code = _codeController.text;
    await state.saveScripts();
    if (mounted) showSnack(context, 'اسکریپت ذخیره شد. ✅');
  }

  Future<void> _runTest() async {
    final script = _selected;
    if (script == null) return;
    await _saveSelected();
    state.log.add('🧩 اجرای آزمایشی «${script.name}» با رویداد سلام…');
    final firstUser = state.users.firstOrNull;
    await state.runScript(script, {
      'type': script.events.isNotEmpty
          ? script.events.first
          : ScriptEvent.onMessage,
      'chatId': firstUser?.chatId ?? 0,
      'userId': firstUser?.userId ?? 0,
      'text': 'سلام',
      'data': 'test',
    });
    if (mounted) {
      showSnack(context, 'اجرا شد؛ نتیجه و خطاها در لاگ داشبورد دیده می‌شود.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final selected = _selected;
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionTitle(
                'اسکریپت‌های JavaScript',
                subtitle: 'اجرای محلی با QuickJS — فقط API پل مجاز است؛ بدون دسترسی به فایل، شبکه یا دستور سیستم',
                trailing: GlassButton(
                  label: 'اسکریپت جدید',
                  icon: Icons.add,
                  primary: true,
                  onPressed: () async {
                    final script = ScriptRecord(
                      id: newId('script'),
                      name: 'اسکریپت جدید',
                      code: sampleScriptCode,
                      events: [ScriptEvent.onMessage],
                    );
                    state.scripts.add(script);
                    await state.saveScripts();
                    _select(script);
                  },
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 290,
                      child: GlassCard(
                        padding: const EdgeInsets.all(8),
                        child: state.scripts.isEmpty
                            ? const Center(child: Text('اسکریپتی نیست.'))
                            : ListView.builder(
                                itemCount: state.scripts.length,
                                itemBuilder: (context, i) {
                                  final script = state.scripts[i];
                                  return ListTile(
                                    selected: script.id == _selectedId,
                                    selectedTileColor: const Color(0xFF2AABEE)
                                        .withValues(alpha: 0.15),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    leading: Icon(
                                      Icons.code,
                                      color: script.enabled
                                          ? Colors.greenAccent
                                          : Colors.white38,
                                    ),
                                    title: Text(script.name),
                                    subtitle: Text(
                                      '${script.enabled ? 'فعال' : 'غیرفعال'} • ${script.events.join(', ')}',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    onTap: () => _select(script),
                                    trailing: Switch(
                                      value: script.enabled,
                                      onChanged: (v) async {
                                        script.enabled = v;
                                        await state.saveScripts();
                                        setState(() {});
                                      },
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: selected == null
                          ? const GlassCard(
                              child: Center(
                                child: Text('یک اسکریپت را انتخاب کنید.'),
                              ),
                            )
                          : _editor(selected),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _editor(ScriptRecord script) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'نام اسکریپت',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _descController,
                  decoration: const InputDecoration(
                    labelText: 'توضیح',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            children: [
              for (final event in ScriptEvent.all)
                FilterChip(
                  label: Text(event, style: const TextStyle(fontSize: 12)),
                  selected: script.events.contains(event),
                  onSelected: (v) async {
                    if (v) {
                      script.events.add(event);
                    } else {
                      script.events.remove(event);
                    }
                    await state.saveScripts();
                    setState(() {});
                  },
                ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                controller: _codeController,
                expands: true,
                maxLines: null,
                minLines: null,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(
                  fontFamily: 'Consolas',
                  fontSize: 13.5,
                  height: 1.45,
                  color: Color(0xFFE6EDF3),
                ),
                decoration: const InputDecoration(
                  hintText: '// JavaScript code…',
                  border: OutlineInputBorder(),
                  filled: true,
                  fillColor: Color(0x66000000),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${_codeController.text.split('\n').length} خط — API پل: '
            'sendMessage, sendFile, editMessage, getUserData, setUserData, '
            'showMenu, startForm, log, storage.get/set',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              GlassButton(
                label: 'ذخیره',
                icon: Icons.save,
                primary: true,
                onPressed: _saveSelected,
              ),
              GlassButton(
                label: 'اجرای آزمایشی (سلام)',
                icon: Icons.play_arrow,
                onPressed: _runTest,
              ),
              GlassButton(
                label: 'حذف اسکریپت',
                icon: Icons.delete_outline,
                onPressed: () async {
                  final ok = await confirmDialog(
                    context,
                    'حذف اسکریپت',
                    '«${script.name}» حذف شود؟',
                  );
                  if (!ok) return;
                  state.scripts.removeWhere((s) => s.id == script.id);
                  await state.saveScripts();
                  setState(() => _selectedId = null);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
