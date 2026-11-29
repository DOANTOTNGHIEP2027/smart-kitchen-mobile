import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:smart_kitchen_mobile/constants/app_theme.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/data/network/dio_client.dart';
import 'package:smart_kitchen_mobile/l10n/app_localizations.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/scenes/cooking_routes.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/widgets/start_cooking_guard.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/data/cooking_preview_api.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_suggestion.dart';
import 'package:smart_kitchen_mobile/scenes/recipe/data/recipe_catalog_api.dart';
import 'package:smart_kitchen_mobile/scenes/recipe/stores/recipe_detail_store.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_item.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';

import '../../data/notification/notification_fakes.dart';
import '../recipe/fake_recipe_catalog_api.dart' show buildRecipe;

class _RecipeApi extends Mock implements RecipeCatalogApi {}

class _ShoppingApi extends Mock implements ShoppingApi {}

class _PreviewApi extends CookingPreviewApi {
  _PreviewApi(this.result) : super(DioClient.build(tokenStorage: TokenStorage()));
  final Object result;
  final List<String> calls = <String>[];

  @override
  Future<DishCookingPreview> get(String mealPlanDishId) async {
    calls.add(mealPlanDishId);
    if (result is DishCookingPreview) return result as DishCookingPreview;
    throw result;
  }
}

/// Món thực đơn: báo thiếu + màn chi tiết theo lượng ĐÃ QUY theo người ăn
/// (cooking-preview của BE) — cùng lượng buổi nấu trừ kho. Trước đây dùng
/// lượng gốc nên mua đủ "phần thiếu" vẫn bị báo không đủ khi nấu xong.
void main() {
  const scaledEgg = IngredientItem(name: 'Trứng gà', quantity: 4, unit: 'quả');
  const shortEgg = IngredientItem(name: 'Trứng gà', quantity: 2, unit: 'quả');
  const preview = DishCookingPreview(
    servings: 4,
    scaled: true,
    ingredients: <IngredientItem>[scaledEgg],
    missing: <IngredientItem>[shortEgg],
  );

  late _RecipeApi recipeApi;

  setUp(() {
    Get.put<SessionStore>(newSession())
        .applyHouseholdContext(householdId: 'h1', role: 'MEMBER');
    recipeApi = _RecipeApi();
    when(() => recipeApi.getById(any())).thenAnswer((_) async => buildRecipe('r1'));
    Get.put<RecipeCatalogApi>(recipeApi);
    final shoppingApi = _ShoppingApi();
    when(() => shoppingApi.list(any()))
        .thenAnswer((_) async => const <ShoppingItem>[]);
    Get.put<ShoppingApi>(shoppingApi);
  });
  tearDown(Get.reset);

  Future<void> pumpHost(WidgetTester tester) async {
    await tester.pumpWidget(GetMaterialApp(
      theme: AppTheme.light,
      locale: const Locale('vi'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: SizedBox.shrink()),
      getPages: <GetPage<dynamic>>[
        GetPage<void>(name: CookingRoutes.session, page: () => const Text('COOKING')),
      ],
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('món thực đơn → báo thiếu theo lượng đã quy (preview), không đọc công thức gốc',
      (tester) async {
    final api = _PreviewApi(preview);
    Get.put<CookingPreviewApi>(api);
    await pumpHost(tester);

    final future = startCookingWithShoppingCheck('r1', mealPlanDishId: 'dish-1');
    await tester.pumpAndSettle();

    expect(api.calls, <String>['dish-1']);
    verifyNever(() => recipeApi.getById(any()));
    expect(find.text('Kho chưa đủ nguyên liệu'), findsOneWidget);
    expect(find.textContaining('• Trứng gà — 2'), findsOneWidget);
    Get.back<void>();
    await tester.pumpAndSettle();
    await future;
  });

  testWidgets('preview lỗi → vẫn kiểm theo công thức như trước (không chặn nấu)',
      (tester) async {
    Get.put<CookingPreviewApi>(_PreviewApi(NetworkException()));
    await pumpHost(tester);

    await startCookingWithShoppingCheck('r1', mealPlanDishId: 'dish-1');
    await tester.pumpAndSettle();

    verify(() => recipeApi.getById('r1')).called(1);
    expect(find.text('COOKING', skipOffstage: false), findsOneWidget);
  });

  test('màn chi tiết: nguyên liệu + khẩu phần theo số người ăn; dinh dưỡng giữ nguyên', () async {
    Get.put<CookingPreviewApi>(_PreviewApi(preview));
    final store = RecipeDetailStore('r1', recipeApi);
    final base = buildRecipe('r1');

    expect(store.displayOf(base), same(base), reason: 'chưa có preview → công thức gốc');
    await store.loadPreview('dish-1');
    final shown = store.displayOf(base);

    expect(shown.serves, 4);
    expect(shown.ingredients!.single.name, 'Trứng gà');
    expect(shown.ingredients!.single.quantity, 4);
    expect(shown.nutrition, same(base.nutrition));
  });

  test('preview lỗi → màn chi tiết giữ công thức gốc', () async {
    Get.put<CookingPreviewApi>(_PreviewApi(NetworkException()));
    final store = RecipeDetailStore('r1', recipeApi);
    final base = buildRecipe('r1');

    await store.loadPreview('dish-1');

    expect(store.displayOf(base), same(base));
  });
}
