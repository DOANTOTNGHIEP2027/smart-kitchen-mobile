import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:mobx/mobx.dart';

import '../../../data/db/app_database.dart';
import '../../../data/network/api_exception.dart';
import '../../../services/connectivity_service.dart';
import '../../../stores/household_scoped.dart';
import '../../../stores/session_store.dart';
import '../../../utils/transient_warning.dart';
import '../data/shopping_api.dart';
import '../data/shopping_conflict_api.dart';
import '../data/shopping_dao.dart';
import '../data/shopping_mapper.dart';
import '../domain/shopping_item.dart';

/// stale = món vừa đổi ở nơi khác (tick lại được); itemDeleted = món đã bị xoá
/// ở máy khác; listClosed = danh sách đã sang tuần mới (OD-24).
enum PriceLostReason { stale, itemDeleted, listClosed }

class ShoppingStore with HouseholdScoped {
  ShoppingStore({required ShoppingDao dao, required ShoppingApi api, required ConnectivityService connectivity, required SessionStore session, void Function()? onRosterStale, ShoppingConflictApi? conflictApi})
      : _dao = dao, _api = api, _connectivity = connectivity, _session = session, _onRosterStale = onRosterStale, _conflictApi = conflictApi;
  final ShoppingDao _dao; final ShoppingApi _api; final ConnectivityService _connectivity; final SessionStore _session;
  /// Null trong test cũ / demo — khi đó xung đột mua chỉ báo như trước (mất giá).
  final ShoppingConflictApi? _conflictApi;
  /// Gọi khi BE báo `ERR_SHOP_ASSIGNEE_INVALID` — roster cục bộ đã cũ (#134).
  final void Function()? _onRosterStale;
  StreamSubscription<List<ShoppingItem>>? _itemsSub;
  StreamSubscription<void>? _connectivitySub;
  bool _draining = false;
  final ObservableList<ShoppingItem> _items = ObservableList<ShoppingItem>();
  final Observable<bool> _loading = Observable(true);
  final Observable<ApiException?> _loadError = Observable(null);
  final Observable<ApiException?> _error = Observable(null);
  /// Lý do giá vừa nhập bị mất — 1 lần drain có thể có NHIỀU lý do cùng lúc.
  final ObservableSet<PriceLostReason> _priceLost = ObservableSet<PriceLostReason>();
  final Observable<String?> _rejectedCreateName = Observable(null);
  /// Cảnh báo tạm tự ẩn sau [kTransientWarningDuration] (hoặc khi tải lại).
  final TransientWarningTimer _errorTimer = TransientWarningTimer();
  final TransientWarningTimer _rejectedTimer = TransientWarningTimer();
  final TransientWarningTimer _priceLostTimer = TransientWarningTimer();
  final ObservableSet<String> _assigningIds = ObservableSet<String>();
  final Observable<ApiException?> _assignError = Observable(null);
  /// Món nhận response PATCH gán trong lúc có `sync()` đang chạy — bản `list()`
  /// của sync đó có thể chụp TRƯỚC PATCH, không được lùi row về. Không chặn
  /// theo version cho MỌI món: server có thể trả version thấp hơn hợp lệ (Demo
  /// Mode reset fixture khi mở lại app, DB reseed) — chặn chung kẹt row cũ mãi.
  final Set<String> _assignedDuringSync = <String>{};
  int _syncsRunning = 0;
  List<ShoppingItem> get items => List.unmodifiable(_items);
  /// Món còn trên danh sách đi chợ. Giữ món đã cất trong cache để đồng bộ,
  /// nhưng không tính chúng vào giao diện, bộ lọc hay tiến độ nữa.
  List<ShoppingItem> get visibleItems => _items.where((e) => !e.inInventory).toList();
  bool get isLoading => _loading.value;
  ApiException? get loadError => _loadError.value;
  ApiException? get error => _error.value;
  /// AM-TB-4 (§12): 1 toggle MANG GIÁ bị server từ chối vì món đã đổi ở nơi
  /// khác — giá vừa nhập chưa được lưu, phải báo người dùng.
  bool get priceNotSaved => _priceLost.contains(PriceLostReason.stale);
  /// Giá mất vì món đã bị XOÁ ở máy khác (không còn món để tick lại) — câu
  /// báo khác [priceNotSaved] (OD-24).
  bool get priceLostItemDeleted => _priceLost.contains(PriceLostReason.itemDeleted);
  /// Danh sách đã sang tuần mới — món KHÔNG bị xoá, câu báo riêng (OD-24).
  bool get priceLostListClosed => _priceLost.contains(PriceLostReason.listClosed);
  /// Tên món thêm lúc offline bị server từ chối vĩnh viễn khi drain — row đã
  /// bị gỡ, phải báo người dùng (không im lặng mất món).
  String? get rejectedCreateName => _rejectedCreateName.value;
  /// Đang gửi PATCH gán cho món này — chặn bấm chồng.
  bool isAssigning(String itemId) => _assigningIds.contains(itemId);
  ApiException? get assignError => _assignError.value;

