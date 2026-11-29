import 'package:flutter_test/flutter_test.dart';
import 'package:mobx/mobx.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_plan_slot.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/stores/meal_plan_store.dart';

import 'fake_meal_plan_api.dart';

MealPlanDto _plan({DateTime? cookedAt, DateTime? weekStart}) => MealPlanDto(
      id: 'p',
      householdId: 'h',
      weekStart: weekStart ?? DateTime(2026, 11, 2),
      status: 'DRAFT',
      slots: <MealPlanSlot>[
        MealPlanSlot(
          id: 'slot',
          slotDate: DateTime(2026, 11, 3),
          mealTime: 'LUNCH',
          dishes: <MealPlanDish>[
            MealPlanDish(
              id: 'dish-1',
              slotId: 'slot',
              sortOrder: 0,
              status: DishUiStatus.confirmed,
              cookedAt: cookedAt,
            ),
          ],
        ),
      ],
    );

void main() {
  setUp(() => MealPlanStore.clock = () => DateTime(2026, 11, 1));
  tearDown(() => MealPlanStore.clock = DateTime.now);

  test('markDishCooked: món hiện đã nấu ngay, không chờ tải lại', () async {
    final api = FakeMealPlanApi()..onGetWeek = (_) async => _plan();
    final store =
        MealPlanStore(api: api, suggestionApi: FakeMealSuggestionApi());
    await store.loadWeekPlan();
    final seen = <bool>[];
    final dispose = autorun((_) =>
        seen.add(store.slots['slot']!.dishes.single.isCooked));
    addTearDown(dispose.call);

    final at = DateTime.utc(2026, 11, 3, 5);
    store.markDishCooked('dish-1', at);

    expect(store.slots['slot']!.dishes.single.cookedAt, at);
    expect(store.cookedAtOf('dish-1'), at);
    expect(seen, <bool>[false, true], reason: 'Observer thấy đổi ngay');
  });

  test('markDishCooked giữ cookedAt server; món ngoài tuần vẫn tra được',
      () async {
    final server = DateTime.utc(2026, 11, 3, 4);
    final api = FakeMealPlanApi()
      ..onGetWeek = (_) async => _plan(cookedAt: server);
    final store =
        MealPlanStore(api: api, suggestionApi: FakeMealSuggestionApi());
    await store.loadWeekPlan();

    store.markDishCooked('dish-1', DateTime.utc(2026, 11, 3, 9));
    expect(store.cookedAtOf('dish-1'), server);

    final other = DateTime.utc(2026, 11, 20);
    store.markDishCooked('home-dish', other);
    expect(store.cookedAtOf('home-dish'), other);
    expect(store.cookedAtOf('unknown'), isNull);
  });

  test('refreshPlan trả snapshot chưa kịp có cookedAt → cookedAtOf vẫn '
      'biết món đã nấu', () async {
    final api = FakeMealPlanApi()..onGetWeek = (_) async => _plan();
    api.onGetById = (_) async => _plan();
    final store =
        MealPlanStore(api: api, suggestionApi: FakeMealSuggestionApi());
    await store.loadWeekPlan();
    final at = DateTime.utc(2026, 11, 3, 5);
    store.markDishCooked('dish-1', at);
    await store.refreshPlan();
    expect(store.cookedAtOf('dish-1'), at);
  });

  test('focusDay: tải đúng tuần chứa ngày + tăng focusTick', () async {
    final weeks = <DateTime>[];
    final api = FakeMealPlanApi()
      ..onGetWeek = (week) async {
        weeks.add(week);
        return _plan(weekStart: week);
      };
    final store =
        MealPlanStore(api: api, suggestionApi: FakeMealSuggestionApi());
    await store.loadWeekPlan();
    final tick = store.focusTick;

    await store.focusDay(DateTime(2026, 11, 12));

    expect(store.focusDate, DateTime(2026, 11, 12));
    expect(store.focusTick, tick + 1);
    expect(weeks.last, DateTime(2026, 11, 9));
  });
}
