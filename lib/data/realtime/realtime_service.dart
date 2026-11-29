import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../app/env_config.dart';
import '../auth/token_storage.dart';
import 'stomp_minimal.dart';
import 'ws_event_envelope.dart';

/// Trạng thái kết nối WebSocket.
enum WsConnectionState {
  disconnected,
  connecting,
  connected,
  reconnecting,
}

/// #93 §5.5 F2 — thời gian tối đa chờ `WebSocketChannel.ready`. Bằng
/// `connectTimeout` của `DioClient`; quá hạn thì đóng socket mồ côi và
/// reconnect theo backoff như lỗi kết nối thường.
const Duration kWsReadyTimeout = Duration(seconds: 10);

/// Service quản lý vòng đời WebSocket STOMP cho FE-3 (#49).
///
/// Trách nhiệm:
/// - Kết nối raw WS tới `{wsBaseUrl}/ws`. `wsBaseUrl` đã gồm context-path `/api`
///   nên endpoint thật là `{host}/api/ws` (xem `redis-cache-ws-baseline.md` §6:
///   Spring Boot tiền tố `server.servlet.context-path=/api` vào mọi mapping kể
///   cả WebSocket — WebSocketConfig.java chỉ đăng ký tại `/ws`).
/// - Gửi STOMP CONNECT với Bearer token trong native header.
/// - Subscribe các topic của household.
/// - Reconnect tự động với exponential backoff khi mất kết nối.
/// - Dedupe event theo `eventId` (at-least-once delivery từ backend).
/// - Phát event qua [events] stream để các consumer đăng ký.
/// - Không biết gì về nghiệp vụ inventory/vote/shopping — chỉ là transport.
///
/// **Luồng kết nối (bám redis-cache-ws-baseline.md §3.2):**
/// 1. HTTP GET /api/ws  Upgrade: websocket  (NOT mang Authorization header)
/// 2. STOMP CONNECT native-header Authorization: Bearer `<access_token>`
/// 3. Server trả CONNECTED
/// 4. Client SUBSCRIBE /topic/household/{id}/inventory (và vote, shopping)
///
/// **Edge cases đã xử lý:**
/// - Token hết hạn (TTL 900s): [TokenStorage] quản lý access token in-memory;
///   service luôn đọc token mới nhất từ [_tokenStorage.accessToken] trước mỗi
///   lần kết nối — nếu DioClient đã silent-refresh thì token sẽ mới.
/// - Mất kết nối: reconnect với backoff 2s → 4s → 8s → ... tối đa 60s.
/// - Duplicate event: [_seenEventIds] giữ N id gần nhất để dedupe.
/// - Stream error bất ngờ từ WebSocket channel: bắt và trigger reconnect.
/// - [dispose] được gọi (app đóng): huỷ mọi timer và stream.
class RealtimeService {
  RealtimeService({
    required TokenStorage tokenStorage,
    String? wsBaseUrl,
    bool enabled = true,
    WebSocketChannel Function(Uri uri)? channelFactory,
    Duration readyTimeout = kWsReadyTimeout,
  })  : _tokenStorage = tokenStorage,
        _wsBaseUrl = wsBaseUrl ?? _defaultWsBaseUrl(),
        _enabled = enabled,
        _channelFactory = channelFactory ?? WebSocketChannel.connect,
        _readyTimeout = readyTimeout;

  final TokenStorage _tokenStorage;
  final String _wsBaseUrl;
  final bool _enabled;
  final WebSocketChannel Function(Uri uri) _channelFactory;
  final Duration _readyTimeout;

  /// #93 §5.4 bất biến 6 — single-flight: lần `connect()` đang chạy và
  /// household của nó. Cùng household thì dùng lại future, không mở socket 2.
  Future<void>? _inFlight;
  String? _inFlightHousehold;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _channelSub;

  final _stateController = StreamController<WsConnectionState>.broadcast();
  final _eventController = StreamController<WsEventEnvelope>.broadcast();
  final _reconnectedController = StreamController<void>.broadcast();
  final _authExpiredController = StreamController<void>.broadcast();

