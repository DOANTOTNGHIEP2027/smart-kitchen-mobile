import 'dart:convert';

import 'notification_routing.dart';

/// `resolution` của nút hàng loạt món đã hết hạn (#139) — khớp BE.
const String kResolutionMarkUsedAll = 'MARK_USED_ALL';
const String kResolutionDiscardAll = 'DISCARD_ALL';

/// 1 thông báo trong hộp thư (fcm-notification-flow.md §4, §14.2).
///
/// Hai nguồn: push vừa nhận (`fromServer == false`, hiện lạc quan) và bản ghi
/// từ `GET /api/v1/notifications` (`fromServer == true`, `id` = uuid server).
class AppNotification {
  const AppNotification({
    required this.id,
    required this.type,
    required this.target,
    required this.receivedAt,
    this.title,
    this.body,
    this.read = false,
    this.readAt,
    this.data = const <String, String>{},
    this.fromServer = false,
    this.resolvedAt,
    this.resolution,
  });

  /// Chuẩn hoá cho cả 4 đường vào danh sách (foreground, opened, cold start,
  /// tap local). Payload data-only (`CAPABLE_ANDROID`) có title/body trong
  /// `data` thay vì `RemoteMessage.notification`.
  factory AppNotification.fromPush(
    Map<String, dynamic> data, {
    String? title,
    String? body,
    String? messageId,
    DateTime? at,
    bool read = false,
  }) =>
      AppNotification(
        id: notificationKey(data, messageId: messageId),
        type: data['type']?.toString() ?? '',
        target: resolveNotificationTarget(data),
        receivedAt: at ?? DateTime.now(),
        title: title ?? _nonEmpty(data['title']),
        body: body ?? _nonEmpty(data['body']),
        read: read,
        data: data.map((key, value) => MapEntry(key, value?.toString() ?? '')),
      );

  final String id;
  final String type;
  final NotificationTarget target;
  final DateTime receivedAt;
  final String? title;
  final String? body;
  final bool read;
  final DateTime? readAt;

  /// `data` của push / của bản ghi server (householdId, itemId, planId…).
  final Map<String, String> data;

  /// `true` = bản ghi đã lưu ở server; `false` = push lạc quan chờ đồng bộ.
  final bool fromServer;

  /// Thông báo cần chọn một lần (xung đột mua): đã chọn lúc nào + kết quả
  /// (`BOUGHT` / `NOT_BOUGHT`); null = chưa chọn / không cần chọn.
  final DateTime? resolvedAt;
  final String? resolution;

  bool get isResolved => resolution != null;

  /// Thông báo sắp hết hạn chưa xử lý, có mặt hàng để bấm "Đã dùng"/"Bỏ đi"
  /// ngay trong hộp thư (bản ghi cũ thiếu `actionItemId` thì không).
  bool get canQuickAction =>
      type == 'INVENTORY_EXPIRY_ALERT' &&
      (data['actionItemId'] ?? '').isNotEmpty &&
      !isResolved;

  /// Tên món mà nút 1 món nhắm tới (bản ghi cũ có thể thiếu).
  String? get actionItemName => _nonEmpty(data['actionItemName']);

  /// Đủ danh sách món của cảnh báo hết hạn (#139); bản ghi cũ → rỗng.
  List<String> get alertItemIds => (data['itemIds'] ?? '')
      .split(',')
      .map((id) => id.trim())
      .where((id) => id.isNotEmpty)
      .toList(growable: false);

  /// Đã xử lý bằng nút hàng loạt "Đã dùng hết / Bỏ hết" (#139).
  bool get isBulkResolved =>
      resolution == kResolutionMarkUsedAll ||
      resolution == kResolutionDiscardAll;

  AppNotification copyWith({
    bool? read,
    DateTime? readAt,
    DateTime? resolvedAt,
    String? resolution,
  }) =>
      AppNotification(
        id: id,
        type: type,
        target: target,
        receivedAt: receivedAt,
        title: title,
        body: body,
        read: read ?? this.read,
        readAt: readAt ?? this.readAt,
        data: data,
        fromServer: fromServer,
        resolvedAt: resolvedAt ?? this.resolvedAt,
        resolution: resolution ?? this.resolution,
      );
}

/// Khoá bỏ trùng: `messageId` nếu có, ngược lại hash ổn định của `data`.
String notificationKey(Map<String, dynamic> data, {String? messageId}) {
  if (messageId != null && messageId.isNotEmpty) return messageId;
  final sorted = Map<String, dynamic>.fromEntries(
      data.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));
  return 'data:${jsonEncode(sorted).hashCode}';
}

String? _nonEmpty(Object? value) {
  final text = value?.toString();
  return text == null || text.isEmpty ? null : text;
}
