import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';

// --------------------------------------------------
// Test-only schema and migration implementation
// --------------------------------------------------

class MigrationTestSchema {
  MigrationTestSchema._();

  static const int latestVersion = 4;

  static const String objectsTable = 'test_objects';
  static const String detailsTable = 'test_object_details';
  static const String nameIndex = 'idx_test_objects_name';

  static Future<void> create(Database db, int version) async {
    if (version < 1 || version > latestVersion) {
      throw StateError('Unsupported test schema version: $version.');
    }

    final noteColumn = version >= 2 ? ', note TEXT' : '';

    await db.execute('''
      CREATE TABLE $objectsTable (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL
        $noteColumn
      )
      ''');

    if (version >= 3) {
      await _createDetailsTable(db);
    }

    if (version >= 4) {
      await _createNameIndex(db);
    }
  }

  static Future<void> migrateStep(Database db, int currentVersion) async {
    switch (currentVersion) {
      case 1:
        await db.execute('''
          ALTER TABLE $objectsTable
          ADD COLUMN note TEXT
          ''');

        await db.update(objectsTable, {'note': 'Migrated from V1'});

        return;

      case 2:
        await _createDetailsTable(db);

        await db.execute('''
          INSERT INTO $detailsTable (object_id, detail)
          SELECT id, 'Migrated from V2'
          FROM $objectsTable
          ''');

        return;

      case 3:
        await _createNameIndex(db);

        await db.update(objectsTable, {'note': 'Migrated to V4'});

        return;

      default:
        throw StateError(
          'Missing test migration step: '
          '$currentVersion -> ${currentVersion + 1}.',
        );
    }
  }

