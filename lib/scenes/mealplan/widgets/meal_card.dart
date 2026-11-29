import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/app_dimens.dart';
import '../../../utils/l10n_x.dart';
import '../../cooking/widgets/dish_cooked_dialog.dart';
import '../../cooking/widgets/start_cooking_guard.dart';
import '../domain/meal_plan_slot.dart';
import '../stores/meal_plan_store.dart';
import '../scenes/meal_plan_routes.dart';
import 'dish_cooked_badge.dart';

/// 1 ô lưới meal plan (FE-7 §12, Observer riêng — granular reactivity).
///
/// Hiển thị danh sách `MealPlanDish` của slot + nút "+ Thêm món". Tap `DishChip`
/// theo `dish.status`:
/// - `EMPTY`/`SUGGESTED` → mở `MealPlanRoutes.voteOf(slotId, dishId)`
/// - `VOTING` → mở `MealPlanRoutes.detailOf(slotId, dishId)`
/// - `CONFIRMED` → `Get.bottomSheet(ConfirmedDishSheet)` (Guard §15.13).
class MealCard extends StatefulWidget {
  const MealCard({
    super.key,
    required this.slot,
    required this.slotKey,
    required this.store,
    this.onTapEmptySlot,
  });

  final MealPlanSlot slot;
  final String slotKey;
  final MealPlanStore store;
  final void Function(String slotId)? onTapEmptySlot;

  @override
  State<MealCard> createState() => _MealCardState();
}

class _MealCardState extends State<MealCard> {
  MealPlanSlot get slot => widget.slot;
  String get slotKey => widget.slotKey;
  MealPlanStore get store => widget.store;
  void Function(String slotId)? get onTapEmptySlot => widget.onTapEmptySlot;

  /// Đang gọi "+ Thêm món" — tắt nút, bỏ qua bấm lặp (tạo 2 món rỗng).
  bool _adding = false;

