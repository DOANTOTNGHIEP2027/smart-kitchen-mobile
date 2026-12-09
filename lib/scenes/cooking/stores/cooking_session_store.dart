import 'dart:async';
import 'dart:developer' as developer;
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:mobx/mobx.dart';

import '../../../data/network/api_exception.dart';
import '../data/cooking_progress_store.dart';
import '../../cooking/data/cooking_session_api.dart';
import '../../cooking/data/recipe_api.dart';
import '../../cooking/domain/cooking_session.dart';
import '../../cooking/domain/cooking_session_step.dart';
import '../../cooking/domain/ingredient_deduction.dart';
import '../data/cooking_session_mapper.dart';
import '../domain/missing_ingredient.dart';

/// Phase của màn hình cooking (FE-6 §6.1 — state machine 5 nhánh).
///
/// Khác `ViewState<T>` của shell (model loading/empty/error/success):
/// `phase` mang ngữ nghĩa nghiệp vụ riêng và KHÔNG có `empty` — màn hình
/// lúc nào cũng cần có 1 session hoặc 1 lỗi để hiển thị.
enum CookingScreenPhase { loading, error, active, completed, abandoned }

/// Điểm vào của màn hình (FE-6 §10 CookingArgs).
/// `start` tạo session mới qua `POST /cooking/sessions`. `resume` lấy session
/// đã có qua `GET /cooking/sessions/{id}`.
enum CookingEntryMode { start, resume }

/// State + actions cho màn hình nấu ăn (FE-6 §6).
///
/// MobX thủ công (Observable + runInAction), cùng pattern `InventoryStore` —
/// không dùng codegen để giữ code phẳng trong scope 2,5 ngày công.
class CookingSessionStore {
  CookingSessionStore({
    required CookingSessionApi cookingApi,
    required RecipeApi recipeApi,
    required this.entryMode,
    required CookingProgressCoordinator progressStore,
    required this.userId,
    this.recipeId,
    this.mealPlanDishId,
    this.onDishCooked,
    this.initialServings,
    String? sessionId,
  })  : _cookingApi = cookingApi,
        _recipeApi = recipeApi,
        _progressStore = progressStore,
        _sessionId = sessionId;

  final CookingSessionApi _cookingApi;
  final RecipeApi _recipeApi;
  final CookingProgressCoordinator _progressStore;
  final String userId;
  bool _disposed = false;
  final Observable<int> _currentStep = Observable<int>(1);
  final CookingEntryMode entryMode;

  /// Bắt buộc khi `entryMode == start`. `null` khi `entryMode == resume`.
  final String? recipeId;

  /// Món trong thực đơn đang nấu — gửi kèm `start()` để server đánh dấu món
  /// đã nấu khi hoàn thành.
  final String? mealPlanDishId;

  /// Báo món thực đơn [mealPlanDishId] vừa nấu xong (thời điểm kết thúc
  /// phiên) để thực đơn cập nhật ngay, không chờ tải lại.
  final void Function(String mealPlanDishId, DateTime cookedAt)? onDishCooked;

  /// W1: số người người dùng đã chọn ở chi tiết món, gửi kèm `start()`.
  /// `null` ⇒ server tự chọn (người ăn của bữa / số người trong hộ).
  final int? initialServings;

  /// Debounce bộ chọn số người — chỉ gửi giá trị cuối (cooking-session-screen
  /// §15.2).
  static const Duration servingsDebounce = Duration(milliseconds: 400);
  Timer? _servingsTimer;
  final Observable<int?> _pendingServings = Observable<int?>(null);
  final Observable<bool> _isUpdatingServings = Observable<bool>(false);
  final Observable<ApiException?> _servingsError =
      Observable<ApiException?>(null);

  /// Biết sau `start()` (mode start) HOẶC truyền sẵn khi `entryMode == resume`.
  String? _sessionId;

  Timer? _ticker;

