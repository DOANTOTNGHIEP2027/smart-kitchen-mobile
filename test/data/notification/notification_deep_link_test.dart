import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/data/notification/notification_routing.dart';

void main() {
  group('parseNotificationDeepLink', () {
    test('giữ query filter (chuẩn hoá chữ thường) cùng target', () {
      expect(parseNotificationDeepLink('smartkitchen://inventory?filter=expiring'),
          (target: NotificationTarget.inventory, filter: 'expiring'));
      expect(parseNotificationDeepLink('smartkitchen://inventory?filter=LOW-STOCK'),
          (target: NotificationTarget.inventory, filter: 'low-stock'));
      expect(parseNotificationDeepLink('smartkitchen://meal-plan'),
          (target: NotificationTarget.mealPlan, filter: null));
      expect(parseNotificationDeepLink('https://evil/inventory?filter=expiring'), isNull);
      expect(parseNotificationDeepLink('smartkitchen://unknown?filter=x'), isNull);
      expect(parseNotificationDeepLink(null), isNull);
    });
  });

  group('inventoryFilterOf', () {
    test('deepLink filter=expiring|low-stock → bộ lọc Kho', () {
      expect(
          inventoryFilterOf(<String, dynamic>{
            'deepLink': 'smartkitchen://inventory?filter=expiring',
          }),
          NotificationInventoryFilter.expiring);
      expect(
          inventoryFilterOf(<String, dynamic>{
            'deepLink': 'smartkitchen://inventory?filter=low-stock',
          }),
          NotificationInventoryFilter.lowStock);
    });

    test('không có filter → suy từ type (cả type truyền riêng cho hộp thư)', () {
      expect(inventoryFilterOf(<String, dynamic>{'type': 'INVENTORY_EXPIRY_ALERT'}),
          NotificationInventoryFilter.expiring);
      expect(inventoryFilterOf(const <String, dynamic>{}, type: 'INVENTORY_LOW_STOCK_ALERT'),
          NotificationInventoryFilter.lowStock);
      expect(
          inventoryFilterOf(<String, dynamic>{'deepLink': 'smartkitchen://inventory?filter=lạ'},
              type: 'INVENTORY_LOW_STOCK_ALERT'),
          NotificationInventoryFilter.lowStock);
    });

    test('không phải thông báo Kho → null', () {
      expect(inventoryFilterOf(<String, dynamic>{'type': 'SHOPPING_ASSIGNED'}), isNull);
      expect(inventoryFilterOf(<String, dynamic>{'deepLink': 'smartkitchen://meal-plan'}), isNull);
      expect(inventoryFilterOf(null), isNull);
    });
  });

  test('MEAL_SUGGESTION_EMPTY / MEAL_ABSENT_ALLERGEN → mealPlan (không rơi về hộp thư)', () {
    for (final type in <String>['MEAL_SUGGESTION_EMPTY', 'MEAL_ABSENT_ALLERGEN']) {
      expect(resolveNotificationTarget(<String, dynamic>{'type': type}), NotificationTarget.mealPlan,
          reason: type);
    }
  });

  test('targetDateOf: yyyy-MM-dd → ngày (bỏ giờ); thiếu/sai → null', () {
    expect(targetDateOf(<String, dynamic>{'targetDate': '2026-11-30'}), DateTime(2026, 11, 30));
    expect(targetDateOf(<String, dynamic>{'targetDate': 'x'}), isNull);
    expect(targetDateOf(null), isNull);
  });

  test('SHOPPING_PURCHASE_CONFLICT → popup xung đột mua, không rơi về hộp thư', () {
    expect(
      resolveNotificationTarget(<String, dynamic>{'type': 'SHOPPING_PURCHASE_CONFLICT'}),
      NotificationTarget.purchaseConflict,
    );
  });
}
