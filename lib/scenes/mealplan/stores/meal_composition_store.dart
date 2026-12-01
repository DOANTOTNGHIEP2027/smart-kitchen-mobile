import 'dart:async';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mobx/mobx.dart';

import '../../../data/network/api_exception.dart';
import '../../../utils/transient_warning.dart';
import '../data/meal_composition_api.dart';
import '../domain/meal_composition.dart';
import 'meal_plan_store.dart';

/// Automatic composition owns its request lifecycle independently of week loading.
class MealCompositionStore {
  MealCompositionStore(this._api, this._plans, {FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();
  final MealCompositionApi _api;
  final MealPlanStore _plans;
  final FlutterSecureStorage _storage;
  final ObservableMap<String, CompositionContext> contexts = ObservableMap();
  final ObservableMap<String, bool> busy = ObservableMap();
  final ObservableMap<String, String> messages = ObservableMap();

  /// §15.2 — lần ghép gần nhất báo quá ít thực đơn vì chế độ ăn.
  final ObservableMap<String, DietRelax> dietRelax = ObservableMap();

  /// Người được áp chế độ ăn cho lần ghép sau; vắng = cả nhà.
  final Map<String, List<String>> _dietTargets = {};

  /// Đồng hồ tự ẩn kết quả/lỗi của từng bữa (RUNNING thì giữ nguyên).
  final Map<String, TransientWarningTimer> _messageTimers = {};
  final Map<String, Set<String>> _selected = {};
  final Observable<int> _selectionVersion = Observable(0);
  bool _disposed = false;
  String _key(String pid, String sid) => 'meal-compose:$pid:$sid';
  bool selected(String sid, String id) {
    _selectionVersion.value;
    return _selected[sid]?.contains(id) ?? false;
  }

  void toggle(String sid, String id, bool value) {
    final values = _selected.putIfAbsent(sid, () => {});
    if (value) {
      values.add(id);
    } else {
      values.remove(id);
    }
    runInAction(() => _selectionVersion.value++);
    unawaited(_saveExclusions(sid));
  }

  /// Lưu lựa chọn lên server ngay khi đổi: recipe-check, gợi ý từng món và bộ
  /// lọc dị ứng đọc lựa chọn ở server. Trước đây nó chỉ nằm trong bộ nhớ và chỉ
  /// đi theo lần "Tạo thực đơn" — người đã bỏ chọn vẫn bị xét dị ứng.
  Future<void> _saveExclusions(String sid) async {
    final pid = _plans.currentPlanId;
    final context = contexts[sid];
    if (pid == null || context == null) return;
    final chosen = _selected[sid] ?? {};
    List<String> notChosen(String kind) => context.diners
        .where((d) => d.kind == kind && !chosen.contains(d.id))
        .map((d) => d.id)
        .toList();
    try {
      await _api.saveDinerExclusions(
        pid,
        sid,
        dependents: notChosen('DEPENDENT'),
        guests: notChosen('GUEST'),
      );
    } on ApiException catch (e) {
      _message(sid, e.code);
    } catch (_) {
      // Mất mạng: lần "Tạo thực đơn" sau vẫn gửi đúng lựa chọn và server lưu lại.
    }
  }

  /// Bỏ chọn người đã bị loại ở server (đổi từ máy khác / phiên trước).
  Future<void> _applyServerExclusions(String pid, String sid) async {
    final Set<String> excluded;
    try {
      excluded = await _api.dinerExclusions(pid, sid);
    } catch (_) {
      return; // Giữ lựa chọn hiện có — không chặn việc mở màn.
    }
    if (_disposed || pid != _plans.currentPlanId || excluded.isEmpty) return;
    _selected.putIfAbsent(sid, () => {}).removeAll(excluded);
    runInAction(() => _selectionVersion.value++);
  }

  Future<void> load(String sid) async {
    final pid = _plans.currentPlanId;
    if (pid == null || busy[sid] == true) return;
    // Mở lại / tải lại: bỏ kết quả cũ, trạng thái còn đúng sẽ được đặt lại.
    _messageTimers.remove(sid)?.cancel();
    runInAction(() {
      busy[sid] = true;
      messages.remove(sid);
    });
    try {
      final context = await _api.context(pid, sid);
      if (_disposed || pid != _plans.currentPlanId) return;
      _updateContext(sid, context);
      await _applyServerExclusions(pid, sid);
      await _recover(pid, sid);
    } on ApiException catch (e) {
      _message(sid, e.code);
    } catch (_) {
      _message(sid, 'ERR_MEAL_COMPOSITION_FAILED');
    } finally {
      if (!_disposed) runInAction(() => busy[sid] = false);
    }
  }

  /// Ghép lại chỉ áp chế độ ăn của [dinerIds] (dị ứng vẫn tính mọi người).
  Future<void> regenerateForDiets(
    String sid,
    List<String> dinerIds, {
    required bool replaceExisting,
  }) {
    _dietTargets[sid] = dinerIds;
    return generate(sid, replaceExisting: replaceExisting);
  }

  Future<void> generate(String sid, {required bool replaceExisting}) async {
    final pid = _plans.currentPlanId;
    final context = contexts[sid];
    if (pid == null ||
        context == null ||
        busy[sid] == true ||
        _plans.isConfirmed) {
      return;
    }
    _messageTimers.remove(sid)?.cancel();
    runInAction(() {
      busy[sid] = true;
      messages.remove(sid);
    });
    try {
      if (await _recover(pid, sid)) return;
      final random = Random.secure();
      final bytes = List<int>.generate(16, (_) => random.nextInt(256));
      bytes[6] = (bytes[6] & 15) | 64;
      bytes[8] = (bytes[8] & 63) | 128;
      final hex = bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
      final rid =
          '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
      await _storage.write(key: _key(pid, sid), value: rid);
      final chosen = _selected[sid] ?? {};
      final receipt = await _api.generate(
        pid,
        sid,
        requestId: rid,
        version: context.version,
        replaceExisting: replaceExisting,
        dependents: context.diners
            .where((d) => d.kind == 'DEPENDENT' && chosen.contains(d.id))
            .map((d) => d.id)
            .toList(),
        guests: context.diners
            .where((d) => d.kind == 'GUEST' && chosen.contains(d.id))
            .map((d) => d.id)
            .toList(),
        dietTargets: _dietTargets[sid],
      );
      await _accept(pid, sid, receipt);
    } on ApiException catch (e) {
      _message(sid, e.code);
      // Keep the durable request ID: the server may have committed after a lost response.
      try {
        await _recover(pid, sid);
      } on ApiException catch (_) {
        /* Retry explicitly on next open/tap. */
      }
    } catch (_) {
      _message(sid, 'ERR_MEAL_COMPOSITION_FAILED');
    } finally {
      if (!_disposed) runInAction(() => busy[sid] = false);
    }
  }

  Future<bool> _recover(String pid, String sid) async {
    final rid = await _storage.read(key: _key(pid, sid));
    if (rid == null) return false;
    try {
      await _accept(pid, sid, await _api.read(pid, sid, rid));
    } on ApiException catch (e) {
      if (e.code == 'ERR_MEAL_COMPOSITION_NOT_FOUND') {
        await _storage.delete(key: _key(pid, sid));
        return false;
      }
      rethrow;
    }
    return true;
  }

  Future<void> _accept(
    String pid,
    String sid,
    CompositionReceipt receipt,
  ) async {
    if (_disposed || pid != _plans.currentPlanId) return;
    _message(sid, receipt.status);
    final relax = receipt.menu?.dietRelax;
    runInAction(() {
      if (relax != null) {
        dietRelax[sid] = relax;
      } else {
        dietRelax.remove(sid);
      }
    });
    try {
      if (receipt.status == 'APPLIED' && !await _plans.refreshPlan()) {
        _message(sid, 'APPLIED_SYNC_PENDING');
        return;
      }
      if (receipt.terminal) {
        final context = await _api.context(pid, sid);
        if (!_disposed && pid == _plans.currentPlanId) {
          _updateContext(sid, context);
          // Retain the journal until both the calendar and context reconcile.
          await _storage.delete(key: _key(pid, sid));
        }
      }
    } catch (_) {
      if (receipt.status != 'APPLIED') rethrow;
      // The server already saved the menu. Retrying must only reload it.
      _message(sid, 'APPLIED_SYNC_PENDING');
    }
  }

  void _updateContext(String sid, CompositionContext context) {
    final previous = contexts[sid]?.diners ?? [];
    final current = context.diners.where((d) => d.kind != 'MEMBER');
    final values = _selected.putIfAbsent(sid, () => {});
    values.retainAll(current.map((d) => d.id));
    for (final diner in current) {
      if (!previous.any((d) => d.id == diner.id && d.kind == diner.kind)) {
        values.add(diner.id);
      }
    }
    runInAction(() {
      contexts[sid] = context;
      _selectionVersion.value++;
    });
  }

  void _message(String sid, String code) {
    if (_disposed) return;
    runInAction(() => messages[sid] = code);
    // Đang chạy là trạng thái — giữ tới khi có kết quả. Kết quả/lỗi (FAILED,
    // ERR_*, STALE, INCOMPLETE, APPLIED_SYNC_PENDING...) là cảnh báo tạm.
    if (code == 'RUNNING') {
      _messageTimers.remove(sid)?.cancel();
      return;
    }
    _messageTimers.putIfAbsent(sid, TransientWarningTimer.new).restart(() {
      if (messages[sid] == code) messages.remove(sid);
    });
  }

  /// Ẩn ngay mọi kết quả/lỗi tạm (giữ RUNNING) — dùng khi tải lại.
  void clearTransientWarnings() {
    for (final timer in _messageTimers.values) {
      timer.cancel();
    }
    _messageTimers.clear();
    runInAction(() => messages.removeWhere((_, code) => code != 'RUNNING'));
  }

  void dispose() {
    _disposed = true;
    for (final timer in _messageTimers.values) {
      timer.cancel();
    }
    _messageTimers.clear();
  }
}