  /// Badge "Của tôi": món CHƯA MUA giao cho chính mình — tính CỤC BỘ từ Drift,
  /// không đọc `assignedToMeCount` của server (§9.5, Guard #16).
  int get assignedToMeCount {
    final me = _session.currentUser?.id;
    if (me == null) return 0;
    return pending.where((e) => e.isAssignedTo(me)).length;
  }

  List<ShoppingItem> get pending => visibleItems.where((e) => e.status == ShoppingItemStatus.pending).toList();
  List<ShoppingItem> get completed => visibleItems.where((e) => e.status == ShoppingItemStatus.completed).toList();

  /// Idempotent theo household: cùng household → no-op; household đổi (kể cả
  /// logout → login tài khoản khác) → huỷ luồng cũ, xoá dữ liệu cũ, nghe lại.
  /// Không huỷ thì luồng household cũ vẫn ghi đè `_items` (lộ dữ liệu).
  Future<void> init() async {
    if (!rebindHousehold(_session, () => unawaited(init()))) return;
    final householdId = _session.householdId;
    final oldItems = _itemsSub, oldConn = _connectivitySub;
    _itemsSub = null; _connectivitySub = null;
    _cancelWarningTimers();
    runInAction(() {
      _items.clear(); _assigningIds.clear();
      _error.value = null; _assignError.value = null; _priceLost.clear(); _rejectedCreateName.value = null;
      _loading.value = householdId != null;
      _loadError.value = null;
    });
    unawaited(oldItems?.cancel()); unawaited(oldConn?.cancel());
    if (householdId == null) return;
    _listenToItems(householdId, householdEpoch);
    _connectivitySub = _connectivity.onConnectivityRestored.listen((_) => unawaited(sync()));
    unawaited(sync());
  }

  void _listenToItems(String householdId, int epoch) {
    _itemsSub = _dao.watchAll(householdId).listen(
      (rows) {
        if (isStaleEpoch(epoch)) return;
        runInAction(() {
          _items..clear()..addAll(rows);
          _loading.value = false;
          _loadError.value = null;
        });
      },
      onError: (Object error, StackTrace stackTrace) => _setLoadError(error, epoch),
    );
  }

  Future<void> retryLoad() async {
    final householdId = _session.householdId;
    if (householdId == null || !isHouseholdBound) return;
    final epoch = householdEpoch;
    final oldItems = _itemsSub;
    _itemsSub = null;
    await oldItems?.cancel();
    if (isStaleEpoch(epoch)) return;
    runInAction(() {
      _loading.value = _items.isEmpty;
      _loadError.value = null;
    });
    _listenToItems(householdId, epoch);
    unawaited(sync());
  }

  void _setLoadError(Object error, int epoch) {
    if (isStaleEpoch(epoch)) return;
    runInAction(() {
      _loading.value = false;
      _loadError.value = error is ApiException
          ? error
          : ServerException('ERR_UNKNOWN', 'Could not load shopping list');
    });
  }

  /// [sourceDishId]: món thực đơn sinh ra dòng này — BE ghi `sourceRefs` để
  /// "Hoàn thành thêm món" dọn được khi món bị xoá.
  Future<bool> add(String name, double quantity, String unit, {String? category, String? sourceDishId}) async {
    final householdId = _session.householdId; if (householdId == null || name.trim().isEmpty || quantity <= 0) return false;
    final epoch = householdEpoch;
    runInAction(() => _rejectedCreateName.value = null);
    final now = DateTime.now();
    final local = ShoppingItem(id: 'local-${now.microsecondsSinceEpoch}-${Random().nextInt(1 << 20)}', householdId: householdId, name: name.trim(), quantity: quantity, unit: unit, displayQuantity: quantity, displayUnit: unit, category: category?.trim().isEmpty == true ? null : category?.trim(), status: ShoppingItemStatus.pending, source: ShoppingItemSource.manual, version: 0, createdBy: _session.currentUser?.id, createdAt: now, updatedAt: now, syncStatus: ShoppingSyncStatus.pendingCreate, sourceRefs: sourceDishId == null ? const <ShoppingSourceRef>[] : <ShoppingSourceRef>[ShoppingSourceRef(dishId: sourceDishId)]);
    await _dao.upsert(local);
    if (!await _online()) { await _dao.enqueueCreate(local); return true; }
    // #55: id tạm là idempotency key — lần phát lại từ queue dùng đúng id này.
    try { await _dao.remap(local.id, await _api.create(shoppingCreatePayload(local), householdId, idempotencyKey: local.id)); return true; }
    on NetworkException { await _dao.enqueueCreate(local); return true; }
    on ApiException catch (e) { await _dao.delete(local.id); _setError(e, epoch); return false; }
  }

