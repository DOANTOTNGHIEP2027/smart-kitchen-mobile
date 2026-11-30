import 'package:flutter/material.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/app_dimens.dart';
import '../../../utils/l10n_x.dart';
import '../domain/meal_composition.dart';
import '../domain/meal_plan_slot.dart';
import 'recipe_cover_image.dart';

/// Ghép món của menu AI vào dish của slot theo tên công thức (BE lưu
/// `recipe_name = mealName`), mỗi món menu chỉ dùng một lần. Dish đã bị đổi /
/// thêm tay không khớp → không có nhãn vai trò.
Map<String, ComposedMealDish> composeInfoByDish(
  List<MealPlanDish> dishes,
  ComposedMeal? menu,
) {
  if (menu == null) return const <String, ComposedMealDish>{};
  final remaining = List<ComposedMealDish>.of(menu.dishes);
  final result = <String, ComposedMealDish>{};
  for (final dish in dishes) {
    final name = dish.recipe?.recipeName;
    if (name == null) continue;
    final index = remaining.indexWhere((m) => m.name == name);
    if (index < 0) continue;
    result[dish.id] = remaining.removeAt(index);
  }
  return result;
}

class EditableDishCard extends StatelessWidget {
  const EditableDishCard({
    super.key,
    required this.dish,
    required this.onDelete,
    this.onOpen,
    this.composed,
    this.showDelete = true,
  });

  final MealPlanDish dish;

  /// #201: thông tin vai trò/khẩu phần khi món đến từ AI ghép bữa.
  final ComposedMealDish? composed;
  final VoidCallback? onDelete;

  /// Panel ghép cả bữa chỉ xem món, không xoá ⇒ ẩn hẳn nút xoá.
  final bool showDelete;

  /// Bấm thân thẻ → chi tiết món (chỉ xem).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final recipe = dish.recipe;
    if (recipe == null) {
      return _PendingDishCard(onDelete: onDelete);
    }
    final minutes = RecipeCoverImage.demoPrepTimeMinutes(recipe.recipeId);
    final info = composed;
    final roleText = info == null ? null : dishRoleLabel(context, info.role);
    return Container(
      padding: const EdgeInsets.all(AppDimens.sm),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 6,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: InkWell(
        key: ValueKey<String>('slot-dish-open-${dish.id}'),
        onTap: onOpen,
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        child: Row(
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppDimens.radiusSm),
              child: RecipeCoverImage(
                recipeId: recipe.recipeId,
                recipeName: recipe.recipeName,
                width: 64,
                height: 64,
              ),
            ),
            const SizedBox(width: AppDimens.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    recipe.recipeName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  if (info != null) ...<Widget>[
                    const SizedBox(height: AppDimens.xs),
                    Text(
                      <String>[
                        if (roleText != null) roleText,
                        context.l10n.mealComposeServingsShort(
                          _formatServings(info.servings),
                        ),
                      ].join(' · '),
                      key: ValueKey<String>('slot-dish-role-${dish.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.primaryDark,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ],
                  if (minutes != null) ...<Widget>[
                    const SizedBox(height: AppDimens.xs),
                    Row(
                      children: <Widget>[
                        const Icon(
                          Icons.access_time_rounded,
                          size: 14,
                          color: AppColors.primaryDark,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            context.l10n.homeRecipeMinutes(minutes),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (showDelete)
              IconButton(
                key: ValueKey<String>('slot-dish-delete-${dish.id}'),
                onPressed: onDelete,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.delete_outline_rounded),
                color: AppColors.error,
                tooltip: context.l10n.mealplanDeleteDish,
              ),
          ],
        ),
      ),
    );
  }
}

/// Nhãn tiếng Việt của vai trò món trong bữa (AI ghép bữa); lạ → `null`.
String? dishRoleLabel(BuildContext context, String? role) {
  final l = context.l10n;
  return switch (role) {
    'STAPLE' => l.mealDishRoleStaple,
    'MAIN' => l.mealDishRoleMain,
    'VEGETABLE' => l.mealDishRoleVegetable,
    'SOUP' => l.mealDishRoleSoup,
    'COMPLETE_MEAL' => l.mealDishRoleCompleteMeal,
    'LIGHT_MEAL' => l.mealDishRoleLightMeal,
    'DESSERT' => l.mealDishRoleDessert,
    'DRINK' => l.mealDishRoleDrink,
    _ => null,
  };
}

String _formatServings(double v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

class _PendingDishCard extends StatelessWidget {
  const _PendingDishCard({required this.onDelete});

  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(AppDimens.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          boxShadow: const <BoxShadow>[
            BoxShadow(
              color: Color(0x06000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: AppColors.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.restaurant_menu_rounded,
                color: AppColors.primary,
                size: 20,
              ),
            ),
            const SizedBox(width: AppDimens.md),
            Expanded(
              child: Text(
                context.l10n.mealPlanDishUnselected,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            IconButton(
              onPressed: onDelete,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.delete_outline_rounded),
              color: AppColors.error,
              tooltip: context.l10n.mealplanDeleteDish,
            ),
          ],
        ),
      );
}