  final Observable<CookingScreenPhase> _phase =
      Observable<CookingScreenPhase>(CookingScreenPhase.loading);
  final Observable<CookingSession?> _session =
      Observable<CookingSession?>(null);
  final Observable<List<CookingSessionStep>> _steps =
      Observable<List<CookingSessionStep>>(const <CookingSessionStep>[]);
  final Observable<List<IngredientDeduction>> _deductions =
      Observable<List<IngredientDeduction>>(const <IngredientDeduction>[]);
  final Observable<int> _viewedStep = Observable<int>(1);
  final Observable<int?> _remainingSeconds = Observable<int?>(null);
  final Observable<bool> _timerRunning = Observable<bool>(false);
  final Observable<bool> _isCompleting = Observable<bool>(false);
  final Observable<bool> _isAbandoning = Observable<bool>(false);
  final Observable<ApiException?> _loadError = Observable<ApiException?>(null);
  final Observable<ApiException?> _actionError =
      Observable<ApiException?>(null);

  /// Khác `null` khi `complete()` vừa nhận 409 thiếu kho (OD-36) — màn hình
  /// mở sheet hỏi "Hoàn tất dù thiếu" / "Quay lại nấu". List rỗng = BE không
  /// gửi được chi tiết, sheet vẫn phải hiện.
  final Observable<List<MissingIngredient>?> _shortfall =
      Observable<List<MissingIngredient>?>(null);

  /// Thao tác vừa sinh [actionError] — "Thử lại" gọi lại đúng nó (OD-18).
  /// `null` với abandon (dialog Huỷ bỏ vẫn mở, người dùng bấm lại ở đó) và
  /// với lỗi chắc chắn lặp lại ([_isRetryableActionError]).
  final Observable<Future<void> Function()?> _retryAction =
      Observable<Future<void> Function()?>(null);

  /// Số resync đang chạy — có thể chồng nhau (advance + abandon cùng gặp lỗi
  /// lệch state), cái xong trước không được mở khoá nút khi cái kia còn chạy.
  final Observable<int> _resyncCount = Observable<int>(0);

  // Mã lỗi ở `phase=error` KHÔNG tự sửa được bằng cách gọi lại đúng request
  // vừa lỗi (id/recipe sai vẫn sẽ sai lần nữa).
  static const Set<String> _nonRetryableLoadErrorCodes = <String>{
    'ERR_SESSION_NOT_FOUND',
    'ERR_SESSION_NO_HOUSEHOLD',
    'ERR_SESSION_RECIPE_NOT_FOUND',
    'ERR_SESSION_RECIPE_NO_STEPS',
    'ERR_DISH_ALREADY_COOKED',
  };

  // Lỗi thao tác mà gọi lại y nguyên vẫn sai — snackbar KHÔNG có "Thử lại"
  // (OD-27, cùng tinh thần [_nonRetryableLoadErrorCodes]).
  static const Set<String> _nonRetryableActionErrorCodes = <String>{
    'ERR_SESSION_NOT_FOUND',
    'ERR_SESSION_NO_HOUSEHOLD',
    // Chỉ tới đây khi BE vẫn trả mã này dù đã `allowShortfall=true` — gọi lại
    // y nguyên chỉ lặp (OD-36).
    _insufficientStockCode,
  };

  static const String _insufficientStockCode =
      'ERR_INSUFFICIENT_STOCK_FOR_RECIPE';

  // ── Getters ──────────────────────────────────────────────────────────────

  CookingScreenPhase get phase => _phase.value;
  CookingSession? get session => _session.value;
  List<CookingSessionStep> get steps => _steps.value;
  List<IngredientDeduction> get deductions => _deductions.value;
  int get viewedStep => _viewedStep.value;
  int get currentStep => _currentStep.value;
  int get totalSteps => math.min(session?.totalSteps ?? 0, steps.length);
  bool get isLastStep => totalSteps > 0 && currentStep >= totalSteps;
  int? get remainingSeconds => _remainingSeconds.value;
  bool get timerRunning => _timerRunning.value;
  bool get isCompleting => _isCompleting.value;
  bool get isAbandoning => _isAbandoning.value;
  ApiException? get loadError => _loadError.value;
  ApiException? get actionError => _actionError.value;
  List<MissingIngredient>? get shortfall => _shortfall.value;
  bool get canRetryAction => _retryAction.value != null;

