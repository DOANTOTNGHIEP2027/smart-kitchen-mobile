import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/db/app_database.dart';
import 'package:smart_kitchen_mobile/domain/auth/auth_refresh_usecase.dart';
import 'package:smart_kitchen_mobile/domain/auth/user_summary.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_plan_slot.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_dao.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_item.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_meal_groups.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/scenes/shopping_list_scene.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/stores/shopping_store.dart';
import 'package:smart_kitchen_mobile/services/connectivity_service.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/secure_storage_channel.dart';
import '../inventory/fake_connectivity_service.dart';

ShoppingSourceRef _ref(String dishId, String date, String meal, String recipe) =>
    ShoppingSourceRef(
        dishId: dishId, slotDate: date, mealTime: meal, recipeName: recipe);

ShoppingItem _item(
  String id,
  String name, {
  List<ShoppingSourceRef> refs = const <ShoppingSourceRef>[],
  ShoppingItemStatus status = ShoppingItemStatus.pending,
}) =>
    ShoppingItem(
      id: id,
      householdId: 'h1',
      name: name,
      quantity: 1,
      unit: 'kg',
      displayQuantity: 1,
      displayUnit: 'kg',
      status: status,
      source: ShoppingItemSource.manual,
      version: 1,
      createdAt: DateTime.utc(2026, 12, 1),
      updatedAt: DateTime.utc(2026, 12, 1),
      sourceRefs: refs,
    );

class _ShoppingApi implements ShoppingApi {
  List<ShoppingItem> rows = <ShoppingItem>[];

  @override
  Future<List<ShoppingItem>> list(String householdId) async => rows;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  group('groupShoppingByMeal', () {
    test('chia theo bữa → món, sắp theo ngày rồi bữa; dòng không nguồn vào Khác',
        () {
      final grouping = groupShoppingByMeal(<ShoppingItem>[
        _item('1', 'Thịt bò',
            refs: <ShoppingSourceRef>[_ref('d3', '2026-12-02', 'DINNER', 'Bò xào')]),
        _item('2', 'Trứng',
            refs: <ShoppingSourceRef>[_ref('d1', '2026-12-02', 'BREAKFAST', 'Trứng chiên')]),
        _item('3', 'Cá',
            refs: <ShoppingSourceRef>[_ref('d0', '2026-12-01', 'DINNER', 'Cá kho')]),
        _item('4', 'Giấy ăn'),
      ]);

      expect(grouping.meals.map((m) => '${m.slotDate}|${m.mealTime}'),
          <String>['2026-12-01|DINNER', '2026-12-02|BREAKFAST', '2026-12-02|DINNER']);
      expect(grouping.meals[1].dishes.single.recipeName, 'Trứng chiên');
      expect(grouping.meals[1].dishes.single.items.single.id, '2');
      expect(grouping.other.map((e) => e.id), <String>['4']);
    });

    test('1 dòng nhiều nguồn hiện dưới mọi món, không lặp trong cùng món', () {
      final shared = _item('1', 'Hành', refs: <ShoppingSourceRef>[
        _ref('d1', '2026-12-02', 'LUNCH', 'Canh'),
        _ref('d2', '2026-12-02', 'LUNCH', 'Xào'),
        _ref('d2', '2026-12-02', 'LUNCH', 'Xào'),
      ]);
      final grouping = groupShoppingByMeal(<ShoppingItem>[shared]);

      final dishes = grouping.meals.single.dishes;
      expect(dishes.map((d) => d.dishId), <String>['d1', 'd2']);
      expect(dishes.every((d) => d.items.length == 1), isTrue);
      expect(grouping.other, isEmpty);
    });

    test('tra được thực đơn → lấy bữa, tên món, thứ tự từ thực đơn', () {
      final slot = MealPlanSlot(
        id: 's1',
        slotDate: DateTime(2026, 12, 3),
        mealTime: 'LUNCH',
        label: 'Trưa nhà nội',
        dishes: const <MealPlanDish>[],
      );
      MealPlanDish dish(String id, int order, String name) => MealPlanDish(
            id: id,
            slotId: 's1',
            sortOrder: order,
            status: DishUiStatus.confirmed,
            recipe: AssignedRecipeSummary(
                recipeId: 'r$id', recipeName: name, source: 'MANUAL'),
          );
      final plan = <String, ShoppingPlanDish>{
        'a': (slot: slot, dish: dish('a', 2, 'Canh chua')),
        'b': (slot: slot, dish: dish('b', 1, 'Cơm')),
      };
      final grouping = groupShoppingByMeal(<ShoppingItem>[
        // Dòng tạo cục bộ chỉ biết dishId.
        _item('1', 'Me', refs: const <ShoppingSourceRef>[ShoppingSourceRef(dishId: 'a')]),
        _item('2', 'Gạo', refs: const <ShoppingSourceRef>[ShoppingSourceRef(dishId: 'b')]),
        _item('3', 'Muối', refs: const <ShoppingSourceRef>[ShoppingSourceRef(dishId: 'x')]),
      ], lookup: (id) => plan[id]);

      final meal = grouping.meals.single;
      expect(meal.slotDate, '2026-12-03');
      expect(meal.slot?.label, 'Trưa nhà nội');
      expect(meal.dishes.map((d) => d.recipeName), <String>['Cơm', 'Canh chua']);
      // Không tra được bữa của món → khung Khác.
      expect(grouping.other.map((e) => e.id), <String>['3']);
    });
  });

