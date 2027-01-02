import 'dart:io';

import 'package:flutter/material.dart';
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

Future<Widget> createTestApp(WidgetTester tester) async {
  final localizations = AppLocalizations();

  late AppSettings appSettings;

  await tester.runAsync(() async {
    sqfliteFfiInit();

    final tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_widget_test_',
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

    await localizations.initialize();

    // Preload translation assets before entering FakeAsync.
    await localizations.setLocale(const Locale('vi'));
    await localizations.setLocale(const Locale('en'));
  });

  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AppLocalizations>(
        create: (_) => localizations,
        lazy: false,
      ),
      ChangeNotifierProvider<AppSettings>(
        create: (_) => appSettings,
        lazy: false,
      ),
    ],
    child: const MyLookPlannerApp(),
  );
}
