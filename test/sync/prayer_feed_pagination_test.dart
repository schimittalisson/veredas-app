import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/data/models/report_reason.dart';
import 'package:veredas/data/repositories/moderation_repository.dart';
import 'package:veredas/data/sync/sync_entity.dart';
import 'package:veredas/providers/auth_providers.dart';
import 'package:veredas/providers/infra_providers.dart';
import 'package:veredas/providers/prayer_providers.dart';

import '../helpers/test_helpers.dart';

// Paginação do mural no aparelho: o sync continua trazendo o mural inteiro,
// a tela pede ao cache uma página de cada vez, e a busca percorre o cache
// todo — não só o que já foi carregado.

const _me = 'u-me';
const _other = 'u-other';

/// Oração [n]: quanto maior o número, mais recente.
Map<String, dynamic> _post(
  int n, {
  String authorId = _me,
  String? title,
}) {
  final ts = DateTime.utc(2026, 9, 1).add(Duration(minutes: n));
  return {
    'id': 'p$n',
    'author_id': authorId,
    'title': title ?? 'Pedido $n',
    'body': 'Corpo do pedido $n',
    'is_anonymous': false,
    'answered_at': null,
    'answer_note': null,
    'author_name': 'Autor $authorId',
    'author_avatar_url': null,
    'praying_count': 0,
    'comment_count': 0,
    'is_praying': false,
    'created_at': ts.toIso8601String(),
    'updated_at': ts.toIso8601String(),
  };
}

