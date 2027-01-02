import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/app/app.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/localization/app_localizations.dart';
import 'package:my_look_planner/settings/app_settings.dart';
import 'package:my_look_planner/settings/settings_initializer.dart';

// --------------------------------------------------
// Controlled metadata write
// --------------------------------------------------

class ControlledMetadataWrite {
  final Completer<void> _started = Completer<void>();
  final Completer<void> _release = Completer<void>();
  final Completer<void> _finished = Completer<void>();

  bool get hasStarted => _started.isCompleted;

  Future<void> get started => _started.future;

  Future<void> get finished => _finished.future;

  void release() {
    if (!_release.isCompleted) {
      _release.complete();
    }
  }
}

// --------------------------------------------------
// Test-only controlled metadata repository
// --------------------------------------------------

class SettingsTestMetadataRepository extends MetadataRepository {
  SettingsTestMetadataRepository(super.appDatabase);

  final List<(String, String)> writeAttempts = [];
  final List<(String, String)> successfulWrites = [];

  final Map<String, ControlledMetadataWrite> _blockedWrites = {};

  final List<ControlledMetadataWrite> _writeControls = [];

  final Set<String> _failingWriteKeys = {};

  ControlledMetadataWrite blockNextWrite(String key) {
    if (_blockedWrites.containsKey(key)) {
      throw StateError('A write is already blocked for $key.');
    }

    final control = ControlledMetadataWrite();

    _blockedWrites[key] = control;
    _writeControls.add(control);

    return control;
  }

  void failNextWrite(String key) {
    _failingWriteKeys.add(key);
  }

  int writeCount(String key) {
    return writeAttempts.where((entry) => entry.$1 == key).length;
  }

  int successfulWriteCount(String key) {
    return successfulWrites.where((entry) => entry.$1 == key).length;
  }

  void clearWriteHistory() {
    writeAttempts.clear();
    successfulWrites.clear();
  }

  @override
  Future<void> setValue(String key, String value) async {
    writeAttempts.add((key, value));

    final control = _blockedWrites.remove(key);
    final shouldFail = _failingWriteKeys.remove(key);

    try {
      if (control != null) {
        control._started.complete();

        await control._release.future;
      }

      if (shouldFail) {
        throw StateError('Simulated metadata write failure: $key.');
      }

      await super.setValue(key, value);

      successfulWrites.add((key, value));
    } finally {
      if (control != null) {
        control._finished.complete();
      }
    }
  }

  void releaseAllWrites() {
    for (final control in _writeControls) {
      control.release();
    }
  }
}

// --------------------------------------------------
// Shared Settings test harness
// --------------------------------------------------

class SettingsTestHarness {
  SettingsTestHarness({
    required this.database,
    required this.repository,
    required this.localizations,
    required this.settings,
  });

  final AppDatabase database;
  final SettingsTestMetadataRepository repository;
  final AppLocalizations localizations;
  final AppSettings settings;

  Widget buildApp() {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AppLocalizations>.value(value: localizations),
        ChangeNotifierProvider<AppSettings>.value(value: settings),
      ],
      child: const MyLookPlannerApp(),
    );
  }
}

// --------------------------------------------------
// Harness initialization
// --------------------------------------------------

Future<SettingsTestHarness> createSettingsTestHarness(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  Size viewport = const Size(393, 850),
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = viewport;

  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  late SettingsTestHarness harness;

  await tester.runAsync(() async {
    sqfliteFfiInit();

    rootBundle.clear();

    final tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_settings_widget_test_',
    );

    final database = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'mlp.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
      onValidate: DatabaseSchema.validateSystemData,
    );

    addTearDown(() async {
      try {
        await database.close();
      } finally {
        if (await tempDirectory.exists()) {
          await tempDirectory.delete(recursive: true);
        }

        rootBundle.clear();
      }
    });

    await database.open();

    final repository = SettingsTestMetadataRepository(database);

    final localizations = AppLocalizations(metadataRepository: repository);

    addTearDown(localizations.dispose);

    await localizations.initialize(preferredLocale: locale);

    // Preload both translation resources before widget interaction.
    await localizations.setLocale(const Locale('vi'));
    await localizations.setLocale(const Locale('en'));
    await localizations.setLocale(locale);

    final initialSettings = await SettingsInitializer(repository)
        .initialize(preferredLocale: locale);

    final settings = AppSettings(
      metadataRepository: repository,
      initialSettings: initialSettings,
    );

    addTearDown(settings.dispose);
    addTearDown(repository.releaseAllWrites);

    repository.clearWriteHistory();

    harness = SettingsTestHarness(
      database: database,
      repository: repository,
      localizations: localizations,
      settings: settings,
    );
  });

  await tester.pumpWidget(harness.buildApp());
  await tester.pumpAndSettle();

  return harness;
}
