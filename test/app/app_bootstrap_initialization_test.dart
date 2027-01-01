import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/app/app.dart';
import 'package:my_look_planner/app/app_bootstrap.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/localization/app_localizations.dart';
import 'package:my_look_planner/screens/foundation_screen.dart';
import 'package:my_look_planner/screens/startup_error_screen.dart';

// --------------------------------------------------
// Test-only asynchronous database adapter
// --------------------------------------------------

class BootstrapTestDatabase extends AppDatabase {
  BootstrapTestDatabase({
    required String databasePath,
    Future<void> Function(Database db)? validator,
  }) : super(
         factory: databaseFactoryFfi,
         databasePath: databasePath,
         schemaVersion: DatabaseSchema.version,
         onCreate: DatabaseSchema.create,
         onValidate: validator ?? DatabaseSchema.validateSystemData,
       );

  Completer<void>? _pendingAttempt;

  int openCalls = 0;

  @override
  Future<void> open() {
    if (_pendingAttempt != null) {
      return _pendingAttempt!.future;
    }

    openCalls++;

    final attempt = Completer<void>();

    _pendingAttempt = attempt;

    return attempt.future;
  }

  Future<void> executePendingAttempt() async {
    final attempt = _pendingAttempt;

    if (attempt == null) {
      throw StateError('No pending database opening attempt.');
    }

    Object? failure;
    StackTrace? failureStackTrace;

    try {
      await super.open();
    } catch (error, stackTrace) {
      failure = error;
      failureStackTrace = stackTrace;
    }

    _pendingAttempt = null;

    if (failure != null) {
      attempt.completeError(failure, failureStackTrace);
    } else {
      attempt.complete();
    }
  }
}

// --------------------------------------------------
// Bootstrap initialization integration tests
// --------------------------------------------------

