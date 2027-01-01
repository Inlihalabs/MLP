import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';

void main() {
  late Directory tempDirectory;
  late String databasePath;

  final managedDatabases = <AppDatabase>[];

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_database_validation_',
    );

    databasePath = p.join(tempDirectory.path, 'mlp.db');

    managedDatabases.clear();
  });

  tearDown(() async {
    for (final database in managedDatabases.reversed) {
      await database.close();
    }

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  // --------------------------------------------------
  // Test helpers
  // --------------------------------------------------

  AppDatabase createDatabase({Future<void> Function(Database db)? onValidate}) {
    final database = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
      onValidate: onValidate,
    );

    managedDatabases.add(database);

    return database;
  }

  void expectNotPublished(AppDatabase database) {
    expect(database.isOpen, isFalse);

    expect(() => database.database, throwsA(isA<StateError>()));
  }

  Future<void> seedInvalidSystemData() async {
    final database = createDatabase();

    await database.open();

    final db = database.database;

    await db.update(
      DatabaseSchema.metadataTable,
      {'value': '500'},
      where: 'key = ?',
      whereArgs: [DatabaseSchema.nextObjectIdKey],
    );

    await db.delete(
      DatabaseSchema.metadataTable,
      where: 'key = ?',
      whereArgs: [DatabaseSchema.nextPlanIdKey],
    );

    await db.insert(DatabaseSchema.metadataTable, {
      'key': 'customMetadata',
      'value': 'preserve me',
    });

    await db.update(
      DatabaseSchema.configurationTable,
      {'enabled': 0},
      where: 'group_id = ?',
      whereArgs: ['hair'],
    );

    await database.close();
  }

  Future<Map<String, List<Map<String, Object?>>>> readPersistedState() async {
    final db = await databaseFactoryFfi.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );

    try {
      return {
        DatabaseSchema.configurationTable: await db.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id ASC',
        ),
        DatabaseSchema.metadataTable: await db.query(
          DatabaseSchema.metadataTable,
          orderBy: 'key ASC',
        ),
        DatabaseSchema.collectionTable: await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        ),
        DatabaseSchema.planTable: await db.query(
          DatabaseSchema.planTable,
          orderBy: 'plan_id ASC',
        ),
        DatabaseSchema.selectionTable: await db.query(
          DatabaseSchema.selectionTable,
          orderBy: 'plan_id ASC, object_id ASC',
        ),
      };
    } finally {
      await db.close();
    }
  }

  // --------------------------------------------------
  // Group A - Opening and publication
  // --------------------------------------------------

  group('Opening and publication', () {
    test('DVL-01: opening without validation callback succeeds', () async {
      final database = createDatabase();

      expectNotPublished(database);

      await database.open();

      expect(database.isOpen, isTrue);
      expect(database.database.isOpen, isTrue);
    });

    test('DVL-02: successful validation publishes database', () async {
      Database? validatedConnection;

      var validationCount = 0;

      final database = createDatabase(
        onValidate: (db) async {
          validationCount++;

          validatedConnection = db;

          await DatabaseSchema.validateSystemData(db);
        },
      );

      await database.open();

      expect(validationCount, 1);
      expect(database.isOpen, isTrue);

      expect(identical(database.database, validatedConnection), isTrue);
    });

    test('DVL-03: database is inaccessible during validation', () async {
      final entered = Completer<void>();
      final release = Completer<void>();

      final database = createDatabase(
        onValidate: (db) async {
          entered.complete();

          await release.future;
        },
      );

      final opening = database.open();

      try {
        await entered.future;

        expectNotPublished(database);
      } finally {
        release.complete();

        await opening;
      }

      expect(database.isOpen, isTrue);
    });

    test('DVL-04: foreign keys enabled before validation', () async {
      final database = createDatabase(
        onValidate: (db) async {
          final rows = await db.rawQuery('PRAGMA foreign_keys');

          expect(rows.single['foreign_keys'], 1);
        },
      );

      await database.open();

      expect(database.isOpen, isTrue);
    });

    test('DVL-05: fresh schema initialized before validation', () async {
      final database = createDatabase(
        onValidate: (db) async {
          final groups = await db.query(DatabaseSchema.configurationTable);

          final metadata = await db.query(DatabaseSchema.metadataTable);

          final version = await db.rawQuery('PRAGMA user_version');

          expect(groups.length, 10);
          expect(metadata.length, 2);

          expect(version.single['user_version'], DatabaseSchema.version);

          await DatabaseSchema.validateSystemData(db);
        },
      );

      await database.open();

      expect(database.isOpen, isTrue);
    });

    test('DVL-06: repeated open does not repeat validation', () async {
      var validationCount = 0;

      final database = createDatabase(
        onValidate: (db) async {
          validationCount++;
        },
      );

      await database.open();

      final firstConnection = database.database;

      for (var i = 0; i < 10; i++) {
        await database.open();
      }

      expect(validationCount, 1);

      expect(identical(database.database, firstConnection), isTrue);
    });

    test('DVL-07: close and reopen repeats validation', () async {
      var validationCount = 0;

      final database = createDatabase(
        onValidate: (db) async {
          validationCount++;

          await DatabaseSchema.validateSystemData(db);
        },
      );

      await database.open();

      expect(validationCount, 1);

      await database.close();

      expectNotPublished(database);

      await database.open();

      expect(validationCount, 2);
      expect(database.isOpen, isTrue);
    });
  });

  // --------------------------------------------------
  // Group B - Failure and retry
  // --------------------------------------------------

  group('Failure and retry', () {
    test('DVL-08: validation failure prevents publication', () async {
      final database = createDatabase(
        onValidate: (db) async {
          throw StateError('Validation rejected.');
        },
      );

      await expectLater(database.open(), throwsA(isA<StateError>()));

      expectNotPublished(database);
    });

    test('DVL-09: failed validation closes SQLite connection', () async {
      Database? rejectedConnection;

      final database = createDatabase(
        onValidate: (db) async {
          rejectedConnection = db;

          expect(db.isOpen, isTrue);

          throw StateError('Validation rejected.');
        },
      );

      await expectLater(database.open(), throwsA(isA<StateError>()));

      expect(rejectedConnection, isNotNull);
      expect(rejectedConnection!.isOpen, isFalse);

      expectNotPublished(database);
    });

    test('DVL-10: original validation exception is preserved', () async {
      final originalError = StateError('Original validation failure.');

      final database = createDatabase(
        onValidate: (db) async {
          throw originalError;
        },
      );

      await expectLater(database.open(), throwsA(same(originalError)));

      expectNotPublished(database);
    });

    test('DVL-11: retry succeeds after transient failure', () async {
      var validationCount = 0;

      final database = createDatabase(
        onValidate: (db) async {
          validationCount++;

          if (validationCount == 1) {
            throw StateError('Transient failure.');
          }

          await DatabaseSchema.validateSystemData(db);
        },
      );

      await expectLater(database.open(), throwsA(isA<StateError>()));

      expectNotPublished(database);

      await database.open();

      expect(validationCount, 2);
      expect(database.isOpen, isTrue);
    });

    test('DVL-12: repeated failures remain retryable', () async {
      var validationCount = 0;

      final database = createDatabase(
        onValidate: (db) async {
          validationCount++;

          if (validationCount <= 5) {
            throw StateError('Validation rejected.');
          }

          await DatabaseSchema.validateSystemData(db);
        },
      );

      for (var i = 0; i < 5; i++) {
        await expectLater(database.open(), throwsA(isA<StateError>()));

        expectNotPublished(database);
      }

      await database.open();

      expect(validationCount, 6);
      expect(database.isOpen, isTrue);
    });

    test('DVL-13: invalid persisted system data prevents opening', () async {
      await seedInvalidSystemData();

      final database = createDatabase(
        onValidate: DatabaseSchema.validateSystemData,
      );

      await expectLater(
        database.open(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains(DatabaseSchema.nextPlanIdKey),
          ),
        ),
      );

      expectNotPublished(database);
    });

    test('DVL-14: failed validation preserves persisted data', () async {
      await seedInvalidSystemData();

      final before = await readPersistedState();

      final database = createDatabase(
        onValidate: DatabaseSchema.validateSystemData,
      );

      for (var i = 0; i < 3; i++) {
        await expectLater(database.open(), throwsA(isA<StateError>()));

        expectNotPublished(database);

        final after = await readPersistedState();

        expect(after, equals(before));
      }
    });

    test('DVL-15: corrected system data permits reopening', () async {
      await seedInvalidSystemData();

      final database = createDatabase(
        onValidate: DatabaseSchema.validateSystemData,
      );

      await expectLater(database.open(), throwsA(isA<StateError>()));

      expectNotPublished(database);

      // Test-only correction.
      // Production does not automatically repair data.
      final correctionDb = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );

      try {
        await correctionDb.insert(DatabaseSchema.metadataTable, {
          'key': DatabaseSchema.nextPlanIdKey,
          'value': '1',
        });
      } finally {
        await correctionDb.close();
      }

      await database.open();

      expect(database.isOpen, isTrue);

      final rows = await database.database.query(
        DatabaseSchema.metadataTable,
        where: 'key = ?',
        whereArgs: [DatabaseSchema.nextObjectIdKey],
      );

      expect(rows.single['value'], '500');
    });
  });

  // --------------------------------------------------
  // Group C - Concurrent lifecycle
  // --------------------------------------------------

  group('Concurrent lifecycle', () {
    test('DVL-16: concurrent open calls share one validation', () async {
      final entered = Completer<void>();
      final release = Completer<void>();

      var validationCount = 0;

      final database = createDatabase(
        onValidate: (db) async {
          validationCount++;

          entered.complete();

          await release.future;
        },
      );

      final operations = List.generate(20, (_) => database.open());

      final completion = Future.wait(operations);

      try {
        await entered.future;

        expect(validationCount, 1);

        expectNotPublished(database);
      } finally {
        release.complete();

        await completion;
      }

      expect(validationCount, 1);
      expect(database.isOpen, isTrue);
    });

    test('DVL-17: concurrent callers receive validation failure', () async {
      final entered = Completer<void>();
      final release = Completer<void>();

      final originalError = StateError('Shared validation failure.');

      var validationCount = 0;

      final database = createDatabase(
        onValidate: (db) async {
          validationCount++;

          if (validationCount == 1) {
            entered.complete();

            await release.future;

            throw originalError;
          }
        },
      );

      final expectations = List.generate(
        20,
        (_) => expectLater(database.open(), throwsA(same(originalError))),
      );

      final completion = Future.wait(expectations);

      try {
        await entered.future;

        expect(validationCount, 1);

        expectNotPublished(database);
      } finally {
        release.complete();

        await completion;
      }

      expect(validationCount, 1);

      expectNotPublished(database);

      await database.open();

      expect(validationCount, 2);
      expect(database.isOpen, isTrue);
    });

    test('DVL-18: close during successful validation', () async {
      final entered = Completer<void>();
      final release = Completer<void>();

      Database? validatedConnection;

      var closeCompleted = false;

      final database = createDatabase(
        onValidate: (db) async {
          validatedConnection = db;

          entered.complete();

          await release.future;
        },
      );

      final opening = database.open();

      await entered.future;

      final closing = database.close().then((_) {
        closeCompleted = true;
      });

      try {
        await Future<void>.delayed(Duration.zero);

        expect(closeCompleted, isFalse);

        expectNotPublished(database);
      } finally {
        release.complete();

        await Future.wait([opening, closing]);
      }

      expect(closeCompleted, isTrue);

      expectNotPublished(database);

      expect(validatedConnection, isNotNull);
      expect(validatedConnection!.isOpen, isFalse);
    });

    test('DVL-19: close during failed validation', () async {
      final entered = Completer<void>();
      final release = Completer<void>();

      Database? rejectedConnection;

      var validationCount = 0;

      final database = createDatabase(
        onValidate: (db) async {
          validationCount++;

          if (validationCount == 1) {
            rejectedConnection = db;

            entered.complete();

            await release.future;

            throw StateError('Validation rejected.');
          }
        },
      );

      final openingExpectation = expectLater(
        database.open(),
        throwsA(isA<StateError>()),
      );

      await entered.future;

      final closing = database.close();

      release.complete();

      await Future.wait([openingExpectation, closing]);

      expectNotPublished(database);

      expect(rejectedConnection, isNotNull);
      expect(rejectedConnection!.isOpen, isFalse);

      await database.open();

      expect(validationCount, 2);
      expect(database.isOpen, isTrue);
    });

    test('DVL-20: open during close waits and revalidates', () async {
      final firstEntered = Completer<void>();
      final firstRelease = Completer<void>();

      final secondEntered = Completer<void>();
      final secondRelease = Completer<void>();

      var validationCount = 0;

      Database? firstConnection;

      final database = createDatabase(
        onValidate: (db) async {
          validationCount++;

          if (validationCount == 1) {
            firstConnection = db;

            firstEntered.complete();

            await firstRelease.future;
          } else if (validationCount == 2) {
            secondEntered.complete();

            await secondRelease.future;
          }
        },
      );

      final firstOpening = database.open();

      await firstEntered.future;

      final closing = database.close();

      final secondOpening = database.open();

      try {
        await Future<void>.delayed(Duration.zero);

        expect(validationCount, 1);
        expect(secondEntered.isCompleted, isFalse);

        firstRelease.complete();

        await firstOpening;
        await closing;
        await secondEntered.future;

        expect(validationCount, 2);

        expect(firstConnection, isNotNull);
        expect(firstConnection!.isOpen, isFalse);

        expectNotPublished(database);
      } finally {
        if (!firstRelease.isCompleted) {
          firstRelease.complete();
        }

        if (!secondRelease.isCompleted) {
          secondRelease.complete();
        }

        await Future.wait([firstOpening, closing, secondOpening]);
      }

      expect(validationCount, 2);
      expect(database.isOpen, isTrue);
    });
  });
}