  /// Đã từng CONNECTED trong phiên household này — lần CONNECTED sau là
  /// reconnect và có thể đã lỡ event trong lúc mất kết nối.
  bool _connectedOnce = false;

  /// Heartbeat (chỉ chạy khi server đồng ý trong CONNECTED).
  Timer? _heartbeatTimer;
  DateTime _lastFrameAt = DateTime.now();

  WsConnectionState _state = WsConnectionState.disconnected;
  String? _currentHouseholdId;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;

  /// Set dedupe giữ tối đa [_maxSeen] eventId gần nhất.
  final Set<String> _seenEventIds = <String>{};
  static const int _maxSeen = 500;

  /// Stream trạng thái kết nối — dùng cho UI indicator.
  Stream<WsConnectionState> get connectionState => _stateController.stream;

  /// Stream event nghiệp vụ đã qua dedupe — consumer subscribe để nhận update.
  Stream<WsEventEnvelope> get events => _eventController.stream;

  WsConnectionState get currentState => _state;

  /// Phát khi kết nối LẠI thành công. Backend không phát lại event đã lỡ
  /// (shopping/mealplan không có outbox) — consumer phải tự tải lại REST.
  Stream<void> get reconnected => _reconnectedController.stream;

  /// Phát khi server từ chối vì access token hết hạn/không hợp lệ (STOMP ERROR
  /// `ERR_WS_UNAUTHORIZED…` hoặc close code 4001 của `WsSessionReaper`). Service
  /// KHÔNG tự retry với token cũ — người nghe refresh token rồi gọi [connect].
  Stream<void> get authExpired => _authExpiredController.stream;

  // ── Public API ────────────────────────────────────────────────────────────

  /// Kết nối và subscribe các topic của [householdId].
  /// Nếu đang kết nối với household khác, disconnect trước.
  Future<void> connect(String householdId) async {
    if (!_enabled) {
      // Demo mode có transport no-op: không mở socket, không retry và cũng
      // không giả event. Feature store vẫn có một stream hợp lệ để đăng ký.
      _currentHouseholdId = householdId;
      _cancelReconnect();
      _setState(WsConnectionState.disconnected);
      return;
    }
    if (_currentHouseholdId == householdId &&
        _state == WsConnectionState.connected) {
      return; // đã connected đúng household, không làm gì
    }
    final inFlight = _inFlight;
    if (inFlight != null &&
        _inFlightHousehold == householdId &&
        _currentHouseholdId == householdId) {
      return inFlight; // đang connect đúng household — dùng chung lần đó
    }
    if (_currentHouseholdId != householdId) _connectedOnce = false;
    _currentHouseholdId = householdId;
    _cancelReconnect();
    _reconnectAttempts = 0;
    final future = _connect();
    _inFlight = future;
    _inFlightHousehold = householdId;
    try {
      await future;
    } finally {
      if (identical(_inFlight, future)) {
        _inFlight = null;
        _inFlightHousehold = null;
      }
    }
  }

  /// Ngắt kết nối và dừng reconnect.
  Future<void> disconnect() async {
    _currentHouseholdId = null;
    _connectedOnce = false;
    // HIGH-1 (review v3): lần connect đang chờ `ready` đã bị huỷ — không cho
    // connect() sau đó (login lại cùng Nhà) dùng lại future chết của nó.
    _inFlight = null;
    _inFlightHousehold = null;
    _cancelReconnect();
    await _closeChannel(sendDisconnect: true);
    _setState(WsConnectionState.disconnected);
  }

  /// Giải phóng tài nguyên — gọi khi app đóng.
  Future<void> dispose() async {
    await disconnect();
    await _stateController.close();
    await _eventController.close();
    await _reconnectedController.close();
    await _authExpiredController.close();
  }

  // ── Private: connection lifecycle ─────────────────────────────────────────