  /// [price] chỉ có nghĩa ở chiều PENDING → COMPLETED (#133); chiều ngược bỏ
  /// qua để không gửi `price` khi BE sẽ từ chối.
  Future<void> toggle(ShoppingItem item, {double? price}) async {
    if (!item.canToggle) return;
    final epoch = householdEpoch;
    runInAction(_priceLost.clear);
    final completing = item.status == ShoppingItemStatus.pending;
    final sentPrice = completing ? price : null;
    final next = item.copyWith(status: completing ? ShoppingItemStatus.completed : ShoppingItemStatus.pending, syncStatus: ShoppingSyncStatus.pendingToggle, updatedAt: DateTime.now(), price: sentPrice);
    await _dao.upsert(next);
    // Row đang PENDING_TOGGLE = còn entry chờ gửi: phải đi qua hàng đợi (huỷ
    // cặp), gọi thẳng API sẽ toggle server theo state CŨ — ngược chiều ý muốn.
    if (item.syncStatus == ShoppingSyncStatus.pendingToggle || !await _online()) { await _dao.enqueueToggle(next, item, price: sentPrice); return; }
    try { await _dao.upsert((await _api.toggle(item.id, item.version, item.householdId, price: sentPrice)).copyWith(syncStatus: ShoppingSyncStatus.synced)); }
    on NetworkException { await _dao.enqueueToggle(next, item, price: sentPrice); }
    on ApiException catch (e) {
      // §10: món không còn ở server / danh sách đã sang tuần mới — rollback
      // không áp dụng, xoá row (như drain).
      if (_isGone(e)) { await _dao.delete(item.id); if (sentPrice != null) _markPriceLost(_goneReason(e), epoch); if (completing) await _reportLostPurchase(next, e, sentPrice); return; }
      await _dao.upsert(item); _setError(e, epoch);
      if (_isStaleToggle(e) && !isStaleEpoch(epoch)) { if (sentPrice != null) _markPriceLost(PriceLostReason.stale, epoch); if (completing) await _reportLostPurchase(next, e, sentPrice); await sync(); }
    }
  }

  /// #68 — đánh dấu đã mua nhiều món. Mỗi id đúng 1 lần (caller đã dedupe).
  /// Trả các id KHÔNG chắc đã COMPLETED. Không throw.
  /// `toggle` trả void và tự rollback khi lỗi → thành/bại chỉ biết bằng đọc lại
  /// row. Món đã COMPLETED sẵn bị bỏ qua (Guard 1: toggle là đảo chiều).
  /// Có id chưa có trong Drift (danh sách cục bộ cũ hơn server) → sync() 1 lần
  /// rồi mới đọc; vẫn không có → failed.
  /// Hành vi hiện có, chấp nhận: row PENDING + pendingToggle (vừa bỏ tick
  /// offline) bị `enqueueToggle` huỷ cặp → row về giá server CŨ, giá hoá đơn
  /// không được ghi (món vẫn COMPLETED, không failed).
  Future<List<String>> bulkCheck(Map<String, double?> priceById) async {
    final failed = <String>[];
    try {
      for (final id in priceById.keys) {
        if (await _dao.getById(id) == null) { if (await _online()) await sync(); break; }
      }
    } catch (_) {
      // Không throw — id vẫn thiếu sẽ thành failed ở vòng dưới.
    }
    for (final entry in priceById.entries) { // tuần tự, không Future.wait
      try {
        final before = await _dao.getById(entry.key);
        // Đã bị xoá / còn pendingCreate.
        if (before == null || !before.canToggle) { failed.add(entry.key); continue; }
        if (before.status == ShoppingItemStatus.completed) continue; // Guard 1
        await toggle(before, price: entry.value); // ROW VỪA ĐỌC, không phải object cũ
        final after = await _dao.getById(entry.key);
        if (after == null || after.status != ShoppingItemStatus.completed) failed.add(entry.key);
      } catch (_) {
        failed.add(entry.key);
      }
    }
    return failed;
  }

