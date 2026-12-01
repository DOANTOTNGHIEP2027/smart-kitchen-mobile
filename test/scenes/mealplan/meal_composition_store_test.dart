import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/material.dart';
import 'package:smart_kitchen_mobile/l10n/app_localizations.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/widgets/meal_composition_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/data/network/dio_client.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/data/meal_composition_api.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_composition.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_plan_slot.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/stores/meal_composition_store.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/stores/meal_plan_store.dart';
import 'package:smart_kitchen_mobile/utils/transient_warning.dart';
import 'fake_meal_plan_api.dart';

class FakeCompositionApi extends MealCompositionApi {
  FakeCompositionApi() : super(DioClient.build(tokenStorage: TokenStorage()));
  int calls = 0, reads = 0;
  String? lastRequest;
  List<String> chosen = [];
  List<String>? lastDietTargets;
  Future<CompositionReceipt> Function(String)? onGenerate, onRead;
  Future<CompositionContext> Function()? onContext;
  CompositionContext currentContext = const CompositionContext(
      0,
      [
        CompositionDiner('member', 'MEMBER', 'Member'),
        CompositionDiner('dependent', 'DEPENDENT', 'Child'),
        CompositionDiner('guest', 'GUEST', 'Guest')
      ],
      null);
  @override
  Future<CompositionContext> context(String pid, String sid) async =>
      onContext == null ? currentContext : await onContext!();
  @override
  Future<CompositionReceipt> generate(String pid, String sid,
      {required String requestId,
      required int version,
      required bool replaceExisting,
      required List<String> dependents,
      required List<String> guests,
      List<String>? dietTargets}) async {
    calls++;
    lastRequest = requestId;
    chosen = [...dependents, ...guests];
    lastDietTargets = dietTargets;
    return onGenerate == null
        ? CompositionReceipt(requestId, 'INCOMPLETE', null)
        : await onGenerate!(requestId);
  }

  Set<String> serverExclusions = {};
  List<String>? savedExclusions;
  @override
  Future<Set<String>> dinerExclusions(String pid, String sid) async =>
      serverExclusions;
  @override
  Future<void> saveDinerExclusions(String pid, String sid,
      {required List<String> dependents, required List<String> guests}) async {
    savedExclusions = [...dependents, ...guests];
  }

