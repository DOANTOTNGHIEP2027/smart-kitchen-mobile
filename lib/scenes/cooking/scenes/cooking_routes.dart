import 'dart:async';
import 'dart:developer' as developer;

import 'package:get/get.dart';

import '../../../data/network/dio_client.dart';
import '../../../data/db/read_cache_dao.dart';
import '../data/cooking_progress_store.dart';
import '../../../routing/route_guards.dart';
import '../../../services/connectivity_service.dart';
import '../../../stores/session_store.dart';
import '../../profile/api/health_api.dart';
import '../../assistant/data/assistant_api.dart';
import '../../assistant/domain/assistant_models.dart';
import '../../assistant/stores/assistant_store.dart';
import '../../mealplan/stores/meal_plan_store.dart';
import '../data/cooking_session_api.dart';
import '../data/meal_log_api.dart';
import '../data/recipe_api.dart';
import '../stores/cooking_session_store.dart';
import '../stores/meal_log_store.dart';
import 'cooking_session_scene.dart';
import 'meal_log_scene.dart';

/// Hằng số route name cho cooking (FE-6 §10, meal-log §11.2).
abstract class CookingRoutes {
  static const String session = '/cooking/session';
  static const String mealLog = '/cooking/meal-log';
}

/// Món thực đơn vừa nấu xong: đánh dấu ngay trong [MealPlanStore] (nút nấu
/// tắt, huy hiệu "đã nấu" hiện) rồi tải lại plan ở nền — không chặn UI.
void markMealPlanDishCooked(String dishId, DateTime cookedAt) {
  if (!Get.isRegistered<MealPlanStore>()) return;
  final store = Get.find<MealPlanStore>()..markDishCooked(dishId, cookedAt);
  unawaited(store.refreshPlan().then<void>((_) {}, onError: (Object error) {
    developer.log('Tải lại thực đơn sau khi nấu lỗi: $error', name: 'Cooking');
  }));
}

class MealLogBinding extends Bindings {
  @override
  void dependencies() {
    // HealthApi đã được đăng ký permanent ở bootstrap.dart — Only lazyPut nếu
    // chưa có (Decision D3: MealLogStore dùng HealthApi trực tiếp, không qua
    // ProfileStore).
    if (!Get.isRegistered<HealthApi>()) {
      Get.put<HealthApi>(HealthApiImpl(Get.find<DioClient>()), permanent: true);
    }
    if (!Get.isRegistered<MealLogApi>()) {
      Get.put<MealLogApi>(MealLogApiImpl(Get.find<DioClient>()),
          permanent: true);
    }
    Get.lazyPut<MealLogStore>(
      () => MealLogStore(
        Get.find<MealLogApi>(),
        Get.find<HealthApi>(),
        Get.find<SessionStore>(),
      ),
      fenix: true,
    );
  }
}

/// Tham số truyền vào `/cooking/session` qua `Get.toNamed(arguments: ...)`.
/// `start` tạo session mới; `resume` lấy session đã có.
sealed class CookingArgs {
  const CookingArgs();
  const factory CookingArgs.start(String recipeId,
      {String? mealPlanDishId, int? servings}) = _CookingStartArgs;
  const factory CookingArgs.resume(String sessionId) = _CookingResumeArgs;
}

class _CookingStartArgs implements CookingArgs {
  const _CookingStartArgs(this.recipeId, {this.mealPlanDishId, this.servings});
  final String recipeId;

  /// Món trong thực đơn đang được nấu (nếu nấu từ thực đơn).
  final String? mealPlanDishId;

  /// W1: số người người dùng đã chọn ở chi tiết món; `null` = server chọn.
  final int? servings;
}

class _CookingResumeArgs implements CookingArgs {
  const _CookingResumeArgs(this.sessionId);
  final String sessionId;
}

class CookingSessionBinding extends Bindings {
  @override
  void dependencies() {
    final args = Get.arguments as CookingArgs;
    if (!Get.isRegistered<CookingProgressCoordinator>()) {
      Get.put<CookingProgressCoordinator>(
        CookingProgressCoordinator(
            DriftCookingProgressStore(Get.find<ReadCacheDao>())),
        permanent: true,
      );
    }
    Get.lazyPut<CookingSessionStore>(
      () {
        final cookingApi = Get.find<CookingSessionApi>();
        final recipeApi = Get.find<RecipeApi>();
        final userId = Get.find<SessionStore>().currentUser?.id;
        if (userId == null) {
          throw StateError('Authenticated user required for cooking');
        }
        final progressStore = Get.find<CookingProgressCoordinator>();
        return switch (args) {
          _CookingStartArgs(
            :final recipeId,
            :final mealPlanDishId,
            :final servings
          ) =>
            CookingSessionStore(
              cookingApi: cookingApi,
              recipeApi: recipeApi,
              progressStore: progressStore,
              userId: userId,
              entryMode: CookingEntryMode.start,
              recipeId: recipeId,
              mealPlanDishId: mealPlanDishId,
              onDishCooked: markMealPlanDishCooked,
              initialServings: servings,
            ),
          _CookingResumeArgs(:final sessionId) => CookingSessionStore(
              cookingApi: cookingApi,
              recipeApi: recipeApi,
              progressStore: progressStore,
              userId: userId,
              entryMode: CookingEntryMode.resume,
              sessionId: sessionId,
            ),
        };
      },
    );
    // Trợ lý bếp ngữ cảnh COOKING (#204, thay #157): sống/chết cùng màn nấu,
    // scene gọi dispose().
    Get.lazyPut<AssistantStore>(() {
      if (!Get.isRegistered<AssistantApi>()) {
        Get.put<AssistantApi>(AssistantApiImpl(Get.find<DioClient>()),
            permanent: true);
      }
      final cooking = Get.find<CookingSessionStore>();
      final session = Get.find<SessionStore>();
      final connectivity = Get.isRegistered<ConnectivityService>()
          ? Get.find<ConnectivityService>()
          : null;
      return AssistantStore(
        api: Get.find<AssistantApi>(),
        contextType: AssistantContextType.cooking,
        contextKey: () => cooking.session?.id,
        currentStep: () => cooking.viewedStepDef?.stepNumber,
        isOnline: () => connectivity?.isOnlineNow ?? true,
        accountScope: () => '${session.currentUser?.id}|${session.householdId}',
      );
    });
  }
}

/// List route + binding, ghép vào AppPages theo quy ước aggregation D2.
final List<GetPage<dynamic>> cookingPages = <GetPage<dynamic>>[
  GetPage<void>(
    name: CookingRoutes.session,
    page: () => const CookingSessionScene(),
    binding: CookingSessionBinding(),
    middlewares: <GetMiddleware>[AuthGuard()],
  ),
  GetPage<void>(
    name: CookingRoutes.mealLog,
    page: () => const MealLogScene(),
    binding: MealLogBinding(),
    middlewares: <GetMiddleware>[AuthGuard()],
  ),
];
