import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/app_dimens.dart';
import '../../../utils/l10n_x.dart';
import '../../../utils/text_format.dart';
import '../../../utils/recipe_images.dart';
import '../../../utils/api_error_l10n.dart';
import '../../../widgets/app_cached_image.dart';
import '../../../widgets/app_scaffold.dart';
import '../../../widgets/scaled_amounts_notice.dart';
import '../../../widgets/buttons/app_button.dart';
import '../../../widgets/inputs/servings_stepper.dart';
import '../../../widgets/states/app_state_view.dart';
import '../../cooking/widgets/start_cooking_guard.dart';
import '../../mealplan/stores/meal_plan_store.dart';
import '../domain/recipe.dart';
import '../stores/recipe_detail_store.dart';
import '../../../utils/unit_label.dart';

class RecipeDetailScene extends StatefulWidget {
  const RecipeDetailScene({
    super.key,
    required this.recipeId,
    this.viewOnly = false,
    this.mealPlanDishId,
    this.cookedAt,
  });

  final String recipeId;

  /// Chỉ xem (mở từ thực đơn buổi): ẩn yêu thích, đánh giá và nút nấu.
  final bool viewOnly;

  /// Mở từ 1 món thực đơn — chuyển tiếp cho guard nấu.
  final String? mealPlanDishId;
  final DateTime? cookedAt;

  @override
  State<RecipeDetailScene> createState() => _RecipeDetailSceneState();
}

class _RecipeDetailSceneState extends State<RecipeDetailScene> {
  late final RecipeDetailStore _store;

  @override
  void initState() {
    super.initState();
    _store = Get.find<RecipeDetailStore>(tag: widget.recipeId);
    // Món trong thực đơn: store gửi mealPlanDishId ⇒ BE trả nguyên liệu +
    // khẩu phần theo số người ăn của bữa (W1).
    _store.load();
  }

  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }

  /// `cookedAt` đọc SỐNG từ [MealPlanStore] khi biết món thực đơn — tham số
  /// route chỉ là ảnh chụp lúc mở, sau khi nấu xong và quay lại sẽ cũ.
  DateTime? _cookedAt() {
    final dishId = widget.mealPlanDishId;
    if (dishId != null && Get.isRegistered<MealPlanStore>()) {
      final live = Get.find<MealPlanStore>().cookedAtOf(dishId);
      if (live != null) return live;
    }
    return widget.cookedAt;
  }

  @override
  Widget build(BuildContext context) => Observer(
        builder: (_) => AppScaffold(
          title: context.l10n.homeRecipeDetailTitle,
          actions: <Widget>[
            if (!widget.viewOnly)
              IconButton(
                tooltip: context.l10n.recipesFavorites,
                onPressed: _store.recipe == null || _store.isMutatingFavorite
                    ? null
                    : _store.toggleFavorite,
                icon: _store.isMutatingFavorite
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        _store.recipe?.favorite.myFavorite == true
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: _store.recipe?.favorite.myFavorite == true
                            ? AppColors.error
                            : null,
                      ),
              ),
          ],
          body: AppStateView<Recipe>(
            state: _store.state,
            onRetry: _store.load,
            successBuilder: (context, recipe) => _RecipeDetailBody(
              recipe: recipe,
              store: _store,
              viewOnly: widget.viewOnly,
              onStartCooking: () => _store.startCooking(
                mealPlanDishId: widget.mealPlanDishId,
                cookedAt: _cookedAt(),
              ),
            ),
          ),
        ),
      );
}

class _RecipeDetailBody extends StatelessWidget {
  const _RecipeDetailBody({
    required this.recipe,
    required this.store,
    required this.viewOnly,
    required this.onStartCooking,
  });

