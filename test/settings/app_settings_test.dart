import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/settings/app_settings.dart';
import 'package:my_look_planner/settings/landscape_navigation_position.dart';
import 'package:my_look_planner/settings/settings_initializer.dart';
import 'package:my_look_planner/settings/settings_metadata_keys.dart';

// --------------------------------------------------
// Test-only controlled metadata repository
// --------------------------------------------------

class ControlledMetadataRepository extends MetadataRepository {
  ControlledMetadataRepository(super.appDatabase);

  String? failingWriteKey;

  String? blockedWriteKey;

  final List<(String, String)> writeAttempts = [];

  final Completer<void> writeStarted = Completer<void>();

  final Completer<void> writeRelease = Completer<void>();

  @override
  Future<void> setValue(String key, String value) async {
    writeAttempts.add((key, value));

    if (key == blockedWriteKey) {
      if (!writeStarted.isCompleted) {
        writeStarted.complete();
      }

      await writeRelease.future;
    }

    if (key == failingWriteKey) {
      throw StateError('Simulated metadata write failure.');
    }

    await super.setValue(key, value);
  }

  void releaseWrite() {
    if (!writeRelease.isCompleted) {
      writeRelease.complete();
    }
  }
}

// --------------------------------------------------
// AppSettings tests
// --------------------------------------------------

