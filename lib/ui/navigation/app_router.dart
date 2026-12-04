import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:veredas/data/local/tables.dart' show kScheduleBase;
import 'package:veredas/data/models/profile.dart';
import 'package:veredas/data/remote/auth_service.dart';
import 'package:veredas/providers/auth_providers.dart';
import 'package:veredas/ui/screens/account/blocked_users_screen.dart';
import 'package:veredas/ui/screens/admin/admin_screen.dart';
import 'package:veredas/ui/screens/admin/base_data_screen.dart';
import 'package:veredas/ui/screens/admin/base_info_editor_screen.dart';
import 'package:veredas/ui/screens/admin/convites_screen.dart';
import 'package:veredas/ui/screens/admin/denuncias_screen.dart';
import 'package:veredas/ui/screens/admin/lavanderia_screen.dart';
import 'package:veredas/ui/screens/admin/membros_removidos_screen.dart';
import 'package:veredas/ui/screens/admin/membros_screen.dart';
import 'package:veredas/ui/screens/admin/escalas_screen.dart';
import 'package:veredas/ui/screens/admin/responsaveis_screen.dart';
import 'package:veredas/ui/screens/admin/scale_type_editor_screen.dart';
import 'package:veredas/ui/screens/admin/social_link_editor_screen.dart';
import 'package:veredas/ui/screens/agenda/agenda_screen.dart';
import 'package:veredas/ui/screens/agenda/event_detail_screen.dart';
import 'package:veredas/ui/screens/agenda/event_editor_screen.dart';
import 'package:veredas/ui/screens/agenda/weekly_slot_editor_screen.dart';
import 'package:veredas/ui/screens/auth/aguardando_screen.dart';
import 'package:veredas/ui/screens/auth/cadastro_screen.dart';
import 'package:veredas/ui/screens/auth/esqueci_senha_screen.dart';
import 'package:veredas/ui/screens/auth/login_screen.dart';
import 'package:veredas/ui/screens/auth/nova_senha_screen.dart';
import 'package:veredas/ui/screens/auth/splash_screen.dart';
import 'package:veredas/ui/screens/documents/document_editor_screen.dart';
import 'package:veredas/ui/screens/documents/documents_screen.dart';
import 'package:veredas/ui/screens/home/announcement_detail_screen.dart';
import 'package:veredas/ui/screens/home/announcement_editor_screen.dart';
import 'package:veredas/ui/screens/home/home_screen.dart';
import 'package:veredas/ui/screens/prayer/prayer_detail_screen.dart';
import 'package:veredas/ui/screens/prayer/prayer_editor_screen.dart';
import 'package:veredas/ui/screens/prayer/prayer_wall_screen.dart';
import 'package:veredas/ui/screens/scales/scale_assignment_editor_screen.dart';
import 'package:veredas/ui/screens/scales/scales_screen.dart';
import 'package:veredas/ui/widgets/root_scaffold.dart';

/// Rotas do app em constantes, para não espalhar strings literais pelas telas.
class Routes {
  const Routes._();

  static const String splash = '/';
  static const String inicio = '/inicio';
  static const String agenda = '/agenda';
  static const String escalas = '/escalas';
  static const String oracao = '/oracao';
  static const String arquivos = '/arquivos';

  // Rotas de autenticação.
  static const String login = '/login';
  static const String cadastro = '/cadastro';
  static const String esqueciSenha = '/esqueci-senha';
  static const String novaSenha = '/nova-senha';
  static const String aguardando = '/aguardando';

  // Rotas de administração.
  static const String admin = '/admin';
  static const String adminMembros = '/admin/membros';
  static const String adminMembrosRemovidos = '/admin/membros/removidos';
  static const String adminConvites = '/admin/convites';
  static const String adminResponsaveis = '/admin/responsaveis';
  static const String adminEscalas = '/admin/escalas';
  static const String adminEscalaNova = '/admin/escalas/nova';
  static const String adminEscalaEditar = '/admin/escalas/editar';
  static const String adminBase = '/admin/base';
  static const String adminBaseInfoNovo = '/admin/base/info/novo';
  static const String adminBaseInfoEditar = '/admin/base/info/editar';
  static const String adminRedeNova = '/admin/base/rede/nova';
  static const String adminRedeEditar = '/admin/base/rede/editar';
  static const String adminLavanderia = '/admin/lavanderia';
  static const String adminDenuncias = '/admin/denuncias';

