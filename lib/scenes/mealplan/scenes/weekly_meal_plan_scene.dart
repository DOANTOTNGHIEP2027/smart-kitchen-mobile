import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get/get.dart';
import 'package:mobx/mobx.dart';

import '../../assistant/scenes/assistant_routes.dart';
import '../../../constants/app_colors.dart';
import '../../../constants/app_dimens.dart';
import '../../../data/realtime/ws_event_envelope.dart';
import '../../../l10n/app_localizations.dart';
import '../../../stores/realtime_store.dart';
import '../../../stores/session_store.dart';
import '../../../utils/l10n_x.dart';
import '../../../utils/api_error_l10n.dart';
import '../../../widgets/app_scaffold.dart';
import '../../../widgets/states/app_empty_view.dart';
import '../../../widgets/states/app_error_view.dart';
import '../../../widgets/states/app_loading_view.dart';
import '../../planning/scenes/planning_routes.dart';
import '../domain/meal_plan_slot.dart';
import '../stores/meal_plan_store.dart';
import '../widgets/dish_cooked_badge.dart';
import '../widgets/recipe_cover_image.dart';
import 'meal_slot_editor_scene.dart';

/// Lưới lịch bữa ăn tuần (FE-7 §12, 7 ngày × 3 bữa) — Phong cách Tasty:
/// Sáng sủa, thoáng đãng, các thẻ bữa ăn solid-color với shadow nhẹ,
/// chỉ báo ngày chọn màu sage-green thanh lịch.
class WeeklyMealPlanScene extends StatefulWidget {
  const WeeklyMealPlanScene({super.key});

  @override
  State<WeeklyMealPlanScene> createState() => _WeeklyMealPlanSceneState();
}

