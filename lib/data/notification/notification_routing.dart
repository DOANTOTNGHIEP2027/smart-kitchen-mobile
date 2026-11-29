import 'dart:developer' as developer;

/// Màn đích khi tap thông báo (fcm-notification-flow.md §5).
///
/// Allow-list compile-time: KHÔNG bao giờ `Get.toNamed` chuỗi lấy từ payload
/// (inventory-management.md §20.3(d), Guard 2).
enum NotificationTarget {
  inventory,
  mealPlan,

  /// Mời vote tham gia các bữa ngày mai (batch 20:00) — mở popup vote, không
  /// phải một route; cần `planId` + `targetDate` trong data.
  attendanceInvite,
  shopping,

  /// Tick "đã mua" lúc offline bị mất (người khác mua trước / món đã bị xoá) —
  /// mở popup "đã lỡ mua / chưa mua", không phải một route.
  purchaseConflict,
  household,
  notifications,
}

/// Xung đột mua offline (BE `ShoppingPurchaseConflictService`).
const String _purchaseConflictType = 'SHOPPING_PURCHASE_CONFLICT';

const Set<String> _shoppingTypes = <String>{
  'SHOPPING_REMINDER',
  'SHOPPING_ASSIGNED_REMINDER',
  'SHOPPING_ASSIGNED',
  // Người mua sau báo "cũng đã mua" (xung đột mua offline).
  'SHOPPING_EXTRA_PURCHASE',
};

/// Mời vote tham gia bữa ngày mai (batch 20:00). Push cũ (nhắc trước bữa 2h)
/// không có `targetDate` → chỉ mở tab tuần.
const String _attendanceInviteType = 'MEAL_ATTENDANCE_REMINDER';

/// Báo về thực đơn (AI không gợi ý được món / người vắng có dị ứng) → mở tab
/// thực đơn tuần, không rơi về hộp thư.
const Set<String> _mealPlanTypes = <String>{
  'MEAL_SUGGESTION_EMPTY',
  'MEAL_ABSENT_ALLERGEN',
};

/// Bộ lọc tab Kho mà thông báo yêu cầu bật (`?filter=` của deep link).
enum NotificationInventoryFilter { expiring, lowStock }

/// Deep link đã parse: đích + `filter` (nếu có, đã chuẩn hoá chữ thường).
typedef NotificationDeepLink = ({NotificationTarget target, String? filter});

/// Map `data` FCM → [NotificationTarget]. Thứ tự: `deepLink` → `type` →
/// fallback `/notifications` (log WARN).
NotificationTarget resolveNotificationTarget(Map<String, dynamic> data) {
  final fromLink = targetForDeepLink(data['deepLink']?.toString());
  if (fromLink != null) return fromLink;
  final type = data['type']?.toString() ?? '';
  if (type.startsWith('INVENTORY_')) return NotificationTarget.inventory;
  if (type == _purchaseConflictType) return NotificationTarget.purchaseConflict;
  if (_shoppingTypes.contains(type)) return NotificationTarget.shopping;
  if (_mealPlanTypes.contains(type)) return NotificationTarget.mealPlan;
  if (type == _attendanceInviteType) {
    return attendanceInviteOf(data) == null
        ? NotificationTarget.mealPlan
        : NotificationTarget.attendanceInvite;
  }
  // JOINED / LEFT / REMOVED / ROLE_CHANGED → màn thành viên gia đình.
  if (type.startsWith('HOUSEHOLD_MEMBER_')) return NotificationTarget.household;
  developer.log('Unknown notification type: "$type"', name: 'FCM');
  return NotificationTarget.notifications;
}

/// Đích của popup vote: plan + ngày của các bữa cần vote.
typedef AttendanceInvite = ({String planId, DateTime date});

/// Đọc `planId` + `targetDate` (yyyy-MM-dd) từ data; thiếu/sai → `null`.
AttendanceInvite? attendanceInviteOf(Map<String, dynamic>? data) {
  final planId = data?['planId']?.toString() ?? '';
  final date = DateTime.tryParse(data?['targetDate']?.toString() ?? '');
  if (planId.isEmpty || date == null) return null;
  return (planId: planId, date: DateTime(date.year, date.month, date.day));
}

/// `smartkitchen://meal-plan` / `smartkitchen://inventory` → target; còn lại
/// `null` (caller tự quyết fallback).
NotificationTarget? targetForDeepLink(String? value) =>
    parseNotificationDeepLink(value)?.target;

/// Như [targetForDeepLink] nhưng giữ cả query `filter`
/// (`smartkitchen://inventory?filter=expiring|low-stock`).
NotificationDeepLink? parseNotificationDeepLink(String? value) {
  final uri = value == null ? null : Uri.tryParse(value);
  if (uri == null || uri.scheme != 'smartkitchen') return null;
  final target = switch (uri.host) {
    'meal-plan' => NotificationTarget.mealPlan,
    'inventory' => NotificationTarget.inventory,
    _ => null,
  };
  if (target == null) return null;
  final filter = uri.queryParameters['filter']?.trim().toLowerCase();
  return (target: target, filter: filter == null || filter.isEmpty ? null : filter);
}

/// Bộ lọc Kho cần bật khi mở thông báo: `filter` của deep link trước, không
/// có thì suy từ `type` (truyền [type] khi `data` không mang `type`, vd. bản
/// ghi hộp thư). Không phải thông báo Kho / filter lạ → `null`.
NotificationInventoryFilter? inventoryFilterOf(
  Map<String, dynamic>? data, {
  String? type,
}) {
  final link = parseNotificationDeepLink(data?['deepLink']?.toString());
  if (link != null) {
    if (link.target != NotificationTarget.inventory) return null;
    final fromLink = switch (link.filter?.replaceAll('_', '-')) {
      'expiring' => NotificationInventoryFilter.expiring,
      'low-stock' || 'lowstock' => NotificationInventoryFilter.lowStock,
      _ => null,
    };
    if (fromLink != null) return fromLink;
  }
  return switch (type ?? data?['type']?.toString()) {
    'INVENTORY_EXPIRY_ALERT' => NotificationInventoryFilter.expiring,
    'INVENTORY_LOW_STOCK_ALERT' => NotificationInventoryFilter.lowStock,
    _ => null,
  };
}

/// Ngày `targetDate` (yyyy-MM-dd) trong data, nếu có — để mở đúng tuần/ngày.
DateTime? targetDateOf(Map<String, dynamic>? data) {
  final date = DateTime.tryParse(data?['targetDate']?.toString() ?? '');
  return date == null ? null : DateTime(date.year, date.month, date.day);
}
