/// Pure-Dart data models (no Flutter imports) so they can be unit-tested
/// with plain Dart. See tool/verify.dart and test/models_test.dart.
library;

import 'dart:convert';
import 'dart:math';

final Random _rng = Random();

/// Short unique id, e.g. `node_lx3k9a2b_4831`. Safe for callback_data (<=64B).
String newId(String prefix) {
  final t = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
  final r = _rng.nextInt(1 << 30).toRadixString(36);
  return '${prefix}_${t}_$r';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Telegram upload method for a file name, by extension.
String fileKindForName(String name) {
  final ext = name.toLowerCase().split('.').last;
  const photos = {'jpg', 'jpeg', 'png', 'webp', 'bmp'};
  const videos = {'mp4', 'mov', 'mkv', 'avi', 'webm', 'm4v'};
  const audios = {'mp3', 'm4a', 'wav', 'flac', 'aac'};
  if (photos.contains(ext)) return 'photo';
  if (ext == 'gif') return 'animation';
  if (videos.contains(ext)) return 'video';
  if (audios.contains(ext)) return 'audio';
  if (ext == 'ogg' || ext == 'opus') return 'voice';
  return 'document';
}

String csvEscape(Object? value) {
  final s = value == null ? '' : value.toString();
  if (s.contains(',') || s.contains('"') || s.contains('\n')) {
    return '"${s.replaceAll('"', '""')}"';
  }
  return s;
}

// ---------------------------------------------------------------------------
// Menu tree
// ---------------------------------------------------------------------------

/// actionType values for [MenuNode].
class MenuAction {
  static const submenu = 'submenu';
  static const text = 'text';
  static const file = 'file';
  static const form = 'form';
  static const script = 'script';
  static const requestContact = 'requestContact';
  static const requestLocation = 'requestLocation';
  static const url = 'url';

  static const all = [
    submenu,
    text,
    file,
    form,
    script,
    requestContact,
    requestLocation,
    url,
  ];

  static String label(String a) => switch (a) {
    submenu => 'زیرمنو',
    text => 'پاسخ متنی',
    file => 'ارسال فایل',
    form => 'شروع فرم',
    script => 'اجرای اسکریپت JS',
    requestContact => 'درخواست شماره تلفن',
    requestLocation => 'درخواست لوکیشن',
    url => 'لینک (URL)',
    _ => a,
  };
}

class MenuNode {
  String id;
  String? parentId; // null = root level
  String title;
  int order;
  String actionType;
  String text; // reply text / caption / message shown with submenu
  String filePath;
  String formId;
  String scriptId;
  String url;
  String keyboardType; // 'inline' | 'reply' — how children are shown
  int columns; // buttons per row
  bool resizeKeyboard;
  bool oneTimeKeyboard;
  bool selective;

  MenuNode({
    required this.id,
    this.parentId,
    required this.title,
    this.order = 0,
    this.actionType = MenuAction.submenu,
    this.text = '',
    this.filePath = '',
    this.formId = '',
    this.scriptId = '',
    this.url = '',
    this.keyboardType = 'inline',
    this.columns = 2,
    this.resizeKeyboard = true,
    this.oneTimeKeyboard = false,
    this.selective = false,
  });

  MenuNode copy() => MenuNode.fromJson(toJson());

  Map<String, dynamic> toJson() => {
    'id': id,
    'parentId': parentId,
    'title': title,
    'order': order,
    'actionType': actionType,
    'text': text,
    'filePath': filePath,
    'formId': formId,
    'scriptId': scriptId,
    'url': url,
    'keyboardType': keyboardType,
    'columns': columns,
    'resizeKeyboard': resizeKeyboard,
    'oneTimeKeyboard': oneTimeKeyboard,
    'selective': selective,
  };

  factory MenuNode.fromJson(Map<String, dynamic> j) => MenuNode(
    id: (j['id'] ?? newId('node')).toString(),
    parentId: j['parentId']?.toString(),
    title: (j['title'] ?? 'بدون عنوان').toString(),
    order: (j['order'] as num?)?.toInt() ?? 0,
    actionType: (j['actionType'] ?? MenuAction.submenu).toString(),
    text: (j['text'] ?? '').toString(),
    filePath: (j['filePath'] ?? '').toString(),
    formId: (j['formId'] ?? '').toString(),
    scriptId: (j['scriptId'] ?? '').toString(),
    url: (j['url'] ?? '').toString(),
    keyboardType: (j['keyboardType'] ?? 'inline').toString(),
    columns: (j['columns'] as num?)?.toInt() ?? 2,
    resizeKeyboard: j['resizeKeyboard'] != false,
    oneTimeKeyboard: j['oneTimeKeyboard'] == true,
    selective: j['selective'] == true,
  );
}

/// Children of [parentId] (null = root), sorted by order then title.
List<MenuNode> childrenOf(List<MenuNode> nodes, String? parentId) {
  final list = nodes.where((n) => n.parentId == parentId).toList();
  list.sort((a, b) {
    final c = a.order.compareTo(b.order);
    return c != 0 ? c : a.title.compareTo(b.title);
  });
  return list;
}

MenuNode? nodeById(List<MenuNode> nodes, String? id) {
  if (id == null) return null;
  for (final n in nodes) {
    if (n.id == id) return n;
  }
  return null;
}

/// All descendant ids of [id] (not including itself).
Set<String> descendantIds(List<MenuNode> nodes, String id) {
  final out = <String>{};
  final stack = [id];
  while (stack.isNotEmpty) {
    final cur = stack.removeLast();
    for (final n in nodes) {
      if (n.parentId == cur && out.add(n.id)) stack.add(n.id);
    }
  }
  return out;
}

/// True if making [newParentId] the parent of [nodeId] would create a cycle.
bool wouldCycle(List<MenuNode> nodes, String nodeId, String? newParentId) {
  if (newParentId == null) return false;
  if (newParentId == nodeId) return true;
  return descendantIds(nodes, nodeId).contains(newParentId);
}

/// Moves node [draggedId] under [newParentId] (null = root), inserted
/// before sibling [beforeId], after sibling [afterId], or appended at the
/// end when neither is given. Sibling `order` values of both the old and
/// the new parent are renormalized to 0..n-1. Returns false (changing
/// nothing) for a missing node, a drop onto itself/a descendant (cycle),
/// or a before/after anchor that is not a child of [newParentId].
bool moveMenuNode(
  List<MenuNode> nodes,
  String draggedId, {
  required String? newParentId,
  String? beforeId,
  String? afterId,
}) {
  final dragged = nodeById(nodes, draggedId);
  if (dragged == null) return false;
  if (wouldCycle(nodes, draggedId, newParentId)) return false;
  if (beforeId == draggedId || afterId == draggedId) return false;
  final anchorId = beforeId ?? afterId;
  if (anchorId != null) {
    final anchor = nodeById(nodes, anchorId);
    if (anchor == null || anchor.parentId != newParentId) return false;
  }
  final oldParentId = dragged.parentId;
  final oldSiblings = childrenOf(nodes, oldParentId)
    ..removeWhere((n) => n.id == draggedId);
  final newSiblings =
      oldParentId == newParentId ? oldSiblings : childrenOf(nodes, newParentId)
        ..removeWhere((n) => n.id == draggedId);
  var insertAt = newSiblings.length;
  if (beforeId != null) {
    insertAt = newSiblings.indexWhere((n) => n.id == beforeId);
  } else if (afterId != null) {
    insertAt = newSiblings.indexWhere((n) => n.id == afterId) + 1;
  }
  if (insertAt < 0) return false;
  dragged.parentId = newParentId;
  newSiblings.insert(insertAt, dragged);
  for (var i = 0; i < oldSiblings.length; i++) {
    oldSiblings[i].order = i;
  }
  for (var i = 0; i < newSiblings.length; i++) {
    newSiblings[i].order = i;
  }
  return true;
}

/// Depth of a node (root level = 0). Guards against corrupt cycles.
int nodeDepth(List<MenuNode> nodes, MenuNode node) {
  var depth = 0;
  var cur = node;
  final seen = <String>{node.id};
  while (cur.parentId != null) {
    final parent = nodeById(nodes, cur.parentId);
    if (parent == null || !seen.add(parent.id)) break;
    depth++;
    cur = parent;
  }
  return depth;
}

List<MenuNode> defaultMenu() {
  final about = MenuNode(
    id: 'node_about',
    title: 'درباره ما',
    order: 0,
    actionType: MenuAction.text,
    text: 'این متن نمونه است؛ از پنل «منوها» ویرایشش کنید.',
  );
  final phone = MenuNode(
    id: 'node_phone',
    title: 'ارسال شماره من',
    order: 1,
    actionType: MenuAction.requestContact,
    text: 'برای ادامه، شماره‌تان را با دکمه زیر به اشتراک بگذارید.',
  );
  final location = MenuNode(
    id: 'node_location',
    title: 'ارسال لوکیشن من',
    order: 2,
    actionType: MenuAction.requestLocation,
    text: 'برای ادامه، موقعیت مکانی‌تان را با دکمه زیر بفرستید.',
  );
  return [about, phone, location];
}

// ---------------------------------------------------------------------------
// Forms
// ---------------------------------------------------------------------------

class FormStepType {
  static const shortText = 'short_text';
  static const longText = 'long_text';
  static const number = 'number';
  static const phone = 'phone';
  static const location = 'location';
  static const singleChoice = 'single_choice';
  static const multiChoice = 'multi_choice';
  static const fileUpload = 'file_upload';
  static const date = 'date';

  static const all = [
    shortText,
    longText,
    number,
    phone,
    location,
    singleChoice,
    multiChoice,
    fileUpload,
    date,
  ];

  static String label(String t) => switch (t) {
    shortText => 'متن کوتاه',
    longText => 'متن بلند',
    number => 'عدد',
    phone => 'شماره تلفن',
    location => 'موقعیت مکانی',
    singleChoice => 'انتخاب تک‌گزینه‌ای',
    multiChoice => 'انتخاب چندگزینه‌ای',
    fileUpload => 'آپلود فایل',
    date => 'تاریخ',
    _ => t,
  };
}

class FormStep {
  String id;
  String title;
  String hint;
  String type;
  bool required;
  double? min;
  double? max;
  String regex; // extra validation pattern ('' = none)
  List<String> options; // for choice types
  String defaultValue;
  String
  skipIfStepId; // skip this step when answers[skipIfStepId] == skipIfEquals
  String skipIfEquals;
  String allowedExtensions; // file_upload, comma separated, '' = any
  int maxFileMb; // file_upload

  FormStep({
    required this.id,
    required this.title,
    this.hint = '',
    this.type = FormStepType.shortText,
    this.required = true,
    this.min,
    this.max,
    this.regex = '',
    List<String>? options,
    this.defaultValue = '',
    this.skipIfStepId = '',
    this.skipIfEquals = '',
    this.allowedExtensions = '',
    this.maxFileMb = 20,
  }) : options = options ?? [];

  FormStep copy() => FormStep.fromJson(toJson());

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'hint': hint,
    'type': type,
    'required': required,
    'min': min,
    'max': max,
    'regex': regex,
    'options': options,
    'defaultValue': defaultValue,
    'skipIfStepId': skipIfStepId,
    'skipIfEquals': skipIfEquals,
    'allowedExtensions': allowedExtensions,
    'maxFileMb': maxFileMb,
  };

  factory FormStep.fromJson(Map<String, dynamic> j) => FormStep(
    id: (j['id'] ?? newId('step')).toString(),
    title: (j['title'] ?? 'سؤال').toString(),
    hint: (j['hint'] ?? '').toString(),
    type: (j['type'] ?? FormStepType.shortText).toString(),
    required: j['required'] != false,
    min: (j['min'] as num?)?.toDouble(),
    max: (j['max'] as num?)?.toDouble(),
    regex: (j['regex'] ?? '').toString(),
    options: ((j['options'] as List?) ?? []).map((e) => e.toString()).toList(),
    defaultValue: (j['defaultValue'] ?? '').toString(),
    skipIfStepId: (j['skipIfStepId'] ?? '').toString(),
    skipIfEquals: (j['skipIfEquals'] ?? '').toString(),
    allowedExtensions: (j['allowedExtensions'] ?? '').toString(),
    maxFileMb: (j['maxFileMb'] as num?)?.toInt() ?? 20,
  );
}

