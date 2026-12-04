import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:veredas/core/utils/slug.dart';
import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/data/repositories/outbox_helper.dart';

/// Repositório da tela Início — escrita de avisos e dados da base.
///
/// Toda escrita passa pelo `OutboxHelper`: aplica a mudança otimista no cache
/// (a UI atualiza na hora via Stream) e enfileira na outbox para envio ao
/// servidor quando houver conexão.
///
/// O `authorId` dos avisos é preenchido pelo servidor (RLS exige
/// `author_id = auth.uid()` ou `is_admin()`), não pelo cliente — o PostgREST
/// pode omiti-lo no payload e o default/trigger do banco preenche.
class HomeRepository {
  HomeRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  // --- Announcements --------------------------------------------------------

  /// Cria um aviso. O id é gerado no cliente (UUID v4).
  ///
  /// [authorId] e [authorName] são do usuário atual — usados apenas no cache
  /// otimista. O servidor define `author_id` via RLS.
  Future<String> createAnnouncement({
    required String body,
    String? title,
    bool pinned = false,
    String? authorId,
    String? authorName,
  }) async {
    final id = _uuid.v4();
    final now = DateTime.now().toUtc();

    await OutboxHelper.insert(
      db: _db,
      entity: 'announcements',
      rowId: id,
      payload: {
        'id': id,
        'title': title,
        'body': body,
        'pinned': pinned,
        // author_id é definido pelo servidor (RLS). Não enviar para evitar
        // que o cliente forje a autoria.
      },
      applyChange: () async {
        await _db.into(_db.announcementRows).insertOnConflictUpdate(
              AnnouncementRow(
                id: id,
                authorId: authorId,
                authorName: authorName,
                title: title,
                body: body,
                pinned: pinned,
                createdAt: now,
                updatedAt: now,
              ),
            );
      },
    );

    return id;
  }