  /// Đang GET lại session (resync) — nút chính phải khoá như khi advance.
  bool get isResyncing => _resyncCount.value > 0;

  bool get isViewingCurrentStep => viewedStep == currentStep;

  CookingSessionStep? get viewedStepDef {
    final idx = viewedStep - 1;
    if (idx < 0 || idx >= _steps.value.length) return null; // Guard #7
    return _steps.value[idx];
  }

  /// `true` nếu nút chính ở `phase=error` nên gọi `retryLoad()` (lỗi mạng/
  /// server, có cơ hội tự sửa); `false` nếu nên điều hướng ra ngoài
  /// (`Get.back()`) — id/recipe sai sẽ luôn sai.
  bool get loadErrorIsRetryable {
    final code = _loadError.value?.code;
    return code == null || !_nonRetryableLoadErrorCodes.contains(code);
  }

  // ── Lifecycle ────────────────────────────────────────────────────────────

  Future<void> init() async {
    runInAction(() {
      _phase.value = CookingScreenPhase.loading;
      _loadError.value = null;
    });
    try {
      final CookingSession s;
      if (entryMode == CookingEntryMode.start) {
        if (recipeId == null) {
          throw StateError('recipeId required when entryMode == start');
        }
        s = await _cookingApi.start(recipeId!,
            mealPlanDishId: mealPlanDishId, servings: initialServings);
        _sessionId = s.id;
        runInAction(() => _deductions.value = const <IngredientDeduction>[]);
      } else {
        final id = _sessionId;
        if (id == null) {
          throw StateError('sessionId required when entryMode == resume');
        }
        final result = await _cookingApi.getById(id);
        s = result.session;
        runInAction(() => _deductions.value = result.deductions);
      }
      runInAction(() => _session.value = s);
      await _loadStepsAndProgress(s,
          restore: entryMode == CookingEntryMode.resume);
    } on ApiException catch (e) {
      runInAction(() {
        _loadError.value = e;
        _phase.value = CookingScreenPhase.error;
      });
    }
  }

  /// Retry chỉ gọi lại phần đã lỗi — nếu session đã tồn tại (start() từng
  /// thành công, chỉ recipe fetch lỗi), KHÔNG gọi lại start() Implementation
  /// Guard §9.9 — gọi lại `start()` tạo 1 session THỨ HAI cho cùng 1 lần nấu,
  /// để lại 1 session mồ côi IN_PROGRESS.
  Future<void> retryLoad() async {
    if (_sessionId == null) {
      await init();
      return;
    }
    runInAction(() {
      _phase.value = CookingScreenPhase.loading;
      _loadError.value = null;
    });
    try {
      final result = await _cookingApi.getById(_sessionId!);
      runInAction(() {
        _session.value = result.session;
        _deductions.value = result.deductions;
      });
      await _loadStepsAndProgress(result.session, restore: true);
    } on ApiException catch (e) {
      runInAction(() {
        _loadError.value = e;
        _phase.value = CookingScreenPhase.error;
      });
    }
  }

  Future<void> _loadStepsAndProgress(CookingSession s,
      {required bool restore}) async {
    if (s.status != CookingSessionStatusWire.inProgress) {
      _cancelTimer();
      _resolvePhaseFromStatus();
      await _clearProgress(s);
      return;
    }
    // #157: session có snapshot → bước đã chụp lúc start, KHÔNG gọi
    // GET /recipes/{id}. `null` (session cũ) giữ luồng đọc recipe live.
    final bundle = s.displaySteps ?? await _recipeApi.getSteps(s.recipeId);
    if (_disposed) return;
    final count = math.min(s.totalSteps, bundle.length);
    if (count < 1) {
      throw BusinessException(
          'ERR_SESSION_RECIPE_NO_STEPS', 'Recipe has no cooking steps');
    }
    int step = 1;
    if (restore) {
      try {
        step = (await _progressStore.read(userId, s.householdId, s.id) ?? 1)
            .clamp(1, count);
      } catch (error, stack) {
        developer.log('Unable to read local cooking progress',
            name: 'cooking', error: error, stackTrace: stack);
      }
    }
    if (_disposed) return;
    runInAction(() {
      _steps.value = bundle.take(count).toList(growable: false);
      _currentStep.value = step;
      _viewedStep.value = step;
    });
    _resolvePhaseFromStatus();
    _startTimerForCurrentStep();
  }