class FormDefinition {
  String id;
  String name;
  String description;
  String adminChatId; // submissions are forwarded here when set
  List<FormStep> steps;

  FormDefinition({
    required this.id,
    required this.name,
    this.description = '',
    this.adminChatId = '',
    List<FormStep>? steps,
  }) : steps = steps ?? [];

  FormDefinition copy() => FormDefinition.fromJson(toJson());

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'adminChatId': adminChatId,
    'steps': steps.map((s) => s.toJson()).toList(),
  };

  factory FormDefinition.fromJson(Map<String, dynamic> j) => FormDefinition(
    id: (j['id'] ?? newId('form')).toString(),
    name: (j['name'] ?? 'فرم بدون نام').toString(),
    description: (j['description'] ?? '').toString(),
    adminChatId: (j['adminChatId'] ?? '').toString(),
    steps: ((j['steps'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => FormStep.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
  );
}

final RegExp phonePattern = RegExp(r'^\+?[0-9\s\-()]{7,20}$');

/// Validates a raw text answer for [step].
/// Returns an error message in Persian, or null when valid.
/// [parsed] (optional out via record) holds the normalized value.
({String? error, Object? value}) validateAnswer(FormStep step, String raw) {
  final value = raw.trim();
  if (value.isEmpty) {
    if (step.required && step.defaultValue.isEmpty) {
      return (error: 'این سؤال اجباری است؛ لطفاً پاسخ بدهید.', value: null);
    }
    return (error: null, value: step.defaultValue);
  }
  switch (step.type) {
    case FormStepType.number:
      final n = num.tryParse(value.replaceAll(',', '.'));
      if (n == null) return (error: 'لطفاً فقط عدد وارد کنید.', value: null);
      if (step.min != null && n < step.min!) {
        return (error: 'عدد باید حداقل ${step.min} باشد.', value: null);
      }
      if (step.max != null && n > step.max!) {
        return (error: 'عدد باید حداکثر ${step.max} باشد.', value: null);
      }
      return (error: null, value: n);
    case FormStepType.phone:
      final digits = value.replaceAll(RegExp(r'[\s\-()]'), '');
      if (!phonePattern.hasMatch(value) ||
          digits.replaceAll('+', '').length < 7) {
        return (error: 'شماره تلفن معتبر نیست.', value: null);
      }
      return (error: null, value: digits);
    case FormStepType.date:
      final d = DateTime.tryParse(value.replaceAll('/', '-'));
      if (d == null) {
        return (error: 'تاریخ را به شکل 2026-12-15 وارد کنید.', value: null);
      }
      return (
        error: null,
        value:
            '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}',
      );
    case FormStepType.singleChoice:
      if (!step.options.contains(value)) {
        return (error: 'لطفاً یکی از گزینه‌ها را انتخاب کنید.', value: null);
      }
      return (error: null, value: value);
    case FormStepType.multiChoice:
      final parts = value
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty);
      for (final p in parts) {
        if (!step.options.contains(p)) {
          return (error: 'گزینه «$p» معتبر نیست.', value: null);
        }
      }
      return (error: null, value: parts.toList());
    default:
      if (step.regex.isNotEmpty) {
        try {
          if (!RegExp(step.regex).hasMatch(value)) {
            return (error: 'پاسخ با قالب موردنیاز مطابقت ندارد.', value: null);
          }
        } catch (_) {
          // A broken admin regex must not block users.
        }
      }
      return (error: null, value: value);
  }
}

/// Skip logic: skip [step] when a previous answer equals the configured value.
bool shouldSkipStep(FormStep step, Map<String, dynamic> answers) {
  if (step.skipIfStepId.isEmpty) return false;
  final prev = answers[step.skipIfStepId];
  if (prev == null) return false;
  return prev.toString() == step.skipIfEquals;
}

/// Index of the next step to ask at/after [from], honoring skip logic.
/// Returns steps.length when the form is finished.
int nextStepIndex(FormDefinition form, int from, Map<String, dynamic> answers) {
  var i = from;
  while (i < form.steps.length && shouldSkipStep(form.steps[i], answers)) {
    i++;
  }
  return i;
}

FormDefinition sampleForm() => FormDefinition(
  id: 'form_sample',
  name: 'فرم نمونه سفارش',
  description: 'فرم نمونه؛ از پنل «فرم‌ها» ویرایشش کنید.',
  steps: [
    FormStep(id: 'step_name', title: 'نام و نام خانوادگی شما چیست؟'),
    FormStep(
      id: 'step_phone',
      title: 'شماره تماس‌تان را بفرستید.',
      type: FormStepType.phone,
    ),
    FormStep(
      id: 'step_kind',
      title: 'نوع درخواست؟',
      type: FormStepType.singleChoice,
      options: ['خرید', 'پشتیبانی', 'سایر'],
    ),
    FormStep(
      id: 'step_note',
      title: 'توضیحات تکمیلی (اختیاری)',
      type: FormStepType.longText,
      required: false,
    ),
  ],
);

// ---------------------------------------------------------------------------
// Scripts
// ---------------------------------------------------------------------------

class ScriptEvent {
  static const onMessage = 'onMessage';
  static const onCallback = 'onCallback';
  static const onContact = 'onContact';
  static const onLocation = 'onLocation';
  static const onFormStart = 'onFormStart';
  static const onFormStep = 'onFormStep';
  static const onFormSubmit = 'onFormSubmit';
  static const onButtonAction = 'onButtonAction';

  static const all = [
    onMessage,
    onCallback,
    onContact,
    onLocation,
    onFormStart,
    onFormStep,
    onFormSubmit,
    onButtonAction,
  ];
}

class ScriptRecord {
  String id;
  String name;
  String description;
  String code;
  bool enabled;
  List<String> events;

  ScriptRecord({
    required this.id,
    required this.name,
    this.description = '',
    this.code = '',
    this.enabled = false,
    List<String>? events,
  }) : events = events ?? [ScriptEvent.onMessage];

  ScriptRecord copy() => ScriptRecord.fromJson(toJson());

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'code': code,
    'enabled': enabled,
    'events': events,
  };

  factory ScriptRecord.fromJson(Map<String, dynamic> j) => ScriptRecord(
    id: (j['id'] ?? newId('script')).toString(),
    name: (j['name'] ?? 'اسکریپت').toString(),
    description: (j['description'] ?? '').toString(),
    code: (j['code'] ?? '').toString(),
    enabled: j['enabled'] == true,
    events: ((j['events'] as List?) ?? [ScriptEvent.onMessage])
        .map((e) => e.toString())
        .toList(),
  );
}

