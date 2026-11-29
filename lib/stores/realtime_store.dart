import 'dart:async';

import 'package:mobx/mobx.dart';

import '../data/realtime/realtime_service.dart';
import '../data/realtime/ws_event_envelope.dart';
import '../services/connectivity_service.dart';
import 'session_store.dart';

/// MobX store quản lý trạng thái realtime WebSocket (FE-3 #49).
///
/// Đóng vai trò điều phối giữa [RealtimeService] (transport) và phần còn lại
/// của app (UI, các feature store). Feature store (ví dụ InventoryStore ở FE-4)
/// subscribe [events] để nhận update realtime; không cần biết WS details.
///
/// **Lifecycle:**
/// - Được tạo trong `bootstrap()` và đăng ký permanent.
/// - `init()` gọi SAU `runApp` (frame đầu, #93 §5.4) — nếu user đã auth thì
///   connect ngay, nếu không thì chờ [onAuthChanged]. `init()` idempotent:
///   gọi lại trả về đúng lần đầu, không đăng ký reaction/subscription lần hai.
/// - `onAuthChanged()` được gọi bởi reaction auth DUY NHẤT do `init()` đăng ký.
/// - `dispose()` được gọi khi app đóng.
///
/// Không dùng codegen MobX (`part '*.g.dart'`) vì chỉ cần 1 observable đơn giản
/// — bám pattern thủ công hiện tại của project.
class RealtimeStore {
  RealtimeStore({
    required RealtimeService realtimeService,
    required ConnectivityService connectivityService,
    required SessionStore sessionStore,
  })  : _service = realtimeService,
        _connectivity = connectivityService,
        _session = sessionStore;

  final RealtimeService _service;
  final ConnectivityService _connectivity;
  final SessionStore _session;

  final Observable<WsConnectionState> _connectionState =
      Observable<WsConnectionState>(WsConnectionState.disconnected);
  final Observable<WsEventEnvelope?> _lastEvent =
      Observable<WsEventEnvelope?>(null);

  StreamSubscription<WsConnectionState>? _stateSub;
  StreamSubscription<WsEventEnvelope>? _eventSub;
  StreamSubscription<void>? _connectivitySub;
  StreamSubscription<void>? _reconnectedSub;
  StreamSubscription<void>? _authExpiredSub;
  ReactionDisposer? _authReactionDisposer;
  Future<void>? _initFuture;
  final _resyncController = StreamController<void>.broadcast();

  /// Trạng thái kết nối WS hiện tại — dùng cho UI indicator.
  WsConnectionState get connectionState => _connectionState.value;

  /// Stream event nhận được — feature store subscribe để cập nhật dữ liệu.
  Stream<WsEventEnvelope> get events => _service.events;

  /// Phát khi dữ liệu realtime có thể đã lỡ: WS vừa kết nối lại, hoặc app vừa
  /// quay lại từ nền. Feature store nghe để tải lại REST — backend không phát
  /// lại event đã lỡ.
  Stream<void> get resync => _resyncController.stream;

  /// Gọi khi app quay lại foreground: nối lại WS nếu đã rớt, và yêu cầu các
  /// màn tải lại (socket có thể vẫn "connected" nhưng đã lỡ event lúc ở nền).
  void onAppResumed() {
    final householdId = _session.householdId;
    if (_session.isAuthenticated &&
        householdId != null &&
        _connectionState.value != WsConnectionState.connected) {
      unawaited(_service.connect(householdId));
    }
    if (!_resyncController.isClosed) _resyncController.add(null);
  }

  /// Event cuối cùng nhận được (null nếu chưa có) — dùng để debug/test.
  WsEventEnvelope? get lastEvent => _lastEvent.value;

  /// Khởi tạo: bắt đầu lắng nghe connectivity và kết nối nếu đã có household.
  ///
  /// Single-flight + idempotent (#93 §5.4 bất biến 3): mọi lần gọi sau trả về
  /// future của lần đầu.
  Future<void> init() => _initFuture ??= _init();

  Future<void> _init() async {
    // Lắng nghe trạng thái connection từ service
    _stateSub = _service.connectionState.listen((state) {
      runInAction(() => _connectionState.value = state);
    });

    // Forward event để các store khác subscribe qua [events]
    _eventSub = _service.events.listen((event) {
      runInAction(() => _lastEvent.value = event);
    });

    _reconnectedSub = _service.reconnected.listen((_) {
      if (!_resyncController.isClosed) _resyncController.add(null);
    });

    // Token hết hạn (TTL 15 phút): refresh rồi nối lại. Không có bước này app
    // để yên quá 15 phút sẽ không nhận event nào cho tới lần gọi REST kế tiếp.
    _authExpiredSub = _service.authExpired.listen((_) async {
      await _session.refreshClaims();
      final householdId = _session.householdId;
      if (_session.isAuthenticated && householdId != null) {
        await _service.connect(householdId);
      }
    });

    // Reconnect khi mạng khôi phục
    _connectivitySub = _connectivity.onConnectivityRestored.listen((_) {
      final householdId = _session.householdId;
      if (householdId != null &&
          _connectionState.value != WsConnectionState.connected) {
        _service.connect(householdId);
      }
    });

    _authReactionDisposer = reaction<(bool, String?)>(
      (_) => (_session.isAuthenticated, _session.householdId),
      (_) => unawaited(onAuthChanged()),
    );

    // Connect ngay nếu đã authenticated và có household
    final householdId = _session.householdId;
    if (_session.isAuthenticated && householdId != null) {
      await _service.connect(householdId);
    }
  }

  /// Gọi khi auth state thay đổi (login / logout / household joined).
  Future<void> onAuthChanged() async {
    final householdId = _session.householdId;
    if (_session.isAuthenticated && householdId != null) {
      await _service.connect(householdId);
    } else {
      await _service.disconnect();
    }
  }

  Future<void> dispose() async {
    _authReactionDisposer?.call();
    await _stateSub?.cancel();
    await _eventSub?.cancel();
    await _connectivitySub?.cancel();
    await _reconnectedSub?.cancel();
    await _authExpiredSub?.cancel();
    await _resyncController.close();
    await _service.dispose();
  }
}
