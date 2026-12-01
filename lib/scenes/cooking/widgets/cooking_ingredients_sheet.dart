import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/app_dimens.dart';
import '../../../utils/l10n_x.dart';
import '../../../utils/text_format.dart';
import '../../../utils/unit_label.dart';
import '../../../widgets/inputs/servings_stepper.dart';
import '../stores/cooking_session_store.dart';

/// Nút "Nguyên liệu · cho N người" trên thanh trên màn nấu (§15.2).
class CookingIngredientsButton extends StatelessWidget {
  const CookingIngredientsButton({super.key, required this.store});

  final CookingSessionStore store;

  @override
  Widget build(BuildContext context) => Observer(
        builder: (_) {
          final servings = store.servings;
          return TextButton.icon(
            key: const ValueKey<String>('cooking-ingredients-button'),
            onPressed: store.session == null
                ? null
                : () => showCookingIngredientsSheet(context, store),
            icon: const Icon(Icons.shopping_basket_outlined),
            label: Text(servings == null
                ? context.l10n.cookingIngredients
                : context.l10n.cookingIngredientsFor(servings)),
          );
        },
      );
}

Future<void> showCookingIngredientsSheet(
  BuildContext context,
  CookingSessionStore store,
) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CookingIngredientsSheet(store: store),
    );

/// Lượng BE đã quy cho số người đang nấu — FE không nhân. Bộ chọn số người
/// chỉ hiện khi còn ở bước 1 ([CookingSessionStore.canEditServings]); từ bước
/// 2 chỉ xem (phương án C).
class CookingIngredientsSheet extends StatelessWidget {
  const CookingIngredientsSheet({super.key, required this.store});

  final CookingSessionStore store;

  @override
  Widget build(BuildContext context) => Observer(
        builder: (_) {
          final session = store.session;
          if (session == null) return const SizedBox.shrink();
          final l10n = context.l10n;
          final servings = store.servings;
          final base = session.servingsBase;
          final ingredients = session.displayIngredients;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppDimens.md, 0, AppDimens.md, AppDimens.md),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(l10n.cookingIngredients,
                      style: Theme.of(context).textTheme.titleMedium),
                  if (servings != null) ...<Widget>[
                    const SizedBox(height: AppDimens.xs),
                    if (store.canEditServings)
                      ServingsStepper(
                        value: servings,
                        busy: store.isUpdatingServings,
                        onChanged: store.changeServings,
                      )
                    else
                      Text(l10n.servingsFor(servings),
                          key: const ValueKey<String>('servings-readonly'),
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (base != null && base != servings)
                      Text(l10n.servingsBase(base),
                          style: Theme.of(context).textTheme.bodySmall),
                    if (session.servingsCapped)
                      Text(l10n.servingsCapped,
                          style: Theme.of(context).textTheme.bodySmall),
                  ],
                  const SizedBox(height: AppDimens.sm),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: <Widget>[
                        for (final ingredient in ingredients)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(capitalizeFirst(ingredient.name)),
                            subtitle: ingredient.note == null
                                ? null
                                : Text(ingredient.note!),
                            trailing: ingredient.quantity == null
                                ? null
                                : Text(
                                    formatQuantityWithUnitLabel(
                                        l10n, ingredient.quantity!, ingredient.unit),
                                    style: const TextStyle(
                                      color: AppColors.textPrimary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
}
