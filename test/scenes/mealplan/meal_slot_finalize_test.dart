import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:mobx/mobx.dart' show runInAction;
import 'package:mocktail/mocktail.dart';
import 'package:smart_kitchen_mobile/constants/app_theme.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/domain/auth/auth_refresh_usecase.dart';
import 'package:smart_kitchen_mobile/l10n/app_localizations.dart';
import 'package:smart_kitchen_mobile/l10n/app_localizations_vi.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/scenes/cooking_routes.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/data/meal_attendance_api.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/data/meal_plan_mapper.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_plan_slot.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_shopping_sync.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_suggestion.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/scenes/meal_slot_editor_scene.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/scenes/weekly_meal_plan_scene.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/stores/meal_plan_store.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/widgets/meal_card.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/stores/shopping_store.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';

import 'fake_meal_plan_api.dart';

class _Attendance extends Mock implements MealAttendanceApi {}

class _ShoppingApi extends Mock implements ShoppingApi {}

class _ShoppingStore extends Mock implements ShoppingStore {}

/// Đi chợ đã khớp — chỉ ghi lại là đã được hỏi.
class _InSyncShopping implements MealShoppingSync {
  bool asked = false;

  /// `true` ⇒ bước đi chợ không xong (như người dùng huỷ / tải lỗi).
  bool abort = false;

  @override
  Future<List<SlotShoppingLine>?> linesOfSlot(
      DateTime slotDate, String mealTime) async {
    asked = true;
    return abort ? null : const <SlotShoppingLine>[];
  }

  @override
  Future<int> addForDish(String dishId, List<IngredientItem> items) async => 0;

  @override
  Future<int> remove(List<String> ids) async => 0;
}

final AppLocalizationsVi _l10n = AppLocalizationsVi();
final DateTime _day = DateTime(2026, 11, 16);

MealPlanDish _dish(
  DishUiStatus status, {
  String id = 'd1',
  String? by,
}) =>
    MealPlanDish(
      id: id,
      slotId: 's',
      sortOrder: 0,
      status: status,
      recipe: const AssignedRecipeSummary(
          recipeId: 'r1', recipeName: 'Canh chua', source: 'MANUAL'),
      assignedByName: by,
    );

MealPlanDto _plan(List<MealPlanDish> dishes) => MealPlanDto(
      id: 'p',
      householdId: 'h',
      weekStart: _day,
      status: 'DRAFT',
      slots: <MealPlanSlot>[
        MealPlanSlot(
            id: 's', slotDate: _day, mealTime: 'LUNCH', dishes: dishes),
      ],
    );

