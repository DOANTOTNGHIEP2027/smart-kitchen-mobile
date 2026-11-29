import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/db/app_database.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/data/network/dio_client.dart';
import 'package:smart_kitchen_mobile/domain/auth/auth_refresh_usecase.dart';
import 'package:smart_kitchen_mobile/domain/auth/user_summary.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_conflict_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_dao.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_item.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/stores/shopping_store.dart';
import 'package:smart_kitchen_mobile/services/connectivity_service.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';

import '../../helpers/secure_storage_channel.dart';

ShoppingItem _item(String id, {int version = 1}) => ShoppingItem(
      id: id, householdId: 'h1', name: 'Trứng', quantity: 10, unit: 'PIECE', displayQuantity: 10,
      displayUnit: 'cái', status: ShoppingItemStatus.pending, source: ShoppingItemSource.manual,
      version: version, createdAt: DateTime.utc(2026, 11, 29), updatedAt: DateTime.utc(2026, 11, 29),
      syncStatus: ShoppingSyncStatus.synced,
    );

class _FakeApi implements ShoppingApi {
  ApiException? toggleError;
  List<ShoppingItem> serverItems = <ShoppingItem>[];

  /// Gọi toggle với version này thì thành công (mô phỏng tick lại theo version mới).
  int? succeedAtVersion;
  final List<int> toggleVersions = <int>[];

  @override
  Future<ShoppingItem> toggle(String id, int version, String householdId, {double? price}) async {
    toggleVersions.add(version);
    if (version == succeedAtVersion) {
      return _item(id, version: version + 1).copyWith(status: ShoppingItemStatus.completed);
    }
    throw toggleError!;
  }
  @override
  Future<List<ShoppingItem>> list(String householdId) async => serverItems;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeConflictApi extends ShoppingConflictApi {
  _FakeConflictApi() : super(DioClient.build(tokenStorage: TokenStorage()));
  final List<Map<String, dynamic>> reports = <Map<String, dynamic>>[];
  bool offline = false;

  @override
  Future<void> report(Map<String, dynamic> payload) async {
    if (offline) throw NetworkException();
    reports.add(payload);
  }
}

class _Conn extends ConnectivityService {
  bool online = true;
  @override
  Future<bool> isOnline() async => online;
  @override
  Stream<void> get onConnectivityRestored => const Stream<void>.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = FakeSecureStorageChannel();
  setUpAll(storage.install);
  tearDownAll(storage.uninstall);

  late AppDatabase db;
  late ShoppingDao dao;
  late _FakeApi api;
  late _FakeConflictApi conflicts;
  late _Conn conn;
  late ShoppingStore store;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dao = ShoppingDao(db);
    api = _FakeApi();
    conflicts = _FakeConflictApi();
    conn = _Conn();
    final session = SessionStore(TokenStorage(), AuthRefreshUseCase(Dio(BaseOptions(baseUrl: 'https://test.local'))))
      ..currentUser = const UserSummary(id: 'me', fullName: 'Tôi')
      ..applyHouseholdContext(householdId: 'h1', role: 'MEMBER');
    store = ShoppingStore(dao: dao, api: api, connectivity: conn, session: session, conflictApi: conflicts);
  });
  tearDown(() => db.close());

  test('tick offline, người khác mua trước (409 COMPLETED) → báo TAKEN kèm người mua + giá', () async {
    await dao.upsert(_item('a'));
    conn.online = false;
    await store.toggle(_item('a'), price: 32000);
    conn.online = true;
    api.toggleError = BusinessException('ERR_SHOP_ITEM_VERSION_CONFLICT', 'stale',
        details: <String, dynamic>{'status': 'COMPLETED', 'completedBy': 'alice', 'completedByName': 'Mẹ Lan'});

    await store.sync();

    expect(conflicts.reports.single, <String, dynamic>{
      'reason': 'TAKEN', 'name': 'Trứng', 'quantity': 10.0, 'unit': 'PIECE', 'price': 32000.0, 'completedBy': 'alice',
    });
    expect(await dao.queue('h1'), isEmpty);
  });

  test('món đã bị xoá (404) → báo REMOVED', () async {
    await dao.upsert(_item('a'));
    conn.online = false;
    await store.toggle(_item('a'));
    conn.online = true;
    api.toggleError = BusinessException('ERR_SHOP_ITEM_NOT_FOUND', 'gone');

    await store.sync();

    expect(conflicts.reports.single['reason'], 'REMOVED');
  });

  test('409 do sửa khác (món chưa ai mua) → KHÔNG báo xung đột mua', () async {
    await dao.upsert(_item('a'));
    conn.online = false;
    await store.toggle(_item('a'));
    conn.online = true;
    api.toggleError = BusinessException('ERR_SHOP_ITEM_VERSION_CONFLICT', 'stale',
        details: <String, dynamic>{'status': 'PENDING'});

    await store.sync();

    expect(conflicts.reports, isEmpty);
  });

  test('báo xung đột lúc mất mạng → xếp hàng, lần sync sau gửi lại', () async {
    await dao.upsert(_item('a'));
    conn.online = false;
    await store.toggle(_item('a'));
    conn.online = true;
    api.toggleError = BusinessException('ERR_SHOP_ITEM_NOT_FOUND', 'gone');
    conflicts.offline = true;
    await store.sync();
    expect((await dao.queue('h1')).single.operation, kConflictReportOperation);

    conflicts.offline = false;
    await store.sync();

    expect(conflicts.reports.single['reason'], 'REMOVED');
    expect(await dao.queue('h1'), isEmpty);
  });
  test('409 do người khác chỉ sửa/bỏ tick (PENDING) → tick lại theo version mới, không báo', () async {
    await dao.upsert(_item('a'));
    conn.online = false;
    await store.toggle(_item('a'));
    conn.online = true;
    api.toggleError = BusinessException('ERR_SHOP_ITEM_VERSION_CONFLICT', 'stale',
        details: <String, dynamic>{'status': 'PENDING', 'version': 4});
    api.succeedAtVersion = 4;

    await store.sync();

    expect(api.toggleVersions, <int>[1, 4]);
    expect(conflicts.reports, isEmpty);
    expect(await dao.queue('h1'), isEmpty);
  });

  test('món đã được người khác cất kho → báo TAKEN và KHÔNG kẹt hàng đợi phía sau', () async {
    await dao.upsert(_item('a'));
    await dao.upsert(_item('b'));
    conn.online = false;
    await store.toggle(_item('a'));
    await store.toggle(_item('b'));
    conn.online = true;
    api.toggleError = BusinessException('ERR_SHOP_ITEM_ALREADY_IN_INVENTORY', 'moved');

    await store.sync();

    expect(conflicts.reports.map((r) => r['reason']), <String>['TAKEN', 'TAKEN']);
    expect(await dao.queue('h1'), isEmpty);
  });

  test('danh sách tuần đã đóng → báo LIST_CLOSED', () async {
    await dao.upsert(_item('a'));
    conn.online = false;
    await store.toggle(_item('a'));
    conn.online = true;
    api.toggleError = BusinessException('ERR_SHOP_LIST_NOT_ACTIVE', 'closed');

    await store.sync();

    expect(conflicts.reports.single['reason'], 'LIST_CLOSED');
  });
}