void main() {
  late AppDatabase db;

  setUp(() => db = createTestDatabase());
  tearDown(() => db.close());

  Future<void> seed(Iterable<Map<String, dynamic>> rows) async {
    for (final r in rows) {
      await syncEntityByName('prayer_feed')!.upsert(db, r);
    }
  }

  /// Orações 1..[count], todas da própria pessoa.
  Future<void> seedPosts(int count) =>
      seed([for (var n = 1; n <= count; n++) _post(n)]);

  ProviderContainer container({bool isAdmin = false}) {
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        currentUserIdProvider.overrideWithValue(_me),
        isAdminProvider.overrideWithValue(isAdmin),
      ],
    );
    addTearDown(c.dispose);
    // Mantém o mural assinado: sem ouvinte, o provider é descartado entre
    // uma leitura e outra e volta à primeira página.
    c.listen(prayerFeedProvider, (_, _) {});
    return c;
  }

  /// Espera as streams do drift (mural, bloqueios, denúncias) assentarem.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  PrayerFeedPage page(ProviderContainer c) => c.read(prayerFeedProvider).value!;

  List<String> ids(ProviderContainer c) =>
      page(c).posts.map((p) => p.id).toList();

  group('páginas', () {
    test('a primeira página traz as 20 mais recentes, e avisa que há mais',
        () async {
      await seedPosts(45);
      final c = container();
      await settle();

      expect(ids(c), [for (var n = 45; n > 25; n--) 'p$n']);
      expect(page(c).hasMore, isTrue);
    });

    test('rolar até o fim traz de 20 em 20, até acabar', () async {
      await seedPosts(45);
      final c = container();
      await settle();

      c.read(prayerFeedLimitProvider.notifier).loadMoreAfter(20);
      await settle();
      expect(page(c).posts, hasLength(40));
      expect(page(c).hasMore, isTrue);

      c.read(prayerFeedLimitProvider.notifier).loadMoreAfter(40);
      await settle();
      expect(page(c).posts, hasLength(45));
      expect(page(c).posts.last.id, 'p1');
      expect(page(c).hasMore, isFalse);
    });

    test('com uma página exata, não promete mais', () async {
      await seedPosts(prayerFeedPageSize);
      final c = container();
      await settle();

      expect(page(c).posts, hasLength(prayerFeedPageSize));
      expect(page(c).hasMore, isFalse);
    });

    test('pedir de novo enquanto a página carrega não pula uma página', () {
      final c = container();
      final limit = c.read(prayerFeedLimitProvider.notifier);

      // O rodapé chama isto a cada quadro; enquanto a próxima página não
      // chega, ainda mostra 20.
      limit.loadMoreAfter(20);
      limit.loadMoreAfter(20);
      limit.loadMoreAfter(20);

      expect(c.read(prayerFeedLimitProvider), 40);
    });

    test('oração nova entra no topo sem mudar o tamanho da página', () async {
      await seedPosts(25);
      final c = container();
      await settle();

      await seed([_post(99)]);
      await settle();

      expect(ids(c).first, 'p99');
      expect(page(c).posts, hasLength(20));
    });
  });

  group('busca', () {
    test('acha uma oração que ainda não foi carregada na tela', () async {
      await seedPosts(45);
      // A mais antiga de todas: fica na terceira página.
      await seed([_post(0, title: 'Missão na África')]);
      final c = container();
      await settle();
      expect(ids(c), isNot(contains('p0')));

      c.read(prayerSearchProvider.notifier).update('missão');
      await settle();

      expect(ids(c), ['p0']);
      expect(page(c).hasMore, isFalse);
    });

    test('não diferencia maiúscula de minúscula, inclusive com acento',
        () async {
      await seed([_post(1, title: 'Missão na África')]);
      final c = container();
      await settle();

      // O LIKE do SQLite só dobra a caixa de A–Z: "áfrica" não acharia
      // "África". A busca antiga, em Dart, achava — e a nova também precisa.
      for (final query in ['áfrica', 'ÁFRICA', 'MISSÃO', '  missão  ']) {
        c.read(prayerSearchProvider.notifier).update(query);
        await settle();
        expect(ids(c), ['p1'], reason: query);
      }
    });

    test('busca só no título, como antes', () async {
      await seed([_post(1, title: 'Família')]);
      final c = container();
      await settle();

      // "Corpo do pedido 1" está no corpo, não no título.
      c.read(prayerSearchProvider.notifier).update('corpo');
      await settle();

      expect(ids(c), isEmpty);
    });

    test('a busca também pagina, e trocar a busca volta à primeira página',
        () async {
      await seedPosts(45);
      final c = container();
      await settle();
      c.read(prayerFeedLimitProvider.notifier).loadMoreAfter(20);
      await settle();
      expect(c.read(prayerFeedLimitProvider), 40);

      // Todas as 45 têm "Pedido" no título.
      c.read(prayerSearchProvider.notifier).update('pedido');
      await settle();
      expect(c.read(prayerFeedLimitProvider), prayerFeedPageSize);
      expect(page(c).posts, hasLength(20));
      expect(page(c).hasMore, isTrue);

      c.read(prayerSearchProvider.notifier).clear();
      await settle();
      expect(c.read(prayerFeedLimitProvider), prayerFeedPageSize);
    });
  });

  group('filtros antes do corte', () {
    test('posts de quem foi bloqueado não deixam a página com buraco',
        () async {
      // As 5 mais recentes são de quem vai ser bloqueado. Filtrar depois do
      // LIMIT deixaria a primeira página com 15.
      await seed([
        for (var n = 1; n <= 25; n++) _post(n),
        for (var n = 26; n <= 30; n++) _post(n, authorId: _other),
      ]);
      final c = container();
      await settle();

      await ModerationRepository(db).blockUser(
        blockerId: _me,
        blockedId: _other,
      );
      await settle();

      expect(page(c).posts, hasLength(20));
      expect(ids(c).first, 'p25');
      expect(page(c).posts.every((p) => p.authorId == _me), isTrue);
    });

    test('post denunciado sai da página e dá lugar ao seguinte', () async {
      await seed([
        for (var n = 1; n <= 20; n++) _post(n),
        _post(21, authorId: _other),
      ]);
      final c = container();
      await settle();
      expect(page(c).hasMore, isTrue);

      await ModerationRepository(db).reportPost(
        postId: 'p21',
        reporterId: _me,
        reason: ReportReason.offensive,
      );
      await settle();

      expect(ids(c), isNot(contains('p21')));
      expect(page(c).posts, hasLength(20));
      expect(page(c).hasMore, isFalse);
    });
  });

  group('detalhe', () {
    test('acha a oração mesmo fora da página carregada', () async {
      await seedPosts(45);
      final c = container();
      c.listen(visiblePostProvider('p1'), (_, _) {});
      await settle();

      expect(ids(c), isNot(contains('p1')));
      expect(c.read(visiblePostProvider('p1')).value?.id, 'p1');
    });

    test('some do detalhe quando o autor é bloqueado', () async {
      await seed([_post(1, authorId: _other)]);
      final c = container();
      c.listen(visiblePostProvider('p1'), (_, _) {});
      await settle();
      expect(c.read(visiblePostProvider('p1')).value, isNotNull);

      await ModerationRepository(db).blockUser(
        blockerId: _me,
        blockedId: _other,
      );
      await settle();

      expect(c.read(visiblePostProvider('p1')).value, isNull);
    });
  });
}
