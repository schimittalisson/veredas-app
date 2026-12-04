import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/data/repositories/home_repository.dart';
import 'package:veredas/data/sync/outbox_worker.dart';
import 'package:veredas/data/sync/sync_entity.dart';
import 'package:veredas/data/sync/sync_service.dart';

import '../helpers/test_helpers.dart';

// Administração → Dados da base: perguntas frequentes (`base_info`) e redes
// sociais (`social_links`) da tela Início.
//
// As duas entidades passaram de incremental a fullReplace com DELETE físico
// quando a exclusão entrou no app — ver o comentário em `sync_entity.dart`.

Map<String, dynamic> makeBaseInfoJson({
  String id = 'b1',
  String key = 'endereco',
  String label = 'Endereço da base',
  String value = 'R. Padre Anchieta, 97',
  int ordering = 1,
}) =>
    {
      'id': id,
      'key': key,
      'label': label,
      'value': value,
      'ordering': ordering,
      'updated_at': DateTime.utc(2026, 8, 1).toIso8601String(),
    };

Map<String, dynamic> makeSocialLinkJson({
  String id = 's1',
  String platform = 'instagram',
  String url = 'https://instagram.com/jocumveredas/',
  String? label,
  int ordering = 1,
  bool isActive = true,
  DateTime? deletedAt,
}) =>
    {
      'id': id,
      'platform': platform,
      'url': url,
      'label': label,
      'ordering': ordering,
      'is_active': isActive,
      'updated_at': DateTime.utc(2026, 8, 1).toIso8601String(),
      if (deletedAt != null) 'deleted_at': deletedAt.toIso8601String(),
    };

