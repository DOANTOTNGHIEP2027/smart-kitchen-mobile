import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:mobx/mobx.dart';

import '../../../constants/app_colors.dart';
import '../../../data/network/dio_client.dart';
import '../../../routing/app_routes.dart';
import '../../../stores/session_store.dart';
import '../../../utils/l10n_x.dart';
import '../../../utils/text_format.dart';
import '../../../utils/unit_label.dart';
import '../../../widgets/feedback/app_toast.dart';
import '../../inventory/stores/inventory_store.dart';
import '../../mealplan/data/cooking_preview_api.dart';
import '../../mealplan/domain/inventory_shortfall.dart';
import '../../mealplan/domain/meal_shopping_sync.dart';
import '../../mealplan/domain/meal_suggestion.dart';
import '../../mealplan/domain/shopping_list_sink.dart';
import '../../recipe/data/recipe_catalog_api.dart';
import '../../recipe/domain/recipe.dart';
import '../../shopping/data/shopping_api.dart';
import '../../shopping/domain/shopping_item.dart';
import '../../shopping/scenes/shopping_list_binding.dart';
import '../domain/pending_ingredient_matcher.dart';
import '../scenes/cooking_routes.dart';
import 'dish_cooked_dialog.dart';

/// Trước khi vào màn nấu: nếu nguyên liệu của món còn nằm trong danh sách đi
/// chợ chưa mua, HOẶC kho không đủ mà đi chợ không còn ghi (vd. lỡ xoá dòng đi
/// chợ), hiện popup cho chọn "Vẫn nấu" hoặc sang Đi chợ.
///
/// Kho thiếu của món thực đơn ([mealPlanDishId]): lấy từ BE
/// (`cooking-preview`) — đúng lượng buổi nấu sẽ trừ, đã nhân theo số người
/// ăn. Trước đây so lượng GỐC của công thức, nên mua đúng phần "thiếu" vẫn bị
/// báo không đủ khi nấu xong. Nấu ngoài thực đơn / gọi preview lỗi thì mới
/// dùng [missingIngredients] hoặc tự so công thức với kho trên máy
/// ([inventoryShortfall]).
///
/// Không kiểm tra được (offline, lỗi mạng, chưa có nhà) thì vào nấu luôn —
/// popup chỉ là nhắc nhở, không được chặn người dùng nấu.
///
/// Dùng `Get.dialog` (không cần `BuildContext`) vì chỗ gọi thường vừa đóng
/// bottom sheet của chính nó.
///
/// Nấu từ 1 món thực đơn: truyền [mealPlanDishId] để server gắn phiên với món;
/// món đã nấu xong ([cookedAt] khác null) ⇒ chỉ báo "Món đã nấu xong", không
/// mở màn nấu.
///
/// Chọn sang Đi chợ khi kho thiếu ⇒ thêm luôn phần thiếu vào danh sách đi chợ
/// (gắn với món thực đơn nếu có) để người dùng không phải tự tạo lại.
///
/// [servings] (W1): số người người dùng đã chọn ở chi tiết món, chuyển tới
/// `POST /cooking/sessions`; `null` ⇒ server chọn.
///
/// Chống bấm lặp: trong lúc đang đọc công thức + đi chợ ([isStartingCooking])
/// lần gọi sau bị bỏ qua — nút "Bắt đầu nấu" đọc cờ này trong `Observer` để
/// tự tắt. Cờ CHỈ giữ qua bước kiểm tra (luôn kết thúc); popup sau đó đã có
/// barrier chặn bấm, còn giữ cờ qua popup thì popup bị gỡ mà không đóng (vd.
/// `offAllNamed` khi hết phiên) sẽ khoá nút nấu vĩnh viễn.
Future<void> startCookingWithShoppingCheck(
  String recipeId, {
  String? mealPlanDishId,
  DateTime? cookedAt,
  List<IngredientItem>? missingIngredients,
  int? servings,
}) async {
  if (_startCookingBusy.value) return;
  if (cookedAt != null) {
    await showDishCookedDialog(cookedAt: cookedAt);
    return;
  }
  runInAction(() => _startCookingBusy.value = true);
  final (List<ShoppingItem>, List<IngredientItem>) found;
  try {
    found = await _findPendingAndShortages(recipeId, missingIngredients,
        mealPlanDishId: mealPlanDishId, servings: servings);
  } finally {
    runInAction(() => _startCookingBusy.value = false);
  }
  final (pending, shortages) = found;
  if (pending.isEmpty && shortages.isEmpty) {
    _goCooking(recipeId, mealPlanDishId, servings);
    return;
  }
  final choice = await Get.dialog<_PendingChoice>(
    PendingShoppingDialog(items: pending, shortages: shortages),
  );
  switch (choice) {
    case _PendingChoice.cookAnyway:
      _goCooking(recipeId, mealPlanDishId, servings);
    case _PendingChoice.goShopping:
      await addShortagesToShopping(shortages, mealPlanDishId);
      Get.toNamed<void>(AppRoutes.shopping);
    case null:
      break;
  }
}

final Observable<bool> _startCookingBusy = Observable<bool>(false);

/// Đang kiểm tra trước khi nấu (đọc trong `Observer` để tắt nút).
bool get isStartingCooking => _startCookingBusy.value;

