import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/network/dio_client.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/data/meal_attendance_api.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/data/meal_composition_api.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/data/meal_plan_api.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/data/meal_suggestion_api.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/scenes/meal_plan_routes.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/stores/meal_composition_store.dart';

import 'fake_meal_plan_api.dart';
import 'meal_composition_store_test.dart' show FakeCompositionApi;

class _Attendance extends Mock implements MealAttendanceApi {}

/// Lựa chọn "AI ghép cả bữa" chỉ hiện khi `MealCompositionStore` còn đăng ký.
/// Store tạo lần đầu trong màn sửa bữa → GetX gắn vào route đó và `delete`
/// khi đóng màn. Phải còn factory để lần mở sau vẫn có lựa chọn này.
void main() {
  setUp(() {
    Get.testMode = true;
    Get.put<MealPlanApi>(FakeMealPlanApi());
    Get.put<MealSuggestionApi>(FakeMealSuggestionApi());
    Get.put<MealAttendanceApi>(_Attendance());
  });
  tearDown(Get.reset);

  test('đóng màn sửa bữa (GetX delete store) → store vẫn đăng ký, tạo lại được',
      () {
    Get.put<MealCompositionApi>(FakeCompositionApi());
    WeeklyMealPlanBinding().dependencies();
    final first = Get.find<MealCompositionStore>();

    // Mô phỏng RouterReportManager dọn dependency của route vừa đóng.
    Get.delete<MealCompositionStore>();

    expect(Get.isRegistered<MealCompositionStore>(), isTrue);
    expect(Get.find<MealCompositionStore>(), isNot(same(first)));
  });

  test(
      'API do binding lazyPut cũng bị dọn cùng route → store tạo lại vẫn tìm '
      'được API (không "MealCompositionApi not found")', () {
    Get.put<DioClient>(DioClient.build(tokenStorage: TokenStorage()));
    WeeklyMealPlanBinding().dependencies();
    Get.find<MealCompositionStore>();

    // Cả API lẫn store đều được tạo lần đầu trong màn sửa bữa → bị dọn cùng.
    Get.delete<MealCompositionStore>();
    Get.delete<MealCompositionApi>();

    expect(Get.isRegistered<MealCompositionApi>(), isTrue);
    expect(Get.find<MealCompositionStore>, returnsNormally);
  });
}