  /// 409 version lệch, hoặc 400 vì BE kiểm "giá chỉ hợp lệ khi COMPLETED"
  /// TRƯỚC version (món đã được tick ở nơi khác) ⇒ thao tác cũ hết đúng: bỏ +
  /// refetch (D6), KHÔNG retry mãi.
  static bool _isStaleToggle(ApiException e) =>
      e.code == 'ERR_SHOP_ITEM_VERSION_CONFLICT' || e.code == 'ERR_VALIDATION_FAILED';

  /// Gán / bỏ gán (`assigneeId == null`) — ONLINE-ONLY, KHÔNG optimistic
  /// (§9.5). Chỉ chạy trên row đã SYNCED (Guard #18): ghi đè row đang
  /// PENDING_TOGGLE sẽ xoá mất lần tick của người dùng.
  Future<bool> assign(ShoppingItem item, {required String? assigneeId}) async {
    // Chiếm chỗ ĐỒNG BỘ trước mọi await — kiểm sau await thì 2 lần gọi sát
    // nhau đều lọt qua, gửi 2 PATCH cùng version (lần sau ăn 409 giả).
    if (_assigningIds.contains(item.id)) return false;
    final epoch = householdEpoch;
    runInAction(() {
      _assignError.value = null;
      _assigningIds.add(item.id);
    });
    try {
      final current = await _dao.getById(item.id);
      if (current == null || current.syncStatus != ShoppingSyncStatus.synced) return false;
      if (!await _online()) return false;
      final server = await _api.assign(current.id, current.version, current.householdId, assigneeId: assigneeId);
      // Guard #18 lần 3: row đã thành PENDING_* trong lúc PATCH bay — ghi đè
      // sẽ xoá lần tick; để sync() kế tiếp hoà giải.
      if ((await _dao.getById(item.id))?.syncStatus != ShoppingSyncStatus.synced) return true;
      // Đánh dấu TRƯỚC khi ghi — vòng lặp của sync() có thể đọc row ngay sau upsert.
      if (_syncsRunning > 0) _assignedDuringSync.add(item.id);
      await _dao.upsert(server.copyWith(syncStatus: ShoppingSyncStatus.synced));
      return true;
    } on BusinessException catch (e) {
      if (isStaleEpoch(epoch)) return false;
      runInAction(() => _assignError.value = e);
      if (e.code == 'ERR_SHOP_ASSIGNEE_INVALID') _onRosterStale?.call();
      if (e.code == 'ERR_SHOP_ITEM_VERSION_CONFLICT') await sync();
      return false;
    } on ApiException catch (e) {
      if (!isStaleEpoch(epoch)) runInAction(() => _assignError.value = e);
      return false;
    } finally {
      // Epoch cũ: init() đã xoá `_assigningIds`; gỡ id lúc này có thể gỡ nhầm
      // khoá của lần gán cùng món ở epoch mới (A→B→A).
      if (!isStaleEpoch(epoch)) runInAction(() => _assigningIds.remove(item.id));
    }
  }

  void clearAssignError() => runInAction(() => _assignError.value = null);

  /// Sửa tên/số lượng/đơn vị — ONLINE-ONLY, KHÔNG optimistic, chỉ trên row đã
  /// SYNCED (như [assign]). Trả `null` khi thành công, ngược lại lỗi để UI báo
  /// (offline / row chưa đồng bộ → [NetworkException]).
  /// [setCategory] `true` → gửi key `category` ([category] `null` = xoá phân
  /// loại); `false` → giữ nguyên phân loại trên server.
  Future<ApiException?> edit(ShoppingItem item, {required String name, required double quantity, required String unit, bool setCategory = false, String? category}) async {
    if (name.trim().isEmpty || quantity <= 0 || unit.trim().isEmpty) return null;
    final epoch = householdEpoch;
    final current = await _dao.getById(item.id);
    if (current == null || current.syncStatus != ShoppingSyncStatus.synced || !await _online()) return NetworkException();
    try {
      final server = await _api.update(current.id, current.version, current.householdId, name: name.trim(), quantity: quantity, unit: unit.trim(), setCategory: setCategory, category: category);
      if (isStaleEpoch(epoch)) return null;
      await _dao.upsert(server.copyWith(syncStatus: ShoppingSyncStatus.synced));
      return null;
    } on ApiException catch (e) {
      if (isStaleEpoch(epoch)) return null;
      if (_isGone(e)) { await _dao.delete(current.id); return e; }
      if (e.code == 'ERR_SHOP_ITEM_VERSION_CONFLICT') await sync();
      return e;
    }
  }

