import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:veredas/core/theme/app_theme.dart';
import 'package:veredas/core/theme/app_typography.dart';
import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/l10n/app_localizations.dart';
import 'package:veredas/providers/agenda_providers.dart';
import 'package:veredas/providers/auth_providers.dart';
import 'package:veredas/ui/navigation/app_router.dart';
import 'package:veredas/ui/widgets/app_toast.dart';
import 'package:veredas/ui/widgets/empty_state.dart';

/// Detalhe de um evento da Agenda: para todos, a leitura completa; para o
/// admin, Editar na barra.
///
/// Existe porque o toque no cartão abria o **editor** para qualquer obreiro.
/// Quem não é admin via um formulário com Salvar, a edição aparecia na tela
/// dele e voltava no próximo sync, sem mensagem — `events_admin_write` exige
/// `is_admin()`. O cartão também corta título e local numa linha, e não
/// mostra a descrição nem a capa em tamanho útil.
///
/// Mesmo desenho do detalhe do aviso (`home/announcement_detail_screen.dart`):
/// o evento vem do stream do cache, e Excluir continua no fim do editor, onde
/// já estava.
class EventDetailScreen extends ConsumerWidget {
  const EventDetailScreen({required this.eventId, super.key});

  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final colors = context.colors;
    final event = ref.watch(eventByIdProvider(eventId));
    final loading = ref.watch(allEventsProvider).isLoading;
    final isAdmin = ref.watch(isAdminProvider);

