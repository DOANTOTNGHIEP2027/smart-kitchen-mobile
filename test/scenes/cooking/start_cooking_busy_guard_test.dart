import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:smart_kitchen_mobile/constants/app_theme.dart';
import 'package:smart_kitchen_mobile/data/realtime/ws_event_envelope.dart';
import 'package:smart_kitchen_mobile/domain/auth/user_summary.dart';
import 'package:smart_kitchen_mobile/l10n/app_localizations.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/scenes/cooking_routes.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/widgets/dish_cooked_dialog.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/widgets/start_cooking_guard.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_plan_slot.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/scenes/weekly_meal_plan_scene.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/widgets/meal_card.dart';
import 'package:smart_kitchen_mobile/scenes/recipe/data/recipe_catalog_api.dart';
import 'package:smart_kitchen_mobile/scenes/recipe/domain/recipe.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_item.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';

import '../../data/notification/notification_fakes.dart';
import '../recipe/fake_recipe_catalog_api.dart' show buildRecipe;

/// Chống bấm lặp "Bắt đầu nấu": đang trong luồng (popup / kiểm tra đi chợ)
/// thì lần bấm sau bị bỏ qua và nút tắt.
class _RecipeApi extends Mock implements RecipeCatalogApi {}

class _ShoppingApi extends Mock implements ShoppingApi {}

void main() {
  // Tạo TRONG thân testWidgets: Completer tạo ở setUp thuộc zone thật nên
  // hoàn tất không chạy được dưới fake async của testWidgets.
  late Completer<Recipe> recipe;

  setUp(() {
    // Có householdId → guard đọc công thức + đi chợ trước khi vào nấu.
    Get.put<SessionStore>(newSession())
        .applyHouseholdContext(householdId: 'h1', role: 'MEMBER');
    final recipeApi = _RecipeApi();
    when(() => recipeApi.getById(any())).thenAnswer((_) => recipe.future);
    Get.put<RecipeCatalogApi>(recipeApi);
    final shoppingApi = _ShoppingApi();
    when(() => shoppingApi.list(any()))
        .thenAnswer((_) async => const <ShoppingItem>[]);
    Get.put<ShoppingApi>(shoppingApi);
  });

  tearDown(Get.reset);

  Future<void> pumpHost(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(GetMaterialApp(
      theme: AppTheme.light,
      locale: const Locale('vi'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
      getPages: <GetPage<dynamic>>[
        GetPage<void>(
            name: CookingRoutes.session, page: () => const Text('COOKING')),
      ],
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('bấm 2 lần trong lúc đang kiểm tra → chỉ mở 1 màn nấu',
      (tester) async {
    recipe = Completer<Recipe>();
    await pumpHost(tester, const SizedBox.shrink());

    final first = startCookingWithShoppingCheck('r1');
    final second = startCookingWithShoppingCheck('r1');
    var secondDone = false;
    unawaited(second.then((_) => secondDone = true));
    await tester.pump();
    expect(isStartingCooking, isTrue);
    expect(secondDone, isTrue, reason: 'lần 2 bị bỏ qua, không chờ kiểm tra');

    recipe.complete(buildRecipe('r1'));
    await tester.pumpAndSettle();
    unawaited(first);

    expect(isStartingCooking, isFalse);
    expect(find.text('COOKING', skipOffstage: false), findsOneWidget);
  });

  testWidgets('món đã nấu: popup không giữ cờ bận (popup bị gỡ không khoá nút)',
      (tester) async {
    await pumpHost(tester, const SizedBox.shrink());
    unawaited(startCookingWithShoppingCheck('r1',
        cookedAt: DateTime(2026, 11, 3, 12)));
    await tester.pumpAndSettle();
    expect(find.byType(DishCookedDialog), findsOneWidget);
    expect(isStartingCooking, isFalse);
    Get.back<void>();
    await tester.pumpAndSettle();
  });

  testWidgets('ConfirmedDishSheet: nút "Bắt đầu nấu" tắt khi đang kiểm tra',
      (tester) async {
    const dish = MealPlanDish(
      id: 'd1',
      slotId: 's1',
      sortOrder: 0,
      status: DishUiStatus.confirmed,
      recipe: AssignedRecipeSummary(
          recipeId: 'r1', recipeName: 'Canh chua', source: 'MANUAL'),
    );
    await pumpHost(
        tester, ConfirmedDishSheet(dish: dish, onRemove: () async {}));
    ButtonStyleButton button() => tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('confirmed-dish-start-cooking')));
    expect(button().onPressed, isNotNull);

    recipe = Completer<Recipe>();
    final flow = startCookingWithShoppingCheck('r1');
    await tester.pump();
    expect(button().onPressed, isNull);

    recipe.complete(buildRecipe('r1'));
    await tester.pumpAndSettle();
    unawaited(flow);
    Get.back<void>(); // đóng màn nấu giả
    await tester.pumpAndSettle();
    expect(button().onPressed, isNotNull);
  });

  test('isOwnMealPlanEvent: triggeredBy = mình → bỏ qua; người khác → không',
      () async {
    final session = Get.find<SessionStore>();
    session.currentUser = const UserSummary(id: 'u1', fullName: 'An');
    WsEventEnvelope event(String? by) => WsEventEnvelope(
          eventId: 'e',
          eventType: 'MEALPLAN_DINERS_CHANGED',
          householdId: 'h1',
          occurredAt: DateTime.utc(2026),
          data: <String, dynamic>{'type': 'diners_changed', 'triggeredBy': by},
        );
    expect(isOwnMealPlanEvent(event('u1')), isTrue);
    expect(isOwnMealPlanEvent(event('u2')), isFalse);
    expect(isOwnMealPlanEvent(event(null)), isFalse);
  });
}