void main() {
  late AppDatabase db;
  late FakeRemoteSource remote;
  late HomeRepository repo;

  setUp(() {
    db = createTestDatabase();
    remote = FakeRemoteSource();
    repo = HomeRepository(db);
  });
  tearDown(() => db.close());

  Future<void> seedInfo(List<Map<String, dynamic>> rows) async {
    for (final r in rows) {
      await syncEntityByName('base_info')!.upsert(db, r);
    }
  }

  Future<void> seedLinks(List<Map<String, dynamic>> rows) async {
    for (final r in rows) {
      await syncEntityByName('social_links')!.upsert(db, r);
    }
  }

  Future<List<OutboxRow>> outbox() => db.select(db.outboxEntries).get();

  OutboxWorker worker() => OutboxWorker(
        db: db,
        remote: remote,
        isConnected: () async => true,
      );

  group('perguntas frequentes', () {
    test('criar deriva a key do título e vai para o fim da lista', () async {
      await seedInfo([
        makeBaseInfoJson(id: 'b1', key: 'endereco', ordering: 1),
        makeBaseInfoJson(id: 'b2', key: 'cep', label: 'CEP', ordering: 4),
      ]);

      final id = await repo.createBaseInfo(
        label: 'Horário de culto',
        value: 'Quinta, 19h',
      );

      final row = await (db.select(db.baseInfoRows)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      expect(row.key, 'horario-de-culto');
      expect(row.ordering, 5);

      final entry = (await outbox()).single;
      expect(entry.entity, 'base_info');
      expect(entry.op, 'insert');
      expect(jsonDecode(entry.payload), {
        'id': id,
        'key': 'horario-de-culto',
        'label': 'Horário de culto',
        'value': 'Quinta, 19h',
        'ordering': 5,
      });
    });

    test('key repetida ganha sufixo em vez de estourar no índice único',
        () async {
      await seedInfo([makeBaseInfoJson(key: 'cep', label: 'CEP')]);

      final id = await repo.createBaseInfo(label: 'CEP', value: '89204-620');

      final row = await (db.select(db.baseInfoRows)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      expect(row.key, 'cep-2');
    });

    test('o lápis da tela Início troca só o valor', () async {
      await seedInfo([makeBaseInfoJson()]);

      await repo.updateBaseInfo(id: 'b1', value: 'Rua Nova, 1');

      final row = await db.select(db.baseInfoRows).getSingle();
      expect(row.value, 'Rua Nova, 1');
      expect(row.label, 'Endereço da base');
      // Sem `label` no payload: o servidor mantém o que tem.
      expect(jsonDecode((await outbox()).single.payload), {
        'value': 'Rua Nova, 1',
      });
    });

    test('o editor troca título e valor', () async {
      await seedInfo([makeBaseInfoJson()]);

      await repo.updateBaseInfo(id: 'b1', label: 'Endereço', value: 'Rua X');

      final row = await db.select(db.baseInfoRows).getSingle();
      expect(row.label, 'Endereço');
      expect(jsonDecode((await outbox()).single.payload), {
        'value': 'Rua X',
        'label': 'Endereço',
      });
    });

    test('excluir é DELETE físico e sai do cache na hora', () async {
      await seedInfo([makeBaseInfoJson()]);

      await repo.deleteBaseInfo('b1');

      expect(await db.baseInfoRows.count().getSingle(), 0);
      final entry = (await outbox()).single;
      expect(entry.op, 'delete');

      await worker().drain();
      final call = remote.calls.single;
      // Um soft delete viraria `update` e deixaria a linha no índice único de
      // `key`: recriar o item com o mesmo título bateria nele.
      expect(call.method, 'delete');
      expect(call.table, 'base_info');
    });

    test('reordenar só escreve as linhas que mudaram de lugar', () async {
      await seedInfo([
        makeBaseInfoJson(id: 'b1', key: 'a', ordering: 1),
        makeBaseInfoJson(id: 'b2', key: 'b', ordering: 2),
        makeBaseInfoJson(id: 'b3', key: 'c', ordering: 3),
      ]);

      // Troca as duas primeiras; a terceira fica onde estava.
      await repo.reorderBaseInfo(['b2', 'b1', 'b3']);

      final entries = await outbox();
      expect(entries.map((e) => e.rowId), unorderedEquals(['b1', 'b2']));
      final rows = await (db.select(db.baseInfoRows)
            ..orderBy([(t) => OrderingTerm.asc(t.ordering)]))
          .get();
      expect(rows.map((r) => r.id), ['b2', 'b1', 'b3']);
    });
  });

  group('redes sociais', () {
    test('criar manda a linha inteira, no fim da lista', () async {
      await seedLinks([makeSocialLinkJson(ordering: 3)]);

      final id = await repo.createSocialLink(
        platform: 'whatsapp',
        url: 'https://wa.me/554730857873',
      );

      final entry = (await outbox()).single;
      expect(entry.entity, 'social_links');
      expect(jsonDecode(entry.payload), {
        'id': id,
        'platform': 'whatsapp',
        'url': 'https://wa.me/554730857873',
        'label': null,
        'ordering': 4,
        'is_active': true,
      });
    });

    test('apagar a descrição grava null, no cache e no payload', () async {
      await seedLinks([makeSocialLinkJson(label: 'Instagram da base')]);

      await repo.updateSocialLink(
        id: 's1',
        platform: 'instagram',
        url: 'https://instagram.com/jocumveredas/',
        isActive: false,
      );

      final row = await db.select(db.socialLinkRows).getSingle();
      expect(row.label, isNull);
      expect(row.isActive, isFalse);
      final payload = jsonDecode((await outbox()).single.payload) as Map;
      expect(payload.containsKey('label'), isTrue);
      expect(payload['label'], isNull);
    });

    test('excluir é DELETE físico', () async {
      await seedLinks([makeSocialLinkJson()]);

      await repo.deleteSocialLink('s1');
      await worker().drain();

      expect(await db.socialLinkRows.count().getSingle(), 0);
      expect(remote.calls.single.method, 'delete');
      expect(remote.calls.single.table, 'social_links');
    });
  });

  group('sync', () {
    test('as duas entidades são fullReplace com DELETE físico', () {
      for (final name in ['base_info', 'social_links']) {
        final entity = syncEntityByName(name)!;
        expect(entity.mode, SyncMode.fullReplace, reason: name);
        expect(entity.softDelete, isFalse, reason: name);
      }
    });

    test('item excluído por outro admin sai do cache no pull', () async {
      final sync = SyncService(db: db, remote: remote);
      final entity = syncEntityByName('base_info')!;

      remote.fetchData['base_info'] = [
        makeBaseInfoJson(id: 'b1', key: 'a'),
        makeBaseInfoJson(id: 'b2', key: 'b'),
      ];
      await sync.pull(entity);
      expect(await db.baseInfoRows.count().getSingle(), 2);

      // Era o buraco do incremental: o servidor para de devolver a linha, e
      // sem fullReplace ela ficaria na tela Início de todo mundo.
      remote.fetchData['base_info'] = [makeBaseInfoJson(id: 'b1', key: 'a')];
      await sync.pull(entity);

      final rows = await db.select(db.baseInfoRows).get();
      expect(rows.map((r) => r.id), ['b1']);
    });

    test('rótulo apagado no servidor some do cache dos outros', () async {
      final sync = SyncService(db: db, remote: remote);
      final entity = syncEntityByName('social_links')!;

      remote.fetchData['social_links'] = [
        makeSocialLinkJson(label: 'Instagram da base'),
      ];
      await sync.pull(entity);

      remote.fetchData['social_links'] = [makeSocialLinkJson()];
      await sync.pull(entity);

      // Com `insertOnConflictUpdate(SocialLinkRow(...))` o null era omitido
      // e o rótulo antigo ficava.
      expect((await db.select(db.socialLinkRows).getSingle()).label, isNull);
    });

    test('lápide vinda do admin não entra no cache', () async {
      final sync = SyncService(db: db, remote: remote);
      final entity = syncEntityByName('social_links')!;

      // Linhas antigas, apagadas por soft delete antes desta versão: a policy
      // FOR ALL do admin as devolve (ver `documents_test.dart`).
      remote.fetchData['social_links'] = [
        makeSocialLinkJson(id: 's1'),
        makeSocialLinkJson(
          id: 's2',
          platform: 'x',
          deletedAt: DateTime.utc(2026, 9, 1),
        ),
      ];
      await sync.pull(entity);

      final rows = await db.select(db.socialLinkRows).get();
      expect(rows.map((r) => r.id), ['s1']);
    });
  });
}
