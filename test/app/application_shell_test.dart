import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:flutter/services.dart';

import 'package:my_look_planner/app/app_destination.dart';
import 'package:my_look_planner/app/application_shell.dart';
import 'package:my_look_planner/localization/app_localizations.dart';
import 'package:my_look_planner/screens/collection_screen.dart';
import 'package:my_look_planner/screens/history_screen.dart';
import 'package:my_look_planner/screens/planner_screen.dart';
import 'package:my_look_planner/screens/settings_screen.dart';
import 'package:my_look_planner/screens/statistics_screen.dart';

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/settings/app_settings.dart';
import 'package:my_look_planner/settings/settings_initializer.dart';

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:my_look_planner/settings/landscape_navigation_position.dart';

Future<void> _pumpShell(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(393, 850);

  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final localizations = AppLocalizations();

  addTearDown(localizations.dispose);

  late AppSettings appSettings;

  await tester.runAsync(() async {
    sqfliteFfiInit();

    final tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_shell_test_',
    );

    final appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'mlp.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
      onValidate: DatabaseSchema.validateSystemData,
    );

    addTearDown(() async {
      try {
        await appDatabase.close();
      } finally {
        if (await tempDirectory.exists()) {
          await tempDirectory.delete(recursive: true);
        }
      }
    });

    await appDatabase.open();

    final metadataRepository = MetadataRepository(appDatabase);

    final initializedSettings = await SettingsInitializer(metadataRepository)
        .initialize(preferredLocale: const Locale('en'));

    appSettings = AppSettings(
      metadataRepository: metadataRepository,
      initialSettings: initializedSettings,
    );

    addTearDown(appSettings.dispose);

    await localizations.initialize(preferredLocale: const Locale('en'));

    await localizations.setLocale(const Locale('vi'));
    await localizations.setLocale(const Locale('en'));
  });

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppLocalizations>.value(value: localizations),
        ChangeNotifierProvider<AppSettings>.value(value: appSettings),
      ],
      child: Consumer2<AppLocalizations, AppSettings>(
        builder: (context, localizations, settings, child) {
          return MaterialApp(
            theme: ThemeData(useMaterial3: true),
            darkTheme: ThemeData(
              useMaterial3: true,
              brightness: Brightness.dark,
            ),
            themeMode: settings.themeMode,
            locale: localizations.locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const ApplicationShell(),
          );
        },
      ),
    ),
  );

  await tester.pumpAndSettle();
}

Finder _screen(Type type) {
  return find.byType(type, skipOffstage: false);
}

NavigationBar _navigationBar(WidgetTester tester) {
  return tester.widget<NavigationBar>(find.byType(NavigationBar));
}

Future<void> _selectDestination(
  WidgetTester tester,
  AppDestination destination,
) async {
  final destinations = find.byType(NavigationDestination);

  await tester.tap(destinations.at(destination.index));

  await tester.pumpAndSettle();
}

Future<void> _resizeViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;

  await tester.pumpAndSettle();
}

NavigationRail _navigationRail(WidgetTester tester) {
  return tester.widget<NavigationRail>(find.byType(NavigationRail));
}

AppSettings _appSettings(WidgetTester tester) {
  final context = tester.element(find.byType(ApplicationShell));

  return context.read<AppSettings>();
}

AppLocalizations _localizations(WidgetTester tester) {
  final context = tester.element(find.byType(ApplicationShell));

  return context.read<AppLocalizations>();
}

Future<void> _setRailPosition(
  WidgetTester tester,
  LandscapeNavigationPosition position,
) async {
  final settings = _appSettings(tester);

  await tester.runAsync(() async {
    await settings.setLandscapeNavigationPosition(position);
  });

  await tester.pumpAndSettle();
}

Future<void> _selectRailDestination(
  WidgetTester tester,
  AppDestination destination,
) async {
  final rail = _navigationRail(tester);

  final railDestination = rail.destinations[destination.index];

  final icon = rail.selectedIndex == destination.index
      ? railDestination.selectedIcon
      : railDestination.icon;

  final finder = find.byWidget(icon);

  expect(finder, findsOneWidget);

  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();

  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void _expectRailPosition(
  WidgetTester tester,
  LandscapeNavigationPosition position,
) {
  final railRect = tester.getRect(find.byType(NavigationRail));

  final contentRect = tester.getRect(find.byType(IndexedStack));

  switch (position) {
    case LandscapeNavigationPosition.left:
      expect(railRect.right, lessThanOrEqualTo(contentRect.left));

    case LandscapeNavigationPosition.right:
      expect(railRect.left, greaterThanOrEqualTo(contentRect.right));
  }
}

const _primaryScreenTypes = <AppDestination, Type>{
  AppDestination.planner: PlannerScreen,
  AppDestination.collection: CollectionScreen,
  AppDestination.history: HistoryScreen,
  AppDestination.statistics: StatisticsScreen,
};

Future<void> _initializeAllScreens(WidgetTester tester) async {
  for (final destination in AppDestination.values) {
    await _selectDestination(tester, destination);
  }
}

Map<Type, Element> _captureScreenElements(WidgetTester tester) {
  return {
    for (final type in _primaryScreenTypes.values)
      type: tester.element(_screen(type)),
  };
}

void _expectScreenElements(WidgetTester tester, Map<Type, Element> elements) {
  for (final entry in elements.entries) {
    expect(
      tester.element(_screen(entry.key)),
      same(entry.value),
      reason: '${entry.key} Element must be preserved',
    );
  }
}

void _expectSelectedDestination(
  WidgetTester tester,
  AppDestination destination,
) {
  final stack = tester.widget<IndexedStack>(find.byType(IndexedStack));

  expect(stack.index, destination.index);

  if (find.byType(NavigationBar).evaluate().isNotEmpty) {
    expect(_navigationBar(tester).selectedIndex, destination.index);
  } else {
    expect(_navigationRail(tester).selectedIndex, destination.index);
  }
}

Finder _settingsEntry() {
  return find.byKey(const ValueKey('settings-entry'));
}

Finder _settingsScreen() {
  return find.byType(SettingsScreen);
}

Finder _retainedShell() {
  return find.byType(ApplicationShell, skipOffstage: false);
}

Finder _retainedContentHost() {
  return find.descendant(
    of: _retainedShell(),
    matching: find.byType(IndexedStack, skipOffstage: false),
    skipOffstage: false,
  );
}

AppBar _settingsAppBar(WidgetTester tester) {
  return tester.widget<AppBar>(
    find.descendant(of: _settingsScreen(), matching: find.byType(AppBar)),
  );
}

Future<void> _openSettingsRoute(WidgetTester tester) async {
  final entry = _settingsEntry();

  expect(entry, findsOneWidget);

  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();

  expect(entry.hitTestable(), findsOneWidget);

  await tester.tap(entry);
  await tester.pumpAndSettle();

  expect(_settingsScreen(), findsOneWidget);
}

Future<void> _closeSettingsRoute(WidgetTester tester) async {
  final backButton = find.descendant(
    of: _settingsScreen(),
    matching: find.byType(BackButton),
  );

  expect(backButton, findsOneWidget);

  await tester.tap(backButton);
  await tester.pumpAndSettle();

  expect(_settingsScreen(), findsNothing);
  expect(find.byType(ApplicationShell), findsOneWidget);
}

void _expectSettingsTouchTarget(WidgetTester tester) {
  final entry = _settingsEntry();

  expect(entry, findsOneWidget);

  final size = tester.getSize(entry);

  expect(size.width, greaterThanOrEqualTo(48.0));
  expect(size.height, greaterThanOrEqualTo(48.0));
}

void _expectSettingsRailPlacement(
  WidgetTester tester,
  LandscapeNavigationPosition position,
) {
  expect(find.byType(NavigationBar), findsNothing);
  expect(find.byType(NavigationRail), findsOneWidget);
  expect(_settingsEntry(), findsOneWidget);

  expect(
    find.descendant(
      of: find.byType(NavigationRail),
      matching: _settingsEntry(),
    ),
    findsOneWidget,
  );

  expect(
    find.descendant(of: find.byType(AppBar), matching: _settingsEntry()),
    findsNothing,
  );

  final rail = _navigationRail(tester);

  expect(rail.leading, isNotNull);
  expect(rail.leadingAtTop, isFalse);
  expect(rail.scrollable, isTrue);
  expect(rail.destinations, hasLength(4));

  _expectRailPosition(tester, position);
  _expectSettingsTouchTarget(tester);
}

void _expectSettingsRouteActive(WidgetTester tester) {
  expect(_settingsScreen(), findsOneWidget);

  final context = tester.element(_settingsScreen());
  final route = ModalRoute.of(context);

  expect(route, isA<MaterialPageRoute<void>>());
  expect(route!.isCurrent, isTrue);
  expect(route.opaque, isTrue);

  expect(find.byType(ApplicationShell), findsNothing);
  expect(find.byType(NavigationBar), findsNothing);
  expect(find.byType(NavigationRail), findsNothing);

  expect(_retainedShell(), findsOneWidget);
  expect(_retainedContentHost(), findsOneWidget);

  expect(tester.takeException(), isNull);
}

List<MethodCall> _configureBackNavigationPlatform() {
  final exitCalls = <MethodCall>[];

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemNavigator.pop') {
      exitCalls.add(call);
    }

    return null;
  });

  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  return exitCalls;
}

