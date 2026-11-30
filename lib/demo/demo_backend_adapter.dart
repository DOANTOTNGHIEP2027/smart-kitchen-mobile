import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../utils/date_format.dart';
import 'demo_perf_seed.dart';
import 'fixtures/demo_fixtures.dart';

/// Backend giả lập cho bản demo — **chỉ bật khi `DEMO_MODE=true`**.
///
/// Thay tầng transport của Dio, không đụng bất kỳ dòng nào trong repository,
/// use case hay store: mọi thứ phía trên vẫn chạy đúng code production, đi qua
/// đủ pipeline interceptor và envelope thật. Nhờ vậy demo chứng minh được
/// luồng thật chứ không phải một UI rỗng.
///
/// Response bám đúng `docs/contracts/openapi/{auth-jwt,household-invite-role}.yaml`.
///
/// Kịch bản demo:
/// - OTP đúng là `123456`; mã khác trả `ERR_AUTH_OTP_INVALID`.
/// - Đăng nhập: mật khẩu `password` là đúng; sai 3 lần liên tiếp → khoá 429.
/// - `taken@demo.local` đã tồn tại → `ERR_AUTH_003`.
/// - Mã mời hợp lệ: `DEMO1234`. `EXPIRED1` → hết hạn. `RACED123` → bị dùng mất.
/// - Mã mời do chính demo tạo ra khi tạo Nhà cũng dùng được ngay.
class DemoBackendAdapter implements HttpClientAdapter {
  DemoBackendAdapter() {
    _initTransactions();
  }

  static const String validInviteCode = 'DEMO1234';
  static const String expiredInviteCode = 'EXPIRED1';
  static const String racedInviteCode = 'RACED123';
  static const String correctOtp = '123456';
  static const String correctPassword = 'password';
  static const String takenEmail = 'taken@demo.local';

  // #93 §6.3: `PERF_DEMO_LATENCY_MS` (mặc định 450ms như cũ).
  static const Duration _latency =
      Duration(milliseconds: DemoPerfSeed.latencyMs);

  /// State phiên demo — quyết định claim mà `/auth/refresh` trả về.
  /// `PERF_SEED` (#93 §6.3) → có Nhà sẵn để Splash đi thẳng vào shell.
  String? _householdId =
      DemoPerfSeed.seedSession ? DemoPerfSeed.seededHouseholdId : null;
  String _role = 'OWNER';
  String _provider = 'EMAIL';
  String _userId = 'demo-user-0001';
  String _fullName = 'Người dùng demo';
  String? _email;
  String? _avatarUrl;
  var _fileSequence = 1;
  int _failedLogins = 0;
  int _otpSends = 0;
  final Set<String> _issuedInviteCodes = <String>{};