    return CupertinoPageScaffold(
      backgroundColor: colors.groupedBackground,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: colors.elevatedSurface,
        middle: Text(l.agenda_event_detail_title),
        trailing: isAdmin && event != null
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () =>
                    context.push('${Routes.eventoEditar}?id=${event.id}'),
                child: Text(l.agenda_event_edit),
              )
            : null,
      ),
      child: SafeArea(
        child: event == null
            ? (loading
                ? const Center(child: CupertinoActivityIndicator())
                : EmptyState(
                    title: l.agenda_event_not_found,
                    icon: CupertinoIcons.calendar_badge_minus,
                  ))
            : ListView(
                padding: const EdgeInsets.symmetric(vertical: 16),
                children: [_Body(event: event)],
              ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.event});

  final EventRow event;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final palette = colors.resolve(
      colorIndex: event.colorIndex,
      category: event.category,
    );
    final cover = event.coverImageUrl;
    final category = event.category;
    final location = event.location;
    final description = event.description;
    final when = eventWhenLines(AppLocalizations.of(context), event);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A capa em tamanho útil: no cartão da lista ela é uma miniatura de
          // 40 dp, que é onde o comentário do `EventCard` a manda para cá.
          if (cover != null && cover.isNotEmpty)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: CachedNetworkImage(
                imageUrl: cover,
                fit: BoxFit.cover,
                placeholder: (context, url) => ColoredBox(color: colors.fill),
                errorWidget: (context, url, error) => ColoredBox(
                  color: colors.fill,
                  child: Icon(
                    CupertinoIcons.photo,
                    color: colors.tertiaryLabel,
                  ),
                ),
              ),
            )
          else
            // Sem capa, a cor do evento ainda identifica a categoria, como a
            // barra lateral do cartão.
            Container(height: 4, color: palette.accent),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.title,
                  style: AppTypography.title.copyWith(color: colors.label),
                ),
                if (category != null && category.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: palette.container,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      category,
                      style: AppTypography.caption
                          .copyWith(color: palette.onContainer),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                _InfoRow(
                  icon: CupertinoIcons.clock,
                  primary: when.primary,
                  secondary: when.secondary,
                ),
                if (location != null && location.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _LocationRow(location: location),
                ],
                if (description != null && description.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(height: 0.5, color: colors.separator),
                  const SizedBox(height: 16),
                  // Selecionável pelo mesmo motivo do aviso: a descrição
                  // costuma trazer telefone, endereço ou link.
                  SelectableRegion(
                    selectionControls: cupertinoTextSelectionHandleControls,
                    contextMenuBuilder: (context, state) =>
                        CupertinoAdaptiveTextSelectionToolbar.buttonItems(
                      buttonItems: state.contextMenuButtonItems,
                      anchors: state.contextMenuAnchors,
                    ),
                    child: Text(
                      description,
                      style: AppTypography.body.copyWith(color: colors.label),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Quando o evento acontece, em duas linhas: a data por extenso e o horário.
///
/// O cartão da lista abrevia ("12/12 – 14/12"); aqui há espaço, e o dia da
/// semana é o que a pessoa procura ("é na sexta?"). Os dias saem de
/// [eventDayRange], a mesma regra do calendário — inclusive o fim à
/// meia-noite, que num evento com hora não ocupa o dia seguinte.
({String primary, String? secondary}) eventWhenLines(
  AppLocalizations l,
  EventRow event,
) {
  final range = eventDayRange(event);
  final spansDays = range.last.isAfter(range.first);
  final fullDate = DateFormat("EEEE, d 'de' MMMM 'de' y", 'pt_BR');
  final shortDate = DateFormat("EEE, d 'de' MMM", 'pt_BR');
  final time = DateFormat.Hm();
  final end = event.endsAt;

  if (!spansDays) {
    final day = _capitalize(fullDate.format(event.startsAt));
    if (event.allDay) return (primary: day, secondary: l.agenda_all_day);
    final hours = end != null
        ? l.agenda_event_date_range(time.format(event.startsAt), time.format(end))
        : time.format(event.startsAt);
    return (primary: day, secondary: hours);
  }

  if (event.allDay) {
    return (
      primary: _capitalize(
        l.agenda_event_date_range(
          shortDate.format(range.first),
          shortDate.format(range.last),
        ),
      ),
      secondary: l.agenda_all_day,
    );
  }

  // Com hora e atravessando dias, `spansDays` garante o fim preenchido.
  return (
    primary: _capitalize(
      '${shortDate.format(event.startsAt)}, ${time.format(event.startsAt)}',
    ),
    secondary: l.agenda_event_until(
      '${shortDate.format(end!)}, ${time.format(end)}',
    ),
  );
}

/// O `intl` escreve o dia da semana em minúscula ("sexta-feira"); no começo
/// de uma linha fica estranho.
String _capitalize(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.primary,
    this.secondary,
    this.primaryColor,
  });

  final IconData icon;
  final String primary;
  final String? secondary;
  final Color? primaryColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 18, color: colors.secondaryLabel),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                primary,
                style: AppTypography.body
                    .copyWith(color: primaryColor ?? colors.label),
              ),
              if (secondary != null)
                Text(
                  secondary!,
                  style: AppTypography.subheadline
                      .copyWith(color: colors.secondaryLabel),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// O local abre no mapa: é o "mapa" que o TODO original pedia, sem embarcar
/// um SDK de mapas no app. A busca do Google Maps por texto funciona no
/// Android e no iOS (abre o app, se instalado, ou o navegador) e aceita o que
/// o admin digitou, seja endereço ou "Igreja Central".
class _LocationRow extends StatelessWidget {
  const _LocationRow({required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final colors = context.colors;

    return Semantics(
      button: true,
      hint: l.agenda_event_open_map,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openMap(context),
        child: _InfoRow(
          icon: CupertinoIcons.location,
          primary: location,
          primaryColor: colors.tint,
          secondary: l.agenda_event_open_map,
        ),
      ),
    );
  }

  Future<void> _openMap(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final uri = Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': location,
    });
    bool ok;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Sem navegador nem app de mapas, o plugin lança em vez de devolver
      // false; para quem tocou, é o mesmo "não abriu".
      ok = false;
    }
    if (!ok && context.mounted) {
      showAppToast(context, l.agenda_event_map_error, isError: true);
    }
  }
}
