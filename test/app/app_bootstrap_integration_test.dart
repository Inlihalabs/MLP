import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/app/app.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/collection_repository.dart';
import 'package:my_look_planner/data/repositories/group_configuration_repository.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/data/repositories/planning_repository.dart';
import 'package:my_look_planner/localization/app_localizations.dart';
import 'package:my_look_planner/models/system_group.dart';
import 'package:my_look_planner/app/application_shell.dart';
import 'package:my_look_planner/screens/startup_error_screen.dart';
import 'package:my_look_planner/settings/app_settings.dart';
import 'package:my_look_planner/settings/group_configuration_state.dart';
import 'package:my_look_planner/settings/landscape_navigation_position.dart';
import 'package:my_look_planner/settings/settings_metadata_keys.dart';

import 'package:my_look_planner/app/app_destination.dart';
import 'package:my_look_planner/screens/collection_screen.dart';
import 'package:my_look_planner/screens/history_screen.dart';
import 'package:my_look_planner/screens/planner_screen.dart';
import 'package:my_look_planner/screens/settings_screen.dart';
import 'package:my_look_planner/screens/statistics_screen.dart';

import '../helpers/bootstrap_test_helper.dart';
import '../helpers/group_snapshot_failure_database.dart';

import 'package:flutter/services.dart';

import '../helpers/bootstrap_lifecycle_database.dart';

