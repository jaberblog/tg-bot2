import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' hide log;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:quickjs_engine/quickjs_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'models.dart';

// ---------------------------------------------------------------------------
// Log
// ---------------------------------------------------------------------------

class LogService extends ChangeNotifier {
  final List<String> lines = [];

  void add(String message) {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp = '${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
    // Never log anything that looks like a bot token.
    final safe = message.replaceAll(
      RegExp(r'\b\d{6,}:[A-Za-z0-9_-]{20,}\b'),
      '***TOKEN***',
    );
    lines.add('[$stamp] $safe');
    if (lines.length > 500) lines.removeRange(0, lines.length - 500);
    notifyListeners();
  }

  void clear() {
    lines.clear();
    notifyListeners();
  }
}

// ---------------------------------------------------------------------------
// Token storage (secure storage with shared_preferences fallback)
// ---------------------------------------------------------------------------

class TokenStore {
  static const _key = 'telegram_bot_token';
  final FlutterSecureStorage _secure = const FlutterSecureStorage();

  Future<String?> read() async {
    try {
      final v = await _secure.read(key: _key);
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {
      // fall through to prefs
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_key);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String token) async {
    try {
      await _secure.write(key: _key, value: token);
      // Remove any plaintext fallback copy.
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
      return;
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, token);
    }
  }

  Future<void> delete() async {
    try {
      await _secure.delete(key: _key);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }
}

// ---------------------------------------------------------------------------
// App state + database
// ---------------------------------------------------------------------------

enum BotStatus { disconnected, connecting, connected }

class AppState extends ChangeNotifier {
  final LogService log = LogService();
  final TokenStore tokenStore = TokenStore();

  Database? db;
  String dbPath = '';
  bool ready = false;
  String initError = '';

  String token = '';
  String botUsername = '';
  String botName = '';
  BotStatus status = BotStatus.disconnected;
  bool polling = false;
  int _offset = 0;
  int _backoffSeconds = 2;

  List<MenuNode> menus = [];
  List<FormDefinition> forms = [];
  List<ScriptRecord> scripts = [];
  List<UserRecord> users = [];

  // Settings
  bool localeFa = true;
  String welcomeText =
      'سلام! 👋 به ربات خوش آمدید. یکی از گزینه‌ها را انتخاب کنید:';
  String rootKeyboardType = 'inline';
  int rootColumns = 2;

  // Per-chat runtime helpers
  final Map<int, String?> _currentMenuParent = {};
  final Map<int, String> _pendingNodeByChat = {};

  int get userCount => users.length;
  int submissionCount = 0;
  int messagesToday = 0;

  String get statusLabel => switch (status) {
    BotStatus.connected => 'متصل',
    BotStatus.connecting => 'در حال اتصال…',
    BotStatus.disconnected => 'قطع',
  };

