import 'package:drift/drift.dart' show Migrator;
import 'package:flutter_test/flutter_test.dart';

import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/data/repositories/agenda_repository.dart';
import 'package:veredas/data/repositories/home_repository.dart';
import 'package:veredas/data/sync/outbox_worker.dart';
import 'package:veredas/data/sync/sync_entity.dart';
import 'package:veredas/data/sync/sync_service.dart';

import '../helpers/test_helpers.dart';

// Campo apagado tem de sair do cache.
//
// O `insertOnConflictUpdate` do drift omitia as colunas nulas de uma data
// class, e o valor antigo ficava: no pull (para sempre, porque o próximo pull
// manda o mesmo null), na escrita otimista e no rollback de uma escrita
// recusada. Ver `lib/data/local/upsert.dart`.

void main() {
  late AppDatabase db;
  late FakeRemoteSource remote;
  late SyncService sync;

  setUp(() {
    db = createTestDatabase();
    remote = FakeRemoteSource();
    sync = SyncService(db: db, remote: remote);
  });
  tearDown(() => db.close());

  Future<EventRow> event() => db.select(db.eventRows).getSingle();

  group('pull', () {
    test('local apagado no servidor some do evento', () async {
      final entity = syncEntityByName('events')!;
      remote.fetchData['events'] = [
        makeEventJson(location: 'Salão principal', category: 'culto'),
      ];
      await sync.pull(entity);
      expect((await event()).location, 'Salão principal');

      remote.fetchData['events'] = [
        makeEventJson(updatedAt: DateTime.utc(2026, 8, 2)),
      ];
      await sync.pull(entity);

      final row = await event();
      expect(row.location, isNull);
      expect(row.category, isNull);
    });

    test('título apagado no servidor some do aviso', () async {
      final entity = syncEntityByName('announcements')!;
      remote.fetchData['announcements'] = [makeAnnouncementJson()];
      await sync.pull(entity);

      remote.fetchData['announcements'] = [
        makeAnnouncementJson(title: null, updatedAt: DateTime.utc(2026, 8, 2)),
      ];
      await sync.pull(entity);

      expect((await db.select(db.announcementRows).getSingle()).title, isNull);
    });

    test('o nome do autor do aviso fica se o perfil dele não está no cache',
        () async {
      // O nome é copiado do cache de perfis, e um membro removido sai dele.
      // Sem perfil, a cópia que já estava é a melhor informação que há.
      await syncEntityByName('profiles')!.upsert(
        db,
        makeProfileJson(id: 'u1', fullName: 'Ana'),
      );
      final entity = syncEntityByName('announcements')!;
      remote.fetchData['announcements'] = [makeAnnouncementJson(authorId: 'u1')];
      await sync.pull(entity);
      expect((await db.select(db.announcementRows).getSingle()).authorName,
          'Ana');

      await db.delete(db.profileRows).go();
      remote.fetchData['announcements'] = [
        makeAnnouncementJson(authorId: 'u1', updatedAt: DateTime.utc(2026, 8, 2)),
      ];
      await sync.pull(entity);

      expect((await db.select(db.announcementRows).getSingle()).authorName,
          'Ana');
    });

    test('sem autor no servidor, o aviso fica sem nome', () async {
      await syncEntityByName('profiles')!.upsert(
        db,
        makeProfileJson(id: 'u1', fullName: 'Ana'),
      );
      final entity = syncEntityByName('announcements')!;
      remote.fetchData['announcements'] = [makeAnnouncementJson(authorId: 'u1')];
      await sync.pull(entity);

      // A conta do autor foi apagada: a FK é `on delete set null`.
      remote.fetchData['announcements'] = [
        makeAnnouncementJson(updatedAt: DateTime.utc(2026, 8, 2)),
      ];
      await sync.pull(entity);

      final row = await db.select(db.announcementRows).getSingle();
      expect(row.authorId, isNull);
      expect(row.authorName, isNull);
    });
  });

  group('escrita', () {
    test('apagar o local no editor apaga no cache na hora', () async {
      await syncEntityByName('events')!.upsert(
        db,
        makeEventJson(location: 'Salão principal', description: 'Traga a Bíblia'),
      );

      await AgendaRepository(db).updateEvent(
        id: 'e1',
        title: 'Reunião de obreiros',
        startsAt: DateTime.utc(2026, 8, 15, 19),
      );

      final row = await event();
      expect(row.location, isNull);
      expect(row.description, isNull);
    });

    test('apagar o título do aviso apaga no cache na hora', () async {
      await syncEntityByName('announcements')!.upsert(
        db,
        makeAnnouncementJson(),
      );

      await HomeRepository(db).updateAnnouncement(
        id: 'a1',
        body: 'Reunião sexta às 19h',
      );

      expect((await db.select(db.announcementRows).getSingle()).title, isNull);
    });

    test('escrita recusada volta ao campo vazio de antes', () async {
      // Sem local antes; a edição põe um; o servidor recusa. O rollback
      // restaura a linha anterior — e o null dela precisa ser gravado.
      await syncEntityByName('events')!.upsert(db, makeEventJson());
      await AgendaRepository(db).updateEvent(
        id: 'e1',
        title: 'Reunião de obreiros',
        startsAt: DateTime.utc(2026, 8, 15, 19),
        location: 'Salão principal',
      );
      expect((await event()).location, 'Salão principal');

      remote.updateErrors['events'] = makeRlsException();
      await OutboxWorker(
        db: db,
        remote: remote,
        isConnected: () async => true,
      ).drain();

      expect((await event()).location, isNull);
    });
  });

  group('cache v10', () {
    test('apaga as marcas d\'água: o próximo pull traz tudo, com os nulos',
        () async {
      // O valor velho que já está no aparelho só sairia quando a linha
      // mudasse de novo no servidor; o pull incremental não a traria.
      final entity = syncEntityByName('events')!;
      remote.fetchData['events'] = [makeEventJson(location: 'Salão')];
      await sync.pull(entity);
      expect(await db.select(db.syncStates).get(), isNotEmpty);

      await db.migration.onUpgrade(Migrator(db), 9, 10);

      expect(await db.select(db.syncStates).get(), isEmpty);
      remote.fetchData['events'] = [makeEventJson()];
      await sync.pull(entity);
      final fetch = remote.calls.lastWhere((c) => c.method == 'fetch');
      // Sem marca d'água, o pull parte da época (menos a janela de 2 min):
      // traz a tabela inteira.
      expect(
        DateTime.parse(fetch.extra!['gtValue'] as String)
            .isBefore(DateTime.utc(1971)),
        isTrue,
      );
      expect((await event()).location, isNull);
    });
  });
}
