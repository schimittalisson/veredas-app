import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/l10n/app_localizations_pt.dart';
import 'package:veredas/providers/auth_providers.dart';
import 'package:veredas/ui/screens/agenda/event_detail_screen.dart';
import 'package:veredas/ui/screens/agenda/events_tab.dart';

import '../helpers/test_helpers.dart';
import '../helpers/widget_test_helpers.dart';

// Tocar num evento abria o EDITOR para qualquer obreiro: quem não é admin via
// um formulário com Salvar, e a edição voltava no sync sem mensagem. Agora o
// toque abre o detalhe, e editar é só do admin.

void main() {
  late AppDatabase db;

  setUpAll(() => initializeDateFormatting('pt_BR'));

  EventRow makeEvent({
    String id = 'ev-1',
    DateTime? startsAt,
    DateTime? endsAt,
    bool allDay = false,
    String? location,
    String? description,
  }) =>
      EventRow(
        id: id,
        title: 'Culto de quinta',
        description: description,
        startsAt: startsAt ?? DateTime(2026, 12, 10, 19),
        endsAt: endsAt,
        allDay: allDay,
        location: location,
        category: 'Culto',
        updatedAt: DateTime(2026, 9, 1),
      );

  setUp(() async {
    db = createTestDatabase();
    await db.into(db.eventRows).insert(
          makeEvent(
            endsAt: DateTime(2026, 12, 10, 21),
            location: 'Salão principal',
            description: 'Traga sua Bíblia.',
          ),
        );
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    required bool isAdmin,
  }) async {
    await tester.pumpWidget(
      buildTestWidgetWithRouter(
        initialLocation: '/agenda',
        child: child,
        db: db,
        destinationPath: '/evento',
        destination: const EventDetailScreen(eventId: 'ev-1'),
        additionalOverrides: [isAdminProvider.overrideWithValue(isAdmin)],
      ),
    );
    // Nunca pumpAndSettle: os StreamProviders do drift não assentam.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Desmonta ainda dentro do teste — ver a nota em `scale_tab_view_test.dart`.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  }

  group('tela', () {
    testWidgets('o toque no cartão abre o detalhe, não o editor',
        (tester) async {
      final event = (await db.select(db.eventRows).get()).single;
      await pump(
        tester,
        CupertinoPageScaffold(child: EventCard(event: event)),
        isAdmin: false,
      );

      await tester.tap(find.text('Culto de quinta'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(EventDetailScreen), findsOneWidget);
      // O cartão continua montado embaixo da rota empilhada, com o mesmo
      // horário: a busca fica restrita ao detalhe.
      Finder inDetail(String text) => find.descendant(
            of: find.byType(EventDetailScreen),
            matching: find.text(text),
          );
      expect(inDetail('Quinta-feira, 10 de dezembro de 2026'), findsOneWidget);
      expect(inDetail('19:00 – 21:00'), findsOneWidget);
      expect(inDetail('Salão principal'), findsOneWidget);
      expect(inDetail('Abrir no mapa'), findsOneWidget);
      expect(inDetail('Traga sua Bíblia.'), findsOneWidget);
      // Obreiro lê, mas não edita.
      expect(find.text('Editar'), findsNothing);

      await unmount(tester);
    });

    testWidgets('admin vê Editar', (tester) async {
      await pump(
        tester,
        const EventDetailScreen(eventId: 'ev-1'),
        isAdmin: true,
      );

      expect(find.text('Editar'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('evento que sumiu do cache mostra o estado vazio',
        (tester) async {
      await db.delete(db.eventRows).go();
      await pump(
        tester,
        const EventDetailScreen(eventId: 'ev-1'),
        isAdmin: true,
      );

      expect(find.text('Este evento foi removido.'), findsOneWidget);
      expect(find.text('Editar'), findsNothing);

      await unmount(tester);
    });
  });

  group('quando', () {
    final l = AppLocalizationsPt();

    test('um dia, com hora', () {
      final w = eventWhenLines(
        l,
        makeEvent(endsAt: DateTime(2026, 12, 10, 21)),
      );
      expect(w.primary, 'Quinta-feira, 10 de dezembro de 2026');
      expect(w.secondary, '19:00 – 21:00');
    });

    test('um dia, sem hora de fim', () {
      final w = eventWhenLines(l, makeEvent());
      expect(w.secondary, '19:00');
    });

    test('dia inteiro de um dia só', () {
      final w = eventWhenLines(
        l,
        makeEvent(startsAt: DateTime(2026, 12, 10), allDay: true),
      );
      expect(w.primary, 'Quinta-feira, 10 de dezembro de 2026');
      expect(w.secondary, 'Dia inteiro');
    });

    test('dia inteiro de vários dias', () {
      final w = eventWhenLines(
        l,
        makeEvent(
          startsAt: DateTime(2026, 12, 11),
          endsAt: DateTime(2026, 12, 13),
          allDay: true,
        ),
      );
      expect(w.primary, startsWith('Sex'));
      expect(w.primary, contains('11'));
      expect(w.primary, contains('13'));
      expect(w.secondary, 'Dia inteiro');
    });

    test('com hora, atravessando dias', () {
      final w = eventWhenLines(
        l,
        makeEvent(
          startsAt: DateTime(2026, 12, 11, 20),
          endsAt: DateTime(2026, 12, 13, 12),
        ),
      );
      expect(w.primary, endsWith('20:00'));
      expect(w.secondary, startsWith('até '));
      expect(w.secondary, endsWith('12:00'));
    });

    test('fim à meia-noite não vira o dia seguinte', () {
      // Mesma regra do calendário (eventDayRange): 20:00 → 00:00 é um evento
      // de um dia, e não "até sexta".
      final w = eventWhenLines(
        l,
        makeEvent(
          startsAt: DateTime(2026, 12, 10, 20),
          endsAt: DateTime(2026, 12, 11),
        ),
      );
      expect(w.primary, 'Quinta-feira, 10 de dezembro de 2026');
      expect(w.secondary, '20:00 – 00:00');
    });
  });
}
