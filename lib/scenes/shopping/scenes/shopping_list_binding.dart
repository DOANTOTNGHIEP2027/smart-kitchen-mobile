import 'package:get/get.dart';

import '../../../data/db/app_database.dart';
import '../../../data/db/read_cache_dao.dart';
import '../../../data/network/dio_client.dart';
import '../../../domain/shared/ingredient_category_resolver.dart';
import '../../../services/connectivity_service.dart';
import '../../../stores/session_store.dart';
import '../../../stores/realtime_store.dart';
import '../../mealplan/domain/meal_shopping_sync.dart';
import '../../mealplan/domain/shopping_list_sink.dart';
import '../../profile/api/family_api.dart';
import '../../profile/api/health_api.dart';
import '../../profile/stores/family_store.dart';
import '../../inventory/data/inventory_dao.dart';
import '../domain/shopping_list_sink_impl.dart';
import '../data/shopping_api.dart';
import '../data/shopping_conflict_api.dart';
import '../data/shopping_dao.dart';
import '../stores/shopping_store.dart';

class ShoppingListBinding extends Bindings {
  @override
  void dependencies() {
    if (!Get.isRegistered<ShoppingApi>()) Get.put<ShoppingApi>(ShoppingApiImpl(Get.find()), permanent: true);
    // #134 — roster cho tên người được giao. `fenix` để sống qua điều hướng;
    // bản của FamilyBinding cũng có `fenix` (B1, §9.6).
    Get.lazyPut<FamilyStore>(
      () => FamilyStore(Get.find<FamilyApi>(), Get.find<HealthApi>(), Get.find<ReadCacheDao>(), Get.find<SessionStore>()),
      fenix: true,
    );
    if (!Get.isRegistered<ShoppingStore>()) {
      Get.put<ShoppingStore>(
        ShoppingStore(
          dao: ShoppingDao(Get.find<AppDatabase>()),
          api: Get.find<ShoppingApi>(),
          connectivity: Get.find<ConnectivityService>(),
          session: Get.find<SessionStore>(),
          onRosterStale: () {
            if (Get.isRegistered<FamilyStore>()) Get.find<FamilyStore>().loadRoster();
          },
          // Demo/test không đăng ký DioClient → không báo xung đột mua (chỉ mất giá như cũ).
          conflictApi: Get.isRegistered<DioClient>() ? ShoppingConflictApi(Get.find<DioClient>()) : null,
        ),
        permanent: true,
      );
    }
    if (!Get.isRegistered<ShoppingListSink>()) {
      Get.put<ShoppingListSink>(
        ShoppingListSinkImpl(Get.find<ShoppingStore>(),
            readCategoryHints: _readCategoryHints),
        permanent: true,
      );
    }
    if (!Get.isRegistered<MealShoppingSync>()) {
      Get.put<MealShoppingSync>(
        MealShoppingSyncImpl(Get.find<ShoppingStore>(),
            readCategoryHints: _readCategoryHints),
        permanent: true,
      );
    }
    if (Get.isRegistered<RealtimeStore>() && !Get.isRegistered<_ShoppingWsWire>()) {
      Get.put<_ShoppingWsWire>(const _ShoppingWsWire(), permanent: true);
      final realtime = Get.find<RealtimeStore>();
      // Event `/shopping` mang eventType `SHOPPING_ITEM_*` (RealtimeService bọc
      // payload phẳng với tiền tố nguồn).
      realtime.events.listen((event) {
        if (event.eventType.toLowerCase().contains('shopping')) {
          Get.find<ShoppingStore>().sync();
        }
      });
      // Kết nối lại / quay lại app: event lúc rớt mạng đã mất → tải lại.
      realtime.resync.listen((_) => Get.find<ShoppingStore>().sync());
    }
  }
}

/// Đọc danh mục đã lưu trên máy theo nhà hiện tại, không cần mở tab Kho.
Future<Iterable<IngredientCategoryHint>> _readCategoryHints() async {
  final householdId = Get.find<SessionStore>().householdId;
  if (householdId == null) return const [];
  final items = await InventoryDao(Get.find<AppDatabase>())
      .watchAllItems(householdId).first;
  final shopping = await ShoppingDao(Get.find<AppDatabase>()).getAll(householdId);
  return [
    for (final item in items) (name: item.name, category: item.category),
    for (final item in shopping) (name: item.name, category: item.category),
  ];
}

class _ShoppingWsWire { const _ShoppingWsWire(); }