void main() {
  late Directory tempDirectory;
  late String databasePath;

  BootstrapTestDatabase? managedDatabase;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_bootstrap_initialization_',
    );

    databasePath = p.join(tempDirectory.path, 'mlp.db');

    managedDatabase = null;
  });

  tearDown(() async {
    await managedDatabase?.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  // --------------------------------------------------
  // Test helpers
  // --------------------------------------------------

  Future<BootstrapTestDatabase> pumpBootstrap(
    WidgetTester tester, {
    Future<void> Function(Database db)? validator,
    Locale locale = const Locale('en'),
  }) async {
    final localizations = AppLocalizations();

    await tester.runAsync(() async {
      await localizations.initialize(preferredLocale: locale);
    });

    final database = BootstrapTestDatabase(
      databasePath: databasePath,
      validator: validator,
    );

    managedDatabase = database;

    await tester.pumpWidget(
      AppBootstrap(localizations: localizations, appDatabase: database),
    );

    return database;
  }

  Future<void> executeAttempt(
    WidgetTester tester,
    BootstrapTestDatabase database,
  ) async {
    await tester.runAsync(() async {
      await database.executePendingAttempt();
    });

    await tester.pumpAndSettle();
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

  void expectLoading(BootstrapTestDatabase database) {
    expect(database.isOpen, isFalse);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    expect(find.byType(MyLookPlannerApp), findsNothing);

    expect(find.byType(StartupErrorScreen), findsNothing);

    expect(() => database.database, throwsA(isA<StateError>()));
  }

  void expectReady(BootstrapTestDatabase database) {
    expect(database.isOpen, isTrue);

    expect(find.byType(MyLookPlannerApp), findsOneWidget);

    expect(find.byType(FoundationScreen), findsOneWidget);

    expect(find.byType(StartupErrorScreen), findsNothing);

    expect(find.byType(CircularProgressIndicator), findsNothing);
  }

  void expectStartupError(BootstrapTestDatabase database) {
    expect(database.isOpen, isFalse);

    expect(find.byType(StartupErrorScreen), findsOneWidget);

    expect(find.text('Unable to start'), findsOneWidget);

    expect(find.text('Try again'), findsOneWidget);

    expect(find.byType(MyLookPlannerApp), findsNothing);

    expect(find.byType(FoundationScreen), findsNothing);

    expect(find.byType(CircularProgressIndicator), findsNothing);

    expect(() => database.database, throwsA(isA<StateError>()));
  }

  Future<void> tapRetry(WidgetTester tester) async {
    await tester.tap(find.text('Try again'));

    await tester.pump();
  }

  // --------------------------------------------------
  // BIV-01 - Fresh production database
  // --------------------------------------------------

  testWidgets('BIV-01: fresh production database reaches ready state', (
    tester,
  ) async {
    final database = await pumpBootstrap(tester);

    expectLoading(database);

    await executeAttempt(tester, database);

    expectReady(database);
    expect(database.openCalls, 1);

    await tester.runAsync(() async {
      final groups = await database.database.query(
        DatabaseSchema.configurationTable,
      );

      final metadata = await database.database.query(
        DatabaseSchema.metadataTable,
      );

      expect(groups.length, 10);
      expect(metadata.length, 2);

      await DatabaseSchema.validateSystemData(database.database);
    });
  });

  // --------------------------------------------------
  // BIV-02 - Existing valid database
  // --------------------------------------------------

  testWidgets('BIV-02: existing valid database preserves system data', (
    tester,
  ) async {
    await seedDatabase(tester, (db) async {
      await db.update(
        DatabaseSchema.configurationTable,
        {'enabled': 0},
        where: 'group_id = ?',
        whereArgs: ['hair'],
      );

      await db.update(
        DatabaseSchema.metadataTable,
        {'value': '500'},
        where: 'key = ?',
        whereArgs: [DatabaseSchema.nextObjectIdKey],
      );

      await db.insert(DatabaseSchema.metadataTable, {
        'key': 'customMetadata',
        'value': 'preserve me',
      });
    });

    final database = await pumpBootstrap(tester);

    await executeAttempt(tester, database);

    expectReady(database);

    await tester.runAsync(() async {
      final groups = await database.database.query(
        DatabaseSchema.configurationTable,
        where: 'group_id = ?',
        whereArgs: ['hair'],
      );

      final metadata = await database.database.query(
        DatabaseSchema.metadataTable,
      );

      final values = {for (final row in metadata) row['key']: row['value']};

      expect(groups.single['enabled'], 0);

      expect(values[DatabaseSchema.nextObjectIdKey], '500');

      expect(values[DatabaseSchema.nextPlanIdKey], '1');

      expect(values['customMetadata'], 'preserve me');

      expect(metadata.length, 3);
    });
  });

  // --------------------------------------------------
  // BIV-03 - Pending validation
  // --------------------------------------------------

  testWidgets('BIV-03: pending validation prevents database publication', (
    tester,
  ) async {
    var validationCount = 0;

    final database = await pumpBootstrap(
      tester,
      validator: (db) async {
        validationCount++;

        expect(db.isOpen, isTrue);

        expect(managedDatabase!.isOpen, isFalse);

        expect(() => managedDatabase!.database, throwsA(isA<StateError>()));

        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        expect(find.byType(MyLookPlannerApp), findsNothing);

        await DatabaseSchema.validateSystemData(db);
      },
    );

    expectLoading(database);
    expect(validationCount, 0);

    await executeAttempt(tester, database);

    expect(validationCount, 1);
    expectReady(database);
  });

  // --------------------------------------------------
  // BIV-04 - Invalid group configuration
  // --------------------------------------------------

  testWidgets('BIV-04: invalid group configuration shows startup error', (
    tester,
  ) async {
    await seedDatabase(tester, (db) async {
      await db.update(DatabaseSchema.configurationTable, {'enabled': 0});
    });

    final database = await pumpBootstrap(tester);

    await executeAttempt(tester, database);

    expectStartupError(database);

    expect(database.openCalls, 1);

    expect(
      find.textContaining('At least one system group must be enabled'),
      findsNothing,
    );
  });

  // --------------------------------------------------
  // BIV-05 - Invalid identity counter
  // --------------------------------------------------

  testWidgets('BIV-05: invalid identity counter shows startup error', (
    tester,
  ) async {
    await seedDatabase(tester, (db) async {
      await db.update(
        DatabaseSchema.metadataTable,
        {'value': '0'},
        where: 'key = ?',
        whereArgs: [DatabaseSchema.nextPlanIdKey],
      );
    });

    final database = await pumpBootstrap(tester);

    await executeAttempt(tester, database);

    expectStartupError(database);

    expect(database.openCalls, 1);

    expect(find.textContaining(DatabaseSchema.nextPlanIdKey), findsNothing);
  });

  // --------------------------------------------------
  // BIV-06 - Persistent failure and retry
  // --------------------------------------------------

  testWidgets('BIV-06: persistent invalid data remains rejected on retry', (
    tester,
  ) async {
    await seedDatabase(tester, (db) async {
      await db.delete(
        DatabaseSchema.metadataTable,
        where: 'key = ?',
        whereArgs: [DatabaseSchema.nextPlanIdKey],
      );

      await db.update(
        DatabaseSchema.metadataTable,
        {'value': '700'},
        where: 'key = ?',
        whereArgs: [DatabaseSchema.nextObjectIdKey],
      );
    });

    final database = await pumpBootstrap(tester);

    for (var attempt = 1; attempt <= 3; attempt++) {
      expectLoading(database);

      await executeAttempt(tester, database);

      expectStartupError(database);

      expect(database.openCalls, attempt);

      if (attempt < 3) {
        await tapRetry(tester);
      }
    }

    await tester.runAsync(() async {
      final inspectionDb = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );

      try {
        final metadata = await inspectionDb.query(DatabaseSchema.metadataTable);

        final values = {for (final row in metadata) row['key']: row['value']};

        expect(values.containsKey(DatabaseSchema.nextPlanIdKey), isFalse);

        expect(values[DatabaseSchema.nextObjectIdKey], '700');
      } finally {
        await inspectionDb.close();
      }
    });
  });

  // --------------------------------------------------
  // BIV-07 - Transient failure and successful retry
  // --------------------------------------------------

  testWidgets('BIV-07: retry succeeds after transient validation failure', (
    tester,
  ) async {
    var validationCount = 0;

    final database = await pumpBootstrap(
      tester,
      validator: (db) async {
        validationCount++;

        await DatabaseSchema.validateSystemData(db);

        if (validationCount == 1) {
          throw StateError('Simulated transient validation failure.');
        }
      },
    );

    await executeAttempt(tester, database);

    expectStartupError(database);

    expect(validationCount, 1);

    expect(
      find.textContaining('Simulated transient validation failure'),
      findsNothing,
    );

    await tapRetry(tester);

    expectLoading(database);

    await executeAttempt(tester, database);

    expectReady(database);

    expect(validationCount, 2);
    expect(database.openCalls, 2);
  });

  // --------------------------------------------------
  // BIV-08 - Correct database provider injection
  // --------------------------------------------------

  testWidgets('BIV-08: ready application receives validated database', (
    tester,
  ) async {
    Database? validatedConnection;

    final database = await pumpBootstrap(
      tester,
      validator: (db) async {
        await DatabaseSchema.validateSystemData(db);

        validatedConnection = db;
      },
    );

    expectLoading(database);

    await executeAttempt(tester, database);

    expectReady(database);

    final context = tester.element(find.byType(FoundationScreen));

    final injectedDatabase = context.read<AppDatabase>();

    expect(identical(injectedDatabase, database), isTrue);

    expect(identical(injectedDatabase.database, validatedConnection), isTrue);

    expect(injectedDatabase.isOpen, isTrue);

    await tester.pump();

    expect(database.openCalls, 1);
  });
}