const String sampleScriptCode = '''
// اسکریپت نمونه: پاسخ به «سلام»
// رویدادها: onMessage, onCallback, onContact, onLocation,
//           onFormStart, onFormStep, onFormSubmit, onButtonAction
onMessage(function (event) {
  if (event.text && event.text.indexOf('سلام') >= 0) {
    sendMessage(event.chatId, 'سلام از JS! 👋');
    log('به کاربر ' + event.chatId + ' جواب سلام داده شد.');
  }
});
''';

ScriptRecord sampleScript() => ScriptRecord(
  id: 'script_hello',
  name: 'پاسخ سلام (نمونه)',
  description:
      'به پیام «سلام» پاسخ می‌دهد. برای فعال‌سازی، سوییچ آن را روشن کنید.',
  code: sampleScriptCode,
  enabled: false,
  events: [ScriptEvent.onMessage],
);

// ---------------------------------------------------------------------------
// Users & submissions
// ---------------------------------------------------------------------------

class UserRecord {
  int userId;
  int chatId;
  String firstName;
  String lastName;
  String username;
  String phone;
  bool phoneIsOwn;
  double? lat;
  double? lng;
  String tags;
  Map<String, dynamic> settings;
  int createdAt;
  int updatedAt;

  UserRecord({
    required this.userId,
    required this.chatId,
    this.firstName = '',
    this.lastName = '',
    this.username = '',
    this.phone = '',
    this.phoneIsOwn = false,
    this.lat,
    this.lng,
    this.tags = '',
    Map<String, dynamic>? settings,
    int? createdAt,
    int? updatedAt,
  }) : settings = settings ?? {},
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch,
       updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  String get displayName {
    final n = '$firstName $lastName'.trim();
    if (n.isNotEmpty) return n;
    if (username.isNotEmpty) return '@$username';
    return 'کاربر $userId';
  }