  /// Xoá món — ONLINE-ONLY, chỉ trên row đã SYNCED. Món đã không còn ở server
  /// (404) coi như đã xoá. Trả `null` khi thành công.
  Future<ApiException?> remove(ShoppingItem item) async {
    final epoch = householdEpoch;
    final current = await _dao.getById(item.id);
    if (current == null) return null;
    if (current.syncStatus != ShoppingSyncStatus.synced || !await _online()) return NetworkException();
    try {
      await _api.delete(current.id, current.version);
      if (!isStaleEpoch(epoch)) await _dao.delete(current.id);
      return null;
    } on ApiException catch (e) {
      if (isStaleEpoch(epoch)) return null;
      if (e.code == 'ERR_SHOP_ITEM_NOT_FOUND') { await _dao.delete(current.id); return null; }
      if (e.code == 'ERR_SHOP_ITEM_VERSION_CONFLICT') await sync();
      return e;
    }
  }

  /// Xoá các món người dùng đã chọn — tuần tự qua [remove] (BE chưa có API xoá
  /// hàng loạt). Không throw. Trả các id CHƯA xoá được và lỗi đầu tiên gặp.
  Future<({List<String> failed, ApiException? error})> removeMany(List<ShoppingItem> items) async {
    final failed = <String>[];
    ApiException? error;
    for (final item in items) {
      try {
        final e = await remove(item);
        if (e == null) continue;
        error ??= e;
      } on ApiException catch (e) {
        error ??= e;
      } catch (_) {
        // Lỗi cục bộ (Drift) — vẫn tính là chưa xoá, không throw.
      }
      failed.add(item.id);
    }
    return (failed: failed, error: error);
  }

  /// "Xoá tất cả" món chưa mua — ONLINE-ONLY như [remove]. Thành công thì
  /// [sync] để dọn các row server đã xoá khỏi Drift.
  Future<({ShoppingClearResult? result, ApiException? error})> clearPending() async {
    final epoch = householdEpoch;
    if (!await _online()) return (result: null, error: NetworkException());
    try {
      final result = await _api.clearPending();
      if (!isStaleEpoch(epoch)) await sync();
      return (result: result, error: null);
    } on ApiException catch (e) {
      return (result: null, error: e);
    }
  }

  /// Đọc thẳng Drift — [items] đi qua stream nên có thể trễ ngay sau [sync].
  Future<List<ShoppingItem>> snapshot() async {
    final householdId = _session.householdId;
    return householdId == null ? const <ShoppingItem>[] : _dao.getAll(householdId);
  }

  Future<void> sync() async { await _sync(); }

  /// Như [sync] nhưng báo được thành/bại — luồng cần bản server mới nhất (vd.
  /// "Hoàn thành thêm món" dọn dòng của món đã xoá) không được làm trên cache cũ.
  Future<bool> refreshFromServer() async => await _online() && await _sync();

