import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/settings/landscape_navigation_position.dart';
import 'package:my_look_planner/settings/settings_initializer.dart';
import 'package:my_look_planner/settings/settings_metadata_keys.dart';

// --------------------------------------------------
// Test-only metadata repository
// --------------------------------------------------

class ControlledMetadataRepository extends MetadataRepository {
  ControlledMetadataRepository(super.appDatabase);

  String? failingReadKey;
  String? failingWriteKey;

  final List<String> readAttempts = [];
  final List<String> writeAttempts = [];

  @override
  Future<String?> getValue(String key) async {
    readAttempts.add(key);

    if (key == failingReadKey) {
      throw StateError('Simulated metadata read failure.');
    }

    return super.getValue(key);
  }

  @override
  Future<void> setValue(String key, String value) async {
    writeAttempts.add(key);

    if (key == failingWriteKey) {
      throw StateError('Simulated metadata write failure.');
    }

    await super.setValue(key, value);
  }
}

// --------------------------------------------------
// Settings initializer tests
// --------------------------------------------------

void main() {
  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late ControlledMetadataRepository repository;
  late SettingsInitializer initializer;

  const themeKey = SettingsMetadataKeys.themeMode;
  const navigationKey = SettingsMetadataKeys.landscapeNavigationPosition;
  const currencyKey = SettingsMetadataKeys.defaultCurrency;
  const languageKey = SettingsMetadataKeys.language;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_settings_initializer_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'mlp.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
      onValidate: DatabaseSchema.validateSystemData,
    );

    await appDatabase.open();

    repository = ControlledMetadataRepository(appDatabase);

    initializer = SettingsInitializer(repository);
  });

  tearDown(() async {
    await appDatabase.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  // --------------------------------------------------
  // Test helpers
  // --------------------------------------------------

  Future<void> seedSettings({
    String theme = 'system',
    String navigation = 'right',
    String currency = 'USD',
  }) async {
    await repository.setValue(themeKey, theme);
    await repository.setValue(navigationKey, navigation);
    await repository.setValue(currencyKey, currency);

    repository.readAttempts.clear();
    repository.writeAttempts.clear();
  }

  void expectDefaults(InitializedSettings settings) {
    expect(settings.themeMode, ThemeMode.system);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.right,
    );

    expect(settings.defaultCurrency, 'USD');
  }

  Future<void> expectPersistedDefaults() async {
    expect(await repository.getValue(themeKey), 'system');
    expect(await repository.getValue(navigationKey), 'right');
    expect(await repository.getValue(currencyKey), 'USD');
  }

  // --------------------------------------------------
  // Fresh initialization and valid values
  // --------------------------------------------------

  test('SIT-01 - Initialize fresh settings', () async {
    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expectDefaults(settings);

    await expectPersistedDefaults();

    expect(repository.writeAttempts, [themeKey, navigationKey, currencyKey]);

    // Language is initialized separately.
    expect(await repository.getValue(languageKey), isNull);
  });

  test('SIT-02 - Restore light, left and USD', () async {
    await seedSettings(theme: 'light', navigation: 'left', currency: 'USD');

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(settings.themeMode, ThemeMode.light);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.left,
    );

    expect(settings.defaultCurrency, 'USD');

    expect(repository.writeAttempts, isEmpty);
  });

  test('SIT-03 - Restore dark, right and VND', () async {
    await seedSettings(theme: 'dark', navigation: 'right', currency: 'VND');

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(settings.themeMode, ThemeMode.dark);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.right,
    );

    expect(settings.defaultCurrency, 'VND');

    expect(repository.writeAttempts, isEmpty);
  });

  test('SIT-04 - Preserve valid default values', () async {
    await seedSettings();

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expectDefaults(settings);

    expect(repository.writeAttempts, isEmpty);

    await expectPersistedDefaults();
  });

  // --------------------------------------------------
  // Invalid value recovery
  // --------------------------------------------------

  test('SIT-05 - Recover invalid theme mode', () async {
    await seedSettings(theme: 'DARK');

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(settings.themeMode, ThemeMode.system);

    expect(await repository.getValue(themeKey), 'system');

    expect(repository.writeAttempts, [themeKey]);
  });

  test('SIT-06 - Recover invalid navigation position', () async {
    await seedSettings(navigation: 'center');

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.right,
    );

    expect(await repository.getValue(navigationKey), 'right');

    expect(repository.writeAttempts, [navigationKey]);
  });

  test('SIT-07 - Recover whitespace-only currency', () async {
    await seedSettings(currency: '   ');

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(settings.defaultCurrency, 'USD');

    expect(await repository.getValue(currencyKey), 'USD');

    expect(repository.writeAttempts, [currencyKey]);
  });

  test('SIT-08 - Recover oversized currency', () async {
    await seedSettings(currency: 'ABCDEFGHIJKLM');

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(settings.defaultCurrency, 'USD');

    expect(await repository.getValue(currencyKey), 'USD');

    expect(repository.writeAttempts, [currencyKey]);
  });

  test('SIT-09 - Normalize valid custom currency', () async {
    await seedSettings(currency: 'Custom Token');
    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(settings.defaultCurrency, 'CUSTOM TOKEN');
    expect(await repository.getValue(currencyKey), 'CUSTOM TOKEN');
    expect(repository.writeAttempts, [currencyKey]);
  });

  test('SIT-10 - Preserve exact currency value', () async {
    const currency = '  USD  ';

    await seedSettings(currency: currency);

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(settings.defaultCurrency, currency);

    expect(await repository.getValue(currencyKey), currency);

    expect(repository.writeAttempts, isEmpty);
  });

  // --------------------------------------------------
  // Partial initialization and idempotency
  // --------------------------------------------------

  test('SIT-11 - Initialize partially missing settings', () async {
    await repository.setValue(themeKey, 'dark');

    repository.writeAttempts.clear();

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(settings.themeMode, ThemeMode.dark);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.right,
    );

    expect(settings.defaultCurrency, 'USD');

    expect(repository.writeAttempts, [navigationKey, currencyKey]);

    expect(await repository.getValue(themeKey), 'dark');
    expect(await repository.getValue(navigationKey), 'right');
    expect(await repository.getValue(currencyKey), 'USD');
  });

  test('SIT-12 - Repeated initialization is idempotent', () async {
    final first = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expectDefaults(first);

    expect(repository.writeAttempts.length, 3);

    repository.writeAttempts.clear();

    final second = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expectDefaults(second);

    expect(repository.writeAttempts, isEmpty);

    await expectPersistedDefaults();
  });

  // --------------------------------------------------
  // Existing data preservation
  // --------------------------------------------------

  test('SIT-13 - Preserve unrelated metadata', () async {
    await repository.setValue(languageKey, 'vi');

    await repository.setValue('customMetadata', 'preserve me');

    await repository.setValue('settings.futurePreference', 'future value');

    await appDatabase.database.update(
      DatabaseSchema.metadataTable,
      {'value': '500'},
      where: 'key = ?',
      whereArgs: [DatabaseSchema.nextObjectIdKey],
    );

    await initializer.initialize(preferredLocale: const Locale('en'));

    expect(await repository.getValue(languageKey), 'vi');

    expect(await repository.getValue('customMetadata'), 'preserve me');

    expect(
      await repository.getValue('settings.futurePreference'),
      'future value',
    );

    expect(await repository.getValue(DatabaseSchema.nextObjectIdKey), '500');

    expect(await repository.getValue(DatabaseSchema.nextPlanIdKey), '1');

    await DatabaseSchema.validateSystemData(appDatabase.database);
  });

  test('SIT-14 - Preserve existing group configuration', () async {
    await appDatabase.database.update(
      DatabaseSchema.configurationTable,
      {'enabled': 0},
      where: 'group_id = ?',
      whereArgs: ['hair'],
    );

    final before = await appDatabase.database.query(
      DatabaseSchema.configurationTable,
      orderBy: 'group_id',
    );

    await initializer.initialize(preferredLocale: const Locale('en'));

    final after = await appDatabase.database.query(
      DatabaseSchema.configurationTable,
      orderBy: 'group_id',
    );

    expect(after, equals(before));

    expect(after.length, 10);
  });

  test('SIT-15 - Restore settings after database reopening', () async {
    await seedSettings(theme: 'dark', navigation: 'left', currency: 'EUR');

    await initializer.initialize(preferredLocale: const Locale('en'));

    await appDatabase.close();

    await appDatabase.open();

    final reopenedRepository = ControlledMetadataRepository(appDatabase);

    final reopenedInitializer = SettingsInitializer(reopenedRepository);

    final settings = await reopenedInitializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expect(settings.themeMode, ThemeMode.dark);

    expect(
      settings.landscapeNavigationPosition,
      LandscapeNavigationPosition.left,
    );

    expect(settings.defaultCurrency, 'EUR');

    expect(reopenedRepository.writeAttempts, isEmpty);
  });

  // --------------------------------------------------
  // Failure propagation and retry
  // --------------------------------------------------

  test('SIT-16 - Propagate metadata read failure', () async {
    repository.failingReadKey = themeKey;

    await expectLater(
      initializer.initialize(preferredLocale: const Locale('en')),
      throwsA(isA<StateError>()),
    );

    expect(repository.readAttempts, [themeKey]);

    expect(repository.writeAttempts, isEmpty);

    repository.failingReadKey = null;

    expect(await repository.getValue(themeKey), isNull);
    expect(await repository.getValue(navigationKey), isNull);
    expect(await repository.getValue(currencyKey), isNull);
  });

  test('SIT-17 - Propagate metadata write failure', () async {
    repository.failingWriteKey = themeKey;

    await expectLater(
      initializer.initialize(preferredLocale: const Locale('en')),
      throwsA(isA<StateError>()),
    );

    expect(repository.writeAttempts, [themeKey]);

    expect(repository.readAttempts, [themeKey]);

    expect(await repository.getValue(themeKey), isNull);
    expect(await repository.getValue(navigationKey), isNull);
    expect(await repository.getValue(currencyKey), isNull);
  });

  test('SIT-18 - Retry after partial initialization', () async {
    repository.failingWriteKey = navigationKey;

    await expectLater(
      initializer.initialize(preferredLocale: const Locale('en')),
      throwsA(isA<StateError>()),
    );

    expect(await repository.getValue(themeKey), 'system');

    expect(await repository.getValue(navigationKey), isNull);

    expect(await repository.getValue(currencyKey), isNull);

    repository.failingWriteKey = null;

    repository.writeAttempts.clear();

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expectDefaults(settings);

    expect(repository.writeAttempts, [navigationKey, currencyKey]);

    await expectPersistedDefaults();
  });

  test('SIT-19 - Propagate recovery write failure', () async {
    await seedSettings(theme: 'invalid');

    repository.failingWriteKey = themeKey;

    await expectLater(
      initializer.initialize(preferredLocale: const Locale('en')),
      throwsA(isA<StateError>()),
    );

    expect(await repository.getValue(themeKey), 'invalid');

    expect(repository.writeAttempts, [themeKey]);

    repository.failingWriteKey = null;

    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );

    expectDefaults(settings);

    await expectPersistedDefaults();
  });

  test('SIT-20 - Propagate closed database failure', () async {
    await appDatabase.close();

    await expectLater(
      initializer.initialize(preferredLocale: const Locale('en')),
      throwsA(isA<StateError>()),
    );

    expect(repository.writeAttempts, isEmpty);
  });

  test('SIT-21 - Fresh Vietnamese OS defaults to VND', () async {
    await repository.setValue(languageKey, 'en');
    final settings = await initializer.initialize(
      preferredLocale: const Locale('vi', 'VN'),
    );
    expect(settings.defaultCurrency, 'VND');
    expect(await repository.getValue(currencyKey), 'VND');
    expect(await repository.getValue(languageKey), 'en');
  });

  test('SIT-22 - Non-Vietnamese OS defaults to USD', () async {
    await repository.setValue(languageKey, 'vi');
    final settings = await initializer.initialize(
      preferredLocale: const Locale('ja', 'JP'),
    );
    expect(settings.defaultCurrency, 'USD');
    expect(await repository.getValue(currencyKey), 'USD');
    expect(await repository.getValue(languageKey), 'vi');
  });

  test('SIT-23 - Repair legacy empty currency', () async {
    await seedSettings(currency: '');
    final settings = await initializer.initialize(
      preferredLocale: const Locale('vi'),
    );
    expect(settings.defaultCurrency, 'VND');
    expect(await repository.getValue(currencyKey), 'VND');
    expect(repository.writeAttempts, [currencyKey]);
  });

  test('SIT-24 - Preserve currency after OS locale changes', () async {
    await initializer.initialize(preferredLocale: const Locale('vi'));
    repository.writeAttempts.clear();
    final settings = await initializer.initialize(
      preferredLocale: const Locale('en'),
    );
    expect(settings.defaultCurrency, 'VND');
    expect(await repository.getValue(currencyKey), 'VND');
    expect(repository.writeAttempts, isEmpty);
  });
}