  Map<String, dynamic> toJson() => {
    'user_id': userId,
    'chat_id': chatId,
    'first_name': firstName,
    'last_name': lastName,
    'username': username,
    'phone': phone,
    'phone_is_own': phoneIsOwn ? 1 : 0,
    'lat': lat,
    'lng': lng,
    'tags': tags,
    'settings_json': jsonEncode(settings),
    'created_at': createdAt,
    'updated_at': updatedAt,
  };

  factory UserRecord.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> settings = {};
    final raw = j['settings_json'];
    try {
      if (raw is String && raw.isNotEmpty) {
        settings = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } else if (raw is Map) {
        settings = Map<String, dynamic>.from(raw);
      }
    } catch (_) {}
    return UserRecord(
      userId: (j['user_id'] as num).toInt(),
      chatId: (j['chat_id'] as num?)?.toInt() ?? (j['user_id'] as num).toInt(),
      firstName: (j['first_name'] ?? '').toString(),
      lastName: (j['last_name'] ?? '').toString(),
      username: (j['username'] ?? '').toString(),
      phone: (j['phone'] ?? '').toString(),
      phoneIsOwn: j['phone_is_own'] == 1 || j['phone_is_own'] == true,
      lat: (j['lat'] as num?)?.toDouble(),
      lng: (j['lng'] as num?)?.toDouble(),
      tags: (j['tags'] ?? '').toString(),
      settings: settings,
      createdAt: (j['created_at'] as num?)?.toInt(),
      updatedAt: (j['updated_at'] as num?)?.toInt(),
    );
  }
}

