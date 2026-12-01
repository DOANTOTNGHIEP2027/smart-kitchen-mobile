import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import '../../../utils/l10n_x.dart';
import '../../../utils/text_format.dart';
import '../domain/meal_composition.dart';
import '../domain/meal_plan_slot.dart';
import '../stores/meal_composition_store.dart';
import '../../../utils/unit_label.dart';
import 'editable_dish_card.dart';

class MealCompositionPanel extends StatefulWidget {
  const MealCompositionPanel({
    super.key,
    required this.store,
    required this.slotId,
    required this.hasDishes,
    required this.readOnly,
    this.dishes = const <MealPlanDish>[],
    this.onOpenDish,
    this.onConfirm,
  });
  final MealCompositionStore store;
  final String slotId;
  final bool hasDishes, readOnly;

  /// Món hiện có của bữa (từ `MealPlanStore`) — DTO ghép bữa không có
  /// recipeId nên thẻ món lấy từ đây để bấm vào xem chi tiết.
  final List<MealPlanDish> dishes;

  /// Bấm thẻ món → chi tiết món.
  final void Function(MealPlanDish dish)? onOpenDish;

  /// "Xác nhận chọn món": chốt các món đang chọn (luồng "Hoàn thành thêm
  /// món" của màn sửa bữa). `null` ⇒ không hiện nút.
  final VoidCallback? onConfirm;
  @override
  State<MealCompositionPanel> createState() => _MealCompositionPanelState();
}

class _MealCompositionPanelState extends State<MealCompositionPanel> {
  /// §15.2 — người được áp chế độ ăn khi ghép lại; null = chưa đổi (cả nhà).
  Set<String>? _dietChoice;

