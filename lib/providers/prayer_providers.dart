import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:veredas/data/daos/prayer_dao.dart';
import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/providers/infra_providers.dart';
import 'package:veredas/providers/moderation_providers.dart';

/// Providers do Mural de Oração — streams do drift sobre o cache local.

/// Tamanho da página do mural: quantas orações entram a cada rolagem.
const prayerFeedPageSize = 20;

/// Texto da busca do mural (no título).
///
/// Mudar a busca volta o mural à primeira página (ver
/// [PrayerFeedLimitNotifier]).
final prayerSearchProvider =
    NotifierProvider<PrayerSearchNotifier, String>(PrayerSearchNotifier.new);

class PrayerSearchNotifier extends Notifier<String> {
  @override
  String build() => '';

  void update(String query) => state = query;

  void clear() => state = '';
}

/// Quantas orações o mural pede ao cache agora: uma página a mais a cada vez
/// que a pessoa chega ao fim da lista.
///
/// Observa a busca para voltar a [prayerFeedPageSize] quando ela muda: uma
/// busca nova começa do topo, e manter as 200 da rolagem anterior faria a
/// consulta trazer de uma vez o que a paginação existe para evitar.
final prayerFeedLimitProvider =
    NotifierProvider<PrayerFeedLimitNotifier, int>(PrayerFeedLimitNotifier.new);

class PrayerFeedLimitNotifier extends Notifier<int> {
  @override
  int build() {
    ref.watch(prayerSearchProvider);
    return prayerFeedPageSize;
  }

  /// Pede a próxima página, se [shown] orações já preenchem a atual.
  ///
  /// O rodapé da lista chama isto a cada vez que é desenhado, inclusive
  /// enquanto a página seguinte ainda está sendo lida — e nessa hora ainda
  /// mostra as [shown] antigas. A comparação torna a chamada repetida
  /// inofensiva: só avança quem já viu a página inteira.
  void loadMoreAfter(int shown) {
    if (shown >= state) state = state + prayerFeedPageSize;
  }
}

/// Uma página do mural, e se há mais depois dela.
typedef PrayerFeedPage = ({List<PrayerFeedRow> posts, bool hasMore});

/// O mural que a pessoa vê: as orações mais recentes, até o limite atual,
/// sem o que ela bloqueou ou denunciou e filtradas pela busca.
///
/// **Paginado no aparelho, não no servidor** (decisão do solicitante). O sync
/// continua trazendo o mural inteiro para o cache, e é isso que mantém o app
/// funcionando sem sinal e a busca alcançando todas as orações, não só as
/// carregadas: a busca é uma consulta sobre o cache inteiro, e o `LIMIT` vem
/// depois dela (ver `PrayerDao.watchFeedPage`).
///
/// Pede uma oração a mais que o limite para saber se há outra página sem
/// precisar de uma contagem à parte.
///
/// O servidor já tira os posts de quem foi bloqueado (a view `prayer_feed`
/// filtra por `user_blocks`), mas isso só chega no próximo pull. O filtro aqui
/// é o que faz o post sumir no toque, inclusive offline — é o que a pessoa
/// espera de "bloquear" e "denunciar". Para o admin, a denúncia não esconde
/// nada (ver `reportedPostIdsProvider`); o bloqueio, que é escolha pessoal,
/// continua valendo.
///
/// O próprio post nunca é filtrado: o app não oferece bloquear nem denunciar
/// a si mesmo, e o RLS recusaria.
final prayerFeedProvider = StreamProvider<PrayerFeedPage>((ref) {
  final limit = ref.watch(prayerFeedLimitProvider);
  final query = ref.watch(prayerSearchProvider).trim();
  final blocked = ref.watch(blockedUserIdsProvider).value ?? const {};
  final reported = ref.watch(reportedPostIdsProvider).value ?? const {};
  return ref
      .watch(prayerDaoProvider)
      .watchFeedPage(
        limit: limit + 1,
        query: query,
        hiddenAuthorIds: blocked,
        hiddenPostIds: reported,
      )
      .map(
        (rows) => (
          posts: rows.length > limit ? rows.sublist(0, limit) : rows,
          hasMore: rows.length > limit,
        ),
      );
});

