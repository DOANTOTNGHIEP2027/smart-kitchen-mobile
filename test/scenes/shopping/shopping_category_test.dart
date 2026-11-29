import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/db/app_database.dart';
import 'package:smart_kitchen_mobile/data/network/dio_client.dart';
import 'package:smart_kitchen_mobile/domain/auth/auth_refresh_usecase.dart';
import 'package:smart_kitchen_mobile/domain/auth/user_summary.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_dao.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_item.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/scenes/shopping_list_scene.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/stores/shopping_store.dart';
import 'package:smart_kitchen_mobile/services/connectivity_service.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';

import '../../helpers/fake_http_adapter.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/secure_storage_channel.dart';
import '../inventory/fake_connectivity_service.dart';

ShoppingItem _item(String id, String name, {String? category, int version = 1}) =>
    ShoppingItem(
      id: id,
      householdId: 'h1',
      name: name,
      quantity: 1,
      unit: 'kg',
      displayQuantity: 1,
      displayUnit: 'kg',
      category: category,
      status: ShoppingItemStatus.pending,
      source: ShoppingItemSource.manual,
      version: version,
      createdAt: DateTime.utc(2026, 11, 28),
      updatedAt: DateTime.utc(2026, 11, 28),
    );

class _ShoppingApi implements ShoppingApi {
  List<ShoppingItem> rows = <ShoppingItem>[];
  final List<Map<String, dynamic>> creates = <Map<String, dynamic>>[];
  final List<({bool setCategory, String? category})> updates =
      <({bool setCategory, String? category})>[];

  @override
  Future<List<ShoppingItem>> list(String householdId) async => rows;

  @override
  Future<ShoppingItem> create(Map<String, dynamic> payload, String householdId,
      {String? idempotencyKey}) async {
    creates.add(payload);
    final created = _item('srv-${creates.length}', payload['name'] as String,
        category: payload['category'] as String?);
    rows = <ShoppingItem>[...rows, created];
    return created;
  }