  static Future<void> _createDetailsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE $detailsTable (
        object_id INTEGER PRIMARY KEY,
        detail TEXT NOT NULL,
        FOREIGN KEY (object_id)
          REFERENCES $objectsTable (id)
          ON DELETE CASCADE
      )
      ''');
  }

  static Future<void> _createNameIndex(DatabaseExecutor db) async {
    await db.execute('''
      CREATE INDEX $nameIndex
      ON $objectsTable (name)
      ''');
  }

  static Future<void> validate(DatabaseExecutor db, int version) async {
    final columns = await db.rawQuery('PRAGMA table_info($objectsTable)');

    final actualColumns = columns.map((row) => row['name']).toList();

    final expectedColumns = ['id', 'name', if (version >= 2) 'note'];

    if (actualColumns.length != expectedColumns.length) {
      throw StateError('Unexpected test schema columns.');
    }

    for (var i = 0; i < expectedColumns.length; i++) {
      if (actualColumns[i] != expectedColumns[i]) {
        throw StateError('Unexpected test schema column.');
      }
    }

    final details = await db.rawQuery(
      '''
      SELECT name
      FROM sqlite_master
      WHERE type = 'table' AND name = ?
      ''',
      [detailsTable],
    );

    if (details.isNotEmpty != (version >= 3)) {
      throw StateError('Unexpected test details table.');
    }

    final indexes = await db.rawQuery(
      '''
      SELECT name
      FROM sqlite_master
      WHERE type = 'index' AND name = ?
      ''',
      [nameIndex],
    );

    if (indexes.isNotEmpty != (version >= 4)) {
      throw StateError('Unexpected test schema index.');
    }

    final foreignKeyErrors = await db.rawQuery('PRAGMA foreign_key_check');

    if (foreignKeyErrors.isNotEmpty) {
      throw StateError('Test schema foreign key violation.');
    }
  }
}

// --------------------------------------------------
// Test-only migration runner
// --------------------------------------------------

class MigrationTestRunner {
  MigrationTestRunner({
    this.failAfterStep,
    this.missingStep,
    this.failFinalValidation = false,
  });

  final int? failAfterStep;
  final int? missingStep;
  final bool failFinalValidation;

  final List<String> events = [];

  int upgradeCalls = 0;

  Future<void> upgrade(Database db, int oldVersion, int newVersion) async {
    upgradeCalls++;

    if (oldVersion < 1 ||
        oldVersion >= newVersion ||
        newVersion > MigrationTestSchema.latestVersion) {
      throw StateError('Invalid test migration request.');
    }

    for (var version = oldVersion; version < newVersion; version++) {
      if (missingStep == version) {
        throw StateError(
          'Missing test migration step: '
          '$version -> ${version + 1}.',
        );
      }

      await MigrationTestSchema.migrateStep(db, version);

      events.add('$version->${version + 1}');

      if (failAfterStep == version) {
        throw StateError('Simulated migration failure after step $version.');
      }
    }

    events.add('final-validation');

    await MigrationTestSchema.validate(db, newVersion);

    if (failFinalValidation) {
      throw StateError('Simulated final validation failure.');
    }
  }
}

// --------------------------------------------------
// Migration transaction integration tests
// --------------------------------------------------

void main() {
  late Directory tempDirectory;
  late String databasePath;

  final managedDatabases = <AppDatabase>[];

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_migration_transaction_',
    );

    databasePath = p.join(tempDirectory.path, 'migration_test.db');

    managedDatabases.clear();
  });

  tearDown(() async {
    for (final database in managedDatabases.reversed) {
      await database.close();
    }

    managedDatabases.clear();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  // --------------------------------------------------
  // Test helpers
  // --------------------------------------------------

  AppDatabase createDatabase(
    int version, {
    MigrationTestRunner? runner,
    Future<void> Function(Database db)? onValidate,
  }) {
    final migrationRunner = runner ?? MigrationTestRunner();

    final database = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
      schemaVersion: version,
      onCreate: MigrationTestSchema.create,
      onUpgrade: migrationRunner.upgrade,
      onValidate:
          onValidate ?? (db) => MigrationTestSchema.validate(db, version),
    );

    managedDatabases.add(database);

    return database;
  }

  Future<int> readUserVersion(Database db) async {
    final rows = await db.rawQuery('PRAGMA user_version');

    return rows.single['user_version'] as int;
  }

  Future<bool> tableExists(Database db, String table) async {
    final rows = await db.rawQuery(
      '''
      SELECT name
      FROM sqlite_master
      WHERE type = 'table' AND name = ?
      ''',
      [table],
    );

    return rows.isNotEmpty;
  }

  Future<Map<String, Object?>> snapshotDatabase(Database db) async {
    final hasDetails = await tableExists(db, MigrationTestSchema.detailsTable);

    return {
      'userVersion': await readUserVersion(db),
      'schema': await db.rawQuery('''
        SELECT type, name, tbl_name, sql
        FROM sqlite_master
        ORDER BY type, name
        '''),
      'objects': await db.query(
        MigrationTestSchema.objectsTable,
        orderBy: 'id',
      ),
      'details': hasDetails
          ? await db.query(
              MigrationTestSchema.detailsTable,
              orderBy: 'object_id',
            )
          : null,
    };
  }

  Future<Map<String, Object?>> inspectSnapshot() async {
    final db = await databaseFactoryFfi.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );

    try {
      return await snapshotDatabase(db);
    } finally {
      await db.close();
    }
  }

  Future<Map<String, Object?>> seedDatabase(int version) async {
    final database = createDatabase(version);

    await database.open();

    try {
      await database.database.transaction((txn) async {
        for (final entry in [
          (id: 7, name: 'First object'),
          (id: 19, name: 'Second object'),
        ]) {
          await txn.insert(MigrationTestSchema.objectsTable, {
            'id': entry.id,
            'name': entry.name,
            if (version >= 2) 'note': 'Original note',
          });

          if (version >= 3) {
            await txn.insert(MigrationTestSchema.detailsTable, {
              'object_id': entry.id,
              'detail': 'Original detail',
            });
          }
        }
      });

      return await snapshotDatabase(database.database);
    } finally {
      await database.close();
    }
  }

  Future<void> expectIntegrity(Database db) async {
    final foreignKeyErrors = await db.rawQuery('PRAGMA foreign_key_check');

    final integrity = await db.rawQuery('PRAGMA integrity_check');

    expect(foreignKeyErrors, isEmpty);

    expect(integrity.single.values.single, 'ok');
  }

  Future<void> expectRejected(AppDatabase database) async {
    await expectLater(database.open(), throwsA(isA<StateError>()));

    expect(database.isOpen, isFalse);

    expect(() => database.database, throwsA(isA<StateError>()));
  }

  Future<void> expectRollback(
    MigrationTestRunner runner,
    List<String> expectedEvents,
  ) async {
    final before = await seedDatabase(1);

    final database = createDatabase(4, runner: runner);

    await expectRejected(database);

    expect(runner.upgradeCalls, 1);

    expect(runner.events, equals(expectedEvents));

    expect(await inspectSnapshot(), equals(before));

    final reopened = createDatabase(1);

    await reopened.open();

    expect(await snapshotDatabase(reopened.database), equals(before));

    await expectIntegrity(reopened.database);
  }

  // --------------------------------------------------
  // MTV-01 - Fresh latest schema
  // --------------------------------------------------

  test('MTV-01: fresh latest schema skips migration', () async {
    final runner = MigrationTestRunner();

    final database = createDatabase(4, runner: runner);

    await database.open();

    expect(database.isOpen, isTrue);
    expect(runner.upgradeCalls, 0);
    expect(runner.events, isEmpty);

    expect(await readUserVersion(database.database), 4);

    await MigrationTestSchema.validate(database.database, 4);

    await expectIntegrity(database.database);
  });

  // --------------------------------------------------
  // MTV-02 through MTV-04 - Single-step upgrades
  // --------------------------------------------------

  for (var sourceVersion = 1; sourceVersion <= 3; sourceVersion++) {
    final targetVersion = sourceVersion + 1;

    final testId = 'MTV-0${sourceVersion + 1}';

    test('$testId: single-step upgrade '
        'V$sourceVersion to V$targetVersion', () async {
      await seedDatabase(sourceVersion);

      final runner = MigrationTestRunner();

      final database = createDatabase(targetVersion, runner: runner);

      await database.open();

      expect(database.isOpen, isTrue);

      expect(runner.upgradeCalls, 1);

      expect(runner.events, [
        '$sourceVersion->$targetVersion',
        'final-validation',
      ]);

      expect(await readUserVersion(database.database), targetVersion);

      final objects = await database.database.query(
        MigrationTestSchema.objectsTable,
        orderBy: 'id',
      );

      expect(objects.map((row) => row['id']).toList(), [7, 19]);

      if (targetVersion == 2) {
        expect(
          objects.every((row) => row['note'] == 'Migrated from V1'),
          isTrue,
        );
      }

      if (targetVersion == 3) {
        final details = await database.database.query(
          MigrationTestSchema.detailsTable,
          orderBy: 'object_id',
        );

        expect(details, hasLength(2));

        expect(
          details.every((row) => row['detail'] == 'Migrated from V2'),
          isTrue,
        );
      }

      if (targetVersion == 4) {
        expect(objects.every((row) => row['note'] == 'Migrated to V4'), isTrue);
      }

      await expectIntegrity(database.database);
    });
  }

  // --------------------------------------------------
  // MTV-05 - Sequential V1 to V4
  // --------------------------------------------------

  test('MTV-05: sequential V1 to V4 upgrade', () async {
    await seedDatabase(1);

    final runner = MigrationTestRunner();

    final database = createDatabase(4, runner: runner);

    await database.open();

    expect(runner.upgradeCalls, 1);

    expect(runner.events, ['1->2', '2->3', '3->4', 'final-validation']);

    expect(await readUserVersion(database.database), 4);

    await expectIntegrity(database.database);
  });

  // --------------------------------------------------
  // MTV-06 - Sequential V2 to V4
  // --------------------------------------------------

  test('MTV-06: sequential V2 to V4 upgrade', () async {
    await seedDatabase(2);

    final runner = MigrationTestRunner();

    final database = createDatabase(4, runner: runner);

    await database.open();

    expect(runner.upgradeCalls, 1);

    expect(runner.events, ['2->3', '3->4', 'final-validation']);

    expect(await readUserVersion(database.database), 4);

    await expectIntegrity(database.database);
  });

  // --------------------------------------------------
  // MTV-07 - Existing records preserved
  // --------------------------------------------------

  test('MTV-07: existing record identities and names preserved', () async {
    await seedDatabase(1);

    final database = createDatabase(4);

    await database.open();

    final objects = await database.database.query(
      MigrationTestSchema.objectsTable,
      orderBy: 'id',
    );

    expect(objects, [
      {'id': 7, 'name': 'First object', 'note': 'Migrated to V4'},
      {'id': 19, 'name': 'Second object', 'note': 'Migrated to V4'},
    ]);

    final details = await database.database.query(
      MigrationTestSchema.detailsTable,
      orderBy: 'object_id',
    );

    expect(details, [
      {'object_id': 7, 'detail': 'Migrated from V2'},
      {'object_id': 19, 'detail': 'Migrated from V2'},
    ]);
  });

  // --------------------------------------------------
  // MTV-08 - Foreign key preservation
  // --------------------------------------------------

  test('MTV-08: foreign keys remain enforced after migration', () async {
    await seedDatabase(3);

    final database = createDatabase(4);

    await database.open();

    final foreignKeys = await database.database.rawQuery('PRAGMA foreign_keys');

    expect(foreignKeys.single.values.single, 1);

    final details = await database.database.query(
      MigrationTestSchema.detailsTable,
      orderBy: 'object_id',
    );

    expect(details, [
      {'object_id': 7, 'detail': 'Original detail'},
      {'object_id': 19, 'detail': 'Original detail'},
    ]);

    await expectLater(
      database.database.insert(MigrationTestSchema.detailsTable, {
        'object_id': 999,
        'detail': 'Invalid relationship',
      }),
      throwsA(isA<DatabaseException>()),
    );

    await database.database.delete(
      MigrationTestSchema.objectsTable,
      where: 'id = ?',
      whereArgs: [7],
    );

    final remainingDetails = await database.database.query(
      MigrationTestSchema.detailsTable,
    );

    expect(remainingDetails, hasLength(1));

    expect(remainingDetails.single['object_id'], 19);

    await expectIntegrity(database.database);
  });

  // --------------------------------------------------
  // MTV-09 - Validation order
  // --------------------------------------------------

  test('MTV-09: final validation precedes opening validation', () async {
    await seedDatabase(1);

    final runner = MigrationTestRunner();

    final database = createDatabase(
      4,
      runner: runner,
      onValidate: (db) async {
        runner.events.add('opening-validation');

        expect(await readUserVersion(db), 4);

        await MigrationTestSchema.validate(db, 4);
      },
    );

    await database.open();

    expect(runner.events, [
      '1->2',
      '2->3',
      '3->4',
      'final-validation',
      'opening-validation',
    ]);

    expect(database.isOpen, isTrue);
  });

  // --------------------------------------------------
  // MTV-10 - First-step rollback
  // --------------------------------------------------

  test('MTV-10: first-step failure rolls back DDL and DML', () async {
    await expectRollback(MigrationTestRunner(failAfterStep: 1), ['1->2']);
  });

  // --------------------------------------------------
  // MTV-11 - Second-step rollback
  // --------------------------------------------------

  test('MTV-11: second-step failure rolls back earlier changes', () async {
    await expectRollback(MigrationTestRunner(failAfterStep: 2), [
      '1->2',
      '2->3',
    ]);
  });

  // --------------------------------------------------
  // MTV-12 - Final-step rollback
  // --------------------------------------------------

  test('MTV-12: final-step failure rolls back all changes', () async {
    await expectRollback(MigrationTestRunner(failAfterStep: 3), [
      '1->2',
      '2->3',
      '3->4',
    ]);
  });

  // --------------------------------------------------
  // MTV-13 - Final validation rollback
  // --------------------------------------------------

  test('MTV-13: final validation failure rolls back migration', () async {
    await expectRollback(MigrationTestRunner(failFinalValidation: true), [
      '1->2',
      '2->3',
      '3->4',
      'final-validation',
    ]);
  });

  // --------------------------------------------------
  // MTV-14 - Missing migration step
  // --------------------------------------------------

  test('MTV-14: missing step rolls back completed steps', () async {
    await expectRollback(MigrationTestRunner(missingStep: 2), ['1->2']);
  });

  // --------------------------------------------------
  // MTV-15 - Schema version preservation
  // --------------------------------------------------

  test('MTV-15: failed upgrade preserves original user_version', () async {
    await seedDatabase(2);

    final database = createDatabase(
      4,
      runner: MigrationTestRunner(failAfterStep: 3),
    );

    await expectRejected(database);

    final snapshot = await inspectSnapshot();

    expect(snapshot['userVersion'], 2);
  });

  // --------------------------------------------------
  // MTV-16 - Logical database preservation
  // --------------------------------------------------

  test('MTV-16: rollback preserves existing related data', () async {
    final before = await seedDatabase(3);

    final database = createDatabase(
      4,
      runner: MigrationTestRunner(failFinalValidation: true),
    );

    await expectRejected(database);

    expect(await inspectSnapshot(), equals(before));
  });

  // --------------------------------------------------
  // MTV-17 - Retry after rollback
  // --------------------------------------------------

  test('MTV-17: successful retry after failed migration', () async {
    final before = await seedDatabase(1);

    var attempts = 0;

    final failedRunner = MigrationTestRunner(failAfterStep: 2);

    final successfulRunner = MigrationTestRunner();

    final database = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
      schemaVersion: 4,
      onCreate: MigrationTestSchema.create,
      onUpgrade: (db, oldVersion, newVersion) async {
        attempts++;

        final runner = attempts == 1 ? failedRunner : successfulRunner;

        await runner.upgrade(db, oldVersion, newVersion);
      },
      onValidate: (db) => MigrationTestSchema.validate(db, 4),
    );

    managedDatabases.add(database);

    await expectRejected(database);

    expect(attempts, 1);

    expect(await inspectSnapshot(), equals(before));

    await database.open();

    expect(database.isOpen, isTrue);
    expect(attempts, 2);

    expect(successfulRunner.events, [
      '1->2',
      '2->3',
      '3->4',
      'final-validation',
    ]);

    expect(await readUserVersion(database.database), 4);

    await expectIntegrity(database.database);
  });

  // --------------------------------------------------
  // MTV-18 - Reopening migrated database
  // --------------------------------------------------

  test('MTV-18: reopening migrated database skips migration', () async {
    await seedDatabase(1);

    final runner = MigrationTestRunner();

    final database = createDatabase(4, runner: runner);

    await database.open();

    final before = await snapshotDatabase(database.database);

    await database.close();

    await database.open();

    expect(database.isOpen, isTrue);

    expect(runner.upgradeCalls, 1);

    expect(await snapshotDatabase(database.database), equals(before));
  });

  // --------------------------------------------------
  // MTV-19 - Downgrade after migration
  // --------------------------------------------------

  test('MTV-19: downgrade rejection preserves migrated database', () async {
    await seedDatabase(1);

    final latest = createDatabase(4);

    await latest.open();

    final before = await snapshotDatabase(latest.database);

    await latest.close();

    final older = createDatabase(2);

    await expectRejected(older);

    expect(await inspectSnapshot(), equals(before));

    final reopened = createDatabase(4);

    await reopened.open();

    await expectIntegrity(reopened.database);
  });

  // --------------------------------------------------
  // MTV-20 - Post-migration integrity
  // --------------------------------------------------

  test('MTV-20: migrated database supports normal operations', () async {
    await seedDatabase(1);

    final database = createDatabase(4);

    await database.open();

    await database.database.transaction((txn) async {
      await txn.insert(MigrationTestSchema.objectsTable, {
        'id': 31,
        'name': 'New object',
        'note': 'Created after migration',
      });

      await txn.insert(MigrationTestSchema.detailsTable, {
        'object_id': 31,
        'detail': 'New detail',
      });
    });

    await database.close();

    await database.open();

    final objects = await database.database.query(
      MigrationTestSchema.objectsTable,
      orderBy: 'id',
    );

    expect(objects.map((row) => row['id']).toList(), [7, 19, 31]);

    final details = await database.database.query(
      MigrationTestSchema.detailsTable,
      orderBy: 'object_id',
    );

    expect(details, hasLength(3));

    expect(await readUserVersion(database.database), 4);

    await MigrationTestSchema.validate(database.database, 4);

    await expectIntegrity(database.database);
  });
}