void main() {
  late Directory tempDirectory;
  late String databasePath;

  BootstrapTestDatabase? managedDatabase;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_bootstrap_integration_',
    );

    databasePath = p.join(tempDirectory.path, 'mlp.db');

    managedDatabase = null;
  });

  tearDown(() async {
    try {
      await managedDatabase?.close();
    } finally {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    }
  });

  // --------------------------------------------------
  // Test helpers
  // --------------------------------------------------

  Future<BootstrapTestDatabase> pumpBootstrap(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
  }) async {
    final database = BootstrapTestDatabase(databasePath: databasePath);

    managedDatabase = database;

    await pumpTestBootstrap(tester, database, locale: locale);

    return database;
  }

  Future<void> seedDatabase(
    WidgetTester tester,
    Future<void> Function(Database db) seed,
  ) async {
    await tester.runAsync(() async {
      final database = AppDatabase(
        factory: databaseFactoryFfi,
        databasePath: databasePath,
        schemaVersion: DatabaseSchema.version,
        onCreate: DatabaseSchema.create,
      );

      try {
        await database.open();

        await seed(database.database);
      } finally {
        await database.close();
      }
    });
  }

  Future<void> seedMetadata(Database db, Map<String, String> values) async {
    for (final entry in values.entries) {
      await db.insert(DatabaseSchema.metadataTable, {
        'key': entry.key,
        'value': entry.value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  void expectReady(BootstrapTestDatabase database) {
    expect(database.isOpen, isTrue);

    expect(find.byType(MyLookPlannerApp), findsOneWidget);

    expect(find.byType(ApplicationShell), findsOneWidget);

    expect(find.byType(StartupErrorScreen), findsNothing);

    expect(find.byType(CircularProgressIndicator), findsNothing);
  }

  void expectFailed(BootstrapTestDatabase database) {
    expect(database.isOpen, isTrue);

    expect(find.byType(StartupErrorScreen), findsOneWidget);

    expect(find.byType(MyLookPlannerApp), findsNothing);

    expect(find.byType(ApplicationShell), findsNothing);

    expect(find.byType(CircularProgressIndicator), findsNothing);
  }

  void expectNoPublishedDependencies(WidgetTester tester) {
    final context = tester.element(find.byType(StartupErrorScreen));

    void expectUnavailable<T>() {
      expect(
        () => context.read<T>(),
        throwsA(isA<ProviderNotFoundException>()),
      );
    }

    expectUnavailable<AppDatabase>();
    expectUnavailable<MetadataRepository>();
    expectUnavailable<GroupConfigurationRepository>();
    expectUnavailable<CollectionRepository>();
    expectUnavailable<PlanningRepository>();
    expectUnavailable<AppLocalizations>();
    expectUnavailable<AppSettings>();
    expectUnavailable<GroupConfigurationState>();
  }

  Future<void> installMetadataFailureTrigger(
    Database db,
    String metadataKey,
  ) async {
    await db.execute('''
      CREATE TRIGGER test_metadata_write_failure
      BEFORE INSERT ON ${DatabaseSchema.metadataTable}
      WHEN NEW.key = '$metadataKey'
      BEGIN
        SELECT RAISE(
          ABORT,
          'Simulated metadata persistence failure'
        );
      END
      ''');
  }

  Future<void> removeMetadataFailureTrigger(Database db) async {
    await db.execute('DROP TRIGGER test_metadata_write_failure');
  }

  Future<Map<String, String>> readMetadata(Database db) async {
    final rows = await db.query(DatabaseSchema.metadataTable);

    return {
      for (final row in rows) row['key'] as String: row['value'] as String,
    };
  }

  BuildContext applicationContext(WidgetTester tester) {
    return tester.element(find.byType(ApplicationShell));
  }

  Future<void> disposeBootstrap(
    WidgetTester tester,
    BootstrapTestDatabase database,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());

    await tester.pump();

    await tester.runAsync(() async {
      await database.close();
    });
  }

  Future<void> waitForLifecycleCondition(
    WidgetTester tester,
    bool Function() condition, {
    required String description,
  }) async {
    final stopwatch = Stopwatch()..start();

    while (stopwatch.elapsed < const Duration(seconds: 10)) {
      await tester.pump(const Duration(milliseconds: 20));

      if (condition()) {
        return;
      }

      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
    }

    fail('Lifecycle condition timed out: $description');
  }

  void expectApplicationNotPublished() {
    expect(find.byType(MyLookPlannerApp), findsNothing);

    expect(find.byType(ApplicationShell), findsNothing);

    expect(find.byType(StartupErrorScreen), findsNothing);
  }

  List<Object> captureDependencyInstances(BuildContext context) {
    return [
      context.read<AppDatabase>(),
      context.read<MetadataRepository>(),
      context.read<GroupConfigurationRepository>(),
      context.read<CollectionRepository>(),
      context.read<PlanningRepository>(),
      context.read<AppLocalizations>(),
      context.read<AppSettings>(),
      context.read<GroupConfigurationState>(),
    ];
  }

  void expectSameDependencyInstances(
    BuildContext context,
    List<Object> originalInstances,
  ) {
    final currentInstances = captureDependencyInstances(context);

    expect(currentInstances.length, 8);

    expect(originalInstances.length, 8);

    for (var index = 0; index < 8; index++) {
      expect(
        currentInstances[index],
        same(originalInstances[index]),
        reason: 'Dependency identity changed at index $index',
      );
    }
  }

  void expectNewDependencyInstances(
    BuildContext context,
    List<Object> previousInstances,
  ) {
    final currentInstances = captureDependencyInstances(context);

    expect(currentInstances.length, 8);
    expect(previousInstances.length, 8);

    for (var index = 0; index < 8; index++) {
      expect(
        currentInstances[index],
        isNot(same(previousInstances[index])),
        reason: 'Dependency was reused at index $index',
      );
    }
  }

  // --------------------------------------------------
  // Production shell integration helpers
  // --------------------------------------------------

  const primaryScreenTypes = <AppDestination, Type>{
    AppDestination.planner: PlannerScreen,
    AppDestination.collection: CollectionScreen,
    AppDestination.history: HistoryScreen,
    AppDestination.statistics: StatisticsScreen,
  };

  Finder productionShell() {
    return find.byType(ApplicationShell, skipOffstage: false);
  }

  Finder productionContentHost() {
    return find.descendant(
      of: productionShell(),
      matching: find.byType(IndexedStack, skipOffstage: false),
      skipOffstage: false,
    );
  }

  Finder productionScreen(AppDestination destination) {
    return find.byType(primaryScreenTypes[destination]!, skipOffstage: false);
  }

  void configureProductionViewport(WidgetTester tester) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(393, 850);

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<BootstrapTestDatabase> startProductionShell(
    WidgetTester tester,
  ) async {
    configureProductionViewport(tester);

    final database = await pumpBootstrap(tester);

    await executeBootstrapAttempt(tester, database);

    await tester.pumpAndSettle();

    expectReady(database);

    return database;
  }

  Future<void> resizeProductionViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;

    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  }

  void expectProductionDestination(
    WidgetTester tester,
    AppDestination destination,
  ) {
    final host = tester.widget<IndexedStack>(productionContentHost());

    expect(host.index, destination.index);

    final bar = find.byType(NavigationBar);
    final rail = find.byType(NavigationRail);

    if (bar.evaluate().isNotEmpty) {
      expect(bar, findsOneWidget);
      expect(rail, findsNothing);

      expect(
        tester.widget<NavigationBar>(bar).selectedIndex,
        destination.index,
      );
    } else {
      expect(rail, findsOneWidget);

      expect(
        tester.widget<NavigationRail>(rail).selectedIndex,
        destination.index,
      );
    }

    expect(productionScreen(destination), findsOneWidget);
  }

  Future<void> selectProductionDestination(
    WidgetTester tester,
    AppDestination destination,
  ) async {
    final bar = find.byType(NavigationBar);

    if (bar.evaluate().isNotEmpty) {
      await tester.tap(
        find.byType(NavigationDestination).at(destination.index),
      );
    } else {
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));

      final item = rail.destinations[destination.index];

      final target = find.byWidget(
        rail.selectedIndex == destination.index ? item.selectedIcon : item.icon,
      );

      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
    }

    await tester.pumpAndSettle();

    expectProductionDestination(tester, destination);

    expect(tester.takeException(), isNull);
  }

  Future<void> initializeProductionScreens(WidgetTester tester) async {
    for (final destination in AppDestination.values) {
      await selectProductionDestination(tester, destination);
    }
  }

  Map<AppDestination, Element> captureProductionScreens(WidgetTester tester) {
    return {
      for (final destination in AppDestination.values)
        if (productionScreen(destination).evaluate().isNotEmpty)
          destination: tester.element(productionScreen(destination)),
    };
  }

  void expectSameProductionScreens(
    WidgetTester tester,
    Map<AppDestination, Element> originalScreens,
  ) {
    for (final entry in originalScreens.entries) {
      expect(
        tester.element(productionScreen(entry.key)),
        same(entry.value),
        reason: 'Screen identity changed: ${entry.key.name}',
      );
    }
  }

  void expectProductionIdentity(
    WidgetTester tester,
    BootstrapTestDatabase database, {
    required List<Object> dependencies,
    required Object connection,
    required State shellState,
    required Element contentHost,
    required Map<AppDestination, Element> screens,
  }) {
    expect(tester.state(productionShell()), same(shellState));

    expect(tester.element(productionContentHost()), same(contentHost));

    expectSameProductionScreens(tester, screens);

    expectSameDependencyInstances(
      tester.element(productionShell()),
      dependencies,
    );

    expect(database.database, same(connection));

    expect(database.isOpen, isTrue);
    expect(database.openCalls, 1);
    expect(database.openInvocations, 1);

    expect(tester.takeException(), isNull);
  }

  void expectProductionRailPosition(
    WidgetTester tester,
    LandscapeNavigationPosition position,
  ) {
    final rail = find.byType(NavigationRail);

    expect(rail, findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    final railRect = tester.getRect(rail);
    final contentRect = tester.getRect(productionContentHost());

    if (position == LandscapeNavigationPosition.left) {
      expect(railRect.right, lessThanOrEqualTo(contentRect.left));
    } else {
      expect(railRect.left, greaterThanOrEqualTo(contentRect.right));
    }
  }

  Future<void> openProductionSettings(WidgetTester tester) async {
    final entry = find.byKey(const ValueKey('settings-entry'));

    expect(entry, findsOneWidget);

    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry.hitTestable());
    await tester.pumpAndSettle();

    expect(find.byType(SettingsScreen), findsOneWidget);

    expect(find.byType(ApplicationShell), findsNothing);
    expect(productionShell(), findsOneWidget);

    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationRail), findsNothing);

    expect(tester.takeException(), isNull);
  }

  Future<void> closeProductionSettings(WidgetTester tester) async {
    await tester.tap(find.byType(BackButton));

    await tester.pumpAndSettle();

    expect(find.byType(SettingsScreen, skipOffstage: false), findsNothing);

    expect(find.byType(ApplicationShell), findsOneWidget);

    expect(tester.takeException(), isNull);
  }

  // --------------------------------------------------
  // Production Settings UI integration helpers
  // --------------------------------------------------

  Finder productionSettingsScreen() {
    return find.byType(SettingsScreen);
  }

  Finder productionSettingsPreference(String key) {
    return find.descendant(
      of: productionSettingsScreen(),
      matching: find.byKey(ValueKey(key)),
    );
  }

  Finder productionAppearanceControl() {
    return productionSettingsPreference('settings-appearance-control');
  }

  Finder productionLanguageTile() {
    return productionSettingsPreference('settings-language');
  }

  Finder productionNavigationOption(LandscapeNavigationPosition position) {
    return productionSettingsPreference(
      'settings-landscape-option-${position.name}',
    );
  }

  Future<void> ensureProductionPreferenceVisible(
    WidgetTester tester,
    Finder target, {
    required double scrollDelta,
  }) async {
    final settingsList = find.descendant(
      of: productionSettingsScreen(),
      matching: find.byType(ListView),
    );

    final scrollable = find.descendant(
      of: settingsList,
      matching: find.byType(Scrollable),
    );

    await tester.scrollUntilVisible(
      target,
      scrollDelta,
      scrollable: scrollable,
    );

    await tester.ensureVisible(target);
    await tester.pumpAndSettle();

    expect(target, findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  Future<void> waitForProductionPreferenceCommit(
    WidgetTester tester,
    bool Function() condition, {
    required String description,
  }) async {
    await waitForLifecycleCondition(
      tester,
      condition,
      description: description,
    );

    await tester.pumpAndSettle();

    expect(condition(), isTrue);
    expect(productionSettingsScreen(), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  }

  Future<void> selectProductionAppearance(
    WidgetTester tester,
    ThemeMode mode,
  ) async {
    final settings = tester
        .element(productionSettingsScreen())
        .read<AppSettings>();

    await ensureProductionPreferenceVisible(
      tester,
      productionAppearanceControl(),
      scrollDelta: -100,
    );

    final icon = switch (mode) {
      ThemeMode.light => Icons.light_mode_outlined,
      ThemeMode.dark => Icons.dark_mode_outlined,
      ThemeMode.system => Icons.smartphone_outlined,
    };

    final option = find.descendant(
      of: productionAppearanceControl(),
      matching: find.byIcon(icon),
    );

    expect(option, findsOneWidget);

    await tester.tap(option.hitTestable());
    await tester.pumpAndSettle();

    await waitForProductionPreferenceCommit(tester, () {
      final control = tester.widget<SegmentedButton<ThemeMode>>(
        productionAppearanceControl(),
      );

      return settings.themeMode == mode &&
          control.selected.contains(mode) &&
          control.onSelectionChanged != null;
    }, description: 'production appearance commit: ${mode.name}');
  }

  Future<void> selectProductionLanguage(
    WidgetTester tester,
    Locale locale,
  ) async {
    final localizations = tester
        .element(productionSettingsScreen())
        .read<AppLocalizations>();

    await ensureProductionPreferenceVisible(
      tester,
      productionLanguageTile(),
      scrollDelta: 100,
    );

    await tester.tap(productionLanguageTile().hitTestable());

    await tester.pumpAndSettle();

    final sheet = find.byKey(const ValueKey('settings-language-sheet'));

    expect(sheet, findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);

    final option = find.descendant(
      of: sheet,
      matching: find.byKey(
        ValueKey('settings-language-option-${locale.languageCode}'),
      ),
    );

    expect(option, findsOneWidget);

    await tester.ensureVisible(option);
    await tester.pumpAndSettle();

    await tester.tap(option.hitTestable());
    await tester.pumpAndSettle();

    await waitForProductionPreferenceCommit(tester, () {
      final tile = tester.widget<ListTile>(productionLanguageTile());

      return localizations.locale == locale &&
          tile.enabled &&
          tile.onTap != null &&
          sheet.evaluate().isEmpty;
    }, description: 'production language commit: ${locale.languageCode}');
  }

  Future<void> selectProductionNavigationPosition(
    WidgetTester tester,
    LandscapeNavigationPosition position,
  ) async {
    final settings = tester
        .element(productionSettingsScreen())
        .read<AppSettings>();

    final option = productionNavigationOption(position);

    await ensureProductionPreferenceVisible(tester, option, scrollDelta: 100);

    await tester.tap(option.hitTestable());
    await tester.pumpAndSettle();

    await waitForProductionPreferenceCommit(tester, () {
      final control = tester.widget<InkWell>(option);

      return settings.landscapeNavigationPosition == position &&
          control.onTap != null;
    }, description: 'production navigation commit: ${position.name}');
  }

  void expectProductionPreferenceRuntime(
    WidgetTester tester, {
    required Locale locale,
    required ThemeMode themeMode,
    required LandscapeNavigationPosition position,
  }) {
    final context = tester.element(productionShell());

    final localizations = context.read<AppLocalizations>();
    final settings = context.read<AppSettings>();

    expect(localizations.locale, locale);
    expect(localizations.currentLanguageCode, locale.languageCode);

    expect(settings.themeMode, themeMode);
    expect(settings.landscapeNavigationPosition, position);

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));

    expect(materialApp.locale, locale);
    expect(materialApp.themeMode, themeMode);

    final expectedBrightness = switch (themeMode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => tester.binding.platformDispatcher.platformBrightness,
    };

    expect(Theme.of(context).brightness, expectedBrightness);

    if (productionSettingsScreen().evaluate().isNotEmpty) {
      final settingsContext = tester.element(productionSettingsScreen());

      expect(Theme.of(settingsContext).brightness, expectedBrightness);

      final title = locale.languageCode == 'vi' ? 'Cài đặt' : 'Settings';

      expect(
        find.descendant(
          of: productionSettingsScreen(),
          matching: find.text(title),
        ),
        findsOneWidget,
      );
    }

    expect(tester.takeException(), isNull);
  }

  Future<void> expectProductionPreferenceSelectors(
    WidgetTester tester, {
    required Locale locale,
    required ThemeMode themeMode,
    required LandscapeNavigationPosition position,
  }) async {
    await ensureProductionPreferenceVisible(
      tester,
      productionAppearanceControl(),
      scrollDelta: -100,
    );

    final appearance = tester.widget<SegmentedButton<ThemeMode>>(
      productionAppearanceControl(),
    );

    expect(appearance.selected, equals({themeMode}));
    expect(appearance.onSelectionChanged, isNotNull);

    await ensureProductionPreferenceVisible(
      tester,
      productionLanguageTile(),
      scrollDelta: 100,
    );

    final flag = locale.languageCode == 'vi' ? '🇻🇳' : '🇺🇸';

    expect(
      find.descendant(of: productionLanguageTile(), matching: find.text(flag)),
      findsOneWidget,
    );

    final languageTile = tester.widget<ListTile>(productionLanguageTile());

    expect(languageTile.enabled, isTrue);
    expect(languageTile.onTap, isNotNull);

    await ensureProductionPreferenceVisible(
      tester,
      productionNavigationOption(position),
      scrollDelta: 100,
    );

    for (final candidate in LandscapeNavigationPosition.values) {
      final option = productionNavigationOption(candidate);
      final isSelected = candidate == position;

      expect(option, findsOneWidget);

      expect(
        find.descendant(
          of: option,
          matching: find.byIcon(
            isSelected
                ? Icons.check_circle_outline
                : Icons.radio_button_unchecked,
          ),
        ),
        findsOneWidget,
      );

      expect(tester.widget<InkWell>(option).onTap, isNotNull);
    }

    expect(tester.takeException(), isNull);
  }

  Future<BootstrapTestDatabase> restartProductionShell(
    WidgetTester tester,
    BootstrapTestDatabase previousDatabase, {
    Locale preferredLocale = const Locale('en'),
  }) async {
    final previousConnection = previousDatabase.database;

    final previousShellState = tester.state(productionShell());

    await disposeBootstrap(tester, previousDatabase);

    expect(previousDatabase.isOpen, isFalse);
    expect(previousConnection.isOpen, isFalse);
    expect(previousShellState.mounted, isFalse);

    expect(find.byType(MyLookPlannerApp, skipOffstage: false), findsNothing);

    expect(productionShell(), findsNothing);

    expect(find.byType(SettingsScreen, skipOffstage: false), findsNothing);

    expect(previousDatabase.hasPendingAttempt, isFalse);

    // Reopen the same database file using a new
    // AppDatabase instance and a new AppBootstrap.

    final database = await pumpBootstrap(tester, locale: preferredLocale);

    expect(database, isNot(same(previousDatabase)));

    await executeBootstrapAttempt(tester, database);

    await tester.pumpAndSettle();

    expectReady(database);

    expect(database.database, isNot(same(previousConnection)));

    expect(tester.state(productionShell()), isNot(same(previousShellState)));

    expect(database.openCalls, 1);
    expect(database.openInvocations, 1);

    expectProductionDestination(tester, AppDestination.planner);

    expect(tester.takeException(), isNull);

    return database;
  }

  // --------------------------------------------------
  // Group A - Dependency and settings restoration
  // --------------------------------------------------

  // --------------------------------------------------
  // BIT-01 - Complete dependency scope
  // --------------------------------------------------

  testWidgets('BIT-01: ready application provides all eight dependencies', (
    tester,
  ) async {
    final database = await pumpBootstrap(tester);

    await executeBootstrapAttempt(tester, database);

    expectReady(database);

    final context = applicationContext(tester);

    expect(context.read<AppDatabase>(), same(database));

    expect(context.read<MetadataRepository>(), isA<MetadataRepository>());

    expect(
      context.read<GroupConfigurationRepository>(),
      isA<GroupConfigurationRepository>(),
    );

    expect(context.read<CollectionRepository>(), isA<CollectionRepository>());

    expect(context.read<PlanningRepository>(), isA<PlanningRepository>());

    expect(context.read<AppLocalizations>(), isA<AppLocalizations>());

    expect(context.read<AppSettings>(), isA<AppSettings>());

    expect(
      context.read<GroupConfigurationState>(),
      isA<GroupConfigurationState>(),
    );

    expect(database.openCalls, 1);
    expect(database.openInvocations, 1);

    await disposeBootstrap(tester, database);
  });

  // --------------------------------------------------
  // BIT-02 - Fresh runtime settings
  // --------------------------------------------------

  testWidgets(
    'BIT-02: fresh database initializes runtime settings and groups',
    (tester) async {
      final database = await pumpBootstrap(tester);

      await executeBootstrapAttempt(tester, database);

      expectReady(database);

      final context = applicationContext(tester);

      final localizations = context.read<AppLocalizations>();

      final settings = context.read<AppSettings>();

      final groups = context.read<GroupConfigurationState>();

      expect(localizations.isInitialized, isTrue);

      expect(localizations.locale, const Locale('en'));

      expect(localizations.currentLanguageCode, 'en');

      expect(settings.themeMode, ThemeMode.system);

      expect(
        settings.landscapeNavigationPosition,
        LandscapeNavigationPosition.right,
      );

      expect(settings.defaultCurrency, 'USD');

      expect(groups.configurations.length, 10);

      expect(groups.enabledCount, 10);

      expect(groups.enabledGroups, unorderedEquals(SystemGroup.values));

      expect(groups.disabledGroups, isEmpty);

      expect(groups.isSynchronized, isTrue);

      expect(groups.isBusy, isFalse);

      expect(groups.canMutate, isTrue);

      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));

      expect(materialApp.locale, const Locale('en'));

      expect(materialApp.themeMode, ThemeMode.system);

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // BIT-03 - Persisted settings restoration
  // --------------------------------------------------

  testWidgets('BIT-03: persisted settings and groups are restored', (
    tester,
  ) async {
    await seedDatabase(tester, (db) async {
      await seedMetadata(db, {
        SettingsMetadataKeys.language: 'vi',
        SettingsMetadataKeys.themeMode: 'dark',
        SettingsMetadataKeys.landscapeNavigationPosition: 'left',
        SettingsMetadataKeys.defaultCurrency: 'VND',
      });

      await db.update(
        DatabaseSchema.configurationTable,
        {'enabled': 0},
        where: 'group_id = ?',
        whereArgs: ['hair'],
      );
    });

    final database = await pumpBootstrap(tester, locale: const Locale('en'));

    await executeBootstrapAttempt(tester, database);

    expectReady(database);

    final context = applicationContext(tester);

    final localizations = context.read<AppLocalizations>();

    final settings = context.read<AppSettings>();

    final groups = context.read<GroupConfigurationState>();

    expect(localizations.isInitialized, isTrue);

    expect(localizations.locale, const Locale('vi'));

    expect(localizations.currentLanguageCode, 'vi');

    expect(settings.themeMode, ThemeMode.dark);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.left,
    );

    expect(settings.defaultCurrency, 'VND');

    expect(groups.configurations.length, 10);

    expect(groups.enabledCount, 9);

    expect(groups.isGroupEnabled(SystemGroup.hair), isFalse);

    expect(groups.disabledGroups, [SystemGroup.hair]);

    expect(groups.isSynchronized, isTrue);

    expect(groups.isBusy, isFalse);

    expect(groups.canMutate, isTrue);

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));

    expect(materialApp.locale, const Locale('vi'));

    expect(materialApp.themeMode, ThemeMode.dark);

    expect(Theme.of(context).brightness, Brightness.dark);

    await tester.runAsync(() async {
      final repository = context.read<MetadataRepository>();

      expect(await repository.getValue(SettingsMetadataKeys.language), 'vi');

      expect(await repository.getValue(SettingsMetadataKeys.themeMode), 'dark');

      expect(
        await repository.getValue(
          SettingsMetadataKeys.landscapeNavigationPosition,
        ),
        'left',
      );

      expect(
        await repository.getValue(SettingsMetadataKeys.defaultCurrency),
        'VND',
      );
    });

    expect(database.openCalls, 1);
    expect(database.openInvocations, 1);

    await disposeBootstrap(tester, database);
  });

  // --------------------------------------------------
  // BIT-04 - Invalid settings recovery
  // --------------------------------------------------

  testWidgets('BIT-04: invalid settings recover without altering system data', (
    tester,
  ) async {
    await seedDatabase(tester, (db) async {
      await seedMetadata(db, {
        SettingsMetadataKeys.language: 'unsupported',
        SettingsMetadataKeys.themeMode: 'invalid',
        SettingsMetadataKeys.landscapeNavigationPosition: 'invalid',
        SettingsMetadataKeys.defaultCurrency: '   ',
        DatabaseSchema.nextObjectIdKey: '500',
        DatabaseSchema.nextPlanIdKey: '300',
        'customMetadata': 'preserve me',
      });

      await db.update(
        DatabaseSchema.configurationTable,
        {'enabled': 0},
        where: 'group_id = ?',
        whereArgs: ['hair'],
      );
    });

    final database = await pumpBootstrap(tester, locale: const Locale('vi'));

    await executeBootstrapAttempt(tester, database);

    expectReady(database);

    final context = applicationContext(tester);

    final localizations = context.read<AppLocalizations>();

    final settings = context.read<AppSettings>();

    final groups = context.read<GroupConfigurationState>();

    expect(localizations.isInitialized, isTrue);

    expect(localizations.locale, const Locale('en'));

    expect(settings.themeMode, ThemeMode.system);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.right,
    );

    expect(settings.defaultCurrency, 'VND');

    expect(groups.enabledCount, 9);

    expect(groups.isGroupEnabled(SystemGroup.hair), isFalse);

    expect(groups.isSynchronized, isTrue);

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));

    expect(materialApp.locale, const Locale('en'));

    expect(materialApp.themeMode, ThemeMode.system);

    await tester.runAsync(() async {
      final repository = context.read<MetadataRepository>();

      final expectedMetadata = {
        SettingsMetadataKeys.language: 'en',
        SettingsMetadataKeys.themeMode: 'system',
        SettingsMetadataKeys.landscapeNavigationPosition: 'right',
        SettingsMetadataKeys.defaultCurrency: 'VND',
        DatabaseSchema.nextObjectIdKey: '500',
        DatabaseSchema.nextPlanIdKey: '300',
        'customMetadata': 'preserve me',
      };

      for (final entry in expectedMetadata.entries) {
        expect(
          await repository.getValue(entry.key),
          entry.value,
          reason: 'Unexpected metadata value for ${entry.key}',
        );
      }

      final metadata = await database.database.query(
        DatabaseSchema.metadataTable,
      );

      expect(metadata.length, 7);

      await DatabaseSchema.validateSystemData(database.database);
    });

    expect(database.openCalls, 1);
    expect(database.openInvocations, 1);

    await disposeBootstrap(tester, database);
  });

  // --------------------------------------------------
  // Group B - Initialization failure and recovery
  // --------------------------------------------------

  // --------------------------------------------------
  // BIT-05 - Language initialization failure
  // --------------------------------------------------

  testWidgets(
    'BIT-05: invalid translation asset prevents dependency publication',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      var failedAssetRequests = 0;

      messenger.setMockMessageHandler('flutter/assets', (
        ByteData? message,
      ) async {
        final assetKey = const StringCodec().decodeMessage(message);

        if (assetKey == 'assets/lang/en.json') {
          failedAssetRequests++;

          return const StringCodec().encodeMessage('invalid translation JSON');
        }

        return null;
      });

      addTearDown(() {
        messenger.setMockMessageHandler('flutter/assets', null);

        rootBundle.clear();
      });

      final database = await pumpBootstrap(tester);

      await executeBootstrapAttempt(tester, database);

      expectFailed(database);

      expect(failedAssetRequests, greaterThan(0));

      expectNoPublishedDependencies(tester);

      expect(find.text('Unable to start'), findsOneWidget);

      expect(find.text('Try again'), findsOneWidget);

      expect(find.textContaining('FormatException'), findsNothing);

      await tester.runAsync(() async {
        final metadata = await readMetadata(database.database);

        expect(metadata.length, 2);

        expect(metadata[DatabaseSchema.nextObjectIdKey], '1');

        expect(metadata[DatabaseSchema.nextPlanIdKey], '1');

        expect(metadata.containsKey(SettingsMetadataKeys.language), isFalse);

        expect(metadata.containsKey(SettingsMetadataKeys.themeMode), isFalse);

        expect(
          metadata.containsKey(
            SettingsMetadataKeys.landscapeNavigationPosition,
          ),
          isFalse,
        );

        expect(
          metadata.containsKey(SettingsMetadataKeys.defaultCurrency),
          isFalse,
        );
      });

      expect(database.openCalls, 1);
      expect(database.openInvocations, 1);

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // BIT-06 - Preferences initialization failure
  // --------------------------------------------------

  testWidgets(
    'BIT-06: preference persistence failure prevents dependency publication',
    (tester) async {
      await seedDatabase(tester, (db) async {
        await installMetadataFailureTrigger(db, SettingsMetadataKeys.themeMode);
      });

      final database = await pumpBootstrap(tester, locale: const Locale('vi'));

      await executeBootstrapAttempt(tester, database);

      expectFailed(database);

      expectNoPublishedDependencies(tester);

      final errorScreen = tester.widget<StartupErrorScreen>(
        find.byType(StartupErrorScreen),
      );

      final retainedLocalizations = errorScreen.localizations;

      expect(retainedLocalizations, isNotNull);

      expect(retainedLocalizations!.isInitialized, isTrue);

      expect(retainedLocalizations.currentLanguageCode, 'vi');

      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));

      expect(materialApp.locale, const Locale('vi'));

      expect(
        find.textContaining('Simulated metadata persistence failure'),
        findsNothing,
      );

      await tester.runAsync(() async {
        final metadata = await readMetadata(database.database);

        expect(metadata.length, 3);

        expect(metadata[SettingsMetadataKeys.language], 'vi');

        expect(metadata.containsKey(SettingsMetadataKeys.themeMode), isFalse);

        expect(
          metadata.containsKey(
            SettingsMetadataKeys.landscapeNavigationPosition,
          ),
          isFalse,
        );

        expect(
          metadata.containsKey(SettingsMetadataKeys.defaultCurrency),
          isFalse,
        );

        await DatabaseSchema.validateSystemData(database.database);
      });

      expect(database.openCalls, 1);
      expect(database.openInvocations, 1);

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // BIT-07 - Group snapshot loading failure
  // --------------------------------------------------

  testWidgets(
    'BIT-07: group snapshot failure prevents dependency publication',
    (tester) async {
      final database = GroupSnapshotFailureDatabase(databasePath: databasePath);

      managedDatabase = database;

      await pumpTestBootstrap(tester, database);

      await executeBootstrapAttempt(tester, database);

      expectFailed(database);

      expectNoPublishedDependencies(tester);

      expect(database.openCalls, 1);
      expect(database.openInvocations, 1);

      expect(database.openInvocations, 1);

      expect(database.rejectedGroupQueries, 1);

      final errorScreen = tester.widget<StartupErrorScreen>(
        find.byType(StartupErrorScreen),
      );

      final retainedLocalizations = errorScreen.localizations;

      expect(retainedLocalizations, isNotNull);

      expect(retainedLocalizations!.isInitialized, isTrue);

      expect(retainedLocalizations.currentLanguageCode, 'en');

      expect(find.text('Unable to start'), findsOneWidget);

      expect(find.text('Try again'), findsOneWidget);

      expect(
        find.textContaining('Simulated group snapshot query failure'),
        findsNothing,
      );

      await tester.runAsync(() async {
        final connection = database.underlyingDatabase;

        final metadata = await readMetadata(connection);

        // Language and all preferences must have
        // completed before the group snapshot failure.
        expect(metadata, {
          DatabaseSchema.nextObjectIdKey: '1',
          DatabaseSchema.nextPlanIdKey: '1',
          SettingsMetadataKeys.language: 'en',
          SettingsMetadataKeys.themeMode: 'system',
          SettingsMetadataKeys.landscapeNavigationPosition: 'right',
          SettingsMetadataKeys.defaultCurrency: 'USD',
        });

        // The injected failure must not corrupt
        // the underlying database.
        await DatabaseSchema.validateSystemData(connection);

        final groups = await connection.query(
          DatabaseSchema.configurationTable,
        );

        expect(groups.length, 10);

        expect(groups.every((row) => row['enabled'] == 1), isTrue);
      });

      expect(database.rejectedGroupQueries, 1);

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // BIT-08 - Retry after partial settings persistence
  // --------------------------------------------------

  testWidgets('BIT-08: retry completes partially persisted settings', (
    tester,
  ) async {
    await seedDatabase(tester, (db) async {
      await installMetadataFailureTrigger(
        db,
        SettingsMetadataKeys.defaultCurrency,
      );
    });

    final database = await pumpBootstrap(tester);

    await executeBootstrapAttempt(tester, database);

    expectFailed(database);

    expectNoPublishedDependencies(tester);

    final originalConnection = database.database;

    final failedScreen = tester.widget<StartupErrorScreen>(
      find.byType(StartupErrorScreen),
    );

    final failedLocalizations = failedScreen.localizations;

    expect(failedLocalizations, isNotNull);

    late Map<String, String> partialMetadata;

    await tester.runAsync(() async {
      partialMetadata = await readMetadata(database.database);

      expect(partialMetadata.length, 5);

      expect(partialMetadata[SettingsMetadataKeys.language], 'en');

      expect(partialMetadata[SettingsMetadataKeys.themeMode], 'system');

      expect(
        partialMetadata[SettingsMetadataKeys.landscapeNavigationPosition],
        'right',
      );

      expect(
        partialMetadata.containsKey(SettingsMetadataKeys.defaultCurrency),
        isFalse,
      );

      await removeMetadataFailureTrigger(database.database);
    });

    // Retry after removing the transient failure.
    await tester.tap(find.text('Try again'));

    await tester.pump();

    expect(database.openCalls, 2);
    expect(database.openInvocations, 2);

    expect(database.hasPendingAttempt, isTrue);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    expect(find.byType(MyLookPlannerApp), findsNothing);

    await executeBootstrapAttempt(tester, database);

    expectReady(database);

    expect(database.database, same(originalConnection));

    final context = applicationContext(tester);

    final localizations = context.read<AppLocalizations>();

    final settings = context.read<AppSettings>();

    final groups = context.read<GroupConfigurationState>();

    expect(localizations, isNot(same(failedLocalizations)));

    expect(localizations.isInitialized, isTrue);

    expect(localizations.currentLanguageCode, 'en');

    expect(settings.themeMode, ThemeMode.system);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.right,
    );

    expect(settings.defaultCurrency, 'USD');

    expect(groups.enabledCount, 10);

    expect(groups.isSynchronized, isTrue);

    await tester.runAsync(() async {
      final completedMetadata = await readMetadata(database.database);

      expect(completedMetadata, {
        ...partialMetadata,
        SettingsMetadataKeys.defaultCurrency: 'USD',
      });

      await DatabaseSchema.validateSystemData(database.database);
    });

    expect(database.openCalls, 2);
    expect(database.openInvocations, 2);

    await disposeBootstrap(tester, database);
  });

  // --------------------------------------------------
  // BIT-09 - Concurrent retry protection
  // --------------------------------------------------

  testWidgets(
    'BIT-09: repeated retry callbacks start only one initialization attempt',
    (tester) async {
      final database = await pumpBootstrap(tester);

      await failBootstrapAttempt(tester, database);

      expect(database.isOpen, isFalse);

      expect(database.openCalls, 1);
      expect(database.openInvocations, 1);

      expect(find.byType(StartupErrorScreen), findsOneWidget);

      expectNoPublishedDependencies(tester);

      final errorScreen = tester.widget<StartupErrorScreen>(
        find.byType(StartupErrorScreen),
      );

      final retry = errorScreen.onRetry;

      // Repeated invocations before the next frame.
      retry();
      retry();
      retry();

      await tester.pump();

      expect(database.openCalls, 2);
      expect(database.openInvocations, 2);

      expect(database.hasPendingAttempt, isTrue);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      expect(find.byType(StartupErrorScreen), findsNothing);

      // A previously captured callback must not
      // start another initialization while loading.
      retry();
      retry();

      await tester.pump();

      expect(database.openCalls, 2);
      expect(database.openInvocations, 2);

      await executeBootstrapAttempt(tester, database);

      expectReady(database);

      final context = applicationContext(tester);

      final settings = context.read<AppSettings>();

      final localizations = context.read<AppLocalizations>();

      final groups = context.read<GroupConfigurationState>();

      // Retry must also be ignored after Ready.
      retry();

      await tester.pump();

      expect(database.openCalls, 2);
      expect(database.openInvocations, 2);

      expect(database.hasPendingAttempt, isFalse);

      expectReady(database);

      final currentContext = applicationContext(tester);

      expect(currentContext.read<AppSettings>(), same(settings));

      expect(currentContext.read<AppLocalizations>(), same(localizations));

      expect(currentContext.read<GroupConfigurationState>(), same(groups));

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // Group C - Application lifecycle
  // --------------------------------------------------

  // --------------------------------------------------
  // BIT-10 - Disposal during pending initialization
  // --------------------------------------------------

  testWidgets(
    'BIT-10: disposal during pending opening closes database automatically',
    (tester) async {
      final database = await pumpBootstrap(tester);

      expect(database.openCalls, 1);

      expect(database.openInvocations, 1);

      expect(database.hasPendingAttempt, isTrue);

      expect(database.isOpen, isFalse);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Dispose bootstrap while database opening
      // is still pending.
      await tester.pumpWidget(const SizedBox.shrink());

      await tester.pump();

      expectApplicationNotPublished();

      // Complete the original opening attempt.
      await tester.runAsync(() async {
        await database.executePendingAttempt();
      });

      await waitForLifecycleCondition(
        tester,
        () => !database.hasPendingAttempt && !database.isOpen,
        description: 'automatic database cleanup after pending opening',
      );

      expect(database.isOpen, isFalse);

      expect(database.hasPendingAttempt, isFalse);

      expect(database.openCalls, 1);

      expect(database.openInvocations, 1);

      expectApplicationNotPublished();

      expect(tester.takeException(), isNull);
    },
  );

  // --------------------------------------------------
  // BIT-11 - Disposal after database opening
  // --------------------------------------------------

  testWidgets(
    'BIT-11: disposal after database opening prevents dependency publication',
    (tester) async {
      final database = BootstrapLifecycleDatabase(databasePath: databasePath);

      managedDatabase = database;

      addTearDown(database.releaseMetadataRead);

      await pumpTestBootstrap(tester, database);

      await tester.runAsync(() async {
        await database.executePendingAttempt();
      });

      await waitForLifecycleCondition(
        tester,
        () => database.hasPendingMetadataRead,
        description: 'pending metadata initialization',
      );

      expect(database.isOpen, isTrue);

      expect(database.hasPendingAttempt, isFalse);

      expect(database.interceptedMetadataReads, 1);

      expect(database.openCalls, 1);

      expect(database.openInvocations, 1);

      final originalConnection = database.underlyingDatabase;

      expect(originalConnection.isOpen, isTrue);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      expectApplicationNotPublished();

      // Dispose after opening but before settings
      // initialization has completed.
      await tester.pumpWidget(const SizedBox.shrink());

      await tester.pump();

      expectApplicationNotPublished();

      // Allow the pending initialization operation
      // to finish and observe automatic cleanup.
      database.releaseMetadataRead();

      await waitForLifecycleCondition(
        tester,
        () => !database.isOpen && !originalConnection.isOpen,
        description: 'automatic database cleanup after disposal',
      );

      expect(database.isOpen, isFalse);

      expect(originalConnection.isOpen, isFalse);

      expect(database.openCalls, 1);

      expect(database.openInvocations, 1);

      expectApplicationNotPublished();

      expect(tester.takeException(), isNull);
    },
  );

  // --------------------------------------------------
  // BIT-12 - Dependency identity during runtime changes
  // --------------------------------------------------

  testWidgets(
    'BIT-12: runtime mutations preserve application dependency identity',
    (tester) async {
      final database = await pumpBootstrap(tester);

      await executeBootstrapAttempt(tester, database);

      expectReady(database);

      final context = applicationContext(tester);

      final originalInstances = captureDependencyInstances(context);

      final originalConnection = database.database;

      final localizations = context.read<AppLocalizations>();

      final settings = context.read<AppSettings>();

      final groups = context.read<GroupConfigurationState>();

      final metadataRepository = context.read<MetadataRepository>();

      await tester.runAsync(() async {
        await localizations.setLocale(const Locale('vi'));

        await settings.setThemeMode(ThemeMode.dark);

        await settings.setLandscapeNavigationPosition(
          LandscapeNavigationPosition.left,
        );

        await settings.setDefaultCurrency('VND');

        await groups.disableGroup(SystemGroup.hair);
      });

      await tester.pumpAndSettle();

      await tester.pumpAndSettle();

      expectReady(database);

      final currentContext = applicationContext(tester);

      expectSameDependencyInstances(currentContext, originalInstances);

      expect(database.database, same(originalConnection));

      expect(localizations.currentLanguageCode, 'vi');

      expect(settings.themeMode, ThemeMode.dark);

      expect(
        settings.landscapeNavigationPosition,
        LandscapeNavigationPosition.left,
      );

      expect(settings.defaultCurrency, 'VND');

      expect(groups.enabledCount, 9);

      expect(groups.isGroupEnabled(SystemGroup.hair), isFalse);

      expect(groups.isSynchronized, isTrue);

      expect(groups.isBusy, isFalse);

      expect(groups.canMutate, isTrue);

      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));

      expect(materialApp.locale, const Locale('vi'));

      expect(materialApp.themeMode, ThemeMode.dark);

      expect(Theme.of(currentContext).brightness, Brightness.dark);
      await tester.runAsync(() async {
        expect(
          await metadataRepository.getValue(SettingsMetadataKeys.language),
          'vi',
        );

        expect(
          await metadataRepository.getValue(SettingsMetadataKeys.themeMode),
          'dark',
        );

        expect(
          await metadataRepository.getValue(
            SettingsMetadataKeys.landscapeNavigationPosition,
          ),
          'left',
        );

        expect(
          await metadataRepository.getValue(
            SettingsMetadataKeys.defaultCurrency,
          ),
          'VND',
        );

        final groupRepository = currentContext
            .read<GroupConfigurationRepository>();

        expect(await groupRepository.isGroupEnabled(SystemGroup.hair), isFalse);

        await DatabaseSchema.validateSystemData(database.database);
      });
      expect(database.openCalls, 1);

      expect(database.openInvocations, 1);

      expect(tester.takeException(), isNull);

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // BIT-13 - Application resume
  // --------------------------------------------------

  testWidgets('BIT-13: application resume preserves initialized dependencies', (
    tester,
  ) async {
    await seedDatabase(tester, (db) async {
      await seedMetadata(db, {
        SettingsMetadataKeys.language: 'vi',
        SettingsMetadataKeys.themeMode: 'dark',
        SettingsMetadataKeys.landscapeNavigationPosition: 'left',
        SettingsMetadataKeys.defaultCurrency: 'VND',
      });

      await db.update(
        DatabaseSchema.configurationTable,
        {'enabled': 0},
        where: 'group_id = ?',
        whereArgs: ['hair'],
      );
    });

    final database = await pumpBootstrap(tester);

    await executeBootstrapAttempt(tester, database);

    expectReady(database);

    final context = applicationContext(tester);

    final originalInstances = captureDependencyInstances(context);

    final originalConnection = database.database;

    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    // Establish foreground state.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    await tester.pump();

    // Simulate background transition.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);

    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);

    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);

    await tester.pump();

    expect(database.isOpen, isTrue);

    expect(database.openCalls, 1);

    expect(database.openInvocations, 1);

    // Simulate return to foreground.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);

    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);

    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    await tester.pumpAndSettle();

    expectReady(database);

    final currentContext = applicationContext(tester);

    expectSameDependencyInstances(currentContext, originalInstances);

    expect(database.database, same(originalConnection));

    final localizations = currentContext.read<AppLocalizations>();

    final settings = currentContext.read<AppSettings>();

    final groups = currentContext.read<GroupConfigurationState>();

    expect(localizations.currentLanguageCode, 'vi');

    expect(settings.themeMode, ThemeMode.dark);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.left,
    );

    expect(settings.defaultCurrency, 'VND');

    expect(groups.enabledCount, 9);

    expect(groups.isGroupEnabled(SystemGroup.hair), isFalse);

    expect(groups.isSynchronized, isTrue);

    expect(groups.isBusy, isFalse);

    expect(database.openCalls, 1);

    expect(database.openInvocations, 1);

    expect(database.hasPendingAttempt, isFalse);

    expect(tester.takeException(), isNull);

    await disposeBootstrap(tester, database);
  });

  // --------------------------------------------------
  // Group D - Production shell integration
  // --------------------------------------------------

  // --------------------------------------------------
  // PSI-01 - Production cold start
  // --------------------------------------------------

  testWidgets('PSI-01: production cold start initializes only Planner', (
    tester,
  ) async {
    final database = await startProductionShell(tester);

    final context = applicationContext(tester);

    final dependencies = captureDependencyInstances(context);

    expect(dependencies.length, 8);
    expect(context.read<AppDatabase>(), same(database));

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).home,
      isA<ApplicationShell>(),
    );

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);

    expectProductionDestination(tester, AppDestination.planner);

    expect(productionScreen(AppDestination.planner), findsOneWidget);

    for (final destination in AppDestination.values) {
      if (destination != AppDestination.planner) {
        expect(productionScreen(destination), findsNothing);
      }
    }

    expect(find.byType(SettingsScreen, skipOffstage: false), findsNothing);

    expect(database.openCalls, 1);
    expect(database.openInvocations, 1);

    expect(tester.takeException(), isNull);

    await disposeBootstrap(tester, database);
  });

  // --------------------------------------------------
  // PSI-02 - Primary navigation and dependency identity
  // --------------------------------------------------

  testWidgets('PSI-02: primary navigation preserves production dependencies', (
    tester,
  ) async {
    final database = await startProductionShell(tester);

    final dependencies = captureDependencyInstances(applicationContext(tester));

    final connection = database.database;

    final shellState = tester.state(productionShell());

    final contentHost = tester.element(productionContentHost());

    final screens = captureProductionScreens(tester);

    expect(screens.length, 1);

    for (final destination in AppDestination.values) {
      await selectProductionDestination(tester, destination);

      expectProductionIdentity(
        tester,
        database,
        dependencies: dependencies,
        connection: connection,
        shellState: shellState,
        contentHost: contentHost,
        screens: screens,
      );

      screens.putIfAbsent(
        destination,
        () => tester.element(productionScreen(destination)),
      );
    }

    expect(screens.length, 4);

    for (final destination in AppDestination.values.reversed) {
      await selectProductionDestination(tester, destination);

      expectProductionIdentity(
        tester,
        database,
        dependencies: dependencies,
        connection: connection,
        shellState: shellState,
        contentHost: contentHost,
        screens: screens,
      );
    }

    await disposeBootstrap(tester, database);
  });

  // --------------------------------------------------
  // PSI-03 - Adaptive navigation integration
  // --------------------------------------------------

  testWidgets(
    'PSI-03: orientation and rail changes preserve production identity',
    (tester) async {
      final database = await startProductionShell(tester);

      await initializeProductionScreens(tester);

      final context = applicationContext(tester);

      final dependencies = captureDependencyInstances(context);

      final connection = database.database;

      final shellState = tester.state(productionShell());

      final contentHost = tester.element(productionContentHost());

      final screens = captureProductionScreens(tester);

      final settings = context.read<AppSettings>();

      expect(screens.length, 4);

      void verifyIdentity() {
        expectProductionIdentity(
          tester,
          database,
          dependencies: dependencies,
          connection: connection,
          shellState: shellState,
          contentHost: contentHost,
          screens: screens,
        );
      }

      await resizeProductionViewport(tester, const Size(850, 393));

      expectProductionRailPosition(tester, LandscapeNavigationPosition.right);

      expectProductionDestination(tester, AppDestination.statistics);

      verifyIdentity();

      for (final position in [
        LandscapeNavigationPosition.left,
        LandscapeNavigationPosition.right,
      ]) {
        await tester.runAsync(() async {
          await settings.setLandscapeNavigationPosition(position);
        });

        await tester.pumpAndSettle();

        expectProductionRailPosition(tester, position);

        expectProductionDestination(tester, AppDestination.statistics);

        verifyIdentity();
      }

      await selectProductionDestination(tester, AppDestination.history);

      verifyIdentity();

      await resizeProductionViewport(tester, const Size(393, 850));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);

      expectProductionDestination(tester, AppDestination.history);

      verifyIdentity();

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // PSI-04 - Runtime language and theme integration
  // --------------------------------------------------

  testWidgets(
    'PSI-04: runtime language and theme preserve production identity',
    (tester) async {
      final database = await startProductionShell(tester);

      await initializeProductionScreens(tester);

      await selectProductionDestination(tester, AppDestination.collection);

      final context = applicationContext(tester);

      final dependencies = captureDependencyInstances(context);

      final connection = database.database;

      final shellState = tester.state(productionShell());

      final contentHost = tester.element(productionContentHost());

      final screens = captureProductionScreens(tester);

      final localizations = context.read<AppLocalizations>();

      final settings = context.read<AppSettings>();

      expect(screens.length, 4);

      Finder appBarTitle(String title) {
        return find.descendant(
          of: find.byType(AppBar),
          matching: find.text(title),
        );
      }

      void verifyIdentity() {
        expectProductionDestination(tester, AppDestination.collection);

        expectProductionIdentity(
          tester,
          database,
          dependencies: dependencies,
          connection: connection,
          shellState: shellState,
          contentHost: contentHost,
          screens: screens,
        );
      }

      expect(appBarTitle('Collection'), findsOneWidget);

      await tester.runAsync(() async {
        await localizations.setLocale(const Locale('vi'));
      });

      await tester.pumpAndSettle();

      expect(appBarTitle('Bộ sưu tập'), findsOneWidget);

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        const Locale('vi'),
      );

      verifyIdentity();

      for (final mode in [ThemeMode.dark, ThemeMode.light, ThemeMode.system]) {
        await tester.runAsync(() async {
          await settings.setThemeMode(mode);
        });

        await tester.pumpAndSettle();

        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
          mode,
        );

        if (mode != ThemeMode.system) {
          expect(
            Theme.of(applicationContext(tester)).brightness,
            mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
          );
        }

        verifyIdentity();
      }

      await tester.runAsync(() async {
        await localizations.setLocale(const Locale('en'));
      });

      await tester.pumpAndSettle();

      expect(appBarTitle('Collection'), findsOneWidget);

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        const Locale('en'),
      );

      verifyIdentity();

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // PSI-05 - Settings route dependency scope
  // --------------------------------------------------

  testWidgets(
    'PSI-05: Settings shares production dependencies and preserves navigation',
    (tester) async {
      final database = await startProductionShell(tester);

      await initializeProductionScreens(tester);

      final dependencies = captureDependencyInstances(
        applicationContext(tester),
      );

      final connection = database.database;

      final shellState = tester.state(productionShell());

      final contentHost = tester.element(productionContentHost());

      final screens = captureProductionScreens(tester);

      expect(screens.length, 4);

      for (final viewport in [const Size(393, 850), const Size(850, 393)]) {
        await resizeProductionViewport(tester, viewport);

        for (final destination in AppDestination.values) {
          await selectProductionDestination(tester, destination);

          await openProductionSettings(tester);

          final settingsContext = tester.element(find.byType(SettingsScreen));

          expectSameDependencyInstances(settingsContext, dependencies);

          expectProductionIdentity(
            tester,
            database,
            dependencies: dependencies,
            connection: connection,
            shellState: shellState,
            contentHost: contentHost,
            screens: screens,
          );

          await closeProductionSettings(tester);

          expectProductionDestination(tester, destination);

          expectProductionIdentity(
            tester,
            database,
            dependencies: dependencies,
            connection: connection,
            shellState: shellState,
            contentHost: contentHost,
            screens: screens,
          );
        }
      }

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // PSI-06 - Combined production integration
  // --------------------------------------------------

  testWidgets(
    'PSI-06: combined runtime changes preserve the production application',
    (tester) async {
      final database = await startProductionShell(tester);

      await initializeProductionScreens(tester);

      await selectProductionDestination(tester, AppDestination.history);

      final context = applicationContext(tester);

      final dependencies = captureDependencyInstances(context);

      final connection = database.database;

      final shellState = tester.state(productionShell());

      final contentHost = tester.element(productionContentHost());

      final screens = captureProductionScreens(tester);

      final settings = context.read<AppSettings>();

      final localizations = context.read<AppLocalizations>();

      expect(screens.length, 4);

      void verifyIdentity() {
        expectProductionIdentity(
          tester,
          database,
          dependencies: dependencies,
          connection: connection,
          shellState: shellState,
          contentHost: contentHost,
          screens: screens,
        );
      }

      await openProductionSettings(tester);

      final settingsElement = tester.element(find.byType(SettingsScreen));

      await resizeProductionViewport(tester, const Size(850, 393));

      await tester.runAsync(() async {
        await settings.setLandscapeNavigationPosition(
          LandscapeNavigationPosition.left,
        );

        await localizations.setLocale(const Locale('vi'));

        await settings.setThemeMode(ThemeMode.dark);
      });

      await tester.pumpAndSettle();

      expect(find.byType(SettingsScreen), findsOneWidget);

      expect(
        tester.element(find.byType(SettingsScreen)),
        same(settingsElement),
      );

      expectSameDependencyInstances(settingsElement, dependencies);

      expect(find.text('Cài đặt'), findsOneWidget);

      expect(Theme.of(settingsElement).brightness, Brightness.dark);

      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(NavigationRail), findsNothing);

      verifyIdentity();

      await closeProductionSettings(tester);

      expectProductionRailPosition(tester, LandscapeNavigationPosition.left);

      expectProductionDestination(tester, AppDestination.history);

      verifyIdentity();

      await selectProductionDestination(tester, AppDestination.statistics);

      verifyIdentity();

      await resizeProductionViewport(tester, const Size(393, 850));

      expect(find.byType(NavigationBar), findsOneWidget);

      expectProductionDestination(tester, AppDestination.statistics);

      verifyIdentity();

      await tester.runAsync(() async {
        await localizations.setLocale(const Locale('en'));

        await settings.setThemeMode(ThemeMode.system);

        await settings.setLandscapeNavigationPosition(
          LandscapeNavigationPosition.right,
        );
      });

      await tester.pumpAndSettle();

      expectProductionDestination(tester, AppDestination.statistics);

      verifyIdentity();

      await disposeBootstrap(tester, database);
    },
  );

  // --------------------------------------------------
  // Group E - Production Settings UI integration
  // --------------------------------------------------

  // --------------------------------------------------
  // PSI-07 - Actual Settings UI mutations
  // --------------------------------------------------

  testWidgets(
    'PSI-07: actual Settings UI mutations preserve production runtime',
    (tester) async {
      final database = await startProductionShell(tester);

      await initializeProductionScreens(tester);

      await selectProductionDestination(tester, AppDestination.history);

      final context = applicationContext(tester);

      final dependencies = captureDependencyInstances(context);
      final connection = database.database;
      final shellState = tester.state(productionShell());
      final contentHost = tester.element(productionContentHost());
      final screens = captureProductionScreens(tester);

      expect(screens.length, 4);

      late Map<String, String> originalMetadata;

      await tester.runAsync(() async {
        originalMetadata = await readMetadata(connection);
      });

      expect(originalMetadata[SettingsMetadataKeys.language], 'en');

      expect(originalMetadata[SettingsMetadataKeys.themeMode], 'system');

      expect(
        originalMetadata[SettingsMetadataKeys.landscapeNavigationPosition],
        'right',
      );

      void verifyIdentity() {
        expectProductionIdentity(
          tester,
          database,
          dependencies: dependencies,
          connection: connection,
          shellState: shellState,
          contentHost: contentHost,
          screens: screens,
        );
      }

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('en'),
        themeMode: ThemeMode.system,
        position: LandscapeNavigationPosition.right,
      );

      await openProductionSettings(tester);

      final settingsElement = tester.element(productionSettingsScreen());

      void verifySettingsIdentity() {
        expect(
          tester.element(productionSettingsScreen()),
          same(settingsElement),
        );

        expectSameDependencyInstances(settingsElement, dependencies);

        expect(find.byType(NavigationBar), findsNothing);
        expect(find.byType(NavigationRail), findsNothing);

        verifyIdentity();
      }

      verifySettingsIdentity();

      // Appearance: System -> Dark.
      await selectProductionAppearance(tester, ThemeMode.dark);

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('en'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.right,
      );

      verifySettingsIdentity();

      await tester.runAsync(() async {
        expect(await readMetadata(connection), {
          ...originalMetadata,
          SettingsMetadataKeys.themeMode: 'dark',
        });
      });

      // Language: English -> Vietnamese.
      await selectProductionLanguage(tester, const Locale('vi'));

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('vi'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.right,
      );

      verifySettingsIdentity();

      await tester.runAsync(() async {
        expect(await readMetadata(connection), {
          ...originalMetadata,
          SettingsMetadataKeys.themeMode: 'dark',
          SettingsMetadataKeys.language: 'vi',
        });
      });

      // Rotate while the same Settings route remains open.
      await resizeProductionViewport(tester, const Size(850, 393));

      verifySettingsIdentity();

      // Landscape menu: Right -> Left.
      await selectProductionNavigationPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('vi'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.left,
      );

      verifySettingsIdentity();

      await expectProductionPreferenceSelectors(
        tester,
        locale: const Locale('vi'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.left,
      );

      verifySettingsIdentity();

      final expectedMetadata = {
        ...originalMetadata,
        SettingsMetadataKeys.themeMode: 'dark',
        SettingsMetadataKeys.language: 'vi',
        SettingsMetadataKeys.landscapeNavigationPosition: 'left',
      };

      await tester.runAsync(() async {
        expect(await readMetadata(connection), expectedMetadata);

        await DatabaseSchema.validateSystemData(connection);
      });

      // Return to the original primary destination.
      await closeProductionSettings(tester);

      expect(settingsElement.mounted, isFalse);

      expectProductionDestination(tester, AppDestination.history);

      expectProductionRailPosition(tester, LandscapeNavigationPosition.left);

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('vi'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.left,
      );

      verifyIdentity();

      // The relocated rail remains fully functional.
      await selectProductionDestination(tester, AppDestination.statistics);

      verifyIdentity();

      // Return to portrait without losing runtime state.
      await resizeProductionViewport(tester, const Size(393, 850));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);

      expectProductionDestination(tester, AppDestination.statistics);

      verifyIdentity();

      // Reopening Settings reflects committed preferences.
      await openProductionSettings(tester);

      final reopenedSettings = tester.element(productionSettingsScreen());

      expect(reopenedSettings, isNot(same(settingsElement)));

      expectSameDependencyInstances(reopenedSettings, dependencies);

      await expectProductionPreferenceSelectors(
        tester,
        locale: const Locale('vi'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.left,
      );

      verifyIdentity();

      await closeProductionSettings(tester);

      expectProductionDestination(tester, AppDestination.statistics);

      verifyIdentity();

      await tester.runAsync(() async {
        expect(await readMetadata(connection), expectedMetadata);

        await DatabaseSchema.validateSystemData(connection);
      });

      expect(tester.takeException(), isNull);

      await disposeBootstrap(tester, database);

      expect(database.isOpen, isFalse);
      expect(connection.isOpen, isFalse);
    },
  );

  // --------------------------------------------------
  // PSI-08 - Production Settings cold restart round trip
  // --------------------------------------------------

  testWidgets(
    'PSI-08: persisted UI preferences survive repeated cold restarts',
    (tester) async {
      // ==============================================
      // Runtime A - Fresh installation
      // ==============================================

      final databaseA = await startProductionShell(tester);

      final dependenciesA = captureDependencyInstances(
        applicationContext(tester),
      );

      final connectionA = databaseA.database;

      final shellStateA = tester.state(productionShell());

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('en'),
        themeMode: ThemeMode.system,
        position: LandscapeNavigationPosition.right,
      );

      late Map<String, String> originalMetadata;

      await tester.runAsync(() async {
        originalMetadata = await readMetadata(connectionA);
      });

      expect(originalMetadata[SettingsMetadataKeys.language], 'en');

      expect(originalMetadata[SettingsMetadataKeys.themeMode], 'system');

      expect(
        originalMetadata[SettingsMetadataKeys.landscapeNavigationPosition],
        'right',
      );

      await openProductionSettings(tester);

      await expectProductionPreferenceSelectors(
        tester,
        locale: const Locale('en'),
        themeMode: ThemeMode.system,
        position: LandscapeNavigationPosition.right,
      );

      // Actual UI mutations.

      await selectProductionAppearance(tester, ThemeMode.dark);

      await selectProductionLanguage(tester, const Locale('vi'));

      await selectProductionNavigationPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('vi'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.left,
      );

      await expectProductionPreferenceSelectors(
        tester,
        locale: const Locale('vi'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.left,
      );

      expectSameDependencyInstances(
        tester.element(productionSettingsScreen()),
        dependenciesA,
      );

      final committedMetadataA = {
        ...originalMetadata,
        SettingsMetadataKeys.language: 'vi',
        SettingsMetadataKeys.themeMode: 'dark',
        SettingsMetadataKeys.landscapeNavigationPosition: 'left',
      };

      await tester.runAsync(() async {
        expect(await readMetadata(connectionA), committedMetadataA);

        await DatabaseSchema.validateSystemData(connectionA);
      });

      await closeProductionSettings(tester);

      await resizeProductionViewport(tester, const Size(850, 393));

      expectProductionRailPosition(tester, LandscapeNavigationPosition.left);

      expect(tester.state(productionShell()), same(shellStateA));

      expect(databaseA.openCalls, 1);
      expect(databaseA.openInvocations, 1);

      // ==============================================
      // Runtime B - First cold restart
      // ==============================================

      final databaseB = await restartProductionShell(
        tester,
        databaseA,
        preferredLocale: const Locale('en'),
      );

      final contextB = applicationContext(tester);

      final dependenciesB = captureDependencyInstances(contextB);

      final connectionB = databaseB.database;

      final shellStateB = tester.state(productionShell());

      expectNewDependencyInstances(contextB, dependenciesA);

      expect(databaseA.isOpen, isFalse);
      expect(connectionA.isOpen, isFalse);
      expect(shellStateA.mounted, isFalse);

      // Persisted Vietnamese must override
      // the preferred English startup locale.

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('vi'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.left,
      );

      expectProductionRailPosition(tester, LandscapeNavigationPosition.left);

      expectProductionDestination(tester, AppDestination.planner);

      await tester.runAsync(() async {
        expect(await readMetadata(connectionB), committedMetadataA);

        await DatabaseSchema.validateSystemData(connectionB);
      });

      // Verify restored selectors through the
      // actual landscape Settings entry.

      await openProductionSettings(tester);

      await expectProductionPreferenceSelectors(
        tester,
        locale: const Locale('vi'),
        themeMode: ThemeMode.dark,
        position: LandscapeNavigationPosition.left,
      );

      expectSameDependencyInstances(
        tester.element(productionSettingsScreen()),
        dependenciesB,
      );

      final settingsElementB = tester.element(productionSettingsScreen());

      // Return to portrait while keeping the
      // restored Settings route alive.

      await resizeProductionViewport(tester, const Size(393, 850));

      expect(
        tester.element(productionSettingsScreen()),
        same(settingsElementB),
      );

      // Reverse all preferences through actual UI.

      await selectProductionAppearance(tester, ThemeMode.system);

      await selectProductionLanguage(tester, const Locale('en'));

      await selectProductionNavigationPosition(
        tester,
        LandscapeNavigationPosition.right,
      );

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('en'),
        themeMode: ThemeMode.system,
        position: LandscapeNavigationPosition.right,
      );

      await expectProductionPreferenceSelectors(
        tester,
        locale: const Locale('en'),
        themeMode: ThemeMode.system,
        position: LandscapeNavigationPosition.right,
      );

      expect(
        tester.element(productionSettingsScreen()),
        same(settingsElementB),
      );

      expectSameDependencyInstances(settingsElementB, dependenciesB);

      await tester.runAsync(() async {
        expect(await readMetadata(connectionB), originalMetadata);

        await DatabaseSchema.validateSystemData(connectionB);
      });

      await closeProductionSettings(tester);

      expect(settingsElementB.mounted, isFalse);

      await resizeProductionViewport(tester, const Size(850, 393));

      expectProductionRailPosition(tester, LandscapeNavigationPosition.right);

      expect(tester.state(productionShell()), same(shellStateB));

      expect(databaseB.database, same(connectionB));
      expect(databaseB.openCalls, 1);
      expect(databaseB.openInvocations, 1);

      // ==============================================
      // Runtime C - Second cold restart
      // ==============================================

      final databaseC = await restartProductionShell(
        tester,
        databaseB,
        preferredLocale: const Locale('vi'),
      );

      final contextC = applicationContext(tester);

      final dependenciesC = captureDependencyInstances(contextC);

      final connectionC = databaseC.database;

      expectNewDependencyInstances(contextC, dependenciesA);

      expectNewDependencyInstances(contextC, dependenciesB);

      expect(connectionC, isNot(same(connectionA)));

      expect(connectionC, isNot(same(connectionB)));

      expect(databaseA.isOpen, isFalse);
      expect(databaseB.isOpen, isFalse);

      expect(connectionA.isOpen, isFalse);
      expect(connectionB.isOpen, isFalse);

      expect(shellStateA.mounted, isFalse);
      expect(shellStateB.mounted, isFalse);

      // Persisted English must override
      // the preferred Vietnamese startup locale.

      expectProductionPreferenceRuntime(
        tester,
        locale: const Locale('en'),
        themeMode: ThemeMode.system,
        position: LandscapeNavigationPosition.right,
      );

      expectProductionRailPosition(tester, LandscapeNavigationPosition.right);

      expectProductionDestination(tester, AppDestination.planner);

      await openProductionSettings(tester);

      await expectProductionPreferenceSelectors(
        tester,
        locale: const Locale('en'),
        themeMode: ThemeMode.system,
        position: LandscapeNavigationPosition.right,
      );

      expectSameDependencyInstances(
        tester.element(productionSettingsScreen()),
        dependenciesC,
      );

      await closeProductionSettings(tester);

      await resizeProductionViewport(tester, const Size(393, 850));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);

      expectProductionDestination(tester, AppDestination.planner);

      expectSameDependencyInstances(applicationContext(tester), dependenciesC);

      await tester.runAsync(() async {
        expect(await readMetadata(connectionC), originalMetadata);

        await DatabaseSchema.validateSystemData(connectionC);
      });

      expect(databaseC.openCalls, 1);
      expect(databaseC.openInvocations, 1);

      expect(tester.takeException(), isNull);

      // ==============================================
      // Final cleanup
      // ==============================================

      await disposeBootstrap(tester, databaseC);

      expect(databaseA.isOpen, isFalse);
      expect(databaseB.isOpen, isFalse);
      expect(databaseC.isOpen, isFalse);

      expect(connectionA.isOpen, isFalse);
      expect(connectionB.isOpen, isFalse);
      expect(connectionC.isOpen, isFalse);

      expect(productionShell(), findsNothing);

      expect(tester.takeException(), isNull);
    },
  );

  // --------------------------------------------------
  // PSI-09 - Default currency persistence across cold restart
  // --------------------------------------------------

  testWidgets('PSI-09: default currency selected in UI survives cold restart', (
    tester,
  ) async {
    final databaseA = await startProductionShell(tester);
    final contextA = applicationContext(tester);
    final dependenciesA = captureDependencyInstances(contextA);
    final connectionA = databaseA.database;
    final shellStateA = tester.state(productionShell());
    final settingsA = contextA.read<AppSettings>();

    expect(settingsA.defaultCurrency, 'USD');
    late Map<String, String> originalMetadata;
    late List<Map<String, Object?>> originalGroups;
    await tester.runAsync(() async {
      originalMetadata = await readMetadata(connectionA);
      expect(originalMetadata[SettingsMetadataKeys.defaultCurrency], 'USD');
      originalGroups = await connectionA.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id',
      );
      await DatabaseSchema.validateSystemData(connectionA);
    });

    final tile = productionSettingsPreference('settings-default-currency');
    final dialog = find.byKey(
      const ValueKey('settings-default-currency-dialog'),
    );
    final input = find.byKey(const ValueKey('settings-default-currency-input'));
    final save = find.byKey(const ValueKey('settings-default-currency-save'));
    final cancel = find.byKey(
      const ValueKey('settings-default-currency-cancel'),
    );

    Future<void> expectCurrencyTile(String value) async {
      await ensureProductionPreferenceVisible(tester, tile, scrollDelta: 100);
      expect(
        find.descendant(of: tile, matching: find.text(value)),
        findsOneWidget,
      );
      final control = tester.widget<ListTile>(tile);
      expect(control.enabled, isTrue);
      expect(control.onTap, isNotNull);
    }

    await openProductionSettings(tester);
    await expectCurrencyTile('USD');
    await tester.tap(tile.hitTestable());
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, 'USD');
    expect(tester.widget<TextButton>(save).onPressed, isNull);

    await tester.enterText(input, 'eur');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, 'EUR');
    expect(tester.widget<TextButton>(save).onPressed, isNotNull);
    await tester.ensureVisible(save);
    await tester.tap(save.hitTestable());
    await tester.pumpAndSettle();

    await waitForProductionPreferenceCommit(tester, () {
      final control = tester.widget<ListTile>(tile);
      return settingsA.defaultCurrency == 'EUR' &&
          control.enabled &&
          control.onTap != null &&
          dialog.evaluate().isEmpty;
    }, description: 'production default currency commit: EUR');
    await expectCurrencyTile('EUR');
    expectSameDependencyInstances(
      tester.element(productionSettingsScreen()),
      dependenciesA,
    );
    expect(tester.state(productionShell()), same(shellStateA));
    expect(databaseA.database, same(connectionA));
    expect(databaseA.openCalls, 1);
    expect(databaseA.openInvocations, 1);
    expectProductionPreferenceRuntime(
      tester,
      locale: const Locale('en'),
      themeMode: ThemeMode.system,
      position: LandscapeNavigationPosition.right,
    );

    final committedMetadata = {
      ...originalMetadata,
      SettingsMetadataKeys.defaultCurrency: 'EUR',
    };
    await tester.runAsync(() async {
      expect(await readMetadata(connectionA), committedMetadata);
      expect(
        await connectionA.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id',
        ),
        originalGroups,
      );
      await DatabaseSchema.validateSystemData(connectionA);
    });
    await closeProductionSettings(tester);

    final databaseB = await restartProductionShell(
      tester,
      databaseA,
      preferredLocale: const Locale('vi'),
    );
    final contextB = applicationContext(tester);
    final connectionB = databaseB.database;
    final dependenciesB = captureDependencyInstances(contextB);
    expectNewDependencyInstances(contextB, dependenciesA);
    expect(contextB.read<AppSettings>().defaultCurrency, 'EUR');
    expectProductionPreferenceRuntime(
      tester,
      locale: const Locale('en'),
      themeMode: ThemeMode.system,
      position: LandscapeNavigationPosition.right,
    );

    await openProductionSettings(tester);
    await expectCurrencyTile('EUR');
    await tester.tap(tile.hitTestable());
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, 'EUR');
    expect(tester.widget<TextButton>(save).onPressed, isNull);
    await tester.tap(cancel.hitTestable());
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    await expectCurrencyTile('EUR');
    expectSameDependencyInstances(
      tester.element(productionSettingsScreen()),
      dependenciesB,
    );
    await closeProductionSettings(tester);
    await tester.runAsync(() async {
      expect(await readMetadata(connectionB), committedMetadata);
      expect(
        await connectionB.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id',
        ),
        originalGroups,
      );
      await DatabaseSchema.validateSystemData(connectionB);
    });
    expect(databaseB.openCalls, 1);
    expect(databaseB.openInvocations, 1);
    await disposeBootstrap(tester, databaseB);
    expect(databaseA.isOpen, isFalse);
    expect(databaseB.isOpen, isFalse);
    expect(connectionA.isOpen, isFalse);
    expect(connectionB.isOpen, isFalse);
    expect(productionShell(), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
