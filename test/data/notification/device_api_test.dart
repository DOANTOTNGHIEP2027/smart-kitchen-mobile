import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/network/dio_client.dart';
import 'package:smart_kitchen_mobile/data/notification/device_api.dart';

import '../../helpers/fake_http_adapter.dart';
import '../../helpers/secure_storage_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = FakeSecureStorageChannel();
  setUp(storage.install);
  tearDown(() {
    storage.uninstall();
    debugDefaultTargetPlatformOverride = null;
  });

  DeviceApiImpl api(FakeHttpAdapter adapter) {
    final client = DioClient.build(
        tokenStorage: TokenStorage(),
        dio: Dio(BaseOptions(baseUrl: 'https://test.local')));
    client.dio.httpClientAdapter = adapter;
    return DeviceApiImpl(client);
  }

  FakeHttpAdapter okAdapter() => FakeHttpAdapter((_) async => jsonResponse(
      201, successEnvelope(<String, dynamic>{'registered': true})));

  test('deviceSupportsQuickActions: chỉ Android', () {
    expect(deviceSupportsQuickActions(TargetPlatform.android), isTrue);
    expect(deviceSupportsQuickActions(TargetPlatform.iOS), isFalse);
  });

  // Không gửi field này thì BE coi là false và không bao giờ gửi bản push có
  // nút "Đã dùng / Bỏ" — nút trên thông báo hết hạn không hiện.
  test('Android: register gửi supportsQuickActions=true', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final adapter = okAdapter();
    await api(adapter).registerDevice(fcmToken: 'tok-1');
    final req = adapter.requests.single;
    expect(req.method, 'POST');
    expect(req.path, '/api/v1/devices/register');
    expect(req.data, <String, dynamic>{
      'deviceToken': 'tok-1',
      'platform': 'ANDROID',
      'supportsQuickActions': true,
    });
  });

  test('iOS: register gửi supportsQuickActions=false', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final adapter = okAdapter();
    await api(adapter).registerDevice(fcmToken: 'tok-2');
    expect(
        (adapter.requests.single.data as Map<String, dynamic>)[
            'supportsQuickActions'],
        isFalse);
  });
}
