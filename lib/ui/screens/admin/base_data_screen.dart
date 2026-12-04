import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:veredas/core/theme/app_theme.dart';
import 'package:veredas/core/theme/app_typography.dart';
import 'package:veredas/data/local/app_database.dart';
import 'package:veredas/data/repositories/home_repository.dart';
import 'package:veredas/l10n/app_localizations.dart';
import 'package:veredas/providers/home_providers.dart';
import 'package:veredas/providers/infra_providers.dart';
import 'package:veredas/ui/navigation/app_router.dart';
import 'package:veredas/ui/widgets/app_toast.dart';
import 'package:veredas/ui/widgets/loading_state.dart';
import 'package:veredas/ui/widgets/pull_to_refresh.dart';
import 'package:veredas/ui/widgets/social_platform.dart';

/// Administração → Dados da base: as perguntas frequentes e as redes sociais
/// da tela Início.
///
/// Até aqui o admin só trocava o **valor** de um item já existente, pelo lápis
/// da tela Início; criar, renomear, reordenar ou remover um item, e mexer nas
/// redes sociais, só pelo SQL Editor. O lápis continua lá, para o conserto
/// rápido.
///
/// Lista **todas** as redes, inclusive as ocultas (`is_active = false`), que a
/// tela Início não mostra — é aqui que elas voltam.
class BaseDataScreen extends ConsumerWidget {
  const BaseDataScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final colors = context.colors;
    final info = ref.watch(baseInfoProvider);
    final links = ref.watch(socialLinksProvider);

    final infoRows = info.value;
    final linkRows = links.value;

