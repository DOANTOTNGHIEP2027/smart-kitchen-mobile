import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:smart_kitchen_mobile/constants/app_theme.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/l10n/app_localizations.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/data/meal_attendance_api.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_plan_slot.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_shopping_sync.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_suggestion.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/recipe_check.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/scenes/meal_slot_editor_scene.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/stores/meal_plan_store.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/stores/shopping_store.dart';

import 'fake_meal_plan_api.dart';

class _Attendance extends Mock implements MealAttendanceApi {}

class _ShoppingApi extends Mock implements ShoppingApi {}

class _ShoppingStore extends Mock implements ShoppingStore {}

/// Đi chợ đã khớp — chỉ ghi lại là đã được hỏi.
class _InSyncShopping implements MealShoppingSync {
  bool asked = false;

  @override
  Future<List<SlotShoppingLine>?> linesOfSlot(
      DateTime slotDate, String mealTime) async {
    asked = true;
    return const <SlotShoppingLine>[];
  }

  @override
  Future<int> addForDish(String dishId, List<IngredientItem> items) async => 0;

  @override
  Future<int> remove(List<String> ids) async => 0;
}

RecipeCheckResult _check(String recipeId, {String? vote}) => RecipeCheckResult(
      recipeId: recipeId,
      allergenVerified: false,
      missingIngredients: const [],
      allergenConflicts: <RecipeAllergenConflict>[
        if (vote != null)
          RecipeAllergenConflict(
            personType: 'MEMBER',
            name: 'An',
            attendance: vote,
            allergens: const <RecipeCheckAllergen>[
              RecipeCheckAllergen(id: '2', name: 'Tôm'),
            ],
          ),
      ],
    );

/// Bấm "Hoàn thành thêm món": món chạm dị ứng của người đã vote "không ăn" ⇒
/// nhắc 1 lần trước khi rà Đi chợ; Huỷ ⇒ dừng, ở lại màn.
void main() {
  setUp(() => MealPlanStore.clock = () => DateTime(2026, 11, 1));
  tearDown(() => MealPlanStore.clock = DateTime.now);

  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.reset);

  Future<FakeMealPlanApi> pumpEditor(
    WidgetTester tester,
    RecipeCheckResult Function(String recipeId) onCheck,
  ) async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final planApi = FakeMealPlanApi()
      ..onGetWeek = (_) async => MealPlanDto(
            id: 'p',
            householdId: 'h',
            weekStart: DateTime(2026, 11, 16),
            status: 'DRAFT',
            slots: <MealPlanSlot>[
              MealPlanSlot(
                id: 's',
                slotDate: DateTime(2026, 11, 16),
                mealTime: 'LUNCH',
                dishes: <MealPlanDish>[
                  for (final (i, name)
                      in <String>['Canh tôm', 'Cơm trắng'].indexed)
                    MealPlanDish(
                      id: 'd$i',
                      slotId: 's',
                      sortOrder: i + 1,
                      status: DishUiStatus.suggested,
                      recipe: AssignedRecipeSummary(
                          recipeId: 'r$i', recipeName: name, source: 'MANUAL'),
                    ),
                ],
              ),
            ],
          );
    planApi.onRecipeCheck = (_, __, recipeId) async => onCheck(recipeId);
    final plans =
        MealPlanStore(api: planApi, suggestionApi: FakeMealSuggestionApi());
    await plans.loadWeekPlan();
    Get.put<MealPlanStore>(plans);
    final attendance = _Attendance();
    when(() => attendance.get('p', 's'))
        .thenAnswer((_) async => throw NetworkException());
    Get.put<MealAttendanceApi>(attendance);

    await tester.pumpWidget(GetMaterialApp(
      theme: AppTheme.light,
      locale: const Locale('vi'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const MealSlotEditorScene(
          slotId: 's', mealLabel: 'Bữa trưa', dateLabel: '16/11'),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return planApi;
  }

  testWidgets('món chạm dị ứng người vote không ăn → nhắc; Huỷ thì dừng',
      (tester) async {
    final api = await pumpEditor(
      tester,
      (id) => _check(id, vote: id == 'r0' ? 'NOT_ATTENDING' : null),
    );

    await tester.tap(find.byKey(const ValueKey<String>('slot-finish-adding')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Lưu ý dị ứng'), findsOneWidget);
    expect(find.textContaining('• Canh tôm — dị ứng của An'), findsOneWidget);
    expect(find.textContaining('Cơm trắng'),
        findsOneWidget); // thẻ món, không trong dialog
    expect(api.calls.where((c) => c.startsWith('recipeCheck')).length, 2);

    await tester.tap(find.text('Huỷ'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Lưu ý dị ứng'), findsNothing);
    expect(find.text('Cập nhật danh sách đi chợ'), findsNothing);
  });

  testWidgets('người dị ứng vẫn ăn (ATTENDING) → không nhắc kiểu vắng',
      (tester) async {
    final shopping = _InSyncShopping();
    Get.put<ShoppingApi>(_ShoppingApi());
    Get.put<ShoppingStore>(_ShoppingStore());
    Get.put<MealShoppingSync>(shopping);
    await pumpEditor(tester, (id) => _check(id, vote: 'ATTENDING'));

    await tester.tap(find.byKey(const ValueKey<String>('slot-finish-adding')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Lưu ý dị ứng'), findsNothing);
    // Không nhắc ⇒ đi thẳng sang rà Đi chợ.
    expect(shopping.asked, isTrue);
  });
}