  // Conta.
  static const String bloqueados = '/bloqueados';

  // Rotas de editores (acima da NavigationBar, tela inteira).
  static const String avisoNovo = '/aviso/novo';
  static const String avisoEditar = '/aviso/editar';
  static const String avisoDetalhe = '/aviso';
  static const String oracaoNovo = '/oracao/novo';
  static const String oracaoEditar = '/oracao/editar';
  static const String oracaoDetalhe = '/oracao/detalhe';
  static const String eventoDetalhe = '/evento';
  static const String eventoNovo = '/evento/novo';
  static const String eventoEditar = '/evento/editar';
  static const String slotNovo = '/cronograma/novo';
  static const String slotEditar = '/cronograma/editar';
  static const String escalaAtribuicaoNovo = '/escala/atribuicao/novo';
  static const String escalaAtribuicaoEditar = '/escala/atribuicao/editar';
  static const String arquivoNovo = '/arquivo/novo';
  static const String arquivoEditar = '/arquivo/editar';

  /// Rotas onde um usuário sem sessão pode estar. O `redirect` usa esta lista
  /// para não entrar em loop de redirecionamento.
  ///
  /// **A splash não entra aqui.** Ela é o estado "auth carregando", tratado
  /// antes de tudo no `_redirect`. Se estivesse nesta lista, um usuário sem
  /// sessão ficaria preso nela: a regra 1 devolveria null e nada o tiraria de lá.
  static const Set<String> unauthenticated = {
    login,
    cadastro,
    esqueciSenha,
  };

  /// Rotas onde um usuário **não aprovado** pode estar. Sem isto, o redirect
  /// mandaria o usuário para `/aguardando` mesmo quando ele já está lá.
  static const Set<String> unapproved = {
    aguardando,
    login,
    esqueciSenha,
  };
}

