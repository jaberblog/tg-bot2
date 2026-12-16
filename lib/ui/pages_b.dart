import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models.dart';
import '../services.dart';
import 'glass.dart';
import 'pages_a.dart' show saveTextFile, pickTextFile;

// ---------------------------------------------------------------------------
// Menu tree editor + glass/classic preview
// ---------------------------------------------------------------------------

class MenusPage extends StatefulWidget {
  final AppState state;
  const MenusPage(this.state, {super.key});

  @override
  State<MenusPage> createState() => _MenusPageState();
}

class _MenusPageState extends State<MenusPage> {
  String? _selectedId;
  String? _draggingId; // node currently being dragged (for drop hints)
  AppState get state => widget.state;

  List<MenuNode> _flattened() {
    final out = <MenuNode>[];
    void walk(String? parentId) {
      for (final node in childrenOf(state.menus, parentId)) {
        out.add(node);
        walk(node.id);
      }
    }

    walk(null);
    return out;
  }

  Future<void> _addNode(String? parentId) async {
    final siblings = childrenOf(state.menus, parentId);
    final node = MenuNode(
      id: newId('node'),
      parentId: parentId,
      title: 'دکمه جدید',
      order: siblings.length,
    );
    state.menus.add(node);
    await state.saveMenus();
    setState(() => _selectedId = node.id);
    if (mounted) await _editNode(node);
  }

  Future<void> _deleteNode(MenuNode node) async {
    final ok = await confirmDialog(
      context,
      'حذف دکمه',
      '«${node.title}» و همه زیرمنوهایش حذف شوند؟',
    );
    if (!ok) return;
    final ids = {node.id, ...descendantIds(state.menus, node.id)};
    state.menus.removeWhere((n) => ids.contains(n.id));
    await state.saveMenus();
    setState(() => _selectedId = null);
  }

  Future<void> _move(MenuNode node, int delta) async {
    final siblings = childrenOf(state.menus, node.parentId);
    final index = siblings.indexWhere((n) => n.id == node.id);
    final target = index + delta;
    if (target < 0 || target >= siblings.length) return;
    final other = siblings[target];
    final tmp = node.order;
    node.order = other.order;
    other.order = tmp;
    if (node.order == other.order) node.order += delta;
    await state.saveMenus();
    setState(() {});
  }

  // --- Drag & drop -------------------------------------------------------
  // Drop on the strip above/below a row = reorder as its sibling.
  // Drop on the row itself = become its child. Drop on the root zone at
  // the bottom = move to root level. Drops onto self/descendants are
  // rejected (cycle prevention in moveMenuNode/wouldCycle).

  bool _canDropInto(String draggedId, MenuNode target) =>
      draggedId != target.id && !wouldCycle(state.menus, draggedId, target.id);

  bool _canDropBeside(String draggedId, MenuNode target) =>
      draggedId != target.id &&
      !wouldCycle(state.menus, draggedId, target.parentId);

  Future<void> _onDrop(
    String draggedId, {
    required String? newParentId,
    String? beforeId,
    String? afterId,
  }) async {
    final title = nodeById(state.menus, draggedId)?.title ?? '';
    final moved = moveMenuNode(
      state.menus,
      draggedId,
      newParentId: newParentId,
      beforeId: beforeId,
      afterId: afterId,
    );
    if (!moved) return;
    await state.saveMenus();
    if (!mounted) return;
    setState(() => _selectedId = draggedId);
    showSnack(context, '«$title» جابه‌جا شد. ✅');
  }

  void _dragStarted(String id) => setState(() => _draggingId = id);

  void _dragEnded() {
    if (mounted && _draggingId != null) {
      setState(() => _draggingId = null);
    }
  }