  @override
  Widget build(BuildContext context) {
    return Observer(
      // Rebuild CHỈ ô này khi slot đó đổi (Guard §15.1).
      builder: (_) {
        // Đọc lại slot mới nhất từ store — key mang store.slots[key].
        final currentSlot = store.slots[slotKey] ?? slot;
        final uiStatus = store.uiStatusOf(slotKey);
        return Card(
          margin: const EdgeInsets.all(2),
          elevation: 0,
          color: _bgColor(uiStatus),
          shape: RoundedRectangleBorder(
            side: BorderSide(color: _borderColor(uiStatus)),
            borderRadius: BorderRadius.circular(AppDimens.radiusSm),
          ),
          child: InkWell(
            onTap: currentSlot.dishes.isEmpty && currentSlot.id.isNotEmpty
                ? () {
                    onTapEmptySlot?.call(currentSlot.id);
                  }
                : null,
            child: Padding(
              padding: const EdgeInsets.all(AppDimens.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  ...currentSlot.dishes.map(
                    (MealPlanDish dish) => _DishChip(
                      dish: dish,
                      voteTallyCount: null,
                      onTap: () => _handleDishTap(dish),
                    ),
                  ),
                  if (currentSlot.id.isNotEmpty)
                    TextButton.icon(
                      onPressed: _adding ||
                              store.isConfirmed ||
                              MealPlanStore.slotIsLocked(currentSlot)
                          ? null
                          : () => _confirmAddDish(currentSlot.id),
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(context.l10n.mealPlanAddDish,
                          style: const TextStyle(fontSize: 11)),
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.primary,
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppDimens.sm),
                        minimumSize: const Size(0, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _handleDishTap(MealPlanDish dish) {
    // Món đã nấu xong: chỉ báo, không mở lại luồng nấu/gợi ý.
    if (dish.isCooked) {
      showDishCookedDialog(cookedAt: dish.cookedAt);
      return;
    }
    switch (dish.status) {
      case DishUiStatus.empty:
      case DishUiStatus.suggested:
        Get.toNamed<void>(
          MealPlanRoutes.detailOf(dish.slotId, dish.id),
        );
      // Món đang chọn cũng đã có công thức: mở cùng sheet (nấu được).
      case DishUiStatus.selected:
      case DishUiStatus.confirmed:
        Get.bottomSheet<void>(
          ConfirmedDishSheet(
            dish: dish,
            onRemove: () async {
              await store.removeDish(dish.slotId, dish.id);
            },
          ),
          backgroundColor: Theme.of(Get.context!).colorScheme.surface,
          shape: const RoundedRectangleBorder(
            borderRadius:
                BorderRadius.vertical(top: Radius.circular(AppDimens.radiusLg)),
          ),
        );
    }
  }

  Future<void> _confirmAddDish(String slotId) async {
    if (_adding) return;
    setState(() => _adding = true);
    try {
      await store.addDish(slotId);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Color _bgColor(SlotUiStatus status) {
    switch (status) {
      case SlotUiStatus.empty:
        return Colors.transparent;
      case SlotUiStatus.inProgress:
        return AppColors.warning.withValues(alpha: 0.05);
      case SlotUiStatus.confirmed:
        return AppColors.success.withValues(alpha: 0.05);
    }
  }

  Color _borderColor(SlotUiStatus status) {
    switch (status) {
      case SlotUiStatus.empty:
        return AppColors.border;
      case SlotUiStatus.inProgress:
        return AppColors.warning.withValues(alpha: 0.4);
      case SlotUiStatus.confirmed:
        return AppColors.success.withValues(alpha: 0.4);
    }
  }
}

class _DishChip extends StatelessWidget {
  const _DishChip({
    required this.dish,
    required this.voteTallyCount,
    required this.onTap,
  });

  final MealPlanDish dish;
  final int? voteTallyCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = _label(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(label, style: theme.textTheme.bodySmall),
            ),
            if (dish.isCooked) const DishCookedBadge(compact: true),
            if (voteTallyCount != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$voteTallyCount',
                  style: TextStyle(
                    color: theme.colorScheme.primary,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _label(BuildContext context) {
    if (dish.status == DishUiStatus.confirmed) {
      return dish.recipe?.recipeName ?? context.l10n.mealplanConfirmed;
    }
    switch (dish.status) {
      case DishUiStatus.empty:
        return context.l10n.mealplanAddSuggestion;
      case DishUiStatus.suggested:
        return context.l10n.mealPlanStatusSuggested;
      case DishUiStatus.selected:
        return dish.recipe?.recipeName ?? context.l10n.mealPlanStatusSelected;
      case DishUiStatus.confirmed:
        return dish.recipe?.recipeName ?? '';
    }
  }
}

/// Bottom-sheet cho CONFIRMED dish (Guard §15.13 — KHÔNG điều hướng route).
class ConfirmedDishSheet extends StatefulWidget {
  const ConfirmedDishSheet({
    super.key,
    required this.dish,
    required this.onRemove,
  });

  final MealPlanDish dish;
  final Future<void> Function() onRemove;

  @override
  State<ConfirmedDishSheet> createState() => _ConfirmedDishSheetState();
}

class _ConfirmedDishSheetState extends State<ConfirmedDishSheet> {
  MealPlanDish get dish => widget.dish;

  /// Đang xoá món — tắt nút, bỏ qua bấm lặp.
  bool _removing = false;

  Future<void> _remove() async {
    if (_removing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(context.l10n.mealplanDeleteDishTitle),
        content: Text(context.l10n.mealplanDeleteDishMessage),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.delete,
                style: const TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true || _removing || !mounted) return;
    setState(() => _removing = true);
    try {
      await widget.onRemove();
    } finally {
      if (mounted) setState(() => _removing = false);
    }
    if (mounted) Get.back<void>();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: AppDimens.md),
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Text(dish.recipe?.recipeName ?? context.l10n.mealplanSelectedDish,
                style: theme.textTheme.titleMedium),
            const SizedBox(height: AppDimens.sm),
            if (dish.recipe != null && dish.recipe!.source == 'AI')
              Text(context.l10n.mealplanAiSuggestion),
            if (dish.isCooked) ...<Widget>[
              const SizedBox(height: AppDimens.sm),
              const Align(
                alignment: Alignment.centerLeft,
                child: DishCookedBadge(),
              ),
            ],
            const SizedBox(height: AppDimens.lg),
            if (dish.recipe != null)
              Observer(
                builder: (_) => FilledButton.icon(
                  key: const ValueKey<String>('confirmed-dish-start-cooking'),
                  // Đang mở luồng nấu (kiểm tra đi chợ / popup) ⇒ tắt nút.
                  onPressed: isStartingCooking
                      ? null
                      : () {
                          Get.back<void>();
                          // Gắn phiên nấu với món thực đơn; món đã nấu ⇒
                          // guard chỉ báo "Món đã nấu xong".
                          startCookingWithShoppingCheck(
                            dish.recipe!.recipeId,
                            mealPlanDishId: dish.id,
                            cookedAt: dish.cookedAt,
                            missingIngredients: dish.missingIngredients,
                          );
                        },
                  icon: const Icon(Icons.restaurant),
                  label: Text(context.l10n.mealplanStartCooking),
                ),
              ),
            const SizedBox(height: AppDimens.sm),
            TextButton.icon(
              key: const ValueKey<String>('confirmed-dish-remove'),
              onPressed: _removing ? null : _remove,
              icon: const Icon(Icons.delete_outline, color: AppColors.error),
              label: Text(context.l10n.mealplanDeleteDish,
                  style: const TextStyle(color: AppColors.error)),
            ),
          ],
        ),
      ),
    );
  }
}
