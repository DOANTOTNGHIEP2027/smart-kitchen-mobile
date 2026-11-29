import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/db/app_database.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/domain/auth/auth_refresh_usecase.dart';
import 'package:smart_kitchen_mobile/domain/auth/user_summary.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_dao.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_item.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/scenes/shopping_list_scene.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/stores/shopping_store.dart';
import 'package:smart_kitchen_mobile/services/connectivity_service.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/secure_storage_channel.dart';
import '../inventory/fake_connectivity_service.dart';

ShoppingItem _item(String id, String name,
        {ShoppingItemStatus status = ShoppingItemStatus.pending,
        bool inInventory = false}) =>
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
      createdAt: DateTime.utc(2026, 11, 28),
      updatedAt: DateTime.utc(2026, 11, 28),
      inInventory: inInventory,
    );

class _ShoppingApi implements ShoppingApi {
  List<ShoppingItem> rows = <ShoppingItem>[];
  final List<String> deletes = <String>[];
  final Map<String, ApiException> deleteErrors = <String, ApiException>{};

  @override
  Future<List<ShoppingItem>> list(String householdId) async => rows;

  @override
  Future<void> delete(String id, int version) async {
    deletes.add(id);
    final error = deleteErrors[id];
    if (error != null) throw error;
    rows = rows.where((e) => e.id != id).toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = FakeSecureStorageChannel();
  setUpAll(storage.install);
  tearDownAll(storage.uninstall);

  late AppDatabase db;
  late ShoppingDao dao;
  late _ShoppingApi api;
  late FakeConnectivityService connectivity;
  late ShoppingStore store;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dao = ShoppingDao(db);
    api = _ShoppingApi();
    connectivity = FakeConnectivityService();
    final session = SessionStore(TokenStorage(), AuthRefreshUseCase(Dio()))
      ..currentUser = const UserSummary(id: 'me', fullName: 'Tôi')
      ..applyHouseholdContext(householdId: 'h1', role: 'MEMBER');
    store = ShoppingStore(
        dao: dao, api: api, connectivity: connectivity, session: session);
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

  Future<void> showList(WidgetTester tester) async {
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
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey<String>(key)));
    await tester.pumpAndSettle();
  }

  /// Xoá tuần tự qua Drift (I/O thật) → chờ trong runAsync tới khi đủ
  /// [expectedDeletes] lần gọi DELETE, rồi thêm 1 nhịp cho Drift ghi xong.
  Future<void> confirmDelete(WidgetTester tester, int expectedDeletes) async {
    await tapKey(tester, 'shopping-delete-selected');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey<String>('confirm-dialog-confirm')));
      for (var i = 0; i < 100 && api.deletes.length < expectedDeletes; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
  }

  final selectAll = find.byKey(const ValueKey<String>('shopping-select-all'));

  testWidgets('chưa vào chế độ chọn: không có checkbox chọn, không nút xoá',
      (tester) async {
    api.rows = <ShoppingItem>[_item('a', 'Cà rốt')];
    await showList(tester);

    expect(find.byKey(const ValueKey<String>('shopping-select-a')), findsNothing);
    expect(selectAll, findsNothing);
    expect(find.byKey(const ValueKey<String>('shopping-delete-selected')),
        findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tick checkbox tổng → chọn hết, hiện Xoá (n), xoá hết món hiển thị',
      (tester) async {
    api.rows = <ShoppingItem>[
      _item('a', 'Cà rốt'),
      _item('b', 'Dầu ăn', status: ShoppingItemStatus.completed),
      _item('stored', 'Gạo đã cất',
          status: ShoppingItemStatus.completed, inInventory: true),
    ];
    await showList(tester);

    await tapKey(tester, 'shopping-select-mode');
    expect(find.byKey(const ValueKey<String>('shopping-delete-selected')),
        findsNothing);

    await tester.tap(selectAll);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(selectAll).value, isTrue);
    expect(find.text('Xoá (2)'), findsOneWidget);

    await confirmDelete(tester, 2);

    expect(api.deletes, unorderedEquals(<String>['a', 'b']));
    expect(await dao.getById('a'), isNull);
    expect(await dao.getById('b'), isNull);
    // Món đã vào kho không xoá được nên không nằm trong "chọn tất cả".
    expect(await dao.getById('stored'), isNotNull);
    expect(selectAll, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('chỉ tick vài món → chỉ xoá món đã chọn, checkbox tổng ở trạng thái lửng',
      (tester) async {
    api.rows = <ShoppingItem>[_item('a', 'Cà rốt'), _item('b', 'Hành')];
    await showList(tester);

    await tapKey(tester, 'shopping-select-mode');
    await tapKey(tester, 'shopping-select-b');
    expect(tester.widget<Checkbox>(selectAll).value, isNull);
    expect(find.text('Xoá (1)'), findsOneWidget);

    await confirmDelete(tester, 1);

    expect(api.deletes, <String>['b']);
    expect(await dao.getById('a'), isNotNull);
    expect(await dao.getById('b'), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('lỗi một phần → món chưa xoá vẫn được chọn, báo số món lỗi',
      (tester) async {
    api.rows = <ShoppingItem>[_item('a', 'Cà rốt'), _item('b', 'Hành')];
    api.deleteErrors['a'] =
        BusinessException('ERR_SHOP_ITEM_DELETE_FORBIDDEN', 'no');
    await showList(tester);

    await tapKey(tester, 'shopping-select-mode');
    await tester.tap(selectAll);
    await tester.pumpAndSettle();
    await confirmDelete(tester, 2);

    expect(await dao.getById('a'), isNotNull);
    expect(await dao.getById('b'), isNull);
    expect(
        tester
            .widget<Checkbox>(
                find.byKey(const ValueKey<String>('shopping-select-a')))
            .value,
        isTrue);
    expect(find.textContaining('Đã xoá 1 món, 1 món chưa xoá được'),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Huỷ → thoát chế độ chọn, hiện lại checkbox đã mua',
      (tester) async {
    api.rows = <ShoppingItem>[_item('a', 'Cà rốt')];
    await showList(tester);

    await tapKey(tester, 'shopping-select-mode');
    await tapKey(tester, 'shopping-select-a');
    await tapKey(tester, 'shopping-select-cancel');

    expect(find.byKey(const ValueKey<String>('shopping-select-a')), findsNothing);
    expect(find.byKey(const ValueKey<String>('shopping-item-menu-a')),
        findsOneWidget);
    expect(api.deletes, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