  final Recipe recipe;
  final RecipeDetailStore store;
  final bool viewOnly;
  final VoidCallback onStartCooking;

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(AppDimens.md),
        children: <Widget>[
          _Header(recipe: recipe),
          if (store.mutationError != null) ...<Widget>[
            const SizedBox(height: AppDimens.sm),
            MaterialBanner(
              content: Text(apiErrorMessage(context.l10n, store.mutationError)),
              actions: <Widget>[
                TextButton(
                  onPressed: store.load,
                  child: Text(context.l10n.retry),
                ),
              ],
            ),
          ],
          if (recipe.nutrition != null) ...<Widget>[
            const SizedBox(height: AppDimens.lg),
            _SectionTitle(title: context.l10n.recipeNutrition),
            _NutritionCard(nutrition: recipe.nutrition!, servings: store.servings),
          ],
          const SizedBox(height: AppDimens.lg),
          _SectionTitle(title: context.l10n.recipeIngredients),
          if (!viewOnly) _ServingsControl(store: store),
          _Ingredients(ingredients: recipe.displayIngredients),
          const SizedBox(height: AppDimens.lg),
          _SectionTitle(title: context.l10n.recipeSteps),
          ScaledAmountsNotice(servings: recipe.servingsTarget, base: recipe.serves),
          _Steps(steps: recipe.displaySteps),
          if (!viewOnly) ...<Widget>[
            const SizedBox(height: AppDimens.lg),
            _RatingCard(recipe: recipe, store: store),
          ],
          const SizedBox(height: AppDimens.xl),
          if (viewOnly)
            const SizedBox.shrink()
          else if (recipe.hasSteps)
            // Observer riêng: cờ "đang mở luồng nấu" đổi không dựng lại cả
            // trang; đang chạy thì tắt nút để không mở 2 lần.
            Observer(
              builder: (_) => AppButton(
                key: const ValueKey<String>('recipe-start-cooking'),
                label: context.l10n.recipeStartCooking,
                icon: Icons.restaurant_rounded,
                isLoading: isStartingCooking,
                onPressed: onStartCooking,
              ),
            )
          else
            _NoStepsNotice(message: context.l10n.recipeNoSteps),
        ],
      );
}

class _Header extends StatelessWidget {
  const _Header({required this.recipe});

