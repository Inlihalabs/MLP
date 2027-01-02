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
import 'package:my_look_planner/screens/foundation_screen.dart';
import 'package:my_look_planner/screens/startup_error_screen.dart';
import 'package:my_look_planner/settings/app_settings.dart';
import 'package:my_look_planner/settings/group_configuration_state.dart';
import 'package:my_look_planner/settings/landscape_navigation_position.dart';
import 'package:my_look_planner/settings/settings_metadata_keys.dart';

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

    expect(find.byType(FoundationScreen), findsOneWidget);

    expect(find.byType(StartupErrorScreen), findsNothing);

    expect(find.byType(CircularProgressIndicator), findsNothing);
  }

  void expectFailed(BootstrapTestDatabase database) {
    expect(database.isOpen, isTrue);

    expect(find.byType(StartupErrorScreen), findsOneWidget);

    expect(find.byType(MyLookPlannerApp), findsNothing);

    expect(find.byType(FoundationScreen), findsNothing);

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
    return tester.element(find.byType(FoundationScreen));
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

    expect(find.byType(FoundationScreen), findsNothing);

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

      expect(settings.defaultCurrency, isNull);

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

    expect(settings.defaultCurrency, isNull);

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
        SettingsMetadataKeys.defaultCurrency: '',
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
          SettingsMetadataKeys.defaultCurrency: '',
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

    expect(settings.defaultCurrency, isNull);

    expect(groups.enabledCount, 10);

    expect(groups.isSynchronized, isTrue);

    await tester.runAsync(() async {
      final completedMetadata = await readMetadata(database.database);

      expect(completedMetadata, {
        ...partialMetadata,
        SettingsMetadataKeys.defaultCurrency: '',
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
}
