import 'package:drift/drift.dart';
import 'package:drift/extensions/native.dart';

import 'package:veredas/data/local/app_database.dart';

/// Um comentário com o nome do autor vindo do cache de perfis.
typedef PrayerComment = ({PrayerCommentRow row, String? authorName});

/// DAO do mural de oração: feed (view) e comentários.
class PrayerDao {
  PrayerDao(this.db);

  final AppDatabase db;

  // --- Prayer feed (view agregada) -----------------------------------------

  /// As [limit] orações mais recentes que a pessoa vê, já filtradas.
  ///
  /// O mural cresce sem parar, e a tela pede uma página por vez (ver
  /// `prayerFeedProvider`). Por isso o filtro de bloqueio, de denúncia e de
  /// busca roda aqui, **antes** do `LIMIT`, e não no provider: filtrar depois
  /// de cortar entregaria páginas com menos de [limit] itens, e a busca só
  /// acharia o que já estivesse carregado na tela. Aqui ela percorre o cache
  /// inteiro.
  ///
  /// A busca usa `containsCase`, e não o `contains` do drift: aquele vira
  /// `LIKE`, que no SQLite só ignora maiúsculas nas letras sem acento
  /// ("áfrica" não acharia "África"). O `containsCase` roda o `toLowerCase`
  /// do Dart dentro da consulta — o drift registra a função em todo
  /// `NativeDatabase`.
  ///
  /// Desempate por `id` porque duas orações podem ter o mesmo `createdAt`, e
  /// sem uma ordem total a fronteira entre uma página e a seguinte mudaria a
  /// cada consulta.
  Stream<List<PrayerFeedRow>> watchFeedPage({
    required int limit,
    String query = '',
    Set<String> hiddenAuthorIds = const {},
    Set<String> hiddenPostIds = const {},
  }) {
    final select = db.select(db.prayerFeedRows);
    if (query.isNotEmpty) {
      select.where((t) => t.title.containsCase(query));
    }
    if (hiddenAuthorIds.isNotEmpty) {
      select.where((t) => t.authorId.isNotIn(hiddenAuthorIds));
    }
    if (hiddenPostIds.isNotEmpty) {
      select.where((t) => t.id.isNotIn(hiddenPostIds));
    }
    select
      ..orderBy([
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.desc(t.id),
      ])
      ..limit(limit);
    return select.watch();
  }

  /// Uma oração do cache, para a tela de detalhe — que não pode depender de
  /// a oração estar na página carregada do mural (pode ter vindo de uma
  /// busca, ou de bem lá embaixo).
  Stream<PrayerFeedRow?> watchPost(String id) {
    return (db.select(db.prayerFeedRows)..where((t) => t.id.equals(id)))
        .watchSingleOrNull();
  }

  Future<PrayerFeedRow?> getPost(String id) {
    return (db.select(db.prayerFeedRows)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  /// Atualiza otimistamente os contadores de "estou orando" na linha cacheada.
  ///
  /// O `prayer_interactions` não é cacheado (é DELETE físico). A escrita de
  /// "estou orando" ajusta `prayingCount` e `isPraying` direto nesta linha, e
  /// a entrada na outbox envia o INSERT/DELETE ao servidor. O próximo pull
  /// (fullReplace da view) corrige qualquer divergência.
  Future<void> togglePraying(PrayerFeedRow row, bool isNowPraying) {
    return db.into(db.prayerFeedRows).insertOnConflictUpdate(
          row.copyWith(
            isPraying: isNowPraying,
            prayingCount:
                isNowPraying ? row.prayingCount + 1 : row.prayingCount - 1,
          ),
        );
  }

  Future<void> upsertPost(PrayerFeedRow row) {
    return db.into(db.prayerFeedRows).insertOnConflictUpdate(row);
  }

  Future<void> removePost(String id) {
    return (db.delete(db.prayerFeedRows)..where((t) => t.id.equals(id))).go();
  }

  // --- Prayer comments -----------------------------------------------------

  Stream<List<PrayerCommentRow>> watchComments(String postId) {
    return (db.select(db.prayerCommentRows)
          ..where((t) => t.postId.equals(postId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch();
  }

  /// Comentários de um post com o nome do autor, do mais antigo ao mais
  /// novo — a ordem de uma conversa.
  ///
  /// O servidor não manda o nome com o comentário; ele vem do cache de
  /// perfis. [PrayerComment.authorName] é nulo quando o perfil não está lá
  /// (membro removido, ou perfil ainda não sincronizado).
  Stream<List<PrayerComment>> watchCommentsWithAuthor(String postId) {
    final query = (db.select(db.prayerCommentRows)
          ..where((t) => t.postId.equals(postId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .join([
      leftOuterJoin(
        db.profileRows,
        db.profileRows.id.equalsExp(db.prayerCommentRows.authorId),
      ),
    ]);
    return query.watch().map(
          (rows) => [
            for (final r in rows)
              (
                row: r.readTable(db.prayerCommentRows),
                authorName: r.readTableOrNull(db.profileRows)?.fullName,
              ),
          ],
        );
  }

  /// Quantos comentários cada oração tem, sem os escondidos.
  ///
  /// Contado no SQLite, e não trazendo todos os comentários para o Dart: o
  /// mural pagina para não carregar tudo, e a contagem não pode desfazer
  /// isso lendo o texto de todos os comentários a cada mudança.
  Stream<Map<String, int>> watchCommentCounts({
    Set<String> hiddenAuthorIds = const {},
    Set<String> hiddenCommentIds = const {},
  }) {
    final t = db.prayerCommentRows;
    final count = t.id.count();
    final query = db.selectOnly(t)
      ..addColumns([t.postId, count])
      ..groupBy([t.postId]);
    if (hiddenAuthorIds.isNotEmpty) {
      query.where(t.authorId.isNotIn(hiddenAuthorIds));
    }
    if (hiddenCommentIds.isNotEmpty) {
      query.where(t.id.isNotIn(hiddenCommentIds));
    }
    return query.watch().map(
          (rows) => {
            for (final r in rows) r.read(t.postId)!: r.read(count)!,
          },
        );
  }

  Future<PrayerCommentRow?> getComment(String id) {
    return (db.select(db.prayerCommentRows)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  Future<void> upsertComment(PrayerCommentRow row) {
    return db.into(db.prayerCommentRows).insertOnConflictUpdate(row);
  }

  Future<void> removeComment(String id) {
    return (db.delete(db.prayerCommentRows)..where((t) => t.id.equals(id)))
        .go();
  }
}
