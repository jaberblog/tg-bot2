import 'dart:convert';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../services.dart';
import 'glass.dart';

// ---------------------------------------------------------------------------
// Dashboard
// ---------------------------------------------------------------------------

class DashboardPage extends StatelessWidget {
  final AppState state;
  const DashboardPage(this.state, {super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle(
                'داشبورد',
                subtitle: 'وضعیت ربات، آمار و لاگ زنده',
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _statCard(
                    Icons.smart_toy,
                    'ربات',
                    state.botUsername.isEmpty
                        ? state.statusLabel
                        : '@${state.botUsername} — ${state.statusLabel}',
                  ),
                  _statCard(Icons.people, 'کاربران', '${state.userCount}'),
                  _statCard(
                    Icons.assignment_turned_in,
                    'پاسخ فرم‌ها',
                    '${state.submissionCount}',
                  ),
                  _statCard(
                    Icons.forum,
                    'پیام‌های امروز',
                    '${state.messagesToday}',
                  ),
                  _statCard(
                    Icons.menu,
                    'دکمه‌های منو',
                    '${state.menus.length}',
                  ),
                  _statCard(
                    Icons.code,
                    'اسکریپت فعال',
                    '${state.scripts.where((s) => s.enabled).length} از ${state.scripts.length}',
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: GlassCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.terminal, size: 18),
                          const SizedBox(width: 8),
                          const Text(
                            'لاگ زنده',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: 'کپی لاگ',
                            icon: const Icon(Icons.copy, size: 18),
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: state.log.lines.join('\n')),
                              );
                              if (context.mounted) {
                                showSnack(context, 'لاگ کپی شد.');
                              }
                            },
                          ),
                          IconButton(
                            tooltip: 'پاک کردن لاگ',
                            icon: const Icon(Icons.delete_sweep, size: 18),
                            onPressed: state.log.clear,
                          ),
                        ],
                      ),
                      const Divider(),
                      Expanded(
                        child: ListenableBuilder(
                          listenable: state.log,
                          builder: (context, _) {
                            final lines = state.log.lines;
                            if (lines.isEmpty) {
                              return const Center(
                                child: Text(
                                  'هنوز لاگی نیست.',
                                  style: TextStyle(color: Colors.white54),
                                ),
                              );
                            }
                            return ListView.builder(
                              reverse: true,
                              itemCount: lines.length,
                              itemBuilder: (context, i) {
                                final line = lines[lines.length - 1 - i];
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 1,
                                  ),
                                  child: SelectableText(
                                    line,
                                    style: const TextStyle(
                                      fontFamily: 'Consolas',
                                      fontSize: 12.5,
                                      color: Colors.white70,
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _statCard(IconData icon, String label, String value) {
    return SizedBox(
      width: 215,
      child: GlassCard(
        child: Row(
          children: [
            Icon(icon, color: const Color(0xFF2AABEE)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                  Text(
                    value,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Quick send (text + files + album, drag & drop)
// ---------------------------------------------------------------------------

class SendPage extends StatefulWidget {
  final AppState state;
  const SendPage(this.state, {super.key});

  @override
  State<SendPage> createState() => _SendPageState();
}

class _SendPageState extends State<SendPage> {
  final _chatIdController = TextEditingController();
  final _textController = TextEditingController();
  final _captionController = TextEditingController();
  final List<String> _files = [];
  String _parseMode = '';
  bool _disablePreview = false;
  bool _dragging = false;
  bool _sending = false;
  double? _progress;

  AppState get state => widget.state;

  @override
  void dispose() {
    _chatIdController.dispose();
    _textController.dispose();
    _captionController.dispose();
    super.dispose();
  }

  int? get _chatId => int.tryParse(_chatIdController.text.trim());

  Future<void> _pickFiles() async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      for (final file in picked) {
        final path = file.path;
        if (path != null && !_files.contains(path)) _files.add(path);
      }
      setState(() {});
    } catch (e) {
      if (mounted) showSnack(context, 'انتخاب فایل ناموفق بود: $e');
    }
  }

  Future<void> _sendText() async {
    final chatId = _chatId;
    if (chatId == null) {
      showSnack(context, 'chat_id معتبر وارد کنید (عدد).');
      return;
    }
    if (_textController.text.trim().isEmpty) {
      showSnack(context, 'متن پیام خالی است.');
      return;
    }
    setState(() => _sending = true);
    try {
      await state.sendText(
        chatId,
        _textController.text,
        parseMode: _parseMode,
        disablePreview: _disablePreview,
      );
      state.log.add('📤 پیام متنی ارسال شد به $chatId');
      if (mounted) showSnack(context, 'پیام ارسال شد. ✅');
    } catch (e) {
      if (mounted) showSnack(context, 'ارسال ناموفق: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendFiles({required bool album}) async {
    final chatId = _chatId;
    if (chatId == null) {
      showSnack(context, 'chat_id معتبر وارد کنید (عدد).');
      return;
    }
    if (_files.isEmpty) {
      showSnack(context, 'ابتدا فایل انتخاب کنید یا روی پنجره بکشید.');
      return;
    }
    setState(() {
      _sending = true;
      _progress = 0;
    });
    try {
      if (album) {
        await state.sendAlbum(
          chatId,
          _files,
          caption: _captionController.text,
          onProgress: (p) => setState(() => _progress = p),
        );
      } else {
        for (final path in _files) {
          await state.sendFilePath(
            chatId,
            path,
            caption: _captionController.text,
            onProgress: (p) => setState(() => _progress = p),
          );
        }
      }
      if (mounted) showSnack(context, 'فایل‌ها ارسال شدند. ✅');
    } catch (e) {
      if (mounted) showSnack(context, 'ارسال فایل ناموفق: $e');
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DropTarget(
      onDragDone: (detail) {
        setState(() {
          for (final file in detail.files) {
            if (!_files.contains(file.path)) _files.add(file.path);
          }
        });
      },
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionTitle(
              'ارسال سریع',
              subtitle:
                  'متن، فایل تکی یا آلبوم (۲ تا ۱۰ فایل) — حداکثر ۵۰ مگابایت',
            ),
            const SizedBox(height: 16),
            GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _chatIdController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'chat_id گیرنده',
                            hintText: 'مثلاً 123456789',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ListenableBuilder(
                          listenable: state,
                          builder: (context, _) {
                            return DropdownButtonFormField<int>(
                              decoration: const InputDecoration(
                                labelText: 'یا انتخاب از کاربران',
                                border: OutlineInputBorder(),
                              ),
                              items: state.users
                                  .map(
                                    (u) => DropdownMenuItem(
                                      value: u.chatId,
                                      child: Text(
                                        '${u.displayName} (${u.chatId})',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  _chatIdController.text = '$v';
                                }
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _textController,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'متن پیام',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      SizedBox(
                        width: 200,
                        child: DropdownButtonFormField<String>(
                          initialValue: _parseMode,
                          decoration: const InputDecoration(
                            labelText: 'قالب متن',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: '',
                              child: Text('متن ساده'),
                            ),
                            DropdownMenuItem(
                              value: 'MarkdownV2',
                              child: Text('MarkdownV2'),
                            ),
                            DropdownMenuItem(
                              value: 'HTML',
                              child: Text('HTML'),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _parseMode = v ?? ''),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: SwitchListTile(
                          title: const Text('غیرفعال کردن پیش‌نمایش لینک'),
                          value: _disablePreview,
                          onChanged: (v) => setState(() => _disablePreview = v),
                        ),
                      ),
                      GlassButton(
                        label: 'ارسال متن',
                        icon: Icons.send,
                        primary: true,
                        onPressed: _sending ? null : _sendText,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _dragging
                            ? const Color(0xFF2AABEE)
                            : Colors.white24,
                        width: _dragging ? 2 : 1,
                      ),
                      color: _dragging
                          ? const Color(0xFF2AABEE).withValues(alpha: 0.08)
                          : Colors.transparent,
                    ),
                    child: Column(
                      children: [
                        const Icon(Icons.cloud_upload_outlined, size: 36),
                        const SizedBox(height: 8),
                        const Text(
                          'فایل‌ها را اینجا بکشید و رها کنید، یا انتخاب کنید',
                        ),
                        const SizedBox(height: 10),
                        GlassButton(
                          label: 'انتخاب فایل',
                          icon: Icons.folder_open,
                          onPressed: _pickFiles,
                        ),
                      ],
                    ),
                  ),
                  if (_files.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    ..._files.map((path) => _fileRow(path)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _captionController,
                      decoration: const InputDecoration(
                        labelText: 'کپشن (اختیاری)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (_progress != null) ...[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(value: _progress),
                    Text(
                      'در حال آپلود… ${((_progress ?? 0) * 100).toStringAsFixed(0)}٪',
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    children: [
                      GlassButton(
                        label: 'ارسال فایل‌ها (تکی)',
                        icon: Icons.upload_file,
                        primary: true,
                        onPressed: _sending
                            ? null
                            : () => _sendFiles(album: false),
                      ),
                      GlassButton(
                        label: 'ارسال به‌صورت آلبوم',
                        icon: Icons.photo_library,
                        onPressed: _sending || _files.length < 2
                            ? null
                            : () => _sendFiles(album: true),
                      ),
                      if (_files.isNotEmpty)
                        GlassButton(
                          label: 'پاک کردن لیست',
                          icon: Icons.clear_all,
                          onPressed: () => setState(_files.clear),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fileRow(String path) {
    final name = path.split(Platform.pathSeparator).last;
    final kind = fileKindForName(name);
    final file = File(path);
    final size = file.existsSync() ? file.lengthSync() : 0;
    final tooBig = size > BotApi.maxUploadBytes;
    return ListTile(
      dense: true,
      leading: kind == 'photo' && file.existsSync()
          ? ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.file(file, width: 44, height: 44, fit: BoxFit.cover),
            )
          : Icon(switch (kind) {
              'video' => Icons.movie,
              'audio' || 'voice' => Icons.audiotrack,
              'photo' || 'animation' => Icons.image,
              _ => Icons.description,
            }),
      title: Text(name, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${formatBytes(size)} — $kind${tooBig ? ' — ⚠️ بزرگ‌تر از ۵۰ مگابایت!' : ''}',
        style: TextStyle(color: tooBig ? Colors.redAccent : Colors.white60),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.close, size: 18),
        onPressed: () => setState(() => _files.remove(path)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Settings (token + general)
// ---------------------------------------------------------------------------

class SettingsPage extends StatefulWidget {
  final AppState state;
  const SettingsPage(this.state, {super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _tokenController = TextEditingController();
  final _welcomeController = TextEditingController();
  bool _obscure = true;
  bool _busy = false;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _tokenController.text = state.token;
    _welcomeController.text = state.welcomeText;
  }

  @override
  void dispose() {
    _tokenController.dispose();
    _welcomeController.dispose();
    super.dispose();
  }

  Future<void> _validateAndSave() async {
    final token = _tokenController.text.trim();
    if (token.isEmpty) {
      showSnack(context, 'توکن خالی است.');
      return;
    }
    setState(() => _busy = true);
    try {
      final me = await state.validateToken(token);
      await state.setToken(token);
      state.botUsername = me.username;
      state.botName = me.name;
      state.log.add('✅ توکن معتبر است: @${me.username} (${me.name})');
      if (mounted) {
        showSnack(context, 'توکن ذخیره شد: @${me.username}');
      }
    } catch (e) {
      if (mounted) showSnack(context, 'اعتبارسنجی ناموفق: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle(
                'تنظیمات',
                subtitle:
                    'توکن ربات و تنظیمات عمومی — همه‌چیز محلی ذخیره می‌شود',
              ),
              const SizedBox(height: 16),
              GlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'توکن ربات تلگرام',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'توکن را از @BotFather بگیرید. توکن به‌صورت امن روی همین سیستم ذخیره می‌شود و هرگز در لاگ چاپ نمی‌شود.',
                      style: TextStyle(color: Colors.white60),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _tokenController,
                      obscureText: _obscure,
                      decoration: InputDecoration(
                        labelText: 'Bot Token',
                        hintText: '123456789:AA...',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscure ? Icons.visibility : Icons.visibility_off,
                          ),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                    ),
                    if (state.botUsername.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'ربات فعلی: @${state.botUsername} (${state.botName})',
                        style: const TextStyle(color: Colors.greenAccent),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      children: [
                        GlassButton(
                          label: 'اعتبارسنجی و ذخیره',
                          icon: Icons.verified_user,
                          primary: true,
                          onPressed: _busy ? null : _validateAndSave,
                        ),
                        GlassButton(
                          label: 'حذف توکن',
                          icon: Icons.delete_outline,
                          onPressed: _busy
                              ? null
                              : () async {
                                  if (state.polling) state.stopBot();
                                  await state.setToken('');
                                  _tokenController.clear();
                                  if (context.mounted) {
                                    showSnack(context, 'توکن حذف شد.');
                                  }
                                },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              GlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'عمومی',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    SwitchListTile(
                      title: const Text('رابط کاربری فارسی (RTL)'),
                      subtitle: const Text(
                        'خاموش = English (LTR) برای برچسب‌های اصلی',
                      ),
                      value: state.localeFa,
                      onChanged: (v) async {
                        state.localeFa = v;
                        await state.saveSettings();
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _welcomeController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'متن خوش‌آمد منوی اصلی (/start)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: state.rootKeyboardType,
                            decoration: const InputDecoration(
                              labelText: 'نوع کیبورد منوی اصلی',
                              border: OutlineInputBorder(),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'inline',
                                child: Text('Inline (شیشه‌ای/کلاسیک)'),
                              ),
                              DropdownMenuItem(
                                value: 'reply',
                                child: Text('Reply Keyboard'),
                              ),
                            ],
                            onChanged: (v) async {
                              state.rootKeyboardType = v ?? 'inline';
                              await state.saveSettings();
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: state.rootColumns,
                            decoration: const InputDecoration(
                              labelText: 'دکمه در هر ردیف (منوی اصلی)',
                              border: OutlineInputBorder(),
                            ),
                            items: [1, 2, 3, 4]
                                .map(
                                  (c) => DropdownMenuItem(
                                    value: c,
                                    child: Text('$c'),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) async {
                              state.rootColumns = v ?? 2;
                              await state.saveSettings();
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    GlassButton(
                      label: 'ذخیره متن خوش‌آمد',
                      icon: Icons.save,
                      onPressed: () async {
                        state.welcomeText = _welcomeController.text;
                        await state.saveSettings();
                        if (context.mounted) {
                          showSnack(context, 'ذخیره شد. ✅');
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    SelectableText(
                      'مسیر دیتابیس محلی:\n${state.dbPath}',
                      style: const TextStyle(color: Colors.white60),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'نکته‌ها: اتصال فقط با Long Polling است و هیچ پورت ورودی باز نمی‌شود. '
                      'دکمه‌های شماره/لوکیشن فقط در چت خصوصی کار می‌کنند. '
                      'افکت شیشه‌ای در UI اپ است؛ تلگرام دکمه استاندارد نشان می‌دهد.',
                      style: TextStyle(color: Colors.white60),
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

/// Saves [content] to a user-chosen file. Returns true on success.
Future<bool> saveTextFile(
  BuildContext context,
  String fileName,
  String content,
) async {
  try {
    final output = await FilePicker.saveFile(
      dialogTitle: 'ذخیره فایل',
      fileName: fileName,
      bytes: utf8.encode(content),
    );
    return output != null;
  } catch (e) {
    if (context.mounted) showSnack(context, 'ذخیره فایل ناموفق بود: $e');
    return false;
  }
}

/// Picks a text file and returns its content, or null.
Future<String?> pickTextFile(BuildContext context) async {
  try {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return null;
    final bytes = await files.first.readAsBytes();
    return utf8.decode(bytes);
  } catch (e) {
    if (context.mounted) showSnack(context, 'خواندن فایل ناموفق بود: $e');
    return null;
  }
}
