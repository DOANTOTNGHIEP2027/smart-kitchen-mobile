import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/db/app_database.dart';
import 'package:smart_kitchen_mobile/domain/auth/auth_refresh_usecase.dart';
import 'package:smart_kitchen_mobile/domain/auth/user_summary.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_dao.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_item.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_share_text_builder.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/scenes/shopping_list_scene.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/stores/shopping_store.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/widgets/share_export_sheet.dart';
import 'package:smart_kitchen_mobile/services/connectivity_service.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';
import 'package:smart_kitchen_mobile/utils/quantity_format.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/secure_storage_channel.dart';

SessionStore session({bool withHousehold = true}) {
  final s = SessionStore(TokenStorage(), AuthRefreshUseCase(Dio(BaseOptions(baseUrl: 'https://test.local'))))
    ..currentUser = const UserSummary(id: 'me', fullName: 'Tôi');
  if (withHousehold) s.applyHouseholdContext(householdId: 'h1', role: 'MEMBER');
  return s;
}

ShoppingItem item(String id, String name,
        {String? category, ShoppingItemStatus status = ShoppingItemStatus.pending, double qty = 1, String unit = 'kg', String? assignedTo, double? price}) =>
    ShoppingItem(
      id: id, householdId: 'h1', name: name, quantity: qty, unit: unit, displayQuantity: qty, displayUnit: unit,
      category: category, status: status, source: ShoppingItemSource.manual, version: 1,
      createdAt: DateTime.utc(2026, 10, 20), updatedAt: DateTime.utc(2026, 10, 20), assignedTo: assignedTo, price: price,
    );

class _NoApi implements ShoppingApi {
  @override
  Future<ShoppingItem> update(String id, int version, String householdId, {required String name, required double quantity, required String unit, bool setCategory = false, String? category}) => throw UnimplementedError();
  @override
  Future<void> delete(String id, int version) => throw UnimplementedError();
  _NoApi([this.mirror]);
  /// sync() vẫn gọi list() — trả đúng dữ liệu trên máy để reconcile không xoá.
  final ShoppingDao? mirror;

