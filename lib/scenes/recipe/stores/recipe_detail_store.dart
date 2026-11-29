import 'dart:async';
import 'dart:math' as math;

import 'package:get/get.dart';
import 'package:mobx/mobx.dart';

import '../../../data/network/api_exception.dart';
import '../../../widgets/states/view_state.dart';
import '../../cooking/widgets/start_cooking_guard.dart';
import '../data/recipe_catalog_api.dart';
import '../domain/recipe.dart';
import 'recipe_store.dart';

class RecipeDetailStore {
  RecipeDetailStore(this.recipeId, this._api, {this.mealPlanDishId});

  final String recipeId;
  final RecipeCatalogApi _api;

  /// W1: mở từ món thực đơn ⇒ BE trả lượng theo người ăn của bữa (cùng nguồn
  /// với màn nấu).
  final String? mealPlanDishId;

  /// Debounce bộ chọn số người — chỉ tải lại với giá trị cuối (§15.3).
  static const Duration servingsDebounce = Duration(milliseconds: 400);
  Timer? _servingsTimer;

  /// Số người người dùng đã chọn; `null` = chưa đổi (để BE tự chọn khi nấu).
  final Observable<int?> _chosenServings = Observable<int?>(null);
  final Observable<bool> _isLoadingServings = Observable<bool>(false);
  final Observable<ViewState<Recipe>> _state =
      Observable<ViewState<Recipe>>(const LoadingState<Recipe>());
  final Observable<bool> _isMutatingFavorite = Observable<bool>(false);
  final Observable<bool> _isMutatingRating = Observable<bool>(false);
  final Observable<ApiException?> _mutationError = Observable<ApiException?>(null);

  ViewState<Recipe> get state => _state.value;
  bool get isMutatingFavorite => _isMutatingFavorite.value;
  bool get isMutatingRating => _isMutatingRating.value;
  ApiException? get mutationError => _mutationError.value;
  Recipe? get recipe => switch (_state.value) {
        SuccessState<Recipe>(:final data) => data,
        _ => null,
      };
  bool get canStartCooking => recipe?.hasSteps == true;

  /// Số người đang hiển thị: vừa chọn, hoặc BE chọn (người ăn của bữa / số
  /// người trong hộ). `null` = công thức không ghi số suất.
  int? get servings => _chosenServings.value ?? recipe?.servingsTarget;
  bool get isLoadingServings => _isLoadingServings.value;

  /// Bộ chọn chỉ hiện khi BE quy được lượng.
  bool get canChangeServings => recipe?.servingsTarget != null;

  Future<void> load() async {
    runInAction(() {
      _state.value = const LoadingState<Recipe>();
      _mutationError.value = null;
    });
    try {
      final fresh = await _api.getById(recipeId,
          servings: _chosenServings.value, mealPlanDishId: mealPlanDishId);
      runInAction(() => _state.value = SuccessState<Recipe>(fresh));
    } on ApiException catch (error) {
      runInAction(() => _state.value = ErrorState<Recipe>(error));
    }
  }

  /// Đổi số người (1–50): tải lại lượng sau [servingsDebounce], chỉ với giá
  /// trị cuối. Lỗi ⇒ quay về số trước đó + [mutationError].
  void changeServings(int value) {
    if (!canChangeServings || value < 1 || value > 50) return;
    final previous = _chosenServings.value;
    runInAction(() {
      _chosenServings.value = value;
      _mutationError.value = null;
    });
    _servingsTimer?.cancel();
    _servingsTimer =
        Timer(servingsDebounce, () => _reloadServings(value, previous));
  }

  Future<void> _reloadServings(int value, int? previous) async {
    runInAction(() => _isLoadingServings.value = true);
    try {
      final fresh = await _api.getById(recipeId,
          servings: value, mealPlanDishId: mealPlanDishId);
      // Người dùng có thể đã bấm tiếp trong lúc chờ — bỏ kết quả cũ.
      if (_chosenServings.value != value) return;
      runInAction(() => _state.value = SuccessState<Recipe>(
          fresh.copyWithFavorite(recipe?.favorite ?? fresh.favorite)));
    } on ApiException catch (error) {
      if (_chosenServings.value != value) return;
      runInAction(() {
        _chosenServings.value = previous;
        _mutationError.value = error;
      });
    } finally {
      runInAction(() => _isLoadingServings.value = false);
    }
  }

  /// [servings] chỉ gửi khi người dùng ĐÃ đổi: không đổi thì BE tự chọn lúc
  /// nấu, tránh lệch khi điểm danh đổi giữa lúc xem và lúc nấu (§15.3).
  void startCooking({String? mealPlanDishId, DateTime? cookedAt}) {
    final current = recipe;
    if (current == null || !current.hasSteps) return;
    startCookingWithShoppingCheck(
      current.id,
      mealPlanDishId: mealPlanDishId,
      cookedAt: cookedAt,
      servings: _chosenServings.value,
    );
  }

  void dispose() => _servingsTimer?.cancel();

  Future<void> toggleFavorite() async {
    final current = recipe;
    if (current == null || _isMutatingFavorite.value) return;
    final before = current.favorite;
    final target = !before.myFavorite;
    runInAction(() {
      _isMutatingFavorite.value = true;
      _mutationError.value = null;
      _publishFavoriteAxis(
        before.copyWith(
          myFavorite: target,
          favoritedAt: target ? DateTime.now() : null,
          clearFavoritedAt: !target,
          favoriteCount:
              target ? before.favoriteCount + 1 : math.max(0, before.favoriteCount - 1),
        ),
      );
    });
    try {
      _publishFavoriteAxis(await _api.setFavorite(current.id, target));
    } on ApiException catch (error) {
      _publishFavoriteAxis(before);
      _publishError(error);
    } catch (_) {
      // #134 (§17 luật 2): lỗi không phải ApiException vẫn rollback đúng trục.
      _publishFavoriteAxis(before);
      _publishError(ServerException('ERR_UNKNOWN', 'favorite'));
    } finally {
      runInAction(() => _isMutatingFavorite.value = false);
    }
  }

  Future<void> setRating(int? rating) async {
    final current = recipe;
    if (current == null || _isMutatingRating.value) return;
    final before = current.favorite;
    runInAction(() {
      _isMutatingRating.value = true;
      _mutationError.value = null;
      _publishRatingAxis(before.copyWith(myRating: rating, clearRating: rating == null));
    });
    try {
      _publishRatingAxis(await _api.setRating(current.id, rating));
    } on ApiException catch (error) {
      _publishRatingAxis(before);
      _publishError(error);
    } catch (_) {
      // #134 (§17 luật 2): lỗi không phải ApiException vẫn rollback đúng trục.
      _publishRatingAxis(before);
      _publishError(ServerException('ERR_UNKNOWN', 'rating'));
    } finally {
      runInAction(() => _isMutatingRating.value = false);
    }
  }

  void _publishFavoriteAxis(RecipeFavoriteState source) =>
      _publishAxis((current) => current.withFavoriteAxisOf(source));

  void _publishRatingAxis(RecipeFavoriteState source) =>
      _publishAxis((current) => current.withRatingAxisOf(source));

  void _publishAxis(RecipeFavoriteState Function(RecipeFavoriteState) merge) {
    final current = recipe;
    if (current == null) return;
    final next = merge(current.favorite);
    runInAction(() => _state.value = SuccessState<Recipe>(current.copyWithFavorite(next)));
    if (Get.isRegistered<RecipeStore>()) {
      Get.find<RecipeStore>().applyFavoriteState(current.id, next);
    }
  }

  void _publishError(ApiException error) =>
      runInAction(() => _mutationError.value = error);
}