    return CupertinoPageScaffold(
      backgroundColor: colors.groupedBackground,
      navigationBar: CupertinoNavigationBar(
        middle: Text(l.admin_base_data),
        backgroundColor: colors.elevatedSurface,
      ),
      child: SafeArea(
        bottom: false,
        child: infoRows == null || linkRows == null
            ? const RefreshableBox(child: LoadingState())
            : _Sections(info: infoRows, links: linkRows),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// _Sections
// ---------------------------------------------------------------------------

/// As duas listas arrastáveis, numa rolagem só.
///
/// A ordem fica num estado local pelo mesmo motivo de `escalas_screen.dart`:
/// o arrasto precisa de resposta no mesmo quadro, antes de o stream do drift
/// confirmar a escrita otimista.
class _Sections extends ConsumerStatefulWidget {
  const _Sections({required this.info, required this.links});

  final List<BaseInfoRow> info;
  final List<SocialLinkRow> links;

  @override
  ConsumerState<_Sections> createState() => _SectionsState();
}

class _SectionsState extends ConsumerState<_Sections> {
  late List<BaseInfoRow> _info;
  late List<SocialLinkRow> _links;

  @override
  void initState() {
    super.initState();
    _info = widget.info;
    _links = widget.links;
  }

  @override
  void didUpdateWidget(_Sections oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.info != oldWidget.info) _info = widget.info;
    if (widget.links != oldWidget.links) _links = widget.links;
  }

  static List<T> _move<T>(List<T> list, int from, int to) {
    final out = [...list];
    out.insert(to, out.removeAt(from));
    return out;
  }

  Future<void> _reorderInfo(int from, int to) async {
    final reordered = _move(_info, from, to);
    setState(() => _info = reordered);
    try {
      await ref
          .read(homeRepositoryProvider)
          .reorderBaseInfo([for (final r in reordered) r.id]);
    } catch (_) {
      if (mounted) {
        showAppToast(context, AppLocalizations.of(context).error_generic,
            isError: true);
        setState(() => _info = widget.info);
      }
    }
  }

  Future<void> _reorderLinks(int from, int to) async {
    final reordered = _move(_links, from, to);
    setState(() => _links = reordered);
    try {
      await ref
          .read(homeRepositoryProvider)
          .reorderSocialLinks([for (final r in reordered) r.id]);
    } catch (_) {
      if (mounted) {
        showAppToast(context, AppLocalizations.of(context).error_generic,
            isError: true);
        setState(() => _links = widget.links);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);

    // Cada rede só pode aparecer uma vez (índice único em `platform`): com
    // todas cadastradas, "Adicionar" não teria o que oferecer.
    final used = {for (final link in _links) link.platform};
    final canAddLink = socialPlatforms.any((p) => !used.contains(p));

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        const SyncRefreshControl(),
        _SectionHeader(title: l.admin_base_info_section),
        SliverReorderableList(
          itemCount: _info.length,
          onReorderItem: _reorderInfo,
          itemBuilder: (context, index) {
            final item = _info[index];
            return _Tile(
              key: ValueKey(item.id),
              index: index,
              title: item.label,
              subtitle: item.value,
              onTap: () =>
                  context.push('${Routes.adminBaseInfoEditar}?id=${item.id}'),
            );
          },
        ),
        _AddRow(
          label: l.admin_base_info_add,
          onTap: () => context.push(Routes.adminBaseInfoNovo),
        ),
        _SectionFooter(text: l.admin_base_info_footer),
        _SectionHeader(title: l.admin_social_section),
        SliverReorderableList(
          itemCount: _links.length,
          onReorderItem: _reorderLinks,
          itemBuilder: (context, index) {
            final link = _links[index];
            return _Tile(
              key: ValueKey(link.id),
              index: index,
              icon: socialPlatformIcon(link.platform),
              title: socialPlatformName(l, link.platform),
              subtitle: [
                link.url,
                if (!link.isActive) l.admin_social_hidden,
              ].join(' · '),
              dimmed: !link.isActive,
              onTap: () =>
                  context.push('${Routes.adminRedeEditar}?id=${link.id}'),
            );
          },
        ),
        if (canAddLink)
          _AddRow(
            label: l.admin_social_add,
            onTap: () => context.push(Routes.adminRedeNova),
          ),
        _SectionFooter(text: l.admin_social_footer),
        SliverToBoxAdapter(
          child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 24),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Peças da lista
// ---------------------------------------------------------------------------

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
        child: Text(
          title.toUpperCase(),
          style: AppTypography.footnote.copyWith(color: colors.secondaryLabel),
        ),
      ),
    );
  }
}

class _SectionFooter extends StatelessWidget {
  const _SectionFooter({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        child: Text(
          text,
          style: AppTypography.footnote.copyWith(color: colors.secondaryLabel),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.index,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.icon,
    this.dimmed = false,
    super.key,
  });

  final int index;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final IconData? icon;

  /// Rede oculta fica apagada: existe, mas a tela Início não a mostra.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.separator, width: 0.5)),
      ),
      child: CupertinoListTile(
        backgroundColor: colors.surface,
        leading: icon == null
            ? null
            : Icon(icon, color: dimmed ? colors.tertiaryLabel : colors.tint),
        title: Text(
          title,
          style: AppTypography.body.copyWith(
            color: dimmed ? colors.secondaryLabel : colors.label,
          ),
        ),
        // Uma linha só: o conteúdo de um item pode ser um parágrafo, e a
        // lista é para achar e ordenar, não para ler.
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.footnote.copyWith(color: colors.secondaryLabel),
        ),
        trailing: ReorderableDragStartListener(
          index: index,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Icon(
              CupertinoIcons.line_horizontal_3,
              color: colors.tertiaryLabel,
            ),
          ),
        ),
        onTap: onTap,
      ),
    );
  }
}

class _AddRow extends StatelessWidget {
  const _AddRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SliverToBoxAdapter(
      child: ColoredBox(
        color: colors.surface,
        child: CupertinoListTile(
          backgroundColor: colors.surface,
          leading: Icon(CupertinoIcons.add_circled, color: colors.tint),
          title: Text(
            label,
            style: AppTypography.body.copyWith(color: colors.tint),
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}
