import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/localization/app_localizations.dart';
import 'package:my_look_planner/settings/settings_metadata_keys.dart';

// --------------------------------------------------
// Test-only controlled metadata repository
// --------------------------------------------------

class ControlledMetadataRepository extends MetadataRepository {
  ControlledMetadataRepository(super.appDatabase);

  bool failRead = false;
  bool failWrite = false;
  bool blockNextWrite = false;

  String? failingWriteValue;

  final List<String> readAttempts = [];

  final List<(String, String)> writeAttempts = [];

  final Completer<void> writeStarted = Completer<void>();

  final Completer<void> writeRelease = Completer<void>();

  @override
  Future<String?> getValue(String key) async {
    readAttempts.add(key);

    if (failRead) {
      throw StateError('Simulated metadata read failure.');
    }

    return super.getValue(key);
  }

  @override
  Future<void> setValue(String key, String value) async {
    writeAttempts.add((key, value));

    if (blockNextWrite) {
      blockNextWrite = false;

      writeStarted.complete();

      await writeRelease.future;
    }

    if (failWrite || value == failingWriteValue) {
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
// Language persistence tests
// --------------------------------------------------

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late ControlledMetadataRepository repository;
  late AppLocalizations localizations;

  late int notifications;
  late bool localizationsDisposed;

  const languageKey = SettingsMetadataKeys.language;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_language_persistence_',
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

    localizations = AppLocalizations(metadataRepository: repository);

    notifications = 0;
    localizationsDisposed = false;

    localizations.addListener(() {
      notifications++;
    });
  });

  void disposeLocalizations() {
    if (!localizationsDisposed) {
      localizations.dispose();

      localizationsDisposed = true;
    }
  }

  Future<void> seedLanguage(String value) async {
    await repository.setValue(languageKey, value);

    repository.writeAttempts.clear();
  }

  Future<void> initializeEnglish() async {
    await localizations.initialize(preferredLocale: const Locale('en'));

    repository.readAttempts.clear();
    repository.writeAttempts.clear();

    notifications = 0;
  }

  void expectLanguage(String languageCode) {
    expect(localizations.currentLanguageCode, languageCode);

    expect(
      localizations.t('common.save'),
      languageCode == 'vi' ? 'Lưu' : 'Save',
    );
  }

  tearDown(() async {
    repository.releaseWrite();

    disposeLocalizations();

    await appDatabase.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  // --------------------------------------------------
  // Language initialization
  // --------------------------------------------------

  test('LPT-01 - Fresh English initialization', () async {
    await localizations.initialize(preferredLocale: const Locale('en'));

    expect(localizations.isInitialized, isTrue);

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, [(languageKey, 'en')]);

    expect(notifications, 1);
  });

  test('LPT-02 - Fresh Vietnamese initialization', () async {
    await localizations.initialize(preferredLocale: const Locale('vi', 'VN'));

    expect(localizations.isInitialized, isTrue);

    expectLanguage('vi');

    expect(await repository.getValue(languageKey), 'vi');

    expect(repository.writeAttempts, [(languageKey, 'vi')]);

    expect(notifications, 1);
  });

  test('LPT-03 - Unsupported device language', () async {
    await localizations.initialize(preferredLocale: const Locale('ja'));

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, [(languageKey, 'en')]);
  });