  Widget _dragFeedback(MenuNode node) {
    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 260),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xE61B2A3A),
            border: Border.all(color: const Color(0xFF2AABEE)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.drag_indicator, size: 18),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  node.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Thin drop strip above ([before]) or below a row: reorders the dragged
  /// node as a sibling of [target]. Fixed height so the list never shifts
  /// while dragging; it lights up when a valid node hovers over it.
  Widget _dropStrip(MenuNode target, {required bool before}) {
    final indent = nodeDepth(state.menus, target) * 26.0;
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) => _canDropBeside(d.data, target),
      onAcceptWithDetails: (d) => _onDrop(
        d.data,
        newParentId: target.parentId,
        beforeId: before ? target.id : null,
        afterId: before ? null : target.id,
      ),
      builder: (context, candidate, rejected) => Container(
        height: 6,
        margin: EdgeInsets.only(right: indent),
        decoration: BoxDecoration(
          color: candidate.isNotEmpty
              ? const Color(0xFF2AABEE)
              : (_draggingId != null
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.transparent),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }

  Widget _menuRow(MenuNode node) {
    final depth = nodeDepth(state.menus, node);
    final isSelected = node.id == _selectedId;
    final dragging = _draggingId;
    final invalidTarget =
        dragging != null &&
        (node.id == dragging ||
            descendantIds(state.menus, dragging).contains(node.id));
    final tile = ListTile(
      dense: true,
      selected: isSelected,
      selectedTileColor: const Color(0xFF2AABEE).withValues(alpha: 0.15),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: 'بکشید و رها کنید',
            child: Draggable<String>(
              data: node.id,
              feedback: _dragFeedback(node),
              childWhenDragging: const Icon(
                Icons.drag_indicator,
                size: 18,
                color: Colors.white24,
              ),
              onDragStarted: () => _dragStarted(node.id),
              onDragEnd: (_) => _dragEnded(),
              onDraggableCanceled: (Velocity velocity, Offset offset) =>
                  _dragEnded(),
              child: const MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Icon(
                  Icons.drag_indicator,
                  size: 18,
                  color: Colors.white38,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Icon(switch (node.actionType) {
            MenuAction.submenu => Icons.folder,
            MenuAction.text => Icons.message,
            MenuAction.file => Icons.attach_file,
            MenuAction.form => Icons.assignment,
            MenuAction.script => Icons.code,
            MenuAction.requestContact => Icons.phone,
            MenuAction.requestLocation => Icons.location_on,
            MenuAction.url => Icons.link,
            _ => Icons.smart_button,
          }, size: 19),
        ],
      ),
      title: Text(node.title),
      subtitle: Text(
        MenuAction.label(node.actionType),
        style: const TextStyle(fontSize: 11.5, color: Colors.white54),
      ),
      onTap: () => setState(() => _selectedId = node.id),
      trailing: isSelected
          ? Wrap(
              spacing: 2,
              children: [
                IconButton(
                  tooltip: 'افزودن زیرمنو',
                  icon: const Icon(Icons.add_circle_outline, size: 19),
                  onPressed: () => _addNode(node.id),
                ),
                IconButton(
                  tooltip: 'ویرایش',
                  icon: const Icon(Icons.edit, size: 19),
                  onPressed: () => _editNode(node),
                ),
                IconButton(
                  tooltip: 'بالا',
                  icon: const Icon(Icons.arrow_upward, size: 19),
                  onPressed: () => _move(node, -1),
                ),
                IconButton(
                  tooltip: 'پایین',
                  icon: const Icon(Icons.arrow_downward, size: 19),
                  onPressed: () => _move(node, 1),
                ),
                IconButton(
                  tooltip: 'حذف',
                  icon: const Icon(Icons.delete_outline, size: 19),
                  onPressed: () => _deleteNode(node),
                ),
              ],
            )
          : null,
    );
    return Column(
      key: ValueKey(node.id),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _dropStrip(node, before: true),
        Padding(
          padding: EdgeInsets.only(right: depth * 26.0),
          child: DragTarget<String>(
            onWillAcceptWithDetails: (d) => _canDropInto(d.data, node),
            onAcceptWithDetails: (d) => _onDrop(d.data, newParentId: node.id),
            builder: (context, candidate, rejected) => Opacity(
              opacity: invalidTarget ? 0.4 : 1,
              child: Container(
                decoration: BoxDecoration(
                  color: candidate.isNotEmpty
                      ? const Color(0xFF2AABEE).withValues(alpha: 0.18)
                      : Colors.transparent,
                  border: Border.all(
                    color: candidate.isNotEmpty
                        ? const Color(0xFF2AABEE)
                        : Colors.transparent,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: LongPressDraggable<String>(
                  data: node.id,
                  delay: const Duration(milliseconds: 300),
                  feedback: _dragFeedback(node),
                  childWhenDragging: Opacity(opacity: 0.35, child: tile),
                  onDragStarted: () => _dragStarted(node.id),
                  onDragEnd: (_) => _dragEnded(),
                  onDraggableCanceled: (Velocity velocity, Offset offset) =>
                      _dragEnded(),
                  child: tile,
                ),
              ),
            ),
          ),
        ),
        _dropStrip(node, before: false),
      ],
    );
  }

  /// Bottom drop zone: move the dragged node to the root level (appended).
  Widget _rootDropZone() {
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) =>
          nodeById(state.menus, d.data)?.parentId != null,
      onAcceptWithDetails: (d) => _onDrop(d.data, newParentId: null),
      builder: (context, candidate, rejected) => Container(
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: candidate.isNotEmpty
              ? const Color(0xFF2AABEE).withValues(alpha: 0.18)
              : Colors.white.withValues(alpha: 0.04),
          border: Border.all(
            color: candidate.isNotEmpty
                ? const Color(0xFF2AABEE)
                : Colors.white24,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Text(
          'رها کردن اینجا = انتقال به ریشه',
          style: TextStyle(fontSize: 12, color: Colors.white54),
        ),
      ),
    );
  }

  Future<void> _editNode(MenuNode node) async {
    final edited = await showDialog<MenuNode>(
      context: context,
      builder: (ctx) => _MenuNodeDialog(state: state, node: node.copy()),
    );
    if (edited == null) return;
    final index = state.menus.indexWhere((n) => n.id == node.id);
    if (index >= 0) state.menus[index] = edited;
    await state.saveMenus();
    setState(() {});
  }

  Future<void> _export() async {
    final json = const JsonEncoder.withIndent('  ')
        .convert(state.menus.map((e) => e.toJson()).toList());
    final ok = await saveTextFile(context, 'menu.json', json);
    if (ok && mounted) showSnack(context, 'منوها صادر شدند. ✅');
  }

  Future<void> _import() async {
    final content = await pickTextFile(context);
    if (content == null) return;
    try {
      final decoded = jsonDecode(content);
      final list = decoded is List
          ? decoded
          : (decoded as Map)['menus'] as List;
      state.menus = list
          .whereType<Map>()
          .map((e) => MenuNode.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      await state.saveMenus();
      setState(() => _selectedId = null);
      if (mounted) showSnack(context, 'منوها وارد شدند. ✅');
    } catch (e) {
      if (mounted) showSnack(context, 'فایل منو معتبر نیست: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final flat = _flattened();
        final selected = nodeById(state.menus, _selectedId);
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionTitle(
                'منوها',
                subtitle: 'ساختار درختی دکمه‌ها — زیرمنو، متن، فایل، فرم، اسکریپت، شماره، لوکیشن',
                trailing: Wrap(
                  spacing: 8,
                  children: [
                    GlassButton(
                      label: 'دکمه ریشه',
                      icon: Icons.add,
                      primary: true,
                      onPressed: () => _addNode(null),
                    ),
                    GlassButton(
                      label: 'خروجی JSON',
                      icon: Icons.download,
                      onPressed: _export,
                    ),
                    GlassButton(
                      label: 'ورود JSON',
                      icon: Icons.upload,
                      onPressed: _import,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 3,
                      child: GlassCard(
                        padding: const EdgeInsets.all(8),
                        child: flat.isEmpty
                            ? const Center(
                                child: Text(
                                  'هنوز دکمه‌ای نیست؛ «دکمه ریشه» را بزنید.',
                                ),
                              )
                            : Column(
                                children: [
                                  const Padding(
                                    padding: EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      'با دستگیره ⋮⋮ بکشید (یا روی دکمه نگه دارید): '
                                      'لبه بالا/پایین هر دکمه = تغییر ترتیب، '
                                      'روی خود دکمه = زیرمنوی آن',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: Colors.white54,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: ListView.builder(
                                      itemCount: flat.length,
                                      itemBuilder: (context, i) =>
                                          _menuRow(flat[i]),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  _rootDropZone(),
                                ],
                              ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 2,
                      child: _MenuPreview(state: state, parent: selected),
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

class _MenuPreview extends StatelessWidget {
  final AppState state;
  final MenuNode? parent;
  const _MenuPreview({required this.state, required this.parent});

  @override
  Widget build(BuildContext context) {
    final children = childrenOf(state.menus, parent?.id);
    final columns = parent?.columns ?? state.rootColumns;
    final rows = <List<MenuNode>>[];
    for (var i = 0; i < children.length; i += columns) {
      rows.add(
        children.sublist(
          i,
          i + columns > children.length ? children.length : i + columns,
        ),
      );
    }
    return GlassCard(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              parent == null
                  ? 'پیش‌نمایش منوی اصلی'
                  : 'پیش‌نمایش زیرمنوی «${parent!.title}»',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'بالا: نمای شیشه‌ای در اپ — پایین: دکمه کلاسیک تلگرام (تلگرام افکت شیشه‌ای ندارد).',
              style: TextStyle(color: Colors.white60, fontSize: 12),
            ),
            const SizedBox(height: 14),
            if (children.isEmpty)
              const Text(
                'این سطح دکمه‌ای ندارد.',
                style: TextStyle(color: Colors.white54),
              ),
            for (final row in rows) ...[
              Row(
                children: [
                  for (final node in row) ...[
                    Expanded(
                      child: GlassButton(
                        label: node.title,
                        primary: true,
                        onPressed: () {},
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
              const SizedBox(height: 8),
            ],
            const Divider(height: 28),
            for (final row in rows) ...[
              Row(
                children: [
                  for (final node in row) ...[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {},
                        child: Text(
                          node.title,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
              const SizedBox(height: 8),
            ],
            if (parent != null)
              const OutlinedButton(onPressed: null, child: Text('⬅️ بازگشت')),
          ],
        ),
      ),
    );
  }
}

class _MenuNodeDialog extends StatefulWidget {
  final AppState state;
  final MenuNode node;
  const _MenuNodeDialog({required this.state, required this.node});

  @override
  State<_MenuNodeDialog> createState() => _MenuNodeDialogState();
}

class _MenuNodeDialogState extends State<_MenuNodeDialog> {
  late final TextEditingController _title;
  late final TextEditingController _text;
  late final TextEditingController _filePath;
  late final TextEditingController _url;

  MenuNode get node => widget.node;
  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: node.title);
    _text = TextEditingController(text: node.text);
    _filePath = TextEditingController(text: node.filePath);
    _url = TextEditingController(text: node.url);
  }

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    _filePath.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parentCandidates = state.menus
        .where((n) => !wouldCycle(state.menus, node.id, n.id))
        .toList();
    return AlertDialog(
      title: const Text('ویرایش دکمه'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: 'عنوان دکمه',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: node.actionType,
                decoration: const InputDecoration(
                  labelText: 'نوع اکشن',
                  border: OutlineInputBorder(),
                ),
                items: MenuAction.all
                    .map(
                      (a) => DropdownMenuItem(
                        value: a,
                        child: Text(MenuAction.label(a)),
                      ),
                    )
                    .toList(),
                onChanged: (v) =>
                    setState(() => node.actionType = v ?? node.actionType),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: node.parentId,
                decoration: const InputDecoration(
                  labelText: 'والد (جابه‌جایی در درخت)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('— ریشه (منوی اصلی) —'),
                  ),
                  ...parentCandidates.map(
                    (n) => DropdownMenuItem(value: n.id, child: Text(n.title)),
                  ),
                ],
                onChanged: (v) => setState(() => node.parentId = v),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'متن پاسخ / کپشن / متن همراه زیرمنو',
                  border: OutlineInputBorder(),
                ),
              ),
              if (node.actionType == MenuAction.file) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _filePath,
                        decoration: const InputDecoration(
                          labelText: 'مسیر فایل روی همین سیستم',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GlassButton(
                      label: 'انتخاب',
                      icon: Icons.folder_open,
                      onPressed: () async {
                        try {
                          final files = await FilePicker.pickFiles(
                            type: FileType.any,
                          );
                          if (files.isNotEmpty && files.first.path != null) {
                            _filePath.text = files.first.path!;
                          }
                        } catch (_) {}
                      },
                    ),
                  ],
                ),
              ],
              if (node.actionType == MenuAction.form) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: state.forms.any((f) => f.id == node.formId)
                      ? node.formId
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'فرم',
                    border: OutlineInputBorder(),
                  ),
                  items: state.forms
                      .map(
                        (f) =>
                            DropdownMenuItem(value: f.id, child: Text(f.name)),
                      )
                      .toList(),
                  onChanged: (v) => node.formId = v ?? '',
                ),
              ],
              if (node.actionType == MenuAction.script) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: state.scripts.any((s) => s.id == node.scriptId)
                      ? node.scriptId
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'اسکریپت JS',
                    border: OutlineInputBorder(),
                  ),
                  items: state.scripts
                      .map(
                        (s) =>
                            DropdownMenuItem(value: s.id, child: Text(s.name)),
                      )
                      .toList(),
                  onChanged: (v) => node.scriptId = v ?? '',
                ),
              ],
              if (node.actionType == MenuAction.url) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _url,
                  decoration: const InputDecoration(
                    labelText: 'آدرس URL',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const Divider(height: 28),
              const Text(
                'نحوه نمایش زیرمنوهای این دکمه',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: node.keyboardType,
                      decoration: const InputDecoration(
                        labelText: 'نوع کیبورد',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'inline',
                          child: Text('Inline'),
                        ),
                        DropdownMenuItem(value: 'reply', child: Text('Reply')),
                      ],
                      onChanged: (v) =>
                          setState(() => node.keyboardType = v ?? 'inline'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: node.columns,
                      decoration: const InputDecoration(
                        labelText: 'دکمه در هر ردیف',
                        border: OutlineInputBorder(),
                      ),
                      items: [1, 2, 3, 4]
                          .map(
                            (c) =>
                                DropdownMenuItem(value: c, child: Text('$c')),
                          )
                          .toList(),
                      onChanged: (v) => node.columns = v ?? 2,
                    ),
                  ),
                ],
              ),
              if (node.keyboardType == 'reply') ...[
                SwitchListTile(
                  title: const Text('resize_keyboard'),
                  value: node.resizeKeyboard,
                  onChanged: (v) => setState(() => node.resizeKeyboard = v),
                ),
                SwitchListTile(
                  title: const Text('one_time_keyboard'),
                  value: node.oneTimeKeyboard,
                  onChanged: (v) => setState(() => node.oneTimeKeyboard = v),
                ),
                SwitchListTile(
                  title: const Text('selective'),
                  value: node.selective,
                  onChanged: (v) => setState(() => node.selective = v),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: () {
            node.title = _title.text.trim().isEmpty
                ? 'بدون عنوان'
                : _title.text.trim();
            node.text = _text.text;
            node.filePath = _filePath.text.trim();
            node.url = _url.text.trim();
            Navigator.pop(context, node);
          },
          child: const Text('ذخیره'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Form builder
// ---------------------------------------------------------------------------

class FormsPage extends StatefulWidget {
  final AppState state;
  const FormsPage(this.state, {super.key});

  @override
  State<FormsPage> createState() => _FormsPageState();
}

class _FormsPageState extends State<FormsPage> {
  String? _selectedId;
  AppState get state => widget.state;

  FormDefinition? get _selected => state.formById(_selectedId ?? '');

  Future<void> _createForm() async {
    final form = FormDefinition(id: newId('form'), name: 'فرم جدید');
    state.forms.add(form);
    await state.saveForms();
    setState(() => _selectedId = form.id);
    if (mounted) await _editFormMeta(form);
  }

  Future<void> _editFormMeta(FormDefinition form) async {
    final name = TextEditingController(text: form.name);
    final desc = TextEditingController(text: form.description);
    final admin = TextEditingController(text: form.adminChatId);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('مشخصات فرم'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'نام فرم',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: desc,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'توضیحات',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: admin,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'chat_id ادمین (ارسال پاسخ‌ها، اختیاری)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('ذخیره'),
          ),
        ],
      ),
    );
    if (ok == true) {
      form.name = name.text.trim().isEmpty ? 'فرم بدون نام' : name.text.trim();
      form.description = desc.text;
      form.adminChatId = admin.text.trim();
      await state.saveForms();
      setState(() {});
    }
    name.dispose();
    desc.dispose();
    admin.dispose();
  }

  Future<void> _editStep(FormDefinition form, FormStep step) async {
    final edited = await showDialog<FormStep>(
      context: context,
      builder: (ctx) => _FormStepDialog(form: form, step: step.copy()),
    );
    if (edited == null) return;
    final i = form.steps.indexWhere((s) => s.id == step.id);
    if (i >= 0) form.steps[i] = edited;
    await state.saveForms();
    setState(() {});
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
                'فرم‌ها',
                subtitle: 'فرم چندمرحله‌ای — وضعیت هر کاربر بعد از هر مرحله ذخیره می‌شود و پس از restart ادامه می‌یابد',
                trailing: Wrap(
                  spacing: 8,
                  children: [
                    GlassButton(
                      label: 'فرم جدید',
                      icon: Icons.add,
                      primary: true,
                      onPressed: _createForm,
                    ),
                    GlassButton(
                      label: 'خروجی JSON',
                      icon: Icons.download,
                      onPressed: selected == null
                          ? null
                          : () async {
                              final ok = await saveTextFile(
                                context,
                                'form-${selected.id}.json',
                                const JsonEncoder.withIndent('  ')
                                    .convert(selected.toJson()),
                              );
                              if (ok && context.mounted) {
                                showSnack(context, 'فرم صادر شد. ✅');
                              }
                            },
                    ),
                    GlassButton(
                      label: 'ورود JSON',
                      icon: Icons.upload,
                      onPressed: () async {
                        final content = await pickTextFile(context);
                        if (content == null) return;
                        try {
                          final form = FormDefinition.fromJson(
                            Map<String, dynamic>.from(
                              jsonDecode(content) as Map,
                            ),
                          );
                          state.forms.add(form);
                          await state.saveForms();
                          setState(() => _selectedId = form.id);
                        } catch (e) {
                          if (context.mounted) {
                            showSnack(context, 'فایل فرم معتبر نیست: $e');
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 300,
                      child: GlassCard(
                        padding: const EdgeInsets.all(8),
                        child: state.forms.isEmpty
                            ? const Center(child: Text('فرمی نیست.'))
                            : ListView.builder(
                                itemCount: state.forms.length,
                                itemBuilder: (context, i) {
                                  final form = state.forms[i];
                                  return ListTile(
                                    selected: form.id == _selectedId,
                                    selectedTileColor: const Color(0xFF2AABEE)
                                        .withValues(alpha: 0.15),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    leading: const Icon(Icons.assignment),
                                    title: Text(form.name),
                                    subtitle: Text('${form.steps.length} سؤال'),
                                    onTap: () =>
                                        setState(() => _selectedId = form.id),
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
                                child: Text('یک فرم را انتخاب کنید.'),
                              ),
                            )
                          : _formDetail(selected),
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

  Widget _formDetail(FormDefinition form) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      form.name,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (form.description.isNotEmpty)
                      Text(
                        form.description,
                        style: const TextStyle(color: Colors.white60),
                      ),
                    Text(
                      'شناسه: ${form.id}',
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'مشخصات فرم',
                icon: const Icon(Icons.settings),
                onPressed: () => _editFormMeta(form),
              ),
              IconButton(
                tooltip: 'کپی فرم',
                icon: const Icon(Icons.copy),
                onPressed: () async {
                  final copy = form.copy()
                    ..id = newId('form')
                    ..name = '${form.name} (کپی)';
                  state.forms.add(copy);
                  await state.saveForms();
                  setState(() => _selectedId = copy.id);
                },
              ),
              IconButton(
                tooltip: 'حذف فرم',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  final ok = await confirmDialog(
                    context,
                    'حذف فرم',
                    '«${form.name}» حذف شود؟',
                  );
                  if (!ok) return;
                  state.forms.removeWhere((f) => f.id == form.id);
                  await state.saveForms();
                  setState(() => _selectedId = null);
                },
              ),
            ],
          ),
          const Divider(),
          Expanded(
            child: form.steps.isEmpty
                ? const Center(child: Text('هنوز سؤالی ندارد.'))
                : ListView.builder(
                    itemCount: form.steps.length,
                    itemBuilder: (context, i) {
                      final step = form.steps[i];
                      return ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 14,
                          child: Text('${i + 1}'),
                        ),
                        title: Text(step.title),
                        subtitle: Text(
                          '${FormStepType.label(step.type)}${step.required ? ' — اجباری' : ' — اختیاری'}'
                          '${step.skipIfStepId.isNotEmpty ? ' — شرط پرش دارد' : ''}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Colors.white54,
                          ),
                        ),
                        trailing: Wrap(
                          spacing: 2,
                          children: [
                            IconButton(
                              tooltip: 'بالا',
                              icon: const Icon(Icons.arrow_upward, size: 18),
                              onPressed: i == 0
                                  ? null
                                  : () async {
                                      final tmp = form.steps[i - 1];
                                      form.steps[i - 1] = step;
                                      form.steps[i] = tmp;
                                      await state.saveForms();
                                      setState(() {});
                                    },
                            ),
                            IconButton(
                              tooltip: 'پایین',
                              icon: const Icon(Icons.arrow_downward, size: 18),
                              onPressed: i == form.steps.length - 1
                                  ? null
                                  : () async {
                                      final tmp = form.steps[i + 1];
                                      form.steps[i + 1] = step;
                                      form.steps[i] = tmp;
                                      await state.saveForms();
                                      setState(() {});
                                    },
                            ),
                            IconButton(
                              tooltip: 'ویرایش سؤال',
                              icon: const Icon(Icons.edit, size: 18),
                              onPressed: () => _editStep(form, step),
                            ),
                            IconButton(
                              tooltip: 'حذف سؤال',
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: () async {
                                form.steps.removeAt(i);
                                await state.saveForms();
                                setState(() {});
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: GlassButton(
              label: 'افزودن سؤال',
              icon: Icons.add,
              primary: true,
              onPressed: () async {
                final step = FormStep(id: newId('step'), title: 'سؤال جدید؟');
                form.steps.add(step);
                await state.saveForms();
                setState(() {});
                if (mounted) await _editStep(form, step);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _FormStepDialog extends StatefulWidget {
  final FormDefinition form;
  final FormStep step;
  const _FormStepDialog({required this.form, required this.step});

  @override
  State<_FormStepDialog> createState() => _FormStepDialogState();
}

class _FormStepDialogState extends State<_FormStepDialog> {
  late final TextEditingController _title;
  late final TextEditingController _hint;
  late final TextEditingController _options;
  late final TextEditingController _min;
  late final TextEditingController _max;
  late final TextEditingController _regex;
  late final TextEditingController _defaultValue;
  late final TextEditingController _skipEquals;
  late final TextEditingController _extensions;
  late final TextEditingController _maxFileMb;

  FormStep get step => widget.step;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: step.title);
    _hint = TextEditingController(text: step.hint);
    _options = TextEditingController(text: step.options.join('\n'));
    _min = TextEditingController(text: step.min?.toString() ?? '');
    _max = TextEditingController(text: step.max?.toString() ?? '');
    _regex = TextEditingController(text: step.regex);
    _defaultValue = TextEditingController(text: step.defaultValue);
    _skipEquals = TextEditingController(text: step.skipIfEquals);
    _extensions = TextEditingController(text: step.allowedExtensions);
    _maxFileMb = TextEditingController(text: '${step.maxFileMb}');
  }

  @override
  void dispose() {
    for (final c in [
      _title,
      _hint,
      _options,
      _min,
      _max,
      _regex,
      _defaultValue,
      _skipEquals,
      _extensions,
      _maxFileMb,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final otherSteps = widget.form.steps.where((s) => s.id != step.id).toList();
    return AlertDialog(
      title: const Text('ویرایش سؤال'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: 'عنوان سؤال',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _hint,
                decoration: const InputDecoration(
                  labelText: 'متن راهنما (اختیاری)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: step.type,
                decoration: const InputDecoration(
                  labelText: 'نوع سؤال',
                  border: OutlineInputBorder(),
                ),
                items: FormStepType.all
                    .map(
                      (t) => DropdownMenuItem(
                        value: t,
                        child: Text(FormStepType.label(t)),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => step.type = v ?? step.type),
              ),
              SwitchListTile(
                title: const Text('اجباری'),
                value: step.required,
                onChanged: (v) => setState(() => step.required = v),
              ),
              if (step.type == FormStepType.singleChoice ||
                  step.type == FormStepType.multiChoice) ...[
                TextField(
                  controller: _options,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'گزینه‌ها (هر گزینه در یک خط)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (step.type == FormStepType.number) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _min,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'حداقل',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _max,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'حداکثر',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if (step.type == FormStepType.fileUpload) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _extensions,
                        decoration: const InputDecoration(
                          labelText: 'پسوندهای مجاز (jpg,pdf)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _maxFileMb,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'حداکثر حجم (MB)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _regex,
                decoration: const InputDecoration(
                  labelText: 'Regex اعتبارسنجی (اختیاری)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _defaultValue,
                decoration: const InputDecoration(
                  labelText: 'پاسخ پیش‌فرض (اختیاری)',
                  border: OutlineInputBorder(),
                ),
              ),
              const Divider(height: 28),
              const Text(
                'شرط پرش (Skip Logic)',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: step.skipIfStepId.isEmpty
                    ? ''
                    : (otherSteps.any((s) => s.id == step.skipIfStepId)
                          ? step.skipIfStepId
                          : ''),
                decoration: const InputDecoration(
                  labelText: 'اگر پاسخ این سؤال…',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('— بدون شرط پرش —'),
                  ),
                  ...otherSteps.map(
                    (s) => DropdownMenuItem(value: s.id, child: Text(s.title)),
                  ),
                ],
                onChanged: (v) => setState(() => step.skipIfStepId = v ?? ''),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _skipEquals,
                decoration: const InputDecoration(
                  labelText: '…برابر این مقدار بود، این سؤال رد شود',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: () {
            step.title = _title.text.trim().isEmpty
                ? 'سؤال'
                : _title.text.trim();
            step.hint = _hint.text;
            step.options = _options.text
                .split('\n')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList();
            step.min = double.tryParse(_min.text.trim());
            step.max = double.tryParse(_max.text.trim());
            step.regex = _regex.text.trim();
            step.defaultValue = _defaultValue.text;
            step.skipIfEquals = _skipEquals.text;
            step.allowedExtensions = _extensions.text.trim();
            step.maxFileMb = int.tryParse(_maxFileMb.text.trim()) ?? 20;
            Navigator.pop(context, step);
          },
          child: const Text('ذخیره'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Submissions
// ---------------------------------------------------------------------------

class SubmissionsPage extends StatefulWidget {
  final AppState state;
  const SubmissionsPage(this.state, {super.key});

  @override
  State<SubmissionsPage> createState() => _SubmissionsPageState();
}

class _SubmissionsPageState extends State<SubmissionsPage> {
  String? _formFilter;
  final _userFilter = TextEditingController();
  List<FormSubmission> _subs = [];
  bool _loading = false;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _userFilter.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final subs = await state.loadSubmissions(
      formId: _formFilter,
      userId: int.tryParse(_userFilter.text.trim()),
    );
    if (mounted) {
      setState(() {
        _subs = subs;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionTitle(
            'پاسخ‌های فرم',
            subtitle: '${_subs.length} پاسخ ثبت‌شده',
            trailing: Wrap(
              spacing: 8,
              children: [
                GlassButton(
                  label: 'تازه‌سازی',
                  icon: Icons.refresh,
                  onPressed: _reload,
                ),
                GlassButton(
                  label: 'خروجی CSV',
                  icon: Icons.table_chart,
                  onPressed: () async {
                    final csv = submissionsToCsv(_subs, {
                      for (final f in state.forms) f.id: f,
                    });
                    final ok = await saveTextFile(
                      context,
                      'submissions.csv',
                      csv,
                    );
                    if (ok && context.mounted) {
                      showSnack(context, 'CSV ذخیره شد. ✅');
                    }
                  },
                ),
                GlassButton(
                  label: 'خروجی JSON',
                  icon: Icons.download,
                  onPressed: () async {
                    final ok = await saveTextFile(
                      context,
                      'submissions.json',
                      const JsonEncoder.withIndent('  ')
                          .convert(_subs.map((s) => s.toJson()).toList()),
                    );
                    if (ok && context.mounted) {
                      showSnack(context, 'JSON ذخیره شد. ✅');
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String?>(
                  initialValue: _formFilter,
                  decoration: const InputDecoration(
                    labelText: 'فیلتر فرم',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('همه فرم‌ها'),
                    ),
                    ...state.forms.map(
                      (f) => DropdownMenuItem(value: f.id, child: Text(f.name)),
                    ),
                  ],
                  onChanged: (v) {
                    _formFilter = v;
                    _reload();
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _userFilter,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'فیلتر user_id',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _reload(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: GlassCard(
              padding: const EdgeInsets.all(8),
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _subs.isEmpty
                  ? const Center(child: Text('پاسخی ثبت نشده است.'))
                  : ListView.builder(
                      itemCount: _subs.length,
                      itemBuilder: (context, i) {
                        final sub = _subs[i];
                        final form = state.formById(sub.formId);
                        final when = DateTime.fromMillisecondsSinceEpoch(
                          sub.createdAt,
                        );
                        return ExpansionTile(
                          title: Text('${sub.formName} — کاربر ${sub.userId}'),
                          subtitle: Text(
                            '${when.year}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')} '
                            '${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}',
                          ),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(14),
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: SelectableText(
                                  form != null
                                      ? answersSummary(form, sub.answers)
                                      : const JsonEncoder.withIndent('  ')
                                            .convert(sub.answers),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
