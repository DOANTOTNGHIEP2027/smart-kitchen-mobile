/// Parser/builder STOMP frame tối thiểu cho FE-3 (#49).
///
/// Backend dùng raw WebSocket endpoint `/api/ws` — KHÔNG có SockJS (quyết định
/// D3 trong `redis-cache-ws-baseline.md`). Chỉ cần 3 frame gửi đi (CONNECT,
/// SUBSCRIBE, DISCONNECT) và xử lý 4 frame nhận về (CONNECTED, MESSAGE, ERROR,
/// HEARTBEAT). Frame phải kết thúc bằng null byte `\0` theo đặc tả STOMP 1.2.
///
/// REF: `WebSocketConfig.java` — heartbeat 10s/10s (thương lượng theo CONNECT),
/// không SockJS, broker prefix `/topic`, KHÔNG có `/app` prefix.
library;

/// Chu kỳ heartbeat client xin (ms): gửi EOL mỗi 10s, mong server gửi mỗi 10s.
const int kStompHeartbeatMs = 10000;

/// Heartbeat client gửi đi — một EOL trần (STOMP 1.2 §Heart-beating).
const String kStompHeartbeatFrame = '\n';

/// Gửi: CONNECT với Bearer token trong native header `Authorization`.
///
/// Backend doc (redis-cache-ws-baseline.md §3.2 bước 2):
/// "STOMP CONNECT header: Authorization: Bearer `<access_token>`"
/// Đây là STOMP native header, KHÔNG phải HTTP header.
///
/// Xin heartbeat 2 chiều: không có nó, socket nửa mở trên mạng di động trông
/// vẫn "connected" mà không nhận event nào trong nhiều phút.
String buildConnect(String accessToken) {
  return 'CONNECT\naccept-version:1.2\nheart-beat:$kStompHeartbeatMs,$kStompHeartbeatMs\nAuthorization:Bearer $accessToken\n\n\x00';
}

/// Gửi: SUBSCRIBE một topic.
String buildSubscribe({required String id, required String destination}) {
  return 'SUBSCRIBE\nid:$id\ndestination:$destination\n\n\x00';
}

/// Gửi: DISCONNECT.
String buildDisconnect() => 'DISCONNECT\n\n\x00';

/// Frame được parse từ raw text nhận từ server.
sealed class StompFrame {}

/// Server đã chấp nhận CONNECT — session đã ready.
class StompConnected extends StompFrame {
  StompConnected({this.heartBeat});

  /// Header `heart-beat` của server dạng `sx,sy` (ms); null nếu không có.
  final String? heartBeat;

  /// Server có gửi heartbeat cho client không (`sx > 0`). Backend cũ trả `0,0`
  /// — khi đó client KHÔNG được coi im lặng là socket chết.
  bool get serverSendsHeartbeat {
    final parts = heartBeat?.split(',');
    if (parts == null || parts.length != 2) return false;
    return (int.tryParse(parts[0].trim()) ?? 0) > 0;
  }

  /// Server có mong client gửi heartbeat không (`sy > 0`).
  bool get serverExpectsHeartbeat {
    final parts = heartBeat?.split(',');
    if (parts == null || parts.length != 2) return false;
    return (int.tryParse(parts[1].trim()) ?? 0) > 0;
  }
}

/// Server gửi message tới topic đang subscribe.
class StompMessage extends StompFrame {
  StompMessage({required this.destination, required this.body});
  final String destination;
  final String body;
}

/// Server báo lỗi (ví dụ JWT không hợp lệ, household không khớp).
class StompError extends StompFrame {
  StompError(this.message);
  final String message;
}

/// Frame không nhận diện được — có thể là heartbeat ký tự newline.
class StompUnknown extends StompFrame {}

/// Parse một raw string nhận từ WebSocket channel thành [StompFrame].
///
/// STOMP frame format: COMMAND\n[headers\n]*\nbody\0
/// Heartbeat là ký tự `\n` trần (hoặc `\r\n`) — không có COMMAND.
StompFrame parseFrame(String raw) {
  // Strip null byte cuối
  final text = raw.endsWith('\x00') ? raw.substring(0, raw.length - 1) : raw;

  // Tìm header block (kết thúc bằng \n\n) và body
  final blankLine = text.indexOf('\n\n');
  if (blankLine == -1) {
    // Heartbeat hoặc frame trống
    return StompUnknown();
  }

  final headerBlock = text.substring(0, blankLine);
  final body = text.substring(blankLine + 2);
  final lines = headerBlock.split('\n');
  final command = lines.isEmpty ? '' : lines[0].trim();
  final headers = <String, String>{};
  for (int i = 1; i < lines.length; i++) {
    final colon = lines[i].indexOf(':');
    if (colon == -1) continue;
    final key = lines[i].substring(0, colon).trim();
    final value = lines[i].substring(colon + 1).trim();
    headers[key] = value;
  }

  return switch (command) {
    'CONNECTED' => StompConnected(heartBeat: headers['heart-beat']),
    'MESSAGE' => StompMessage(
        destination: headers['destination'] ?? '',
        body: body,
      ),
    'ERROR' => StompError(headers['message'] ?? body),
    _ => StompUnknown(),
  };
}
