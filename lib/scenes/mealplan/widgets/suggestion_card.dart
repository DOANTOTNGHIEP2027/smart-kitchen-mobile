import 'package:flutter/material.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/app_colors_extension.dart';
import '../../../constants/app_dimens.dart';
import '../../../utils/l10n_x.dart';
import '../../../utils/text_format.dart';
import '../../../utils/unit_label.dart';
import '../domain/meal_suggestion.dart';
import 'allergen_banner.dart';
import 'recipe_cover_image.dart';

/// Card hiển thị 1 suggestion món ăn. Dùng trong cả `MealSuggestionDetailScene`
/// (chi tiết đầy đủ) và `VoteSessionScene` (rút gọn).
///
/// Hiển thị theo pattern render-theo-null của §9.3:
/// - `rankReason` → luôn hiển thị (sẽ luôn có từ engine, tuna từ OAS `required`)
/// - `tradeoffNote` → hiển thị PHỤ dưới rankReason nếu có
/// - `source == "GENERATED"` → badge riêng "AI sinh"
/// - `missingIngredients` → list kèm role (MAIN/SECONDARY/SEASONING)
///
/// Bố cục: ảnh tràn mép trên → tên + hàng nhãn → các khối có tiêu đề ("Vì sao
/// gợi ý", cảnh báo dị ứng, "Cần mua thêm"). Card không tự đặt lề ngang — màn
/// cha đã có padding, tránh lề chồng lề.
class SuggestionCard extends StatelessWidget {
  const SuggestionCard({
    super.key,
    required this.suggestion,
    this.tallyCount,
    this.isMyVote = false,
    this.compact = false,
  });

  final MealSuggestion suggestion;
  final int? tallyCount;
  final bool isMyVote;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: AppDimens.xs),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: isMyVote
            ? BorderSide(color: Theme.of(context).colorScheme.primary, width: 2)
            : BorderSide(color: colors.border),
        borderRadius: BorderRadius.circular(AppDimens.radiusCard),
      ),
      child: compact ? _compact(context) : _full(context),
    );
  }

  Widget _compact(BuildContext context) => Padding(
        padding: const EdgeInsets.all(AppDimens.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                RecipeCoverImage(
                  recipeId: suggestion.recipeId,
                  recipeName: suggestion.mealName,
                  width: 96,
                  height: 96,
                ),
                const SizedBox(width: AppDimens.md),
                Expanded(child: _Header(suggestion, tallyCount)),
              ],
            ),
            const SizedBox(height: AppDimens.sm),
            AllergenBanner(suggestion: suggestion),
          ],
        ),
      );

  Widget _full(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          RecipeCoverImage(
            recipeId: suggestion.recipeId,
            recipeName: suggestion.mealName,
            height: 180,
          ),
          Padding(
            padding: const EdgeInsets.all(AppDimens.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _Header(suggestion, tallyCount),
                const SizedBox(height: AppDimens.md),
                _Reason(suggestion),
                const SizedBox(height: AppDimens.md),
                AllergenBanner(suggestion: suggestion),
                if (suggestion.missingIngredients.isNotEmpty) ...<Widget>[
                  const SizedBox(height: AppDimens.md),
                  _MissingIngredients(suggestion.missingIngredients),
                ],
              ],
            ),
          ),
        ],
      );
}

/// Tên món + hàng nhãn ngắn (nguồn AI, số phiếu, thời gian, khẩu phần — nhãn
/// nào không có dữ liệu thì ẩn).
class _Header extends StatelessWidget {
  const _Header(this.suggestion, this.tallyCount);

  final MealSuggestion suggestion;
  final int? tallyCount;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final pills = <Widget>[
      if (suggestion.source == 'GENERATED')
        _Pill(
          icon: Icons.auto_awesome,
          text: l10n.mealplanAiGenerated,
          background: AppColors.sageLight,
          foreground: AppColors.sage,
        ),
      if (tallyCount != null && tallyCount! > 0)
        _Pill(
          icon: Icons.how_to_vote_outlined,
          text: '$tallyCount vote',
          background: AppColors.primaryContainer,
          foreground: AppColors.onPrimaryContainer,
        ),
      if (suggestion.prepTimeMinutes != null)
        _Pill(
          icon: Icons.schedule,
          text: l10n.homeRecipeMinutes(suggestion.prepTimeMinutes!),
        ),
      if (suggestion.servingSize != null)
        _Pill(
          icon: Icons.people_outline,
          text: l10n.recipeServes(suggestion.servingSize!),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          suggestion.mealName,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context)
              .textTheme
              .titleLarge
              ?.copyWith(fontSize: 20, height: 1.3),
        ),
        if (pills.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppDimens.sm),
          Wrap(
            spacing: AppDimens.xs + 2,
            runSpacing: AppDimens.xs + 2,
            children: pills,
          ),
        ],
      ],
    );
  }
}