class _WeeklyMealPlanSceneState extends State<WeeklyMealPlanScene>
    with WidgetsBindingObserver {
  DateTime? _selectedDate;
  final List<StreamSubscription<void>> _realtimeSubs = [];
  ReactionDisposer? _focusReaction;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final store = Get.find<MealPlanStore>()..loadWeekPlan();
    // Mở từ thông báo có `targetDate` → chọn đúng ngày đó.
    _focusReaction = reaction<int>((_) => store.focusTick, (_) {
      final date = store.focusDate;
      if (date != null && mounted) setState(() => _selectedDate = date);
    });
    // Thành viên khác đổi món / gợi ý xong (`/mealplan`) hoặc WS vừa nối lại →
    // tải lại tuần. Trước đây thực đơn chỉ đổi khi mở lại màn.
    if (Get.isRegistered<RealtimeStore>()) {
      final realtime = Get.find<RealtimeStore>();
      _realtimeSubs
        ..add(realtime.events
            .where((e) =>
                e.eventType.startsWith('MEALPLAN_') && !isOwnMealPlanEvent(e))
            .listen((_) => Get.find<MealPlanStore>().loadWeekPlan()))
        ..add(realtime.resync
            .listen((_) => Get.find<MealPlanStore>().loadWeekPlan()));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      Get.find<MealPlanStore>().loadWeekPlan();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusReaction?.call();
    for (final sub in _realtimeSubs) {
      sub.cancel();
    }
    super.dispose();
  }

  Future<void> _navigateWeek(MealPlanStore store, int direction) async {
    final didNavigate = await store.navigateWeek(direction);
    if (didNavigate && mounted) {
      // Bỏ chọn để rơi về quy tắc mặc định: hôm nay nếu thuộc tuần, không thì thứ Hai.
      setState(() => _selectedDate = null);
    }
  }

  /// Ngày được chọn trong tuần đang xem: ngày người dùng đã chọn → hôm nay →
  /// thứ Hai. So theo năm/tháng/ngày vì `currentWeekStart` là UTC còn hôm nay
  /// là giờ máy.
  DateTime _effectiveSelectedDate(DateTime weekStart) {
    final days =
        List<DateTime>.generate(7, (i) => weekStart.add(Duration(days: i)));
    bool sameDay(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;
    final selected = _selectedDate;
    final today = MealPlanStore.today();
    for (final target in <DateTime?>[selected, today]) {
      if (target == null) continue;
      for (final day in days) {
        if (sameDay(day, target)) return day;
      }
    }
    return weekStart;
  }

  @override
  Widget build(BuildContext context) {
    final store = Get.find<MealPlanStore>();
    final session = Get.find<SessionStore>();
    return AppScaffold(
      title: context.l10n.mealPlanTitle,
      actions: <Widget>[
        // #201: khách ăn cùng nay theo TỪNG BỮA — mở trong màn sửa bữa,
        // không còn icon khách theo tuần ở thanh tiêu đề.
        // Icon ít dùng gom vào ⋮ để tiêu đề không bị cắt.
        PopupMenuButton<String>(
          key: const ValueKey<String>('meal-plan-more'),
          icon: const Icon(Icons.more_vert),
          onSelected: (route) => Get.toNamed<void>(route),
          itemBuilder: (menuCtx) => <PopupMenuEntry<String>>[
            PopupMenuItem<String>(
              key: const ValueKey<String>('meal-plan-repetition'),
              value: PlanningRoutes.repetitionSummary,
              child: _MenuRow(
                icon: Icons.bar_chart_rounded,
                label: menuCtx.l10n.planningRepetitionTooltip,
              ),
            ),
            PopupMenuItem<String>(
              key: const ValueKey<String>('meal-plan-slot-config'),
              value: PlanningRoutes.slotConfig,
              child: _MenuRow(
                icon: Icons.tune,
                label: menuCtx.l10n.planningSlotConfigTooltip,
              ),
            ),
          ],
        ),
      ],
      body: Observer(
        builder: (_) {
          if (session.householdId == null) {
            return AppEmptyView(
              icon: Icons.home_outlined,
              message: context.l10n.mealPlanNoHousehold,
            );
          }
          switch (store.status) {
            case MealPlanLoadStatus.loading:
              return const AppLoadingView();
            case MealPlanLoadStatus.error:
              return AppErrorView(
                message: apiErrorMessage(context.l10n, store.loadError,
                    fallback: context.l10n.mealPlanLoadFailed),
                onRetry: () => store.loadWeekPlan(),
              );
            case MealPlanLoadStatus.ready:
              final effectiveSelectedDate =
                  _effectiveSelectedDate(store.currentWeekStart);
              return _WeekCalendar(
                store: store,
                selectedDate: effectiveSelectedDate,
                onDateSelected: (date) => setState(() => _selectedDate = date),
                onNavigateWeek: (direction) => _navigateWeek(store, direction),
              );
          }
        },
      ),
    );
  }
}

/// Nhãn trạng thái món ở thẻ bữa. Món đang chọn (chưa bấm "Hoàn thành thêm
/// món") kèm tên người chọn khi đó là người khác — máy B biết A đang chọn dở,
/// không hiện "Đã chốt" sớm.
String mealDishStatusLabel(
  AppLocalizations l10n,
  MealPlanDish dish, {
  String? currentUserName,
}) {
  switch (dish.status) {
    case DishUiStatus.confirmed:
      return l10n.mealPlanStatusConfirmed;
    case DishUiStatus.selected:
      final by = dish.assignedByName?.trim();
      final mine = currentUserName?.trim();
      return by == null || by.isEmpty || by == mine
          ? l10n.mealPlanStatusSelected
          : l10n.mealPlanStatusSelectedBy(by);
    case DishUiStatus.suggested:
      return l10n.mealPlanStatusSuggested;
    case DishUiStatus.empty:
      return l10n.mealPlanStatusEmpty;
  }
}

/// Event thực đơn do CHÍNH người dùng này gây ra (`data.triggeredBy` = id
/// mình) — thao tác của mình đã cập nhật store từ response, tải lại cả tuần
/// chỉ thừa và có thể đè trạng thái đang hiển thị.
bool isOwnMealPlanEvent(WsEventEnvelope event) {
  final data = event.data;
  final triggeredBy = data is Map ? data['triggeredBy']?.toString() : null;
  if (triggeredBy == null || triggeredBy.isEmpty) return false;
  final me = Get.isRegistered<SessionStore>()
      ? Get.find<SessionStore>().currentUser?.id
      : null;
  return me != null && me == triggeredBy;
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        children: <Widget>[
          Icon(icon, size: 20),
          const SizedBox(width: AppDimens.md),
          Flexible(child: Text(label)),
        ],
      );
}

class _WeekCalendar extends StatelessWidget {
  const _WeekCalendar({
    required this.store,
    required this.selectedDate,
    required this.onDateSelected,
    required this.onNavigateWeek,
  });

  final MealPlanStore store;

  final DateTime selectedDate;
  final ValueChanged<DateTime> onDateSelected;
  final Future<void> Function(int direction) onNavigateWeek;