/// Thêm phần kho thiếu vào đi chợ. Lỗi ⇒ chỉ log + báo, vẫn mở Đi chợ.
@visibleForTesting
Future<void> addShortagesToShopping(
  List<IngredientItem> shortages,
  String? mealPlanDishId,
) async {
  if (shortages.isEmpty) return;
  try {
    ShoppingListBinding().dependencies();
    final added = mealPlanDishId == null
        ? await Get.find<ShoppingListSink>().addItems(shortages)
        : await Get.find<MealShoppingSync>()
            .addForDish(mealPlanDishId, shortages);
    final l10n = Get.context?.l10n;
    if (l10n != null && added > 0) {
      AppToast.show(l10n.cookingStockShortAdded(added));
    }
  } catch (error) {
    developer.log('Không thêm được đồ thiếu vào đi chợ: $error',
        name: 'Cooking');
    final l10n = Get.context?.l10n;
    if (l10n != null) {
      AppToast.show(l10n.cookingStockShortAddFailed,
          type: AppToastType.error);
    }
  }
}

void _goCooking(String recipeId, String? mealPlanDishId, int? servings) {
  Get.toNamed<void>(
    CookingRoutes.session,
    arguments: CookingArgs.start(recipeId,
        mealPlanDishId: mealPlanDishId, servings: servings),
  );
}

Future<(List<ShoppingItem>, List<IngredientItem>)> _findPendingAndShortages(
  String recipeId,
  List<IngredientItem>? missingIngredients, {
  String? mealPlanDishId,
  int? servings,
}) async {
  const none = (<ShoppingItem>[], <IngredientItem>[]);
  try {
    final householdId = Get.find<SessionStore>().householdId;
    if (householdId == null || !Get.isRegistered<RecipeCatalogApi>()) {
      return none;
    }
    if (!Get.isRegistered<ShoppingApi>()) {
      Get.put<ShoppingApi>(
        ShoppingApiImpl(Get.find<DioClient>()),
        permanent: true,
      );
    }
    // W1: đã đổi số người ([servings]) thì preview (theo người ăn) không còn
    // đúng lượng sẽ nấu ⇒ so kho với lượng đã quy từ `GET /recipes`.
    final preview = mealPlanDishId == null || servings != null
        ? null
        : await _loadCookingPreview(mealPlanDishId);
    final List<ShoppingItem> items;
    final Iterable<String> ingredientNames;
    final List<IngredientItem> missing;
    if (preview != null) {
      items = await Get.find<ShoppingApi>().list(householdId);
      ingredientNames = preview.ingredients.map((i) => i.name);
      missing = preview.missing;
    } else {
      final (recipe, list) = await (
        Get.find<RecipeCatalogApi>().getById(recipeId,
            servings: servings, mealPlanDishId: mealPlanDishId),
        Get.find<ShoppingApi>().list(householdId),
      ).wait;
      items = list;
      // Lượng sẽ nấu (đã quy theo số người), không phải lượng gốc.
      final ingredients =
          recipe.displayIngredients ?? const <RecipeIngredient>[];
      ingredientNames = ingredients.map((i) => i.name);
      missing = missingIngredients ??
          (Get.isRegistered<InventoryStore>()
              ? inventoryShortfall(ingredients, Get.find<InventoryStore>().items)
              : const <IngredientItem>[]);
    }
    final pending = pendingItemsForIngredients(ingredientNames, items);
    return (
      pending,
      // Bỏ cả dòng đã mua mà chưa cất kho, không chỉ dòng chưa mua.
      shortagesNotInShopping(missing, openShoppingNames(items)),
    );
  } catch (error) {
    developer.log('Không kiểm tra được đồ chưa mua: $error', name: 'Cooking');
    return none;
  }
}

/// Lượng buổi nấu của món thực đơn (đã quy theo người ăn). Lỗi / offline ⇒
/// null, người gọi tự so công thức với kho như trước.
Future<DishCookingPreview?> _loadCookingPreview(String mealPlanDishId) async {
  try {
    final api = Get.isRegistered<CookingPreviewApi>()
        ? Get.find<CookingPreviewApi>()
        : CookingPreviewApi(Get.find<DioClient>());
    return await api.get(mealPlanDishId);
  } catch (error) {
    developer.log('Không lấy được lượng nấu của món $mealPlanDishId: $error',
        name: 'Cooking');
    return null;
  }
}

enum _PendingChoice { cookAnyway, goShopping }

class PendingShoppingDialog extends StatelessWidget {
  const PendingShoppingDialog({
    super.key,
    required this.items,
    this.shortages = const <IngredientItem>[],
  });

  final List<ShoppingItem> items;

  /// Kho không đủ mà đi chợ không còn dòng chưa mua.
  final List<IngredientItem> shortages;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(items.isEmpty
          ? l10n.cookingStockShortTitle
          : l10n.cookingPendingShoppingTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (items.isNotEmpty) ...<Widget>[
              Text(l10n.cookingPendingShoppingMessage(items.length)),
              const SizedBox(height: 8),
            ],
            ...items.map(
              (item) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: <Widget>[
                    const Text('• '),
                    Expanded(child: Text(capitalizeFirst(item.name))),
                    if (item.assignedTo == null)
                      Text(
                        l10n.cookingPendingShoppingUnassigned,
                        style: const TextStyle(color: AppColors.error),
                      ),
                  ],
                ),
              ),
            ),
            if (shortages.isNotEmpty) ...<Widget>[
              if (items.isNotEmpty) const SizedBox(height: 12),
              Text(l10n.cookingStockShortMessage),
              const SizedBox(height: 8),
              for (final item in shortages)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '• ${capitalizeFirst(item.name)} — '
                    '${formatQuantityWithUnitLabel(l10n, item.quantity, item.unit)}',
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(_PendingChoice.cookAnyway),
          child: Text(l10n.cookingPendingShoppingCookAnyway),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_PendingChoice.goShopping),
          child: Text(shortages.isEmpty
              ? l10n.cookingPendingShoppingGoShopping
              : l10n.cookingStockShortAddToShopping),
        ),
      ],
    );
  }
}