Future<void> _dispatchBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Finder _exitDialog() {
  return find.byType(AlertDialog);
}

Finder _exitDialogAction(String label) {
  return find.descendant(
    of: _exitDialog(),
    matching: find.widgetWithText(TextButton, label),
  );
}

void _expectExitDialog(WidgetTester tester, {String languageCode = 'en'}) {
  final isVietnamese = languageCode == 'vi';

  expect(_exitDialog(), findsOneWidget);

  final dialog = tester.widget<AlertDialog>(_exitDialog());

  expect(
    (dialog.title as Text).data,
    isVietnamese ? 'Thoát My Look Planner?' : 'Exit My Look Planner?',
  );

  expect(
    (dialog.content as Text).data,
    isVietnamese
        ? 'Bạn có chắc chắn muốn thoát ứng dụng không?'
        : 'Are you sure you want to exit the app?',
  );

  expect(_exitDialogAction(isVietnamese ? 'Hủy' : 'Cancel'), findsOneWidget);

  expect(_exitDialogAction(isVietnamese ? 'Thoát' : 'Exit'), findsOneWidget);

  expect(tester.takeException(), isNull);
}

Future<void> _cancelExitDialog(
  WidgetTester tester, {
  String languageCode = 'en',
}) async {
  final cancelButton = _exitDialogAction(
    languageCode == 'vi' ? 'Hủy' : 'Cancel',
  );

  expect(cancelButton, findsOneWidget);

  await tester.tap(cancelButton);
  await tester.pumpAndSettle();

  expect(_exitDialog(), findsNothing);
}

void _expectNoExit(WidgetTester tester, List<MethodCall> exitCalls) {
  expect(exitCalls, isEmpty);
  expect(tester.takeException(), isNull);
}