  @override
  Widget build(BuildContext context) => Observer(
        builder: (_) => ListView(
          padding: const EdgeInsets.fromLTRB(
            AppDimens.md,
            AppDimens.sm,
            AppDimens.md,
            AppDimens.xl,
          ),
          children: <Widget>[
            // Week navigation header
            _WeekNavigation(
              label: _weekLabel(context, store.currentWeekStart),
              onPrevious: () => onNavigateWeek(-1),
              onNext: () => onNavigateWeek(1),
            ),
            const SizedBox(height: AppDimens.sm),
            // Không còn nút chốt tuần; plan đã CONFIRMED từ backend vẫn báo rõ.
            if (store.isConfirmed) ...<Widget>[
              _ConfirmedBanner(label: context.l10n.mealPlanConfirmed),
              const SizedBox(height: AppDimens.sm),
            ],

            // 7 Days Calendar Strip
            Container(
              padding: const EdgeInsets.all(AppDimens.sm),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x08000000),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  childAspectRatio: 0.7,
                ),
                itemCount: 7,
                itemBuilder: (_, index) {
                  final date =
                      store.currentWeekStart.add(Duration(days: index));
                  // itemBuilder chạy ngoài Observer cha → cần Observer riêng để
                  // chấm "có món" cập nhật khi thêm/xoá món.
                  return Observer(
                    builder: (_) => _CalendarDay(
                      date: date,
                      label: _weekdayLabels(context)[index],
                      selected: _isSameDay(date, selectedDate),
                      hasDishes: _hasDishes(store, date),
                      onTap: () => onDateSelected(date),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: AppDimens.lg),

            // Day schedule title
            Text(
              context.l10n.mealPlanDaySchedule(
                selectedDate.day,
                selectedDate.month,
              ),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
            ),
            const SizedBox(height: AppDimens.sm),

            // Các bữa của ngày theo đúng danh sách slot server trả (bữa tuỳ
            // biến theo template như 2 bữa phụ vẫn hiện đủ), không cố định
            // Sáng/Trưa/Tối.
            if (store.slotsOfDate(selectedDate).isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppDimens.md),
                child: Text(
                  context.l10n.mealPlanNoSlotsForDay,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: AppColors.textSecondary),
                ),
              ),
            ...store.slotsOfDate(selectedDate).map(
                  (slot) => Padding(
                    key: ValueKey<String>('meal-slot-card-${slot.id}'),
                    padding: const EdgeInsets.only(bottom: AppDimens.sm),
                    child: _MealScheduleCard(
                      store: store,
                      date: selectedDate,
                      slotId: slot.id,
                    ),
                  ),
                ),
          ],
        ),
      );

  static bool _hasDishes(MealPlanStore store, DateTime date) => store
      .slotsOfDate(date)
      .any((slot) => slot.dishes.isNotEmpty);

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static List<String> _weekdayLabels(BuildContext context) => <String>[
        context.l10n.mealPlanWeekdayMonday,
        context.l10n.mealPlanWeekdayTuesday,
        context.l10n.mealPlanWeekdayWednesday,
        context.l10n.mealPlanWeekdayThursday,
        context.l10n.mealPlanWeekdayFriday,
        context.l10n.mealPlanWeekdaySaturday,
        context.l10n.mealPlanWeekdaySunday,
      ];

  static String _weekLabel(BuildContext context, DateTime monday) {
    final sunday = monday.add(const Duration(days: 6));
    return context.l10n.mealPlanWeekRange(
      monday.day,
      monday.month,
      sunday.day,
      sunday.month,
    );
  }
}

class _WeekNavigation extends StatelessWidget {
  const _WeekNavigation({
    required this.label,
    required this.onPrevious,
    required this.onNext,
  });

  final String label;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          boxShadow: const <BoxShadow>[
            BoxShadow(
              color: Color(0x06000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            IconButton(
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: onPrevious,
            ),
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w800,
                    ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: onNext,
            ),
          ],
        ),
      );
}

class _CalendarDay extends StatelessWidget {
  const _CalendarDay({
    required this.date,
    required this.label,
    required this.selected,
    required this.hasDishes,
    required this.onTap,
  });