  @override
  Future<ShoppingItem> update(String id, int version, String householdId,
      {required String name,
      required double quantity,
      required String unit,
      bool setCategory = false,
      String? category}) async {
    updates.add((setCategory: setCategory, category: category));
    final current = rows.firstWhere((e) => e.id == id);
    return _item(id, name,
        version: version + 1,
        category: setCategory ? category : current.category);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = FakeSecureStorageChannel();
  setUpAll(storage.install);
  tearDownAll(storage.uninstall);

  group('ShoppingApiImpl.update — key category', () {
    Future<Map<String, dynamic>> send(
        {bool setCategory = false, String? category}) async {
      final adapter = FakeHttpAdapter((_) async => jsonResponse(
          200,
          successEnvelope(<String, dynamic>{
            'id': 'i1', 'name': 'x', 'quantity': 1, 'unit': 'kg',
            'displayQuantity': 1, 'displayUnit': 'kg', 'category': category,
            'status': 'PENDING', 'source': 'MANUAL', 'version': 4,
            'createdAt': '2026-11-28T00:00:00Z',
            'updatedAt': '2026-11-28T00:00:00Z',
          })));
      final dio = Dio(BaseOptions(baseUrl: 'https://test.local'))
        ..httpClientAdapter = adapter;
      final api = ShoppingApiImpl(
          DioClient.build(tokenStorage: TokenStorage(), dio: dio));
      await api.update('i1', 3, 'h1',
          name: 'x', quantity: 1, unit: 'kg',
          setCategory: setCategory, category: category);
      return adapter.requests.single.data as Map<String, dynamic>;
    }

    test('không setCategory → không gửi key (BE giữ nguyên)', () async {
      expect((await send()).containsKey('category'), isFalse);
    });

    test('setCategory + giá trị → gửi giá trị', () async {
      expect((await send(setCategory: true, category: 'Thịt'))['category'],
          'Thịt');
    });

    test('setCategory + null → gửi key "category": null (xoá)', () async {
      final body = await send(setCategory: true);
      expect(body.containsKey('category'), isTrue);
      expect(body['category'], isNull);
    });
  });

  group('form phân loại không bắt buộc', () {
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
      await tester.ensureVisible(find.byKey(ValueKey<String>(key)));
      await tester.tap(find.byKey(ValueKey<String>(key)));
      await tester.pumpAndSettle();
    }

    /// Bấm nút gửi trong sheet rồi chờ I/O thật (Drift + API giả) xong.
    Future<void> submit(WidgetTester tester, Finder button,
        bool Function() done) async {
      await tester.ensureVisible(button);
      await tester.runAsync(() async {
        await tester.tap(button);
        for (var i = 0; i < 100 && !done(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
    }

    Future<void> openAddSheet(WidgetTester tester, String name) async {
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, name);
      await tester.pump();
    }

    testWidgets('thêm món không đổi phân loại → mặc định "Khác" đã chọn sẵn',
        (tester) async {
      await showList(tester);
      await openAddSheet(tester, 'Cà rốt');
      expect(find.text('Phân loại'), findsOneWidget);
      expect(
          tester
              .widget<ChoiceChip>(
                  find.byKey(const ValueKey<String>('add-category-other')))
              .selected,
          isTrue);

      await submit(tester, find.text('Thêm vào danh sách'),
          () => api.creates.isNotEmpty);

      expect(api.creates.single['name'], 'Cà rốt');
      expect(api.creates.single['category'], 'Khác');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('chọn chip → gửi category; bấm lại chip đang chọn vẫn giữ',
        (tester) async {
      await showList(tester);
      await openAddSheet(tester, 'Thịt bò');

      await tapKey(tester, 'add-category-meat');
      expect(
          tester
              .widget<ChoiceChip>(
                  find.byKey(const ValueKey<String>('add-category-meat')))
              .selected,
          isTrue);
      // Bắt buộc: bấm lại chip đang chọn không bỏ chọn.
      await tapKey(tester, 'add-category-meat');
      expect(
          tester
              .widget<ChoiceChip>(
                  find.byKey(const ValueKey<String>('add-category-meat')))
              .selected,
          isTrue);
      await tapKey(tester, 'add-category-seafood');

      await submit(tester, find.text('Thêm vào danh sách'),
          () => api.creates.isNotEmpty);

      expect(api.creates.single['category'], 'Hải sản');
      // Tile hiện phân loại.
      expect(find.byKey(const ValueKey<String>('shopping-category-srv-1')),
          findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('sửa món: điền sẵn phân loại, đổi chip → gửi category mới',
        (tester) async {
      api.rows = <ShoppingItem>[_item('a', 'Cà rốt', category: 'Rau củ')];
      await showList(tester);
      expect(find.text('Rau củ'), findsOneWidget);

      await tapKey(tester, 'shopping-item-menu-a');
      await tapKey(tester, 'shopping-item-action-edit');
      expect(
          tester
              .widget<ChoiceChip>(find
                  .byKey(const ValueKey<String>('edit-category-vegetables')))
              .selected,
          isTrue);

      await tapKey(tester, 'edit-category-fruits');
      await submit(
          tester,
          find.byKey(const ValueKey<String>('shopping-edit-save')),
          () => api.updates.isNotEmpty);

      expect(api.updates.single, (setCategory: true, category: 'Trái cây'));
      final row = await tester.runAsync(() => dao.getById('a'));
      expect(row!.category, 'Trái cây');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('sửa món chưa có phân loại → chọn sẵn "Khác", không gửi rỗng',
        (tester) async {
      api.rows = <ShoppingItem>[_item('a', 'Cà rốt')];
      await showList(tester);

      await tapKey(tester, 'shopping-item-menu-a');
      await tapKey(tester, 'shopping-item-action-edit');
      expect(
          tester
              .widget<ChoiceChip>(
                  find.byKey(const ValueKey<String>('edit-category-other')))
              .selected,
          isTrue);
      // Bấm lại chip đang chọn không bỏ chọn.
      await tapKey(tester, 'edit-category-other');
      await submit(
          tester,
          find.byKey(const ValueKey<String>('shopping-edit-save')),
          () => api.updates.isNotEmpty);

      expect(api.updates.single, (setCategory: true, category: 'Khác'));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