  Future<void> _persistProgress(Future<void> Function() operation) async {
    try {
      await operation();
    } catch (error, stack) {
      developer.log('Unable to persist local cooking progress',
          name: 'cooking', error: error, stackTrace: stack);
    }
  }

  Future<void> _saveProgress(CookingSession s, int step) => _persistProgress(
      () => _progressStore.write(userId, s.householdId, s.id, step));

  Future<void> _clearProgress(CookingSession s) =>
      _persistProgress(() => _progressStore.clear(userId, s.householdId, s.id));

  void _resolvePhaseFromStatus() {
    final status = _session.value?.status;
    if (status == null) {
      runInAction(() => _phase.value = CookingScreenPhase.error);
      return;
    }
    switch (status) {
      case CookingSessionStatusWire.inProgress:
        runInAction(() => _phase.value = CookingScreenPhase.active);
      // Session đã kết thúc (vd. resync sau ALREADY_ENDED) → câu hỏi "hoàn
      // tất dù thiếu" không còn ý nghĩa, đóng sheet.
      case CookingSessionStatusWire.completed:
        runInAction(() {
          _shortfall.value = null;
          _phase.value = CookingScreenPhase.completed;
        });
      case CookingSessionStatusWire.abandoned:
        runInAction(() {
          _shortfall.value = null;
          _phase.value = CookingScreenPhase.abandoned;
        });
    }
  }

  // ── Điều hướng bước cục bộ (KHÔNG gọi API) ──────────────────────────────

  void viewPreviousStep() {
    if (_viewedStep.value <= 1) return;
    _cancelTimer();
    runInAction(() => _viewedStep.value -= 1);
  }

  /// Vị trí 0-based của bước có `stepNumber` (trùng số ⇒ phần tử đầu tiên);
  /// `-1` nếu không có — chip `stepRef` của trợ lý ẩn (§14.4).
  int indexOfStepNumber(int stepNumber) =>
      _steps.value.indexWhere((s) => s.stepNumber == stepNumber);

  /// Chip "Bước N" của trợ lý: chỉ đổi bước ĐANG XEM, không đổi tiến độ.
  void viewStepNumber(int stepNumber) {
    final idx = indexOfStepNumber(stepNumber);
    if (idx < 0 || _phase.value != CookingScreenPhase.active) return;
    if (idx + 1 == currentStep) {
      returnToCurrentStep();
      return;
    }
    if (idx + 1 == _viewedStep.value) return;
    _cancelTimer();
    runInAction(() => _viewedStep.value = idx + 1);
  }

  void returnToCurrentStep() {
    if (isViewingCurrentStep) return;
    _cancelTimer();
    runInAction(() {
      _viewedStep.value = currentStep;
    });
    if (_phase.value == CookingScreenPhase.active) {
      _startTimerForCurrentStep();
    }
  }

  // ── Tiến bước local; complete/abandon do server xử lý ──────────────────────────────────────