  Widget _dietRelaxBox(
    BuildContext context,
    DietRelax relax,
    CompositionContext data,
    bool loading,
  ) {
    final choice = _dietChoice ??= data.diners.map((d) => d.id).toSet();
    return Container(
      key: const ValueKey<String>('compose-diet-relax'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.l10n.mealComposeDietRelax(relax.completeMenus)),
          for (final d in data.diners)
            CheckboxListTile(
              key: ValueKey<String>('compose-diet-${d.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(d.name),
              value: choice.contains(d.id),
              onChanged: loading
                  ? null
                  : (v) => setState(() {
                        if (v ?? false) {
                          choice.add(d.id);
                        } else {
                          choice.remove(d.id);
                        }
                      }),
            ),
          FilledButton(
            key: const ValueKey<String>('compose-diet-regenerate'),
            onPressed: loading
                ? null
                : () => widget.store.regenerateForDiets(
                      widget.slotId,
                      data.diners
                          .map((d) => d.id)
                          .where(choice.contains)
                          .toList(),
                      replaceExisting: widget.hasDishes,
                    ),
            child: Text(context.l10n.mealComposeDietRegenerate),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(() => widget.store.load(widget.slotId));
  }

  Future<void> _generate() async {
    if (widget.hasDishes) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.l10n.mealComposeReplaceTitle),
          content: Text(ctx.l10n.mealComposeReplaceBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.l10n.mealComposeRegenerate),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await widget.store.generate(
      widget.slotId,
      replaceExisting: widget.hasDishes,
    );
  }

  @override
  Widget build(BuildContext context) => Observer(
        builder: (_) {
          final store = widget.store;
          final data = store.contexts[widget.slotId];
          final loading = store.busy[widget.slotId] == true;
          final message = store.messages[widget.slotId];
          final menu = data?.menu;
          final relax = store.dietRelax[widget.slotId];
          final composed = composeInfoByDish(widget.dishes, menu);
          final cards = widget.dishes.where((d) => d.recipe != null).toList();
          final hasSelected =
              cards.any((d) => d.status == DishUiStatus.selected);
          // Kết quả chưa về / bữa đổi / lỗi ⇒ việc đúng là tải lại kết quả
          // của yêu cầu cũ, không phải ghép mới (thay cho nút "Kiểm tra").
          final needsReload = message != null &&
              !const <String>{
                'APPLIED',
                'INCOMPLETE',
                'ERR_MEAL_COMPOSITION_DISABLED',
              }.contains(message);
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.l10n.mealComposeTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(context.l10n.mealComposePeoplePolicy),
                  if (data != null) ...[
                    Text(
                      context.l10n.mealComposePeopleCount(
                        data.diners
                            .where(
                              (d) =>
                                  d.kind == 'MEMBER' ||
                                  store.selected(widget.slotId, d.id),
                            )
                            .length,
                      ),
                    ),
                    ...data.diners.map(
                      (d) => d.kind == 'MEMBER'
                          ? Text(d.name)
                          : CheckboxListTile(
                              title: Text(d.name),
                              value: store.selected(widget.slotId, d.id),
                              onChanged: loading || widget.readOnly
                                  ? null
                                  : (v) => store.toggle(
                                        widget.slotId,
                                        d.id,
                                        v ?? false,
                                      ),
                            ),
                    ),
                  ],
                  if (loading) ...[
                    const LinearProgressIndicator(),
                    Text(context.l10n.mealComposeLoading),
                  ],
                  if (message != null && message != 'APPLIED')
                    Text(switch (message) {
                      'RUNNING' => context.l10n.mealComposeRunning,
                      'APPLIED_SYNC_PENDING' =>
                        context.l10n.mealComposeSyncPending,
                      'INCOMPLETE' => context.l10n.mealComposeIncomplete,
                      'STALE' ||
                      'ERR_MEAL_COMPOSITION_STALE' =>
                        context.l10n.mealComposeStale,
                      'ERR_MEAL_COMPOSITION_DISABLED' =>
                        context.l10n.mealComposeDisabled,
                      _ => context.l10n.mealComposeFailed,
                    }),
                  if (relax != null && data != null && !widget.readOnly)
                    _dietRelaxBox(context, relax, data, loading),
                  // Món của bữa hiện bằng thẻ như màn sửa bữa: bấm vào xem chi
                  // tiết, không xoá ở đây.
                  if (cards.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final dish in cards)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: EditableDishCard(
                          key: ValueKey<String>('compose-dish-${dish.id}'),
                          dish: dish,
                          composed: composed[dish.id],
                          showDelete: false,
                          onDelete: null,
                          onOpen: widget.onOpenDish == null
                              ? null
                              : () => widget.onOpenDish!(dish),
                        ),
                      ),
                  ],
                  if (menu != null) ...[
                    if (menu.totalCalories != null)
                      Text(
                        context.l10n.mealComposeCalories(
                          menu.totalCalories!.round(),
                        ),
                      ),
                    if (menu.warnings.contains('FALLBACK_SINGLE_DISH'))
                      Text(
                        context.l10n.mealComposeFallbackSingleDish,
                        key: const ValueKey<String>('compose-fallback-single'),
                      ),
                    if (menu.warnings.contains('EXTRA_NOT_FOUND'))
                      Text(
                        context.l10n.mealComposeExtraNotFound,
                        key: const ValueKey<String>('compose-extra-not-found'),
                      ),
                    if (menu.warnings.any(isNutritionWarning))
                      Text(
                        context.l10n.mealComposeNutritionWarning,
                        key:
                            const ValueKey<String>('compose-nutrition-warning'),
                      ),
                    if (menu.missing.isNotEmpty)
                      ExpansionTile(
                        key: const ValueKey<String>('compose-missing'),
                        tilePadding: EdgeInsets.zero,
                        title: Text(context.l10n.mealComposeShopping),
                        children: [
                          for (final item in menu.missing)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(capitalizeFirst(item.name)),
                              trailing: Text(
                                '${item.quantity.toStringAsFixed(1)} ${unitLabel(context, item.unit)}',
                              ),
                            ),
                        ],
                      ),
                  ],
                  const SizedBox(height: 8),
                  if (needsReload)
                    FilledButton.icon(
                      key: const ValueKey<String>('compose-reload'),
                      onPressed:
                          loading ? null : () => store.load(widget.slotId),
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(context.l10n.mealComposeRefresh),
                    )
                  else if (!widget.readOnly) ...[
                    if (hasSelected && widget.onConfirm != null) ...[
                      FilledButton.icon(
                        key: const ValueKey<String>('compose-confirm'),
                        onPressed: loading ? null : widget.onConfirm,
                        icon: const Icon(Icons.check_circle_outline_rounded),
                        label: Text(context.l10n.mealComposeConfirm),
                      ),
                      OutlinedButton.icon(
                        onPressed: loading || data == null ? null : _generate,
                        icon: const Icon(Icons.auto_awesome),
                        label: Text(context.l10n.mealComposeRegenerate),
                      ),
                    ] else
                      FilledButton.icon(
                        onPressed: loading || data == null ? null : _generate,
                        icon: const Icon(Icons.auto_awesome),
                        label: Text(
                          widget.hasDishes
                              ? context.l10n.mealComposeRegenerate
                              : context.l10n.mealComposeGenerate,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          );
        },
      );
}

/// Cảnh báo dinh dưỡng/kcal của AI ghép bữa (`NUTRITION_ESTIMATED`,
/// `CALORIE_*`); các mã khác có câu riêng hoặc không hiện.
bool isNutritionWarning(String code) =>
    code == 'NUTRITION_ESTIMATED' || code.startsWith('CALORIE_');
