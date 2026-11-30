import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import '../../../utils/l10n_x.dart';
import '../../../widgets/cards/app_card.dart';
import '../stores/family_store.dart';
import '../stores/form_status.dart';

/// Thẻ "Bữa trưa, bữa tối" (household-meal-extras.md §6): hai công tắc gợi ý
/// thêm tráng miệng, đồ uống. Chỉ OWNER bật/tắt được; người khác thấy công tắc
/// khoá. Lỗi lưu thì công tắc giữ giá trị cũ và hiện snackbar.
class HouseholdMealExtrasCard extends StatelessWidget {
  const HouseholdMealExtrasCard({super.key, required this.store});

  final FamilyStore store;

  Future<void> _save(
    BuildContext context, {
    required bool dessert,
    required bool drink,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final message = context.l10n.mealExtrasSaveFailed;
    final ok = await store.updateMealSettings(
      suggestDessert: dessert,
      suggestDrink: drink,
    );
    if (!ok) messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    return Observer(
      builder: (_) {
        final settings = store.mealSettings;
        final status = store.mealSettingsLoadStatus;
        final Widget body;
        if (settings == null && status == FormStatus.failure) {
          body = Row(
            children: <Widget>[
              Expanded(child: Text(l10n.mealExtrasLoadFailed)),
              TextButton(
                key: const ValueKey<String>('meal-extras-retry'),
                onPressed: store.loadMealSettings,
                child: Text(l10n.commonRetry),
              ),
            ],
          );
        } else if (settings == null) {
          body = const Padding(
            padding: EdgeInsets.all(8),
            child: Center(child: CircularProgressIndicator()),
          );
        } else {
          final canEdit = store.canEditMealSettings;
          body = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SwitchListTile(
                key: const ValueKey<String>('meal-extras-dessert'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.mealExtrasDessert),
                value: settings.suggestDessert,
                onChanged: canEdit
                    ? (v) => _save(
                        context,
                        dessert: v,
                        drink: settings.suggestDrink,
                      )
                    : null,
              ),
              SwitchListTile(
                key: const ValueKey<String>('meal-extras-drink'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.mealExtrasDrink),
                value: settings.suggestDrink,
                onChanged: canEdit
                    ? (v) => _save(
                        context,
                        dessert: settings.suggestDessert,
                        drink: v,
                      )
                    : null,
              ),
              Text(
                store.isOwner ? l10n.mealExtrasHint : l10n.mealExtrasOwnerOnly,
                key: const ValueKey<String>('meal-extras-note'),
                style: textTheme.bodySmall,
              ),
            ],
          );
        }
        return AppCard(
          key: const ValueKey<String>('meal-extras-card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(l10n.mealExtrasTitle, style: textTheme.titleSmall),
              body,
            ],
          ),
        );
      },
    );
  }
}