  final DateTime date;
  final String label;
  final bool selected;
  final bool hasDishes;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppDimens.radiusSm),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppDimens.radiusSm),
          child: Container(
            margin: const EdgeInsets.all(1),
            decoration: BoxDecoration(
              color: selected ? AppColors.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              boxShadow: selected
                  ? const <BoxShadow>[
                      BoxShadow(
                        color: AppColors.primaryShadow,
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 11,
                    color: selected
                        ? Colors.white.withValues(alpha: 0.85)
                        : AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${date.day}',
                  style: TextStyle(
                    fontSize: 15,
                    color: selected ? Colors.white : AppColors.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: hasDishes
                        ? (selected ? Colors.white : AppColors.primary)
                        : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class _ConfirmedBanner extends StatelessWidget {
  const _ConfirmedBanner({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey<String>('meal-plan-confirmed'),
        padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.md, vertical: AppDimens.sm),
        decoration: BoxDecoration(
          color: AppColors.primaryContainer,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        ),
        child: Row(
          children: <Widget>[
            const Icon(Icons.task_alt_rounded,
                size: 18, color: AppColors.primaryDark),
            const SizedBox(width: AppDimens.sm),
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: AppColors.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
          ],
        ),
      );
}

/// Tên bữa: ưu tiên `label` server (tên trong template), thiếu thì theo
/// `mealTime`.
String mealSlotLabel(BuildContext context, MealPlanSlot slot) {
  final label = slot.label;
  if (label != null) return label;
  return switch (slot.mealTime) {
    'BREAKFAST' => context.l10n.mealPlanBreakfast,
    'LUNCH' => context.l10n.mealPlanLunch,
    'DINNER' => context.l10n.mealPlanDinner,
    'SNACK' => context.l10n.nutritionMealSnack,
    final other => other,
  };
}

IconData _mealSlotIcon(MealPlanSlot slot) => switch (slot.mealTime) {
      'BREAKFAST' => Icons.wb_sunny_outlined,
      'LUNCH' => Icons.light_mode_outlined,
      'DINNER' => Icons.nightlight_round,
      _ => Icons.local_cafe_outlined,
    };

/// Chọn số ngày cần lên thực đơn rồi mở trợ lý PLANNING cho ô bữa này.
Future<void> _askAssistant(
  BuildContext context, {
  required String planId,
  required String slotId,
  required String slotLabel,
}) async {
  final days = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ListTile(title: Text(sheet.l10n.assistantHorizonTitle)),
          for (final n in const <int>[1, 2, 3])
            ListTile(
              key: ValueKey<String>('assistant-horizon-$n'),
              title: Text(sheet.l10n.assistantHorizonOption(n)),
              onTap: () => Navigator.of(sheet).pop(n),
            ),
        ],
      ),
    ),
  );
  if (days == null) return;
  await AssistantRoutes.openPlanning(
    mealPlanId: planId,
    slotId: slotId,
    slotLabel: slotLabel,
    horizonDays: days,
  );
}

class _MealScheduleCard extends StatelessWidget {
  const _MealScheduleCard({
    required this.store,
    required this.date,
    required this.slotId,
  });

  final MealPlanStore store;
  final DateTime date;
  final String slotId;

  // Observer riêng: Observer của _WeekCalendar không theo dõi được các lần đọc
  // store trong build() của widget con, nên trước đây xoá món không vẽ lại thẻ.
  @override
  Widget build(BuildContext context) => Observer(builder: _buildCard);

  Widget _buildCard(BuildContext context) {
    final slot = store.slots[slotId];
    if (slot == null) return const SizedBox.shrink();
    // Bữa bị khoá (cờ `locked` server; server cũ: ngày đã qua): chỉ xem món
    // trên thẻ, không mở màn sửa bữa.
    final isPast = MealPlanStore.slotIsLocked(slot);
    final canEdit = slotId.isNotEmpty && !isPast;
    final time = slot.scheduledMinutes;
    final periodLabel = mealSlotLabel(context, slot);
    final headerLabel = time == null
        ? periodLabel
        : '$periodLabel · ${(time ~/ 60).toString().padLeft(2, '0')}:${(time % 60).toString().padLeft(2, '0')}';

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimens.radiusCard),
        border: Border.all(color: AppColors.border, width: 1),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x04000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppDimens.radiusCard),
        child: InkWell(
          onTap: canEdit
              ? () async {
                  await Get.to<void>(
                    () => MealSlotEditorScene(
                      slotId: slotId,
                      mealLabel: periodLabel,
                      dateLabel:
                          context.l10n.mealPlanDateShort(date.day, date.month),
                    ),
                  );
                  await store.refreshAttendance();
                }
              : null,
          borderRadius: BorderRadius.circular(AppDimens.radiusCard),
          child: Padding(
            padding: const EdgeInsets.all(AppDimens.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: AppColors.primaryContainer,
                        borderRadius: BorderRadius.circular(AppDimens.radiusSm),
                      ),
                      child: Icon(
                        _mealSlotIcon(slot),
                        color: AppColors.primary,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: AppDimens.sm),
                    Expanded(
                      child: Text(
                        headerLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                    ),
                    // Trợ lý bếp ngữ cảnh PLANNING (#204): nút riêng, không kích
                    // InkWell của thẻ.
                    if (canEdit &&
                        store.status == MealPlanLoadStatus.ready &&
                        store.currentPlanId != null)
                      // Nhãn chữ thay cho icon trơn: người dùng không tìm ra lối
                      // vào trợ lý PLANNING (test trên app 12-02).
                      TextButton.icon(
                        key: ValueKey<String>('assistant-slot-$slotId'),
                        icon: const Icon(Icons.assistant_outlined, size: 18),
                        label: Text(context.l10n.assistantPlanWithAssistant),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        onPressed: () => _askAssistant(
                          context,
                          planId: store.currentPlanId!,
                          slotId: slotId,
                          slotLabel:
                              '${context.l10n.mealPlanDateShort(date.day, date.month)} · $periodLabel',
                        ),
                      ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: canEdit
                          ? AppColors.textSecondary
                          : AppColors.textDisabled,
                      size: 20,
                    ),
                  ],
                ),
                const SizedBox(height: AppDimens.sm),
                if (store.attendances[slot.id] != null)
                  Text(context.l10n.attendanceSummary(
                      store.attendances[slot.id]!.attendingCount,
                      store.attendances[slot.id]!.unknownCount)),
                if (store.attendanceError != null)
                  Text(context.l10n.attendanceLoadFailed),
                if (slot.dishes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          isPast
                              ? Icons.lock_outline_rounded
                              : Icons.add_circle_outline_rounded,
                          size: 16,
                          color: isPast
                              ? AppColors.textDisabled
                              : AppColors.primary,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            isPast
                                ? (slot.locked == true
                                    ? context.l10n.mealPlanSlotLocked
                                    : context.l10n.mealPlanPastDayLocked)
                                : context.l10n.mealPlanTapToAdd,
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                                  color: isPast
                                      ? AppColors.textSecondary
                                      : AppColors.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ...slot.dishes.map((dish) => _ScheduledDishCard(dish: dish)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScheduledDishCard extends StatelessWidget {
  const _ScheduledDishCard({required this.dish});

  final MealPlanDish dish;

  @override
  Widget build(BuildContext context) {
    final recipe = dish.recipe;
    if (recipe == null) {
      return Text(
        context.l10n.mealPlanSelectingDish,
        style: Theme.of(context).textTheme.bodyMedium,
      );
    }
    final minutes = RecipeCoverImage.demoPrepTimeMinutes(recipe.recipeId);

    return Container(
      margin: const EdgeInsets.only(top: AppDimens.xs),
      padding: const EdgeInsets.all(AppDimens.xs),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppDimens.radiusSm),
      ),
      child: Row(
        children: <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(AppDimens.radiusSm),
            child: RecipeCoverImage(
              recipeId: recipe.recipeId,
              recipeName: recipe.recipeName,
              width: 52,
              height: 52,
            ),
          ),
          const SizedBox(width: AppDimens.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  recipe.recipeName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    if (minutes != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(
                            Icons.access_time_rounded,
                            size: 11,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            context.l10n.homeRecipeMinutes(minutes),
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                          ),
                        ],
                      ),
                    _dishStatusChip(context, dish),
                    if (dish.isCooked) const DishCookedBadge(compact: true),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dishStatusChip(BuildContext context, MealPlanDish dish) {
    final me = Get.isRegistered<SessionStore>()
        ? Get.find<SessionStore>().currentUser?.fullName
        : null;
    final label = mealDishStatusLabel(context.l10n, dish, currentUserName: me);
    final color = switch (dish.status) {
      DishUiStatus.confirmed => AppColors.primary,
      DishUiStatus.selected || DishUiStatus.suggested =>
        const Color(0xFFD97706),
      DishUiStatus.empty => AppColors.textSecondary,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