  /// Thành viên KHÁC caller trong roster demo — state sống để
  /// `DELETE /households/members/{userId}` xoá thật trong phiên.
  final List<Map<String, dynamic>> _otherMembers = <Map<String, dynamic>>[
    <String, dynamic>{
      'userId': 'demo-member-0002',
      'fullName': 'Minh Anh',
      'avatarUrl': null,
      'role': 'MEMBER',
      'provider': 'EMAIL',
      'joinedAt': '2026-09-02T08:00:00.000Z',
    },
    <String, dynamic>{
      'userId': 'demo-member-0003',
      'fullName': 'Bà Ngoại',
      'avatarUrl': null,
      'role': 'MEMBER',
      'provider': 'EMAIL',
      'joinedAt': '2026-09-03T08:00:00.000Z',
    },
  ];
  final Set<String> _usedInviteCodes = <String>{};
  final List<Map<String, dynamic>> _inventory = expandPerfInventory(
    DemoFixtures.inventory()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: true),
    DemoPerfSeed.inventoryCount, // #93 §6.3 `PERF_INVENTORY_COUNT`
  );
  final Map<String, List<Map<String, dynamic>>> _inventoryTransactions =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, String> _processedInventory = <String, String>{};
  final Map<String, Map<String, dynamic>> _plans =
      <String, Map<String, dynamic>>{};
  final Map<String, List<Map<String, dynamic>>> _suggestions = {};
  final Map<String, String> _attendance = {};
  final Map<String, Map<String, dynamic>> _menuRequests = {};
  final Map<String, Map<String, dynamic>> _cookingSessions =
      <String, Map<String, dynamic>>{};

  /// Trợ lý bếp (#204): phiên → `cookingSessionId`; lượt → trạng thái đã trả
  /// lời; `sessionId|clientTurnId` → `turnId` (gửi lại không tạo lượt mới).
  final Map<String, Map<String, dynamic>> _assistantSessions =
      <String, Map<String, dynamic>>{};
  final Map<String, Map<String, dynamic>> _assistantTurns =
      <String, Map<String, dynamic>>{};
  final Map<String, String> _assistantClientTurns = <String, String>{};

  /// Lịch sử mỗi phiên, cũ trước mới sau (BE trả mới nhất trước).
  final Map<String, List<Map<String, dynamic>>> _assistantHistory =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, bool> _recipeFavorites = <String, bool>{};
  final Map<String, int?> _recipeRatings = <String, int?>{};
  final Map<String, DateTime> _recipeFavoritedAt = <String, DateTime>{};
  late Map<String, dynamic> _healthProfile = DemoFixtures.healthProfile();

  final List<Map<String, dynamic>> _shoppingItems = DemoFixtures.shoppingItems()
      .map((item) => Map<String, dynamic>.from(item))
      .toList(growable: true);
  var _shopSequence = 5;

  /// #68 — quét hoá đơn demo (shopping-receipt-scan.md §2, D27): xoay vòng
  /// fixture theo số lần gọi có key MỚI; cùng key → đúng fixture đã trả.
  var _receiptScanCount = 0;
  final Map<String, Map<String, dynamic>> _receiptScansByKey =
      <String, Map<String, dynamic>>{};
  late Map<String, dynamic> _budget = DemoFixtures.budget();
  late Map<String, dynamic> _mealSettings = DemoFixtures.mealSettings();

  final List<Map<String, dynamic>> _dependents = DemoFixtures.dependents()
      .map((d) => Map<String, dynamic>.from(d))
      .toList(growable: true);
  var _depSequence = 2;

  /// #125 — health-profile theo dependent; chưa PUT = không có entry (mọi
  /// field `null`, `updatedAt: null`).
  final Map<String, Map<String, dynamic>> _dependentHealth =
      <String, Map<String, dynamic>>{};

  final Map<String, dynamic> _weeklyRecap = DemoFixtures.weeklyRecap();
  final Map<String, dynamic> _householdStreak = DemoFixtures.householdStreak();
  // Log demo đều ghi tay → 3 field slot thực đơn luôn null.
  final List<Map<String, dynamic>> _mealLogs = DemoFixtures.mealLogs()
      .map((item) => <String, dynamic>{
            ...item,
            'mealSlotKey': null,
            'mealSlotLabel': null,
            'mealSlotDate': null,
          })
      .toList(growable: true);
  var _mealLogSequence = 8;

  var _inventorySequence = 9;
  var _dishSequence = 1;

  var _cookingSequence = 1;

  void _initTransactions() {
    for (final item in _inventory) {
      final itemId = item['id'] as String;
      final quantity = (item['quantity'] as num).toDouble();
      _inventoryTransactions[itemId] = <Map<String, dynamic>>[
        _transaction(
          item,
          reason: 'BOUGHT',
          delta: quantity,
          quantityAfter: quantity,
          createdAt: '2026-10-14T08:00:00.000Z',
        ),
      ];
    }
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await Future<void>.delayed(_latency); // để spinner thật sự nhìn thấy được
    final body = options.data is Map<String, dynamic>
        ? options.data as Map<String, dynamic>
        : const <String, dynamic>{};
    return _route(options, body);
  }

  @override
  void close({bool force = false}) {}

  ResponseBody _route(RequestOptions options, Map<String, dynamic> body) {
    final path = options.path;

    final featureResponse = _routeFeature(options, body);
    if (featureResponse != null) return featureResponse;

    if (path.startsWith('/api/v1/households/invites/')) {
      return _previewInvite(
        path.substring('/api/v1/households/invites/'.length),
      );
    }

    return switch (path) {
      '/api/v1/auth/google' => _googleLogin(),
      '/api/v1/auth/email/register' => _register(body),
      '/api/v1/auth/email/send-otp' => _sendOtp(),
      '/api/v1/auth/email/verify-otp' => _verifyOtp(body),
      '/api/v1/auth/email/login' => _login(body),
      '/api/v1/auth/refresh' => _refresh(),
      '/api/v1/auth/revoke' => _okEmpty(200),
      '/api/v1/auth/revoke-all' => _okEmpty(200),
      '/api/v1/auth/qr-join' => _qrJoin(body),
      '/api/v1/auth/upgrade-profile' => _upgradeProfile(body),
      '/api/v1/households' => _createHousehold(body),
      '/api/v1/households/join' => _joinHousehold(body),
      _ => _error(404, 'ERR_NOT_FOUND', 'Demo chưa mô phỏng endpoint này'),
    };
  }

  /// Toàn bộ endpoint demo cho các feature sau onboarding. Chúng dùng cùng
  /// response envelope với backend thật để API/store/mapper production được
  /// chạy nguyên vẹn trong DEMO_MODE.
  ResponseBody? _routeFeature(
    RequestOptions options,
    Map<String, dynamic> body,
  ) {
    final path = options.path;
    final method = options.method.toUpperCase();

    // profile-family-screens.md §7 — sửa tên/avatar (D11).
    if (path == '/api/v1/users/me' && method == 'PUT') return _updateMe(body);
    if (path == '/api/v1/files' && method == 'POST') {
      return _uploadFile(options);
    }
    if (path == '/api/v1/users/me/health-profile') {
      return method == 'GET' ? _ok(200, _healthProfile) : _updateHealth(body);
    }
    if (path == '/api/v1/allergens') return _ok(200, DemoFixtures.allergens);
    if (path == '/api/v1/users/me/allergens') return _updateAllergens(body);
    if (path == '/api/v1/households/me') return _ok(200, _householdRoster());
    if (path == '/api/v1/households/invites' && method == 'POST') {
      return _ok(201, <String, dynamic>{
        'code': validInviteCode,
        'link': 'smartkitchen://join/$validInviteCode',
        'expiresAt': DateTime.now()
            .toUtc()
            .add(const Duration(days: 3))
            .toIso8601String(),
      });
    }
    final removeMember =
        RegExp(r'^/api/v1/households/members/([^/]+)$').firstMatch(path);
    if (removeMember != null && method == 'DELETE') {
      return _removeMember(removeMember.group(1)!);
    }
    final healthSummary =
        RegExp(r'^/api/v1/users/([^/]+)/health-summary$').firstMatch(path);
    if (healthSummary != null && method == 'GET') {
      return _ok(200, <String, dynamic>{
        'userId': healthSummary.group(1),
        'dietType': _healthProfile['dietType'],
        'allergens': _healthProfile['allergens'],
      });
    }

    if (path == '/api/v1/inventory-items') {
      return switch (method) {
        'GET' => _listInventory(options),
        'POST' => _createInventory(body),
        _ => _error(
            405,
            'ERR_DEMO_METHOD',
            'Phương thức này chưa được hỗ trợ trong bản demo.',
          ),
      };
    }
    // #239 — phải đứng trước regex `/inventory-items/{id}`.
    if (path == '/api/v1/inventory-items/batch' && method == 'POST') {
      return _batchCreateInventory(body);
    }
    if (path == '/api/v1/receipts/scan' && method == 'POST') {
      return _scanReceipt(options);
    }
    if (path == '/api/v1/inventory-items/scan' && method == 'POST') {
      return _ok(200, <String, dynamic>{
        'scanId': 'demo-scan-${DateTime.now().microsecondsSinceEpoch}',
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'itemId': 'demo-ocr-ca-chua',
            'name': 'Cà chua',
            'category': 'Rau củ',
            'quantity': 3,
            'unit': 'quả',
            'needsManualReview': false,
            'rawQuantity': 3,
            'rawUnit': 'quả',
            'expiryDate': '2026-10-05',
            'duplicate': true,
            'existingItemId': 'demo-inventory-ca-chua',
          },
          <String, dynamic>{
            'itemId': 'demo-ocr-thit-bo',
            'name': 'Thịt bò',
            'category': null,
            'quantity': 0.5,
            'unit': 'kg',
            'needsManualReview': false,
            'rawQuantity': 0.5,
            'rawUnit': 'kg',
            'expiryDate': '2026-10-01',
            'duplicate': false,
            'existingItemId': null,
          },
          <String, dynamic>{
            'itemId': 'demo-ocr-sua-tuoi',
            'name': 'Sữa tươi',
            'category': null,
            'quantity': null,
            'unit': null,
            'needsManualReview': true,
            'rawQuantity': 1,
            'rawUnit': 'hộp',
            'expiryDate': null,
            'duplicate': false,
            'existingItemId': null,
          },
        ],
      });
    }
    final transactionMatch = RegExp(
      r'^/api/v1/inventory-items/([^/]+)/transactions$',
    ).firstMatch(path);
    if (transactionMatch != null && method == 'GET') {
      return _listInventoryTransactions(transactionMatch.group(1)!, options);
    }
    final quickActionMatch = RegExp(
      r'^/api/v1/inventory-items/([^/]+)/quick-action$',
    ).firstMatch(path);
    if (quickActionMatch != null && method == 'POST') {
      return _inventoryQuickAction(quickActionMatch.group(1)!, body);
    }
    final inventoryMatch =
        RegExp(r'^/api/v1/inventory-items/([^/]+)$').firstMatch(path);
    if (inventoryMatch != null) {
      return switch (method) {
        'GET' => _getInventory(inventoryMatch.group(1)!),
        'PUT' => _updateInventory(inventoryMatch.group(1)!, body),
        'DELETE' => _deleteInventory(inventoryMatch.group(1)!, body),
        _ => _error(
            405,
            'ERR_DEMO_METHOD',
            'Phương thức này chưa được hỗ trợ trong bản demo.',
          ),
      };
    }

    if (path == '/api/v1/meal-plans/current' && method == 'GET') {
      return _ok(200, _currentPlan());
    }
    if (path == '/api/v1/meal-plans' && method == 'POST') {
      final weekStart = body['weekStart'] as String? ?? _currentWeekStart();
      return _ok(201, _planForWeek(weekStart));
    }
    if (path == '/api/v1/meal-plans' && method == 'GET') {
      return _ok(
        200,
        _planForWeek(
          options.queryParameters['weekStart'] as String? ??
              _currentWeekStart(),
        ),
      );
    }
    final menuMatch = RegExp(
      r'^/api/v1/meal-plans/([^/]+)/slots/([^/]+)/(menu-context|menu-generations)(?:/([^/]+))?$',
    ).firstMatch(path);
    if (menuMatch != null) {
      final plan = _plans[menuMatch.group(1)];
      final slot = plan == null ? null : _slotOf(plan, menuMatch.group(2)!);
      if (slot == null) {
        return _error(404, 'ERR_PLAN_SLOT_NOT_FOUND', 'Missing meal');
      }
      final sid = menuMatch.group(2)!;
      final version = (slot['menuVersion'] as num?)?.toInt() ?? 0;
      if (menuMatch.group(3) == 'menu-context' && method == 'GET') {
        return _ok(200, {
          'menuVersion': version,
          'menu': slot['menu'],
          'diners': [
            {'dinerId': _userId, 'kind': 'MEMBER', 'name': _fullName},
          ],
        });
      }
      final rid = (menuMatch.group(4) ?? body['requestId']) as String?;
      if (rid == null) {
        return _error(400, 'ERR_MEAL_COMPOSITION_INVALID', 'Missing request');
      }
      final key = '$sid:$rid';
      final previous = _menuRequests[key];
      if (previous != null) return _ok(200, previous);
      if (method == 'GET') {
        return _error(404, 'ERR_MEAL_COMPOSITION_NOT_FOUND', 'Missing request');
      }
      if (plan!['status'] == 'CONFIRMED') {
        return _error(409, 'ERR_PLAN_003', 'Confirmed');
      }
      if (body['expectedMenuVersion'] != version) {
        return _error(409, 'ERR_MEAL_COMPOSITION_STALE', 'Meal changed');
      }
      final existing = (slot['dishes'] as List<dynamic>?) ?? [];
      if (existing.isNotEmpty && body['replaceExisting'] != true) {
        return _error(
          409,
          'ERR_MEAL_COMPOSITION_REPLACE_REQUIRED',
          'Confirm replacement',
        );
      }
      final names = ['Cơm trắng', 'Đậu phụ sốt cà chua', 'Canh rau'];
      final dishes = List<Map<String, dynamic>>.generate(
        3,
        (i) => {
          'role': ['STAPLE', 'MAIN', 'SOUP'][i],
          'recipe': {'mealName': names[i]},
          'plannedServings': 1.0,
          'scaleFactor': 0.25,
          'requirements': [
            {
              'name': i == 0 ? 'Gạo' : 'Rau củ',
              'quantity': 100.0,
              'unit': 'GRAM',
              'role': 'MAIN',
            },
          ],
        },
      );
      final result = <String, dynamic>{
        'outcome': 'COMPLETE',
        'dishes': dishes,
        'totalCalories': null,
        'targetCalories': null,
        'calorieAssessment': 'UNASSESSED',
        'warnings': ['CALORIE_UNASSESSED'],
        'missingIngredients': [
          {'name': 'Gạo', 'quantity': 100.0, 'unit': 'GRAM', 'role': 'MAIN'},
          {'name': 'Rau củ', 'quantity': 200.0, 'unit': 'GRAM', 'role': 'MAIN'},
        ],
        'policyVersion': 'family-meal-v1',
        'profileVersion': 'demo',
        'kbVersion': 'demo',
        'expansions': 3,
      };
      slot['dishes'] = List<Map<String, dynamic>>.generate(
        3,
        (i) => {
          'id': '$sid-menu-$version-$i',
          'slotId': sid,
          'sortOrder': i + 1,
          // Như BE: ghép trên app chỉ ghi món "đang chọn", bấm "Xác nhận chọn
          // món" (/finish) mới chốt.
          'status': 'SELECTED',
          'recipe': {
            'recipeId': 'demo-menu-$i',
            'recipeName': names[i],
            'source': 'AI',
            'composition': dishes[i],
          },
        },
      );
      slot['menuVersion'] = version + 1;
      slot['menu'] = result;
      final receipt = <String, dynamic>{
        'requestId': rid,
        'status': 'APPLIED',
        'menuVersion': version + 1,
        'result': result,
        'errorCode': null,
      };
      _menuRequests[key] = receipt;
      return _ok(200, receipt);
    }
    final suggestionMatch = RegExp(
      r'^/api/v1/meal-plans/([^/]+)/slots/([^/]+)/dishes/([^/]+)/(suggestions|selection)$',
    ).firstMatch(path);
    if (suggestionMatch != null) {
      return _routeSuggestion(
        method,
        suggestionMatch.group(1)!,
        suggestionMatch.group(2)!,
        suggestionMatch.group(3)!,
        suggestionMatch.group(4)!,
        body,
      );
    }
    final attendanceMatch = RegExp(
      r'^/api/v1/meal-plans/([^/]+)/slots/([^/]+)/attendance(?:/me)?$',
    ).firstMatch(path);
    if (attendanceMatch != null) {
      final plan = _plans[attendanceMatch.group(1)];
      final slot =
          plan == null ? null : _slotOf(plan, attendanceMatch.group(2)!);
      if (slot == null) {
        return _error(404, 'ERR_PLAN_SLOT_NOT_FOUND', 'Missing meal');
      }
      final sid = attendanceMatch.group(2)!;
      if (method == 'PUT') _attendance[sid] = body['status'] as String;
      if (method == 'DELETE') _attendance.remove(sid);
      return _ok(200, _attendanceOf(slot));
    }
    final attendanceBatch =
        RegExp(r'^/api/v1/meal-plans/([^/]+)/attendance$').firstMatch(path);
    if (attendanceBatch != null) {
      final plan = _plans[attendanceBatch.group(1)];
      if (plan == null) {
        return _error(404, 'ERR_PLAN_NOT_FOUND', 'Missing plan');
      }
      return _ok(
        200,
        (plan['slots'] as List<dynamic>)
            .map((s) => _attendanceOf(s as Map<String, dynamic>))
            .toList(),
      );
    }
    final confirmMatch =
        RegExp(r'^/api/v1/meal-plans/([^/]+)/confirm$').firstMatch(path);
    if (confirmMatch != null && method == 'POST') {
      final plan = _plans[confirmMatch.group(1)];
      if (plan == null) {
        return _error(404, 'ERR_PLAN_NOT_FOUND', 'Missing plan');
      }
      if (_role != 'OWNER') {
        return _error(403, 'ERR_PLAN_OWNER_ONLY', 'Owner only');
      }
      final dishes = (plan['slots'] as List<dynamic>)
          .expand((s) => (s as Map<String, dynamic>)['dishes'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .toList();
      if (dishes.isEmpty || dishes.any((d) => d['recipe'] == null)) {
        return _error(409, 'ERR_PLAN_INCOMPLETE', 'Incomplete menu');
      }
      plan['status'] = 'CONFIRMED';
      return _ok(200, <String, dynamic>{
        'id': plan['id'],
        'status': 'CONFIRMED',
        'confirmedAt': DateTime.now().toUtc().toIso8601String(),
      });
    }
    // "Hoàn thành thêm món": món đã có công thức của bữa thành đã chốt.
    final finishMatch =
        RegExp(r'^/api/v1/meal-plans/([^/]+)/slots/([^/]+)/finish$')
            .firstMatch(path);
    if (finishMatch != null && method == 'POST') {
      final plan = _plans[finishMatch.group(1)];
      final slot = plan == null ? null : _slotOf(plan, finishMatch.group(2)!);
      if (slot == null) {
        return _error(404, 'ERR_PLAN_SLOT_NOT_FOUND', 'Missing slot');
      }
      final dishes =
          (slot['dishes'] as List<dynamic>).cast<Map<String, dynamic>>();
      for (final dish in dishes) {
        if (dish['recipe'] != null) dish['status'] = 'CONFIRMED';
      }
      return _ok(200, dishes);
    }
    final dishMatch = RegExp(
      r'^/api/v1/meal-plans/([^/]+)/slots/([^/]+)/dishes(?:/([^/]+))?$',
    ).firstMatch(path);
    if (dishMatch != null) {
      return _routeDish(
        method: method,
        planId: dishMatch.group(1)!,
        slotId: dishMatch.group(2)!,
        dishId: dishMatch.group(3),
        body: body,
      );
    }
    final planMatch = RegExp(r'^/api/v1/meal-plans/([^/]+)$').firstMatch(path);
    if (planMatch != null && method == 'GET') {
      final plan = _plans[planMatch.group(1)];
      return plan == null
          ? _error(404, 'ERR_PLAN_NOT_FOUND', 'Không tìm thấy kế hoạch bữa ăn.')
          : _ok(200, plan);
    }

    if (path == '/api/v1/recipes' && method == 'GET') {
      return _listRecipes(options);
    }
    if (path == '/api/v1/recipes/favorites' && method == 'GET') {
      return _listFavoriteRecipes(options);
    }
    final recipeFavoriteMatch = RegExp(
      r'^/api/v1/recipes/([^/]+)/(favorite|rating)$',
    ).firstMatch(path);
    if (recipeFavoriteMatch != null && method == 'PUT') {
      return _updateRecipeFavorite(
        recipeFavoriteMatch.group(1)!,
        recipeFavoriteMatch.group(2)!,
        body,
      );
    }
    final recipeMatch = RegExp(r'^/api/v1/recipes/([^/]+)$').firstMatch(path);
    if (recipeMatch != null && method == 'GET') {
      return _getRecipe(recipeMatch.group(1)!);
    }
    if (path == '/api/v1/cooking/sessions' && method == 'POST') {
      return _startCooking(body);
    }
    final cookingComplete = RegExp(
      r'^/api/v1/cooking/sessions/([^/]+)/complete$',
    ).firstMatch(path);
    if (cookingComplete != null && method == 'POST') {
      final allow = options.queryParameters['allowShortfall'];
      return _completeCooking(
        cookingComplete.group(1)!,
        allowShortfall: allow == true || allow == 'true',
      );
    }
    final cookingAbandon =
        RegExp(r'^/api/v1/cooking/sessions/([^/]+)/abandon$').firstMatch(path);
    if (cookingAbandon != null && method == 'POST') {
      return _abandonCooking(cookingAbandon.group(1)!);
    }
    if (path == '/api/v1/assistant/sessions' && method == 'POST') {
      return _createAssistantSession(body);
    }
    final assistantAction =
        RegExp(r'^/api/v1/assistant/actions/([^/]+)/(confirm|reject)$')
            .firstMatch(path);
    if (assistantAction != null && method == 'POST') {
      final confirm = assistantAction.group(2) == 'confirm';
      return _ok(200, <String, dynamic>{
        'actionId': assistantAction.group(1),
        'type': 'MEALPLAN_ADD_DISH',
        'status': confirm ? 'DONE' : 'REJECTED',
        'result': null,
      });
    }
    final assistantRecipe =
        RegExp(r'^/api/v1/assistant/recipes/([^/]+)$').firstMatch(path);
    if (assistantRecipe != null && method == 'GET') {
      // Demo: thẻ món mẫu trỏ về công thức demo có sẵn.
      final recipeId = assistantRecipe.group(1) == 'demo-kb-2'
          ? 'demo-recipe-thit-chay'
          : 'demo-recipe-canh-chua';
      return _ok(200, <String, dynamic>{'recipeId': recipeId});
    }
    if (path == '/api/v1/assistant/sessions' && method == 'GET') {
      final sessions = _assistantSessions.values.toList().reversed.toList();
      return _ok(200, sessions);
    }
    final assistantHistory =
        RegExp(r'^/api/v1/assistant/sessions/([^/]+)/messages$')
            .firstMatch(path);
    if (assistantHistory != null && method == 'GET') {
      return _ok(200,
          _assistantHistory[assistantHistory.group(1)!]?.reversed.toList() ?? <Object>[]);
    }
    final assistantMessage = RegExp(r'^/api/v1/assistant/sessions/([^/]+)/messages$')
        .firstMatch(path);
    if (assistantMessage != null && method == 'POST') {
      return _sendAssistantMessage(assistantMessage.group(1)!, body);
    }
    final assistantEvents =
        RegExp(r'^/api/v1/assistant/sessions/([^/]+)/turns/([^/]+)/events$')
            .firstMatch(path);
    if (assistantEvents != null && method == 'GET') {
      // Demo không stream: FE quay về poll như khi SSE lỗi.
      return _error(404, 'ERR_ASSISTANT_SESSION_NOT_FOUND', 'Demo không có SSE.');
    }
    final assistantTurn =
        RegExp(r'^/api/v1/assistant/sessions/([^/]+)/turns/([^/]+)$').firstMatch(path);
    if (assistantTurn != null && method == 'GET') {
      final turn = _assistantTurns[assistantTurn.group(2)!];
      return turn == null
          ? _error(404, 'ERR_ASSISTANT_SESSION_NOT_FOUND', 'Không tìm thấy lượt.')
          : _ok(200, turn);
    }
    final cookingSession =
        RegExp(r'^/api/v1/cooking/sessions/([^/]+)$').firstMatch(path);
    if (cookingSession != null && method == 'GET') {
      return _getCookingSession(cookingSession.group(1)!);
    }

    // ── Hộp thư thông báo (#201) — demo không có push nên hộp thư trống.
    if (path == '/api/v1/notifications' && method == 'GET') {
      return _ok(200, <String, dynamic>{
        'items': <dynamic>[],
        'page': 0,
        'size': 20,
        'totalElements': 0,
        'totalPages': 0,
      });
    }
    if (path == '/api/v1/notifications/unread-count' && method == 'GET') {
      return _ok(200, <String, dynamic>{'count': 0});
    }
    if (path == '/api/v1/notifications/read-all' && method == 'POST') {
      return _ok(200, <String, dynamic>{'updated': 0});
    }

    // ── Shopping (Demo Mode) ─────────────────────────────────────────
    if (path == '/api/v1/shopping' && method == 'GET') {
      return _listShopping();
    }
    if (path == '/api/v1/shopping/items' && method == 'POST') {
      return _createShoppingItem(body);
    }
    if (path == '/api/v1/shopping/items' && method == 'DELETE') {
      return _clearPendingShopping();
    }
    if (path == '/api/v1/shopping/checkout/preview' && method == 'GET') {
      return _checkoutPreview();
    }
    final shoppingCompleteMatch = RegExp(
      r'^/api/v1/shopping/items/([^/]+)/complete$',
    ).firstMatch(path);
    if (shoppingCompleteMatch != null && method == 'POST') {
      return _completeShoppingItem(shoppingCompleteMatch.group(1)!, body);
    }
    final shoppingDeleteMatch =
        RegExp(r'^/api/v1/shopping/items/([^/]+)$').firstMatch(path);
    if (shoppingDeleteMatch != null && method == 'DELETE') {
      return _deleteShoppingItem(shoppingDeleteMatch.group(1)!);
    }
    if (shoppingDeleteMatch != null && method == 'PATCH') {
      return _assignShoppingItem(shoppingDeleteMatch.group(1)!, body);
    }

    // ── Budget (Demo Mode) ───────────────────────────────────────────
    if (path == '/api/v1/households/me/budget') {
      if (method == 'GET') return _ok(200, _budget);
      if (method == 'PATCH') {
        _budget = <String, dynamic>{
          ..._budget,
          ...body,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        };
        return _ok(200, _budget);
      }
    }

    // ── Cài đặt món thêm (Demo Mode) ─────────────────────────────────
    if (path == '/api/v1/households/me/meal-settings') {
      if (method == 'GET') return _ok(200, _mealSettings);
      if (method == 'PATCH') {
        _mealSettings = <String, dynamic>{
          ..._mealSettings,
          ...body,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        };
        return _ok(200, _mealSettings);
      }
    }

    // ── Dependents (Demo Mode) ───────────────────────────────────────
    if (path == '/api/v1/dependents') {
      if (method == 'GET') return _ok(200, _dependents);
      if (method == 'POST') return _createDependent(body);
    }
    final depGuardianMatch =
        RegExp(r'^/api/v1/dependents/([^/]+)/guardian$').firstMatch(path);
    if (depGuardianMatch != null && method == 'PATCH') {
      return _changeDependentGuardian(depGuardianMatch.group(1)!, body);
    }
    final depHealthProfileMatch = RegExp(
      r'^/api/v1/dependents/([^/]+)/health-profile$',
    ).firstMatch(path);
    if (depHealthProfileMatch != null) {
      if (method == 'GET') {
        return _getDependentHealthProfile(depHealthProfileMatch.group(1)!);
      }
      if (method == 'PUT') {
        return _upsertDependentHealthProfile(
          depHealthProfileMatch.group(1)!,
          body,
        );
      }
    }
    final depAllergensMatch =
        RegExp(r'^/api/v1/dependents/([^/]+)/allergens$').firstMatch(path);
    if (depAllergensMatch != null && method == 'PUT') {
      return _replaceDependentAllergens(depAllergensMatch.group(1)!, body);
    }
    final depMatch = RegExp(r'^/api/v1/dependents/([^/]+)$').firstMatch(path);
    if (depMatch != null && method == 'GET') {
      return _getDependent(depMatch.group(1)!);
    }
    if (depMatch != null && method == 'DELETE') {
      return _deleteDependent(depMatch.group(1)!);
    }

    // ── Insights & Weekly Recap (Demo Mode) ─────────────────────────
    if (path == '/api/v1/insights/weekly' && method == 'GET') {
      return _getWeeklyRecap(options);
    }
    if (path == '/api/v1/insights/monthly' && method == 'GET') {
      return _getMonthlyRecap(options);
    }
    if (path == '/api/v1/insights/streaks' && method == 'GET') {
      return _getHouseholdStreak();
    }
    if (path == '/api/v1/insights/adherence' && method == 'GET') {
      return _getAdherence(options);
    }

    // ── Meal Logs & Nutrition (Demo Mode) ───────────────────────────
    if (path == '/api/v1/cooking/log-meal' && method == 'POST') {
      return _createMealLog(body);
    }
    if (path == '/api/v1/cooking/logs' && method == 'GET') {
      return _listMealLogs(options);
    }
    // #48 — đăng ký FCM token (contract inventory-alert-scheduler.yaml).
    if (path == '/api/v1/devices/register' && method == 'POST') {
      return _ok(201, <String, dynamic>{'registered': true});
    }
    if (path == '/api/v1/cooking/nutrition/weekly' && method == 'GET') {
      return _getWeeklyNutrition();
    }
    final logConfirmMatch =
        RegExp(r'^/api/v1/cooking/logs/([^/]+)/confirm$').firstMatch(path);
    if (logConfirmMatch != null && method == 'PATCH') {
      return _confirmMealLog(logConfirmMatch.group(1)!, body);
    }

    return null;
  }

  // ── Recipe catalog (Demo Mode) ───────────────────────────────────

  static const List<String> _recipeIds = <String>[
    'demo-recipe-ca-kho',
    'demo-recipe-canh-chua',
    'demo-recipe-com-ga',
    'demo-recipe-thit-chay',
    'demo-recipe-dau-hu',
    'demo-recipe-muc-chien',
    'demo-recipe-ech-xao',
    'demo-recipe-canh-muc',
  ];

  /// Id hiện trong danh sách — `PERF_RECIPE_COUNT` (#93 §6.3) sinh N id perf
  /// ánh xạ về [_recipeIds]; mặc định đúng [_recipeIds].
  static final List<String> _listedRecipeIds =
      perfRecipeIds(_recipeIds, DemoPerfSeed.recipeCount);

  static String _baseRecipeId(String recipeId) =>
      perfRecipeBaseId(recipeId, _recipeIds);

  ResponseBody _listRecipes(RequestOptions options) {
    final query = options.queryParameters;
    final search = (query['search'] as String? ?? '').trim().toLowerCase();
    final dietType = query['dietType'] as String?;
    final difficulty = query['difficulty'] as String?;
    final maxPrepTime = int.tryParse('${query['maxPrepTime'] ?? ''}');
    final matches = _listedRecipeIds.map(_recipeResponse).where((recipe) {
      final name = recipe['name'] as String;
      final diets = (recipe['dietTypes'] as List<dynamic>).cast<String>();
      return (search.isEmpty || name.toLowerCase().contains(search)) &&
          (dietType == null || diets.contains(dietType)) &&
          (difficulty == null || recipe['difficulty'] == difficulty) &&
          (maxPrepTime == null ||
              (recipe['prepTimeMinutes'] as int? ?? 0) <= maxPrepTime);
    }).toList(growable: false);
    return _ok(200, _recipePage(matches, options));
  }

  ResponseBody _listFavoriteRecipes(RequestOptions options) {
    final matches = _recipeIds
        .where((id) => _recipeFavorites[id] == true)
        .map(_recipeResponse)
        .toList(growable: false);
    return _ok(200, _recipePage(matches, options));
  }

  ResponseBody _getRecipe(String recipeId) {
    if (!_recipeIds.contains(_baseRecipeId(recipeId))) {
      return _error(404, 'ERR_RECIPE_NOT_FOUND', 'Không tìm thấy công thức.');
    }
    return _ok(200, _recipeResponse(recipeId));
  }

  ResponseBody _updateRecipeFavorite(
    String recipeId,
    String action,
    Map<String, dynamic> body,
  ) {
    if (!_recipeIds.contains(recipeId)) {
      return _error(404, 'ERR_RECIPE_NOT_FOUND', 'Không tìm thấy công thức.');
    }
    if (action == 'favorite') {
      final value = body['isFavorite'];
      if (value is! bool) {
        return _error(
          400,
          'ERR_VALIDATION_FAILED',
          'Giá trị yêu thích không hợp lệ.',
        );
      }
      _recipeFavorites[recipeId] = value;
      if (value) {
        _recipeFavoritedAt.putIfAbsent(recipeId, DateTime.now);
      } else {
        _recipeFavoritedAt.remove(recipeId);
      }
    } else {
      final value = body['rating'];
      if (value != null && (value is! int || value < 1 || value > 5)) {
        return _error(400, 'ERR_VALIDATION_FAILED', 'Đánh giá không hợp lệ.');
      }
      _recipeRatings[recipeId] = value as int?;
    }
    return _ok(200, _favoriteState(recipeId));
  }

  Map<String, dynamic> _recipePage(
    List<Map<String, dynamic>> all,
    RequestOptions options,
  ) {
    final page = int.tryParse('${options.queryParameters['page'] ?? 0}') ?? 0;
    final size = int.tryParse('${options.queryParameters['size'] ?? 20}') ?? 20;
    final start = page * size;
    final end = start + size > all.length ? all.length : start + size;
    return <String, dynamic>{
      'items': start >= all.length
          ? <Map<String, dynamic>>[]
          : all.sublist(start, end),
      'page': page,
      'size': size,
      'totalElements': all.length,
      'totalPages': all.isEmpty ? 0 : (all.length / size).ceil(),
    };
  }

  static Map<String, dynamic> _demoNutrition(Object? calories) {
    if (calories is! num) return <String, dynamic>{'calories': calories};
    final kcal = calories.toDouble();
    double round1(double v) => (v * 10).roundToDouble() / 10;
    return <String, dynamic>{
      'calories': kcal,
      'proteinG': round1(kcal * 0.20 / 4),
      'carbsG': round1(kcal * 0.50 / 4),
      'fatG': round1(kcal * 0.30 / 9),
    };
  }

  Map<String, dynamic> _recipeResponse(String recipeId) {
    final baseId = _baseRecipeId(recipeId);
    final raw = DemoFixtures.recipe(baseId);
    final steps = (raw['steps'] as List<dynamic>)
        .map((step) => Map<String, dynamic>.from(step as Map))
        .map(
          (step) => <String, dynamic>{
            'stepNumber': step['step_number'],
            'instruction': step['instruction'],
            'durationMinutes': step['duration_minutes'],
          },
        )
        .toList(growable: false);
    final ingredients = (raw['ingredients'] as List<dynamic>)
        .map((name) => <String, dynamic>{'name': name})
        .toList(growable: false);
    final dietTypes = switch (baseId) {
      'demo-recipe-thit-chay' || 'demo-recipe-dau-hu' => <String>[
          'NONE',
          'VEGETARIAN'
        ],
      'demo-recipe-ca-kho' ||
      'demo-recipe-canh-chua' ||
      'demo-recipe-canh-muc' ||
      'demo-recipe-muc-chien' =>
        <String>['NONE', 'PESCATARIAN'],
      _ => <String>['NONE'],
    };
    final difficulty = switch (baseId) {
      'demo-recipe-dau-hu' ||
      'demo-recipe-canh-muc' ||
      'demo-recipe-com-ga' =>
        'EASY',
      'demo-recipe-ech-xao' => 'HARD',
      _ => 'MEDIUM',
    };
    return <String, dynamic>{
      'id': recipeId,
      'householdId': null,
      'name': baseId == recipeId
          ? raw['recipeName']
          : '${raw['recipeName']} ($recipeId)',
      'cuisine': 'Việt Nam',
      'dietTypes': dietTypes,
      'prepTimeMinutes': raw['prepTimeMinutes'],
      'cookTimeMinutes': raw['prepTimeMinutes'],
      'serves': 4,
      'difficulty': difficulty,
      'thumbnailUrl': raw['thumbnailUrl'],
      'ingredients': ingredients,
      'steps': steps,
      // Demo #64: suy macro từ calo theo tỉ lệ kcal 20/50/30 (P/C/F) để
      // widget dinh dưỡng có số liệu — CHỈ dùng cho bản demo.
      'nutrition': _demoNutrition(raw['calories']),
      'source': 'AI_SUGGESTED',
      'createdBy': null,
      'createdAt': '2026-09-20T08:00:00.000Z',
      'updatedAt': '2026-09-20T08:00:00.000Z',
      ..._favoriteState(recipeId),
    };
  }

  Map<String, dynamic> _favoriteState(String recipeId) {
    final isFavorite = _recipeFavorites[recipeId] ?? false;
    final rating = _recipeRatings[recipeId];
    return <String, dynamic>{
      'recipeId': recipeId,
      'myFavorite': isFavorite,
      'favoritedAt': _recipeFavoritedAt[recipeId]?.toUtc().toIso8601String(),
      'myRating': rating,
      'favoriteCount': isFavorite ? 1 : 0,
      'avgRating': rating?.toDouble(),
    };
  }

  // ── Auth ─────────────────────────────────────────────────────────

  ResponseBody _googleLogin() {
    _provider = 'GOOGLE';
    _email = 'demo@gmail.com';
    _fullName = 'Demo Google';
    return _ok(200, <String, dynamic>{
      ..._sessionPayload(),
      'accountLinked': false,
    });
  }

  ResponseBody _register(Map<String, dynamic> body) {
    final email = (body['email'] as String? ?? '').toLowerCase();
    if (email == takenEmail) {
      return _error(409, 'ERR_AUTH_003', 'Email này đã được đăng ký.');
    }
    _email = email;
    _fullName = body['fullName'] as String? ?? _fullName;
    _provider = 'EMAIL';
    _otpSends = 1;
    return _ok(201, <String, dynamic>{
      'requiresOtpVerification': true,
      'message': 'OTP đã được gửi đến email của bạn',
      'email': email,
    });
  }

  /// Luôn 200 kể cả email không tồn tại (chống dò email) — trừ khi chạm giới
  /// hạn 3 OTP đang active.
  ResponseBody _sendOtp() {
    _otpSends++;
    if (_otpSends > 3) {
      return _error(
        429,
        'ERR_AUTH_OTP_LIMIT',
        'Bạn đã yêu cầu OTP quá nhiều lần.',
      );
    }
    return _ok(200, <String, dynamic>{
      'message': 'Nếu email này đã đăng ký, OTP đã được gửi',
    });
  }

  ResponseBody _verifyOtp(Map<String, dynamic> body) {
    if ((body['otp'] as String? ?? '') != correctOtp) {
      return _error(
        400,
        'ERR_AUTH_OTP_INVALID',
        'Mã OTP không đúng hoặc đã hết hạn.',
      );
    }
    _otpSends = 0;
    _email = body['email'] as String? ?? _email;
    return _ok(200, _sessionPayload());
  }

  ResponseBody _login(Map<String, dynamic> body) {
    if (_failedLogins >= 3) {
      return _error(
        429,
        'ERR_AUTH_RATE_LIMIT',
        'Bạn đã nhập sai quá nhiều lần. Hãy thử lại sau.',
      );
    }
    if ((body['password'] as String? ?? '') != correctPassword) {
      _failedLogins++;
      return _error(401, 'ERR_AUTH_004', 'Email hoặc mật khẩu chưa đúng.');
    }
    _failedLogins = 0;
    _email = body['email'] as String? ?? _email;
    _provider = 'EMAIL';
    return _ok(200, _sessionPayload());
  }

  ResponseBody _refresh() => _ok(200, <String, dynamic>{
        'accessToken': _accessToken(),
        'refreshToken': 'demo-refresh-${DateTime.now().microsecondsSinceEpoch}',
        'expiresIn': 900,
      });

  /// Khác mọi response auth khác: JWT được phát hành kèm sẵn claim household,
  /// nên không cần refresh (S8.10).
  ResponseBody _qrJoin(Map<String, dynamic> body) {
    final code = (body['inviteCode'] as String? ?? '').toUpperCase();
    final failure = _inviteFailure(
      code,
      invalidCode: 'ERR_AUTH_INVITE_INVALID',
    );
    if (failure != null) return failure;

    _usedInviteCodes.add(code);
    _householdId = 'demo-household-0001';
    _role = 'MEMBER';
    _provider = 'GUEST';
    _userId = 'demo-guest-0002';
    _fullName = body['displayName'] as String? ?? 'Thành viên';
    _email = null;
    return _ok(201, <String, dynamic>{
      ..._sessionPayload(),
      'householdId': _householdId,
      'role': _role,
      'requiresProfileCompletion': true,
    });
  }

  ResponseBody _upgradeProfile(Map<String, dynamic> body) {
    final email = (body['email'] as String? ?? '').toLowerCase();
    if (email == takenEmail) {
      return _error(409, 'ERR_AUTH_003', 'Email này đã được đăng ký.');
    }
    _email = email;
    _provider = 'EMAIL';
    _fullName = body['fullName'] as String? ?? _fullName;
    _otpSends = 1;
    return _ok(200, <String, dynamic>{
      'accessToken': _accessToken(),
      'refreshToken': 'demo-refresh-upgrade',
      'expiresIn': 900,
      'requiresOtpVerification': true,
      'message': 'Vui lòng xác minh email để hoàn tất.',
    });
  }

  // ── Household ────────────────────────────────────────────────────

  ResponseBody _createHousehold(Map<String, dynamic> body) {
    if (_householdId != null) {
      return _error(409, 'ERR_HH_003', 'Tài khoản này đã thuộc một Nhà.');
    }
    _householdId = 'demo-household-0001';
    _role = 'OWNER';
    final code = _generateInviteCode();
    _issuedInviteCodes.add(code);
    return _ok(201, <String, dynamic>{
      'id': _householdId,
      'name': body['name'] as String? ?? 'Gia đình demo',
      'ownerId': _userId,
      'inviteCode': code,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    });
  }

  ResponseBody _previewInvite(String rawCode) {
    final code = rawCode.toUpperCase();
    if (code == expiredInviteCode) {
      return _error(400, 'ERR_HH_002', 'Mã mời đã hết hạn hoặc không hợp lệ.');
    }
    if (!_isKnownCode(code)) {
      return _error(400, 'ERR_HH_002', 'Mã mời đã hết hạn hoặc không hợp lệ.');
    }
    return _ok(200, <String, dynamic>{
      'householdName': 'Gia đình Nguyễn',
      'ownerName': 'Nguyễn Đình Phúc',
      'memberCount': 3,
      'expiresAt': DateTime.now()
          .toUtc()
          .add(const Duration(hours: 72))
          .toIso8601String(),
      'isValid': true,
    });
  }

  ResponseBody _joinHousehold(Map<String, dynamic> body) {
    final code = (body['code'] as String? ?? '').toUpperCase();
    final failure = _inviteFailure(code, invalidCode: 'ERR_HH_002');
    if (failure != null) return failure;

    _usedInviteCodes.add(code);
    _householdId = 'demo-household-0001';
    _role = 'MEMBER';
    return _ok(200, <String, dynamic>{
      'householdId': _householdId,
      'householdName': 'Gia đình Nguyễn',
      'role': _role,
      'requiresTokenRefresh': true,
    });
  }

  // ── Profile / family ─────────────────────────────────────────────

  ResponseBody _updateHealth(Map<String, dynamic> body) {
    _healthProfile = <String, dynamic>{
      ..._healthProfile,
      ...body,
      'userId': _userId,
      'allergens': _healthProfile['allergens'],
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    return _ok(200, _healthProfile);
  }

  ResponseBody _updateAllergens(Map<String, dynamic> body) {
    final ids = (body['allergenIds'] as List<dynamic>? ?? const <dynamic>[])
        .map((value) => (value as num).toInt())
        .toSet();
    final selected = DemoFixtures.allergens
        .where((allergen) => ids.contains(allergen['id']))
        .map((allergen) => Map<String, dynamic>.from(allergen))
        .toList(growable: false);
    _healthProfile = <String, dynamic>{
      ..._healthProfile,
      'allergens': selected,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    return _ok(200, selected);
  }

  Map<String, dynamic> _householdRoster() => <String, dynamic>{
        'id': _householdId ?? DemoFixtures.householdId,
        'name': 'Gia đình demo',
        'ownerId': DemoFixtures.ownerId,
        'role': _role,
        'memberCount': 1 + _otherMembers.length,
        'members': <Map<String, dynamic>>[
          <String, dynamic>{
            'userId': _userId,
            'fullName': _fullName,
            'avatarUrl': _avatarUrl,
            'role': _role,
            'provider': _provider,
            'joinedAt': '2026-09-01T08:00:00.000Z',
          },
          ..._otherMembers.map(Map<String, dynamic>.from),
        ],
      };

  /// `household-invite-role.yaml` `removeHouseholdMember`: 204 không body;
  /// 403 ERR_HH_004 khi caller không phải OWNER; 400 ERR_HH_007 khi tự xoá.
  ResponseBody _removeMember(String userId) {
    if (_role != 'OWNER') {
      return _error(403, 'ERR_HH_004', 'Insufficient permissions');
    }
    if (userId == _userId) {
      return _error(400, 'ERR_HH_007', 'Transfer ownership before leaving');
    }
    _otherMembers.removeWhere((m) => m['userId'] == userId);
    return _empty(204);
  }

  // ── Profile (PUT /users/me + POST /files) ─────────────────────────

  /// `auth-jwt.yaml` `updateMe`: partial update — key vắng/null = giữ nguyên.
  ResponseBody _updateMe(Map<String, dynamic> body) {
    final fullName = body['fullName'] as String?;
    final avatarUrl = body['avatarUrl'] as String?;
    if (fullName != null && fullName.length > 100) {
      return _json(400, <String, dynamic>{
        'success': false,
        'data': null,
        'error': <String, dynamic>{
          'code': 'ERR_VALIDATION_FAILED',
          'message': 'Validation failed',
          'fieldErrors': <String, String>{
            'fullName': 'fullName must be at most 100 characters',
          },
        },
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });
    }
    if (fullName != null) _fullName = fullName;
    if (avatarUrl != null) _avatarUrl = avatarUrl;
    return _ok(200, <String, dynamic>{
      'id': _userId,
      'email': _email,
      'fullName': _fullName,
      'avatarUrl': _avatarUrl,
    });
  }

  /// `object-storage.yaml` `uploadFile`: multipart part `file` → 201 + key/url.
  /// Demo không lưu byte — URL trỏ tới host giả nên ảnh không tải được; UI rơi
  /// về placeholder (Q9), đúng hành vi khi URL hỏng.
  ResponseBody _uploadFile(RequestOptions options) {
    final data = options.data;
    final file = data is FormData
        ? data.files
            .where((MapEntry<String, MultipartFile> e) => e.key == 'file')
            .map((MapEntry<String, MultipartFile> e) => e.value)
            .firstOrNull
        : null;
    if (file == null || file.length == 0) {
      return _error(
          400, 'ERR_FILE_INVALID', 'File must be a JPEG or PNG image');
    }
    if (file.length > 2 * 1024 * 1024) {
      return _error(400, 'ERR_FILE_TOO_LARGE', 'File exceeds 2MB');
    }
    final key = 'demo-avatar-${_fileSequence++}.jpg';
    return _ok(201, <String, dynamic>{
      'key': key,
      'url': 'https://demo.local/api/files/$key',
      'contentType': 'image/jpeg',
      'sizeBytes': file.length,
    });
  }

  // ── Inventory ────────────────────────────────────────────────────

  ResponseBody _listInventory(RequestOptions options) {
    final page = int.tryParse('${options.queryParameters['page'] ?? 0}') ?? 0;
    final size =
        int.tryParse('${options.queryParameters['size'] ?? 100}') ?? 100;
    final start = page * size;
    final items = start >= _inventory.length
        ? const <Map<String, dynamic>>[]
        : _inventory
            .skip(start)
            .take(size)
            .map(_copyMap)
            .toList(growable: false);
    return _ok(200, <String, dynamic>{
      'items': items,
      'page': page,
      'size': size,
      'totalElements': _inventory.length,
      'totalPages': _inventory.isEmpty ? 0 : (_inventory.length / size).ceil(),
    });
  }

  ResponseBody _getInventory(String id) {
    final item = _inventory.where((item) => item['id'] == id).firstOrNull;
    return item == null
        ? _error(
            404,
            'ERR_INVENTORY_NOT_FOUND',
            'Không tìm thấy mặt hàng trong kho.',
          )
        : _ok(200, item);
  }

  ResponseBody _createInventory(Map<String, dynamic> body) {
    final now = DateTime.now().toUtc().toIso8601String();
    final quantity = (body['quantity'] as num?)?.toDouble() ?? 0;
    final threshold = (body['lowStockThreshold'] as num?)?.toDouble();
    final item = <String, dynamic>{
      'id': 'demo-inventory-${_inventorySequence++}',
      'householdId': _householdId ?? DemoFixtures.householdId,
      'name': body['name'] as String? ?? 'Mặt hàng mới',
      'category': body['category'] as String?,
      'quantity': quantity,
      'unit': body['unit'] as String? ?? 'CÁI',
      'displayQuantity': quantity,
      'displayUnit': body['unit'] as String? ?? 'CÁI',
      'lowStockThreshold': threshold,
      'expiryDate': body['expiryDate'],
      'note': body['note'] as String?,
      'version': 1,
      'isLowStock': threshold != null && quantity <= threshold,
      'isExpiringSoon': _isExpiringSoon(body['expiryDate'] as String?),
      'createdBy': _userId,
      'createdAt': now,
      'updatedAt': now,
    };
    _inventory.add(item);
    _recordInventoryTransaction(
      item,
      reason: 'BOUGHT',
      delta: quantity,
      quantityAfter: quantity,
    );
    return _ok(201, item);
  }

  ResponseBody _updateInventory(String id, Map<String, dynamic> body) {
    final index = _inventory.indexWhere((item) => item['id'] == id);
    if (index < 0) {
      return _error(
        404,
        'ERR_INVENTORY_NOT_FOUND',
        'Không tìm thấy mặt hàng trong kho.',
      );
    }
    final previous = _inventory[index];
    final expectedVersion = (body['version'] as num?)?.toInt();
    if (expectedVersion != previous['version']) {
      return _error(
        409,
        'ERR_INVENTORY_VERSION_CONFLICT',
        'Mặt hàng đã được thay đổi ở nơi khác. Hãy tải lại và thử lại.',
      );
    }
    final quantity = (body['quantity'] as num?)?.toDouble() ??
        (previous['quantity'] as double);
    final threshold = (body['lowStockThreshold'] as num?)?.toDouble();
    final updated = <String, dynamic>{
      ...previous,
      ...body,
      'quantity': quantity,
      'displayQuantity': quantity,
      'displayUnit': body['unit'] ?? previous['displayUnit'],
      'lowStockThreshold': threshold,
      'version': (previous['version'] as int) + 1,
      'isLowStock': threshold != null && quantity <= threshold,
      'isExpiringSoon': _isExpiringSoon(body['expiryDate'] as String?),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    _inventory[index] = updated;
    _recordInventoryTransaction(
      updated,
      reason: body['reason'] as String? ?? 'CORRECTED',
      delta: quantity - (previous['quantity'] as num).toDouble(),
      quantityAfter: quantity,
      wasteCause: body['wasteCause'] as String?,
    );
    return _ok(200, updated);
  }

  ResponseBody _deleteInventory(String id, Map<String, dynamic> body) {
    final index = _inventory.indexWhere((item) => item['id'] == id);
    if (index < 0) {
      return _error(
        404,
        'ERR_INVENTORY_NOT_FOUND',
        'Mặt hàng này đã không còn trong kho.',
      );
    }
    final expectedVersion = (body['version'] as num?)?.toInt();
    if (expectedVersion != _inventory[index]['version']) {
      return _error(
        409,
        'ERR_INVENTORY_VERSION_CONFLICT',
        'Mặt hàng đã được thay đổi ở nơi khác. Hãy tải lại và thử lại.',
      );
    }
    final item = _inventory.removeAt(index);
    _recordInventoryTransaction(
      item,
      reason: body['reason'] as String? ?? 'CORRECTED',
      delta: -(item['quantity'] as num).toDouble(),
      quantityAfter: 0,
      wasteCause: body['wasteCause'] as String?,
    );
    _processedInventory[id] = body['reason'] as String? ?? 'CORRECTED';
    return _okEmpty(200);
  }

  ResponseBody _listInventoryTransactions(String id, RequestOptions options) {
    final item = _inventory.where((value) => value['id'] == id).firstOrNull;
    if (item == null) {
      return _error(
        404,
        'ERR_INVENTORY_NOT_FOUND',
        'Không tìm thấy mặt hàng trong kho.',
      );
    }
    final history = _inventoryTransactions.putIfAbsent(id, () {
      return <Map<String, dynamic>>[
        _transaction(
          item,
          reason: 'BOUGHT',
          delta: (item['quantity'] as num).toDouble(),
          quantityAfter: (item['quantity'] as num).toDouble(),
          createdAt: item['createdAt'] as String,
        ),
      ];
    });
    final page = int.tryParse('${options.queryParameters['page'] ?? 0}') ?? 0;
    final size = int.tryParse('${options.queryParameters['size'] ?? 20}') ?? 20;
    final start = page * size;
    final items = start >= history.length
        ? const <Map<String, dynamic>>[]
        : history.skip(start).take(size).map(_copyMap).toList(growable: false);
    return _ok(200, <String, dynamic>{
      'items': items,
      'page': page,
      'size': size,
      'totalElements': history.length,
      'totalPages': history.isEmpty ? 0 : (history.length / size).ceil(),
    });
  }

  ResponseBody _inventoryQuickAction(String id, Map<String, dynamic> body) {
    final action = body['action'] as String?;
    if (action != 'MARK_USED' && action != 'DISCARD') {
      return _error(400, 'ERR_VALIDATION_FAILED', 'Thao tác không hợp lệ.');
    }
    final index = _inventory.indexWhere((item) => item['id'] == id);
    if (index < 0) {
      final previousReason = _processedInventory[id];
      if (previousReason == null) {
        return _error(
          404,
          'ERR_INVENTORY_NOT_FOUND',
          'Mặt hàng này đã không còn trong kho.',
        );
      }
      return _ok(200, <String, dynamic>{
        'itemId': id,
        'itemName': 'Mặt hàng',
        'action': action,
        'applied': false,
        'transactionReason': previousReason,
      });
    }
    final item = _inventory.removeAt(index);
    final reason = action == 'MARK_USED' ? 'COOKED' : 'WASTE';
    _recordInventoryTransaction(
      item,
      reason: reason,
      delta: -(item['quantity'] as num).toDouble(),
      quantityAfter: 0,
    );
    _processedInventory[id] = reason;
    return _ok(200, <String, dynamic>{
      'itemId': id,
      'itemName': item['name'],
      'action': action,
      'applied': true,
      'transactionReason': reason,
    });
  }

  void _recordInventoryTransaction(
    Map<String, dynamic> item, {
    required String reason,
    required double delta,
    required double quantityAfter,
    String? wasteCause,
  }) {
    final transaction = _transaction(
      item,
      reason: reason,
      delta: delta,
      quantityAfter: quantityAfter,
      wasteCause: wasteCause,
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
    _inventoryTransactions
        .putIfAbsent(item['id'] as String, () => <Map<String, dynamic>>[])
        .insert(0, transaction);
  }

  Map<String, dynamic> _transaction(
    Map<String, dynamic> item, {
    required String reason,
    required double delta,
    required double quantityAfter,
    required String createdAt,
    String? wasteCause,
  }) {
    return <String, dynamic>{
      'id': 'demo-tx-${DateTime.now().microsecondsSinceEpoch}-$reason',
      'inventoryItemId': item['id'],
      'actorId': _userId,
      'reason': reason,
      'quantityDelta': delta,
      'unit': item['unit'],
      'quantityAfter': quantityAfter,
      'note': null,
      'wasteCause': wasteCause,
      'createdAt': createdAt,
    };
  }

  // ── Meal plan / vote ─────────────────────────────────────────────

  Map<String, dynamic> _currentPlan() => _planForWeek(_currentWeekStart());

  Map<String, dynamic> _planForWeek(String weekStart) {
    final id = 'demo-plan-$weekStart';
    return _plans.putIfAbsent(id, () => DemoFixtures.mealPlan(weekStart));
  }

  ResponseBody _routeDish({
    required String method,
    required String planId,
    required String slotId,
    required String? dishId,
    required Map<String, dynamic> body,
  }) {
    final plan = _plans[planId];
    if (plan == null) {
      return _error(
        404,
        'ERR_PLAN_NOT_FOUND',
        'Không tìm thấy kế hoạch bữa ăn.',
      );
    }
    if (plan['status'] == 'CONFIRMED') {
      return _error(409, 'ERR_PLAN_003', 'Menu confirmed');
    }
    final slot = _slotOf(plan, slotId);
    if (slot == null) {
      return _error(404, 'ERR_SLOT_NOT_FOUND', 'Không tìm thấy khung bữa ăn.');
    }
    if (dishId == null && method == 'POST') {
      final dishes = slot['dishes'] as List<dynamic>;
      final dish = <String, dynamic>{
        'id': 'demo-dish-${_dishSequence++}',
        'slotId': slotId,
        'sortOrder': dishes.length,
        'status': 'EMPTY',
        'recipe': null,
      };
      dishes.add(dish);
      return _ok(201, dish);
    }
    final dish = _dishOf(slot, dishId);
    if (dish == null) {
      return _error(
        404,
        'ERR_DISH_NOT_FOUND',
        'Không tìm thấy món trong khung bữa ăn.',
      );
    }
    if (method == 'PUT') {
      final recipeId = body['recipeId'] as String?;
      final recipeName = body['recipeName'] as String?;
      if (recipeId == null || recipeName == null) {
        return _error(
          400,
          'ERR_PLAN_INPUT',
          'Cần chọn một món ăn trước khi xác nhận.',
        );
      }
      dish
        ..['status'] = 'CONFIRMED'
        ..['recipe'] = <String, dynamic>{
          'recipeId': recipeId,
          'recipeName': recipeName,
          'source': 'MANUAL',
        };
      return _ok(200, dish);
    }
    if (method == 'DELETE') {
      (slot['dishes'] as List<dynamic>).removeWhere(
        (candidate) => (candidate as Map<String, dynamic>)['id'] == dishId,
      );
      _suggestions.remove(dishId);
      return _empty(204);
    }
    return _error(
      405,
      'ERR_DEMO_METHOD',
      'Phương thức này chưa được hỗ trợ trong bản demo.',
    );
  }

  Map<String, dynamic> _attendanceOf(Map<String, dynamic> slot) {
    final status = _attendance[slot['id']] ?? 'UNKNOWN';
    final date = DateTime.parse(slot['slotDate'] as String);
    final now = DateTime.now().toUtc().add(const Duration(hours: 7));
    final editable = !date.isBefore(DateTime(now.year, now.month, now.day)) &&
        _role != 'REMOTE_VIEWER';
    return <String, dynamic>{
      'slotId': slot['id'],
      'members': [
        <String, dynamic>{
          'userId': _userId,
          'fullName': _fullName,
          'status': status,
        },
      ],
      'attendingCount': status == 'ATTENDING' ? 1 : 0,
      'notAttendingCount': status == 'NOT_ATTENDING' ? 1 : 0,
      'unknownCount': status == 'UNKNOWN' ? 1 : 0,
      'myStatus': status,
      'editable': editable,
    };
  }

  ResponseBody _routeSuggestion(
    String method,
    String pid,
    String sid,
    String did,
    String action,
    Map<String, dynamic> body,
  ) {
    final plan = _plans[pid];
    final slot = plan == null ? null : _slotOf(plan, sid);
    final dish = slot == null ? null : _dishOf(slot, did);
    if (plan == null || dish == null) {
      return _error(404, 'ERR_PLAN_DISH_NOT_FOUND', 'Missing dish');
    }
    if (method != 'GET' && plan['status'] == 'CONFIRMED') {
      return _error(409, 'ERR_PLAN_003', 'Menu confirmed');
    }
    if (action == 'suggestions') {
      if (method == 'POST') {
        _suggestions[did] = DemoFixtures.suggestions().map((m) {
          final row = _copyMap(m);
          row['id'] = 'suggestion-${_dishSequence++}';
          row['hardConstraintStatus'] = 'PASSED';
          return row;
        }).toList();
      }
      return _ok(200, _suggestions[did] ?? <Map<String, dynamic>>[]);
    }
    final row = (_suggestions[did] ?? [])
        .where((r) => r['id'] == body['suggestionId'])
        .firstOrNull;
    if (row == null) {
      return _error(404, 'ERR_PLAN_SUGGESTION_NOT_FOUND', 'Missing suggestion');
    }
    dish['status'] = 'CONFIRMED';
    dish['recipe'] = <String, dynamic>{
      'recipeId': row['recipeId'],
      'recipeName': row['recipeName'],
      'source': 'AI',
    };
    return _ok(200, dish);
  }

  // ── Cooking ──────────────────────────────────────────────────────

  ResponseBody _startCooking(Map<String, dynamic> body) {
    final recipeId = body['recipeId'] as String?;
    if (recipeId == null) {
      return _error(
        400,
        'ERR_COOKING_INPUT',
        'Cần chọn công thức trước khi bắt đầu nấu.',
      );
    }
    final recipe = DemoFixtures.recipe(_baseRecipeId(recipeId));
    final session = <String, dynamic>{
      'id': 'demo-cooking-${_cookingSequence++}',
      'householdId': _householdId ?? DemoFixtures.householdId,
      'recipeId': recipeId,
      'recipeName': recipe['recipeName'],
      'startedBy': _userId,
      'status': 'ACTIVE',
      'totalSteps': (recipe['steps'] as List<dynamic>).length,
      // W1: công thức demo không ghi số suất ⇒ không quy, sheet nguyên liệu
      // chỉ liệt kê tên (servingsTarget vắng ⇒ không có bộ chọn số người).
      'ingredientsSnapshot': (recipe['ingredients'] as List<dynamic>)
          .map((name) => <String, dynamic>{'name': name})
          .toList(growable: false),
      'startedAt': DateTime.now().toUtc().toIso8601String(),
      'endedAt': null,
    };
    _cookingSessions[session['id'] as String] = session;
    return _ok(201, session);
  }

  /// Mô phỏng OAS [AMEND OD-04]: thiếu kho mà chưa xác nhận → 409 kèm
  /// `details.missingIngredients`, session/kho KHÔNG đổi (rollback).
  ResponseBody _completeCooking(String sessionId,
      {required bool allowShortfall}) {
    final session = _cookingSessions[sessionId];
    if (session == null) {
      return _error(
        404,
        'ERR_COOKING_NOT_FOUND',
        'Không tìm thấy phiên nấu ăn.',
      );
    }
    if (session['status'] == 'COMPLETED' || session['status'] == 'ABANDONED') {
      return _error(409, 'ERR_SESSION_ALREADY_ENDED', 'Phiên nấu đã kết thúc.');
    }
    final deductions = _cookingDeductions(session['recipeId'] as String);
    final missing = deductions
        .where((d) => (d['shortfallQuantity'] as double) > 0)
        .map((d) => <String, dynamic>{
              'ingredientName': d['ingredientName'],
              'requiredQuantity': d['requiredQuantity'],
              'availableQuantity': d['deductedQuantity'],
              'shortfallQuantity': d['shortfallQuantity'],
              'unit': d['requiredUnit'],
            })
        .toList();
    if (missing.isNotEmpty && !allowShortfall) {
      return _error(
        409,
        'ERR_INSUFFICIENT_STOCK_FOR_RECIPE',
        'Not enough stock for this recipe; inventory was not changed',
        details: <String, dynamic>{'missingIngredients': missing},
      );
    }
    session
      ..['status'] = 'COMPLETED'
      ..['endedAt'] = DateTime.now().toUtc().toIso8601String();
    return _ok(200, _cookingResult(session));
  }

  ResponseBody _abandonCooking(String sessionId) {
    final session = _cookingSessions[sessionId];
    if (session == null) {
      return _error(
        404,
        'ERR_COOKING_NOT_FOUND',
        'Không tìm thấy phiên nấu ăn.',
      );
    }
    session
      ..['status'] = 'ABANDONED'
      ..['endedAt'] = DateTime.now().toUtc().toIso8601String();
    return _ok(200, session);
  }

  /// Trợ lý nấu ăn (#157) — demo chỉ trả lời STEP_QA dạng rút gọn theo bước
  /// đang xem, đủ để đi hết luồng FAB → sheet → bubble.
  ResponseBody _createAssistantSession(Map<String, dynamic> body) {
    final cookingSessionId = body['cookingSessionId'] as String?;
    if (body['contextType'] == 'COOKING') {
      final session = _cookingSessions[cookingSessionId];
      if (session == null || session['status'] != 'IN_PROGRESS') {
        return _error(422, 'ERR_ASSISTANT_CONTEXT_INVALID',
            'Buổi nấu không còn diễn ra.');
      }
    }
    final id = 'demo-assistant-${_cookingSequence++}';
    _assistantSessions[id] = <String, dynamic>{
      'id': id,
      'contextType': body['contextType'],
      'cookingSessionId': cookingSessionId,
      'mealPlanId': body['mealPlanId'],
      'slotId': body['slotId'],
      'horizonDays': body['contextType'] == 'PLANNING'
          ? (body['horizonDays'] as int? ?? 1)
          : null,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    return _ok(201, _assistantSessions[id]);
  }

  /// Trả 202 như BE thật; lượt "xong" ngay, FE đọc qua GET turns.
  ResponseBody _sendAssistantMessage(
      String assistantSessionId, Map<String, dynamic> body) {
    final assistant = _assistantSessions[assistantSessionId];
    if (assistant == null) {
      return _error(404, 'ERR_ASSISTANT_SESSION_NOT_FOUND',
          'Không tìm thấy phiên trợ lý.');
    }
    final clientKey = '$assistantSessionId|${body['clientTurnId']}';
    final existing = _assistantClientTurns[clientKey];
    if (existing != null) return _ok(200, _assistantTurns[existing]);
    final cooking = assistant['contextType'] == 'COOKING';
    final session = _cookingSessions[assistant['cookingSessionId']];
    if (cooking &&
        (session == null ||
            session['status'] == 'COMPLETED' ||
            session['status'] == 'ABANDONED')) {
      return _error(
          422, 'ERR_ASSISTANT_CONTEXT_INVALID', 'Phiên nấu đã kết thúc.');
    }
    final turnId = 'demo-turn-${_cookingSequence++}';
    _assistantClientTurns[clientKey] = turnId;
    final result = cooking
        ? _assistCookingResult(turnId, session!, body)
        : _assistMealResult(turnId, assistant);
    _assistantTurns[turnId] = <String, dynamic>{
      'turnId': turnId,
      'status': 'ANSWERED',
      'errorCode': null,
      'result': result,
    };
    assistant['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    _assistantHistory.putIfAbsent(assistantSessionId, () => <Map<String, dynamic>>[])
      ..add(<String, dynamic>{
        'id': '$turnId-u',
        'role': 'USER',
        'text': body['text'],
        'clientTurnId': body['clientTurnId'],
        'replyStatus': 'ANSWERED',
        'turn': null,
      })
      ..add(<String, dynamic>{
        'id': '$turnId-a',
        'role': 'AI',
        'text': result['answer'],
        'turn': result,
      });
    return _ok(202, <String, dynamic>{
      'turnId': turnId,
      'status': 'PENDING',
      'errorCode': null,
      'result': null,
    });
  }

  /// Trả lời GLOBAL/PLANNING của demo: 2 thẻ món mẫu; PLANNING thêm thực đơn
  /// theo số ngày của phiên.
  Map<String, dynamic> _assistMealResult(
      String turnId, Map<String, dynamic> assistant) {
    const cards = <Map<String, dynamic>>[
      <String, dynamic>{
        'kbRecipeId': 'demo-kb-1',
        'name': 'Canh chua cá lóc',
        'reason': 'Dùng cà chua sắp hết hạn',
        'missingIngredients': <String>['me chua'],
        'allergenTags': <String>['fish'],
      },
      <String, dynamic>{
        'kbRecipeId': 'demo-kb-2',
        'name': 'Rau muống xào tỏi',
        'reason': 'Nhanh, hợp cả nhà',
        'missingIngredients': <String>[],
        'allergenTags': <String>[],
      },
    ];
    final days = assistant['horizonDays'] as int? ?? 0;
    return <String, dynamic>{
      'turnId': turnId,
      'answer': 'Gợi ý vài món cho bạn (demo).',
      'agent': 'meal',
      'allergenNote': null,
      'recipeCards': cards,
      'mealPlan': <Map<String, dynamic>>[
        for (var d = 1; d <= days; d++)
          <String, dynamic>{
            'day': d,
            'mealType': 'DINNER',
            'dishes': <Map<String, dynamic>>[cards[(d - 1) % cards.length]],
          },
      ],
      'cooking': null,
      'suspectedDishes': <Object>[],
      'question': null,
      'needsInput': false,
      // PLANNING: một đề xuất thêm món để thử thẻ xác nhận (S6/S7).
      'actions': days == 0
          ? <Object>[]
          : <Map<String, dynamic>>[
              <String, dynamic>{
                'actionId': '$turnId-action',
                'type': 'MEALPLAN_ADD_DISH',
                'summary': 'Canh chua cá lóc · ngày 1 · DINNER',
                'status': 'PENDING',
                'expiresAt': DateTime.now()
                    .toUtc()
                    .add(const Duration(minutes: 30))
                    .toIso8601String(),
              },
            ],
      'fallback': true,
    };
  }

  Map<String, dynamic> _assistCookingResult(String turnId,
      Map<String, dynamic> session, Map<String, dynamic> body) {
    final viewedStep = body['currentStep'] as int? ?? 1;
    final steps = DemoFixtures.recipe(
            _baseRecipeId(session['recipeId'] as String))['steps']
        as List<dynamic>;
    final step = steps.cast<Map<String, dynamic>>().firstWhere(
          (s) => s['step_number'] == viewedStep,
          orElse: () => steps.first as Map<String, dynamic>,
        );
    return <String, dynamic>{
      'turnId': turnId,
      'answer': 'Bước ${step['step_number']}: ${step['instruction']}',
      'agent': 'cooking',
      'allergenNote': null,
      'recipeCards': <Object>[],
      'mealPlan': <Object>[],
      'cooking': <String, dynamic>{
        'substitutes': <Object>[],
        'blockedSubstitutes': <Object>[],
        'scaledIngredients': <Object>[],
        'stepRef': step['step_number'],
      },
      'suspectedDishes': <Object>[],
      'question': null,
      'needsInput': false,
      'actions': <Object>[],
      'fallback': true,
    };
  }

  ResponseBody _getCookingSession(String sessionId) {
    final session = _cookingSessions[sessionId];
    return session == null
        ? _error(404, 'ERR_COOKING_NOT_FOUND', 'Không tìm thấy phiên nấu ăn.')
        : _ok(200, _cookingResult(session));
  }

  Map<String, dynamic> _cookingResult(Map<String, dynamic> session) =>
      <String, dynamic>{
        'session': session,
        'ingredientDeductions':
            _cookingDeductions(session['recipeId'] as String),
      };

  /// Canh chua thiếu nguyên liệu (để demo nhánh 409/"Hoàn tất dù thiếu"),
  /// các món khác đủ kho. Đơn vị theo enum chuẩn của OAS.
  List<Map<String, dynamic>> _cookingDeductions(String recipeId) =>
      recipeId == 'demo-recipe-canh-chua'
          ? <Map<String, dynamic>>[
              _deduction('Cá lóc', 500, 'GRAM', 500),
              _deduction('Cà chua', 200, 'GRAM', 120),
              _deduction('Nước dừa', 200, 'MILLILITER', 0),
            ]
          : <Map<String, dynamic>>[
              _deduction('Cá lóc', 500, 'GRAM', 500),
              _deduction('Nước dừa', 200, 'MILLILITER', 200),
            ];

  Map<String, dynamic> _deduction(
          String name, double required, String unit, double deducted) =>
      <String, dynamic>{
        'ingredientName': name,
        'requiredQuantity': required,
        'requiredUnit': unit,
        'deductedQuantity': deducted,
        'shortfallQuantity': required - deducted,
        'matchedItemCount': deducted > 0 ? 1 : 0,
      };

  // ── Helpers ──────────────────────────────────────────────────────

  Map<String, dynamic>? _slotOf(Map<String, dynamic> plan, String slotId) {
    final slots = (plan['slots'] as List<dynamic>).cast<Map<String, dynamic>>();
    return slots.where((slot) => slot['id'] == slotId).firstOrNull;
  }

  Map<String, dynamic>? _dishOf(Map<String, dynamic> slot, String? dishId) {
    if (dishId == null) return null;
    final dishes =
        (slot['dishes'] as List<dynamic>).cast<Map<String, dynamic>>();
    return dishes.where((dish) => dish['id'] == dishId).firstOrNull;
  }

  Map<String, dynamic> _copyMap(Map<String, dynamic> value) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

  bool _isExpiringSoon(String? rawDate) {
    if (rawDate == null) return false;
    final date = DateTime.tryParse(rawDate);
    return date != null &&
        !date.isAfter(DateTime.now().add(const Duration(days: 3)));
  }

  String _currentWeekStart() {
    final now = DateTime.now();
    final monday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: now.weekday - DateTime.monday));
    return '${monday.year.toString().padLeft(4, '0')}-${monday.month.toString().padLeft(2, '0')}-${monday.day.toString().padLeft(2, '0')}';
  }

  ResponseBody? _inviteFailure(String code, {required String invalidCode}) {
    if (code == racedInviteCode || _usedInviteCodes.contains(code)) {
      return _error(400, 'ERR_HH_005', 'Mã mời này đã được sử dụng.');
    }
    if (code == expiredInviteCode || !_isKnownCode(code)) {
      return _error(400, invalidCode, 'Mã mời đã hết hạn hoặc không hợp lệ.');
    }
    return null;
  }

  bool _isKnownCode(String code) =>
      code == validInviteCode ||
      code == racedInviteCode ||
      _issuedInviteCodes.contains(code);

  String _generateInviteCode() {
    const String alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    // Không dùng Random: lấy timestamp để mã ổn định trong một phiên demo và
    // dễ đọc lại khi cần thử lại cùng một kịch bản.
    var seed = DateTime.now().microsecondsSinceEpoch;
    final buffer = StringBuffer();
    for (var i = 0; i < 8; i++) {
      buffer.write(alphabet[seed % alphabet.length]);
      seed ~/= alphabet.length;
    }
    return buffer.toString();
  }

  // ── Dựng response ────────────────────────────────────────────────

  Map<String, dynamic> _sessionPayload() => <String, dynamic>{
        'accessToken': _accessToken(),
        'refreshToken': 'demo-refresh-${DateTime.now().microsecondsSinceEpoch}',
        'expiresIn': 900,
        'user': <String, dynamic>{
          'id': _userId,
          'email': _email,
          'fullName': _fullName,
          'avatarUrl': _avatarUrl,
        },
      };

  /// JWT không ký — chỉ phần payload là thật để `decodeJwtPayload` đọc được
  /// `household_id`/`role`/`provider` (claim giữ snake_case theo
  /// naming-convention.md §4).
  String _accessToken() {
    String encode(Map<String, dynamic> part) =>
        base64Url.encode(utf8.encode(jsonEncode(part))).replaceAll('=', '');

    final header = encode(<String, dynamic>{'alg': 'none', 'typ': 'JWT'});
    final payload = encode(<String, dynamic>{
      'sub': _userId,
      'household_id': _householdId,
      'role': _role,
      'provider': _provider,
    });
    return '$header.$payload.demo-signature';
  }

  // ── Shopping Handlers ────────────────────────────────────────────

  ResponseBody _listShopping() {
    final byCategory = <String, List<Map<String, dynamic>>>{};
    for (final item in _shoppingItems) {
      final cat = item['category'] as String? ?? 'Khác';
      byCategory
          .putIfAbsent(cat, () => <Map<String, dynamic>>[])
          .add(_copyMap(item));
    }
    final groups = byCategory.entries
        .map((e) => <String, dynamic>{'category': e.key, 'items': e.value})
        .toList(growable: false);
    return _ok(200, <String, dynamic>{'itemsByCategory': groups});
  }

  ResponseBody _createShoppingItem(Map<String, dynamic> body) {
    final now = DateTime.now().toUtc().toIso8601String();
    final quantity = (body['quantity'] as num?)?.toDouble() ?? 1.0;
    final unit = body['unit'] as String? ?? 'CÁI';
    final item = <String, dynamic>{
      'id': 'demo-shop-${_shopSequence++}',
      'shoppingListId': null,
      'name': body['name'] as String? ?? 'Món mới',
      'quantity': quantity,
      'unit': unit,
      'displayQuantity': quantity,
      'displayUnit': unit,
      'category': body['category'] as String?,
      'status': 'PENDING',
      'source': 'MANUAL',
      'version': 1,
      'createdBy': _userId,
      'createdAt': now,
      'updatedAt': now,
    };
    _shoppingItems.add(item);
    return _ok(201, item);
  }

  /// #239 — cùng bảng số ngày tạm của BE (`app.inventory.expiry-defaults`).
  static const Map<String, int> _demoExpiryDays = <String, int>{
    'Rau củ': 5,
    'Thịt cá': 2,
    'Trứng sữa': 14,
    'Ngũ cốc': 180,
    'Gia vị': 365,
  };

  ResponseBody _checkoutPreview() {
    const literals = <String>{'g', 'kg', 'ml', 'l', 'quả', 'cái'};
    final today = DateTime.now();
    final items = <Map<String, dynamic>>[
      for (final item in _shoppingItems)
        if (item['status'] == 'COMPLETED' && item['inInventory'] != true)
          () {
            final category = item['category'] as String?;
            final days = category == null ? null : _demoExpiryDays[category];
            final unit = (item['displayUnit'] as String? ?? '').toLowerCase();
            return <String, dynamic>{
              'shoppingItemId': item['id'],
              'version': item['version'] ?? 1,
              'name': item['name'],
              'category': category,
              'quantity': item['displayQuantity'] ?? item['quantity'],
              'unit': literals.contains(unit) ? unit : 'cái',
              'suggestedExpiryDate': days == null
                  ? null
                  : toApiDate(today.add(Duration(days: days))),
              'expirySource': days == null ? 'NONE' : 'CATEGORY_DEFAULT',
              'duplicate': false,
              'existingItemId': null,
            };
          }(),
    ];
    return _ok(200, <String, dynamic>{
      'weekStart': toApiDate(today),
      'items': items,
    });
  }

  ResponseBody _batchCreateInventory(Map<String, dynamic> body) {
    final rows = (body['items'] as List<dynamic>? ?? const <dynamic>[])
        .map((raw) => Map<String, dynamic>.from(raw as Map))
        .toList();
    // All-or-nothing như BE: kiểm nguồn đi chợ trước khi ghi lô nào.
    for (var i = 0; i < rows.length; i++) {
      final source = rows[i]['sourceShoppingItemId'];
      if (source == null) continue;
      final item = _shoppingItems.where((s) => s['id'] == source).firstOrNull;
      if (item == null || item['inInventory'] == true) {
        return _error(
          409,
          'ERR_SHOP_ITEM_ALREADY_IN_INVENTORY',
          'Món này đã được cất vào kho.',
          details: <String, dynamic>{'index': i},
        );
      }
    }
    final created = <Map<String, dynamic>>[];
    for (final row in rows) {
      _createInventory(row);
      created.add(_inventory.last);
      final source = row['sourceShoppingItemId'];
      if (source == null) continue;
      final index = _shoppingItems.indexWhere((s) => s['id'] == source);
      final item = _shoppingItems[index];
      _shoppingItems[index] = <String, dynamic>{
        ...item,
        'inInventory': true,
        'version': (item['version'] as int? ?? 1) + 1,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      };
    }
    return _ok(201, <String, dynamic>{'items': created});
  }

  ResponseBody _completeShoppingItem(String id, Map<String, dynamic> body) {
    final index = _shoppingItems.indexWhere((item) => item['id'] == id);
    if (index < 0) {
      return _error(
        404,
        'ERR_SHOPPING_NOT_FOUND',
        'Không tìm thấy mục mua sắm.',
      );
    }
    final item = _shoppingItems[index];
    if (item['inInventory'] == true) {
      return _error(
        409,
        'ERR_SHOP_ITEM_ALREADY_IN_INVENTORY',
        'Món này đã được cất vào kho.',
      );
    }
    final currentStatus = item['status'] as String? ?? 'PENDING';
    final newStatus = currentStatus == 'COMPLETED' ? 'PENDING' : 'COMPLETED';
    final updated = <String, dynamic>{
      ...item,
      'status': newStatus,
      // #133 — giá sticky: chỉ đổi khi có `price` mới (giống BE).
      if (body.containsKey('price')) 'price': body['price'],
      if (body.containsKey('price')) 'priceCurrency': body['currency'] ?? 'VND',
      'version': (item['version'] as int? ?? 1) + 1,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    _shoppingItems[index] = updated;
    return _ok(200, updated);
  }

  /// #134 — `PATCH /shopping/items/{id}` chỉ `assignedTo` (key-presence:
  /// vắng key = giữ nguyên, `null` = bỏ giao).
  ResponseBody _assignShoppingItem(String id, Map<String, dynamic> body) {
    final index = _shoppingItems.indexWhere((item) => item['id'] == id);
    if (index < 0) {
      return _error(
        404,
        'ERR_SHOPPING_NOT_FOUND',
        'Không tìm thấy mục mua sắm.',
      );
    }
    final item = _shoppingItems[index];
    final updated = <String, dynamic>{
      ...item,
      if (body.containsKey('assignedTo')) 'assignedTo': body['assignedTo'],
      'version': (item['version'] as int? ?? 1) + 1,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    _shoppingItems[index] = updated;
    return _ok(200, updated);
  }

  /// `DELETE /shopping/items` — xoá mọi món chưa mua (demo là OWNER).
  ResponseBody _clearPendingShopping() {
    final before = _shoppingItems.length;
    _shoppingItems.removeWhere((item) => item['status'] == 'PENDING');
    return _ok(200, <String, dynamic>{
      'deletedCount': before - _shoppingItems.length,
      'skippedAutoCount': 0,
    });
  }

  ResponseBody _deleteShoppingItem(String id) {
    final index = _shoppingItems.indexWhere((item) => item['id'] == id);
    if (index >= 0) {
      _shoppingItems.removeAt(index);
    }
    return _ok(200, <String, dynamic>{'success': true});
  }

  // ── Dependent Handlers ───────────────────────────────────────────

  /// OAS `DependentCreateResponse` (#125 §16.2 c): KHÔNG có
  /// `guardianActive`/`dietType`/`allergens`; DOB thiếu → `null`.
  ResponseBody _createDependent(Map<String, dynamic> body) {
    final id = 'demo-dep-${_depSequence++}';
    final displayName = body['displayName'] as String? ?? '';
    final dob = body['dateOfBirth'] as String?;
    _dependents.add(<String, dynamic>{
      'id': id,
      'guardianUserId': _userId,
      'guardianActive': true,
      'displayName': displayName,
      'dateOfBirth': dob,
      'dietType': null,
      'allergens': <Map<String, dynamic>>[],
    });
    return _ok(201, <String, dynamic>{
      'id': id,
      'householdId': _householdId ?? DemoFixtures.householdId,
      'guardianUserId': _userId,
      'displayName': displayName,
      'dateOfBirth': dob,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Map<String, dynamic>? _findDependent(String id) =>
      _dependents.where((d) => d['id'] == id).firstOrNull;

  ResponseBody _dependentNotFound() =>
      _error(404, 'ERR_DEP_001', 'Dependent not found');

  ResponseBody _getDependent(String id) {
    final dep = _findDependent(id);
    if (dep == null) return _dependentNotFound();
    return _ok(200, dep);
  }

  /// OAS `deleteDependent`: 200 `data: null`.
  ResponseBody _deleteDependent(String id) {
    final dep = _findDependent(id);
    if (dep == null) return _dependentNotFound();
    _dependents.remove(dep);
    _dependentHealth.remove(id);
    return _okEmpty(200);
  }

  /// Target phải là OWNER/MEMBER của roster demo → nếu không 400
  /// `ERR_DEP_004`. Thành công → `guardianActive = true`.
  ResponseBody _changeDependentGuardian(String id, Map<String, dynamic> body) {
    final dep = _findDependent(id);
    if (dep == null) return _dependentNotFound();
    final target = body['guardianUserId'] as String?;
    final members = _householdRoster()['members'] as List<Map<String, dynamic>>;
    final valid = members.any((m) =>
        m['userId'] == target &&
        (m['role'] == 'OWNER' || m['role'] == 'MEMBER'));
    if (!valid) {
      return _error(400, 'ERR_DEP_004', 'Invalid guardian');
    }
    dep['guardianUserId'] = target;
    dep['guardianActive'] = true;
    return _ok(200, dep);
  }

  Map<String, dynamic> _dependentHealthOf(
          String id, Map<String, dynamic> dep) =>
      <String, dynamic>{
        'dependentId': id,
        'targetDailyCalories': null,
        'dietType': null,
        'heightCm': null,
        'weightKg': null,
        'updatedAt': null,
        ...?_dependentHealth[id],
        'allergens': dep['allergens'] ?? <dynamic>[],
      };

  ResponseBody _getDependentHealthProfile(String id) {
    final dep = _findDependent(id);
    if (dep == null) return _dependentNotFound();
    return _ok(200, _dependentHealthOf(id, dep));
  }

  /// PUT full-replace: key vắng/`null` = `null` (`PUT {}` reset hết).
  ResponseBody _upsertDependentHealthProfile(
    String id,
    Map<String, dynamic> body,
  ) {
    final dep = _findDependent(id);
    if (dep == null) return _dependentNotFound();
    _dependentHealth[id] = <String, dynamic>{
      'targetDailyCalories': body['targetDailyCalories'],
      'dietType': body['dietType'],
      'heightCm': body['heightCm'],
      'weightKg': body['weightKg'],
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    dep['dietType'] = body['dietType'];
    return _ok(200, _dependentHealthOf(id, dep));
  }

  /// Full-replace; id không có trong catalog → 400 `ERR_ALLERGEN_NOT_FOUND`.
  ResponseBody _replaceDependentAllergens(
    String id,
    Map<String, dynamic> body,
  ) {
    final dep = _findDependent(id);
    if (dep == null) return _dependentNotFound();
    final allergenIds = ((body['allergenIds'] as List<dynamic>?) ?? <dynamic>[])
        .map((Object? e) => (e as num).toInt())
        .toSet();
    final known = DemoFixtures.allergens.map((a) => a['id']).toSet();
    if (!known.containsAll(allergenIds)) {
      return _error(400, 'ERR_ALLERGEN_NOT_FOUND', 'Allergen not found');
    }
    final matched = DemoFixtures.allergens
        .where((a) => allergenIds.contains(a['id']))
        .toList();
    dep['allergens'] = matched;
    return _ok(200, matched);
  }

  // ── Insights Handlers ────────────────────────────────────────────

  ResponseBody _getWeeklyRecap(RequestOptions options) {
    final copy = _copyMap(_weeklyRecap);
    copy['householdId'] = _householdId ?? DemoFixtures.householdId;
    final members = (copy['memberInsights'] as List<dynamic>?)
        ?.cast<Map<String, dynamic>>();
    if (members != null && members.isNotEmpty) {
      members.first['memberId'] = _userId;
    }
    return _ok(200, copy);
  }

  /// Tổng kết tháng demo: cho xem tối đa 3 tháng trước tháng hiện tại; tháng
  /// tương lai/sai định dạng → 400 ERR_RECAP_MONTH_INVALID như BE.
  ResponseBody _getMonthlyRecap(RequestOptions options) {
    final now = DateTime.now();
    final current = DateTime(now.year, now.month);
    final raw = options.queryParameters['month'] as String?;
    var month = current;
    if (raw != null) {
      final match = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(raw);
      final mm = match == null ? 0 : int.parse(match.group(2)!);
      if (match == null || mm < 1 || mm > 12) {
        return _error(400, 'ERR_RECAP_MONTH_INVALID', 'Tháng không hợp lệ.');
      }
      month = DateTime(int.parse(match.group(1)!), mm);
      if (month.isAfter(current)) {
        return _error(400, 'ERR_RECAP_MONTH_INVALID', 'Tháng không hợp lệ.');
      }
    }
    final earliest = DateTime(current.year, current.month - 3);
    final copy = DemoFixtures.monthlyRecap(
      month,
      hasPrevious: month.isAfter(earliest),
    );
    copy['householdId'] = _householdId ?? DemoFixtures.householdId;
    final members = (copy['memberInsights'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    if (members.isNotEmpty) members.first['memberId'] = _userId;
    return _ok(200, copy);
  }

  ResponseBody _getHouseholdStreak() {
    final copy = _copyMap(_householdStreak);
    copy['householdId'] = _householdId ?? DemoFixtures.householdId;
    return _ok(200, copy);
  }

  ResponseBody _getAdherence(RequestOptions options) =>
      _ok(200, <String, dynamic>{'adherencePercent': 92.5});

  // ── Meal Log Handlers ────────────────────────────────────────────

  ResponseBody _createMealLog(Map<String, dynamic> body) {
    final description = body['description'] as String? ?? 'Bữa ăn';
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final cleanName = description.replaceAll(RegExp(r'\[.*?\]'), '').trim();
    final name = cleanName.isEmpty ? 'Món ăn tự chọn' : cleanName;

    final entry = <String, dynamic>{
      'id': 'demo-meal-log-${_mealLogSequence++}',
      'householdId': _householdId ?? DemoFixtures.householdId,
      'memberId': _userId,
      'loggedBy': _userId,
      'sessionId': null,
      'description': description,
      'caloriesKcal': 580.0,
      'nutrition': <String, dynamic>{
        'proteinG': 26.0,
        'carbsG': 68.0,
        'fatG': 14.0,
      },
      'foodItemsDetected': <Map<String, dynamic>>[
        <String, dynamic>{'name': name, 'quantity': 1.0, 'confidence': 0.94},
      ],
      'requiresConfirmation': true,
      'confirmedByUser': false,
      'loggedAt': nowIso,
      'confirmedAt': null,
      'mealSlotKey': null,
      'mealSlotLabel': null,
      'mealSlotDate': null,
    };
    _mealLogs.insert(0, entry);
    return _ok(201, entry);
  }

  ResponseBody _listMealLogs(RequestOptions options) {
    final query = options.queryParameters;
    final memberId = query['memberId'] as String?;
    final fromStr = query['from'] as String?;
    final toStr = query['to'] as String?;
    final page = int.tryParse('${query['page'] ?? 0}') ?? 0;
    final size = int.tryParse('${query['size'] ?? 20}') ?? 20;

    final filtered = _mealLogs.where((item) {
      if (memberId != null &&
          memberId.isNotEmpty &&
          item['memberId'] != memberId &&
          item['memberId'] != _userId &&
          item['memberId'] != DemoFixtures.ownerId) {
        return false;
      }
      if (fromStr != null && fromStr.isNotEmpty) {
        final loggedDate = (item['loggedAt'] as String).substring(0, 10);
        if (loggedDate.compareTo(fromStr) < 0) return false;
      }
      if (toStr != null && toStr.isNotEmpty) {
        final loggedDate = (item['loggedAt'] as String).substring(0, 10);
        if (loggedDate.compareTo(toStr) > 0) return false;
      }
      return true;
    }).toList(growable: false);

    final start = page * size;
    final end = start + size > filtered.length ? filtered.length : start + size;
    final pagedItems = start >= filtered.length
        ? <Map<String, dynamic>>[]
        : filtered.sublist(start, end).map(_copyMap).toList();

    return _ok(200, <String, dynamic>{
      'items': pagedItems,
      'page': page,
      'size': size,
      'totalElements': filtered.length,
      'totalPages': filtered.isEmpty ? 0 : (filtered.length / size).ceil(),
    });
  }

  ResponseBody _confirmMealLog(String id, Map<String, dynamic> body) {
    final index = _mealLogs.indexWhere((item) => item['id'] == id);
    if (index < 0) {
      return _error(404, 'ERR_LOG_NOT_FOUND', 'Không tìm thấy nhật ký bữa ăn.');
    }
    final item = _mealLogs[index];
    final calo =
        body.containsKey('caloriesKcal') && body['caloriesKcal'] != null
            ? (body['caloriesKcal'] as num).toDouble()
            : item['caloriesKcal'];
    final updated = <String, dynamic>{
      ...item,
      'caloriesKcal': calo,
      'requiresConfirmation': false,
      'confirmedByUser': true,
      'confirmedAt': DateTime.now().toUtc().toIso8601String(),
    };
    _mealLogs[index] = updated;
    return _ok(200, updated);
  }

  ResponseBody _getWeeklyNutrition() =>
      _ok(200, DemoFixtures.weeklyNutrition());

  ResponseBody _scanReceipt(RequestOptions options) {
    final key = (options.headers['X-Idempotency-Key'] ??
            options.headers['x-idempotency-key'])
        ?.toString();
    if (key == null || key.isEmpty) {
      return _error(
        400,
        'ERR_VALIDATION_FAILED',
        'Thiếu header X-Idempotency-Key.',
      );
    }
    final cached = _receiptScansByKey[key];
    if (cached != null) return _ok(200, cached);
    final fixtures = <Map<String, dynamic> Function(String)>[
      DemoFixtures.receiptScanNormal,
      DemoFixtures.receiptScanDuplicate,
      DemoFixtures.receiptScanEmpty,
    ];
    final fixture = fixtures[_receiptScanCount % fixtures.length](
      'demo-receipt-scan-${_receiptScanCount + 1}',
    );
    _receiptScanCount++;
    _receiptScansByKey[key] = fixture;
    return _ok(200, fixture);
  }

  ResponseBody _ok(int status, Object? data) => _json(status, {
        'success': true,
        'data': data,
        'error': null,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });

  /// `ApiResponse<Void>` — `data: null`, dùng cho `revoke`/`revoke-all`
  /// (OAS `ApiResponseEmpty`).
  ResponseBody _okEmpty(int status) => _json(status, {
        'success': true,
        'data': null,
        'error': null,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });

  ResponseBody _error(int status, String code, String message,
          {Map<String, dynamic>? details}) =>
      _json(status, {
        'success': false,
        'data': null,
        'error': <String, dynamic>{
          'code': code,
          'message': message,
          if (details != null) 'details': details,
        },
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });

  ResponseBody _json(int status, Map<String, dynamic> body) =>
      ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
      );

  ResponseBody _empty(int status) => ResponseBody.fromString('', status);
}
