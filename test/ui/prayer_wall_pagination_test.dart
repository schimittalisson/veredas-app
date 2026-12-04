import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/data/sync/sync_entity.dart';
import 'package:veredas/providers/auth_providers.dart';
import 'package:veredas/providers/infra_providers.dart';
import 'package:veredas/providers/prayer_providers.dart';
import 'package:veredas/ui/screens/prayer/prayer_wall_screen.dart';

import '../helpers/test_helpers.dart';
import '../helpers/widget_test_helpers.dart';

// A tela do mural sobre a paginação real: o rodapé só pede a página
// seguinte quando a rolagem chega perto dele.

const _me = 'u-me';

Map<String, dynamic> _post(int n) {
  final ts = DateTime.utc(2026, 9, 1).add(Duration(minutes: n));
  return {
    'id': 'p$n',
    'author_id': _me,
    'title': 'Pedido $n',
    'body': 'Corpo $n',
    'is_anonymous': false,
    'answered_at': null,
    'answer_note': null,
    'author_name': 'Eu',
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

  setUp(() async {
    db = createTestDatabase();
    for (var n = 1; n <= 45; n++) {
      await syncEntityByName('prayer_feed')!.upsert(db, _post(n));
    }
  });

  Future<void> pumpWall(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    // Largura de 1080 lógicos, como em `prayer_moderation_test.dart`: a fonte
    // de teste desenha cada letra como um quadrado, e a linha de ações do
    // cartão estoura numa tela de celular de verdade (360 pt).
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      buildTestWidgetWithRouter(
        initialLocation: '/oracao',
        db: db,
        additionalOverrides: [
          currentUserIdProvider.overrideWithValue(_me),
          isAdminProvider.overrideWithValue(false),
          // O arrastar para atualizar do mural puxa o controle de sync; ver
          // a mesma lista em `pull_to_refresh_test.dart`.
          remoteSourceProvider.overrideWithValue(FakeRemoteSource()),
          connectivityCheckProvider.overrideWithValue(() async => true),
          connectivityStreamProvider.overrideWith(
            (ref) => Stream.value([ConnectivityResult.wifi]),
          ),
          hasPendingOutboxProvider.overrideWith((ref) => Stream.value(false)),
        ],
        child: const PrayerWallScreen(),
      ),
    );
    await settle(tester);
  }

  int limit(WidgetTester tester) => ProviderScope.containerOf(
        tester.element(find.byType(PrayerWallScreen)),
      ).read(prayerFeedLimitProvider);

  testWidgets('abre com uma página só, sem pedir as seguintes', (tester) async {
    await pumpWall(tester);
    // Mais alguns quadros: um rodapé montado fora de hora pediria uma
    // página por quadro até carregar o mural inteiro.
    for (var i = 0; i < 5; i++) {
      await settle(tester);
    }

    expect(find.text('Pedido 45'), findsOneWidget);
    expect(limit(tester), prayerFeedPageSize);

    await unmount(tester);
  });

  testWidgets('rolar até o fim chega à oração mais antiga', (tester) async {
    await pumpWall(tester);

    await tester.scrollUntilVisible(
      find.text('Pedido 1'),
      600,
      scrollable: find.byType(Scrollable).last,
      maxScrolls: 200,
    );
    await settle(tester);

    expect(find.text('Pedido 1'), findsOneWidget);
    expect(limit(tester), greaterThanOrEqualTo(45));
    // Sem mais nada a carregar, o rodapé com o indicador sai.
    expect(find.byType(CupertinoActivityIndicator), findsNothing);

    await unmount(tester);
  });
}

Future<void> settle(WidgetTester tester) async {
  // Nunca pumpAndSettle: os StreamProviders do drift não assentam.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// Ver a nota em `scale_tab_view_test.dart`.
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 10));
}