class FormSubmission {
  int id;
  int userId;
  String formId;
  String formName;
  Map<String, dynamic> answers;
  int createdAt;

  FormSubmission({
    this.id = 0,
    required this.userId,
    required this.formId,
    this.formName = '',
    Map<String, dynamic>? answers,
    int? createdAt,
  }) : answers = answers ?? {},
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {
    'id': id,
    'user_id': userId,
    'form_id': formId,
    'form_name': formName,
    'answers': answers,
    'created_at': createdAt,
  };
}

/// Human-readable summary lines for a submission / in-progress answers.
String answersSummary(FormDefinition form, Map<String, dynamic> answers) {
  final lines = <String>[];
  for (final step in form.steps) {
    if (!answers.containsKey(step.id)) continue;
    final v = answers[step.id];
    final text = v is List ? v.join('، ') : v.toString();
    lines.add('• ${step.title}\n  $text');
  }
  return lines.isEmpty ? '(بدون پاسخ)' : lines.join('\n');
}

String submissionsToCsv(
  List<FormSubmission> subs,
  Map<String, FormDefinition> formsById,
) {
  final rows = <String>['id,user_id,form_id,form_name,created_at,answers_json'];
  for (final s in subs) {
    rows.add(
      [
        s.id,
        s.userId,
        csvEscape(s.formId),
        csvEscape(s.formName),
        DateTime.fromMillisecondsSinceEpoch(s.createdAt).toIso8601String(),
        csvEscape(jsonEncode(s.answers)),
      ].join(','),
    );
  }
  return rows.join('\n');
}
