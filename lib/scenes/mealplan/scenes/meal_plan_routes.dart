import 'package:get/get.dart';

import '../../../routing/route_guards.dart';
import '../data/meal_plan_api.dart';
import '../data/meal_composition_api.dart';
import '../stores/meal_composition_store.dart';
import '../../../data/network/dio_client.dart';
import '../../../app/env_config.dart';
import '../../../stores/session_store.dart';
import '../data/meal_attendance_api.dart';
import '../data/meal_suggestion_api.dart';
import '../stores/meal_plan_store.dart';
import 'meal_suggestion_detail_scene.dart';

import 'weekly_meal_plan_scene.dart';

abstract class MealPlanRoutes {
  static const String weekly = '/meal-plan';
  static const String detail = '/meal-plan/slot/:slotId/dish/:dishId/detail';

  static String detailOf(String slotId, String dishId) =>
      '/meal-plan/slot/$slotId/dish/$dishId/detail';
}

class WeeklyMealPlanBinding extends Bindings {
  @override
  void dependencies() {
    if (!Get.isRegistered<MealCompositionApi>()) {
      // `fenix: true` cùng lý do với MealCompositionStore bên dưới: API được
      // tạo lần đầu trong màn sửa bữa nên bị xoá khi đóng màn; store tạo lại
      // sẽ `Get.find` API → "MealCompositionApi not found".
      Get.lazyPut<MealCompositionApi>(
        () => MealCompositionApi(Get.find<DioClient>()),
        fenix: true,
      );
    }
    // D7 — MealPlanStore dùng `Get.put`, sống theo route `/meal-plan` còn
    // trong nav stack. VoteSessionBinding/MealSuggestionDetailBinding lấy cùng
    // instance này qua `Get.find<MealPlanStore>()`.
    if (!Get.isRegistered<MealPlanStore>()) {
      Get.put<MealPlanStore>(
        MealPlanStore(
          api: Get.find<MealPlanApi>(),
          suggestionApi: Get.find<MealSuggestionApi>(),
          attendanceApi: Get.find<MealAttendanceApi>(),
          session: Get.isRegistered<SessionStore>()
              ? Get.find<SessionStore>()
              : null,
        ),
        permanent: false,
      );
      if (EnvConfig.automaticMealComposition) {
        // #201: cờ bật mặc định → tạo lười, chỉ khi editor bữa cần tới
        // (tránh kéo DioClient/MealCompositionApi lúc dựng shell).
        // `fenix: true`: store được tạo lần đầu trong màn sửa bữa nên GetX
        // gắn nó vào route đó và xoá khi đóng màn; thiếu fenix thì xoá luôn
        // factory → lần sau `isRegistered` = false, lựa chọn "AI ghép cả bữa"
        // biến mất.
        Get.lazyPut<MealCompositionStore>(
          () => MealCompositionStore(
            Get.find<MealCompositionApi>(),
            Get.find<MealPlanStore>(),
          ),
          fenix: true,
        );
      }
    }
  }
}

class MealSuggestionDetailBinding extends Bindings {
  @override
  void dependencies() {
    // SuggestionStore tự tạo trong initState.
  }
}

final List<GetPage<dynamic>> mealPlanPages = <GetPage<dynamic>>[
  GetPage<void>(
    name: MealPlanRoutes.weekly,
    page: () => const WeeklyMealPlanScene(),
    binding: WeeklyMealPlanBinding(),
    middlewares: <GetMiddleware>[AuthGuard()],
  ),
  GetPage<void>(
    name: MealPlanRoutes.detail,
    page: () => const MealSuggestionDetailScene(),
    binding: MealSuggestionDetailBinding(),
    middlewares: <GetMiddleware>[AuthGuard()],
  ),
];
