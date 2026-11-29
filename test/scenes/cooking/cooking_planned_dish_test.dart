import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/data/cooking_progress_store.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/domain/cooking_session.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/domain/cooking_session_result.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/domain/cooking_session_step.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/domain/ingredient_deduction.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/stores/cooking_session_store.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/widgets/dish_cooked_dialog.dart';

import 'cooking_session_store_test.dart' show MemoryProgressStore;
import 'fake_cooking_api.dart';

/// R3 mục 10: nấu từ món thực đơn gửi `mealPlanDishId`; 409 món đã nấu.
void main() {
  late FakeCookingApi cookingApi;

  setUp(() => cookingApi = FakeCookingApi());

  CookingSessionStore store({
    String? dishId,
    void Function(String dishId, DateTime cookedAt)? onDishCooked,
  }) =>
      CookingSessionStore(
        cookingApi: cookingApi,
        recipeApi: FakeRecipeApi()
          ..onGetSteps = (_) async => const <CookingSessionStep>[
                CookingSessionStep(stepNumber: 1, instruction: 'Nấu'),
              ],
        progressStore: CookingProgressCoordinator(MemoryProgressStore()),
        userId: 'u1',
        entryMode: CookingEntryMode.start,
        recipeId: 'r1',
        mealPlanDishId: dishId,
        onDishCooked: onDishCooked,
      );

  CookingSession session(CookingSessionStatusWire status, {DateTime? endedAt}) =>
      CookingSession(
        id: 's1',
        householdId: 'h1',
        recipeId: 'r1',
        recipeName: 'Canh chua',
        startedBy: 'u1',
        status: status,
        totalSteps: 1,
        startedAt: DateTime.utc(2026, 11, 3, 4),
        endedAt: endedAt,
      );

  group('complete → báo món thực đơn đã nấu ngay', () {
    final ended = DateTime.utc(2026, 11, 3, 5);

    setUp(() {
      cookingApi.onStart =
          (_) async => session(CookingSessionStatusWire.inProgress);
      cookingApi.onComplete = (_) async => CookingSessionResult(
              session: session(CookingSessionStatusWire.completed,
                  endedAt: ended),
              deductions: const <IngredientDeduction>[],
            );
    });

    Future<CookingSessionStore> started(CookingSessionStore s) async {
      await s.init();
      return s;
    }

    test('thành công → onDishCooked(dishId, endedAt)', () async {
      final calls = <(String, DateTime)>[];
      final s = await started(store(
          dishId: 'dish-1', onDishCooked: (id, at) => calls.add((id, at))));
      await s.complete();
      expect(s.phase, CookingScreenPhase.completed);
      expect(calls, <(String, DateTime)>[('dish-1', ended)]);
    });

    test('nấu ngoài thực đơn / complete lỗi → không báo', () async {
      final calls = <String>[];
      final free = await started(
          store(onDishCooked: (id, _) => calls.add(id)));
      await free.complete();
      cookingApi.onCompleteError = NetworkException();
      final failing = await started(store(
          dishId: 'dish-2', onDishCooked: (id, _) => calls.add(id)));
      await failing.complete();
      expect(calls, isEmpty);
    });
  });

  test('start gửi kèm mealPlanDishId (null khi nấu ngoài thực đơn)', () async {
    cookingApi.onStartError = NetworkException();
    await store(dishId: 'dish-1').init();
    await store().init();
    expect(cookingApi.startDishIds, <String?>['dish-1', null]);
  });

  test('409 ERR_DISH_ALREADY_COOKED → phase error, không cho thử lại',
      () async {
    cookingApi.onStartError = BusinessException(
        kDishAlreadyCookedCode, 'cooked',
        details: <String, dynamic>{'cookedAt': '2026-11-02T05:00:00Z'});
    final s = store(dishId: 'dish-1');
    await s.init();

    expect(s.phase, CookingScreenPhase.error);
    expect(s.loadError?.code, kDishAlreadyCookedCode);
    expect(s.loadErrorIsRetryable, isFalse);
    expect(cookedAtFromDetails(s.loadError?.details)?.toUtc(),
        DateTime.utc(2026, 11, 2, 5));
  });
}