  Future<void> init() async {
    try {
      sqfliteFfiInit();
      final dir = await getApplicationSupportDirectory();
      dbPath = '${dir.path}${Platform.pathSeparator}telegram_bot_manager.db';
      db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (database, version) async {
            await database.execute('''
              CREATE TABLE users(
                user_id INTEGER PRIMARY KEY,
                chat_id INTEGER,
                first_name TEXT, last_name TEXT, username TEXT,
                phone TEXT, phone_is_own INTEGER,
                lat REAL, lng REAL,
                tags TEXT, settings_json TEXT,
                created_at INTEGER, updated_at INTEGER
              )''');
            await database.execute('''
              CREATE TABLE interactions(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER, direction TEXT, kind TEXT,
                text TEXT, created_at INTEGER
              )''');
            await database.execute('''
              CREATE TABLE form_state(
                user_id INTEGER PRIMARY KEY,
                form_id TEXT, step_index INTEGER,
                answers_json TEXT, updated_at INTEGER
              )''');
            await database.execute('''
              CREATE TABLE submissions(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER, form_id TEXT, form_name TEXT,
                answers_json TEXT, created_at INTEGER
              )''');
            await database.execute(
              'CREATE TABLE kv(key TEXT PRIMARY KEY, value TEXT)',
            );
          },
        ),
      );
      await _loadAll();
      token = await tokenStore.read() ?? '';
      ready = true;
      log.add('اپ آماده است. دیتابیس محلی: $dbPath');
      if (token.isNotEmpty) {
        log.add('توکن ذخیره‌شده پیدا شد؛ برای اتصال «شروع ربات» را بزنید.');
      }
    } catch (e) {
      initError = '$e';
      log.add('خطا در راه‌اندازی: $e');
    }
    notifyListeners();
  }

  Future<String?> kvGet(String key) async {
    final rows = await db?.query(
      'kv',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows == null || rows.isEmpty) return null;
    return rows.first['value']?.toString();
  }

  Future<void> kvSet(String key, String value) async {
    await db?.insert('kv', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _loadAll() async {
    final menusJson = await kvGet('menus');
    if (menusJson != null) {
      menus = (jsonDecode(menusJson) as List)
          .whereType<Map>()
          .map((e) => MenuNode.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } else {
      menus = defaultMenu();
      await saveMenus();
    }
    final formsJson = await kvGet('forms');
    if (formsJson != null) {
      forms = (jsonDecode(formsJson) as List)
          .whereType<Map>()
          .map((e) => FormDefinition.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } else {
      forms = [sampleForm()];
      await saveForms();
    }
    final scriptsJson = await kvGet('scripts');
    if (scriptsJson != null) {
      scripts = (jsonDecode(scriptsJson) as List)
          .whereType<Map>()
          .map((e) => ScriptRecord.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } else {
      scripts = [sampleScript()];
      await saveScripts();
    }
    final settingsJson = await kvGet('settings');
    if (settingsJson != null) {
      final s = Map<String, dynamic>.from(jsonDecode(settingsJson) as Map);
      localeFa = s['localeFa'] != false;
      welcomeText = (s['welcomeText'] ?? welcomeText).toString();
      rootKeyboardType = (s['rootKeyboardType'] ?? 'inline').toString();
      rootColumns = (s['rootColumns'] as num?)?.toInt() ?? 2;
    }
    _offset = int.tryParse(await kvGet('update_offset') ?? '') ?? 0;
    await refreshUsers();
    await refreshStats();
  }

  Future<void> saveMenus() async {
    await kvSet('menus', jsonEncode(menus.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<void> saveForms() async {
    await kvSet('forms', jsonEncode(forms.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<void> saveScripts() async {
    await kvSet('scripts', jsonEncode(scripts.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<void> saveSettings() async {
    await kvSet(
      'settings',
      jsonEncode({
        'localeFa': localeFa,
        'welcomeText': welcomeText,
        'rootKeyboardType': rootKeyboardType,
        'rootColumns': rootColumns,
      }),
    );
    notifyListeners();
  }

  Future<void> refreshUsers() async {
    final rows = await db?.query('users', orderBy: 'updated_at DESC');
    users = (rows ?? []).map((r) => UserRecord.fromJson(r)).toList();
    notifyListeners();
  }

  Future<void> refreshStats() async {
    try {
      final subs = await db?.rawQuery('SELECT COUNT(*) AS c FROM submissions');
      submissionCount = (subs?.first['c'] as num?)?.toInt() ?? 0;
      final startOfDay = DateTime(
        DateTime.now().year,
        DateTime.now().month,
        DateTime.now().day,
      ).millisecondsSinceEpoch;
      final msgs = await db?.rawQuery(
        'SELECT COUNT(*) AS c FROM interactions WHERE created_at >= ?',
        [startOfDay],
      );
      messagesToday = (msgs?.first['c'] as num?)?.toInt() ?? 0;
    } catch (_) {}
    notifyListeners();
  }

  Future<UserRecord> upsertUser({
    required int userId,
    required int chatId,
    String firstName = '',
    String lastName = '',
    String username = '',
  }) async {
    final existing = users.where((u) => u.userId == userId).firstOrNull;
    final now = DateTime.now().millisecondsSinceEpoch;
    final record =
        existing ?? UserRecord(userId: userId, chatId: chatId, createdAt: now);
    record.chatId = chatId;
    if (firstName.isNotEmpty) record.firstName = firstName;
    if (lastName.isNotEmpty) record.lastName = lastName;
    if (username.isNotEmpty) record.username = username;
    record.updatedAt = now;
    await db?.insert(
      'users',
      record.toJson(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    if (existing == null) {
      users.insert(0, record);
    }
    notifyListeners();
    return record;
  }

  Future<void> saveUser(UserRecord record) async {
    record.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await db?.insert(
      'users',
      record.toJson(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await refreshUsers();
  }

  Future<void> deleteUser(int userId) async {
    await db?.delete('users', where: 'user_id = ?', whereArgs: [userId]);
    await db?.delete('form_state', where: 'user_id = ?', whereArgs: [userId]);
    await refreshUsers();
  }

  Future<void> addInteraction(
    int userId,
    String direction,
    String kind,
    String text,
  ) async {
    try {
      await db?.insert('interactions', {
        'user_id': userId,
        'direction': direction,
        'kind': kind,
        'text': text.length > 1000 ? text.substring(0, 1000) : text,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {}
  }

  /// Public wrapper so extensions in this library can notify listeners.
  void refresh() => notifyListeners();

  FormDefinition? formById(String id) =>
      forms.where((f) => f.id == id).firstOrNull;
  ScriptRecord? scriptById(String id) =>
      scripts.where((s) => s.id == id).firstOrNull;
}

// ---------------------------------------------------------------------------
// Telegram Bot API (direct HTTPS, no server, Long Polling)
// ---------------------------------------------------------------------------

class TelegramException implements Exception {
  final String message;
  final int? errorCode;
  TelegramException(this.message, [this.errorCode]);
  @override
  String toString() => message;
}

extension BotApi on AppState {
  Uri _apiUri(String method) =>
      Uri.parse('https://api.telegram.org/bot$token/$method');

  Future<Map<String, dynamic>> api(
    String method,
    Map<String, dynamic> params,
  ) async {
    final response = await http
        .post(
          _apiUri(method),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(params),
        )
        .timeout(const Duration(seconds: 40));
    return _decodeApi(response.body, response.statusCode);
  }

  Map<String, dynamic> _decodeApi(String body, int statusCode) {
    Map<String, dynamic> decoded;
    try {
      decoded = Map<String, dynamic>.from(jsonDecode(body) as Map);
    } catch (_) {
      throw TelegramException('پاسخ نامعتبر از تلگرام (HTTP $statusCode)');
    }
    if (decoded['ok'] != true) {
      final code = (decoded['error_code'] as num?)?.toInt();
      final desc = (decoded['description'] ?? 'خطای نامشخص').toString();
      if (code == 409) {
        throw TelegramException(
          'تعارض اتصال (409): نمونه دیگری از این ربات در حال اجراست یا Webhook فعال است. نمونه دیگر را ببندید و دوباره تلاش کنید.',
          code,
        );
      }
      if (code == 401) {
        throw TelegramException(
          'توکن نامعتبر است (401). توکن را از @BotFather بررسی کنید.',
          code,
        );
      }
      throw TelegramException('خطای تلگرام: $desc', code);
    }
    return decoded;
  }

  /// Validates [candidate] with getMe. Returns (username, name).
  Future<({String username, String name})> validateToken(
    String candidate,
  ) async {
    final uri = Uri.parse('https://api.telegram.org/bot$candidate/getMe');
    final response = await http.get(uri).timeout(const Duration(seconds: 20));
    final decoded = _decodeApi(response.body, response.statusCode);
    final result = Map<String, dynamic>.from(decoded['result'] as Map);
    return (
      username: (result['username'] ?? '').toString(),
      name: (result['first_name'] ?? '').toString(),
    );
  }

  Future<void> setToken(String value) async {
    token = value.trim();
    if (token.isEmpty) {
      await tokenStore.delete();
      botUsername = '';
      botName = '';
    } else {
      await tokenStore.write(token);
    }
    refresh();
  }

  Future<void> startBot() async {
    if (polling) return;
    if (token.isEmpty) {
      log.add('⚠️ ابتدا توکن ربات را در تنظیمات وارد کنید.');
      return;
    }
    status = BotStatus.connecting;
    refresh();
    try {
      final me = await validateToken(token);
      botUsername = me.username;
      botName = me.name;
      // Long Polling requires no active webhook.
      try {
        await api('deleteWebhook', {'drop_pending_updates': false});
      } catch (e) {
        log.add('حذف Webhook ناموفق بود: $e');
      }
      polling = true;
      status = BotStatus.connected;
      _backoffSeconds = 2;
      log.add('✅ ربات @${me.username} متصل شد (Long Polling).');
      refresh();
      unawaited(_pollLoop());
    } catch (e) {
      status = BotStatus.disconnected;
      log.add('❌ اتصال ناموفق: $e');
      refresh();
    }
  }

  void stopBot() {
    polling = false;
    status = BotStatus.disconnected;
    log.add(
      '⏹ ربات متوقف شد. (درخواست Long Polling جاری تا پایان مهلتش تمام می‌شود.)',
    );
    refresh();
  }

  Future<void> _pollLoop() async {
    while (polling) {
      try {
        final uri = _apiUri('getUpdates').replace(
          queryParameters: {
            'timeout': '25',
            'offset': '$_offset',
            'allowed_updates': jsonEncode(['message', 'callback_query']),
          },
        );
        final response = await http
            .get(uri)
            .timeout(const Duration(seconds: 35));
        final decoded = _decodeApi(response.body, response.statusCode);
        _backoffSeconds = 2;
        final updates = (decoded['result'] as List?) ?? [];
        for (final raw in updates) {
          if (!polling) break;
          final update = Map<String, dynamic>.from(raw as Map);
          final updateId = (update['update_id'] as num).toInt();
          _offset = max(_offset, updateId + 1);
          await kvSet('update_offset', '$_offset');
          try {
            await handleUpdate(update);
          } catch (e) {
            log.add('خطا در پردازش آپدیت $updateId: $e');
          }
        }
      } catch (e) {
        if (!polling) break;
        log.add(
          '⚠️ خطای شبکه/Polling: $e — تلاش مجدد تا $_backoffSeconds ثانیه دیگر.',
        );
        await Future<void>.delayed(Duration(seconds: _backoffSeconds));
        _backoffSeconds = min(_backoffSeconds * 2, 60);
      }
    }
  }

  // --- Sending -------------------------------------------------------------

  Future<int?> sendText(
    int chatId,
    String text, {
    String parseMode = '',
    bool disablePreview = false,
    Map<String, dynamic>? replyMarkup,
  }) async {
    final params = <String, dynamic>{
      'chat_id': chatId,
      'text': text.isEmpty ? ' ' : text,
      if (parseMode.isNotEmpty) 'parse_mode': parseMode,
      if (disablePreview) 'link_preview_options': {'is_disabled': true},
      if (replyMarkup != null) 'reply_markup': replyMarkup,
    };
    final res = await api('sendMessage', params);
    final result = res['result'];
    await addInteraction(chatId, 'out', 'text', text);
    if (result is Map) return (result['message_id'] as num?)?.toInt();
    return null;
  }

  Future<void> editText(int chatId, int messageId, String text) async {
    await api('editMessageText', {
      'chat_id': chatId,
      'message_id': messageId,
      'text': text,
    });
  }

  Future<void> answerCallback(String callbackId, [String text = '']) async {
    try {
      await api('answerCallbackQuery', {
        'callback_query_id': callbackId,
        if (text.isNotEmpty) 'text': text,
      });
    } catch (_) {}
  }

  /// Multipart upload with byte-level progress. [files] maps form field
  /// name -> local path. Returns decoded API response.
  Future<Map<String, dynamic>> _upload(
    String method,
    Map<String, String> fields,
    Map<String, String> files, {
    void Function(double progress)? onProgress,
  }) async {
    final boundary = '----TbmBoundary${DateTime.now().microsecondsSinceEpoch}';
    final chunks = <List<int>>[];
    var total = 0;
    void addChunk(List<int> bytes) {
      chunks.add(bytes);
      total += bytes.length;
    }

    for (final entry in fields.entries) {
      addChunk(
        utf8.encode(
          '--$boundary\r\nContent-Disposition: form-data; name="${entry.key}"\r\n\r\n${entry.value}\r\n',
        ),
      );
    }
    for (final entry in files.entries) {
      final file = File(entry.value);
      final name = entry.value.split(Platform.pathSeparator).last;
      addChunk(
        utf8.encode(
          '--$boundary\r\nContent-Disposition: form-data; name="${entry.key}"; filename="$name"\r\nContent-Type: application/octet-stream\r\n\r\n',
        ),
      );
      addChunk(await file.readAsBytes());
      addChunk(utf8.encode('\r\n'));
    }
    addChunk(utf8.encode('--$boundary--\r\n'));

    final request = http.StreamedRequest('POST', _apiUri(method));
    request.headers['Content-Type'] = 'multipart/form-data; boundary=$boundary';
    request.contentLength = total;
    final responseFuture = request.send();
    var sent = 0;
    for (final chunk in chunks) {
      // Slice large chunks so progress moves smoothly.
      var offset = 0;
      while (offset < chunk.length) {
        final end = min(offset + 256 * 1024, chunk.length);
        request.sink.add(chunk.sublist(offset, end));
        sent += end - offset;
        offset = end;
        if (onProgress != null && total > 0) onProgress(sent / total);
      }
    }
    await request.sink.close();
    final streamed = await responseFuture.timeout(const Duration(minutes: 5));
    final body = await streamed.stream.bytesToString();
    return _decodeApi(body, streamed.statusCode);
  }

  static const int maxUploadBytes = 50 * 1024 * 1024;

  /// Sends one local file, choosing the Bot API method by extension.
  Future<void> sendFilePath(
    int chatId,
    String path, {
    String caption = '',
    void Function(double progress)? onProgress,
  }) async {
    final file = File(path);
    if (!await file.exists()) {
      throw TelegramException('فایل پیدا نشد: $path');
    }
    final size = await file.length();
    if (size > maxUploadBytes) {
      throw TelegramException(
        'حجم فایل ${formatBytes(size)} است و از محدودیت ۵۰ مگابایتی Bot API بیشتر است.',
      );
    }
    final name = path.split(Platform.pathSeparator).last;
    final kind = fileKindForName(name);
    final method = switch (kind) {
      'photo' => 'sendPhoto',
      'video' => 'sendVideo',
      'audio' => 'sendAudio',
      'voice' => 'sendVoice',
      'animation' => 'sendAnimation',
      _ => 'sendDocument',
    };
    await _upload(
      method,
      {'chat_id': '$chatId', if (caption.isNotEmpty) 'caption': caption},
      {kind: path},
      onProgress: onProgress,
    );
    await addInteraction(chatId, 'out', kind, name);
    log.add('📤 $kind ارسال شد به $chatId: $name (${formatBytes(size)})');
  }

  /// Sends 2-10 files as an album (sendMediaGroup).
  Future<void> sendAlbum(
    int chatId,
    List<String> paths, {
    String caption = '',
    void Function(double progress)? onProgress,
  }) async {
    if (paths.length < 2 || paths.length > 10) {
      throw TelegramException('آلبوم باید بین ۲ تا ۱۰ فایل داشته باشد.');
    }
    final media = <Map<String, dynamic>>[];
    final files = <String, String>{};
    for (var i = 0; i < paths.length; i++) {
      final path = paths[i];
      final size = await File(path).length();
      if (size > maxUploadBytes) {
        throw TelegramException(
          'فایل ${path.split(Platform.pathSeparator).last} از ۵۰ مگابایت بزرگ‌تر است.',
        );
      }
      var kind = fileKindForName(path);
      if (kind == 'voice' || kind == 'animation') kind = 'document';
      media.add({
        'type': kind,
        'media': 'attach://file$i',
        if (i == 0 && caption.isNotEmpty) 'caption': caption,
      });
      files['file$i'] = path;
    }
    await _upload(
      'sendMediaGroup',
      {'chat_id': '$chatId', 'media': jsonEncode(media)},
      files,
      onProgress: onProgress,
    );
    await addInteraction(chatId, 'out', 'album', '${paths.length} فایل');
    log.add('📤 آلبوم ${paths.length} فایلی ارسال شد به $chatId');
  }
}

// ---------------------------------------------------------------------------
// Menu runtime + update handling
// ---------------------------------------------------------------------------

extension MenuRuntime on AppState {
  Map<String, dynamic> _inlineKeyboard(
    List<MenuNode> children,
    int columns,
    String? parentId,
  ) {
    final rows = <List<Map<String, dynamic>>>[];
    var row = <Map<String, dynamic>>[];
    for (final node in children) {
      row.add({
        'text': node.title,
        if (node.actionType == MenuAction.url && node.url.isNotEmpty)
          'url': node.url
        else
          'callback_data': 'menu:${node.id}',
      });
      if (row.length >= max(1, columns)) {
        rows.add(row);
        row = [];
      }
    }
    if (row.isNotEmpty) rows.add(row);
    if (parentId != null) {
      final parent = nodeById(menus, parentId);
      rows.add([
        {
          'text': '⬅️ بازگشت',
          'callback_data': 'back:${parent?.parentId ?? 'root'}',
        },
      ]);
    }
    return {'inline_keyboard': rows};
  }

  Map<String, dynamic> _replyKeyboard(
    List<MenuNode> children,
    int columns,
    MenuNode? parentNode,
    bool isRoot,
  ) {
    final rows = <List<Map<String, dynamic>>>[];
    var row = <Map<String, dynamic>>[];
    for (final node in children) {
      row.add({
        'text': node.title,
        if (node.actionType == MenuAction.requestContact)
          'request_contact': true,
        if (node.actionType == MenuAction.requestLocation)
          'request_location': true,
      });
      if (row.length >= max(1, columns)) {
        rows.add(row);
        row = [];
      }
    }
    if (row.isNotEmpty) rows.add(row);
    if (!isRoot) {
      rows.add([
        {'text': '⬅️ بازگشت'},
      ]);
    }
    return {
      'keyboard': rows,
      'resize_keyboard': parentNode?.resizeKeyboard ?? true,
      'one_time_keyboard': parentNode?.oneTimeKeyboard ?? false,
      'selective': parentNode?.selective ?? false,
    };
  }

  /// Shows children of [parentId] (null = root menu).
  Future<void> sendMenu(int chatId, String? parentId, {String? text}) async {
    final parentNode = nodeById(menus, parentId);
    final children = childrenOf(menus, parentId);
    _currentMenuParent[chatId] = parentId;
    final message =
        text ??
        (parentNode != null && parentNode.text.isNotEmpty
            ? parentNode.text
            : parentId == null
            ? welcomeText
            : parentNode?.title ?? 'منو');
    if (children.isEmpty) {
      await sendText(chatId, '$message\n\n(این منو هنوز دکمه‌ای ندارد.)');
      return;
    }
    final keyboardType = parentNode?.keyboardType ?? rootKeyboardType;
    final columns = parentNode?.columns ?? rootColumns;
    final markup = keyboardType == 'reply'
        ? _replyKeyboard(children, columns, parentNode, parentId == null)
        : _inlineKeyboard(children, columns, parentId);
    await sendText(chatId, message, replyMarkup: markup);
  }

  Future<void> runNodeAction(int chatId, int userId, MenuNode node) async {
    switch (node.actionType) {
      case MenuAction.submenu:
        await sendMenu(chatId, node.id);
      case MenuAction.text:
        await sendText(
          chatId,
          node.text.isEmpty ? node.title : node.text,
          replyMarkup: _inlineKeyboard(const [], 1, node.parentId),
        );
      case MenuAction.file:
        if (node.filePath.isEmpty) {
          await sendText(chatId, 'برای این دکمه فایلی تنظیم نشده است.');
        } else {
          await sendFilePath(chatId, node.filePath, caption: node.text);
        }
      case MenuAction.form:
        if (node.formId.isEmpty || formById(node.formId) == null) {
          await sendText(chatId, 'فرم این دکمه پیدا نشد.');
        } else {
          await startForm(chatId, userId, node.formId);
        }
      case MenuAction.script:
        await dispatchScriptEvent(ScriptEvent.onButtonAction, {
          'type': ScriptEvent.onButtonAction,
          'chatId': chatId,
          'userId': userId,
          'nodeId': node.id,
          'title': node.title,
        }, onlyScriptId: node.scriptId.isEmpty ? null : node.scriptId);
      case MenuAction.requestContact:
      case MenuAction.requestLocation:
        _pendingNodeByChat[chatId] = node.id;
        final isContact = node.actionType == MenuAction.requestContact;
        await sendText(
          chatId,
          node.text.isNotEmpty
              ? node.text
              : isContact
              ? 'لطفاً با دکمه زیر شماره‌تان را به اشتراک بگذارید. (فقط در چت خصوصی کار می‌کند.)'
              : 'لطفاً با دکمه زیر موقعیت مکانی‌تان را بفرستید. (فقط در چت خصوصی کار می‌کند.)',
          replyMarkup: {
            'keyboard': [
              [
                {
                  'text': node.title,
                  if (isContact) 'request_contact': true,
                  if (!isContact) 'request_location': true,
                },
              ],
              [
                {'text': '⬅️ بازگشت'},
              ],
            ],
            'resize_keyboard': true,
            'one_time_keyboard': true,
          },
        );
      case MenuAction.url:
        await sendText(chatId, node.url.isEmpty ? node.title : node.url);
      default:
        await sendMenu(chatId, node.id);
    }
  }

  Future<void> handleUpdate(Map<String, dynamic> update) async {
    if (update['callback_query'] is Map) {
      await _handleCallback(
        Map<String, dynamic>.from(update['callback_query'] as Map),
      );
      return;
    }
    if (update['message'] is Map) {
      await _handleMessage(Map<String, dynamic>.from(update['message'] as Map));
    }
  }

  Future<UserRecord> _userFrom(Map<String, dynamic> from, int chatId) {
    return upsertUser(
      userId: (from['id'] as num).toInt(),
      chatId: chatId,
      firstName: (from['first_name'] ?? '').toString(),
      lastName: (from['last_name'] ?? '').toString(),
      username: (from['username'] ?? '').toString(),
    );
  }

  Future<void> _handleCallback(Map<String, dynamic> callback) async {
    final from = Map<String, dynamic>.from(callback['from'] as Map);
    final message = callback['message'] is Map
        ? Map<String, dynamic>.from(callback['message'] as Map)
        : <String, dynamic>{};
    final chat = message['chat'] is Map
        ? Map<String, dynamic>.from(message['chat'] as Map)
        : <String, dynamic>{};
    final chatId = (chat['id'] as num?)?.toInt() ?? (from['id'] as num).toInt();
    final user = await _userFrom(from, chatId);
    final data = (callback['data'] ?? '').toString();
    await answerCallback((callback['id'] ?? '').toString());
    await addInteraction(user.userId, 'in', 'callback', data);
    log.add('🔘 کلیک ${user.displayName}: $data');

    if (data.startsWith('menu:')) {
      final node = nodeById(menus, data.substring(5));
      if (node != null) await runNodeAction(chatId, user.userId, node);
      return;
    }
    if (data.startsWith('back:')) {
      final target = data.substring(5);
      await sendMenu(chatId, target == 'root' ? null : target);
      return;
    }
    if (await handleFormCallback(chatId, user.userId, data)) return;
    await dispatchScriptEvent(ScriptEvent.onCallback, {
      'type': ScriptEvent.onCallback,
      'chatId': chatId,
      'userId': user.userId,
      'data': data,
    });
  }

  Future<void> _handleMessage(Map<String, dynamic> message) async {
    final from = message['from'] is Map
        ? Map<String, dynamic>.from(message['from'] as Map)
        : <String, dynamic>{};
    final chat = Map<String, dynamic>.from(message['chat'] as Map);
    final chatId = (chat['id'] as num).toInt();
    final chatType = (chat['type'] ?? 'private').toString();
    if (from.isEmpty) return;
    final user = await _userFrom(from, chatId);
    final text = (message['text'] ?? '').toString();

    // --- Contact ---
    if (message['contact'] is Map) {
      final contact = Map<String, dynamic>.from(message['contact'] as Map);
      final phone = (contact['phone_number'] ?? '').toString();
      final contactUserId = (contact['user_id'] as num?)?.toInt();
      final isOwn = contactUserId != null && contactUserId == user.userId;
      if (isOwn) {
        user.phone = phone;
        user.phoneIsOwn = true;
      } else {
        // Someone else's contact: store separately in settings.
        user.settings['other_contact'] = {
          'phone': phone,
          'name': '${contact['first_name'] ?? ''} ${contact['last_name'] ?? ''}'
              .trim(),
          'user_id': contactUserId,
        };
      }
      await saveUser(user);
      await addInteraction(user.userId, 'in', 'contact', phone);
      log.add(
        '📱 شماره دریافت شد از ${user.displayName}${isOwn ? ' (شماره خودش)' : ' (مخاطب دیگر)'}',
      );
      await dispatchScriptEvent(ScriptEvent.onContact, {
        'type': ScriptEvent.onContact,
        'chatId': chatId,
        'userId': user.userId,
        'contact': {'phone': phone, 'isOwn': isOwn},
      });
      if (await continueFormWithValue(
        chatId,
        user.userId,
        phone,
        kind: 'phone',
      )) {
        return;
      }
      await sendText(
        chatId,
        isOwn ? '✅ شماره‌تان ثبت شد. ممنون!' : '✅ مخاطب دریافت و ذخیره شد.',
      );
      await sendMenu(chatId, null, text: 'گزینه بعدی را انتخاب کنید:');
      return;
    }

    // --- Location ---
    if (message['location'] is Map) {
      final loc = Map<String, dynamic>.from(message['location'] as Map);
      final lat = (loc['latitude'] as num).toDouble();
      final lng = (loc['longitude'] as num).toDouble();
      user.lat = lat;
      user.lng = lng;
      await saveUser(user);
      await addInteraction(user.userId, 'in', 'location', '$lat,$lng');
      log.add('📍 لوکیشن دریافت شد از ${user.displayName}: $lat, $lng');
      await dispatchScriptEvent(ScriptEvent.onLocation, {
        'type': ScriptEvent.onLocation,
        'chatId': chatId,
        'userId': user.userId,
        'location': {'lat': lat, 'lng': lng},
      });
      if (await continueFormWithValue(chatId, user.userId, {
        'lat': lat,
        'lng': lng,
      }, kind: 'location')) {
        return;
      }
      await sendText(chatId, '✅ موقعیت مکانی‌تان ثبت شد. ممنون!');
      await sendMenu(chatId, null, text: 'گزینه بعدی را انتخاب کنید:');
      return;
    }

    // --- File (for form file_upload steps) ---
    final fileInfo = _extractFile(message);
    if (fileInfo != null) {
      await addInteraction(user.userId, 'in', fileInfo.kind, fileInfo.fileId);
      log.add('📎 فایل ${fileInfo.kind} از ${user.displayName} دریافت شد.');
      if (await continueFormWithValue(chatId, user.userId, {
        'file_id': fileInfo.fileId,
        'file_name': fileInfo.fileName,
        'file_size': fileInfo.fileSize,
        'kind': fileInfo.kind,
      }, kind: 'file')) {
        return;
      }
      await sendText(chatId, 'فایل‌تان دریافت شد. ✅');
      return;
    }

    if (text.isEmpty) return;
    await addInteraction(user.userId, 'in', 'text', text);
    log.add('💬 ${user.displayName}: $text');
    await refreshStats();

    final command = text.trim().split(' ').first.split('@').first;
    if (command == '/start') {
      await sendMenu(chatId, null);
      return;
    }
    if (command == '/menu') {
      await sendMenu(chatId, null);
      return;
    }
    if (command == '/cancel') {
      await cancelForm(chatId, user.userId);
      await sendMenu(chatId, null, text: 'لغو شد. منوی اصلی:');
      return;
    }
    if (command == '/resume') {
      if (!await resumeForm(chatId, user.userId)) {
        await sendText(chatId, 'فرم نیمه‌کاره‌ای ندارید.');
        await sendMenu(chatId, null);
      }
      return;
    }
    if (text.trim() == '⬅️ بازگشت' || text.trim() == 'بازگشت') {
      final current = _currentMenuParent[chatId];
      final parent = nodeById(menus, current);
      await sendMenu(chatId, parent?.parentId);
      return;
    }

    // Active form consumes plain text answers first.
    if (await continueFormWithText(chatId, user.userId, text)) return;

    // Reply-keyboard button matched by title (current menu first, then all).
    final currentChildren = childrenOf(menus, _currentMenuParent[chatId]);
    MenuNode? matched;
    for (final n in [...currentChildren, ...menus]) {
      if (n.title == text.trim()) {
        matched = n;
        break;
      }
    }
    if (matched != null) {
      await runNodeAction(chatId, user.userId, matched);
      return;
    }

    await dispatchScriptEvent(ScriptEvent.onMessage, {
      'type': ScriptEvent.onMessage,
      'chatId': chatId,
      'userId': user.userId,
      'text': text,
      'chatType': chatType,
    });
  }

  ({String kind, String fileId, String fileName, int fileSize})? _extractFile(
    Map<String, dynamic> message,
  ) {
    if (message['document'] is Map) {
      final d = Map<String, dynamic>.from(message['document'] as Map);
      return (
        kind: 'document',
        fileId: (d['file_id'] ?? '').toString(),
        fileName: (d['file_name'] ?? 'document').toString(),
        fileSize: (d['file_size'] as num?)?.toInt() ?? 0,
      );
    }
    if (message['photo'] is List && (message['photo'] as List).isNotEmpty) {
      final sizes = message['photo'] as List;
      final p = Map<String, dynamic>.from(sizes.last as Map);
      return (
        kind: 'photo',
        fileId: (p['file_id'] ?? '').toString(),
        fileName: 'photo.jpg',
        fileSize: (p['file_size'] as num?)?.toInt() ?? 0,
      );
    }
    for (final kind in ['video', 'audio', 'voice', 'animation']) {
      if (message[kind] is Map) {
        final d = Map<String, dynamic>.from(message[kind] as Map);
        return (
          kind: kind,
          fileId: (d['file_id'] ?? '').toString(),
          fileName: (d['file_name'] ?? kind).toString(),
          fileSize: (d['file_size'] as num?)?.toInt() ?? 0,
        );
      }
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Form runtime (state persisted in SQLite after every step)
// ---------------------------------------------------------------------------

class _FormState {
  String formId;
  int stepIndex;
  Map<String, dynamic> answers;
  _FormState(this.formId, this.stepIndex, this.answers);
}

extension FormRuntime on AppState {
  Future<_FormState?> _loadFormState(int userId) async {
    final rows = await db?.query(
      'form_state',
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    if (rows == null || rows.isEmpty) return null;
    final r = rows.first;
    Map<String, dynamic> answers = {};
    try {
      answers = Map<String, dynamic>.from(
        jsonDecode((r['answers_json'] ?? '{}').toString()) as Map,
      );
    } catch (_) {}
    return _FormState(
      (r['form_id'] ?? '').toString(),
      (r['step_index'] as num?)?.toInt() ?? 0,
      answers,
    );
  }

  Future<void> _saveFormState(int userId, _FormState state) async {
    await db?.insert('form_state', {
      'user_id': userId,
      'form_id': state.formId,
      'step_index': state.stepIndex,
      'answers_json': jsonEncode(state.answers),
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _clearFormState(int userId) async {
    await db?.delete('form_state', where: 'user_id = ?', whereArgs: [userId]);
  }

  Future<void> startForm(int chatId, int userId, String formId) async {
    final form = formById(formId);
    if (form == null) {
      await sendText(chatId, 'فرم پیدا نشد.');
      return;
    }
    if (form.steps.isEmpty) {
      await sendText(chatId, 'این فرم هنوز سؤالی ندارد.');
      return;
    }
    final state = _FormState(formId, 0, {});
    state.stepIndex = nextStepIndex(form, 0, state.answers);
    await _saveFormState(userId, state);
    log.add('📝 فرم «${form.name}» برای کاربر $userId شروع شد.');
    await dispatchScriptEvent(ScriptEvent.onFormStart, {
      'type': ScriptEvent.onFormStart,
      'chatId': chatId,
      'userId': userId,
      'formId': formId,
    });
    final intro = form.description.isNotEmpty
        ? '📝 ${form.name}\n${form.description}'
        : '📝 ${form.name}';
    await sendText(chatId, intro);
    await _askStep(chatId, userId, form, state);
  }

  Future<bool> resumeForm(int chatId, int userId) async {
    final state = await _loadFormState(userId);
    if (state == null) return false;
    final form = formById(state.formId);
    if (form == null) {
      await _clearFormState(userId);
      return false;
    }
    await sendText(chatId, 'ادامه فرم «${form.name}» از همان‌جا که مانده بود:');
    await _askStep(chatId, userId, form, state);
    return true;
  }

  Future<void> cancelForm(int chatId, int userId) async {
    await _clearFormState(userId);
  }

  Map<String, dynamic> _formNavKeyboard() => {
    'inline_keyboard': [
      [
        {'text': '⬅️ مرحله قبل', 'callback_data': 'form:back'},
        {'text': '💾 پیش‌نویس', 'callback_data': 'form:draft'},
        {'text': '✖️ انصراف', 'callback_data': 'form:cancel'},
      ],
    ],
  };

  Future<void> _askStep(
    int chatId,
    int userId,
    FormDefinition form,
    _FormState state,
  ) async {
    if (state.stepIndex >= form.steps.length) {
      await _finishForm(chatId, userId, form, state);
      return;
    }
    final step = form.steps[state.stepIndex];
    final progress = '(${state.stepIndex + 1}/${form.steps.length})';
    var question = '$progress ${step.title}';
    if (step.hint.isNotEmpty) question += '\n${step.hint}';
    if (!step.required) question += '\n(اختیاری — برای رد شدن «-» بفرستید)';

    switch (step.type) {
      case FormStepType.singleChoice:
        final rows = <List<Map<String, dynamic>>>[];
        for (var i = 0; i < step.options.length; i++) {
          rows.add([
            {'text': step.options[i], 'callback_data': 'fchoice:$i'},
          ]);
        }
        rows.addAll(
          (_formNavKeyboard()['inline_keyboard'] as List)
              .cast<List<Map<String, dynamic>>>(),
        );
        await sendText(
          chatId,
          question,
          replyMarkup: {'inline_keyboard': rows},
        );
      case FormStepType.multiChoice:
        final selected = ((state.answers['__multi'] as List?) ?? [])
            .cast<dynamic>();
        final rows = <List<Map<String, dynamic>>>[];
        for (var i = 0; i < step.options.length; i++) {
          final mark = selected.contains(i) ? '✅ ' : '⬜ ';
          rows.add([
            {'text': '$mark${step.options[i]}', 'callback_data': 'fmulti:$i'},
          ]);
        }
        rows.add([
          {'text': '✔️ ثبت انتخاب‌ها', 'callback_data': 'fmulti:done'},
        ]);
        rows.addAll(
          (_formNavKeyboard()['inline_keyboard'] as List)
              .cast<List<Map<String, dynamic>>>(),
        );
        await sendText(
          chatId,
          '$question\n(چند گزینه را انتخاب و ثبت کنید)',
          replyMarkup: {'inline_keyboard': rows},
        );
      case FormStepType.phone:
        await sendText(
          chatId,
          question,
          replyMarkup: {
            'keyboard': [
              [
                {'text': '📱 ارسال شماره من', 'request_contact': true},
              ],
              [
                {'text': '✖️ انصراف از فرم'},
              ],
            ],
            'resize_keyboard': true,
            'one_time_keyboard': true,
          },
        );
      case FormStepType.location:
        await sendText(
          chatId,
          question,
          replyMarkup: {
            'keyboard': [
              [
                {'text': '📍 ارسال لوکیشن من', 'request_location': true},
              ],
              [
                {'text': '✖️ انصراف از فرم'},
              ],
            ],
            'resize_keyboard': true,
            'one_time_keyboard': true,
          },
        );
      case FormStepType.fileUpload:
        var extra = '\nلطفاً فایل را ارسال کنید.';
        if (step.allowedExtensions.isNotEmpty) {
          extra += ' پسوندهای مجاز: ${step.allowedExtensions}';
        }
        extra += ' حداکثر حجم: ${step.maxFileMb} مگابایت.';
        await sendText(
          chatId,
          question + extra,
          replyMarkup: _formNavKeyboard(),
        );
      case FormStepType.date:
        await sendText(
          chatId,
          '$question\nتاریخ را مثل 2026-12-15 بفرستید.',
          replyMarkup: _formNavKeyboard(),
        );
      default:
        await sendText(chatId, question, replyMarkup: _formNavKeyboard());
    }
  }

  Future<void> _advance(
    int chatId,
    int userId,
    FormDefinition form,
    _FormState state,
    FormStep step,
    Object? value,
  ) async {
    state.answers[step.id] = value;
    state.answers.remove('__multi');
    await dispatchScriptEvent(ScriptEvent.onFormStep, {
      'type': ScriptEvent.onFormStep,
      'chatId': chatId,
      'userId': userId,
      'formId': form.id,
      'stepId': step.id,
      'answers': state.answers,
    });
    state.stepIndex = nextStepIndex(form, state.stepIndex + 1, state.answers);
    await _saveFormState(userId, state);
    await _askStep(chatId, userId, form, state);
  }

  /// Returns true when an active form consumed this text.
  Future<bool> continueFormWithText(int chatId, int userId, String text) async {
    final state = await _loadFormState(userId);
    if (state == null) return false;
    final form = formById(state.formId);
    if (form == null || state.stepIndex >= form.steps.length) return false;
    final step = form.steps[state.stepIndex];

    if (text.trim() == '✖️ انصراف از فرم') {
      await _clearFormState(userId);
      await sendText(chatId, 'فرم لغو شد.');
      await sendMenu(chatId, null);
      return true;
    }
    // Choice / location / file steps are answered via buttons or attachments.
    if (step.type == FormStepType.singleChoice ||
        step.type == FormStepType.multiChoice) {
      await sendText(chatId, 'لطفاً از دکمه‌های زیر سؤال انتخاب کنید.');
      await _askStep(chatId, userId, form, state);
      return true;
    }
    if (step.type == FormStepType.location) {
      if (!step.required && text.trim() == '-') {
        await _advance(chatId, userId, form, state, step, '');
        return true;
      }
      await sendText(
        chatId,
        'لطفاً با دکمه «ارسال لوکیشن من» موقعیت را بفرستید.',
      );
      return true;
    }
    if (step.type == FormStepType.fileUpload) {
      if (!step.required && text.trim() == '-') {
        await _advance(chatId, userId, form, state, step, '');
        return true;
      }
      await sendText(chatId, 'لطفاً فایل را ارسال کنید.');
      return true;
    }
    final raw = (!step.required && text.trim() == '-') ? '' : text;
    final result = validateAnswer(step, raw);
    if (result.error != null) {
      await sendText(chatId, '⚠️ ${result.error}');
      await _askStep(chatId, userId, form, state);
      return true;
    }
    await _advance(chatId, userId, form, state, step, result.value);
    return true;
  }

  /// Contact / location / file arriving while a form waits for that kind.
  /// [kind] is 'phone' | 'location' | 'file'.
  Future<bool> continueFormWithValue(
    int chatId,
    int userId,
    Object value, {
    required String kind,
  }) async {
    final state = await _loadFormState(userId);
    if (state == null) return false;
    final form = formById(state.formId);
    if (form == null || state.stepIndex >= form.steps.length) return false;
    final step = form.steps[state.stepIndex];

    if (kind == 'phone' && step.type == FormStepType.phone) {
      final result = validateAnswer(step, value.toString());
      if (result.error != null) {
        await sendText(chatId, '⚠️ ${result.error}');
        return true;
      }
      await _advance(chatId, userId, form, state, step, result.value);
      return true;
    }
    if (kind == 'location' && step.type == FormStepType.location) {
      await _advance(chatId, userId, form, state, step, value);
      return true;
    }
    if (kind == 'file' && step.type == FormStepType.fileUpload) {
      final info = Map<String, dynamic>.from(value as Map);
      final size = (info['file_size'] as num?)?.toInt() ?? 0;
      if (size > step.maxFileMb * 1024 * 1024) {
        await sendText(
          chatId,
          '⚠️ حجم فایل از حد مجاز ${step.maxFileMb} مگابایت بیشتر است.',
        );
        return true;
      }
      if (step.allowedExtensions.isNotEmpty) {
        final allowed = step.allowedExtensions
            .split(',')
            .map((e) => e.trim().toLowerCase().replaceAll('.', ''))
            .where((e) => e.isNotEmpty)
            .toSet();
        final ext = (info['file_name'] ?? '')
            .toString()
            .split('.')
            .last
            .toLowerCase();
        if (allowed.isNotEmpty && !allowed.contains(ext)) {
          await sendText(
            chatId,
            '⚠️ این پسوند مجاز نیست. پسوندهای مجاز: ${step.allowedExtensions}',
          );
          return true;
        }
      }
      await _advance(chatId, userId, form, state, step, info);
      return true;
    }
    return false;
  }

  /// Form-related inline callbacks. Returns true when handled.
  Future<bool> handleFormCallback(int chatId, int userId, String data) async {
    if (!data.startsWith('form:') &&
        !data.startsWith('fchoice:') &&
        !data.startsWith('fmulti:')) {
      return false;
    }
    final state = await _loadFormState(userId);
    if (state == null) {
      await sendText(chatId, 'فرم فعالی ندارید.');
      return true;
    }
    final form = formById(state.formId);
    if (form == null) return true;

    if (data == 'form:cancel') {
      await _clearFormState(userId);
      await sendText(chatId, 'فرم لغو شد.');
      await sendMenu(chatId, null);
      return true;
    }
    if (data == 'form:draft') {
      await _saveFormState(userId, state);
      await sendText(
        chatId,
        '💾 پیش‌نویس ذخیره شد. هر وقت خواستید با دستور /resume یا از منو ادامه بدهید.',
      );
      return true;
    }
    if (data == 'form:back') {
      var idx = state.stepIndex - 1;
      while (idx > 0 && shouldSkipStep(form.steps[idx], state.answers)) {
        idx--;
      }
      state.stepIndex = max(0, idx);
      state.answers.remove('__multi');
      await _saveFormState(userId, state);
      await _askStep(chatId, userId, form, state);
      return true;
    }
    if (state.stepIndex >= form.steps.length) return true;
    final step = form.steps[state.stepIndex];

    if (data.startsWith('fchoice:')) {
      final i = int.tryParse(data.substring(8)) ?? -1;
      if (i < 0 || i >= step.options.length) return true;
      await _advance(chatId, userId, form, state, step, step.options[i]);
      return true;
    }
    if (data.startsWith('fmulti:')) {
      final rest = data.substring(7);
      final selected = ((state.answers['__multi'] as List?) ?? [])
          .cast<dynamic>()
          .toList();
      if (rest == 'done') {
        if (step.required && selected.isEmpty) {
          await sendText(chatId, '⚠️ حداقل یک گزینه انتخاب کنید.');
          return true;
        }
        final values = selected
            .map((e) => step.options[(e as num).toInt()])
            .toList();
        await _advance(chatId, userId, form, state, step, values);
        return true;
      }
      final i = int.tryParse(rest) ?? -1;
      if (i < 0 || i >= step.options.length) return true;
      if (selected.contains(i)) {
        selected.remove(i);
      } else {
        selected.add(i);
      }
      state.answers['__multi'] = selected;
      await _saveFormState(userId, state);
      await _askStep(chatId, userId, form, state);
      return true;
    }
    return true;
  }

  Future<void> _finishForm(
    int chatId,
    int userId,
    FormDefinition form,
    _FormState state,
  ) async {
    final answers = Map<String, dynamic>.from(state.answers)..remove('__multi');
    await db?.insert('submissions', {
      'user_id': userId,
      'form_id': form.id,
      'form_name': form.name,
      'answers_json': jsonEncode(answers),
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
    await _clearFormState(userId);
    await refreshStats();
    final summary = answersSummary(form, answers);
    await sendText(
      chatId,
      '✅ فرم «${form.name}» با موفقیت ثبت شد. ممنون!\n\nخلاصه پاسخ‌های شما:\n$summary',
    );
    log.add('✅ پاسخ فرم «${form.name}» از کاربر $userId ثبت شد.');
    final adminId = int.tryParse(form.adminChatId.trim());
    if (adminId != null) {
      try {
        await sendText(
          adminId,
          '📥 پاسخ جدید فرم «${form.name}»\nکاربر: $userId\n\n$summary',
        );
      } catch (e) {
        log.add('ارسال پاسخ فرم به ادمین ناموفق بود: $e');
      }
    }
    await dispatchScriptEvent(ScriptEvent.onFormSubmit, {
      'type': ScriptEvent.onFormSubmit,
      'chatId': chatId,
      'userId': userId,
      'formId': form.id,
      'answers': answers,
    });
    await sendMenu(chatId, null, text: 'منوی اصلی:');
  }

  Future<List<FormSubmission>> loadSubmissions({
    String? formId,
    int? userId,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (formId != null && formId.isNotEmpty) {
      where.add('form_id = ?');
      args.add(formId);
    }
    if (userId != null) {
      where.add('user_id = ?');
      args.add(userId);
    }
    final rows = await db?.query(
      'submissions',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC',
    );
    return (rows ?? []).map((r) {
      Map<String, dynamic> answers = {};
      try {
        answers = Map<String, dynamic>.from(
          jsonDecode((r['answers_json'] ?? '{}').toString()) as Map,
        );
      } catch (_) {}
      return FormSubmission(
        id: (r['id'] as num).toInt(),
        userId: (r['user_id'] as num).toInt(),
        formId: (r['form_id'] ?? '').toString(),
        formName: (r['form_name'] ?? '').toString(),
        answers: answers,
        createdAt: (r['created_at'] as num?)?.toInt(),
      );
    }).toList();
  }
}

// ---------------------------------------------------------------------------
// JavaScript scripts (QuickJS, local only, restricted bridge)
// ---------------------------------------------------------------------------

extension ScriptEngine on AppState {
  String _jsPrelude(
    Map<String, dynamic> userData,
    Map<String, dynamic> storage,
  ) {
    return '''
var __nativeSendMessage = (typeof sendMessage === 'function') ? sendMessage : null;
var __handlers = {};
function __register(name, fn) {
  if (!__handlers[name]) __handlers[name] = [];
  __handlers[name].push(fn);
}
function onMessage(fn) { __register('onMessage', fn); }
function onCallback(fn) { __register('onCallback', fn); }
function onContact(fn) { __register('onContact', fn); }
function onLocation(fn) { __register('onLocation', fn); }
function onFormStart(fn) { __register('onFormStart', fn); }
function onFormStep(fn) { __register('onFormStep', fn); }
function onFormSubmit(fn) { __register('onFormSubmit', fn); }
function onButtonAction(fn) { __register('onButtonAction', fn); }
var __userData = ${jsonEncode(userData)};
var __storage = ${jsonEncode(storage)};
function __bridge(payload) {
  try { if (__nativeSendMessage) __nativeSendMessage('bridge', JSON.stringify(payload)); } catch (e) {}
}
// Assignment (not a declaration) so it does not hoist over and replace
// the native bridge sendMessage before __nativeSendMessage captures it.
sendMessage = function (chatId, text, options) {
  __bridge({action: 'sendMessage', chatId: chatId, text: String(text), options: options || {}});
};
function sendFile(chatId, filePath, options) {
  __bridge({action: 'sendFile', chatId: chatId, filePath: String(filePath), options: options || {}});
}
function editMessage(chatId, messageId, text) {
  __bridge({action: 'editMessage', chatId: chatId, messageId: messageId, text: String(text)});
}
function getUserData(chatId) { return __userData; }
function setUserData(chatId, key, value) {
  __userData[key] = value;
  __bridge({action: 'setUserData', chatId: chatId, key: String(key), value: value});
}
function showMenu(chatId, menuId) {
  __bridge({action: 'showMenu', chatId: chatId, menuId: menuId || null});
}
function startForm(chatId, formId) {
  __bridge({action: 'startForm', chatId: chatId, formId: String(formId)});
}
function log() {
  var parts = [];
  for (var i = 0; i < arguments.length; i++) parts.push(String(arguments[i]));
  __bridge({action: 'log', text: parts.join(' ')});
}
var storage = {
  get: function (key) { return __storage[key]; },
  set: function (key, value) {
    __storage[key] = value;
    __bridge({action: 'storageSet', key: String(key), value: value});
  }
};
function __dispatch(event) {
  var list = __handlers[event.type] || [];
  for (var i = 0; i < list.length; i++) list[i](event);
}
''';
  }

  /// Runs [script] for one event. Never throws; errors go to the log panel.
  Future<void> runScript(
    ScriptRecord script,
    Map<String, dynamic> event,
  ) async {
    final actions = <Map<String, dynamic>>[];
    // Preload sync caches for getUserData / storage.get.
    final chatId = (event['chatId'] as num?)?.toInt();
    final user = users.where((u) => u.chatId == chatId).firstOrNull;
    final userData = <String, dynamic>{
      if (user != null) ...user.settings,
      if (user != null) 'userId': user.userId,
      if (user != null) 'phone': user.phone,
      if (user != null) 'username': user.username,
      if (user != null) 'firstName': user.firstName,
    };
    Map<String, dynamic> storage = {};
    try {
      final raw = await kvGet('script_storage_${script.id}');
      if (raw != null) {
        storage = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      }
    } catch (_) {}

    JavascriptRuntime? runtime;
    try {
      runtime = getJavascriptRuntime(xhr: false);
      runtime.onMessage('bridge', (dynamic args) {
        try {
          final decoded = args is String
              ? jsonDecode(args)
              : Map<String, dynamic>.from(args as Map);
          actions.add(Map<String, dynamic>.from(decoded as Map));
        } catch (e) {
          log.add('🧩 [${script.name}] پیام پل نامعتبر: $e');
        }
        return '{"ok":true}';
      });
      final code =
          '${_jsPrelude(userData, storage)}\n${script.code}\n'
          '__dispatch(${jsonEncode(event)});';
      final result = runtime.evaluate(code);
      var isError = false;
      var errorText = '';
      try {
        isError = result.isError;
        errorText = result.stringResult;
      } catch (_) {}
      if (isError) {
        log.add('🧩 [${script.name}] خطای JS: $errorText');
      }
    } catch (e) {
      log.add('🧩 [${script.name}] خطای اجرای اسکریپت: $e');
    } finally {
      try {
        runtime?.dispose();
      } catch (_) {}
    }

    // Execute queued bridge actions (async, each with a 5s watchdog).
    for (final action in actions) {
      try {
        await _runBridgeAction(
          script,
          action,
          storage,
        ).timeout(const Duration(seconds: 5));
      } catch (e) {
        log.add('🧩 [${script.name}] خطای اکشن ${action['action']}: $e');
      }
    }
    try {
      await kvSet('script_storage_${script.id}', jsonEncode(storage));
    } catch (_) {}
  }

  Future<void> _runBridgeAction(
    ScriptRecord script,
    Map<String, dynamic> action,
    Map<String, dynamic> storage,
  ) async {
    final chatId = (action['chatId'] as num?)?.toInt();
    switch (action['action']) {
      case 'log':
        log.add('🧩 [${script.name}] ${action['text']}');
      case 'sendMessage':
        if (chatId == null) return;
        final options = action['options'] is Map
            ? Map<String, dynamic>.from(action['options'] as Map)
            : <String, dynamic>{};
        await sendText(
          chatId,
          (action['text'] ?? '').toString(),
          parseMode: (options['parseMode'] ?? '').toString(),
          disablePreview: options['disablePreview'] == true,
        );
      case 'sendFile':
        if (chatId == null) return;
        final options = action['options'] is Map
            ? Map<String, dynamic>.from(action['options'] as Map)
            : <String, dynamic>{};
        await sendFilePath(
          chatId,
          (action['filePath'] ?? '').toString(),
          caption: (options['caption'] ?? '').toString(),
        );
      case 'editMessage':
        if (chatId == null) return;
        await editText(
          chatId,
          (action['messageId'] as num).toInt(),
          (action['text'] ?? '').toString(),
        );
      case 'setUserData':
        if (chatId == null) return;
        final user = users.where((u) => u.chatId == chatId).firstOrNull;
        if (user != null) {
          user.settings[(action['key'] ?? '').toString()] = action['value'];
          await saveUser(user);
        }
      case 'showMenu':
        if (chatId == null) return;
        await sendMenu(chatId, action['menuId']?.toString());
      case 'startForm':
        if (chatId == null) return;
        final user = users.where((u) => u.chatId == chatId).firstOrNull;
        await startForm(
          chatId,
          user?.userId ?? chatId,
          (action['formId'] ?? '').toString(),
        );
      case 'storageSet':
        storage[(action['key'] ?? '').toString()] = action['value'];
      default:
        log.add('🧩 [${script.name}] اکشن ناشناخته: ${action['action']}');
    }
  }

  /// Dispatches an event to all enabled scripts subscribed to it
  /// (or only [onlyScriptId] when given, e.g. a menu button).
  Future<void> dispatchScriptEvent(
    String eventType,
    Map<String, dynamic> event, {
    String? onlyScriptId,
  }) async {
    for (final script in scripts) {
      if (onlyScriptId != null) {
        if (script.id != onlyScriptId) continue;
      } else {
        if (!script.enabled) continue;
        if (!script.events.contains(eventType)) continue;
      }
      await runScript(script, event);
    }
  }
}
