import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:veredas/core/theme/app_theme.dart';
import 'package:veredas/core/theme/app_typography.dart';
import 'package:veredas/l10n/app_localizations.dart';
import 'package:veredas/providers/infra_providers.dart';
import 'package:veredas/ui/widgets/app_toast.dart';
import 'package:veredas/ui/widgets/confirm_dialog.dart';

/// Editor de um item das perguntas frequentes da tela Início — cria ou edita.
///
/// [baseInfoId] null = criação.
///
/// A `key` do item não está no formulário, pelo mesmo motivo do `slug` das
/// escalas: é a identidade do item, derivada do título na criação. Trocar o
/// título é troca de rótulo.
class BaseInfoEditorScreen extends ConsumerStatefulWidget {
  const BaseInfoEditorScreen({super.key, this.baseInfoId});

  final String? baseInfoId;

  @override
  ConsumerState<BaseInfoEditorScreen> createState() =>
      _BaseInfoEditorScreenState();
}

class _BaseInfoEditorScreenState extends ConsumerState<BaseInfoEditorScreen> {
  final _labelController = TextEditingController();
  final _valueController = TextEditingController();

  bool _loaded = false;
  bool _saving = false;

  bool get _isEditing => widget.baseInfoId != null;

  @override
  void initState() {
    super.initState();
    if (_isEditing) _loadExisting();
  }

  @override
  void dispose() {
    _labelController.dispose();
    _valueController.dispose();
    super.dispose();
  }

  Future<void> _loadExisting() async {
    final row = await ref.read(homeDaoProvider).getBaseInfo(widget.baseInfoId!);
    if (row == null || !mounted) return;
    _labelController.text = row.label;
    _valueController.text = row.value;
    setState(() => _loaded = true);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final colors = context.colors;
    final decoration = BoxDecoration(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
    );

    return CupertinoPageScaffold(
      backgroundColor: colors.groupedBackground,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: colors.elevatedSurface,
        middle: Text(_isEditing ? l.action_edit : l.admin_base_info_new),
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
                CupertinoTextFormFieldRow(
                  controller: _labelController,
                  textAlign: TextAlign.end,
                  textCapitalization: TextCapitalization.sentences,
                  prefix: Text(
                    l.admin_base_info_label,
                    style: AppTypography.body.copyWith(color: colors.label),
                  ),
                  style: AppTypography.body.copyWith(color: colors.label),
                ),
              ],
            ),
            // O conteúdo ganha seção própria, sem prefixo: é o campo longo
            // (endereço, horário, um parágrafo de resposta) e precisa da
            // largura inteira.
            CupertinoFormSection.insetGrouped(
              backgroundColor: colors.groupedBackground,
              decoration: decoration,
              header: Text(l.admin_base_info_value.toUpperCase()),
              children: [
                CupertinoTextFormFieldRow(
                  controller: _valueController,
                  minLines: 3,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                  style: AppTypography.body.copyWith(color: colors.label),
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
                      l.admin_base_info_delete,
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

  Future<void> _save() async {
    final l = AppLocalizations.of(context);
    final label = _labelController.text.trim();
    final value = _valueController.text.trim();

    if (label.isEmpty) {
      showAppToast(context, l.admin_base_info_label_required, isError: true);
      return;
    }
    if (value.isEmpty) {
      showAppToast(context, l.admin_base_info_value_required, isError: true);
      return;
    }

    setState(() => _saving = true);
    final repo = ref.read(homeRepositoryProvider);
    try {
      if (_isEditing) {
        await repo.updateBaseInfo(
          id: widget.baseInfoId!,
          label: label,
          value: value,
        );
      } else {
        await repo.createBaseInfo(label: label, value: value);
      }
      if (mounted) {
        showAppToast(context, l.admin_base_info_saved);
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
      title: l.admin_base_info_delete_confirm,
      message: l.admin_base_info_delete_message,
    );
    if (!confirmed || !mounted) return;

    setState(() => _saving = true);
    try {
      await ref.read(homeRepositoryProvider).deleteBaseInfo(widget.baseInfoId!);
      if (mounted) {
        showAppToast(context, l.admin_base_info_deleted);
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