  /// Edita um aviso existente.
  Future<void> updateAnnouncement({
    required String id,
    String? title,
    required String body,
    bool pinned = false,
  }) async {
    await OutboxHelper.update(
      db: _db,
      entity: 'announcements',
      rowId: id,
      payload: {
        'title': title,
        'body': body,
        'pinned': pinned,
      },
      applyChange: () async {
        final existing = await (_db.select(_db.announcementRows)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        if (existing == null) return;

        await _db.into(_db.announcementRows).insertOnConflictUpdate(
              existing.copyWith(
                title: Value(title),
                body: body,
                pinned: pinned,
                updatedAt: DateTime.now().toUtc(),
              ),
            );
      },
      queryExisting: () async {
        final row = await (_db.select(_db.announcementRows)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        return row?.toJson();
      },
    );
  }

  /// Remove um aviso (soft delete no servidor).
  Future<void> deleteAnnouncement(String id) async {
    await OutboxHelper.delete(
      db: _db,
      entity: 'announcements',
      rowId: id,
      applyChange: () async {
        await (_db.delete(_db.announcementRows)
              ..where((t) => t.id.equals(id)))
            .go();
      },
      queryExisting: () async {
        final row = await (_db.select(_db.announcementRows)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        return row?.toJson();
      },
    );
  }

  // --- Base info ------------------------------------------------------------
  //
  // Dados da base e redes sociais: só admin escreve (`base_info_admin_write`,
  // `social_links_admin_write`). Pela outbox, como o resto: o item aparece na
  // tela Início na hora e funciona sem sinal; um 403 reverte.
  //
  // Excluir é DELETE físico — ver o comentário das duas entidades em
  // `sync_entity.dart`.

  /// Cria um item de "Dados da base". Devolve o id.
  ///
  /// A `key` não está no formulário: é a chave estável do item, derivada do
  /// rótulo uma vez, aqui, como o `slug` das escalas.
  Future<String> createBaseInfo({
    required String label,
    required String value,
  }) async {
    final id = _uuid.v4();
    final now = DateTime.now().toUtc();
    final existing = await _db.select(_db.baseInfoRows).get();
    final key = uniqueSlug(
      label,
      existing.map((r) => r.key).toSet(),
      fallback: 'item-${id.substring(0, 8)}',
    );
    // No fim da lista: um item novo não se mete no meio dos que já existem.
    final ordering = _nextOrdering(existing.map((r) => r.ordering));

    await OutboxHelper.insert(
      db: _db,
      entity: 'base_info',
      rowId: id,
      payload: {
        'id': id,
        'key': key,
        'label': label,
        'value': value,
        'ordering': ordering,
      },
      applyChange: () async {
        await _db.into(_db.baseInfoRows).insert(
              BaseInfoRow(
                id: id,
                key: key,
                label: label,
                value: value,
                ordering: ordering,
                updatedAt: now,
              ),
            );
      },
    );
    return id;
  }

  /// Atualiza um item de "Dados da base".
  ///
  /// [label] null mantém o rótulo: é como o lápis da tela Início chama, que
  /// só troca o valor.
  Future<void> updateBaseInfo({
    required String id,
    required String value,
    String? label,
  }) async {
    await OutboxHelper.update(
      db: _db,
      entity: 'base_info',
      rowId: id,
      payload: {'value': value, 'label': ?label},
      applyChange: () async {
        await (_db.update(_db.baseInfoRows)..where((t) => t.id.equals(id)))
            .write(
          BaseInfoRowsCompanion(
            value: Value(value),
            label: label == null ? const Value.absent() : Value(label),
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
      },
      queryExisting: () => _baseInfoJson(id),
    );
  }

  Future<void> deleteBaseInfo(String id) async {
    await OutboxHelper.delete(
      db: _db,
      entity: 'base_info',
      rowId: id,
      applyChange: () async {
        await (_db.delete(_db.baseInfoRows)..where((t) => t.id.equals(id)))
            .go();
      },
      queryExisting: () => _baseInfoJson(id),
    );
  }

  /// Grava a ordem nova. Só as linhas cuja posição mudou vão para a fila: um
  /// arrasto de uma posição não deve gerar uma escrita por item.
  Future<void> reorderBaseInfo(List<String> orderedIds) async {
    final rows = {
      for (final r in await _db.select(_db.baseInfoRows).get()) r.id: r,
    };
    for (var i = 0; i < orderedIds.length; i++) {
      final row = rows[orderedIds[i]];
      final ordering = i + 1;
      if (row == null || row.ordering == ordering) continue;
      await OutboxHelper.update(
        db: _db,
        entity: 'base_info',
        rowId: row.id,
        payload: {'ordering': ordering},
        applyChange: () async {
          await (_db.update(_db.baseInfoRows)
                ..where((t) => t.id.equals(row.id)))
              .write(
            BaseInfoRowsCompanion(
              ordering: Value(ordering),
              updatedAt: Value(DateTime.now().toUtc()),
            ),
          );
        },
        queryExisting: () async => row.toJson(),
      );
    }
  }

  Future<Map<String, dynamic>?> _baseInfoJson(String id) async {
    final row = await (_db.select(_db.baseInfoRows)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    return row?.toJson();
  }

  // --- Social links ---------------------------------------------------------

  /// Cria uma rede social. Devolve o id.
  ///
  /// [platform] é um dos valores do CHECK de `social_links.platform`
  /// ([socialPlatforms]), e cada um só pode aparecer uma vez (índice único).
  Future<String> createSocialLink({
    required String platform,
    required String url,
    String? label,
    bool isActive = true,
  }) async {
    final id = _uuid.v4();
    final now = DateTime.now().toUtc();
    final existing = await _db.select(_db.socialLinkRows).get();
    final ordering = _nextOrdering(existing.map((r) => r.ordering));

    await OutboxHelper.insert(
      db: _db,
      entity: 'social_links',
      rowId: id,
      payload: {
        'id': id,
        'platform': platform,
        'url': url,
        'label': label,
        'ordering': ordering,
        'is_active': isActive,
      },
      applyChange: () async {
        await _db.into(_db.socialLinkRows).insert(
              SocialLinkRow(
                id: id,
                platform: platform,
                url: url,
                label: label,
                ordering: ordering,
                isActive: isActive,
                updatedAt: now,
              ),
            );
      },
    );
    return id;
  }

  /// Substitui todos os campos editáveis: null em [label] GRAVA null. A tela
  /// abre o formulário preenchido e devolve o estado inteiro.
  Future<void> updateSocialLink({
    required String id,
    required String platform,
    required String url,
    required bool isActive,
    String? label,
  }) async {
    await OutboxHelper.update(
      db: _db,
      entity: 'social_links',
      rowId: id,
      payload: {
        'platform': platform,
        'url': url,
        'label': label,
        'is_active': isActive,
      },
      applyChange: () async {
        // Companion, e não `insertOnConflictUpdate` da linha: com
        // `nullToAbsent` o rótulo apagado continuaria no cache.
        await (_db.update(_db.socialLinkRows)..where((t) => t.id.equals(id)))
            .write(
          SocialLinkRowsCompanion(
            platform: Value(platform),
            url: Value(url),
            label: Value(label),
            isActive: Value(isActive),
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
      },
      queryExisting: () => _socialLinkJson(id),
    );
  }

  Future<void> deleteSocialLink(String id) async {
    await OutboxHelper.delete(
      db: _db,
      entity: 'social_links',
      rowId: id,
      applyChange: () async {
        await (_db.delete(_db.socialLinkRows)..where((t) => t.id.equals(id)))
            .go();
      },
      queryExisting: () => _socialLinkJson(id),
    );
  }

  /// Mesma regra de [reorderBaseInfo]: só vai para a fila o que mudou.
  Future<void> reorderSocialLinks(List<String> orderedIds) async {
    final rows = {
      for (final r in await _db.select(_db.socialLinkRows).get()) r.id: r,
    };
    for (var i = 0; i < orderedIds.length; i++) {
      final row = rows[orderedIds[i]];
      final ordering = i + 1;
      if (row == null || row.ordering == ordering) continue;
      await OutboxHelper.update(
        db: _db,
        entity: 'social_links',
        rowId: row.id,
        payload: {'ordering': ordering},
        applyChange: () async {
          await (_db.update(_db.socialLinkRows)
                ..where((t) => t.id.equals(row.id)))
              .write(
            SocialLinkRowsCompanion(
              ordering: Value(ordering),
              updatedAt: Value(DateTime.now().toUtc()),
            ),
          );
        },
        queryExisting: () async => row.toJson(),
      );
    }
  }

  Future<Map<String, dynamic>?> _socialLinkJson(String id) async {
    final row = await (_db.select(_db.socialLinkRows)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    return row?.toJson();
  }

  static int _nextOrdering(Iterable<int> orderings) =>
      orderings.fold(0, (max, o) => o > max ? o : max) + 1;
}

/// Os valores do CHECK de `social_links.platform`, na ordem em que o seletor
/// os oferece. Um valor fora desta lista é recusado pelo servidor.
const socialPlatforms = [
  'instagram',
  'facebook',
  'youtube',
  'whatsapp',
  'tiktok',
  'x',
  'site',
];
