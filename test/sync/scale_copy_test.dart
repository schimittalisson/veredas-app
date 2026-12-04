import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/data/models/app_role.dart';
import 'package:veredas/data/repositories/scales_repository.dart';
import 'package:veredas/data/sync/sync_entity.dart';

import '../helpers/test_helpers.dart';

// "Copiar da semana anterior" na tela Escalas.
//
// O que estes testes protegem: as datas caem no mesmo dia da semana sete dias
// depois (inclusive na virada de ano), a cópia sai pela outbox como qualquer
// criação, o modo substituir apaga o destino, e quem saiu da base não é
// escalado de novo.

void main() {
  late AppDatabase db;
  late ScalesRepository repo;

  final monday = DateTime(2026, 11, 30);
  final nextMonday = DateTime(2026, 12, 7);

  Future<void> seedProfile(String id, {bool approved = true}) =>
      db.into(db.profileRows).insert(
            ProfileRow(
              id: id,
              fullName: id,
              role: AppRole.obreiro,
              isApproved: approved,
              updatedAt: DateTime.utc(2026, 9, 1),
            ),
          );

  /// Uma atribuição vinda do servidor — pelo pull, e não pelo repositório,
  /// para a outbox começar vazia.
  Future<void> seed({
    required String id,
    required DateTime startsOn,
    DateTime? endsOn,
    String scaleTypeId = 'st1',
    String? slot,
    List<String> memberIds = const [],
    List<String> memberNames = const [],
    String? assigneeId,
    String? notes,
  }) =>
      syncEntityByName('scale_assignments')!.upsert(db, {
        'id': id,
        'scale_type_id': scaleTypeId,
        'starts_on': startsOn.toIso8601String(),
        'ends_on': endsOn?.toIso8601String(),
        'slot': slot,
        'task': null,
        'assignee_id': assigneeId,
        'assignee_name': null,
        'member_ids': memberIds,
        'member_names': memberNames,
        'notes': notes,
        'created_by': null,
        'updated_at': DateTime.utc(2026, 9, 1).toIso8601String(),
      });

  Future<List<ScaleAssignmentRow>> rowsFrom(DateTime from) async =>
      (await db.select(db.scaleAssignmentRows).get())
          .where((r) => !r.startsOn.isBefore(from))
          .toList()
        ..sort((a, b) => a.startsOn.compareTo(b.startsOn));

  setUp(() async {
    db = createTestDatabase();
    repo = ScalesRepository(db);
    await seedProfile('u1');
    await seedProfile('u2');
  });
  tearDown(() => db.close());

  test('copia cada atribuição sete dias depois, com id novo', () async {
    await seed(
      id: 'a',
      startsOn: monday,
      slot: 'Recolher',
      memberIds: ['u1', 'u2'],
      memberNames: ['Visitante'],
      assigneeId: 'u1',
      notes: 'Levar luvas',
    );
    await seed(id: 'b', startsOn: DateTime(2026, 12, 6), memberIds: ['u2']);

    final result = await repo.copyWeek(
      scaleTypeId: 'st1',
      toWeekStart: nextMonday,
    );

    expect(result, (copied: 2, skipped: 0));
    final copies = await rowsFrom(nextMonday);
    expect(copies.map((r) => r.startsOn), [
      DateTime(2026, 12, 7),
      DateTime(2026, 12, 13),
    ]);
    expect(copies.map((r) => r.id), isNot(contains('a')));
    final first = copies.first;
    expect(first.slot, 'Recolher');
    expect(first.memberIds, ['u1', 'u2']);
    expect(first.memberNames, ['Visitante']);
    expect(first.assigneeId, 'u1');
    expect(first.notes, 'Levar luvas');

    // As originais continuam onde estavam.
    expect((await rowsFrom(monday)).length, 4);

    // E a cópia sobe como qualquer criação: um insert por atribuição.
    final outbox = await db.select(db.outboxEntries).get();
    expect(outbox.map((e) => e.op), ['insert', 'insert']);
    final payload = jsonDecode(outbox.first.payload) as Map<String, dynamic>;
    expect(payload['starts_on'], '2026-12-07');
    expect(payload['member_ids'], ['u1', 'u2']);
  });

  test('a virada de ano cai no mesmo dia da semana', () async {
    await seed(
      id: 'a',
      startsOn: DateTime(2026, 12, 31), // quinta
      endsOn: DateTime(2027, 1, 2),
      memberIds: ['u1'],
    );

    await repo.copyWeek(scaleTypeId: 'st1', toWeekStart: DateTime(2027, 1, 4));

    final copy = (await rowsFrom(DateTime(2027, 1, 4))).single;
    expect(copy.startsOn, DateTime(2027, 1, 7));
    expect(copy.startsOn.weekday, DateTime.thursday);
    expect(copy.endsOn, DateTime(2027, 1, 9));
  });

  test('só a semana anterior, e só desta escala', () async {
    await seed(id: 'antes', startsOn: DateTime(2026, 11, 29), memberIds: ['u1']);
    await seed(id: 'outra', startsOn: monday, scaleTypeId: 'st2', memberIds: ['u1']);
    await seed(id: 'certa', startsOn: monday, memberIds: ['u1']);

    final result = await repo.copyWeek(
      scaleTypeId: 'st1',
      toWeekStart: nextMonday,
    );

    expect(result.copied, 1);
  });

  test('a segunda do destino não conta como origem', () async {
    // O fim da semana de origem é aberto. Fechado, a atribuição da própria
    // segunda de destino entraria na cópia e seria duplicada para a semana
    // seguinte.
    await seed(id: 'a', startsOn: monday, memberIds: ['u1']);
    await seed(id: 'destino', startsOn: nextMonday, memberIds: ['u2']);

    expect(await repo.countWeek('st1', monday), 1);
    expect(await repo.countWeek('st1', nextMonday), 1);
  });

  test('substituir apaga o que já estava no destino', () async {
    await seed(id: 'a', startsOn: monday, memberIds: ['u1']);
    await seed(id: 'velha', startsOn: DateTime(2026, 12, 9), memberIds: ['u2']);

    await repo.copyWeek(
      scaleTypeId: 'st1',
      toWeekStart: nextMonday,
      replace: true,
    );

    final dest = await rowsFrom(nextMonday);
    expect(dest.single.memberIds, ['u1']);
    expect(dest.single.startsOn, nextMonday);

    // A exclusão vai ao servidor como as outras (soft delete pela outbox).
    final outbox = await db.select(db.outboxEntries).get();
    expect(
      outbox.map((e) => (e.op, e.rowId)),
      contains(('delete', 'velha')),
    );
  });

  test('quem saiu da base não é escalado de novo', () async {
    await seedProfile('revogado', approved: false);
    await seed(
      id: 'grupo',
      startsOn: monday,
      memberIds: ['u1', 'revogado', 'removido'],
      assigneeId: 'removido',
    );
    // Só gente que saiu: a atribuição ficaria vazia, e o CHECK
    // `assignment_has_someone` a recusaria no servidor.
    await seed(
      id: 'vazia',
      startsOn: DateTime(2026, 12, 1),
      memberIds: ['revogado'],
    );
    // Nome digitado à mão não tem como ser conferido: vai como está.
    await seed(
      id: 'visitante',
      startsOn: DateTime(2026, 12, 2),
      memberIds: ['removido'],
      memberNames: ['Visitante'],
    );

    final result = await repo.copyWeek(
      scaleTypeId: 'st1',
      toWeekStart: nextMonday,
    );

    expect(result, (copied: 2, skipped: 1));
    final copies = await rowsFrom(nextMonday);
    expect(copies[0].memberIds, ['u1']);
    expect(copies[0].assigneeId, isNull);
    expect(copies[1].memberIds, isEmpty);
    expect(copies[1].memberNames, ['Visitante']);
  });

  test('semana anterior vazia não copia nada', () async {
    final result = await repo.copyWeek(
      scaleTypeId: 'st1',
      toWeekStart: nextMonday,
    );

    expect(result, (copied: 0, skipped: 0));
    expect(await db.select(db.outboxEntries).get(), isEmpty);
  });

  // Seleção múltipla na tela Escalas: a outra metade do pedido da cópia —
  // copiar traz a semana inteira, e o que não se repete sai em lote.
  group('excluir em lote', () {
    test('cada atribuição vira um soft delete na outbox', () async {
      await seed(id: 'a', startsOn: monday, memberIds: ['u1']);
      await seed(id: 'b', startsOn: monday, memberIds: ['u1']);
      await seed(id: 'c', startsOn: monday, memberIds: ['u1']);

      final n = await repo.deleteAssignments(['a', 'c']);

      expect(n, 2);
      final left = await db.select(db.scaleAssignmentRows).get();
      expect(left.map((r) => r.id), ['b']);
      final entries = await db.select(db.outboxEntries).get();
      expect(entries.map((e) => e.rowId), unorderedEquals(['a', 'c']));
      // A mesma exclusão da tela de edição: update de deleted_at, que é o
      // que a policy de quem cuida da escala permite.
      for (final e in entries) {
        expect(e.op, 'delete');
      }
    });

    test('id que o sync já tirou do cache é ignorado', () async {
      await seed(id: 'a', startsOn: monday, memberIds: ['u1']);

      final n = await repo.deleteAssignments(['a', 'sumiu']);

      expect(n, 1);
      final entries = await db.select(db.outboxEntries).get();
      expect(entries.map((e) => e.rowId), ['a']);
    });

    test('seleção vazia não toca em nada', () async {
      await seed(id: 'a', startsOn: monday, memberIds: ['u1']);

      expect(await repo.deleteAssignments(const []), 0);
      expect(await db.select(db.outboxEntries).get(), isEmpty);
    });
  });
}
