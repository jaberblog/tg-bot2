import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_bot_manager/models.dart';

void main() {
  group('menu tree', () {
    test('children sorted, cycle detection, depth', () {
      final nodes = [
        MenuNode(id: 'a', title: 'A', order: 1),
        MenuNode(id: 'b', title: 'B', order: 0),
        MenuNode(id: 'a1', parentId: 'a', title: 'A1'),
      ];
      expect(childrenOf(nodes, null).map((n) => n.id), ['b', 'a']);
      expect(wouldCycle(nodes, 'a', 'a1'), isTrue);
      expect(nodeDepth(nodes, nodes[2]), 1);
    });

    test('drag & drop move: reorder, reparent, cycle blocked', () {
      final tree = [
        MenuNode(id: 'r1', title: 'R1', order: 0),
        MenuNode(id: 'r2', title: 'R2', order: 1),
        MenuNode(id: 'c1', parentId: 'r1', title: 'C1'),
      ];
      expect(
        moveMenuNode(tree, 'r2', newParentId: null, beforeId: 'r1'),
        isTrue,
      );
      expect(childrenOf(tree, null).map((n) => n.id), ['r2', 'r1']);
      expect(moveMenuNode(tree, 'c1', newParentId: 'r2'), isTrue);
      expect(nodeById(tree, 'c1')!.parentId, 'r2');
      expect(moveMenuNode(tree, 'r2', newParentId: 'c1'), isFalse);
      expect(moveMenuNode(tree, 'r2', newParentId: 'r2'), isFalse);
    });

    test('JSON round-trip keeps requestContact', () {
      final back = defaultMenu()
          .map(
            (e) => MenuNode.fromJson(
              jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>,
            ),
          )
          .toList();
      expect(back[1].actionType, MenuAction.requestContact);
    });
  });

  group('form validation', () {
    test('number range', () {
      final step = FormStep(
        id: 'n',
        title: 'n',
        type: FormStepType.number,
        min: 1,
        max: 10,
      );
      expect(validateAnswer(step, '5').error, isNull);
      expect(validateAnswer(step, '50').error, isNotNull);
    });

    test('phone and date', () {
      final phone = FormStep(id: 'p', title: 'p', type: FormStepType.phone);
      expect(validateAnswer(phone, '+98 912 000 0000').error, isNull);
      final date = FormStep(id: 'd', title: 'd', type: FormStepType.date);
      expect(validateAnswer(date, '2026-12-15').value, '2026-12-15');
    });

    test('skip logic', () {
      final form = FormDefinition(
        id: 'f',
        name: 'F',
        steps: [
          FormStep(id: 'kind', title: 'k'),
          FormStep(
            id: 'detail',
            title: 'd',
            skipIfStepId: 'kind',
            skipIfEquals: 'other',
          ),
          FormStep(id: 'end', title: 'e'),
        ],
      );
      expect(nextStepIndex(form, 1, {'kind': 'other'}), 2);
      expect(nextStepIndex(form, 1, {'kind': 'buy'}), 1);
    });
  });

  test('file kind by extension', () {
    expect(fileKindForName('x.png'), 'photo');
    expect(fileKindForName('x.mp4'), 'video');
    expect(fileKindForName('x.pdf'), 'document');
  });
}
