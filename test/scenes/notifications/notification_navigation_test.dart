import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:smart_kitchen_mobile/constants/app_theme.dart';
import 'package:smart_kitchen_mobile/data/db/app_database.dart';
import 'package:smart_kitchen_mobile/data/notification/app_notification.dart';
import 'package:smart_kitchen_mobile/data/notification/notification_routing.dart';
import 'package:smart_kitchen_mobile/data/notification/push_gateway.dart';
import 'package:smart_kitchen_mobile/l10n/app_localizations.dart';
import 'package:smart_kitchen_mobile/routing/app_routes.dart';
import 'package:smart_kitchen_mobile/scenes/inventory/data/inventory_dao.dart';
import 'package:smart_kitchen_mobile/scenes/inventory/inventory_routes.dart';
import 'package:smart_kitchen_mobile/scenes/inventory/stores/inventory_store.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_plan_slot.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/scenes/meal_plan_routes.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/stores/meal_plan_store.dart';
import 'package:smart_kitchen_mobile/scenes/notifications/notification_navigation.dart';
import 'package:smart_kitchen_mobile/scenes/notifications/notifications_routes.dart';
import 'package:smart_kitchen_mobile/scenes/notifications/notifications_scene.dart';
import 'package:smart_kitchen_mobile/scenes/notifications/shell_notification_host.dart';
import 'package:smart_kitchen_mobile/scenes/shell/app_shell_store.dart';
import 'package:smart_kitchen_mobile/stores/notification_store.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';

import '../../data/notification/notification_fakes.dart';
import '../inventory/fake_connectivity_service.dart';
import '../inventory/fake_inventory_api.dart';
import '../mealplan/fake_meal_plan_api.dart';