/// Khối "Vì sao gợi ý": lý do xếp hạng, lưu ý đánh đổi, câu nhắc lặp món.
class _Reason extends StatelessWidget {
  const _Reason(this.suggestion);

  final MealSuggestion suggestion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = context.appColors.textSecondary;
    return _Section(
      title: context.l10n.mealplanWhySuggested,
      children: <Widget>[
        Text(
          suggestion.rankReason ?? context.l10n.mealplanNoReason,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: context.appColors.textPrimary,
            height: 1.5,
          ),
        ),
        if (suggestion.tradeoffNote != null)
          Text(
            suggestion.tradeoffNote!,
            style: theme.textTheme.bodyMedium?.copyWith(color: secondary),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(Icons.history, size: 14, color: secondary),
            ),
            const SizedBox(width: AppDimens.xs),
            Expanded(
              child: Text(
                context.l10n.planningRepetitionContextHint,
                style: theme.textTheme.labelSmall?.copyWith(color: secondary),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Khối "Cần mua thêm": mỗi nguyên liệu một dòng, số lượng trong ô nhỏ;
/// nguyên liệu chính tô nền cam nhạt thay cho tiền tố chữ.
class _MissingIngredients extends StatelessWidget {
  const _MissingIngredients(this.items);

  final List<IngredientItem> items;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return _Section(
      title: context.l10n.mealplanNeedsMoreCount(items.length),
      children: <Widget>[
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: colors.border),
            borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppDimens.radiusMd - 1),
            child: Column(
              children: <Widget>[
                for (var i = 0; i < items.length; i++) ...<Widget>[
                  if (i > 0) Divider(height: 1, color: colors.border),
                  _IngredientRow(items[i]),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _IngredientRow extends StatelessWidget {
  const _IngredientRow(this.item);

  final IngredientItem item;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final isMain = item.role?.toLowerCase() == 'main';
    final nameColor =
        isMain ? AppColors.onPrimaryContainer : colors.textPrimary;
    return Container(
      color: isMain ? AppColors.primaryContainer : null,
      padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.md - 4, vertical: AppDimens.sm + 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text.rich(
              TextSpan(
                text: capitalizeFirst(item.name),
                style: textTheme.bodyMedium?.copyWith(color: nameColor),
                children: <InlineSpan>[
                  if (isMain)
                    TextSpan(
                      text: '  ${context.l10n.mealplanMainIngredient}',
                      style: textTheme.labelSmall?.copyWith(
                        color: AppColors.onPrimaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppDimens.sm),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: AppDimens.sm, vertical: 3),
            decoration: BoxDecoration(
              color: isMain ? AppColors.surface : colors.surfaceSubtle,
              borderRadius: BorderRadius.circular(AppDimens.radiusPill),
            ),
            child: Text(
              formatQuantityWithUnitLabel(
                  context.l10n, item.quantity, item.unit),
              style: textTheme.labelSmall?.copyWith(
                color: isMain
                    ? AppColors.onPrimaryContainer
                    : colors.textSecondary,
                fontFeatures: const <FontFeature>[
                  FontFeature.tabularFigures(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Khối có tiêu đề nhỏ viết hoa; con xếp cách nhau `sm`.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            title.toUpperCase(),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: context.appColors.textDisabled,
                  letterSpacing: 0.6,
                  fontWeight: FontWeight.w600,
                ),
          ),
          for (final child in children) ...<Widget>[
            const SizedBox(height: AppDimens.sm),
            child,
          ],
        ],
      );
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.icon,
    required this.text,
    this.background,
    this.foreground,
  });

  final IconData icon;
  final String text;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final fg = foreground ?? colors.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.sm + 2, vertical: AppDimens.xs),
      decoration: BoxDecoration(
        color: background ?? colors.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppDimens.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: AppDimens.xs),
          Text(
            text,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}