  test('LPT-04 - Restore saved English', () async {
    await seedLanguage('en');

    await localizations.initialize(preferredLocale: const Locale('vi'));

    expectLanguage('en');

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 1);
  });

  test('LPT-05 - Restore saved Vietnamese', () async {
    await seedLanguage('vi');

    await localizations.initialize(preferredLocale: const Locale('en'));

    expectLanguage('vi');

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 1);
  });

  test('LPT-06 - Recover invalid stored language', () async {
    await seedLanguage('unknown');

    await localizations.initialize(preferredLocale: const Locale('vi'));

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, [(languageKey, 'en')]);
  });

  test('LPT-07 - Recover empty stored language', () async {
    await seedLanguage('');

    await localizations.initialize(preferredLocale: const Locale('vi'));

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, [(languageKey, 'en')]);
  });

  test('LPT-08 - Case-sensitive language metadata', () async {
    await seedLanguage('VI');

    await localizations.initialize(preferredLocale: const Locale('vi'));

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, [(languageKey, 'en')]);
  });

  test('LPT-09 - Initialization idempotency', () async {
    await initializeEnglish();

    await localizations.initialize(preferredLocale: const Locale('vi'));

    expectLanguage('en');

    expect(repository.readAttempts, isEmpty);

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  // --------------------------------------------------
  // Initialization failures
  // --------------------------------------------------

  test('LPT-10 - Initialization read failure', () async {
    repository.failRead = true;

    await expectLater(localizations.initialize(), throwsA(isA<StateError>()));

    expect(localizations.isInitialized, isFalse);

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);

    repository.failRead = false;

    expect(await repository.getValue(languageKey), isNull);
  });

  test('LPT-11 - Initialization write failure', () async {
    repository.failWrite = true;

    await expectLater(
      localizations.initialize(preferredLocale: const Locale('vi')),
      throwsA(isA<StateError>()),
    );

    expect(localizations.isInitialized, isFalse);

    expect(localizations.currentLanguageCode, 'en');

    expect(localizations.t('common.save'), 'common.save');

    expect(await repository.getValue(languageKey), isNull);

    expect(notifications, 0);
  });

  test('LPT-12 - Retry failed initialization', () async {
    repository.failWrite = true;

    await expectLater(
      localizations.initialize(preferredLocale: const Locale('vi')),
      throwsA(isA<StateError>()),
    );

    repository.failWrite = false;

    await localizations.initialize(preferredLocale: const Locale('vi'));

    expect(localizations.isInitialized, isTrue);

    expectLanguage('vi');

    expect(await repository.getValue(languageKey), 'vi');

    expect(notifications, 1);
  });

  // --------------------------------------------------
  // Runtime language persistence
  // --------------------------------------------------

  test('LPT-13 - Persist Vietnamese', () async {
    await initializeEnglish();

    await localizations.setLocale(const Locale('vi'));

    expectLanguage('vi');

    expect(await repository.getValue(languageKey), 'vi');

    expect(repository.writeAttempts, [(languageKey, 'vi')]);

    expect(notifications, 1);
  });

  test('LPT-14 - Persist English', () async {
    await initializeEnglish();

    await localizations.setLocale(const Locale('vi'));

    await localizations.setLocale(const Locale('en'));

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, [
      (languageKey, 'vi'),
      (languageKey, 'en'),
    ]);

    expect(notifications, 2);
  });

  test('LPT-15 - Unsupported runtime language', () async {
    await initializeEnglish();

    await localizations.setLocale(const Locale('vi'));

    await localizations.setLocale(const Locale('xx'));

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, [
      (languageKey, 'vi'),
      (languageKey, 'en'),
    ]);
  });

  test('LPT-16 - Same-language no-op', () async {
    await initializeEnglish();

    await localizations.setLocale(const Locale('en'));

    await localizations.setLocale(const Locale('en', 'US'));

    expectLanguage('en');

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  // --------------------------------------------------
  // Commit-first and failure consistency
  // --------------------------------------------------

  test('LPT-17 - Commit-first publication', () async {
    await initializeEnglish();

    repository.blockNextWrite = true;

    final operation = localizations.setLocale(const Locale('vi'));

    await repository.writeStarted.future;

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(notifications, 0);

    repository.releaseWrite();

    await operation;

    expectLanguage('vi');

    expect(await repository.getValue(languageKey), 'vi');

    expect(notifications, 1);
  });

  test('LPT-18 - Runtime persistence failure', () async {
    await initializeEnglish();

    repository.failWrite = true;

    await expectLater(
      localizations.setLocale(const Locale('vi')),
      throwsA(isA<StateError>()),
    );

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(notifications, 0);
  });

  test('LPT-19 - Mutation queue recovery', () async {
    await initializeEnglish();

    repository.failWrite = true;

    await expectLater(
      localizations.setLocale(const Locale('vi')),
      throwsA(isA<StateError>()),
    );

    repository.failWrite = false;

    await localizations.setLocale(const Locale('vi'));

    expectLanguage('vi');

    expect(await repository.getValue(languageKey), 'vi');

    expect(repository.writeAttempts, [
      (languageKey, 'vi'),
      (languageKey, 'vi'),
    ]);

    expect(notifications, 1);
  });

  // --------------------------------------------------
  // Concurrent language requests
  // --------------------------------------------------

  test('LPT-20 - Superseded before persistence', () async {
    await initializeEnglish();

    final first = localizations.setLocale(const Locale('vi'));

    final second = localizations.setLocale(const Locale('en'));

    await Future.wait([first, second]);

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  test('LPT-21 - New request during persistence', () async {
    await initializeEnglish();

    final publishedLanguages = <String>[];

    localizations.addListener(() {
      publishedLanguages.add(localizations.currentLanguageCode);
    });

    repository.blockNextWrite = true;

    final first = localizations.setLocale(const Locale('vi'));

    await repository.writeStarted.future;

    final second = localizations.setLocale(const Locale('en'));

    expectLanguage('en');

    expect(repository.writeAttempts, [(languageKey, 'vi')]);

    repository.releaseWrite();

    await Future.wait([first, second]);

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, [
      (languageKey, 'vi'),
      (languageKey, 'en'),
    ]);

    expect(publishedLanguages, ['vi', 'en']);

    expect(notifications, 2);
  });

  test('LPT-22 - Newer request fails after earlier commit', () async {
    await initializeEnglish();

    repository.blockNextWrite = true;

    repository.failingWriteValue = 'en';

    final first = localizations.setLocale(const Locale('vi'));

    await repository.writeStarted.future;

    final second = localizations.setLocale(const Locale('en'));

    final secondFailure = expectLater(second, throwsA(isA<StateError>()));

    repository.releaseWrite();

    await first;

    await secondFailure;

    expectLanguage('vi');

    expect(await repository.getValue(languageKey), 'vi');

    expect(repository.writeAttempts, [
      (languageKey, 'vi'),
      (languageKey, 'en'),
    ]);

    expect(notifications, 1);
  });

  test('LPT-23 - Duplicate pending requests', () async {
    await initializeEnglish();

    repository.blockNextWrite = true;

    final first = localizations.setLocale(const Locale('vi'));

    await repository.writeStarted.future;

    final second = localizations.setLocale(const Locale('vi'));

    repository.releaseWrite();

    await Future.wait([first, second]);

    expectLanguage('vi');

    expect(await repository.getValue(languageKey), 'vi');

    expect(repository.writeAttempts, [(languageKey, 'vi')]);

    expect(notifications, 1);
  });

  // --------------------------------------------------
  // Lifecycle protection
  // --------------------------------------------------

  test('LPT-24 - Mutation before initialization', () async {
    await expectLater(
      localizations.setLocale(const Locale('vi')),
      throwsA(isA<StateError>()),
    );

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  test('LPT-25 - Mutation after disposal', () async {
    await initializeEnglish();

    disposeLocalizations();

    await expectLater(
      localizations.setLocale(const Locale('vi')),
      throwsA(isA<StateError>()),
    );

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });

  test('LPT-26 - Disposal during persistence', () async {
    await initializeEnglish();

    repository.blockNextWrite = true;

    final operation = localizations.setLocale(const Locale('vi'));

    await repository.writeStarted.future;

    disposeLocalizations();

    repository.releaseWrite();

    await operation;

    expect(await repository.getValue(languageKey), 'vi');

    expectLanguage('en');

    expect(notifications, 0);
  });

  test('LPT-27 - Disposal with queued mutation', () async {
    await initializeEnglish();

    repository.blockNextWrite = true;

    final first = localizations.setLocale(const Locale('vi'));

    await repository.writeStarted.future;

    final second = localizations.setLocale(const Locale('en'));

    disposeLocalizations();

    repository.releaseWrite();

    await Future.wait([first, second]);

    expect(await repository.getValue(languageKey), 'vi');

    expect(repository.writeAttempts, [(languageKey, 'vi')]);

    expect(notifications, 0);
  });

  test('LPT-28 - Disposal during initialization', () async {
    repository.blockNextWrite = true;

    final operation = localizations.initialize(
      preferredLocale: const Locale('vi'),
    );

    await repository.writeStarted.future;

    disposeLocalizations();

    repository.releaseWrite();

    await operation;

    expect(localizations.isInitialized, isFalse);

    expect(localizations.currentLanguageCode, 'en');

    expect(await repository.getValue(languageKey), 'vi');

    expect(notifications, 0);
  });

  // --------------------------------------------------
  // Persistence and data isolation
  // --------------------------------------------------

  test('LPT-29 - Restore after database reopening', () async {
    await initializeEnglish();

    await localizations.setLocale(const Locale('vi'));

    disposeLocalizations();

    await appDatabase.close();

    await appDatabase.open();

    final restoredLocalizations = AppLocalizations(
      metadataRepository: MetadataRepository(appDatabase),
    );

    addTearDown(restoredLocalizations.dispose);

    await restoredLocalizations.initialize(preferredLocale: const Locale('en'));

    expect(restoredLocalizations.isInitialized, isTrue);

    expect(restoredLocalizations.currentLanguageCode, 'vi');

    expect(restoredLocalizations.t('common.save'), 'Lưu');
  });

  test('LPT-30 - Preserve unrelated metadata', () async {
    await repository.setValue(SettingsMetadataKeys.themeMode, 'dark');

    await repository.setValue(
      SettingsMetadataKeys.landscapeNavigationPosition,
      'left',
    );

    await repository.setValue(SettingsMetadataKeys.defaultCurrency, 'VND');

    await repository.setValue('customMetadata', 'preserve me');

    await initializeEnglish();

    await localizations.setLocale(const Locale('vi'));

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

    expect(await repository.getValue('customMetadata'), 'preserve me');

    expect(await repository.getValue(DatabaseSchema.nextObjectIdKey), '1');

    expect(await repository.getValue(DatabaseSchema.nextPlanIdKey), '1');

    await DatabaseSchema.validateSystemData(appDatabase.database);
  });

  // --------------------------------------------------
  // Translation resource failures
  // --------------------------------------------------

  test('LPT-31 - Initialization resource failure', () async {
    const assetKey = 'assets/lang/en.json';

    rootBundle.evict(assetKey);

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMessageHandler('flutter/assets', (message) async => null);

    addTearDown(() {
      messenger.setMockMessageHandler('flutter/assets', null);

      rootBundle.evict(assetKey);
    });

    await expectLater(localizations.initialize(), throwsA(isA<FlutterError>()));

    expect(localizations.isInitialized, isFalse);

    expect(repository.writeAttempts, isEmpty);

    expect(await repository.getValue(languageKey), isNull);

    expect(notifications, 0);
  });

  test('LPT-32 - Runtime resource failure', () async {
    await initializeEnglish();

    const assetKey = 'assets/lang/vi.json';

    rootBundle.evict(assetKey);

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMessageHandler('flutter/assets', (message) async => null);

    addTearDown(() {
      messenger.setMockMessageHandler('flutter/assets', null);

      rootBundle.evict(assetKey);
    });

    await expectLater(
      localizations.setLocale(const Locale('vi')),
      throwsA(isA<FlutterError>()),
    );

    expectLanguage('en');

    expect(await repository.getValue(languageKey), 'en');

    expect(repository.writeAttempts, isEmpty);

    expect(notifications, 0);
  });
}