Future<void> _pumpApp(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(GetMaterialApp(
    theme: AppTheme.light,
    locale: const Locale('vi'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    getPages: <GetPage<dynamic>>[
      GetPage<void>(
        name: CookingRoutes.session,
        page: () => const Scaffold(body: Text('cooking-page')),
      ),
    ],
    home: home,
  ));
}

/// Món đã chọn công thức nhưng người chọn chưa bấm "Hoàn thành thêm món" là
/// `SELECTED` — máy khác không được hiện "Đã chốt", nhưng món vẫn nấu được.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    Get.testMode = true;
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    MealPlanStore.clock = () => DateTime(2026, 11, 1);
  });
  tearDown(() {
    MealPlanStore.clock = DateTime.now;
    Get.reset();
  });

  group('mapper', () {
    test('SELECTED ⇒ selected, đọc assignedByName', () {
      final dish = MealPlanMapper.dishFromJson(<String, dynamic>{
        'id': 'd',
        'slotId': 's',
        'sortOrder': 0,
        'status': 'SELECTED',
        'assignedByName': 'An',
        'recipe': <String, dynamic>{
          'recipeId': 'r',
          'recipeName': 'Canh chua',
          'source': 'AI',
        },
      });
      expect(dish.status, DishUiStatus.selected);
      expect(dish.assignedByName, 'An');
    });

    test('CONFIRMED vẫn là confirmed; thiếu assignedByName ⇒ null', () {
      final dish = MealPlanMapper.dishFromJson(<String, dynamic>{
        'id': 'd',
        'slotId': 's',
        'status': 'CONFIRMED',
      });
      expect(dish.status, DishUiStatus.confirmed);
      expect(dish.assignedByName, isNull);
    });
  });

  group('nhãn trạng thái món', () {
    test('đang chọn bởi người khác ⇒ kèm tên', () {
      expect(
          mealDishStatusLabel(_l10n, _dish(DishUiStatus.selected, by: 'An'),
              currentUserName: 'Bình'),
          'Đang chọn (bởi An)');
    });

    test('đang chọn bởi chính mình / không rõ ai ⇒ không kèm tên', () {
      expect(
          mealDishStatusLabel(_l10n, _dish(DishUiStatus.selected, by: 'An'),
              currentUserName: 'An'),
          'Đang chọn');
      expect(mealDishStatusLabel(_l10n, _dish(DishUiStatus.selected)),
          'Đang chọn');
    });

    test('đã chốt vẫn là "Đã chốt"', () {
      expect(
          mealDishStatusLabel(_l10n, _dish(DishUiStatus.confirmed, by: 'An')),
          _l10n.mealPlanStatusConfirmed);
    });

    testWidgets('màn tuần: món người khác đang chọn hiện "Đang chọn (bởi An)"',
        (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final session = SessionStore(TokenStorage(), AuthRefreshUseCase(Dio()));
      runInAction(() => session.householdId = 'h');
      Get.put<SessionStore>(session);
      final api = FakeMealPlanApi()
        ..onGetWeek = (_) async =>
            _plan(<MealPlanDish>[_dish(DishUiStatus.selected, by: 'An')]);
      Get.put<MealPlanStore>(
          MealPlanStore(api: api, suggestionApi: FakeMealSuggestionApi()));
      await _pumpApp(tester, const WeeklyMealPlanScene());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }

      expect(find.text('Đang chọn (bởi An)'), findsOneWidget);
      expect(find.text(_l10n.mealPlanStatusConfirmed), findsNothing);
    });
  });

  group('màn sửa bữa: Hoàn thành thêm món', () {
    Future<(FakeMealPlanApi, _InSyncShopping, MealPlanStore)> pumpEditor(
        WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final shopping = _InSyncShopping();
      Get.put<ShoppingApi>(_ShoppingApi());
      Get.put<ShoppingStore>(_ShoppingStore());
      Get.put<MealShoppingSync>(shopping);
      final api = FakeMealPlanApi()
        ..onGetWeek =
            (_) async => _plan(<MealPlanDish>[_dish(DishUiStatus.selected)]);
      // Không kiểm được dị ứng ⇒ không nhắc, đi thẳng tới chốt + đi chợ.
      api.onRecipeCheck =
          (_, __, ___) async => throw BusinessException('ERR_X', 'x');
      final plans =
          MealPlanStore(api: api, suggestionApi: FakeMealSuggestionApi());
      await plans.loadWeekPlan();
      Get.put<MealPlanStore>(plans);
      final attendance = _Attendance();
      when(() => attendance.get('p', 's'))
          .thenAnswer((_) async => throw NetworkException());
      Get.put<MealAttendanceApi>(attendance);

      await _pumpApp(
        tester,
        const MealSlotEditorScene(
            slotId: 's', mealLabel: 'Bữa trưa', dateLabel: '16/11'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return (api, shopping, plans);
    }

    testWidgets('chỉ chốt SAU khi bước đi chợ xong, áp trạng thái server trả',
        (tester) async {
      final (api, shopping, plans) = await pumpEditor(tester);
      bool? shoppingAskedBeforeFinish;
      api.onFinishSlot = (planId, slotId) async {
        shoppingAskedBeforeFinish = shopping.asked;
        return <MealPlanDish>[_dish(DishUiStatus.confirmed)];
      };

      await tester
          .tap(find.byKey(const ValueKey<String>('slot-finish-adding')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(api.calls, contains('finishSlot:s'));
      expect(shoppingAskedBeforeFinish, isTrue);
      expect(plans.slots['s']!.dishes.single.status, DishUiStatus.confirmed);
    });

    testWidgets('huỷ ở bước đi chợ ⇒ KHÔNG chốt, món vẫn "Đang chọn"',
        (tester) async {
      final (api, shopping, plans) = await pumpEditor(tester);
      shopping.abort = true;

      await tester
          .tap(find.byKey(const ValueKey<String>('slot-finish-adding')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(shopping.asked, isTrue);
      expect(api.calls, isNot(contains('finishSlot:s')));
      expect(plans.slots['s']!.dishes.single.status, DishUiStatus.selected);
    });

    testWidgets('finishSlot lỗi ⇒ vẫn rà đi chợ (không chặn đóng màn)',
        (tester) async {
      final (api, shopping, plans) = await pumpEditor(tester);
      api.onFinishSlot = (_, __) async => throw NetworkException();

      await tester
          .tap(find.byKey(const ValueKey<String>('slot-finish-adding')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(api.calls, contains('finishSlot:s'));
      expect(shopping.asked, isTrue);
      expect(plans.slots['s']!.dishes.single.status, DishUiStatus.selected);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('món đang chọn vẫn nấu được: bấm món ⇒ sheet ⇒ mở màn nấu',
      (tester) async {
    final api = FakeMealPlanApi()
      ..onGetWeek =
          (_) async => _plan(<MealPlanDish>[_dish(DishUiStatus.selected)]);
    final store =
        MealPlanStore(api: api, suggestionApi: FakeMealSuggestionApi());
    await store.loadWeekPlan();
    Get.put<MealPlanStore>(store);
    await _pumpApp(
      tester,
      Scaffold(
        body: MealCard(slot: store.slots['s']!, slotKey: 's', store: store),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Canh chua'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('confirmed-dish-start-cooking')),
        findsOneWidget);

    await tester.tap(find.text(_l10n.mealplanStartCooking));
    await tester.pumpAndSettle();
    expect(find.text('cooking-page'), findsOneWidget);
  });
}