  Future<bool> _sync() async {
    final householdId = _session.householdId; if (householdId == null) return false;
    final epoch = householdEpoch;
    _syncsRunning++;
    try {
      await _drain(householdId);
      // Household đổi trong lúc drain → init() của household mới đã tự sync.
      if (isStaleEpoch(epoch)) return false;
      // Chụp row SYNCED TRƯỚC khi gửi list(): chỉ những row này mới được xoá
      // khi server không trả. Row thành SYNCED trong lúc list() bay (remap của
      // add() online / drain của sync khác) không có trong bản chụp server.
      final syncedBefore = <String>{for (final l in await _dao.getAll(householdId)) if (!l.isPendingSync) l.id};
      final serverItems = await _api.list(householdId);
      final seen = <String>{for (final i in serverItems) i.id};
      for (final item in serverItems) { final local = await _dao.getById(item.id); if (local == null || (!local.isPendingSync && !(_assignedDuringSync.contains(item.id) && item.version < local.version))) await _dao.upsert(item); }
      // Reconcile (§16 #16): row đã SYNCED mà server không còn trả (bị xoá ở
      // máy khác / danh sách sang tuần mới) → xoá cục bộ. Row PENDING_* giữ
      // nguyên để drain xử lý.
      for (final local in await _dao.getAll(householdId)) {
        if (!local.isPendingSync && syncedBefore.contains(local.id) && !seen.contains(local.id)) await _dao.delete(local.id);
      }
      return true;
    }
    // Household đổi trong lúc sync bay → lỗi của household cũ không được hiện ở household mới.
    on ApiException catch (e) { _setError(e, epoch); return false; }
    catch (error) { _setLoadError(error, epoch); return false; }
    finally { if (--_syncsRunning == 0) _assignedDuringSync.clear(); }
  }
  Future<void> _drain(String householdId) async {
    if (_draining) {
      return;
    }
    _draining = true;
    final epoch = householdEpoch;
    var requeued = false;
    try {
      for (final entry in await _dao.queue(householdId)) {
        // Household đổi giữa chừng (vd. logout → tài khoản khác) — token mới bị
        // từ chối sẽ khiến entry household cũ bị xoá nhầm; dừng, giữ queue.
        if (isStaleEpoch(epoch)) break;
        // Bản chụp hàng đợi có thể cũ: entry đã bị huỷ cặp trong lúc drain gửi
        // entry trước — gửi nó sẽ toggle server ngược ý người dùng.
        if (!await _dao.hasQueueEntry(entry.id)) continue;
        // Báo xung đột: dòng món có thể đã bị xoá — xử lý trước bước đọc row.
        if (entry.operation == kConflictReportOperation) {
          if (await _sendQueuedConflictReport(entry)) continue;
          break;
        }
        final item = await _dao.getById(entry.itemId);
        if (item == null) {
          await _dao.removeQueue(entry.id);
          continue;
        }
        final queuedPrice = entry.operation == 'CREATE'
            ? null
            : ((jsonDecode(entry.payload) as Map<String, dynamic>)['price'] as num?)?.toDouble();
        try {
          if (entry.operation == 'CREATE') {
            await _dao.remap(
              item.id,
              await _api.create(shoppingCreatePayload(item), householdId, idempotencyKey: item.id),
            );
          } else {
            final server = (await _api.toggle(item.id, entry.baseVersion!, householdId,
                    price: queuedPrice))
                .copyWith(syncStatus: ShoppingSyncStatus.synced);
            // Race: người dùng bỏ tick (huỷ cặp, xoá entry) ĐÚNG lúc entry này
            // đang bay → server đã nhận T1, ngược ý muốn. Xếp 1 toggle đảo lại
            // từ state server để server khớp ý người dùng ở lần drain kế.
            if (!await _dao.hasQueueEntry(entry.id)) {
              final revert = server.copyWith(
                status: server.status == ShoppingItemStatus.completed
                    ? ShoppingItemStatus.pending
                    : ShoppingItemStatus.completed,
                syncStatus: ShoppingSyncStatus.pendingToggle,
              );
              await _dao.upsert(revert);
              await _dao.enqueueToggle(revert, server);
              requeued = true;
              continue;
            }
            await _dao.upsert(server);
          }
          await _dao.removeQueue(entry.id);
        } on BusinessException catch (e) {
          if (isStaleEpoch(epoch)) break;
          // #55: cùng key nhưng nội dung khác — không tự retry, báo người dùng.
          // Bản đã tạo ở lần gửi đầu sẽ về qua list ở bước sync kế tiếp.
          if (e.code == 'ERR_IDEMPOTENCY_KEY_REUSED') {
            _setError(e, epoch);
            await _dao.removeQueue(entry.id);
            await _dao.delete(item.id);
            continue;
          }
          // CREATE bị từ chối vĩnh viễn (vd. đơn vị không hợp lệ, mất quyền) —
          // retry không bao giờ thành, giữ lại sẽ chặn MỌI entry phía sau.
          // Chỉ `ERR_IDEMPOTENCY_IN_PROGRESS` là tạm thời (request trước còn chạy).
          if (entry.operation == 'CREATE' && e.code != 'ERR_IDEMPOTENCY_IN_PROGRESS') {
            await _dropCreate(entry, item, e, epoch);
            continue;
          }
          if (await _dropStaleToggle(entry, item, e, queuedPrice, epoch)) continue;
          break;
        } on ValidationException catch (e) {
          if (isStaleEpoch(epoch)) break;
          if (entry.operation == 'CREATE') {
            await _dropCreate(entry, item, e, epoch);
            continue;
          }
          if (await _dropStaleToggle(entry, item, e, queuedPrice, epoch)) continue;
          break;
        } on ApiException catch (e) {
          if (isStaleEpoch(epoch)) break;
          if (await _dropStaleToggle(entry, item, e, queuedPrice, epoch)) continue;
          break;
        }
      }
    } finally {
      _draining = false;
    }
    // Household đổi giữa chừng (kể cả A→B→A): lần drain của household hiện tại
    // đã bị cờ `_draining` chặn — chạy bù.
    // Store đã dispose (unbind cũng tăng epoch) → không chạy bù.
    if (isStaleEpoch(epoch)) { final now = _session.householdId; if (now != null && isHouseholdBound) await _drain(now); return; }
    // Toggle đảo lại vừa xếp không nằm trong bản chụp hàng đợi ở trên — gửi
    // ngay, không chờ lần sync kế (có thể rất lâu nếu không có sự kiện nào).
    if (requeued) await _drain(householdId);
  }
  Future<void> _dropCreate(ShoppingSyncQueueEntry entry, ShoppingItem item, ApiException e, int epoch) async {
    if (!isStaleEpoch(epoch)) {
      runInAction(() {
        _error.value = e;
        _rejectedCreateName.value = item.name;
      });
      _errorTimer.restart(() => _error.value = null);
      _rejectedTimer.restart(() => _rejectedCreateName.value = null);
    }
    await _dao.removeQueue(entry.id);
    await _dao.delete(item.id);
  }

