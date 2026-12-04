import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/data/sync/sync_entity.dart';
import 'package:veredas/ui/screens/admin/base_data_screen.dart';
import 'package:veredas/ui/screens/admin/base_info_editor_screen.dart';
import 'package:veredas/ui/screens/admin/social_link_editor_screen.dart';

import '../helpers/test_helpers.dart';
import '../helpers/widget_test_helpers.dart';

// Administração → Dados da base. Até esta tela, o item de menu levava de
// volta à própria Administração, e as redes sociais só mudavam pelo SQL
// Editor.

void main() {
  late AppDatabase db;

  setUp(() {
    db = createTestDatabase();
  });

  Future<void> seedInfo(String id, String label, int ordering) =>
      syncEntityByName('base_info')!.upsert(db, {
        'id': id,
        'key': id,
        'label': label,
        'value': 'valor de $label',
        'ordering': ordering,
        'updated_at': DateTime.utc(2026, 8, 1).toIso8601String(),
      });

  Future<void> seedLink(
    String id,
    String platform, {
    int ordering = 1,
    bool isActive = true,
    String? label,
  }) =>
      syncEntityByName('social_links')!.upsert(db, {
        'id': id,
        'platform': platform,
        'url': 'https://$platform.com/jocumveredas',
        'label': label,
        'ordering': ordering,
        'is_active': isActive,
        'updated_at': DateTime.utc(2026, 8, 1).toIso8601String(),
      });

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

  group('lista', () {
    Future<void> pumpScreen(WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestWidgetWithRouter(
          initialLocation: '/admin/base',
          child: const BaseDataScreen(),
          db: db,
          destinationPath: '/admin/base/rede/editar',
          destination: const SocialLinkEditorScreen(socialLinkId: 's2'),
        ),
      );
      await settle(tester);
    }

    testWidgets('mostra as duas seções, com a rede oculta marcada',
        (tester) async {
      await seedInfo('b1', 'Endereço da base', 1);
      await seedLink('s1', 'instagram');
      await seedLink('s2', 'youtube', ordering: 2, isActive: false);

      await pumpScreen(tester);

      expect(find.text('Endereço da base'), findsOneWidget);
      expect(find.text('Instagram'), findsOneWidget);
      expect(find.text('YouTube'), findsOneWidget);
      // A tela Início esconde a oculta; aqui ela precisa aparecer, senão não
      // há como religá-la.
      expect(find.textContaining('oculta'), findsOneWidget);
      expect(find.text('Adicionar item'), findsOneWidget);
      expect(find.text('Adicionar rede social'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('com as sete redes cadastradas, não oferece adicionar',
        (tester) async {
      const all = [
        'instagram',
        'facebook',
        'youtube',
        'whatsapp',
        'tiktok',
        'x',
        'site',
      ];
      for (var i = 0; i < all.length; i++) {
        await seedLink('s$i', all[i], ordering: i + 1);
      }

      await pumpScreen(tester);

      expect(find.text('Adicionar rede social'), findsNothing);

      await unmount(tester);
    });

    testWidgets('tocar numa rede abre o editor dela, preenchido',
        (tester) async {
      await seedLink('s1', 'instagram');
      await seedLink(
        's2',
        'youtube',
        ordering: 2,
        label: 'Canal da base',
      );

      await pumpScreen(tester);
      await tester.tap(find.text('YouTube'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final editor = find.byType(SocialLinkEditorScreen);
      expect(editor, findsOneWidget);
      expect(
        find.descendant(of: editor, matching: find.text('Canal da base')),
        findsOneWidget,
      );

      await unmount(tester);
    });
  });

  group('editor de rede social', () {
    /// O editor fecha com `context.pop()` ao salvar: precisa de uma página
    /// embaixo para onde voltar.
    Future<void> openEditor(WidgetTester tester, Widget editor) async {
      await tester.pumpWidget(
        buildTestWidgetWithRouter(
          initialLocation: '/admin/base',
          child: Builder(
            builder: (context) => CupertinoPageScaffold(
              child: Center(
                child: CupertinoButton(
                  onPressed: () => context.push('/editor'),
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
          db: db,
          destinationPath: '/editor',
          destination: editor,
        ),
      );
      await settle(tester);
      await tester.tap(find.text('abrir'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // O editor lê o cache no initState; mais um ciclo para o setState.
      await settle(tester);
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.text('Salvar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // O toast de "salvo" some sozinho em 3 s; sem esperar, o timer dele
      // fica pendente no fim do teste.
      await tester.pump(const Duration(seconds: 4));
    }

    testWidgets('na criação, já vem com a primeira rede livre',
        (tester) async {
      await seedLink('s1', 'instagram');

      await openEditor(tester, const SocialLinkEditorScreen());

      // Instagram já existe; o índice único recusaria um segundo.
      expect(find.text('Facebook'), findsOneWidget);

      await tester.enterText(
        find.byType(CupertinoTextField).first,
        'facebook.com/jocumveredas',
      );
      await save(tester);

      final rows = await db.select(db.socialLinkRows).get();
      final created = rows.singleWhere((r) => r.platform == 'facebook');
      // Sem esquema o url_launcher da tela Início não abriria o link.
      expect(created.url, 'https://facebook.com/jocumveredas');
      expect(find.byType(SocialLinkEditorScreen), findsNothing);

      await unmount(tester);
    });

    testWidgets('apagar a descrição e desligar grava null e oculta',
        (tester) async {
      await seedLink('s1', 'instagram', label: 'Instagram da base');

      await openEditor(
        tester,
        const SocialLinkEditorScreen(socialLinkId: 's1'),
      );
      await settle(tester);

      expect(find.text('Instagram da base'), findsOneWidget);
      await tester.enterText(find.text('Instagram da base'), '');
      await tester.tap(find.byType(CupertinoSwitch));
      await save(tester);

      final row = await db.select(db.socialLinkRows).getSingle();
      expect(row.label, isNull);
      expect(row.isActive, isFalse);

      await unmount(tester);
    });
  });

  group('editor de pergunta frequente', () {
    testWidgets('cria o item com título e conteúdo', (tester) async {
      await tester.pumpWidget(
        buildTestWidgetWithRouter(
          initialLocation: '/admin/base',
          child: Builder(
            builder: (context) => CupertinoPageScaffold(
              child: Center(
                child: CupertinoButton(
                  onPressed: () => context.push('/editor'),
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
          db: db,
          destinationPath: '/editor',
          destination: const BaseInfoEditorScreen(),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('abrir'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final fields = find.byType(CupertinoTextField);
      await tester.enterText(fields.at(0), 'Horário de culto');
      await tester.enterText(fields.at(1), 'Quinta, 19h');
      await tester.tap(find.text('Salvar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 4));

      final row = await db.select(db.baseInfoRows).getSingle();
      expect(row.label, 'Horário de culto');
      expect(row.value, 'Quinta, 19h');
      expect(row.key, 'horario-de-culto');
      expect(find.byType(BaseInfoEditorScreen), findsNothing);

      await unmount(tester);
    });
  });

  group('normalizeSocialUrl', () {
    test('põe https quando falta o esquema', () {
      expect(
        normalizeSocialUrl('instagram.com/jocumveredas/'),
        'https://instagram.com/jocumveredas/',
      );
      expect(
        normalizeSocialUrl('  https://wa.me/5547  '),
        'https://wa.me/5547',
      );
    });

    test('recusa o que não abre', () {
      expect(normalizeSocialUrl(''), isNull);
      expect(normalizeSocialUrl('instagram'), isNull);
      expect(normalizeSocialUrl('jocum veredas'), isNull);
      expect(normalizeSocialUrl('ftp://arquivos.org/x'), isNull);
    });
  });
}