void main() {
  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late ControlledMetadataRepository repository;
  late AppSettings settings;

  late int notifications;
  late bool settingsDisposed;

  const themeKey = SettingsMetadataKeys.themeMode;
  const navigationKey = SettingsMetadataKeys.landscapeNavigationPosition;
  const currencyKey = SettingsMetadataKeys.defaultCurrency;
  const languageKey = SettingsMetadataKeys.language;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('mlp_app_settings_');

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'mlp.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
      onValidate: DatabaseSchema.validateSystemData,
    );

    await appDatabase.open();

    repository = ControlledMetadataRepository(appDatabase);

    final initialSettings = await SettingsInitializer(repository)
        .initialize(preferredLocale: const Locale('en'));

    repository.writeAttempts.clear();

    settings = AppSettings(
      metadataRepository: repository,
      initialSettings: initialSettings,
    );

    notifications = 0;
    settingsDisposed = false;

    settings.addListener(() {
      notifications++;
    });
  });

  void disposeSettings() {
    if (!settingsDisposed) {
      settings.dispose();

      settingsDisposed = true;
    }
  }

  tearDown(() async {
    repository.releaseWrite();

    disposeSettings();

    await appDatabase.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  // --------------------------------------------------
  // Initial runtime state
  // --------------------------------------------------

  test('AST-01 - Initial runtime state', () {
    expect(settings.themeMode, ThemeMode.system);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.right,
    );

    expect(settings.defaultCurrency, 'USD');

    expect(notifications, 0);

    expect(repository.writeAttempts, isEmpty);
  });

  test('AST-02 - Restore non-default initial state', () async {
    await repository.setValue(themeKey, 'dark');
    await repository.setValue(navigationKey, 'left');
    await repository.setValue(currencyKey, 'EUR');

    final initialSettings = await SettingsInitializer(repository)
        .initialize(preferredLocale: const Locale('en'));

    repository.writeAttempts.clear();

    final restoredSettings = AppSettings(
      metadataRepository: repository,
      initialSettings: initialSettings,
    );

    addTearDown(restoredSettings.dispose);

    expect(restoredSettings.themeMode, ThemeMode.dark);

    expect(
      restoredSettings.landscapeNavigationPosition,
      LandscapeNavigationPosition.left,
    );

    expect(restoredSettings.defaultCurrency, 'EUR');

    expect(repository.writeAttempts, isEmpty);
  });

  // --------------------------------------------------
  // Successful persistence
  // --------------------------------------------------

  test('AST-03 - Persist theme mode', () async {
    await settings.setThemeMode(ThemeMode.dark);

    expect(settings.themeMode, ThemeMode.dark);

    expect(await repository.getValue(themeKey), 'dark');

    expect(repository.writeAttempts, [(themeKey, 'dark')]);

    expect(notifications, 1);
  });

  test('AST-04 - Persist landscape navigation', () async {
    await settings.setLandscapeNavigationPosition(
      LandscapeNavigationPosition.left,
    );

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.left,
    );

    expect(await repository.getValue(navigationKey), 'left');

    expect(repository.writeAttempts, [(navigationKey, 'left')]);

    expect(notifications, 1);
  });

  test('AST-05 - Persist default currency', () async {
    await settings.setDefaultCurrency('vNd');

    expect(settings.defaultCurrency, 'VND');
    expect(await repository.getValue(currencyKey), 'VND');
    expect(repository.writeAttempts, [(currencyKey, 'VND')]);
    expect(notifications, 1);
  });

  test('AST-06 - Replace default currency without clearing', () async {
    await settings.setDefaultCurrency('VND');
    await settings.setDefaultCurrency('EUR');

    expect(settings.defaultCurrency, 'EUR');
    expect(await repository.getValue(currencyKey), 'EUR');
    expect(repository.writeAttempts, [
      (currencyKey, 'VND'),
      (currencyKey, 'EUR'),
    ]);
    expect(notifications, 2);
  });

  test('AST-07 - Normalize custom currency and preserve spaces', () async {
    await settings.setDefaultCurrency('  Token  ');
    const currency = '  TOKEN  ';

    expect(settings.defaultCurrency, currency);
    expect(await repository.getValue(currencyKey), currency);
    expect(repository.writeAttempts, [(currencyKey, currency)]);
    expect(notifications, 1);
  });

  // --------------------------------------------------
  // Currency validation
  // --------------------------------------------------

  test('AST-08 - Reject empty currency', () async {
    await expectLater(
      settings.setDefaultCurrency(''),
      throwsA(isA<ArgumentError>()),
    );

    expect(settings.defaultCurrency, 'USD');

    expect(await repository.getValue(currencyKey), 'USD');

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  test('AST-09 - Reject whitespace-only currency', () async {
    await expectLater(
      settings.setDefaultCurrency('   '),
      throwsA(isA<ArgumentError>()),
    );

    expect(settings.defaultCurrency, 'USD');

    expect(await repository.getValue(currencyKey), 'USD');

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  test('AST-10 - Reject oversized currency', () async {
    await expectLater(
      settings.setDefaultCurrency('ABCDEFGHIJKLM'),
      throwsA(isA<ArgumentError>()),
    );

    expect(settings.defaultCurrency, 'USD');

    expect(await repository.getValue(currencyKey), 'USD');

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  // --------------------------------------------------
  // No-op mutations
  // --------------------------------------------------

  test('AST-11 - Theme no-op', () async {
    await settings.setThemeMode(ThemeMode.system);

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  test('AST-12 - Navigation no-op', () async {
    await settings.setLandscapeNavigationPosition(
      LandscapeNavigationPosition.right,
    );

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  test('AST-13 - Currency no-op after normalization', () async {
    await settings.setDefaultCurrency('USD');
    await settings.setDefaultCurrency('usd');

    expect(settings.defaultCurrency, 'USD');
    expect(repository.writeAttempts, isEmpty);
    expect(notifications, 0);
  });

  // --------------------------------------------------
  // Commit-first behavior
  // --------------------------------------------------

  test('AST-14 - Publish state only after persistence', () async {
    repository.blockedWriteKey = themeKey;

    final operation = settings.setThemeMode(ThemeMode.dark);

    await repository.writeStarted.future;

    expect(settings.themeMode, ThemeMode.system);

    expect(await repository.getValue(themeKey), 'system');

    expect(notifications, 0);

    repository.releaseWrite();

    await operation;

    expect(settings.themeMode, ThemeMode.dark);

    expect(await repository.getValue(themeKey), 'dark');

    expect(notifications, 1);
  });

  // --------------------------------------------------
  // Persistence failures
  // --------------------------------------------------

  test('AST-15 - Theme write failure', () async {
    repository.failingWriteKey = themeKey;

    await expectLater(
      settings.setThemeMode(ThemeMode.dark),
      throwsA(isA<StateError>()),
    );

    expect(settings.themeMode, ThemeMode.system);

    expect(await repository.getValue(themeKey), 'system');

    expect(notifications, 0);
  });

  test('AST-16 - Navigation write failure', () async {
    repository.failingWriteKey = navigationKey;

    await expectLater(
      settings.setLandscapeNavigationPosition(LandscapeNavigationPosition.left),
      throwsA(isA<StateError>()),
    );

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.right,
    );

    expect(await repository.getValue(navigationKey), 'right');

    expect(notifications, 0);
  });

  test('AST-17 - Currency write failure', () async {
    await settings.setDefaultCurrency('USD');

    notifications = 0;

    repository.failingWriteKey = currencyKey;

    await expectLater(
      settings.setDefaultCurrency('VND'),
      throwsA(isA<StateError>()),
    );

    expect(settings.defaultCurrency, 'USD');

    expect(await repository.getValue(currencyKey), 'USD');

    expect(notifications, 0);
  });

  test('AST-18 - Queue recovery after failure', () async {
    repository.blockedWriteKey = themeKey;
    repository.failingWriteKey = themeKey;

    final first = settings.setThemeMode(ThemeMode.dark);

    final firstFailure = expectLater(first, throwsA(isA<StateError>()));

    await repository.writeStarted.future;

    repository.releaseWrite();

    await firstFailure;

    repository.failingWriteKey = null;

    await settings.setThemeMode(ThemeMode.light);

    expect(settings.themeMode, ThemeMode.light);

    expect(await repository.getValue(themeKey), 'light');

    expect(notifications, 1);

    expect(repository.writeAttempts, [(themeKey, 'dark'), (themeKey, 'light')]);
  });

  // --------------------------------------------------
  // Concurrent mutations
  // --------------------------------------------------

  test('AST-19 - Concurrent theme mutations', () async {
    repository.blockedWriteKey = themeKey;

    final first = settings.setThemeMode(ThemeMode.dark);

    await repository.writeStarted.future;

    final second = settings.setThemeMode(ThemeMode.system);

    expect(settings.themeMode, ThemeMode.system);

    expect(repository.writeAttempts, [(themeKey, 'dark')]);

    repository.releaseWrite();

    await Future.wait([first, second]);

    expect(settings.themeMode, ThemeMode.system);

    expect(await repository.getValue(themeKey), 'system');

    expect(repository.writeAttempts, [
      (themeKey, 'dark'),
      (themeKey, 'system'),
    ]);

    expect(notifications, 2);
  });

  test('AST-20 - Concurrent navigation mutations', () async {
    repository.blockedWriteKey = navigationKey;

    final first = settings.setLandscapeNavigationPosition(
      LandscapeNavigationPosition.left,
    );

    await repository.writeStarted.future;

    final second = settings.setLandscapeNavigationPosition(
      LandscapeNavigationPosition.right,
    );

    repository.releaseWrite();

    await Future.wait([first, second]);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.right,
    );

    expect(await repository.getValue(navigationKey), 'right');

    expect(repository.writeAttempts, [
      (navigationKey, 'left'),
      (navigationKey, 'right'),
    ]);

    expect(notifications, 2);
  });

  test('AST-21 - Concurrent currency mutations', () async {
    repository.blockedWriteKey = currencyKey;

    final first = settings.setDefaultCurrency('eur');
    await repository.writeStarted.future;

    final second = settings.setDefaultCurrency('vnd');
    final third = settings.setDefaultCurrency('usd');

    expect(settings.defaultCurrency, 'USD');
    expect(await repository.getValue(currencyKey), 'USD');
    expect(repository.writeAttempts, [(currencyKey, 'EUR')]);
    expect(notifications, 0);

    repository.releaseWrite();
    await Future.wait([first, second, third]);

    expect(settings.defaultCurrency, 'USD');
    expect(await repository.getValue(currencyKey), 'USD');
    expect(repository.writeAttempts, [
      (currencyKey, 'EUR'),
      (currencyKey, 'VND'),
      (currencyKey, 'USD'),
    ]);
    expect(notifications, 3);
  });

  test('AST-22 - Independent preference queues', () async {
    repository.blockedWriteKey = themeKey;

    final themeOperation = settings.setThemeMode(ThemeMode.dark);

    await repository.writeStarted.future;

    await settings.setLandscapeNavigationPosition(
      LandscapeNavigationPosition.left,
    );

    await settings.setDefaultCurrency('EUR');

    expect(settings.themeMode, ThemeMode.system);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.left,
    );

    expect(settings.defaultCurrency, 'EUR');

    expect(await repository.getValue(themeKey), 'system');

    expect(await repository.getValue(navigationKey), 'left');

    expect(await repository.getValue(currencyKey), 'EUR');

    expect(notifications, 2);

    repository.releaseWrite();

    await themeOperation;

    expect(settings.themeMode, ThemeMode.dark);

    expect(await repository.getValue(themeKey), 'dark');

    expect(notifications, 3);
  });

  test('AST-23 - Duplicate pending requests', () async {
    repository.blockedWriteKey = themeKey;

    final first = settings.setThemeMode(ThemeMode.dark);

    await repository.writeStarted.future;

    final second = settings.setThemeMode(ThemeMode.dark);

    repository.releaseWrite();

    await Future.wait([first, second]);

    expect(settings.themeMode, ThemeMode.dark);

    expect(await repository.getValue(themeKey), 'dark');

    expect(repository.writeAttempts, [(themeKey, 'dark')]);

    expect(notifications, 1);
  });

  // --------------------------------------------------
  // Dispose protection
  // --------------------------------------------------

  test('AST-24 - Reject mutations after disposal', () async {
    disposeSettings();

    await expectLater(
      settings.setThemeMode(ThemeMode.dark),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      settings.setLandscapeNavigationPosition(LandscapeNavigationPosition.left),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      settings.setDefaultCurrency('USD'),
      throwsA(isA<StateError>()),
    );

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  test('AST-25 - Disposal during persistence', () async {
    repository.blockedWriteKey = themeKey;

    final operation = settings.setThemeMode(ThemeMode.dark);

    await repository.writeStarted.future;

    disposeSettings();

    repository.releaseWrite();

    await operation;

    expect(await repository.getValue(themeKey), 'dark');

    expect(settings.themeMode, ThemeMode.system);

    expect(notifications, 0);
  });

  test('AST-26 - Disposal with queued mutations', () async {
    repository.blockedWriteKey = themeKey;

    final first = settings.setThemeMode(ThemeMode.dark);

    await repository.writeStarted.future;

    final second = settings.setThemeMode(ThemeMode.light);

    final secondFailure = expectLater(second, throwsA(isA<StateError>()));

    disposeSettings();

    repository.releaseWrite();

    await first;

    await secondFailure;

    expect(await repository.getValue(themeKey), 'dark');

    expect(repository.writeAttempts, [(themeKey, 'dark')]);

    expect(notifications, 0);
  });

  // --------------------------------------------------
  // Persistent data verification
  // --------------------------------------------------

  test('AST-27 - Restore settings after reopening', () async {
    await settings.setThemeMode(ThemeMode.dark);

    await settings.setLandscapeNavigationPosition(
      LandscapeNavigationPosition.left,
    );

    await settings.setDefaultCurrency('VND');

    disposeSettings();

    await appDatabase.close();

    await appDatabase.open();

    final reopenedRepository = MetadataRepository(appDatabase);

    final restoredSettings = await SettingsInitializer(reopenedRepository)
        .initialize(preferredLocale: const Locale('en'));

    expect(restoredSettings.themeMode, ThemeMode.dark);

    expect(
      restoredSettings.landscapeNavigationPosition,
      LandscapeNavigationPosition.left,
    );

    expect(restoredSettings.defaultCurrency, 'VND');
  });

  test('AST-28 - Preserve unrelated metadata', () async {
    await repository.setValue(languageKey, 'vi');

    await repository.setValue('customMetadata', 'preserve me');

    await settings.setThemeMode(ThemeMode.dark);

    await settings.setLandscapeNavigationPosition(
      LandscapeNavigationPosition.left,
    );

    await settings.setDefaultCurrency('EUR');

    expect(await repository.getValue(languageKey), 'vi');

    expect(await repository.getValue('customMetadata'), 'preserve me');

    expect(await repository.getValue(DatabaseSchema.nextObjectIdKey), '1');

    expect(await repository.getValue(DatabaseSchema.nextPlanIdKey), '1');

    await DatabaseSchema.validateSystemData(appDatabase.database);
  });
}