/// As orações da página atual do mural.
///
/// Enquanto a página seguinte é lida, continua com as anteriores (o
/// `AsyncValue` do Riverpod guarda o valor de antes ao recarregar): a lista
/// não pisca ao rolar.
final visibleFeedProvider = Provider<List<PrayerFeedRow>>((ref) {
  return ref.watch(prayerFeedProvider).value?.posts ?? const [];
});

/// Uma oração, se a pessoa pode vê-la — para a tela de detalhe.
///
/// Lê do cache pelo id, e não da página do mural: a oração aberta pode ter
/// vindo de uma busca ou de bem abaixo da página atual. Os mesmos filtros de
/// bloqueio e denúncia do mural valem aqui, para que denunciar dentro do
/// detalhe esvazie a tela como antes.
final visiblePostProvider =
    Provider.family<AsyncValue<PrayerFeedRow?>, String>((ref, id) {
  final blocked = ref.watch(blockedUserIdsProvider).value ?? const {};
  final reported = ref.watch(reportedPostIdsProvider).value ?? const {};
  return ref.watch(_postProvider(id)).whenData(
        (post) => post == null ||
                blocked.contains(post.authorId) ||
                reported.contains(post.id)
            ? null
            : post,
      );
});

final _postProvider =
    StreamProvider.family<PrayerFeedRow?, String>((ref, id) {
  return ref.watch(prayerDaoProvider).watchPost(id);
});

/// Comentários de um post, com o nome do autor.
final commentsProvider =
    StreamProvider.family<List<PrayerComment>, String>((ref, postId) {
  return ref.watch(prayerDaoProvider).watchCommentsWithAuthor(postId);
});

/// Comentários de um post sem os de quem a pessoa bloqueou ou denunciou.
///
/// Só no cliente, e de propósito: `user_blocks` é sincronizado, então o
/// filtro já acompanha a pessoa em outro aparelho, que é o que justificou o
/// filtro duplo no feed. Pôr o bloqueio na policy de `prayer_comments` faria o
/// admin que bloqueou alguém deixar de conseguir apagar um comentário dele
/// (o RETURNING do outbox reprovaria).
final visibleCommentsProvider =
    Provider.family<List<PrayerComment>, String>((ref, postId) {
  final comments = ref.watch(commentsProvider(postId)).value ?? const [];
  final blocked = ref.watch(blockedUserIdsProvider).value ?? const {};
  final reported = ref.watch(reportedCommentIdsProvider).value ?? const {};
  if (blocked.isEmpty && reported.isEmpty) return comments;
  return comments
      .where(
        (c) =>
            !blocked.contains(c.row.authorId) && !reported.contains(c.row.id),
      )
      .toList();
});

/// Quantos comentários **visíveis** cada post tem.
///
/// Contado no cache em vez de usar o `comment_count` da view: o contador da
/// view só muda no próximo pull (um comentário feito sem sinal não apareceria
/// na conta) e inclui os comentários de quem a pessoa bloqueou, que ela não vê.
final commentCountsProvider = Provider<Map<String, int>>((ref) {
  return ref.watch(_commentCountsProvider).value ?? const {};
});

final _commentCountsProvider = StreamProvider<Map<String, int>>((ref) {
  final blocked = ref.watch(blockedUserIdsProvider).value ?? const {};
  final reported = ref.watch(reportedCommentIdsProvider).value ?? const {};
  return ref.watch(prayerDaoProvider).watchCommentCounts(
        hiddenAuthorIds: blocked,
        hiddenCommentIds: reported,
      );
});

/// Estado de "estou orando" em processo (para desabilitar o botão durante
/// o toggle otimista e evitar duplo toque).
///
/// Set de IDs de posts que estão sendo toggled.
final prayingToggleInProgressProvider = NotifierProvider<
    PrayingToggleInProgressNotifier, Set<String>>(
  PrayingToggleInProgressNotifier.new,
);

class PrayingToggleInProgressNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void add(String postId) => state = {...state, postId};
  void remove(String postId) => state = state.where((id) => id != postId).toSet();
}