  @override
  Future<CompositionReceipt> read(
      String pid, String sid, String requestId) async {
    reads++;
    return onRead == null
        ? CompositionReceipt(requestId, 'RUNNING', null)
        : await onRead!(requestId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MealPlanStore plans;
  late FakeMealPlanApi planApi;
  late FakeCompositionApi api;
  late MealCompositionStore store;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    planApi = FakeMealPlanApi();
    plans = MealPlanStore(api: planApi, suggestionApi: FakeMealSuggestionApi())
      ..currentPlanIdForTesting = 'plan';
    api = FakeCompositionApi();
    store = MealCompositionStore(api, plans);
  });
  test(
      'defaults include dependents and guests; toggles affect only the next request',
      () async {
    await store.load('slot');
    expect(api.calls, 0);
    store.toggle('slot', 'guest', false);
    await store.generate('slot', replaceExisting: false);
    expect(api.chosen, ['dependent']);
    expect(store.messages['slot'], 'INCOMPLETE');
  });
  test(
      'bỏ chọn được lưu lên server ngay; server đã loại ai thì mở màn bỏ chọn sẵn',
      () async {
    await store.load('slot');
    store.toggle('slot', 'guest', false);
    await Future<void>.delayed(Duration.zero);
    expect(api.savedExclusions, ['guest']);

    final other = MealCompositionStore(api, plans);
    api.serverExclusions = {'dependent'};
    await other.load('slot');
    expect(other.selected('slot', 'dependent'), false);
    expect(other.selected('slot', 'guest'), true);
  });
  test('§15: dietRelax hiện khi AI báo; ghép lại gửi đúng người được áp chế độ ăn',
      () async {
    api.onGenerate = (id) async => CompositionReceipt(
        id,
        'INCOMPLETE',
        ComposedMeal.fromJson(<String, dynamic>{
          'dishes': <Object>[],
          'dietRelax': <String, dynamic>{
            'completeMenus': 1,
            'dietGroups': <Object>[
              <String, dynamic>{'dietType': 'NONE', 'dinerIds': <String>['member']},
              <String, dynamic>{'dietType': 'VEGETARIAN', 'dinerIds': <String>['dependent']},
            ],
          },
        }));
    await store.load('slot');
    await store.generate('slot', replaceExisting: false);
    expect(api.lastDietTargets, isNull);
    final relax = store.dietRelax['slot']!;
    expect(relax.completeMenus, 1);
    expect(relax.groups.last.$1, 'VEGETARIAN');
    expect(relax.groups.last.$2, <String>['dependent']);

    api.onGenerate = (id) async => CompositionReceipt(id, 'INCOMPLETE', null);
    await store.regenerateForDiets('slot', ['member'], replaceExisting: false);
    expect(api.lastDietTargets, ['member']);
    expect(store.dietRelax.containsKey('slot'), false);
  });
  test('double tap creates only one request', () async {
    final pending = Completer<CompositionReceipt>();
    api.onGenerate = (id) => pending.future;
    await store.load('slot');
    final first = store.generate('slot', replaceExisting: false);
    await Future<void>.delayed(Duration.zero);
    await store.generate('slot', replaceExisting: false);
    expect(api.calls, 1);
    pending.complete(CompositionReceipt(api.lastRequest!, 'INCOMPLETE', null));
    await first;
    expect(store.busy['slot'], false);
  });
  test('network uncertainty is recovered without posting a second request',
      () async {
    api.onGenerate = (id) async => throw NetworkException();
    await store.load('slot');
    await store.generate('slot', replaceExisting: false);
    await store.generate('slot', replaceExisting: false);
    expect(api.calls, 1);
    expect(api.reads, 2);
    expect(store.messages['slot'], 'RUNNING');
  });
  test('a reopened store recovers the durable request', () async {
    await const FlutterSecureStorage()
        .write(key: 'meal-compose:plan:slot', value: 'old-request');
    await store.load('slot');
    expect(api.reads, 1);
    expect(api.calls, 0);
    expect(store.messages['slot'], 'RUNNING');
  });
  test('applied result refreshes the server plan rather than creating one',
      () async {
    var refreshed = 0;
    planApi.onGetById = (id) async {
      refreshed++;
      return MealPlanDto(
          id: id,
          householdId: 'house',
          weekStart: DateTime(2026, 11, 9),
          slots: const []);
    };
    api.onGenerate = (id) async => CompositionReceipt(id, 'APPLIED', null);
    await store.load('slot');
    await store.generate('slot', replaceExisting: false);
    expect(refreshed, 1);
    expect(
        await const FlutterSecureStorage().read(key: 'meal-compose:plan:slot'),
        null);
  });
  testWidgets(
      'panel shows diner defaults and incomplete outcome without selecting candidates',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
            body: SingleChildScrollView(
                child: MealCompositionPanel(
                    store: store,
                    slotId: 'slot',
                    hasDishes: false,
                    readOnly: false)))));
    await tester.pumpAndSettle();
    expect(find.text('3 diners'), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile).last);
    await tester.pump();
    expect(find.text('2 diners'), findsOneWidget);
    await tester.tap(find.text('Create meal menu'));
    await tester.pumpAndSettle();
    expect(api.calls, 1);
    expect(
        find.text(
            'No complete suitable menu was found. Your existing menu is preserved.'),
        findsOneWidget);
    // Kết quả là cảnh báo tạm — tự ẩn sau 3 giây.
    await tester.pump(kTransientWarningDuration);
    expect(
        find.text(
            'No complete suitable menu was found. Your existing menu is preserved.'),
        findsNothing);
  });
  test(
      'new diners default to included while explicit exclusions survive refresh',
      () async {
    await store.load('slot');
    store.toggle('slot', 'guest', false);
    api.currentContext = const CompositionContext(
        0,
        [
          CompositionDiner('member', 'MEMBER', 'Member'),
          CompositionDiner('dependent', 'DEPENDENT', 'Child'),
          CompositionDiner('guest', 'GUEST', 'Guest'),
          CompositionDiner('new-guest', 'GUEST', 'New guest'),
          CompositionDiner('new-child', 'DEPENDENT', 'New child')
        ],
        null);
    await store.load('slot');
    expect(store.selected('slot', 'new-guest'), true);
    expect(store.selected('slot', 'new-child'), true);
    expect(store.selected('slot', 'guest'), false);
    await store.generate('slot', replaceExisting: false);
    expect(api.chosen, containsAll(['new-guest', 'new-child']));
    expect(api.chosen, isNot(contains('guest')));
  });
  test('APPLIED stays recoverable until calendar reload succeeds', () async {
    var refreshes = 0;
    planApi.onGetById = (id) async {
      refreshes++;
      throw NetworkException();
    };
    api.onGenerate = (id) async => CompositionReceipt(id, 'APPLIED', null);
    api.onRead = (id) async => CompositionReceipt(id, 'APPLIED', null);
    await store.load('slot');
    await store.generate('slot', replaceExisting: false);
    expect(
        await const FlutterSecureStorage().read(key: 'meal-compose:plan:slot'),
        api.lastRequest);
    expect(store.messages['slot'], 'APPLIED_SYNC_PENDING');
    expect(refreshes, 1);
    planApi.onGetById = (id) async {
      refreshes++;
      return MealPlanDto(
          id: id,
          householdId: 'home',
          weekStart: DateTime(2026, 11, 9),
          slots: const []);
    };
    final reopened = MealCompositionStore(api, plans);
    await reopened.load('slot');
    expect(refreshes, 2);
    expect(api.reads, 1);
    expect(api.calls, 1);
    expect(reopened.messages['slot'], 'APPLIED');
    expect(
        await const FlutterSecureStorage().read(key: 'meal-compose:plan:slot'),
        null);
  });
  test('older concurrent refresh cannot overwrite newer plan snapshot',
      () async {
    final older = Completer<MealPlanDto>();
    final newer = Completer<MealPlanDto>();
    var calls = 0;
    planApi.onGetById = (id) => calls++ == 0 ? older.future : newer.future;
    MealPlanDto snapshot(String dish) => MealPlanDto(
            id: 'plan',
            householdId: 'house',
            weekStart: DateTime(2026, 11, 9),
            slots: [
              MealPlanSlot(
                  id: 'slot',
                  slotDate: DateTime(2026, 11, 9),
                  mealTime: 'LUNCH',
                  dishes: [
                    MealPlanDish(
                        id: dish,
                        slotId: 'slot',
                        sortOrder: 1,
                        status: DishUiStatus.confirmed)
                  ])
            ]);
    final a = plans.refreshPlan();
    final b = plans.refreshPlan();
    newer.complete(snapshot('new'));
    await b;
    older.complete(snapshot('old'));
    await a;
    expect(plans.slots.values.single.dishes.single.id, 'new');
  });
  test(
      'context reload failure preserves the applied request without regenerating',
      () async {
    var failContext = false;
    api.onContext = () async {
      if (failContext) throw NetworkException();
      return api.currentContext;
    };
    planApi.onGetById = (id) async => MealPlanDto(
        id: id,
        householdId: 'home',
        weekStart: DateTime(2026, 11, 9),
        slots: const []);
    api.onGenerate = (id) async {
      failContext = true;
      return CompositionReceipt(id, 'APPLIED', null);
    };
    api.onRead = (id) async => CompositionReceipt(id, 'APPLIED', null);
    await store.load('slot');
    await store.generate('slot', replaceExisting: false);
    expect(store.messages['slot'], 'APPLIED_SYNC_PENDING');
    expect(
        await const FlutterSecureStorage().read(key: 'meal-compose:plan:slot'),
        api.lastRequest);
    failContext = false;
    await store.generate('slot', replaceExisting: false);
    expect(api.calls, 1);
    expect(api.reads, 1);
    expect(store.messages['slot'], 'APPLIED');
    expect(
        await const FlutterSecureStorage().read(key: 'meal-compose:plan:slot'),
        null);
  });

  test('superseded calendar reload keeps the applied journal for recovery',
      () async {
    final older = Completer<MealPlanDto>();
    final newer = Completer<MealPlanDto>();
    var loads = 0;
    planApi.onGetById = (_) => loads++ == 0 ? older.future : newer.future;
    api.onGenerate = (id) async => CompositionReceipt(id, 'APPLIED', null);
    await store.load('slot');
    final generation = store.generate('slot', replaceExisting: false);
    while (loads == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    final refresh = plans.refreshPlan();
    final snapshot = MealPlanDto(
        id: 'plan',
        householdId: 'home',
        weekStart: DateTime(2026, 11, 9),
        slots: const []);
    newer.complete(snapshot);
    expect(await refresh, true);
    older.complete(snapshot);
    await generation;
    expect(store.messages['slot'], 'APPLIED_SYNC_PENDING');
    expect(
        await const FlutterSecureStorage().read(key: 'meal-compose:plan:slot'),
        api.lastRequest);
  });

  group('panel: thẻ món + xác nhận chọn món', () {
    const names = <String>['Cơm trắng', 'Thịt kho'];
    List<MealPlanDish> dishesWith(DishUiStatus status) => <MealPlanDish>[
          for (var i = 0; i < 2; i++)
            MealPlanDish(
              id: 'd$i',
              slotId: 'slot',
              sortOrder: i + 1,
              status: status,
              recipe: AssignedRecipeSummary(
                  recipeId: 'r$i', recipeName: names[i], source: 'AI'),
            ),
        ];
    final menu = ComposedMeal.fromJson(<String, dynamic>{
      'warnings': <String>[],
      'missingIngredients': <dynamic>[
        <String, dynamic>{
          'name': 'Thịt ba chỉ',
          'quantity': 300,
          'unit': 'GRAM'
        },
      ],
      'totalCalories': 650,
      'dishes': <dynamic>[
        for (var i = 0; i < 2; i++)
          <String, dynamic>{
            'role': i == 0 ? 'STAPLE' : 'MAIN',
            'recipe': <String, dynamic>{'mealName': names[i]},
            'plannedServings': 3,
            'requirements': <dynamic>[],
          },
      ],
    });

    Future<void> pumpPanel(
      WidgetTester tester, {
      DishUiStatus status = DishUiStatus.selected,
      List<MealPlanDish>? opened,
      VoidCallback? onConfirm,
    }) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
              body: SingleChildScrollView(
                  child: MealCompositionPanel(
                      store: store,
                      slotId: 'slot',
                      hasDishes: true,
                      readOnly: false,
                      dishes: dishesWith(status),
                      onOpenDish: opened?.add,
                      onConfirm: onConfirm)))));
      // Ảnh bìa món có placeholder quay mãi — pump có hạn, không pumpAndSettle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('kết quả hiện thẻ món, bấm thẻ mở chi tiết, có nút xác nhận',
        (tester) async {
      api.currentContext = CompositionContext(0, const [], menu);
      final opened = <MealPlanDish>[];
      var confirmed = 0;
      await pumpPanel(tester, opened: opened, onConfirm: () => confirmed++);

      expect(find.byKey(const ValueKey<String>('compose-dish-d0')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('compose-dish-d1')),
          findsOneWidget);
      // Panel chỉ xem món: không có nút xoá.
      expect(find.byKey(const ValueKey<String>('slot-dish-delete-d0')),
          findsNothing);
      // Đồ cần mua thu gọn, không in sẵn từng dòng chữ.
      expect(find.text('Thịt ba chỉ'), findsNothing);

      await tester.tap(find.byKey(const ValueKey<String>('slot-dish-open-d1')));
      expect(opened.single.id, 'd1');

      expect(find.text('Check or refresh'), findsNothing);
      await tester.tap(find.text('Confirm dishes'));
      expect(confirmed, 1);
      expect(find.text('Re-suggest the whole meal'), findsOneWidget);
    });

    testWidgets('món đã chốt hết ⇒ không còn nút xác nhận', (tester) async {
      api.currentContext = CompositionContext(0, const [], menu);
      await pumpPanel(tester, status: DishUiStatus.confirmed, onConfirm: () {});
      expect(find.text('Confirm dishes'), findsNothing);
      expect(find.text('Re-suggest the whole meal'), findsOneWidget);
    });

    testWidgets('yêu cầu cũ chưa xong ⇒ nút chính là "Tải lại kết quả"',
        (tester) async {
      await const FlutterSecureStorage()
          .write(key: 'meal-compose:plan:slot', value: 'old-request');
      await pumpPanel(tester, onConfirm: () {});
      expect(store.messages['slot'], 'RUNNING');
      final readsBefore = api.reads;
      await tester.tap(find.text('Reload result'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(api.reads, readsBefore + 1);
      expect(find.text('Confirm dishes'), findsNothing,
          reason: 'đang chờ kết quả thì chưa xác nhận');
    });
  });

  // Kết quả/lỗi là cảnh báo tạm — tự ẩn sau 3 giây; RUNNING là trạng thái.
  testWidgets('kết quả INCOMPLETE tự ẩn sau 3 giây', (tester) async {
    await store.load('slot');
    await store.generate('slot', replaceExisting: false);
    expect(store.messages['slot'], 'INCOMPLETE');
    await tester
        .pump(kTransientWarningDuration - const Duration(milliseconds: 100));
    expect(store.messages['slot'], 'INCOMPLETE', reason: 'chưa hết 3 giây');
    await tester.pump(const Duration(milliseconds: 200));
    expect(store.messages['slot'], isNull);
  });

  testWidgets('lỗi ERR_* tự ẩn sau 3 giây', (tester) async {
    api.onGenerate = (_) async =>
        throw BusinessException('ERR_MEAL_COMPOSITION_STALE', 'stale');
    // Không có bản ghi nào để khôi phục → giữ lỗi, không về RUNNING.
    api.onRead = (_) async =>
        throw BusinessException('ERR_MEAL_COMPOSITION_NOT_FOUND', 'none');
    await store.load('slot');
    await store.generate('slot', replaceExisting: false);
    expect(store.messages['slot'], 'ERR_MEAL_COMPOSITION_STALE');
    await tester
        .pump(kTransientWarningDuration + const Duration(milliseconds: 100));
    expect(store.messages['slot'], isNull);
  });

  testWidgets('RUNNING giữ nguyên, không tự ẩn', (tester) async {
    await const FlutterSecureStorage()
        .write(key: 'meal-compose:plan:slot', value: 'old-request');
    await store.load('slot');
    expect(store.messages['slot'], 'RUNNING');
    await tester.pump(kTransientWarningDuration * 2);
    expect(store.messages['slot'], 'RUNNING');
  });

  testWidgets('load lại xoá kết quả cũ; clearTransientWarnings ẩn ngay',
      (tester) async {
    await store.load('slot');
    await store.generate('slot', replaceExisting: false);
    expect(store.messages['slot'], 'INCOMPLETE');
    await store.load('slot');
    expect(store.messages['slot'], isNull,
        reason: 'tải lại không giữ kết quả cũ');

    await store.generate('slot', replaceExisting: false);
    expect(store.messages['slot'], 'INCOMPLETE');
    store.clearTransientWarnings();
    expect(store.messages['slot'], isNull);
    store.dispose();
  });

  group('family-meal-v2: nhãn món thêm và cảnh báo', () {
    const names = <String>[
      'Cơm trắng',
      'Cá kho',
      'Canh rau ngót',
      'Chè đậu',
      'Trà chanh'
    ];
    const roles = <String>['STAPLE', 'MAIN', 'SOUP', 'DESSERT', 'DRINK'];
    final dishes = <MealPlanDish>[
      for (var i = 0; i < names.length; i++)
        MealPlanDish(
          id: 'v$i',
          slotId: 'slot',
          sortOrder: i + 1,
          status: DishUiStatus.selected,
          recipe: AssignedRecipeSummary(
              recipeId: 'r$i', recipeName: names[i], source: 'AI'),
        ),
    ];
    ComposedMeal menu(List<String> warnings,
            {List<String> dishRoles = roles}) =>
        ComposedMeal.fromJson(<String, dynamic>{
          'warnings': warnings,
          'missingIngredients': <dynamic>[],
          'dishes': <dynamic>[
            for (var i = 0; i < dishRoles.length; i++)
              <String, dynamic>{
                'role': dishRoles[i],
                'recipe': <String, dynamic>{'mealName': names[i]},
                'plannedServings': 2,
                'requirements': <dynamic>[],
              },
          ],
        });

    Future<void> pumpPanel(WidgetTester tester, ComposedMeal meal,
        {Locale locale = const Locale('vi')}) async {
      api.currentContext = CompositionContext(0, const [], meal);
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
              body: SingleChildScrollView(
                  child: MealCompositionPanel(
                      store: store,
                      slotId: 'slot',
                      hasDishes: true,
                      readOnly: false,
                      dishes: dishes)))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    const fallback = ValueKey<String>('compose-fallback-single');
    const extraMissing = ValueKey<String>('compose-extra-not-found');
    const nutrition = ValueKey<String>('compose-nutrition-warning');

    testWidgets('món tráng miệng, đồ uống có nhãn riêng', (tester) async {
      await pumpPanel(tester, menu(const []));
      expect(find.textContaining('Tráng miệng'), findsOneWidget);
      expect(find.textContaining('Đồ uống'), findsOneWidget);
      expect(find.textContaining('Món canh'), findsOneWidget);
    });

    testWidgets('nhãn tiếng Anh cho DESSERT, DRINK', (tester) async {
      await pumpPanel(tester, menu(const []), locale: const Locale('en'));
      expect(find.textContaining('Dessert'), findsOneWidget);
      expect(find.textContaining('Drink'), findsOneWidget);
    });

    testWidgets('vai trò lạ không crash và không hiện nhãn', (tester) async {
      await pumpPanel(
          tester,
          menu(const [],
              dishRoles: const ['STAPLE', 'MAIN', 'SOUP', 'FRUIT', 'X']));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey<String>('compose-dish-v3')),
          findsOneWidget);
      expect(find.textContaining('Tráng miệng'), findsNothing);
    });

    testWidgets('FALLBACK_SINGLE_DISH có câu riêng, không kèm câu dinh dưỡng',
        (tester) async {
      await pumpPanel(tester, menu(const ['FALLBACK_SINGLE_DISH']));
      expect(find.byKey(fallback), findsOneWidget);
      expect(
          find.text(
              'Chưa ghép đủ món cho bữa này, tạm gợi ý một món ăn trọn bữa.'),
          findsOneWidget);
      expect(find.byKey(extraMissing), findsNothing);
      expect(find.byKey(nutrition), findsNothing);
    });

    testWidgets('EXTRA_NOT_FOUND có câu riêng', (tester) async {
      await pumpPanel(tester, menu(const ['EXTRA_NOT_FOUND']));
      expect(find.byKey(extraMissing), findsOneWidget);
      expect(
          find.text(
              'Chưa tìm được món tráng miệng/đồ uống hợp, bữa chính vẫn đủ món.'),
          findsOneWidget);
      expect(find.byKey(fallback), findsNothing);
      expect(find.byKey(nutrition), findsNothing);
    });

    testWidgets('mã khác không hiện câu dinh dưỡng', (tester) async {
      await pumpPanel(tester, menu(const ['SOME_OTHER_NOTE']));
      expect(find.byKey(nutrition), findsNothing);
      expect(find.byKey(fallback), findsNothing);
      expect(find.byKey(extraMissing), findsNothing);
    });

    testWidgets('CALORIE_* hiện câu dinh dưỡng cùng câu riêng', (tester) async {
      await pumpPanel(
          tester, menu(const ['CALORIE_UNASSESSED', 'EXTRA_NOT_FOUND']));
      expect(find.byKey(nutrition), findsOneWidget);
      expect(find.byKey(extraMissing), findsOneWidget);
    });

    test('isNutritionWarning', () {
      expect(isNutritionWarning('NUTRITION_ESTIMATED'), isTrue);
      expect(isNutritionWarning('CALORIE_OUT_OF_RANGE'), isTrue);
      expect(isNutritionWarning('CALORIE_TARGET_ESTIMATED'), isTrue);
      expect(isNutritionWarning('FALLBACK_SINGLE_DISH'), isFalse);
      expect(isNutritionWarning('EXTRA_NOT_FOUND'), isFalse);
      expect(isNutritionWarning('NO_COMPLETE_MENU'), isFalse);
    });
  });
}