  group('màn Đi chợ theo khung bữa/món', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final storage = FakeSecureStorageChannel();
    setUpAll(storage.install);
    tearDownAll(storage.uninstall);

    late AppDatabase db;
    late _ShoppingApi api;
    late FakeConnectivityService connectivity;
    late ShoppingStore store;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      api = _ShoppingApi();
      connectivity = FakeConnectivityService();
      final session = SessionStore(TokenStorage(), AuthRefreshUseCase(Dio()))
        ..currentUser = const UserSummary(id: 'me', fullName: 'Tôi')
        ..applyHouseholdContext(householdId: 'h1', role: 'MEMBER');
      store = ShoppingStore(
          dao: ShoppingDao(db),
          api: api,
          connectivity: connectivity,
          session: session);
      Get.put<SessionStore>(session);
      Get.put<ShoppingStore>(store);
      Get.put<ConnectivityService>(connectivity);
      await db.customSelect('SELECT 1').get();
    });

    tearDown(() async {
      await store.dispose();
      Get.reset();
      await connectivity.dispose();
      await db.close();
    });

    testWidgets('khung bữa chứa khung món; đã mua gạch ngang tại chỗ, không tách mục',
        (tester) async {
      api.rows = <ShoppingItem>[
        _item('1', 'Thịt bò',
            refs: <ShoppingSourceRef>[_ref('d1', '2026-12-02', 'DINNER', 'Bò xào')]),
        _item('2', 'Hành lá',
            status: ShoppingItemStatus.completed,
            refs: <ShoppingSourceRef>[_ref('d1', '2026-12-02', 'DINNER', 'Bò xào')]),
        _item('3', 'Giấy ăn'),
      ];
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await store.init();
        await store.sync();
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAppWidget(const ShoppingListScene(),
          wrapInScaffold: false);
      await tester.pumpAndSettle();

      expect(find.text('Tối · 2/12'), findsOneWidget);
      expect(find.text('Bò xào'), findsOneWidget);
      expect(find.text('Khác'), findsWidgets);
      // Bỏ mục "Đã mua (n)" thu gọn riêng.
      expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);

      TextDecoration? decoration(String name) => tester
          .widget<Text>(find.text(name))
          .style
          ?.decoration;
      expect(decoration('Hành lá'), TextDecoration.lineThrough);
      expect(decoration('Thịt bò'), TextDecoration.none);
    });
  });
}
