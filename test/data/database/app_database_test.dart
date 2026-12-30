import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> createTestSchema(Database db, int version) async {
  await db.execute('''
    CREATE TABLE test_parents (
      id INTEGER PRIMARY KEY,
      name TEXT NOT NULL
    )
  ''');

  await db.execute('''
    CREATE TABLE test_children (
      id INTEGER PRIMARY KEY,
      parent_id INTEGER NOT NULL,

      FOREIGN KEY (parent_id)
        REFERENCES test_parents (id)
        ON DELETE RESTRICT
    )
  ''');
}

void main() {
  late Directory tempDirectory;
  late String testDatabasePath;
  late AppDatabase appDatabase;

  final instances = <AppDatabase>[];

  AppDatabase createDatabase({int version = 1, OnDatabaseCreateFn? onCreate}) {
    final instance = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: testDatabasePath,
      schemaVersion: version,
      onCreate: onCreate ?? createTestSchema,
    );

    instances.add(instance);

    return instance;
  }

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    instances.clear();

    tempDirectory = await Directory.systemTemp.createTemp('mlp_database_test_');

    testDatabasePath = p.join(tempDirectory.path, 'test.db');

    appDatabase = createDatabase();
  });

  tearDown(() async {
    for (final instance in instances.reversed) {
      await instance.close();
    }

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  group('Connection & Path', () {
    test('DBT-01 - Default database path', () async {
      final instance = AppDatabase(
        factory: databaseFactoryFfi,
        schemaVersion: 1,
        onCreate: createTestSchema,
      );

      final directoryPath = await databaseFactoryFfi.getDatabasesPath();

      final resolvedPath = await instance.resolveDatabasePath();

      expect(resolvedPath, p.join(directoryPath, 'mlp.db'));

      expect(instance.isOpen, isFalse);
    });

    test('DBT-02 - Custom database path', () async {
      expect(await appDatabase.resolveDatabasePath(), testDatabasePath);
    });

    test('DBT-03 - Database getter before open', () {
      expect(appDatabase.isOpen, isFalse);

      expect(() => appDatabase.database, throwsStateError);
    });

    test('DBT-04 - Successful database open', () async {
      await appDatabase.open();

      expect(appDatabase.isOpen, isTrue);
      expect(appDatabase.database.isOpen, isTrue);
      expect(await File(testDatabasePath).exists(), isTrue);

      final tables = await appDatabase.database.rawQuery('''
        SELECT name
        FROM sqlite_master
        WHERE type = 'table'
        ''');

      final names = tables.map((row) => row['name']);

      expect(names, contains('test_parents'));
      expect(names, contains('test_children'));
    });

    test('DBT-05 - Repeated open', () async {
      await appDatabase.open();

      final firstConnection = appDatabase.database;

      await appDatabase.open();
      await appDatabase.open();

      expect(identical(firstConnection, appDatabase.database), isTrue);
    });
  });

  group('Concurrent Lifecycle', () {
    test('DBT-06 - Concurrent open', () async {
      var creationCount = 0;

      final instance = createDatabase(
        onCreate: (db, version) async {
          creationCount++;

          await createTestSchema(db, version);
        },
      );

      final connections = await Future.wait(
        List.generate(20, (_) async {
          await instance.open();

          return instance.database;
        }),
      );

      expect(instance.isOpen, isTrue);
      expect(creationCount, 1);

      for (final connection in connections) {
        expect(identical(connection, connections.first), isTrue);
      }
    });

    test('DBT-07 - Successful close', () async {
      await appDatabase.open();

      final connection = appDatabase.database;

      await appDatabase.close();

      expect(appDatabase.isOpen, isFalse);
      expect(connection.isOpen, isFalse);

      expect(() => appDatabase.database, throwsStateError);
    });

    test('DBT-08 - Repeated close', () async {
      await appDatabase.close();

      await appDatabase.open();

      await appDatabase.close();
      await appDatabase.close();

      expect(appDatabase.isOpen, isFalse);
    });

    test('DBT-09 - Concurrent close', () async {
      await appDatabase.open();

      await Future.wait(List.generate(20, (_) => appDatabase.close()));

      expect(appDatabase.isOpen, isFalse);
    });

    test('DBT-10 - Close during opening', () async {
      final creationStarted = Completer<void>();
      final allowCreation = Completer<void>();

      final instance = createDatabase(
        onCreate: (db, version) async {
          creationStarted.complete();

          await allowCreation.future;

          await createTestSchema(db, version);
        },
      );

      final opening = instance.open();

      await creationStarted.future;

      final closing = instance.close();

      allowCreation.complete();

      await Future.wait([opening, closing]);

      expect(instance.isOpen, isFalse);
    });

    test('DBT-11 - Open during closing', () async {
      await appDatabase.open();

      final closing = appDatabase.close();
      final reopening = appDatabase.open();

      await Future.wait([closing, reopening]);

      expect(appDatabase.isOpen, isTrue);

      final rows = await appDatabase.database.query('test_parents');

      expect(rows, isEmpty);
    });

    test('DBT-12 - Reopen and data persistence', () async {
      await appDatabase.open();

      await appDatabase.database.insert('test_parents', {
        'id': 1,
        'name': 'Persistent record',
      });

      await appDatabase.close();
      await appDatabase.open();

      final rows = await appDatabase.database.query('test_parents');

      expect(rows.length, 1);
      expect(rows.single['id'], 1);
      expect(rows.single['name'], 'Persistent record');
    });
  });

  group('Integrity & Failure Safety', () {
    test('DBT-13 - Foreign key enforcement', () async {
      await appDatabase.open();

      final db = appDatabase.database;

      final configuration = await db.rawQuery('PRAGMA foreign_keys');

      expect(configuration.single['foreign_keys'], 1);

      await expectLater(
        db.insert('test_children', {'id': 1, 'parent_id': 999}),
        throwsA(isA<DatabaseException>()),
      );

      await db.insert('test_parents', {'id': 1, 'name': 'Valid parent'});

      await db.insert('test_children', {'id': 1, 'parent_id': 1});

      await expectLater(
        db.delete('test_parents', where: 'id = ?', whereArgs: [1]),
        throwsA(isA<DatabaseException>()),
      );

      final children = await db.query('test_children');

      expect(children.length, 1);
    });

    test('DBT-14 - Initialization failure and retry', () async {
      var creationAttempts = 0;

      final instance = createDatabase(
        onCreate: (db, version) async {
          creationAttempts++;

          await createTestSchema(db, version);

          if (creationAttempts == 1) {
            throw StateError('Simulated creation failure.');
          }
        },
      );

      await expectLater(instance.open(), throwsA(anything));

      expect(instance.isOpen, isFalse);

      await instance.open();

      expect(instance.isOpen, isTrue);
      expect(creationAttempts, 2);

      final rows = await instance.database.query('test_parents');

      expect(rows, isEmpty);
    });

    test('DBT-15 - Unsupported schema upgrade', () async {
      await appDatabase.open();

      await appDatabase.database.insert('test_parents', {
        'id': 1,
        'name': 'Original record',
      });

      await appDatabase.close();

      final upgradeInstance = createDatabase(version: 2);

      await expectLater(upgradeInstance.open(), throwsA(anything));

      expect(upgradeInstance.isOpen, isFalse);

      await appDatabase.open();

      expect(await appDatabase.database.getVersion(), 1);

      final rows = await appDatabase.database.query('test_parents');

      expect(rows.length, 1);
      expect(rows.single['name'], 'Original record');
    });

    test('DBT-16 - Unsupported schema downgrade', () async {
      final versionTwo = createDatabase(version: 2);

      await versionTwo.open();

      await versionTwo.database.insert('test_parents', {
        'id': 1,
        'name': 'Version two record',
      });

      await versionTwo.close();

      await expectLater(appDatabase.open(), throwsA(anything));

      expect(appDatabase.isOpen, isFalse);

      await versionTwo.open();

      expect(await versionTwo.database.getVersion(), 2);

      final rows = await versionTwo.database.query('test_parents');

      expect(rows.length, 1);
      expect(rows.single['name'], 'Version two record');
    });
  });

  test('DBT-17 - Close during failed opening', () async {
    final creationStarted = Completer<void>();
    final allowFailure = Completer<void>();

    var creationAttempts = 0;

    final instance = createDatabase(
      onCreate: (db, version) async {
        creationAttempts++;

        if (creationAttempts == 1) {
          creationStarted.complete();

          await allowFailure.future;

          throw StateError('Simulated opening failure.');
        }

        await createTestSchema(db, version);
      },
    );

    final opening = instance.open();

    final openingExpectation = expectLater(opening, throwsA(anything));

    await creationStarted.future;

    final closing = instance.close();

    allowFailure.complete();

    await Future.wait([openingExpectation, closing]);

    expect(instance.isOpen, isFalse);

    await instance.open();

    expect(instance.isOpen, isTrue);
    expect(creationAttempts, 2);
  });

  test('DBT-18 - Concurrent opening failure and retry', () async {
    final creationStarted = Completer<void>();
    final allowFailure = Completer<void>();

    var creationAttempts = 0;

    final instance = createDatabase(
      onCreate: (db, version) async {
        creationAttempts++;

        if (creationAttempts == 1) {
          creationStarted.complete();

          await allowFailure.future;

          throw StateError('Simulated concurrent opening failure.');
        }

        await createTestSchema(db, version);
      },
    );

    final expectations = List.generate(
      20,
      (_) => expectLater(instance.open(), throwsA(anything)),
    );

    await creationStarted.future;

    allowFailure.complete();

    await Future.wait(expectations);

    expect(instance.isOpen, isFalse);
    expect(creationAttempts, 1);

    await instance.open();

    expect(instance.isOpen, isTrue);
    expect(creationAttempts, 2);
  });
}
