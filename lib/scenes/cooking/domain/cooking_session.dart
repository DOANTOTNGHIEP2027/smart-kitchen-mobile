import '../../recipe/domain/recipe.dart';
import 'cooking_session_step.dart';

/// Trạng thái cooking session (FE-6 §5, #76).
///
/// Wire format ghép với BE:
/// - `IN_PROGRESS` — session đang mở, tiến độ bước được lưu trên thiết bị.
/// - `COMPLETED` — complete() đã chạy, inventory đã trừ.
/// - `ABANDONED` — abandon() đã chạy, inventory KHÔNG bị đụng.
enum CookingSessionStatusWire { inProgress, completed, abandoned }

extension CookingSessionStatusWireX on CookingSessionStatusWire {
  String get wire {
    switch (this) {
      case CookingSessionStatusWire.inProgress:
        return 'IN_PROGRESS';
      case CookingSessionStatusWire.completed:
        return 'COMPLETED';
      case CookingSessionStatusWire.abandoned:
        return 'ABANDONED';
    }
  }

  static CookingSessionStatusWire fromWire(String raw) {
    switch (raw) {
      case 'IN_PROGRESS':
        return CookingSessionStatusWire.inProgress;
      case 'COMPLETED':
        return CookingSessionStatusWire.completed;
      case 'ABANDONED':
        return CookingSessionStatusWire.abandoned;
      default:
        return CookingSessionStatusWire.inProgress;
    }
  }
}

/// Một session #76.
///
/// Không expose `ingredientsSnapshot` (JSONB rời) — màn hình nấu ăn chỉ cần
/// `recipeName` (đã snapshot lúc start, không re-fetch) và `totalSteps`.
/// `ingredientsSnapshot` chỉ cần khi hiển thị pre-flight check trước nấu,
/// ngoài phạm vi issue #81.
class CookingSession {
  const CookingSession({
    required this.id,
    required this.householdId,
    required this.recipeId,
    required this.recipeName,
    required this.startedBy,
    required this.status,
    required this.totalSteps,
    required this.startedAt,
    this.endedAt,
    this.stepsSnapshot,
    this.scaledSteps,
    this.servingsTarget,
    this.servingsBase,
    this.ingredientsSnapshot = const <RecipeIngredient>[],
    this.scaledIngredients = const <RecipeIngredient>[],
    this.servingsCapped = false,
  });

  final String id;
  final String householdId;
  final String recipeId;
  final String recipeName;
  final String startedBy;
  final CookingSessionStatusWire status;
  final int totalSteps;
  final DateTime startedAt;
  final DateTime? endedAt;

  /// Bước chụp lúc start (#157). `null` = session cũ → đọc recipe live.
  final List<CookingSessionStep>? stepsSnapshot;

  /// Lời bước đã quy lượng cho đúng [servingsTarget] ("2 lít nước" → "3 lít
  /// nước"); BE quy, FE không tính. `null` = server cũ.
  final List<CookingSessionStep>? scaledSteps;

  /// Bước để hiển thị: lời đã quy, không có thì bước chụp lúc start.
  List<CookingSessionStep>? get displaySteps => scaledSteps ?? stepsSnapshot;

  /// W1: số người đang nấu cho — BE đã quy lượng, FE không nhân. `null` =
  /// công thức không ghi số suất hoặc server cũ.
  final int? servingsTarget;

  /// Số suất mà [ingredientsSnapshot] ứng với (`servingsSnapshot`).
  final int? servingsBase;

  /// Lượng chụp lúc bắt đầu; dùng khi server cũ không trả [scaledIngredients].
  final List<RecipeIngredient> ingredientsSnapshot;

  /// Lượng cho đúng [servingsTarget] — thứ màn nấu hiện và kho bị trừ.
  final List<RecipeIngredient> scaledIngredients;

  /// Hệ số bị chặn ở 10× công thức.
  final bool servingsCapped;

  /// Nguyên liệu để hiển thị: lượng đã quy, server cũ thì lượng chụp.
  List<RecipeIngredient> get displayIngredients =>
      scaledIngredients.isNotEmpty ? scaledIngredients : ingredientsSnapshot;

  CookingSession copyWith({
    CookingSessionStatusWire? status,
    DateTime? endedAt,
  }) =>
      CookingSession(
        id: id,
        householdId: householdId,
        recipeId: recipeId,
        recipeName: recipeName,
        startedBy: startedBy,
        status: status ?? this.status,
        totalSteps: totalSteps,
        startedAt: startedAt,
        endedAt: endedAt ?? this.endedAt,
        stepsSnapshot: stepsSnapshot,
        scaledSteps: scaledSteps,
        servingsTarget: servingsTarget,
        servingsBase: servingsBase,
        ingredientsSnapshot: ingredientsSnapshot,
        scaledIngredients: scaledIngredients,
        servingsCapped: servingsCapped,
      );
}
