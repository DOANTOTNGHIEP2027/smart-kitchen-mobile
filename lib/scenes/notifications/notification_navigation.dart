import 'dart:async';

import 'package:get/get.dart';

import '../../data/notification/notification_routing.dart';
import '../../routing/app_routes.dart';
import '../inventory/stores/inventory_store.dart';
import '../mealplan/stores/meal_plan_store.dart';
import '../shell/app_shell_store.dart';
import 'notifications_routes.dart';

/// Vị trí tab của shell (`AppShellScene`) cho các target là TAB — Kho, Thực
/// đơn, Đi chợ nằm trong IndexedStack, không phải route riêng. Target khác →
/// `null` (đi bằng route).
int? shellTabFor(NotificationTarget target) => switch (target) {
      NotificationTarget.inventory => 1,
      NotificationTarget.mealPlan || NotificationTarget.attendanceInvite => 2,
      NotificationTarget.shopping || NotificationTarget.purchaseConflict => 3,
      NotificationTarget.household || NotificationTarget.notifications => null,
    };

/// Mở đích của 1 thông báo (tap push hoặc tap trong hộp thư).
///
/// Target là tab của shell: pop về gốc shell rồi đổi tab — `Get.toNamed` sẽ
/// đẩy thêm 1 bản màn đó chồng lên shell. Kho: bật bộ lọc theo thông báo
/// (sắp hết hạn / sắp hết); Thực đơn có `targetDate`: mở đúng tuần + ngày.
/// Shell chưa lên (không có [AppShellStore]) thì đi bằng route như cũ.
///
/// [type] cho bản ghi hộp thư (`data` không mang `type`).
void openNotificationTarget(
  NotificationTarget target, {
  Map<String, dynamic>? data,
  String? type,
}) {
  final tab = shellTabFor(target);
  if (tab == null || !Get.isRegistered<AppShellStore>()) {
    Get.toNamed<void>(NotificationsRoutes.routeFor(target));
    return;
  }
  Get.until((route) =>
      route.isFirst || route.settings.name == AppRoutes.shellRoot);
  Get.find<AppShellStore>().selectTab(tab);
  switch (target) {
    case NotificationTarget.inventory:
      final filter = inventoryFilterOf(data, type: type);
      if (filter != null && Get.isRegistered<InventoryStore>()) {
        Get.find<InventoryStore>().setStatusFilter(switch (filter) {
          NotificationInventoryFilter.expiring =>
            InventoryStatusFilter.expiring,
          NotificationInventoryFilter.lowStock =>
            InventoryStatusFilter.lowStock,
        });
      }
    case NotificationTarget.mealPlan:
    case NotificationTarget.attendanceInvite:
      final date = targetDateOf(data);
      if (date != null && Get.isRegistered<MealPlanStore>()) {
        unawaited(Get.find<MealPlanStore>().focusDay(date));
      }
    case NotificationTarget.shopping:
    case NotificationTarget.purchaseConflict:
    case NotificationTarget.household:
    case NotificationTarget.notifications:
      break;
  }
}