  Future<void> _connect() async {
    final householdId = _currentHouseholdId;
    if (householdId == null) return;

    final token = _tokenStorage.accessToken;
    if (token == null) {
      developer.log(
        'RealtimeService: chưa có access token, bỏ qua kết nối',
        name: 'RealtimeService',
      );
      return;
    }

    _setState(_reconnectAttempts == 0
        ? WsConnectionState.connecting
        : WsConnectionState.reconnecting);

    await _closeChannel(sendDisconnect: false);

    final uri = Uri.parse('$_wsBaseUrl/ws');
    final WebSocketChannel channel;
    try {
      channel = _channelFactory(uri);
    } catch (e) {
      developer.log(
        'RealtimeService: không kết nối được WS: $e',
        name: 'RealtimeService',
      );
      _scheduleReconnect();
      return;
    }
    _channel = channel;
    try {
      await channel.ready.timeout(_readyTimeout);
    } on TimeoutException {
      // Đóng socket mồ côi, KHÔNG await (close có thể chỉ xong khi socket mở).
      unawaited(channel.sink.close().catchError((_) {}));
      // Đã bị disconnect()/connect(h2) thay → lần mới hơn sở hữu state.
      if (!identical(_channel, channel)) return;
      _channel = null;
      developer.log(
        'RealtimeService: WS ready quá $_readyTimeout',
        name: 'RealtimeService',
      );
      _scheduleReconnect();
      return;
    } catch (e) {
      unawaited(channel.sink.close().catchError((_) {}));
      if (!identical(_channel, channel)) return;
      _channel = null;
      developer.log(
        'RealtimeService: không kết nối được WS: $e',
        name: 'RealtimeService',
      );
      _scheduleReconnect();
      return;
    }
    // #93 §5.5 (R3-04): sau await, channel có thể đã bị thay (đổi Nhà) hoặc
    // xoá (logout) → channel mở muộn chỉ bị đóng, không subscribe.
    if (!identical(_channel, channel)) {
      unawaited(channel.sink.close().catchError((_) {}));
      return;
    }

    // Gửi STOMP CONNECT — token trong native header, không phải HTTP header
    channel.sink.add(buildConnect(token));

    _channelSub = channel.stream.listen(
      _onMessage,
      onError: _onChannelError,
      onDone: () => _onChannelDone(channel.closeCode),
      cancelOnError: false,
    );
  }

  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    _lastFrameAt = DateTime.now();