/// Tap thông báo có đích là TAB của shell → đổi tab (không đẩy bản sao màn
/// đó chồng lên shell) + bật bộ lọc Kho / chọn ngày thực đơn.
void main() {
  late SessionStore session;
  late NotificationStore store;
  late AppShellStore shell;
  late AppDatabase db;
  late InventoryStore inventory;
  late MealPlanStore mealPlan;

  setUp(() async {
    session = newSession();
    final prefs = FakeNotificationPrefs()..asked = true;
    final gateway = FakePushGateway()
      ..current = NotificationPermissionStatus.granted;
    store = NotificationStore(
        gateway: gateway,
        deviceApi: FakeDeviceApi(),
        prefs: prefs,
        session: session);
    Get.put<NotificationStore>(store);
    shell = Get.put<AppShellStore>(AppShellStore());
    db = AppDatabase.forTesting(NativeDatabase.memory());
    inventory = Get.put<InventoryStore>(InventoryStore(
      dao: InventoryDao(db),
      api: FakeInventoryApi(),
      connectivity: FakeConnectivityService(online: true),
      sessionStore: session,
    ));
    final weeks = <DateTime>[];
    mealPlan = Get.put<MealPlanStore>(MealPlanStore(
      api: FakeMealPlanApi()
        ..onGetWeek = (week) async {
          weeks.add(week);
          return MealPlanDto(
              id: 'p', householdId: 'h1', weekStart: week, slots: const []);
        },
      suggestionApi: FakeMealSuggestionApi(),
    ));
  });

  tearDown(() async {
    store.dispose();
    await inventory.dispose();
    mealPlan.dispose();
    await db.close();
    Get.reset();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(GetMaterialApp(
      theme: AppTheme.light,
      locale: const Locale('vi'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      initialRoute: AppRoutes.shellRoot,
      getPages: <GetPage<dynamic>>[
        GetPage<void>(
          name: AppRoutes.shellRoot,
          page: () => ShellNotificationHost(
            child: Scaffold(
              body: Observer(
                  builder: (_) => Text('TAB ${shell.selectedIndex}')),
            ),
          ),
        ),
        GetPage<void>(
            name: NotificationsRoutes.list,
            page: () => const NotificationsScene()),
        GetPage<void>(
            name: InventoryRoutes.list, page: () => const Text('INVENTORY')),
        GetPage<void>(
            name: AppRoutes.shopping, page: () => const Text('SHOPPING')),
        GetPage<void>(
            name: MealPlanRoutes.weekly, page: () => const Text('MEALPLAN')),
        GetPage<void>(name: AppRoutes.family, page: () => const Text('FAMILY')),
      ],
    ));
    await tester.pumpAndSettle();
  }

  test('shellTabFor: Kho/Thực đơn/Đi chợ là tab; còn lại đi route', () {
    expect(shellTabFor(NotificationTarget.inventory), 1);
    expect(shellTabFor(NotificationTarget.mealPlan), 2);
    expect(shellTabFor(NotificationTarget.attendanceInvite), 2);
    expect(shellTabFor(NotificationTarget.shopping), 3);
    expect(shellTabFor(NotificationTarget.household), isNull);
    expect(shellTabFor(NotificationTarget.notifications), isNull);
  });

  testWidgets(
      'push INVENTORY_LOW_STOCK_ALERT → tab Kho + lọc sắp hết, không đẩy màn '
      'Kho chồng lên shell', (tester) async {
    await store.init();
    await pumpApp(tester);
    expect(find.text('TAB 0'), findsOneWidget);

    store
      ..setPendingData(<String, dynamic>{
        'type': 'INVENTORY_LOW_STOCK_ALERT',
        'deepLink': 'smartkitchen://inventory?filter=low-stock',
      })
      ..navigateTo(NotificationTarget.inventory);
    await tester.pumpAndSettle();

    expect(find.text('TAB 1'), findsOneWidget);
    expect(find.text('INVENTORY'), findsNothing);
    expect(inventory.statusFilter, InventoryStatusFilter.lowStock);
  });

  testWidgets(
      'push MEAL_SUGGESTION_EMPTY có targetDate → tab Thực đơn + chọn ngày',
      (tester) async {
    await store.init();
    await pumpApp(tester);

    store
      ..setPendingData(<String, dynamic>{
        'type': 'MEAL_SUGGESTION_EMPTY',
        'targetDate': '2026-11-12',
      })
      ..navigateTo(resolveNotificationTarget(
          <String, dynamic>{'type': 'MEAL_SUGGESTION_EMPTY'}));
    await tester.pumpAndSettle();

    expect(find.text('TAB 2'), findsOneWidget);
    expect(find.text('MEALPLAN'), findsNothing);
    expect(mealPlan.focusDate, DateTime(2026, 11, 12));
  });

  testWidgets(
      'hộp thư: tap thông báo hết hạn → pop về shell, tab Kho + lọc sắp hết hạn',
      (tester) async {
    await store.init();
    store.addNotification(AppNotification.fromPush(
        <String, dynamic>{'type': 'INVENTORY_EXPIRY_ALERT'},
        title: '3 thực phẩm sắp hết hạn',
        messageId: 'a'));
    await pumpApp(tester);
    Get.toNamed<void>(NotificationsRoutes.list);
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScene), findsOneWidget);

    await tester.tap(find.text('3 thực phẩm sắp hết hạn'));
    await tester.pumpAndSettle();

    expect(find.byType(NotificationsScene), findsNothing);
    expect(find.text('TAB 1'), findsOneWidget);
    expect(find.text('INVENTORY'), findsNothing);
    expect(inventory.statusFilter, InventoryStatusFilter.expiring);
  });

  testWidgets('hộp thư: SHOPPING_ASSIGNED → tab Đi chợ', (tester) async {
    await store.init();
    store.addNotification(AppNotification.fromPush(
        <String, dynamic>{'type': 'SHOPPING_ASSIGNED'},
        title: 'Bạn được giao mua',
        messageId: 'b'));
    await pumpApp(tester);
    Get.toNamed<void>(NotificationsRoutes.list);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bạn được giao mua'));
    await tester.pumpAndSettle();

    expect(find.text('TAB 3'), findsOneWidget);
    expect(find.text('SHOPPING'), findsNothing);
  });
}