  @override
  Future<List<ShoppingItem>> list(String householdId) async => mirror?.getAll(householdId) ?? <ShoppingItem>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _OfflineConn extends ConnectivityService {
  @override
  Future<bool> isOnline() async => false;
  @override
  Stream<void> get onConnectivityRestored => const Stream<void>.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = FakeSecureStorageChannel();
  setUpAll(storage.install);
  tearDownAll(storage.uninstall);

  test('migration v6 → v7: tạo bảng shopping_categories, dữ liệu cũ còn', () async {
      final old = AppDatabase.forTesting(NativeDatabase.memory(setup: (raw) {
        raw.execute('''
          CREATE TABLE shopping_list_items (
            id TEXT NOT NULL PRIMARY KEY, household_id TEXT NOT NULL, shopping_list_id TEXT,
            name TEXT NOT NULL, quantity REAL NOT NULL, unit TEXT NOT NULL,
            display_quantity REAL NOT NULL, display_unit TEXT NOT NULL, category TEXT,
            status TEXT NOT NULL, source TEXT NOT NULL, version INTEGER NOT NULL,
            created_by TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
            sync_status TEXT NOT NULL DEFAULT 'SYNCED', price REAL, assigned_to TEXT
          )''');
        raw.execute(
            "INSERT INTO shopping_list_items VALUES ('old','h1',NULL,'Cũ',1,'kg',1,'kg','Rau','PENDING','MANUAL',1,NULL,'2026-10-01T00:00:00Z','2026-10-01T00:00:00Z','SYNCED',NULL,NULL)");
        raw.userVersion = 6;
      }));
      addTearDown(old.close);
      expect((await ShoppingDao(old).getById('old'))!.category, 'Rau');
      // Bảng vẫn giữ trong schema (UI danh mục đã gỡ) — tạo được, rỗng.
      expect(await old.select(old.shoppingCategories).get(), isEmpty);
  });

  test('formatQuantityWithUnit: có đơn vị thì cách 1 khoảng, rỗng/null thì chỉ số', () {
    expect(formatQuantityWithUnit(2, 'kg'), '2 kg');
    expect(formatQuantityWithUnit(1.5, ' g '), '1.5 g');
    expect(formatQuantityWithUnit(10, ''), '10');
    expect(formatQuantityWithUnit(10, null), '10');
  });

  test('formatQuantity: số nguyên bỏ .0, số lẻ giữ nguyên', () {
    expect(formatQuantity(2), '2');
    expect(formatQuantity(1.5), '1.5');
    expect(formatQuantity(0.25), '0.25');
    expect(formatQuantity(double.infinity), 'Infinity'); // không ném lỗi
    expect(formatQuantity(double.nan), 'NaN');
  });

  group('ShoppingShareTextBuilder (pure)', () {
    const labels = ShoppingShareLabels(
      header: 'HEAD',
      progress: _progress,
      uncategorized: 'Chưa phân loại',
      footer: 'FOOT',
    );
    String build(List<ShoppingItem> all, {Map<String, String> names = const <String, String>{}}) =>
        ShoppingShareTextBuilder.build(
          groups: ShoppingShareTextBuilder.groupAllForShare(all),
          checkedCount: all.where((i) => i.status == ShoppingItemStatus.completed).length,
          totalCount: all.length,
          labels: labels,
          memberNamesById: names,
        );

    test('nhiều category, null cuối, chưa mua trước, ☑/☐, số lượng nguyên/thập phân', () {
      final text = build(<ShoppingItem>[
        item('1', 'Muối', unit: 'g', qty: 500),
        item('2', 'Cà chua', category: 'Rau', status: ShoppingItemStatus.completed, qty: 1.5),
        item('3', 'Bắp cải', category: 'Rau'),
        item('4', 'Bò', category: 'Thịt'),
      ]);
      expect(
        text,
        'HEAD\n1/4\n\n'
        '📌 Rau\n☐ Bắp cải — 1 kg\n☑ Cà chua — 1.5 kg\n\n'
        '📌 Thịt\n☐ Bò — 1 kg\n\n'
        '📌 Chưa phân loại\n☐ Muối — 500 g\n\n'
        'FOOT',
      );
    });

    test('đơn vị rỗng → chỉ số lượng, không khoảng trắng thừa', () {
      final text = build(<ShoppingItem>[item('1', 'Trứng', unit: '', qty: 10, assignedTo: 'u1')], names: <String, String>{'u1': 'Mẹ'});
      expect(text, contains('☐ Trứng — 10 — @Mẹ\n'));
    });

    test('danh sách rỗng vẫn ra chuỗi hợp lệ', () {
      expect(build(<ShoppingItem>[]), 'HEAD\n0/0\n\nFOOT');
    });

    test('Guard #14: hậu tố — @Tên CHỈ khi giải được tên; UUID lạ KHÔNG lọt ra', () {
      const uuid = '8d4e6a10-0000-4000-8000-00000000dead';
      final text = build(
        <ShoppingItem>[item('1', 'Bò', assignedTo: 'u1'), item('2', 'Gà', assignedTo: uuid)],
        names: <String, String>{'u1': 'Mẹ'},
      );
      expect(text, contains('☐ Bò — 1 kg — @Mẹ\n'));
      expect(text, contains('☐ Gà — 1 kg\n'));
      expect(text.contains(uuid), isFalse);
    });

    test('Guard #13: KHÔNG có giá trong share text', () {
      final text = build(<ShoppingItem>[item('1', 'Bò', status: ShoppingItemStatus.completed, price: 55000)]);
      expect(text.contains('55'), isFalse);
      expect(text.contains('đ'), isFalse);
    });
  });

  group('Widget', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
    tearDown(() async {
      Get.reset();
      await db.close();
    });

    group('ShareExportSheet', () {
      late ShoppingDao shoppingDao;
      late ShoppingStore shopping;
      String? copied;

      setUp(() {
        copied = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
            return null;
          },
        );
        shoppingDao = ShoppingDao(db);
        shopping = ShoppingStore(dao: shoppingDao, api: _NoApi(shoppingDao), connectivity: _OfflineConn(), session: session());
      });
      tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      Future<void> pumpSheet(WidgetTester tester, List<ShoppingItem> rows) async {
        await tester.runAsync(() async {
          for (final r in rows) {
            await shoppingDao.upsert(r);
          }
          await shopping.init();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAppWidget(ShareExportSheet(store: shopping));
        await tester.pump();
      }

      testWidgets('không có món → "Sao chép" disabled + gợi ý; "Chia sẻ link" luôn disabled', (tester) async {
        await pumpSheet(tester, <ShoppingItem>[]);
        expect(tester.widget<ListTile>(find.byKey(const ValueKey<String>('share-copy-text'))).enabled, isFalse);
        expect(find.text('Chưa có mặt hàng nào để chia sẻ'), findsOneWidget);
        expect(tester.widget<ListTile>(find.byKey(const ValueKey<String>('share-link'))).enabled, isFalse);
      });

      testWidgets('món đã vào kho không còn trong nội dung chia sẻ hay số đếm', (tester) async {
        await pumpSheet(tester, <ShoppingItem>[
          item('1', 'Bò'),
          item('2', 'Rau muống', status: ShoppingItemStatus.completed),
          item('3', 'Gạo đã cất', status: ShoppingItemStatus.completed)
              .copyWith(inInventory: true),
        ]);
        await tester.tap(find.byKey(const ValueKey<String>('share-copy-text')));
        await tester.pump();
        expect(copied, contains('Đã mua: 1/2'));
        expect(copied, contains('☑ Rau muống'));
        expect(copied, isNot(contains('Gạo đã cất')));
      });

      testWidgets('chỉ còn món đã vào kho → không còn danh sách để chia sẻ', (tester) async {
        await pumpSheet(tester, <ShoppingItem>[
          item('1', 'Gạo đã cất', status: ShoppingItemStatus.completed)
              .copyWith(inInventory: true),
        ]);
        expect(tester.widget<ListTile>(find.byKey(const ValueKey<String>('share-copy-text'))).enabled, isFalse);
        expect(find.text('Chưa có mặt hàng nào để chia sẻ'), findsOneWidget);
      });

      testWidgets('FamilyStore CHƯA đăng ký → không crash; copy ra text TOÀN BỘ món, không hậu tố', (tester) async {
        await pumpSheet(tester, <ShoppingItem>[
          item('1', 'Bò', category: 'Thịt', assignedTo: 'me'),
          item('2', 'Rau muống', category: 'Rau', status: ShoppingItemStatus.completed),
        ]);
        await tester.tap(find.byKey(const ValueKey<String>('share-copy-text')));
        await tester.pump();
        expect(copied, isNotNull);
        expect(copied, contains('Đã mua: 1/2'));
        expect(copied, contains('☐ Bò — 1 kg\n'));
        expect(copied, contains('☑ Rau muống — 1 kg\n'));
        expect(copied!.contains('@'), isFalse);
      });
    });

    testWidgets('sheet thêm món: phân loại không bắt buộc — thêm được món không category', (tester) async {
      final shoppingDao = ShoppingDao(db);
      final s = session();
      Get
        ..put<SessionStore>(s)
        ..put<ConnectivityService>(_OfflineConn());
      Get.put<ShoppingStore>(ShoppingStore(dao: shoppingDao, api: _NoApi(shoppingDao), connectivity: _OfflineConn(), session: s));
      await tester.pumpAppWidget(const ShoppingListScene(), wrapInScaffold: false);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byKey(const ValueKey<String>('shopping-categories')), findsNothing);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('Phân loại *'), findsNothing);
      expect(find.text('Phân loại (không bắt buộc)'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Sữa');
      await tester.ensureVisible(find.text('Thêm vào danh sách'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thêm vào danh sách'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      final added = (await tester.runAsync(() => shoppingDao.getAll('h1')))!.firstWhere((i) => i.name == 'Sữa');
      expect(added.category, isNull);
    });
  });
}

String _progress(int checked, int total) => '$checked/$total';