    final frame = parseFrame(raw);
    switch (frame) {
      case StompConnected():
        developer.log(
          'RealtimeService: STOMP CONNECTED, subscribing household=$_currentHouseholdId',
          name: 'RealtimeService',
        );
        _reconnectAttempts = 0;
        _setState(WsConnectionState.connected);
        _subscribeHousehold(_currentHouseholdId!);
        _startHeartbeat(frame);
        if (_connectedOnce && !_reconnectedController.isClosed) {
          _reconnectedController.add(null);
        }
        _connectedOnce = true;
      case StompMessage():
        _handleStompMessage(frame);
      case StompError():
        developer.log(
          'RealtimeService: STOMP ERROR: ${frame.message}',
          name: 'RealtimeService',
        );
        // Backend gửi "ERR_WS_UNAUTHORIZED: access token không hợp lệ" — so
        // bằng tiền tố, so bằng nguyên chuỗi thì không bao giờ khớp.
        if (frame.message.startsWith('ERR_WS_UNAUTHORIZED')) {
          _onAuthExpired();
          return;
        }
        _scheduleReconnect();
      case StompUnknown():
        // Heartbeat hoặc frame không nhận ra — bỏ qua
        break;
    }
  }

  void _handleStompMessage(StompMessage frame) {
    var envelope = WsEventEnvelope.tryParse(frame.body);
    if (envelope == null) {
      // `/vote`, `/shopping`, `/mealplan` mang payload PHẲNG (không bọc
      // envelope) — thiết kế meal-plan-voting-ws-events.md / shopping-ws-fcm.md.
      // Bọc vào envelope để đi cùng pipeline dedupe + forward như `/inventory`.
      // Trước đây chỉ `/vote` được bọc nên mọi event đi chợ bị bỏ — máy khác
      // trong nhà chỉ thấy thay đổi khi tự kéo làm mới.
      if (frame.destination.endsWith('/vote')) {
        envelope = WsEventEnvelope.tryParseFlat(frame.body);
      } else if (frame.destination.endsWith('/shopping')) {
        envelope = WsEventEnvelope.tryParseFlat(frame.body, typePrefix: 'SHOPPING_');
      } else if (frame.destination.endsWith('/mealplan')) {
        envelope = WsEventEnvelope.tryParseFlat(frame.body, typePrefix: 'MEALPLAN_');
      }
      if (envelope == null) {
        developer.log(
          'RealtimeService: không parse được WS event body từ ${frame.destination}',
          name: 'RealtimeService',
        );
        return;
      }
    }

    // Dedupe theo eventId (at-least-once từ backend)
    if (_seenEventIds.contains(envelope.eventId)) {
      return;
    }
    if (_seenEventIds.length >= _maxSeen) {
      // Xoá oldest bằng cách remove first — Set giữ insertion order
      _seenEventIds.remove(_seenEventIds.first);
    }
    _seenEventIds.add(envelope.eventId);

    if (!_eventController.isClosed) {
      _eventController.add(envelope);
    }
  }

  void _subscribeHousehold(String householdId) {
    final topics = <String>[
      '/topic/household/$householdId/inventory',
      '/topic/household/$householdId/shopping',
      '/topic/household/$householdId/mealplan',
    ];
    for (int i = 0; i < topics.length; i++) {
      _channel?.sink.add(buildSubscribe(
        id: 'sub-$i',
        destination: topics[i],
      ));
    }
  }

  void _onChannelError(Object error) {
    developer.log(
      'RealtimeService: WS channel error: $error',
      name: 'RealtimeService',
    );
    _scheduleReconnect();
  }

  /// Close code `WsSessionReaper` dùng khi access token hết hạn.
  static const int _closeTokenExpired = 4001;

  void _onChannelDone([int? closeCode]) {
    developer.log(
      'RealtimeService: WS channel đóng (onDone, code=$closeCode)',
      name: 'RealtimeService',
    );
    _stopHeartbeat();
    if (closeCode == _closeTokenExpired && _currentHouseholdId != null) {
      _onAuthExpired();
      return;
    }
    if (_currentHouseholdId != null) {
      _scheduleReconnect();
    } else {
      _setState(WsConnectionState.disconnected);
    }
  }

  // ── Private: reconnect ────────────────────────────────────────────────────

  static const int _maxBackoffSeconds = 60;

  void _scheduleReconnect() {
    if (_currentHouseholdId == null) return; // disconnect() đã được gọi
    _cancelReconnect();

    final delay = Duration(
      seconds: _clamp(
        _pow2(_reconnectAttempts),
        min: 2,
        max: _maxBackoffSeconds,
      ),
    );
    _reconnectAttempts++;

    developer.log(
      'RealtimeService: reconnect sau ${delay.inSeconds}s (attempt=$_reconnectAttempts)',
      name: 'RealtimeService',
    );

    _reconnectTimer = Timer(delay, () {
      if (_currentHouseholdId != null) _connect();
    });
  }

  void _cancelReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  /// Token hết hạn: retry với cùng token chỉ lặp lỗi (backoff tới 60s) — dừng
  /// và báo người nghe refresh rồi [connect] lại.
  void _onAuthExpired() {
    _cancelReconnect();
    _stopHeartbeat();
    unawaited(_closeChannel(sendDisconnect: false));
    _setState(WsConnectionState.disconnected);
    if (!_authExpiredController.isClosed) _authExpiredController.add(null);
  }

  // ── Private: heartbeat ────────────────────────────────────────────────────

  /// Im lặng quá chừng này (3 chu kỳ server) thì coi socket đã chết.
  static const Duration _heartbeatTimeout =
      Duration(milliseconds: kStompHeartbeatMs * 3);

  void _startHeartbeat(StompConnected frame) {
    _stopHeartbeat();
    final sends = frame.serverExpectsHeartbeat;
    final watches = frame.serverSendsHeartbeat;
    // Backend cũ (0,0): không gửi gì, không canh gì — hành vi như trước.
    if (!sends && !watches) return;
    _lastFrameAt = DateTime.now();
    _heartbeatTimer = Timer.periodic(
      const Duration(milliseconds: kStompHeartbeatMs),
      (_) {
        if (watches &&
            DateTime.now().difference(_lastFrameAt) > _heartbeatTimeout) {
          developer.log(
            'RealtimeService: quá ${_heartbeatTimeout.inSeconds}s không nhận gì — reconnect',
            name: 'RealtimeService',
          );
          _stopHeartbeat();
          unawaited(_closeChannel(sendDisconnect: false));
          _scheduleReconnect();
          return;
        }
        if (sends) {
          try {
            _channel?.sink.add(kStompHeartbeatFrame);
          } catch (_) {
            // Channel đã đóng — onDone sẽ lo reconnect.
          }
        }
      },
    );
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  /// MEDIUM-1 (review v3): tách channel khỏi service NGAY (đồng bộ) rồi mới
  /// await — để guard `identical` sau `ready` luôn thấy channel đã bị thay.
  /// KHÔNG await `sink.close()`: với `web_socket_channel`, channel chưa mở thì
  /// future đó không bao giờ xong (treo disconnect/dispose/connect(h2)).
  Future<void> _closeChannel({required bool sendDisconnect}) async {
    _stopHeartbeat();
    final channel = _channel;
    final sub = _channelSub;
    _channel = null;
    _channelSub = null;
    // Chỉ gửi DISCONNECT khi đã subscribe (channel đã mở) — tránh đệm frame
    // DISCONNECT vào channel chưa mở.
    if (sendDisconnect && channel != null && sub != null) {
      try {
        channel.sink.add(buildDisconnect());
      } catch (_) {
        // Có thể đã đóng rồi — bỏ qua
      }
    }
    await sub?.cancel();
    if (channel != null) {
      unawaited(channel.sink.close().catchError((Object e) {
        developer.log(
          'RealtimeService: lỗi khi đóng WS: $e',
          name: 'RealtimeService',
        );
      }));
    }
  }

  // ── Private: helpers ──────────────────────────────────────────────────────

  void _setState(WsConnectionState newState) {
    if (_state == newState) return;
    _state = newState;
    if (!_stateController.isClosed) {
      _stateController.add(newState);
    }
  }

  static int _pow2(int n) => n <= 0 ? 1 : 1 << n; // 2^n

  static int _clamp(int value, {required int min, required int max}) {
    if (value < min) return min;
    if (value > max) return max;
    return value;
  }

  /// Build WS base URL từ API base URL: `http://host:8080` → `ws://host:8080/api`.
  ///
  /// Endpoint thật là `ws://{host}:8080/api/ws` — BẮT BUỘC đủ context-path `/api`
  /// (Spring Boot tự tiền tố `server.servlet.context-path=/api` vào mọi mapping,
  /// kể cả `/ws` do `WebSocketConfig.java` đăng ký). Xem
  /// `docs/design/backend-server/redis-cache-ws-baseline.md` §6: "URL `ws://{host}:8080/api/ws`
  /// — **có** `/api`". `_connect()` sau đó nối thêm `/ws` để ra endpoint hoàn chỉnh.
  ///
  /// [EnvConfig.apiBaseUrl] thường là `http://host:8080` (không kém `/api`); nếu gặp
  /// base đã có sẵn `/api` thì không thêm lần thứ hai.
  static String _defaultWsBaseUrl() {
    return wsBaseUrlFrom(EnvConfig.apiBaseUrl);
  }

  /// Biến đổi API base URL sang WS base URL gồm đủ context-path `/api`.
  ///
  /// - `http://host:8080`   → `ws://host:8080/api`
  /// - `https://host:8080/  → `wss://host:8080/api` (HTTPS phải đi WS mã hoá — `ws://` bị
  ///   reverse proxy chuyển hướng 308 và bị Android chặn cleartext)
  /// - `http://host:8080/api` (đã có sẵn) → `ws://host:8080/api` (không thêm lần 2)
  @visibleForTesting
  static String wsBaseUrlFrom(String apiBaseUrl) {
    var ws = apiBaseUrl
        .replaceFirst(RegExp(r'^https'), 'wss')
        .replaceFirst(RegExp(r'^http(?!s)'), 'ws');
    final base = ws.replaceFirst(RegExp(r'/$'), '');
    return base.endsWith('/api') ? base : '$base/api';
  }
}