/// Chave do navigator raiz.
///
/// Necessária para empilhar rotas *acima* da `NavigationBar` (ex.: o editor de
/// evento, que ocupa a tela inteira). Sem ela, a rota abriria dentro do branch
/// e a barra de tabs continuaria visível.
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// O router é um **provider**, não uma variável global.
///
/// O `redirect` precisa ler o estado de autenticação do Riverpod para decidir
/// entre `/login`, `/aguardando` e `/inicio`.
///
/// **Cuidado ao evoluir isto:** não faça `ref.watch` do estado de auth aqui.
/// Recriar o `GoRouter` a cada mudança de sessão descarta todo o histórico de
/// navegação. O padrão correto é um router estável + `refreshListenable`
/// ligado a um `ValueNotifier` que muda quando o auth muda, com a decisão
/// dentro do `redirect` lendo o container do Riverpod.
final routerProvider = Provider<GoRouter>((ref) {
  // ValueNotifier que muda quando o estado de auth muda. O GoRouter observa
  // isto via refreshListenable e reavalia o redirect.
  final refreshNotifier = _RouterRefreshNotifier();

  // Escuta o authStateProvider e o currentProfileProvider. Quando qualquer
  // um muda, dispara o refreshNotifier — o GoRouter reavalia o redirect.
  ref.listen<AsyncValue<AuthState>>(
    authStateProvider,
    (_,_) => refreshNotifier.refresh(),
    fireImmediately: true,
  );
  ref.listen<AsyncValue<Profile?>>(
    currentProfileProvider,
    (_,_) => refreshNotifier.refresh(),
    fireImmediately: true,
  );
  // O bootstrap do perfil é um portão do redirect (regra 2.a). O
  // `fireImmediately` também é o que o inicializa: sem alguém observando, o
  // FutureProvider só começaria no primeiro `ref.read` dentro do redirect.
  ref.listen<AsyncValue<void>>(
    profileBootstrapProvider,
    (_,_) => refreshNotifier.refresh(),
    fireImmediately: true,
  );
  // O `fireImmediately` aqui não é só para reavaliar o redirect: é o que cria
  // o provider já no start. Se ele só nascesse no primeiro `read` de dentro do
  // redirect, um app aberto **pelo** link de recuperação poderia perder o
  // evento, que chega uma única vez.
  ref.listen<bool>(
    passwordRecoveryProvider,
    (_,_) => refreshNotifier.refresh(),
    fireImmediately: true,
  );

  ref.onDispose(refreshNotifier.dispose);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: Routes.splash,
    refreshListenable: refreshNotifier,
    debugLogDiagnostics: false,
    redirect: (context, state) {
      return _redirect(ref, state.matchedLocation);
    },
    routes: [
      GoRoute(
        path: Routes.splash,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: Routes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: Routes.cadastro,
        builder: (context, state) => const CadastroScreen(),
      ),
      GoRoute(
        path: Routes.esqueciSenha,
        builder: (context, state) => const EsqueciSenhaScreen(),
      ),
      GoRoute(
        path: Routes.novaSenha,
        builder: (context, state) => const NovaSenhaScreen(),
      ),
      GoRoute(
        path: Routes.aguardando,
        builder: (context, state) => const AguardandoScreen(),
      ),
      // Rotas de administração — guard no redirect verifica isAdmin.
      GoRoute(
        path: Routes.admin,
        builder: (context, state) => const AdminScreen(),
      ),
      GoRoute(
        path: Routes.adminLavanderia,
        builder: (context, state) => const LavanderiaScreen(),
      ),
      GoRoute(
        path: Routes.adminDenuncias,
        builder: (context, state) => const DenunciasScreen(),
      ),
      GoRoute(
        path: Routes.bloqueados,
        builder: (context, state) => const BlockedUsersScreen(),
      ),
      GoRoute(
        path: Routes.adminMembros,
        builder: (context, state) => const MembrosScreen(),
      ),
      GoRoute(
        path: Routes.adminMembrosRemovidos,
        builder: (context, state) => const MembrosRemovidosScreen(),
      ),
      GoRoute(
        path: Routes.adminConvites,
        builder: (context, state) => const ConvitesScreen(),
      ),
      GoRoute(
        path: Routes.adminResponsaveis,
        builder: (context, state) => const ResponsaveisScreen(),
      ),
      GoRoute(
        path: Routes.adminEscalas,
        builder: (context, state) => const EscalasScreen(),
      ),
      // Antes da rota de editar não: o go_router casa por caminho exato, e
      // '/admin/escalas/nova' não conflita com '/admin/escalas/editar'.
      GoRoute(
        path: Routes.adminEscalaNova,
        builder: (context, state) => const ScaleTypeEditorScreen(),
      ),
      GoRoute(
        path: Routes.adminEscalaEditar,
        builder: (context, state) => ScaleTypeEditorScreen(
          scaleTypeId: state.uri.queryParameters['id'],
        ),
      ),
      GoRoute(
        path: Routes.adminBase,
        builder: (context, state) => const BaseDataScreen(),
      ),
      GoRoute(
        path: Routes.adminBaseInfoNovo,
        builder: (context, state) => const BaseInfoEditorScreen(),
      ),
      GoRoute(
        path: Routes.adminBaseInfoEditar,
        builder: (context, state) => BaseInfoEditorScreen(
          baseInfoId: state.uri.queryParameters['id'],
        ),
      ),
      GoRoute(
        path: Routes.adminRedeNova,
        builder: (context, state) => const SocialLinkEditorScreen(),
      ),
      GoRoute(
        path: Routes.adminRedeEditar,
        builder: (context, state) => SocialLinkEditorScreen(
          socialLinkId: state.uri.queryParameters['id'],
        ),
      ),
      // Editores — tela inteira, acima da NavigationBar.
      GoRoute(
        path: Routes.avisoNovo,
        builder: (context, state) => const AnnouncementEditorScreen(),
      ),
      GoRoute(
        path: Routes.avisoDetalhe,
        builder: (context, state) => AnnouncementDetailScreen(
          announcementId: state.uri.queryParameters['id'] ?? '',
        ),
      ),
      GoRoute(
        path: Routes.avisoEditar,
        builder: (context, state) => AnnouncementEditorScreen(
          announcementId: state.uri.queryParameters['id'],
        ),
      ),
      GoRoute(
        path: Routes.oracaoNovo,
        builder: (context, state) => const PrayerEditorScreen(),
      ),
      GoRoute(
        path: Routes.oracaoDetalhe,
        builder: (context, state) => PrayerDetailScreen(
          postId: state.uri.queryParameters['id'] ?? '',
        ),
      ),
      GoRoute(
        path: Routes.oracaoEditar,
        builder: (context, state) => PrayerEditorScreen(
          postId: state.uri.queryParameters['id'],
        ),
      ),
      GoRoute(
        path: Routes.eventoDetalhe,
        builder: (context, state) => EventDetailScreen(
          eventId: state.uri.queryParameters['id'] ?? '',
        ),
      ),
      GoRoute(
        path: Routes.eventoNovo,
        builder: (context, state) => const EventEditorScreen(),
      ),
      GoRoute(
        path: Routes.eventoEditar,
        builder: (context, state) => EventEditorScreen(
          eventId: state.uri.queryParameters['id'],
        ),
      ),
      GoRoute(
        path: Routes.slotNovo,
        builder: (context, state) => WeeklySlotEditorScreen(
          schedule:
              state.uri.queryParameters['schedule'] ?? kScheduleBase,
        ),
      ),
      GoRoute(
        path: Routes.slotEditar,
        builder: (context, state) => WeeklySlotEditorScreen(
          slotId: state.uri.queryParameters['id'],
        ),
      ),
      GoRoute(
        path: Routes.escalaAtribuicaoNovo,
        builder: (context, state) => ScaleAssignmentEditorScreen(
          scaleTypeId: state.uri.queryParameters['scaleTypeId']!,
        ),
      ),
      GoRoute(
        path: Routes.escalaAtribuicaoEditar,
        builder: (context, state) => ScaleAssignmentEditorScreen(
          scaleTypeId: state.uri.queryParameters['scaleTypeId']!,
          assignmentId: state.uri.queryParameters['id'],
        ),
      ),
      GoRoute(
        path: Routes.arquivoNovo,
        builder: (context, state) => const DocumentEditorScreen(),
      ),
      GoRoute(
        path: Routes.arquivoEditar,
        builder: (context, state) => DocumentEditorScreen(
          documentId: state.uri.queryParameters['id'],
        ),
      ),
      StatefulShellRoute.indexedStack(
        // indexedStack mantém as 4 tabs vivas simultaneamente. Isso interage
        // com o Riverpod 3: providers fora de tela são pausados, mas as tabs
        // aqui nunca saem da árvore, então seus StreamProviders continuam
        // recebendo eventos do drift.
        builder: (context, state, navigationShell) =>
            RootScaffold(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.inicio,
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.agenda,
                builder: (context, state) => const AgendaScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.escalas,
                builder: (context, state) => const ScalesScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.oracao,
                builder: (context, state) => const PrayerWallScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.arquivos,
                builder: (context, state) => const DocumentsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

/// Lógica de redirecionamento, extraída para poder testar isoladamente.
///
/// Regras (docs/PLANO.md Fase 3):
/// 1. Sem sessão → `/login` (exceto se já em rota de auth).
/// 1.5 Sessão vinda de link de recuperação de senha → `/nova-senha`.
/// 2. Com sessão e `is_approved == false` → `/aguardando` (exceto se já em
///    rota permitida para não aprovado).
/// 3. Com sessão aprovada em rota de auth → `/inicio`.
/// 4. Caso contrário, null (segue o fluxo normal).
///
/// O perfil pode ser null mesmo com sessão (ainda não sincronizado). Nesse
/// caso o destino fica **indefinido**, não "não aprovado": o app espera na
/// splash até o `profileBootstrapProvider` resolver. Se o pull falhar (offline)
/// o perfil continua null e aí sim vale `/aguardando`, que tem o botão
/// "verificar novamente".
String? _redirect(Ref ref, String location) {
  final authAsync = ref.read(authStateProvider);

  // 0. Auth ainda não resolveu: a splash é o "carregando" do app inteiro.
  //    Só ficamos nela enquanto isLoading — sem esta guarda, a splash não
  //    tem saída, porque ela está em `unauthenticated` e a regra 1 devolveria
  //    null para sempre.
  if (authAsync.isLoading) {
    return location == Routes.splash ? null : Routes.splash;
  }

  final isAuthenticated = authAsync.value?.isAuthenticated ?? false;

  // 1. Sem sessão.
  if (!isAuthenticated) {
    if (Routes.unauthenticated.contains(location)) return null;
    return Routes.login;
  }

  // 1.5 Sessão nascida de um link de recuperação de senha.
  //
  //     Vem **antes** da checagem de aprovação de propósito. Quem recupera a
  //     senha pode não estar aprovado, e mandá-lo para /aguardando esconderia
  //     justamente a tela que ele precisa usar.
  //
  //     Este é o desvio que impede o link do e-mail de virar um login sem
  //     senha: sem ele, a sessão criada pelo link caía direto em /inicio, com
  //     a senha antiga ainda válida e nenhum rastro de que alguém entrou.
  if (ref.read(passwordRecoveryProvider)) {
    return location == Routes.novaSenha ? null : Routes.novaSenha;
  }

  // 2. Com sessão — verifica aprovação.
  //
  //    O perfil vem de um StreamProvider sobre o cache. Enquanto ele não
  //    emite, `value` é null. Tratar isso como "não aprovado" mandaria um
  //    usuário aprovado para /aguardando por uma fração de segundo, até o
  //    stream emitir. Então: perfil ainda carregando = fica na splash.
  final profileAsync = ref.read(currentProfileProvider);
  if (profileAsync.isLoading) {
    return location == Routes.splash ? null : Routes.splash;
  }

  // 2.a Cache ainda sem a linha do perfil.
  //
  //     Cobrir só o `isLoading` acima não bastava: o drift responde em
  //     milissegundos e emite `null` (um dado, não "carregando") quando a
  //     instalação é nova, enquanto o perfil só chega do servidor ~2s depois.
  //     Era isso que fazia o /aguardando piscar para um usuário aprovado.
  //     O bootstrap resolve quando o perfil entra no cache ou o pull falha.
  if (profileAsync.value == null &&
      ref.read(profileBootstrapProvider).isLoading) {
    return location == Routes.splash ? null : Routes.splash;
  }

  final profile = profileAsync.value;
  final isApproved = profile?.isApproved ?? false;

  if (!isApproved) {
    if (Routes.unapproved.contains(location)) return null;
    return Routes.aguardando;
  }

  // 3. Aprovado em rota de auth/splash/aguardando → manda para /inicio.
  //
  //    `/nova-senha` entra na lista porque a regra 1.5 já não vale mais quando
  //    se chega aqui: o modo recuperação desliga assim que a senha é trocada, e
  //    sem esta linha o usuário ficaria parado na tela de senha nova, que não
  //    tem botão de voltar.
  if (Routes.unauthenticated.contains(location) ||
      location == Routes.splash ||
      location == Routes.novaSenha ||
      location == Routes.aguardando) {
    return Routes.inicio;
  }

  // 4. Rota de admin sem ser admin → manda para /inicio.
  if (location.startsWith('/admin') && !(profile?.isAdmin ?? false)) {
    return Routes.inicio;
  }

  // 4.5 Aluno da ETED não entra no mural — nem na lista de bloqueados, que
  //     só existe para o mural. A aba já não aparece para ele; isto cobre
  //     deep link e rota empilhada. O servidor também não lhe entrega o mural.
  if ((profile?.isStudent ?? false) &&
      (location == Routes.oracao ||
          location.startsWith('${Routes.oracao}/') ||
          location == Routes.bloqueados)) {
    return Routes.inicio;
  }

  // 4.6 O editor de evento é só do admin. Até existir a tela de detalhe, o
  //     toque no cartão abria o editor para qualquer obreiro, e a edição
  //     saía otimista e voltava no sync, sem mensagem — `events_admin_write`
  //     exige `is_admin()`. Isto cobre deep link e rota empilhada.
  if ((location.startsWith(Routes.eventoNovo) ||
          location.startsWith(Routes.eventoEditar)) &&
      !(profile?.isAdmin ?? false)) {
    return Routes.agenda;
  }

  // 5. Tudo certo.
  return null;
}

/// `ValueNotifier` que o GoRouter observa via `refreshListenable`.
///
/// O `ref.listen` no `routerProvider` chama `refresh()` quando o estado de
/// auth ou o perfil muda. O GoRouter então reavalia o `redirect`.
class _RouterRefreshNotifier extends ChangeNotifier {
  void refresh() => notifyListeners();
}

// ---------------------------------------------------------------------------
// redirectForTest
// ---------------------------------------------------------------------------

/// Acesso ao `_redirect` para os testes.
///
/// O doc do `_redirect` diz que ele foi extraído "para poder testar
/// isoladamente", mas ele é privado — então não havia como. A regra de
/// redirecionamento é a parte do router que mais compensa cobrir: é ela que
/// decide quem entra onde, incluindo o desvio que impede um link de
/// recuperação de senha de virar acesso ao app.
@visibleForTesting
String? redirectForTest(Ref ref, String location) => _redirect(ref, location);
