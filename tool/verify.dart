/// Pure-Dart verification of models/validation. Run with:
///   dart tool/verify.dart
import 'dart:convert';
import 'dart:io';

import '../lib/models.dart';

int _passed = 0;
void check(bool condition, String label) {
  if (!condition) {
    stderr.writeln('FAIL: $label');
    exit(1);
  }
  _passed++;
  stdout.writeln('ok: $label');
}

void main() {
  // Menu tree helpers
  final nodes = [
    MenuNode(id: 'a', title: 'A', order: 1),
    MenuNode(id: 'b', title: 'B', order: 0),
    MenuNode(id: 'a1', parentId: 'a', title: 'A1'),
    MenuNode(id: 'a2', parentId: 'a1', title: 'A2'),
  ];
  check(
    childrenOf(nodes, null).map((n) => n.id).join() == 'ba',
    'childrenOf sorts by order',
  );
  check(
    descendantIds(nodes, 'a').containsAll({'a1', 'a2'}),
    'descendantIds finds nested children',
  );
  check(wouldCycle(nodes, 'a', 'a2'), 'wouldCycle blocks reparent cycle');
  check(!wouldCycle(nodes, 'a1', 'b'), 'wouldCycle allows valid reparent');
  check(nodeDepth(nodes, nodes[3]) == 2, 'nodeDepth counts ancestors');

  // Drag & drop move (reorder + reparent + cycle prevention)
  final tree = [
    MenuNode(id: 'r1', title: 'R1', order: 0),
    MenuNode(id: 'r2', title: 'R2', order: 1),
    MenuNode(id: 'r3', title: 'R3', order: 2),
    MenuNode(id: 'c1', parentId: 'r1', title: 'C1', order: 0),
    MenuNode(id: 'c2', parentId: 'r1', title: 'C2', order: 1),
  ];
  check(
    moveMenuNode(tree, 'r3', newParentId: null, beforeId: 'r1') &&
        childrenOf(tree, null).map((n) => n.id).join() == 'r3r1r2',
    'moveMenuNode reorders siblings (before)',
  );
  check(
    moveMenuNode(tree, 'c2', newParentId: 'r2') &&
        nodeById(tree, 'c2')!.parentId == 'r2' &&
        childrenOf(tree, 'r1').map((n) => n.id).join() == 'c1',
    'moveMenuNode reparents into another node',
  );
  check(
    moveMenuNode(tree, 'c2', newParentId: null, afterId: 'r2') &&
        childrenOf(tree, null).map((n) => n.id).join() == 'r3r1r2c2',
    'moveMenuNode moves to root after a sibling',
  );
  check(
    !moveMenuNode(tree, 'r1', newParentId: 'c1') &&
        nodeById(tree, 'r1')!.parentId == null,
    'moveMenuNode blocks drop onto descendant (cycle)',
  );
  check(
    !moveMenuNode(tree, 'r1', newParentId: 'r1'),
    'moveMenuNode blocks drop onto itself',
  );
  check(
    !moveMenuNode(tree, 'r1', newParentId: null, beforeId: 'c1'),
    'moveMenuNode blocks anchor from another parent',
  );
  check(
    childrenOf(tree, null).map((n) => n.order).join() == '0123',
    'moveMenuNode renormalizes sibling order',
  );

  // Menu JSON round-trip
  final menu = defaultMenu();
  final menuBack =
      (jsonDecode(jsonEncode(menu.map((e) => e.toJson()).toList())) as List)
          .map((e) => MenuNode.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
  check(menuBack.length == 3, 'menu JSON round-trip count');
  check(
    menuBack[1].actionType == MenuAction.requestContact,
    'menu JSON keeps requestContact',
  );

  // Form JSON round-trip + validation
  final form = sampleForm();
  final formBack = FormDefinition.fromJson(
    jsonDecode(jsonEncode(form.toJson())) as Map<String, dynamic>,
  );
  check(formBack.steps.length == 4, 'form JSON round-trip steps');
  check(formBack.steps[2].options.length == 3, 'form options preserved');

  final numberStep = FormStep(
    id: 'n',
    title: 'عدد',
    type: FormStepType.number,
    min: 1,
    max: 10,
  );
  check(validateAnswer(numberStep, '5').error == null, 'number in range ok');
  check(
    validateAnswer(numberStep, '50').error != null,
    'number over max rejected',
  );
  check(validateAnswer(numberStep, 'abc').error != null, 'non-number rejected');

  final phoneStep = FormStep(id: 'p', title: 'تلفن', type: FormStepType.phone);
  check(
    validateAnswer(phoneStep, '+98 912 000 0000').error == null,
    'phone accepted',
  );
  check(validateAnswer(phoneStep, '12').error != null, 'short phone rejected');

  final dateStep = FormStep(id: 'd', title: 'تاریخ', type: FormStepType.date);
  check(
    validateAnswer(dateStep, '2026-12-15').value == '2026-12-15',
    'date normalized',
  );
  check(
    validateAnswer(dateStep, 'not-a-date').error != null,
    'bad date rejected',
  );

  final requiredStep = FormStep(id: 'r', title: 'اجباری');
  check(
    validateAnswer(requiredStep, '').error != null,
    'empty required rejected',
  );
  final optionalStep = FormStep(id: 'o', title: 'اختیاری', required: false);
  check(
    validateAnswer(optionalStep, '').error == null,
    'empty optional accepted',
  );

  // Skip logic
  final skipForm = FormDefinition(
    id: 'f',
    name: 'F',
    steps: [
      FormStep(id: 'kind', title: 'نوع'),
      FormStep(
        id: 'detail',
        title: 'جزئیات',
        skipIfStepId: 'kind',
        skipIfEquals: 'سایر',
      ),
      FormStep(id: 'end', title: 'پایان'),
    ],
  );
  check(
    nextStepIndex(skipForm, 1, {'kind': 'سایر'}) == 2,
    'skip logic skips matching step',
  );
  check(
    nextStepIndex(skipForm, 1, {'kind': 'خرید'}) == 1,
    'skip logic keeps non-matching step',
  );

  // File kind + bytes + csv
  check(fileKindForName('a.JPG') == 'photo', 'jpg -> photo');
  check(fileKindForName('a.mp4') == 'video', 'mp4 -> video');
  check(fileKindForName('a.ogg') == 'voice', 'ogg -> voice');
  check(fileKindForName('a.pdf') == 'document', 'pdf -> document');
  check(formatBytes(50 * 1024 * 1024).contains('50'), 'formatBytes MB');
  check(csvEscape('a,"b"') == '"a,""b"""', 'csvEscape quotes');

  // User + script round-trip
  final user = UserRecord(
    userId: 42,
    chatId: 42,
    firstName: 'جابر',
    phone: '+989120000000',
    phoneIsOwn: true,
    settings: {'vip': true},
  );
  final userBack = UserRecord.fromJson(user.toJson());
  check(
    userBack.phoneIsOwn && userBack.settings['vip'] == true,
    'user JSON round-trip',
  );
  final script = sampleScript();
  final scriptBack = ScriptRecord.fromJson(
    jsonDecode(jsonEncode(script.toJson())) as Map<String, dynamic>,
  );
  check(scriptBack.code.contains('onMessage'), 'script JSON round-trip');
  check(!scriptBack.enabled, 'sample script ships disabled');

  stdout.writeln('VERIFY PASSED ($_passed checks)');
}