  /// Nút chính: "Bước tiếp theo" hoặc "Hoàn thành" tuỳ `isLastStep`.
  /// Guard §9.1: không cho phép gọi khi `!isViewingCurrentStep` — tránh advance
  /// từ 1 bước đang xem lại.
  Future<void> advanceOrComplete() async {
    final s = session;
    if (_disposed ||
        !isViewingCurrentStep ||
        s == null ||
        phase != CookingScreenPhase.active ||
        isCompleting ||
        isAbandoning ||
        isResyncing ||
        totalSteps < 1) {
      return;
    }
    if (isLastStep) {
      await complete();
      return;
    }
    runInAction(() {
      _retryAction.value = null;
      _currentStep.value += 1;
      _viewedStep.value = currentStep;
      _actionError.value = null;
    });
    _startTimerForCurrentStep();
    await _saveProgress(s, currentStep);
  }

  /// Hoàn thành — trừ kho FIFO nearest-expiry, atomic (#76 D1).
  ///
  /// Thiếu kho mà `allowShortfall == false` → BE trả 409
  /// `ERR_INSUFFICIENT_STOCK_FOR_RECIPE`, rollback toàn bộ (kho không đổi,
  /// session vẫn IN_PROGRESS) → set [shortfall] để màn hình hỏi người dùng,
  /// KHÔNG phải [actionError] — "Thử lại" y nguyên sẽ nhận lại đúng 409 đó
  /// (OD-36). `allowShortfall == true` → BE trừ tới đâu hay tới đó, shortfall
  /// nằm trong deductions ([IngredientDeduction.hasShortfall]).
  Future<void> complete({bool allowShortfall = false}) async {
    final s = _session.value;
    if (s == null ||
        phase != CookingScreenPhase.active ||
        isCompleting ||
        isAbandoning) {
      return;
    }
    runInAction(() {
      _retryAction.value = null;
      _isCompleting.value = true;
      _actionError.value = null;
      // Về null trước — 409 lần sau set lại giá trị mới, reaction của màn
      // hình luôn thấy thay đổi và mở lại sheet.
      _shortfall.value = null;
    });
    try {
      final result =
          await _cookingApi.complete(s.id, allowShortfall: allowShortfall);
      runInAction(() {
        _session.value = result.session;
        _deductions.value = result.deductions;
        _shortfall.value = null;
      });
      _cancelTimer();
      runInAction(() => _phase.value = CookingScreenPhase.completed);
      final dishId = mealPlanDishId;
      if (dishId != null) {
        try {
          onDishCooked?.call(dishId, result.session.endedAt ?? DateTime.now());
        } catch (error) {
          developer.log('Không cập nhật được món đã nấu: $error',
              name: 'Cooking');
        }
      }
      await _clearProgress(result.session);
    } catch (e) {
      if (e is BusinessException &&
          e.code == _insufficientStockCode &&
          !allowShortfall) {
        if (!_disposed) {
          runInAction(
              () => _shortfall.value = mapMissingIngredients(e.details));
        }
      } else if (e is BusinessException &&
          e.code == 'ERR_SESSION_ALREADY_ENDED') {
        await _resyncSessionFromServer();
      } else if (e is ApiException) {
        // Bao gồm ERR_SESSION_COMPLETE_CONFLICT (deadlock, retry an toàn) và
        // mọi mã khác — UI hiện banner retry. Retry giữ nguyên
        // `allowShortfall` người dùng đã xác nhận.
        _setActionError(e,
            allowShortfall ? _retryCompleteWithShortfall : _retryComplete);
      } else {
        rethrow;
      }
    } finally {
      runInAction(() => _isCompleting.value = false);
    }
  }

  /// "Hoàn tất dù thiếu" trên sheet thiếu nguyên liệu (OD-36).
  /// Chỉ người dùng bấm xác nhận mới tới đây — KHÔNG bao giờ tự gửi
  /// `allowShortfall=true`.
  Future<void> completeWithShortfall() async {
    if (_disposed || _shortfall.value == null) return;
    if (phase != CookingScreenPhase.active ||
        isCompleting ||
        isAbandoning ||
        isResyncing) {
      // Sheet đã đóng — không để câu hỏi treo; người dùng bấm Hoàn thành lại.
      dismissShortfall();
      return;
    }
    runInAction(() => _shortfall.value = null);
    await complete(allowShortfall: true);
  }