void main() {
  group('ApplicationShell navigation state', () {
    testWidgets('NST-01: Cold Start defaults to Planner', (tester) async {
      await _pumpShell(tester);

      expect(
        _navigationBar(tester).selectedIndex,
        AppDestination.planner.index,
      );

      expect(_screen(PlannerScreen), findsOneWidget);
      expect(_screen(CollectionScreen), findsNothing);
      expect(_screen(HistoryScreen), findsNothing);
      expect(_screen(StatisticsScreen), findsNothing);

      expect(tester.takeException(), isNull);
    });

    testWidgets('NST-02: Navigation destinations and ordering', (tester) async {
      await _pumpShell(tester);

      final navigationBar = _navigationBar(tester);

      final destinations = navigationBar.destinations
          .cast<NavigationDestination>();

      expect(destinations, hasLength(4));

      expect(
        destinations.map((destination) => destination.label),
        orderedEquals(['Planner', 'Collection', 'History', 'Statistics']),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('NST-03: All destinations are selectable', (tester) async {
      await _pumpShell(tester);

      for (final destination in AppDestination.values) {
        await _selectDestination(tester, destination);

        expect(_navigationBar(tester).selectedIndex, destination.index);

        final stack = tester.widget<IndexedStack>(find.byType(IndexedStack));

        expect(stack.index, destination.index);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('NST-04: Lazy initialization on first access', (tester) async {
      await _pumpShell(tester);

      await _selectDestination(tester, AppDestination.statistics);

      expect(_screen(PlannerScreen), findsOneWidget);
      expect(_screen(StatisticsScreen), findsOneWidget);
      expect(_screen(CollectionScreen), findsNothing);
      expect(_screen(HistoryScreen), findsNothing);

      await _selectDestination(tester, AppDestination.history);

      expect(_screen(HistoryScreen), findsOneWidget);
      expect(_screen(CollectionScreen), findsNothing);

      await _selectDestination(tester, AppDestination.collection);

      expect(_screen(CollectionScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('NST-05: Initialized screens remain mounted', (tester) async {
      await _pumpShell(tester);

      for (final destination in AppDestination.values) {
        await _selectDestination(tester, destination);
      }

      await _selectDestination(tester, AppDestination.planner);

      expect(_screen(PlannerScreen), findsOneWidget);
      expect(_screen(CollectionScreen), findsOneWidget);
      expect(_screen(HistoryScreen), findsOneWidget);
      expect(_screen(StatisticsScreen), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('NST-06: Screen Element identity is preserved', (tester) async {
      await _pumpShell(tester);

      final plannerElement = tester.element(_screen(PlannerScreen));

      await _selectDestination(tester, AppDestination.collection);

      final collectionElement = tester.element(_screen(CollectionScreen));

      await _selectDestination(tester, AppDestination.history);

      await _selectDestination(tester, AppDestination.statistics);

      await _selectDestination(tester, AppDestination.planner);

      expect(tester.element(_screen(PlannerScreen)), same(plannerElement));

      await _selectDestination(tester, AppDestination.collection);

      expect(
        tester.element(_screen(CollectionScreen)),
        same(collectionElement),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('NST-07: Reselecting current destination preserves state', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _selectDestination(tester, AppDestination.collection);

      final shellState = tester.state(find.byType(ApplicationShell));

      final collectionElement = tester.element(_screen(CollectionScreen));

      await _selectDestination(tester, AppDestination.collection);

      expect(
        _navigationBar(tester).selectedIndex,
        AppDestination.collection.index,
      );

      expect(tester.state(find.byType(ApplicationShell)), same(shellState));

      expect(
        tester.element(_screen(CollectionScreen)),
        same(collectionElement),
      );

      expect(_screen(PlannerScreen), findsOneWidget);
      expect(_screen(HistoryScreen), findsNothing);
      expect(_screen(StatisticsScreen), findsNothing);

      expect(tester.takeException(), isNull);
    });

    testWidgets('NST-08: Hidden destinations have TickerMode disabled', (
      tester,
    ) async {
      await _pumpShell(tester);

      for (final destination in AppDestination.values) {
        await _selectDestination(tester, destination);
      }

      final screenTypes = <AppDestination, Type>{
        AppDestination.planner: PlannerScreen,
        AppDestination.collection: CollectionScreen,
        AppDestination.history: HistoryScreen,
        AppDestination.statistics: StatisticsScreen,
      };

      for (final selected in AppDestination.values) {
        await _selectDestination(tester, selected);

        for (final entry in screenTypes.entries) {
          final context = tester.element(_screen(entry.value));

          expect(
            TickerMode.valuesOf(context).enabled,
            entry.key == selected,
            reason:
                '${entry.key.name} while '
                '${selected.name} is selected',
          );
        }
      }

      expect(tester.takeException(), isNull);
    });
  });

  group('ApplicationShell adaptive navigation', () {
    testWidgets('ANT-01: Portrait displays NavigationBar', (tester) async {
      await _pumpShell(tester);

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);

      _expectSelectedDestination(tester, AppDestination.planner);

      expect(tester.takeException(), isNull);
    });

    testWidgets('ANT-02: Landscape displays default Right Rail', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(850, 393));

      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(NavigationRail), findsOneWidget);

      final rail = _navigationRail(tester);

      expect(rail.destinations, hasLength(4));
      expect(rail.labelType, NavigationRailLabelType.none);
      expect(rail.minWidth ?? 72.0, greaterThanOrEqualTo(48.0));

      final destinationTargets = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.byWidgetPredicate(
          (widget) => widget is InkResponse && widget is! InkWell,
        ),
      );

      expect(destinationTargets, findsNWidgets(4));

      for (var index = 0; index < 4; index++) {
        final targetSize = tester.getSize(destinationTargets.at(index));

        expect(targetSize.width, greaterThanOrEqualTo(48.0));

        expect(targetSize.height, greaterThanOrEqualTo(48.0));
      }
      expect(
        rail.destinations.map(
          (destination) => (destination.label as Text).data,
        ),
        orderedEquals(['Planner', 'Collection', 'History', 'Statistics']),
      );

      _expectRailPosition(tester, LandscapeNavigationPosition.right);

      _expectSelectedDestination(tester, AppDestination.planner);

      expect(tester.takeException(), isNull);
    });

    testWidgets('ANT-03: All Rail destinations are selectable', (tester) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(850, 393));

      for (final destination in AppDestination.values) {
        await _selectRailDestination(tester, destination);

        _expectSelectedDestination(tester, destination);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ANT-04: Runtime Rail Left/Right switching', (tester) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(850, 393));

      await _selectRailDestination(tester, AppDestination.collection);

      for (final position in [
        LandscapeNavigationPosition.left,
        LandscapeNavigationPosition.right,
        LandscapeNavigationPosition.left,
      ]) {
        await _setRailPosition(tester, position);

        expect(find.byType(NavigationRail), findsOneWidget);

        expect(find.byType(NavigationBar), findsNothing);

        _expectRailPosition(tester, position);

        _expectSelectedDestination(tester, AppDestination.collection);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ANT-05: Selected Destination survives rotation', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _selectDestination(tester, AppDestination.history);

      await _resizeViewport(tester, const Size(850, 393));

      _expectSelectedDestination(tester, AppDestination.history);

      await _selectRailDestination(tester, AppDestination.statistics);

      await _resizeViewport(tester, const Size(393, 850));

      _expectSelectedDestination(tester, AppDestination.statistics);

      expect(tester.takeException(), isNull);
    });

    testWidgets('ANT-06: Content Host and all Screen Elements '
        'survive layout transitions', (tester) async {
      await _pumpShell(tester);

      await _initializeAllScreens(tester);

      final shellState = tester.state(find.byType(ApplicationShell));

      final contentHost = tester.element(find.byType(IndexedStack));

      final screenElements = _captureScreenElements(tester);

      void verifyIdentity() {
        expect(tester.state(find.byType(ApplicationShell)), same(shellState));

        expect(tester.element(find.byType(IndexedStack)), same(contentHost));

        _expectScreenElements(tester, screenElements);

        _expectSelectedDestination(tester, AppDestination.statistics);

        expect(tester.takeException(), isNull);
      }

      await _resizeViewport(tester, const Size(850, 393));

      verifyIdentity();

      await _setRailPosition(tester, LandscapeNavigationPosition.left);

      verifyIdentity();

      await _setRailPosition(tester, LandscapeNavigationPosition.right);

      verifyIdentity();

      await _resizeViewport(tester, const Size(393, 850));

      verifyIdentity();

      await _resizeViewport(tester, const Size(850, 393));

      verifyIdentity();
    });

    testWidgets('ANT-07: Lazy Initialization survives layout transitions', (
      tester,
    ) async {
      await _pumpShell(tester);

      final plannerElement = tester.element(_screen(PlannerScreen));

      await _resizeViewport(tester, const Size(850, 393));

      expect(_screen(PlannerScreen), findsOneWidget);
      expect(_screen(CollectionScreen), findsNothing);
      expect(_screen(HistoryScreen), findsNothing);
      expect(_screen(StatisticsScreen), findsNothing);

      await _setRailPosition(tester, LandscapeNavigationPosition.left);

      expect(_screen(CollectionScreen), findsNothing);
      expect(_screen(HistoryScreen), findsNothing);
      expect(_screen(StatisticsScreen), findsNothing);

      await _selectRailDestination(tester, AppDestination.history);

      final historyElement = tester.element(_screen(HistoryScreen));

      await _resizeViewport(tester, const Size(393, 850));

      expect(tester.element(_screen(PlannerScreen)), same(plannerElement));

      expect(tester.element(_screen(HistoryScreen)), same(historyElement));

      expect(_screen(CollectionScreen), findsNothing);
      expect(_screen(StatisticsScreen), findsNothing);

      _expectSelectedDestination(tester, AppDestination.history);

      expect(tester.takeException(), isNull);
    });

    testWidgets('ANT-08: TickerMode remains correct after rotation', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _initializeAllScreens(tester);

      await _resizeViewport(tester, const Size(850, 393));

      for (final position in [
        LandscapeNavigationPosition.right,
        LandscapeNavigationPosition.left,
      ]) {
        await _setRailPosition(tester, position);

        for (final selected in AppDestination.values) {
          await _selectRailDestination(tester, selected);

          for (final entry in _primaryScreenTypes.entries) {
            final context = tester.element(_screen(entry.value));

            expect(
              TickerMode.valuesOf(context).enabled,
              entry.key == selected,
              reason:
                  '${entry.key.name} while '
                  '${selected.name} is selected '
                  'at ${position.name}',
            );
          }
        }
      }

      await _resizeViewport(tester, const Size(393, 850));

      for (final entry in _primaryScreenTypes.entries) {
        final context = tester.element(_screen(entry.value));

        expect(
          TickerMode.valuesOf(context).enabled,
          entry.key == AppDestination.statistics,
        );
      }

      expect(tester.takeException(), isNull);
    });

    testWidgets('ANT-09: Standard Landscape without overflow', (tester) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(850, 393));

      for (final position in LandscapeNavigationPosition.values) {
        await _setRailPosition(tester, position);

        final contentRect = tester.getRect(find.byType(IndexedStack));

        expect(contentRect.width, greaterThan(0));
        expect(contentRect.height, greaterThan(0));

        _expectRailPosition(tester, position);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ANT-10: Short Landscape without overflow', (tester) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(640, 240));

      for (final position in LandscapeNavigationPosition.values) {
        await _setRailPosition(tester, position);

        expect(find.byType(NavigationRail), findsOneWidget);

        expect(_navigationRail(tester).scrollable, isTrue);

        final contentRect = tester.getRect(find.byType(IndexedStack));

        expect(contentRect.width, greaterThan(0));
        expect(contentRect.height, greaterThan(0));

        _expectRailPosition(tester, position);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ANT-11: All destinations accessible through scrolling', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(640, 160));

      for (final position in LandscapeNavigationPosition.values) {
        await _setRailPosition(tester, position);

        final scrollableFinder = find.descendant(
          of: find.byType(NavigationRail),
          matching: find.byType(Scrollable),
        );

        expect(scrollableFinder, findsOneWidget);

        final scrollableState = tester.state<ScrollableState>(scrollableFinder);

        expect(scrollableState.position.maxScrollExtent, greaterThan(0));

        for (final destination in AppDestination.values) {
          await _selectRailDestination(tester, destination);

          _expectSelectedDestination(tester, destination);

          expect(tester.takeException(), isNull);
        }

        expect(scrollableState.position.pixels, greaterThan(0));

        await _selectRailDestination(tester, AppDestination.planner);

        _expectSelectedDestination(tester, AppDestination.planner);
      }

      expect(tester.takeException(), isNull);
    });

    testWidgets('ANT-12: SafeArea respects system insets', (tester) async {
      await _pumpShell(tester);

      tester.view.padding = const FakeViewPadding(
        left: 32,
        top: 24,
        right: 28,
        bottom: 20,
      );

      tester.view.viewPadding = const FakeViewPadding(
        left: 32,
        top: 24,
        right: 28,
        bottom: 20,
      );

      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);

      await _resizeViewport(tester, const Size(850, 393));

      for (final position in LandscapeNavigationPosition.values) {
        await _setRailPosition(tester, position);

        final railRect = tester.getRect(find.byType(NavigationRail));

        final contentRect = tester.getRect(find.byType(IndexedStack));

        for (final rect in [railRect, contentRect]) {
          expect(rect.left, greaterThanOrEqualTo(32));

          expect(rect.top, greaterThanOrEqualTo(24));

          expect(rect.right, lessThanOrEqualTo(850 - 28));

          expect(rect.bottom, lessThanOrEqualTo(393 - 20));
        }

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ANT-13: Position preference change in Portrait', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _initializeAllScreens(tester);

      final screenElements = _captureScreenElements(tester);

      final contentHost = tester.element(find.byType(IndexedStack));

      final navigationBarElement = tester.element(find.byType(NavigationBar));

      await _setRailPosition(tester, LandscapeNavigationPosition.left);

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);

      expect(
        tester.element(find.byType(NavigationBar)),
        same(navigationBarElement),
      );

      expect(tester.element(find.byType(IndexedStack)), same(contentHost));

      _expectScreenElements(tester, screenElements);

      _expectSelectedDestination(tester, AppDestination.statistics);

      await _resizeViewport(tester, const Size(850, 393));

      _expectRailPosition(tester, LandscapeNavigationPosition.left);

      _expectScreenElements(tester, screenElements);

      expect(tester.takeException(), isNull);
    });

    testWidgets('ANT-14: Theme change preserves Screen Elements', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _initializeAllScreens(tester);

      await _resizeViewport(tester, const Size(850, 393));

      final screenElements = _captureScreenElements(tester);

      final contentHost = tester.element(find.byType(IndexedStack));

      final shellState = tester.state(find.byType(ApplicationShell));

      final settings = _appSettings(tester);

      for (final mode in [ThemeMode.dark, ThemeMode.light]) {
        await tester.runAsync(() async {
          await settings.setThemeMode(mode);
        });

        await tester.pumpAndSettle();

        final context = tester.element(_screen(StatisticsScreen));

        expect(
          Theme.of(context).brightness,
          mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
        );

        expect(tester.state(find.byType(ApplicationShell)), same(shellState));

        expect(tester.element(find.byType(IndexedStack)), same(contentHost));

        _expectScreenElements(tester, screenElements);

        _expectSelectedDestination(tester, AppDestination.statistics);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ANT-15: Language change preserves Screen Elements', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _initializeAllScreens(tester);

      await _resizeViewport(tester, const Size(850, 393));

      final screenElements = _captureScreenElements(tester);

      final contentHost = tester.element(find.byType(IndexedStack));

      final shellState = tester.state(find.byType(ApplicationShell));

      final localizations = _localizations(tester);

      for (final languageCode in ['vi', 'en']) {
        await tester.runAsync(() async {
          await localizations.setLocale(Locale(languageCode));
        });

        await tester.pumpAndSettle();

        expect(localizations.currentLanguageCode, languageCode);

        final appBar = tester.widget<AppBar>(find.byType(AppBar));

        expect(
          (appBar.title as Text).data,
          languageCode == 'vi' ? 'Thống kê' : 'Statistics',
        );

        expect(tester.state(find.byType(ApplicationShell)), same(shellState));

        expect(tester.element(find.byType(IndexedStack)), same(contentHost));

        _expectScreenElements(tester, screenElements);

        _expectSelectedDestination(tester, AppDestination.statistics);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('ANT-16: Localized NavigationRail tooltips', (tester) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(850, 393));

      final localizations = _localizations(tester);

      for (final languageCode in ['en', 'vi', 'en']) {
        await tester.runAsync(() async {
          await localizations.setLocale(Locale(languageCode));
        });

        await tester.pumpAndSettle();

        final expectedLabels = languageCode == 'vi'
            ? ['Kế hoạch', 'Bộ sưu tập', 'Lịch sử', 'Thống kê']
            : ['Planner', 'Collection', 'History', 'Statistics'];

        final rail = _navigationRail(tester);

        expect(
          rail.destinations.map(
            (destination) => (destination.label as Text).data,
          ),
          orderedEquals(expectedLabels),
        );

        for (var index = 0; index < rail.destinations.length; index++) {
          final destination = rail.destinations[index];

          expect((destination.icon as Tooltip).message, expectedLabels[index]);

          expect(
            (destination.selectedIcon as Tooltip).message,
            expectedLabels[index],
          );
        }

        final tooltipFinder = find
            .descendant(
              of: find.byType(NavigationRail),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Tooltip && widget.message == expectedLabels.first,
              ),
            )
            .hitTestable();

        expect(tooltipFinder, findsOneWidget);

        await tester.longPress(tooltipFinder);
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text(expectedLabels.first).hitTestable(), findsWidgets);

        await tester.pump(const Duration(seconds: 3));

        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      }
    });
  });

  group('ApplicationShell settings route', () {
    testWidgets('SRT-01: Portrait Settings Entry placement and touch target', (
      tester,
    ) async {
      await _pumpShell(tester);

      expect(_settingsEntry(), findsOneWidget);

      expect(
        find.descendant(of: find.byType(AppBar), matching: _settingsEntry()),
        findsOneWidget,
      );

      expect(find.byType(NavigationRail), findsNothing);

      final button = tester.widget<IconButton>(_settingsEntry());

      expect(button.tooltip, 'Settings');
      expect((button.icon as Icon).icon, Icons.menu);

      _expectSettingsTouchTarget(tester);

      expect(_settingsEntry().hitTestable(), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-02: Settings Entry belongs to Right Rail leading', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(850, 393));

      _expectSettingsRailPlacement(tester, LandscapeNavigationPosition.right);

      await _openSettingsRoute(tester);

      _expectSettingsRouteActive(tester);

      await _closeSettingsRoute(tester);

      _expectRailPosition(tester, LandscapeNavigationPosition.right);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-03: Settings Entry belongs to Left Rail leading', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(850, 393));

      await _setRailPosition(tester, LandscapeNavigationPosition.left);

      _expectSettingsRailPlacement(tester, LandscapeNavigationPosition.left);

      await _openSettingsRoute(tester);

      _expectSettingsRouteActive(tester);

      await _closeSettingsRoute(tester);

      _expectRailPosition(tester, LandscapeNavigationPosition.left);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-04: Settings opens as a full-screen secondary route', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _openSettingsRoute(tester);

      _expectSettingsRouteActive(tester);

      expect(
        find.descendant(of: _settingsScreen(), matching: find.byType(Scaffold)),
        findsOneWidget,
      );

      expect((_settingsAppBar(tester).title as Text).data, 'Settings');

      expect(find.byType(BackButton), findsOneWidget);

      await _closeSettingsRoute(tester);

      _expectSelectedDestination(tester, AppDestination.planner);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-05: Native Back returns to the previous destination', (
      tester,
    ) async {
      await _pumpShell(tester);

      for (final destination in AppDestination.values) {
        await _selectDestination(tester, destination);

        await _openSettingsRoute(tester);

        _expectSettingsRouteActive(tester);

        await _closeSettingsRoute(tester);

        _expectSelectedDestination(tester, destination);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('SRT-06: Shell and initialized Screen Elements '
        'survive Settings route', (tester) async {
      await _pumpShell(tester);
      await _initializeAllScreens(tester);

      final shellState = tester.state(_retainedShell());

      final contentHost = tester.element(_retainedContentHost());

      final screenElements = _captureScreenElements(tester);

      await _openSettingsRoute(tester);

      _expectSettingsRouteActive(tester);

      expect(tester.state(_retainedShell()), same(shellState));

      expect(tester.element(_retainedContentHost()), same(contentHost));

      _expectScreenElements(tester, screenElements);

      await _closeSettingsRoute(tester);

      expect(tester.state(_retainedShell()), same(shellState));

      expect(tester.element(_retainedContentHost()), same(contentHost));

      _expectScreenElements(tester, screenElements);

      _expectSelectedDestination(tester, AppDestination.statistics);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-07: Settings does not initialize unused destinations', (
      tester,
    ) async {
      await _pumpShell(tester);

      final plannerElement = tester.element(_screen(PlannerScreen));

      void verifyLazyInitialization() {
        expect(tester.element(_screen(PlannerScreen)), same(plannerElement));

        expect(_screen(CollectionScreen), findsNothing);
        expect(_screen(HistoryScreen), findsNothing);
        expect(_screen(StatisticsScreen), findsNothing);
      }

      verifyLazyInitialization();

      await _openSettingsRoute(tester);

      verifyLazyInitialization();

      await _closeSettingsRoute(tester);

      verifyLazyInitialization();

      _expectSelectedDestination(tester, AppDestination.planner);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-08: Repeated Settings callbacks push only one route', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _selectDestination(tester, AppDestination.collection);

      final button = tester.widget<IconButton>(_settingsEntry());

      final callback = button.onPressed!;

      callback();
      callback();
      callback();

      await tester.pumpAndSettle();

      _expectSettingsRouteActive(tester);

      expect(find.byType(SettingsScreen, skipOffstage: false), findsOneWidget);

      await _closeSettingsRoute(tester);

      expect(find.byType(SettingsScreen, skipOffstage: false), findsNothing);

      _expectSelectedDestination(tester, AppDestination.collection);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-09: Settings can reopen after route completion', (
      tester,
    ) async {
      await _pumpShell(tester);

      for (var index = 0; index < 3; index++) {
        await _openSettingsRoute(tester);

        _expectSettingsRouteActive(tester);

        await _closeSettingsRoute(tester);

        expect(find.byType(SettingsScreen, skipOffstage: false), findsNothing);

        _expectSelectedDestination(tester, AppDestination.planner);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('SRT-10: Orientation changes preserve Settings route', (
      tester,
    ) async {
      await _pumpShell(tester);
      await _initializeAllScreens(tester);

      final shellState = tester.state(_retainedShell());

      final contentHost = tester.element(_retainedContentHost());

      final screenElements = _captureScreenElements(tester);

      await _openSettingsRoute(tester);

      final settingsElement = tester.element(_settingsScreen());

      final settingsRoute = ModalRoute.of(settingsElement);

      for (final size in [
        const Size(850, 393),
        const Size(393, 850),
        const Size(850, 393),
      ]) {
        await _resizeViewport(tester, size);

        _expectSettingsRouteActive(tester);

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(
          ModalRoute.of(tester.element(_settingsScreen())),
          same(settingsRoute),
        );

        expect(tester.state(_retainedShell()), same(shellState));

        expect(tester.element(_retainedContentHost()), same(contentHost));

        _expectScreenElements(tester, screenElements);
      }

      await _closeSettingsRoute(tester);

      _expectSettingsRailPlacement(tester, LandscapeNavigationPosition.right);

      _expectSelectedDestination(tester, AppDestination.statistics);

      _expectScreenElements(tester, screenElements);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-11: Rail position changes preserve Settings route', (
      tester,
    ) async {
      await _pumpShell(tester);
      await _initializeAllScreens(tester);

      await _resizeViewport(tester, const Size(850, 393));

      final settings = _appSettings(tester);
      final shellState = tester.state(_retainedShell());

      final contentHost = tester.element(_retainedContentHost());

      final screenElements = _captureScreenElements(tester);

      await _openSettingsRoute(tester);

      final settingsElement = tester.element(_settingsScreen());

      for (final position in [
        LandscapeNavigationPosition.left,
        LandscapeNavigationPosition.right,
        LandscapeNavigationPosition.left,
      ]) {
        await tester.runAsync(() async {
          await settings.setLandscapeNavigationPosition(position);
        });

        await tester.pumpAndSettle();

        _expectSettingsRouteActive(tester);

        expect(settings.landscapeNavigationPosition, position);

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(tester.state(_retainedShell()), same(shellState));

        expect(tester.element(_retainedContentHost()), same(contentHost));

        _expectScreenElements(tester, screenElements);
      }

      await _closeSettingsRoute(tester);

      _expectSettingsRailPlacement(tester, LandscapeNavigationPosition.left);

      _expectSelectedDestination(tester, AppDestination.statistics);

      _expectScreenElements(tester, screenElements);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-12: Theme changes preserve Settings route', (
      tester,
    ) async {
      await _pumpShell(tester);
      await _initializeAllScreens(tester);

      final settings = _appSettings(tester);
      final shellState = tester.state(_retainedShell());

      final contentHost = tester.element(_retainedContentHost());

      final screenElements = _captureScreenElements(tester);

      await _openSettingsRoute(tester);

      final settingsElement = tester.element(_settingsScreen());

      for (final mode in [ThemeMode.dark, ThemeMode.light, ThemeMode.dark]) {
        await tester.runAsync(() async {
          await settings.setThemeMode(mode);
        });

        await tester.pumpAndSettle();

        _expectSettingsRouteActive(tester);

        final context = tester.element(_settingsScreen());

        expect(context, same(settingsElement));

        expect(
          Theme.of(context).brightness,
          mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
        );

        expect(tester.state(_retainedShell()), same(shellState));

        expect(tester.element(_retainedContentHost()), same(contentHost));

        _expectScreenElements(tester, screenElements);
      }

      await _closeSettingsRoute(tester);

      expect(
        Theme.of(tester.element(find.byType(ApplicationShell))).brightness,
        Brightness.dark,
      );

      _expectSelectedDestination(tester, AppDestination.statistics);

      _expectScreenElements(tester, screenElements);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-13: Language changes preserve Settings route', (
      tester,
    ) async {
      await _pumpShell(tester);
      await _initializeAllScreens(tester);

      final localizations = _localizations(tester);
      final shellState = tester.state(_retainedShell());

      final contentHost = tester.element(_retainedContentHost());

      final screenElements = _captureScreenElements(tester);

      await _openSettingsRoute(tester);

      final settingsElement = tester.element(_settingsScreen());

      for (final languageCode in ['vi', 'en', 'vi']) {
        await tester.runAsync(() async {
          await localizations.setLocale(Locale(languageCode));
        });

        await tester.pumpAndSettle();

        _expectSettingsRouteActive(tester);

        expect(localizations.currentLanguageCode, languageCode);

        expect(
          (_settingsAppBar(tester).title as Text).data,
          languageCode == 'vi' ? 'Cài đặt' : 'Settings',
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(tester.state(_retainedShell()), same(shellState));

        expect(tester.element(_retainedContentHost()), same(contentHost));

        _expectScreenElements(tester, screenElements);
      }

      await _closeSettingsRoute(tester);

      final appBar = tester.widget<AppBar>(find.byType(AppBar));

      expect((appBar.title as Text).data, 'Thống kê');

      _expectSelectedDestination(tester, AppDestination.statistics);

      _expectScreenElements(tester, screenElements);

      expect(tester.takeException(), isNull);
    });

    testWidgets('SRT-14: Settings Entry tooltip is localized '
        'across navigation presentations', (tester) async {
      await _pumpShell(tester);

      final localizations = _localizations(tester);

      for (final languageCode in ['en', 'vi', 'en']) {
        await tester.runAsync(() async {
          await localizations.setLocale(Locale(languageCode));
        });

        await tester.pumpAndSettle();

        final expectedTooltip = languageCode == 'vi' ? 'Cài đặt' : 'Settings';

        void verifyTooltip() {
          expect(_settingsEntry(), findsOneWidget);

          final button = tester.widget<IconButton>(_settingsEntry());

          expect(button.tooltip, expectedTooltip);

          _expectSettingsTouchTarget(tester);
        }

        await _resizeViewport(tester, const Size(393, 850));

        verifyTooltip();

        await _resizeViewport(tester, const Size(850, 393));

        for (final position in LandscapeNavigationPosition.values) {
          await _setRailPosition(tester, position);

          verifyTooltip();

          _expectSettingsRailPlacement(tester, position);
        }

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('SRT-15: Settings remains accessible in Short Landscape', (
      tester,
    ) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(640, 240));

      for (final position in LandscapeNavigationPosition.values) {
        await _setRailPosition(tester, position);

        _expectSettingsRailPlacement(tester, position);

        final contentRect = tester.getRect(find.byType(IndexedStack));

        expect(contentRect.width, greaterThan(0));
        expect(contentRect.height, greaterThan(0));

        await _selectRailDestination(tester, AppDestination.statistics);

        await _openSettingsRoute(tester);

        _expectSettingsRouteActive(tester);

        await _closeSettingsRoute(tester);

        _expectSelectedDestination(tester, AppDestination.statistics);

        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('SRT-16: All five Rail actions remain accessible '
        'in Extreme Short Landscape', (tester) async {
      await _pumpShell(tester);

      await _resizeViewport(tester, const Size(640, 160));

      for (final position in LandscapeNavigationPosition.values) {
        await _setRailPosition(tester, position);

        _expectSettingsRailPlacement(tester, position);

        final scrollableFinder = find.descendant(
          of: find.byType(NavigationRail),
          matching: find.byType(Scrollable),
        );

        expect(scrollableFinder, findsOneWidget);

        final scrollableState = tester.state<ScrollableState>(scrollableFinder);

        expect(scrollableState.position.maxScrollExtent, greaterThan(0));

        expect(
          find.descendant(of: scrollableFinder, matching: _settingsEntry()),
          findsOneWidget,
        );

        await tester.ensureVisible(_settingsEntry());
        await tester.pumpAndSettle();

        final leadingScrollOffset = scrollableState.position.pixels;

        for (final destination in AppDestination.values) {
          await _selectRailDestination(tester, destination);

          _expectSelectedDestination(tester, destination);

          expect(tester.takeException(), isNull);
        }

        expect(
          scrollableState.position.pixels,
          greaterThan(leadingScrollOffset),
        );

        await tester.ensureVisible(_settingsEntry());
        await tester.pumpAndSettle();

        expect(_settingsEntry().hitTestable(), findsOneWidget);

        expect(
          scrollableState.position.pixels,
          closeTo(leadingScrollOffset, 0.1),
        );

        await _openSettingsRoute(tester);

        _expectSettingsRouteActive(tester);

        await _closeSettingsRoute(tester);

        _expectSelectedDestination(tester, AppDestination.statistics);

        expect(tester.takeException(), isNull);
      }
    });
  });

  group('ApplicationShell back navigation', () {
    testWidgets('BNT-01: Android PopScope blocks automatic root pop', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      final popScopeFinder = find.descendant(
        of: find.byType(ApplicationShell),
        matching: find.byType(PopScope<Object?>),
      );

      expect(popScopeFinder, findsOneWidget);

      final popScope = tester.widget<PopScope<Object?>>(popScopeFinder);

      expect(popScope.canPop, isFalse);
      expect(popScope.onPopInvokedWithResult, isNotNull);

      _expectSelectedDestination(tester, AppDestination.planner);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-02: Back from Collection returns to Planner', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      await _selectDestination(tester, AppDestination.collection);

      await _dispatchBack(tester);

      _expectSelectedDestination(tester, AppDestination.planner);

      expect(_exitDialog(), findsNothing);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-03: Back from History returns to Planner', (tester) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      await _selectDestination(tester, AppDestination.history);

      await _dispatchBack(tester);

      _expectSelectedDestination(tester, AppDestination.planner);

      expect(_exitDialog(), findsNothing);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-04: Back from Statistics returns to Planner', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      await _selectDestination(tester, AppDestination.statistics);

      await _dispatchBack(tester);

      _expectSelectedDestination(tester, AppDestination.planner);

      expect(_exitDialog(), findsNothing);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-05: Back does not traverse primary navigation history', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      await _initializeAllScreens(tester);

      _expectSelectedDestination(tester, AppDestination.statistics);

      await _dispatchBack(tester);

      _expectSelectedDestination(tester, AppDestination.planner);

      expect(_exitDialog(), findsNothing);

      await _dispatchBack(tester);

      _expectExitDialog(tester);

      await _cancelExitDialog(tester);

      _expectSelectedDestination(tester, AppDestination.planner);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets(
      'BNT-06: Back preserves Shell and initialized Screen Elements',
      (tester) async {
        final exitCalls = _configureBackNavigationPlatform();

        await _pumpShell(tester);

        await _initializeAllScreens(tester);

        final shellState = tester.state(_retainedShell());

        final contentHost = tester.element(_retainedContentHost());

        final screenElements = _captureScreenElements(tester);

        for (final destination in [
          AppDestination.collection,
          AppDestination.history,
          AppDestination.statistics,
        ]) {
          await _selectDestination(tester, destination);

          await _dispatchBack(tester);

          _expectSelectedDestination(tester, AppDestination.planner);

          expect(tester.state(_retainedShell()), same(shellState));

          expect(tester.element(_retainedContentHost()), same(contentHost));

          _expectScreenElements(tester, screenElements);

          expect(_exitDialog(), findsNothing);

          for (final entry in _primaryScreenTypes.entries) {
            final context = tester.element(_screen(entry.value));

            expect(
              TickerMode.valuesOf(context).enabled,
              entry.key == AppDestination.planner,
            );
          }

          _expectNoExit(tester, exitCalls);
        }
      },
    );

    testWidgets(
      'BNT-07: Android Back closes Settings before primary navigation',
      (tester) async {
        final exitCalls = _configureBackNavigationPlatform();

        await _pumpShell(tester);

        for (final destination in AppDestination.values) {
          await _selectDestination(tester, destination);

          await _openSettingsRoute(tester);

          _expectSettingsRouteActive(tester);

          await _dispatchBack(tester);

          expect(_settingsScreen(), findsNothing);
          expect(_exitDialog(), findsNothing);

          _expectSelectedDestination(tester, destination);

          _expectNoExit(tester, exitCalls);
        }
      },
    );

    testWidgets('BNT-08: Back from Planner opens Exit Confirmation', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      await _dispatchBack(tester);

      _expectExitDialog(tester);

      expect(_retainedShell(), findsOneWidget);
      expect(_retainedContentHost(), findsOneWidget);

      _expectNoExit(tester, exitCalls);

      await _cancelExitDialog(tester);

      _expectSelectedDestination(tester, AppDestination.planner);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-09: Cancel keeps Planner without exiting', (tester) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      final plannerElement = tester.element(_screen(PlannerScreen));

      await _dispatchBack(tester);

      _expectExitDialog(tester);

      await _cancelExitDialog(tester);

      _expectSelectedDestination(tester, AppDestination.planner);

      expect(tester.element(_screen(PlannerScreen)), same(plannerElement));

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-10: Barrier dismissal does not exit', (tester) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      await _dispatchBack(tester);

      _expectExitDialog(tester);

      final dialogSurface = find.descendant(
        of: _exitDialog(),
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      );

      expect(dialogSurface, findsOneWidget);

      final dialogRect = tester.getRect(dialogSurface);

      const outsidePoint = Offset(10, 10);

      expect(dialogRect.contains(outsidePoint), isFalse);

      await tester.tapAt(outsidePoint);
      await tester.pumpAndSettle();

      expect(_exitDialog(), findsNothing);

      _expectSelectedDestination(tester, AppDestination.planner);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-11: Android Back dismisses Exit Confirmation', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      await _dispatchBack(tester);

      _expectExitDialog(tester);

      await _dispatchBack(tester);

      expect(_exitDialog(), findsNothing);

      _expectSelectedDestination(tester, AppDestination.planner);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets(
      'BNT-12: Explicit Exit requests SystemNavigator.pop exactly once',
      (tester) async {
        final exitCalls = _configureBackNavigationPlatform();

        await _pumpShell(tester);

        await _dispatchBack(tester);

        _expectExitDialog(tester);

        expect(exitCalls, isEmpty);

        await tester.tap(_exitDialogAction('Exit'));

        await tester.pumpAndSettle();

        expect(_exitDialog(), findsNothing);

        expect(exitCalls, hasLength(1));

        expect(exitCalls.single.method, 'SystemNavigator.pop');

        await tester.pump(const Duration(seconds: 1));

        expect(exitCalls, hasLength(1));

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('BNT-13: Reentrant Back callbacks do not stack Exit Dialogs', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      final popScope = tester.widget<PopScope<Object?>>(
        find.descendant(
          of: find.byType(ApplicationShell),
          matching: find.byType(PopScope<Object?>),
        ),
      );

      final callback = popScope.onPopInvokedWithResult!;

      callback(false, null);
      callback(false, null);
      callback(false, null);

      await tester.pumpAndSettle();

      _expectExitDialog(tester);

      expect(find.byType(AlertDialog, skipOffstage: false), findsOneWidget);

      _expectNoExit(tester, exitCalls);

      await _cancelExitDialog(tester);

      expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);

      _expectSelectedDestination(tester, AppDestination.planner);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-14: Exit Confirmation can reopen after dismissal', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      for (var index = 0; index < 3; index++) {
        await _dispatchBack(tester);

        _expectExitDialog(tester);

        if (index.isEven) {
          await _cancelExitDialog(tester);
        } else {
          await _dispatchBack(tester);
        }

        expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);

        _expectSelectedDestination(tester, AppDestination.planner);

        _expectNoExit(tester, exitCalls);
      }
    });

    testWidgets('BNT-15: Exit Confirmation supports EN and VI', (tester) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      final localizations = _localizations(tester);

      for (final languageCode in ['en', 'vi', 'en']) {
        await tester.runAsync(() async {
          await localizations.setLocale(Locale(languageCode));
        });

        await tester.pumpAndSettle();

        await _dispatchBack(tester);

        _expectExitDialog(tester, languageCode: languageCode);

        await _cancelExitDialog(tester, languageCode: languageCode);

        _expectSelectedDestination(tester, AppDestination.planner);

        _expectNoExit(tester, exitCalls);
      }

      // Verify runtime language changes while the dialog is open.
      await _dispatchBack(tester);

      _expectExitDialog(tester);

      final dialogElement = tester.element(_exitDialog());

      await tester.runAsync(() async {
        await localizations.setLocale(const Locale('vi'));
      });

      await tester.pumpAndSettle();

      _expectExitDialog(tester, languageCode: 'vi');

      expect(tester.element(_exitDialog()), same(dialogElement));

      await _cancelExitDialog(tester, languageCode: 'vi');

      _expectSelectedDestination(tester, AppDestination.planner);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-16: Back Navigation works with both Landscape Rails', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      await _initializeAllScreens(tester);

      final screenElements = _captureScreenElements(tester);

      final shellState = tester.state(_retainedShell());

      final contentHost = tester.element(_retainedContentHost());

      await _resizeViewport(tester, const Size(850, 393));

      for (final position in LandscapeNavigationPosition.values) {
        await _setRailPosition(tester, position);

        for (final destination in [
          AppDestination.collection,
          AppDestination.history,
          AppDestination.statistics,
        ]) {
          await _selectRailDestination(tester, destination);

          await _dispatchBack(tester);

          _expectSelectedDestination(tester, AppDestination.planner);

          _expectRailPosition(tester, position);

          expect(_exitDialog(), findsNothing);

          _expectNoExit(tester, exitCalls);
        }

        await _selectRailDestination(tester, AppDestination.statistics);

        await _openSettingsRoute(tester);

        await _dispatchBack(tester);

        expect(_settingsScreen(), findsNothing);

        _expectSelectedDestination(tester, AppDestination.statistics);

        await _dispatchBack(tester);

        _expectSelectedDestination(tester, AppDestination.planner);

        await _dispatchBack(tester);

        _expectExitDialog(tester);

        await _cancelExitDialog(tester);

        _expectSelectedDestination(tester, AppDestination.planner);

        _expectRailPosition(tester, position);

        expect(tester.state(_retainedShell()), same(shellState));

        expect(tester.element(_retainedContentHost()), same(contentHost));

        _expectScreenElements(tester, screenElements);

        _expectNoExit(tester, exitCalls);
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('BNT-17: iOS does not activate custom Android exit handling', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      final popScopeFinder = find.descendant(
        of: find.byType(ApplicationShell),
        matching: find.byType(PopScope<Object?>),
      );

      expect(popScopeFinder, findsOneWidget);

      final popScope = tester.widget<PopScope<Object?>>(popScopeFinder);

      expect(popScope.canPop, isTrue);

      for (final destination in [
        AppDestination.planner,
        AppDestination.statistics,
      ]) {
        await _selectDestination(tester, destination);

        final currentPopScope = tester.widget<PopScope<Object?>>(
          popScopeFinder,
        );

        currentPopScope.onPopInvokedWithResult!(false, null);

        await tester.pumpAndSettle();

        expect(_exitDialog(), findsNothing);

        _expectSelectedDestination(tester, destination);

        _expectNoExit(tester, exitCalls);
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

    testWidgets('BNT-18: iOS Settings supports native AppBar Back', (
      tester,
    ) async {
      final exitCalls = _configureBackNavigationPlatform();

      await _pumpShell(tester);

      await _initializeAllScreens(tester);

      final shellState = tester.state(_retainedShell());

      final contentHost = tester.element(_retainedContentHost());

      final screenElements = _captureScreenElements(tester);

      await _openSettingsRoute(tester);

      _expectSettingsRouteActive(tester);

      await _closeSettingsRoute(tester);

      _expectSelectedDestination(tester, AppDestination.statistics);

      expect(tester.state(_retainedShell()), same(shellState));

      expect(tester.element(_retainedContentHost()), same(contentHost));

      _expectScreenElements(tester, screenElements);

      expect(_exitDialog(), findsNothing);

      _expectNoExit(tester, exitCalls);
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  });
}