  final Recipe recipe;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _DetailArtwork(recipe: recipe),
          const SizedBox(height: AppDimens.md),
          Text(
            recipe.name,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: AppDimens.xs),
          Wrap(
            spacing: AppDimens.sm,
            runSpacing: AppDimens.xs,
            children: <Widget>[
              if (recipe.prepTimeMinutes != null)
                _InfoChip(
                    label:
                        context.l10n.recipePrepTime(recipe.prepTimeMinutes!)),
              if (recipe.cookTimeMinutes != null)
                _InfoChip(
                    label:
                        context.l10n.recipeCookTime(recipe.cookTimeMinutes!)),
              // W1: số người sẽ nấu (BE đã chọn / người dùng chọn), không phải
              // số suất gốc — dòng "Công thức gốc" nằm cạnh bộ chọn.
              if ((recipe.servingsTarget ?? recipe.serves) != null)
                _InfoChip(
                    label: context.l10n
                        .recipeServes(recipe.servingsTarget ?? recipe.serves!)),
              if (recipe.difficulty != null)
                _InfoChip(label: _difficultyLabel(context, recipe.difficulty!)),
            ],
          ),
          if (recipe.cuisine != null && recipe.cuisine!.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppDimens.sm),
            Text(recipe.cuisine!,
                style: Theme.of(context).textTheme.bodyMedium),
          ],
          if (recipe.favorite.favoriteCount > 0 ||
              recipe.favorite.avgRating != null) ...<Widget>[
            const SizedBox(height: AppDimens.sm),
            Wrap(
              spacing: AppDimens.sm,
              children: <Widget>[
                if (recipe.favorite.favoriteCount > 0)
                  Text(
                    context.l10n.recipeHouseholdFavorites(
                        recipe.favorite.favoriteCount),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (recipe.favorite.avgRating != null)
                  Text(
                    '★ ${recipe.favorite.avgRating!.toStringAsFixed(1)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ],
        ],
      );
}

class _DetailArtwork extends StatelessWidget {
  const _DetailArtwork({required this.recipe});

  final Recipe recipe;

  @override
  Widget build(BuildContext context) {
    const placeholder = DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.primaryContainer,
        borderRadius: BorderRadius.all(Radius.circular(AppDimens.radiusLg)),
      ),
      child: Center(
        child: Icon(
          Icons.restaurant_menu_rounded,
          size: 64,
          color: AppColors.primary,
        ),
      ),
    );
    final imageUrl = recipeImageUrl(
        recipeId: recipe.id,
        recipeName: recipe.name,
        thumbnailUrl: recipe.thumbnailUrl);
    return SizedBox(
      height: 220,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppDimens.radiusLg),
        child: imageUrl == null || imageUrl.isEmpty
            ? placeholder
            : AppCachedImage(
                url: imageUrl,
                width: double.infinity,
                height: double.infinity,
                shape: AppCachedImageShape.rectangle,
                borderRadius: BorderRadius.zero,
                placeholderIcon: Icons.restaurant_menu_rounded,
                errorIcon: Icons.wifi_off_rounded,
              ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Chip(label: Text(label));
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Text(
        title,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w800,
            ),
      );
}

class _NutritionCard extends StatelessWidget {
  const _NutritionCard({required this.nutrition, this.servings});

  final RecipeNutrition nutrition;

  /// Số phần ăn đang hiển thị (với món thực đơn = số người ăn). Số liệu ở trên
  /// là MỖI phần; > 1 thì thêm dòng tổng để khỏi hiểu nhầm là cả nồi.
  final int? servings;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(AppDimens.md),
          child: Wrap(
            spacing: AppDimens.lg,
            runSpacing: AppDimens.sm,
            children: <Widget>[
              if (nutrition.calories != null)
                Text('${nutrition.calories!.round()} kcal'),
              if (nutrition.proteinG != null)
                Text(context.l10n.nutritionGramValue(
                    context.l10n.nutritionProteinShort,
                    nutrition.proteinG!.toStringAsFixed(1))),
              if (nutrition.fatG != null)
                Text(context.l10n.nutritionGramValue(
                    context.l10n.nutritionFatShort,
                    nutrition.fatG!.toStringAsFixed(1))),
              if (nutrition.carbsG != null)
                Text(context.l10n.nutritionGramValue(
                    context.l10n.nutritionCarbsShort,
                    nutrition.carbsG!.toStringAsFixed(1))),
              if (nutrition.calories != null && (servings ?? 0) > 1)
                Text(
                  context.l10n.recipeNutritionTotal(
                      servings!, (nutrition.calories! * servings!).round()),
                  key: const ValueKey<String>('recipe-nutrition-total'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      );
}

/// W1 (§15.3): bộ chọn số người + "Công thức gốc cho M người". Observer riêng
/// để đổi số không dựng lại cả trang.
class _ServingsControl extends StatelessWidget {
  const _ServingsControl({required this.store});

  final RecipeDetailStore store;

  @override
  Widget build(BuildContext context) => Observer(
        builder: (_) {
          final recipe = store.recipe;
          final servings = store.servings;
          if (!store.canChangeServings || recipe == null || servings == null) {
            return const SizedBox.shrink();
          }
          final base = recipe.serves;
          return Padding(
            padding: const EdgeInsets.only(bottom: AppDimens.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ServingsStepper(
                  value: servings,
                  busy: store.isLoadingServings,
                  onChanged: store.changeServings,
                ),
                if (base != null && base != servings)
                  Text(context.l10n.servingsBase(base),
                      style: Theme.of(context).textTheme.bodySmall),
                if (recipe.servingsCapped)
                  Text(context.l10n.servingsCapped,
                      style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          );
        },
      );
}

class _Ingredients extends StatelessWidget {
  const _Ingredients({required this.ingredients});

  final List<RecipeIngredient>? ingredients;

  @override
  Widget build(BuildContext context) {
    final values = ingredients;
    if (values == null || values.isEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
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
      child: Column(
        children: values
            .map(
              (ingredient) => ListTile(
                leading: const Icon(
                  Icons.check_circle_rounded,
                  color: AppColors.primary,
                  size: 20,
                ),
                title: Text(
                  capitalizeFirst(ingredient.name),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle:
                    ingredient.note == null ? null : Text(ingredient.note!),
                trailing: ingredient.quantity == null
                    ? null
                    : Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primaryContainer,
                          borderRadius:
                              BorderRadius.circular(AppDimens.radiusSm),
                        ),
                        child: Text(
                          _displayQuantity(context, ingredient),
                          style: const TextStyle(
                            color: AppColors.onPrimaryContainer,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
              ),
            )
            .toList(growable: false),
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.steps});

  final List<RecipeStep>? steps;

  @override
  Widget build(BuildContext context) {
    final values = steps;
    if (values == null || values.isEmpty) return const SizedBox.shrink();
    return Container(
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
      child: Column(
        children: values
            .map(
              (step) => ListTile(
                leading: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: Text(
                      '${step.stepNumber}',
                      style: const TextStyle(
                        color: AppColors.primaryDark,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
                title: Text(
                  step.instruction,
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                  ),
                ),
                subtitle: step.durationMinutes == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          children: <Widget>[
                            const Icon(
                              Icons.access_time_rounded,
                              size: 13,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              context.l10n.cookingSuggestedDuration(
                                  step.durationMinutes!),
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            )
            .toList(growable: false),
      ),
    );
  }
}

class _RatingCard extends StatelessWidget {
  const _RatingCard({required this.recipe, required this.store});

  final Recipe recipe;
  final RecipeDetailStore store;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(AppDimens.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                context.l10n.recipeYourRating,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(height: AppDimens.xs),
              Row(
                children: List<Widget>.generate(5, (index) {
                  final value = index + 1;
                  return IconButton(
                    tooltip: '$value',
                    onPressed: store.isMutatingRating
                        ? null
                        : () => store.setRating(value),
                    icon: Icon(
                      (recipe.favorite.myRating ?? 0) >= value
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                      color: AppColors.secondary,
                    ),
                  );
                }),
              ),
              if (recipe.favorite.myRating != null)
                TextButton(
                  onPressed: store.isMutatingRating
                      ? null
                      : () => store.setRating(null),
                  child: Text(context.l10n.recipeClearRating),
                ),
            ],
          ),
        ),
      );
}

class _NoStepsNotice extends StatelessWidget {
  const _NoStepsNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(AppDimens.md),
        decoration: BoxDecoration(
          color: AppColors.primaryLight,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        ),
        child: Row(
          children: <Widget>[
            const Icon(Icons.info_outline_rounded,
                color: AppColors.primaryDark),
            const SizedBox(width: AppDimens.sm),
            Expanded(child: Text(message)),
          ],
        ),
      );
}

String _difficultyLabel(BuildContext context, String value) => switch (value) {
      'EASY' => context.l10n.recipeDifficultyEasy,
      'MEDIUM' => context.l10n.recipeDifficultyMedium,
      'HARD' => context.l10n.recipeDifficultyHard,
      _ => value,
    };

/// Lượng dễ đọc: ≥ 10 làm tròn số nguyên, nhỏ hơn giữ tối đa 1 chữ số lẻ
/// (`266.6667 g` → `267 g`, `1.333` → `1.3`). Lượng đã quy theo người ăn ra
/// đơn vị chuẩn (g/ml) nên ≥ 1000 đổi về kg/l cho khớp cách công thức ghi.
@visibleForTesting
String formatRecipeQuantity(
  double quantity,
  String? unit, {
  String Function(String unit)? localize,
}) {
  var value = quantity;
  var label = unit;
  final upper = unit?.trim().toUpperCase();
  if (value >= 1000 && (upper == 'G' || upper == 'GRAM' || upper == 'GRAMS')) {
    value /= 1000;
    label = 'kg';
  } else if (value >= 1000 && (upper == 'ML' || upper == 'MILLILITER' || upper == 'MILLILITERS')) {
    value /= 1000;
    label = 'l';
  }
  final rounded = value >= 10
      ? value.roundToDouble()
      : (value * 10).roundToDouble() / 10;
  final text = rounded == rounded.roundToDouble()
      ? rounded.toInt().toString()
      : rounded.toStringAsFixed(1);
  if (label == null || label.isEmpty) return text;
  final shown = label == 'kg' || label == 'l' || localize == null ? label : localize(label);
  return '$text $shown';
}

String _displayQuantity(BuildContext context, RecipeIngredient ingredient) =>
    formatRecipeQuantity(
      ingredient.quantity!,
      ingredient.unit,
      localize: (unit) => unitLabel(context, unit),
    );
