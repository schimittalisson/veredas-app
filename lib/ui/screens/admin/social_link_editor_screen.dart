import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:veredas/core/theme/app_theme.dart';
import 'package:veredas/core/theme/app_typography.dart';
import 'package:veredas/data/repositories/home_repository.dart';
import 'package:veredas/l10n/app_localizations.dart';
import 'package:veredas/providers/infra_providers.dart';
import 'package:veredas/ui/widgets/app_toast.dart';
import 'package:veredas/ui/widgets/confirm_dialog.dart';
import 'package:veredas/ui/widgets/social_platform.dart';

/// Editor de uma rede social da tela Início — cria ou edita.
///
/// [socialLinkId] null = criação.
class SocialLinkEditorScreen extends ConsumerStatefulWidget {
  const SocialLinkEditorScreen({super.key, this.socialLinkId});

  final String? socialLinkId;

  @override
  ConsumerState<SocialLinkEditorScreen> createState() =>
      _SocialLinkEditorScreenState();
}

class _SocialLinkEditorScreenState
    extends ConsumerState<SocialLinkEditorScreen> {
  final _urlController = TextEditingController();
  final _labelController = TextEditingController();

  String? _platform;
  bool _isActive = true;
  bool _loaded = false;
  bool _saving = false;

  bool get _isEditing => widget.socialLinkId != null;

  @override
  void initState() {
    super.initState();
    if (_isEditing) {
      _loadExisting();
    } else {
      _preselectPlatform();
    }
  }

  /// Na criação, a primeira rede ainda livre já vem escolhida: o formulário
  /// nunca fica com o campo obrigatório em branco.
  Future<void> _preselectPlatform() async {
    final options = await _availablePlatforms();
    if (!mounted || _platform != null || options.isEmpty) return;
    setState(() => _platform = options.first);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  Future<void> _loadExisting() async {
    final row =
        await ref.read(homeDaoProvider).getSocialLink(widget.socialLinkId!);
    if (row == null || !mounted) return;
    _urlController.text = row.url;
    _labelController.text = row.label ?? '';
    setState(() {
      _platform = row.platform;
      _isActive = row.isActive;
      _loaded = true;
    });
  }

  /// As redes que este formulário pode escolher: as que ainda não estão
  /// cadastradas, mais a dele. O índice único em `social_links.platform`
  /// recusaria a segunda — e a recusa só viria depois da viagem ao servidor,
  /// com a linha já na tela e revertendo.
  Future<List<String>> _availablePlatforms() async {
    final links = await ref.read(homeDaoProvider).getSocialLinks();
    final taken = {
      for (final link in links)
        if (link.id != widget.socialLinkId) link.platform,
    };
    return [
      for (final p in socialPlatforms)
        if (!taken.contains(p)) p,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final colors = context.colors;
    final decoration = BoxDecoration(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
    );
    final platform = _platform;

    return CupertinoPageScaffold(
      backgroundColor: colors.groupedBackground,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: colors.elevatedSurface,
        middle: Text(_isEditing ? l.action_edit : l.admin_social_new),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          // Antes de carregar, salvar gravaria o formulário vazio por cima.
          onPressed: _saving || (_isEditing && !_loaded) ? null : _save,
          child: _saving
              ? const CupertinoActivityIndicator()
              : Text(l.action_save),
        ),
      ),
      child: SafeArea(
        child: ListView(
          children: [
            CupertinoFormSection.insetGrouped(
              backgroundColor: colors.groupedBackground,
              decoration: decoration,
              children: [
                CupertinoFormRow(
                  prefix: Text(
                    l.admin_social_platform,
                    style: AppTypography.body.copyWith(color: colors.label),
                  ),
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: _saving ? null : _pickPlatform,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (platform != null) ...[
                          Icon(
                            socialPlatformIcon(platform),
                            size: 18,
                            color: colors.secondaryLabel,
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (platform != null)
                          Text(
                            socialPlatformName(l, platform),
                            style: AppTypography.body
                                .copyWith(color: colors.secondaryLabel),
                          ),
                        const SizedBox(width: 4),
                        Icon(
                          CupertinoIcons.chevron_right,
                          size: 16,
                          color: colors.tertiaryLabel,
                        ),
                      ],
                    ),
                  ),
                ),
                CupertinoTextFormFieldRow(
                  controller: _urlController,
                  textAlign: TextAlign.end,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  placeholder: 'https://',
                  prefix: Text(
                    l.admin_social_url,
                    style: AppTypography.body.copyWith(color: colors.label),
                  ),
                  style: AppTypography.body.copyWith(color: colors.label),
                ),
              ],
            ),
            CupertinoFormSection.insetGrouped(
              backgroundColor: colors.groupedBackground,
              decoration: decoration,
              footer: _Footer(text: l.admin_social_label_helper),
              children: [
                CupertinoTextFormFieldRow(
                  controller: _labelController,
                  textAlign: TextAlign.end,
                  placeholder: l.admin_social_label_placeholder,
                  prefix: Text(
                    l.admin_social_label,
                    style: AppTypography.body.copyWith(color: colors.label),
                  ),
                  style: AppTypography.body.copyWith(color: colors.label),
                ),
              ],
            ),
            CupertinoFormSection.insetGrouped(
              backgroundColor: colors.groupedBackground,
              decoration: decoration,
              footer: _Footer(text: l.admin_social_active_helper),
              children: [
                CupertinoFormRow(
                  prefix: Text(
                    l.admin_social_active,
                    style: AppTypography.body.copyWith(color: colors.label),
                  ),
                  child: CupertinoSwitch(
                    value: _isActive,
                    onChanged: (v) => setState(() => _isActive = v),
                  ),
                ),
              ],
            ),
            if (_isEditing)
              CupertinoListSection.insetGrouped(
                backgroundColor: colors.groupedBackground,
                separatorColor: colors.separator,
                decoration: decoration,
                children: [
                  CupertinoListTile(
                    title: Text(
                      l.admin_social_delete,
                      style: AppTypography.body
                          .copyWith(color: colors.destructive),
                    ),
                    onTap: _saving ? null : _delete,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  /// Folha de ações, como a cadência no editor de escala: são poucas opções,
  /// e um toque decide sem precisar de "Pronto".
  Future<void> _pickPlatform() async {
    final l = AppLocalizations.of(context);
    final options = await _availablePlatforms();
    if (!mounted) return;

    final picked = await showCupertinoModalPopup<String>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(l.admin_social_platform),
        actions: [
          for (final p in options)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.of(sheetContext).pop(p),
              child: Text(socialPlatformName(l, p)),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(sheetContext).pop(),
          isDefaultAction: true,
          child: Text(l.action_cancel),
        ),
      ),
    );

    if (picked == null || !mounted) return;
    setState(() => _platform = picked);
  }

  Future<void> _save() async {
    final l = AppLocalizations.of(context);
    final platform = _platform;
    final rawUrl = _urlController.text.trim();
    final label = _labelController.text.trim();

    if (platform == null) {
      await _pickPlatform();
      return;
    }
    if (rawUrl.isEmpty) {
      showAppToast(context, l.admin_social_url_required, isError: true);
      return;
    }
    final url = normalizeSocialUrl(rawUrl);
    if (url == null) {
      showAppToast(context, l.admin_social_url_invalid, isError: true);
      return;
    }

    setState(() => _saving = true);
    final repo = ref.read(homeRepositoryProvider);
    try {
      if (_isEditing) {
        await repo.updateSocialLink(
          id: widget.socialLinkId!,
          platform: platform,
          url: url,
          // Campo apagado grava null: a descrição sai, e o leitor de tela
          // volta a dizer o nome da rede.
          label: label.isEmpty ? null : label,
          isActive: _isActive,
        );
      } else {
        await repo.createSocialLink(
          platform: platform,
          url: url,
          label: label.isEmpty ? null : label,
          isActive: _isActive,
        );
      }
      if (mounted) {
        showAppToast(context, l.admin_social_saved);
        context.pop();
      }
    } catch (_) {
      if (mounted) {
        showAppToast(context, l.error_generic, isError: true);
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _delete() async {
    final l = AppLocalizations.of(context);
    final confirmed = await ConfirmDialog.show(
      context,
      title: l.admin_social_delete_confirm,
      message: l.admin_social_delete_message,
    );
    if (!confirmed || !mounted) return;

    setState(() => _saving = true);
    try {
      await ref
          .read(homeRepositoryProvider)
          .deleteSocialLink(widget.socialLinkId!);
      if (mounted) {
        showAppToast(context, l.admin_social_deleted);
        context.pop();
      }
    } catch (_) {
      if (mounted) {
        showAppToast(context, l.error_generic, isError: true);
        setState(() => _saving = false);
      }
    }
  }
}

/// Completa o link digitado e diz se ele serve. Devolve null se não serve.
///
/// O `url_launcher` da tela Início só abre o que tem esquema: um
/// "instagram.com/jocumveredas" sem `https://` vira um ícone que não faz
/// nada ao toque. O admin costuma colar o endereço do jeito que o navegador
/// mostra, então o esquema é posto aqui, e não cobrado.
String? normalizeSocialUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.contains(' ')) return null;
  final withScheme =
      trimmed.contains('://') ? trimmed : 'https://$trimmed';
  final uri = Uri.tryParse(withScheme);
  if (uri == null || !uri.hasScheme) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  // "https://instagram" não é endereço: sem ponto no host, o link não abre.
  if (!uri.host.contains('.')) return null;
  return withScheme;
}

class _Footer extends StatelessWidget {
  const _Footer({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Text(
        text,
        style: AppTypography.footnote
            .copyWith(color: context.colors.secondaryLabel),
      ),
    );
  }
}