  /// "Quay lại nấu" / đóng sheet — kho chưa bị trừ, tiếp tục nấu bình thường.
  void dismissShortfall() {
    if (_shortfall.value == null) return;
    runInAction(() => _shortfall.value = null);
  }

  /// Abandon — đóng session, KHÔNG đụng kho (#76).
  Future<void> abandon() async {
    final s = _session.value;
    if (s == null ||
        phase != CookingScreenPhase.active ||
        isCompleting ||
        isAbandoning) {
      return;
    }
    runInAction(() {
      _retryAction.value = null;
      _isAbandoning.value = true;
      _actionError.value = null;
    });
    try {
      final updated = await _cookingApi.abandon(s.id);
      runInAction(() => _session.value = updated);
      _cancelTimer();
      runInAction(() {
        _shortfall.value = null;
        _phase.value = CookingScreenPhase.abandoned;
      });
      await _clearProgress(updated);
    } catch (e) {
      if (e is BusinessException && e.code == 'ERR_SESSION_ALREADY_ENDED') {
        await _resyncSessionFromServer();
      } else if (e is ApiException) {
        _setActionError(e, null);
      } else {
        rethrow;
      }
    } finally {
      runInAction(() => _isAbandoning.value = false);
    }
  }

  /// GET lại session THẬT khi state cục bộ có thể đã lệch server — dùng
  /// chung cho `ERR_SESSION_ALREADY_ENDED` (session đã kết thúc ở nơi khác)
  /// khi session đã kết thúc ở nơi khác. KHÔNG BAO GIỜ dùng
  /// `retryLoad()`/`init()` cho 2 tình huống này — Guard §9.9.
  Future<void> _resyncSessionFromServer() async {
    final id = _session.value?.id ?? _sessionId;
    if (id == null) return;
    runInAction(() => _resyncCount.value += 1);
    try {
      final result = await _cookingApi.getById(id);
      // GET về muộn sau khi phiên đã kết thúc tại máy (abandon/complete trong
      // lúc chờ) hoặc màn đã đóng → bỏ, không kéo phase về active + bật timer
      // mồ côi (OD-27).
      if (_disposed ||
          _phase.value == CookingScreenPhase.abandoned ||
          _phase.value == CookingScreenPhase.completed) {
        return;
      }
      runInAction(() {
        _session.value = result.session;
        _deductions.value = result.deductions;
        _viewedStep.value = currentStep;
      });
      _cancelTimer();
      _resolvePhaseFromStatus();
      if (_phase.value == CookingScreenPhase.active) {
        _startTimerForCurrentStep();
      } else {
        await _clearProgress(result.session);
      }
    } on ApiException catch (e) {
      _setActionError(e, _resyncSessionFromServer);
    } finally {
      runInAction(() => _resyncCount.value -= 1);
    }
  }

  // ── Timer per-step (sống trong Store — yêu cầu #81) ─────────────────────

  void _startTimerForCurrentStep() {
    if (_disposed) return;
    _cancelTimer();
    final def = viewedStepDef;
    final duration = def?.durationSeconds;
    if (duration == null) {
      runInAction(() {
        _remainingSeconds.value = null;
      });
      return;
    }
    runInAction(() {
      _remainingSeconds.value = duration;
      _timerRunning.value = true;
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final remaining = _remainingSeconds.value;
      if (remaining == null || remaining <= 0) {
        _cancelTimer();
        HapticFeedback.vibrate();
        return;
      }
      runInAction(() => _remainingSeconds.value = remaining - 1);
    });
  }