  /// AM-TB-4: entry toggle bị từ chối vì món đã đổi → bỏ entry, đưa row về
  /// SYNCED để `list()` ngay sau đó ghi đè bằng bản server; mất giá thì báo.
  Future<bool> _dropStaleToggle(ShoppingSyncQueueEntry entry, ShoppingItem item, ApiException e, double? queuedPrice, int epoch) async {
    if (entry.operation == 'CREATE') return false;
    // Món không còn (xoá ở máy khác) / danh sách đã sang tuần mới: entry vô
    // nghĩa — bỏ, xoá row cục bộ, KHÔNG kẹt hàng đợi (OD-20).
    // Row cục bộ đang COMPLETED = lần tick này là "đánh dấu đã mua" (bỏ tick
    // bị mất thì không có gì để hỏi).
    final buying = item.status == ShoppingItemStatus.completed;
    if (_isGone(e)) {
      await _dao.removeQueue(entry.id);
      await _dao.delete(item.id);
      if (queuedPrice != null) _markPriceLost(_goneReason(e), epoch);
      if (buying && !isStaleEpoch(epoch)) await _reportLostPurchase(item, e, queuedPrice);
      return true;
    }
    // Người khác đã mua rồi cất vào kho: không phải "gone" cũng không phải
    // "stale" nên trước đây trả false → drain dừng ở entry này mãi, kẹt mọi
    // entry phía sau. Xử lý như người khác mua trước.
    if (e.code == _alreadyInInventoryCode) {
      await _dao.removeQueue(entry.id);
      await _dao.upsert(item.copyWith(syncStatus: ShoppingSyncStatus.synced));
      if (buying && !isStaleEpoch(epoch)) await _reportLostPurchase(item, e, queuedPrice);
      return true;
    }
    if (!_isStaleToggle(e)) return false;
    // Món đổi ở nơi khác (sửa tên / bỏ tick) nhưng CHƯA ai mua: ý "đã mua" của
    // mình vẫn đúng — tick lại một lần theo version mới thay vì bỏ im lặng.
    final serverVersion = (e.details?['version'] as num?)?.toInt();
    if (buying && e.details?['status'] == 'PENDING' && serverVersion != null && !isStaleEpoch(epoch)) {
      try {
        final server = await _api.toggle(item.id, serverVersion, item.householdId, price: queuedPrice);
        await _dao.removeQueue(entry.id);
        await _dao.upsert(server.copyWith(syncStatus: ShoppingSyncStatus.synced));
        return true;
      } on ApiException {
        // Lại đổi lần nữa / người khác vừa mua — rơi xuống nhánh bỏ + báo bên dưới.
      }
    }
    await _dao.removeQueue(entry.id);
    await _dao.upsert(item.copyWith(syncStatus: ShoppingSyncStatus.synced));
    if (queuedPrice != null) _markPriceLost(PriceLostReason.stale, epoch);
    if (buying && !isStaleEpoch(epoch)) await _reportLostPurchase(item, e, queuedPrice);
    return true;
  }

  static const String _alreadyInInventoryCode = 'ERR_SHOP_ITEM_ALREADY_IN_INVENTORY';

