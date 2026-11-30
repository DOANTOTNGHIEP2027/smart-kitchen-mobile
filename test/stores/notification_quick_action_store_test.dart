import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/data/notification/app_notification.dart';
import 'package:smart_kitchen_mobile/stores/notification_store.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';

import '../data/notification/notification_fakes.dart';

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Nút "Đã dùng"/"Bỏ đi" của thông báo sắp hết hạn trong hộp thư.
void main() {
  late FakeNotificationApi api;
  late FakeQuickActionApi quick;
  late SessionStore session;
  late NotificationStore store;
  late int inventorySyncs;

  const data = <String, String>{
    'actionItemId': 'item-1',
    'actionItemName': 'Sữa',
  };

  setUp(() async {
    api = FakeNotificationApi(items: <AppNotification>[
      serverNotification('s1', data: data),
    ], size: 20)
      ..unread = 1;
    quick = FakeQuickActionApi();
    inventorySyncs = 0;
    session = newSession();
    store = NotificationStore(
      gateway: FakePushGateway(),
      deviceApi: FakeDeviceApi(),
      prefs: FakeNotificationPrefs(asked: true),
      session: session,
      api: api,
      quickActionApi: quick,
      onInventoryChanged: () async => inventorySyncs++,
    );
    await signIn(session);
    await store.init();
    await settle();
  });

  tearDown(() => store.dispose());

  test('thành công → gửi notificationId, đánh dấu đã xử lý + đã đọc, làm mới kho',
      () async {
    final error = await store.applyQuickAction('s1', 'MARK_USED');

    expect(error, isNull);
    expect(quick.calls.single, ('item-1', 'MARK_USED', 's1'));
    final n = store.notifications.single;
    expect(n.resolution, 'MARK_USED');
    expect(n.resolvedAt, isNotNull);
    expect(n.read, isTrue);
    expect(n.canQuickAction, isFalse);
    expect(store.unreadCount, 0);
    expect(inventorySyncs, 1);
  });

  test('lỗi → trả ApiException, giữ nguyên thông báo, không làm mới kho',
      () async {
    quick.error = NetworkException();

    final error = await store.applyQuickAction('s1', 'DISCARD');

    expect(error, isA<NetworkException>());
    final n = store.notifications.single;
    expect(n.isResolved, isFalse);
    expect(n.read, isFalse);
    expect(n.canQuickAction, isTrue);
    expect(store.isQuickActionBusy('s1'), isFalse);
    expect(inventorySyncs, 0);
  });

  test('đang gọi → khoá, bấm lần 2 không gọi lại', () async {
    quick.hold = Completer<void>();
    final first = store.applyQuickAction('s1', 'MARK_USED');
    expect(store.isQuickActionBusy('s1'), isTrue);

    await store.applyQuickAction('s1', 'MARK_USED');
    expect(quick.calls, hasLength(1));

    quick.hold!.complete();
    await first;
    expect(store.isQuickActionBusy('s1'), isFalse);
  });

  test('đã xử lý / thiếu actionItemId → không gọi API', () async {
    await store.applyQuickAction('s1', 'MARK_USED');
    await store.applyQuickAction('s1', 'DISCARD');
    expect(quick.calls, hasLength(1));

    expect(serverNotification('x').canQuickAction, isFalse);
    expect(
        serverNotification('y', type: 'SHOPPING_REMINDER', data: data)
            .canQuickAction,
        isFalse);
  });
}