  void toggleTimer() {
    if (!isViewingCurrentStep) return;
    if (_timerRunning.value) {
      _ticker?.cancel();
      _ticker = null;
      runInAction(() => _timerRunning.value = false);
    } else if (_remainingSeconds.value != null &&
        _remainingSeconds.value! > 0) {
      runInAction(() => _timerRunning.value = true);
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        final remaining = _remainingSeconds.value;
        if (remaining == null || remaining <= 0) {
          _cancelTimer();
          HapticFeedback.vibrate();
          return;
        }
        runInAction(() => _remainingSeconds.value = remaining - 1);
      });
    }
  }

  void resetTimer() => _startTimerForCurrentStep();

  void _cancelTimer() {
    _ticker?.cancel();
    _ticker = null;
    runInAction(() => _timerRunning.value = false);
  }

  static bool _isRetryableActionError(ApiException e) =>
      e is! AuthExpiredException &&
      e is! ValidationException &&
      !_nonRetryableActionErrorCodes.contains(e.code);

  void _setActionError(ApiException e, Future<void> Function()? retry) {
    runInAction(() {
      _retryAction.value = _isRetryableActionError(e) ? retry : null;
      _actionError.value = e;
    });
  }

  void clearActionError() {
    runInAction(() {
      _retryAction.value = null;
      _actionError.value = null;
    });
  }

  /// Quay về bước hiện tại trước khi thử lại hoàn thành.
  Future<void> _retryComplete() async {
    returnToCurrentStep();
    await complete();
  }

  Future<void> _retryCompleteWithShortfall() async {
    returnToCurrentStep();
    await complete(allowShortfall: true);
  }

  /// "Thử lại" trên snackbar: xoá lỗi rồi gọi lại đúng thao tác vừa lỗi.
  Future<void> retryLastAction() async {
    final retry = _retryAction.value;
    clearActionError();
    await retry?.call();
  }

  // ── Số người (W1, §15.2) ─────────────────────────────────────────────────

  /// Số người đang hiển thị: giá trị vừa chọn (chưa gửi xong) hoặc của server.
  int? get servings => _pendingServings.value ?? session?.servingsTarget;
  bool get isUpdatingServings => _isUpdatingServings.value;
  ApiException? get servingsError => _servingsError.value;

  /// Chỉ sửa được khi còn ở bước 1 (phương án C) và server quy được lượng.
  /// BE không biết bước nên không tự chặn — đây là guard UX.
  bool get canEditServings =>
      phase == CookingScreenPhase.active &&
      currentStep == 1 &&
      session?.servingsTarget != null;

  /// Đổi số người (1–50). Gom các lần bấm liên tiếp, chỉ gửi giá trị cuối
  /// sau [servingsDebounce]; lỗi ⇒ quay về số của server + [servingsError].
  void changeServings(int value) {
    if (!canEditServings || value < 1 || value > 50) return;
    runInAction(() {
      _pendingServings.value = value;
      _servingsError.value = null;
    });
    _servingsTimer?.cancel();
    _servingsTimer = Timer(servingsDebounce, _sendServings);
  }

  void clearServingsError() => runInAction(() => _servingsError.value = null);

  Future<void> _sendServings() async {
    final s = session;
    final value = _pendingServings.value;
    if (_disposed || s == null || value == null || !canEditServings) return;
    if (value == s.servingsTarget) {
      runInAction(() => _pendingServings.value = null);
      return;
    }
    runInAction(() => _isUpdatingServings.value = true);
    try {
      final updated = await _cookingApi.updateServings(s.id, value);
      if (_disposed) return;
      runInAction(() {
        _session.value = updated;
        // Lời bước được BE quy lại theo số người mới.
        final steps = updated.displaySteps;
        if (steps != null && steps.length >= _steps.value.length) {
          _steps.value = steps.take(_steps.value.length).toList(growable: false);
        }
        // Người dùng có thể đã bấm tiếp trong lúc chờ — giữ số mới nhất.
        if (_pendingServings.value == value) _pendingServings.value = null;
      });
    } on ApiException catch (e) {
      if (_disposed) return;
      runInAction(() {
        _pendingServings.value = null;
        _servingsError.value = e;
      });
    } finally {
      if (!_disposed) runInAction(() => _isUpdatingServings.value = false);
    }
  }

  void dispose() {
    _disposed = true;
    _servingsTimer?.cancel();
    _cancelTimer();
  }
}