  /// Lần tick "đã mua" bị mất: người khác mua trước (409 kèm người mua) hoặc
  /// món đã bị xoá (404 — vd xoá món ăn kéo theo đồ đi chợ). Báo BE để hộp thư
  /// của mình có thông báo "A đã mua X" với 2 lựa chọn đã lỡ mua / chưa mua.
  /// Mất mạng thì xếp hàng đợi, lần sync sau gửi lại. Không throw.
  Future<void> _reportLostPurchase(ShoppingItem item, ApiException e, double? price) async {
    final api = _conflictApi;
    if (api == null) return;
    final String reason;
    if (e.code == 'ERR_SHOP_ITEM_NOT_FOUND') {
      reason = 'REMOVED';
    } else if (e.code == 'ERR_SHOP_LIST_NOT_ACTIVE') {
      // Danh sách tuần trước đã đóng lúc mình offline — lần mua vẫn cần ghi lại.
      reason = 'LIST_CLOSED';
    } else if ((e.code == 'ERR_SHOP_ITEM_VERSION_CONFLICT' && e.details?['status'] == 'COMPLETED') ||
        e.code == _alreadyInInventoryCode) {
      reason = 'TAKEN';
    } else {
      // Sửa khác (đổi tên/số lượng), không phải "người khác đã mua".
      return;
    }
    final payload = <String, dynamic>{
      'reason': reason,
      'name': item.name,
      'quantity': item.quantity,
      'unit': item.unit,
      if (item.category != null) 'category': item.category,
      if (price != null) 'price': price,
      if (reason == 'TAKEN' && e.details?['completedBy'] != null) 'completedBy': e.details!['completedBy'],
    };
    try {
      await api.report(payload);
    } on NetworkException {
      await _dao.enqueueConflictReport(item, payload);
    } catch (_) {
      // BE từ chối (payload hỏng / mất quyền) — gửi lại cũng không thành.
    }
  }

  /// Gửi lại báo xung đột đã xếp hàng. `true` = xong (gửi được hoặc bỏ hẳn),
  /// `false` = vẫn mất mạng, dừng drain.
  Future<bool> _sendQueuedConflictReport(ShoppingSyncQueueEntry entry) async {
    final api = _conflictApi;
    if (api == null) { await _dao.removeQueue(entry.id); return true; }
    try {
      await api.report(jsonDecode(entry.payload) as Map<String, dynamic>);
    } on NetworkException {
      return false;
    } catch (_) {
      // Bị từ chối vĩnh viễn — bỏ, không chặn các entry phía sau.
    }
    await _dao.removeQueue(entry.id);
    return true;
  }
  /// Household đổi trong lúc request bay → lỗi/mất giá của household cũ KHÔNG
  /// hiện ở household mới (so epoch, OD-33).
  void _markPriceLost(PriceLostReason r, int epoch) {
    if (isStaleEpoch(epoch)) return;
    runInAction(() => _priceLost.add(r));
    _priceLostTimer.restart(_priceLost.clear);
  }
  void _setError(ApiException e, int epoch) {
    if (isStaleEpoch(epoch)) return;
    runInAction(() => _error.value = e);
    _errorTimer.restart(() => _error.value = null);
  }
  /// Tải lại / kéo để tải lại: ẩn ngay các cảnh báo tạm (lỗi thao tác, món
  /// thêm bị từ chối, giá bị mất) — không chờ hết [kTransientWarningDuration].
  void clearTransientWarnings() {
    _cancelWarningTimers();
    runInAction(() {
      _error.value = null;
      _rejectedCreateName.value = null;
      _priceLost.clear();
    });
  }
  /// Tải lại rồi đồng bộ — nút làm mới và kéo để tải lại dùng chung.
  Future<void> refresh() {
    clearTransientWarnings();
    return sync();
  }
  void _cancelWarningTimers() {
    _errorTimer.cancel();
    _rejectedTimer.cancel();
    _priceLostTimer.cancel();
  }
  static bool _isGone(ApiException e) => e.code == 'ERR_SHOP_ITEM_NOT_FOUND' || e.code == 'ERR_SHOP_LIST_NOT_ACTIVE';
  static PriceLostReason _goneReason(ApiException e) =>
      e.code == 'ERR_SHOP_LIST_NOT_ACTIVE' ? PriceLostReason.listClosed : PriceLostReason.itemDeleted;
  Future<bool> _online() async { try { return await _connectivity.isOnline(); } catch (_) { return true; } }
  Future<void> dispose() async { unbindHousehold(); _cancelWarningTimers(); await _itemsSub?.cancel(); await _connectivitySub?.cancel(); }
}
