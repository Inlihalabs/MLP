import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_migrations.dart';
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
      'mlp_production_migration_',
    );

    databasePath = p.join(tempDirectory.path, 'mlp.db');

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

  AppDatabase createAppDatabase({
    int version = DatabaseSchema.version,
    Future<void> Function(Database db, int oldVersion, int newVersion)?
    onUpgrade,
  }) {
    final database = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: databasePath,
      schemaVersion: version,
      onCreate: DatabaseSchema.create,
      onUpgrade: onUpgrade ?? DatabaseMigrations.upgrade,
      onValidate: DatabaseSchema.validateSystemData,
    );

    managedDatabases.add(database);

    return database;
  }

  Future<AppDatabase> openProductionDatabase() async {
    final database = createAppDatabase();

    await database.open();

    return database;
  }

  Matcher stateErrorContaining(String message) {
    return isA<StateError>().having(
      (error) => error.message,
      'message',
      contains(message),
    );
  }

  Future<int> readUserVersion(Database db) async {
    final rows = await db.rawQuery('PRAGMA user_version');

    return rows.single['user_version'] as int;
  }

  Future<Map<String, Object?>> snapshotDatabase(Database db) async {
    return {
      'userVersion': await readUserVersion(db),
      'schema': await db.rawQuery('''
        SELECT type, name, tbl_name, sql
        FROM sqlite_master
        ORDER BY type, name
        '''),
      'groups': await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id',
      ),
      'objects': await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id',
      ),
      'plans': await db.query(DatabaseSchema.planTable, orderBy: 'plan_id'),
      'selections': await db.query(
        DatabaseSchema.selectionTable,
        orderBy: 'plan_id, object_id',
      ),
      'metadata': await db.query(DatabaseSchema.metadataTable, orderBy: 'key'),
    };
  }

  Future<void> seedBusinessData(Database db) async {
    await db.transaction((txn) async {
      await txn.update(
        DatabaseSchema.configurationTable,
        {'enabled': 0},
        where: 'group_id = ?',
        whereArgs: ['hair'],
      );

      await txn.insert(DatabaseSchema.collectionTable, {
        'object_id': 7,
        'group_id': 'clothes',
        'name': 'Migration test object',
        'note': 'Preserve object note',
        'status': 0,
        'image_ref': 'test-image.jpg',
        'created_at': 1700000000000,
        'purchase_value': 125000,
        'purchase_currency': 'USD',
        'purchase_date': '2026-12-30',
      });

      await txn.insert(DatabaseSchema.planTable, {
        'plan_id': 11,
        'plan_date': '2026-12-31',
        'name': 'Migration test plan',
        'note': 'Preserve plan note',
        'rating': 4,
        'created_at': 1700000001000,
      });

      await txn.insert(DatabaseSchema.selectionTable, {
        'plan_id': 11,
        'object_id': 7,
        'service_cost': null,
        'service_currency': null,
      });

      await txn.update(
        DatabaseSchema.metadataTable,
        {'value': '100'},
        where: 'key = ?',
        whereArgs: [DatabaseSchema.nextObjectIdKey],
      );

      await txn.update(
        DatabaseSchema.metadataTable,
        {'value': '200'},
        where: 'key = ?',
        whereArgs: [DatabaseSchema.nextPlanIdKey],
      );

      await txn.insert(DatabaseSchema.metadataTable, {
        'key': 'migrationTestMetadata',
        'value': 'Preserve metadata',
      });
    });
  }

  Future<void> expectIntegrity(Database db) async {
    final foreignKeyErrors = await db.rawQuery('PRAGMA foreign_key_check');

    final integrity = await db.rawQuery('PRAGMA integrity_check');

    expect(foreignKeyErrors, isEmpty);

    expect(integrity.single.values.single, 'ok');
  }

  // --------------------------------------------------
  // PMV-01 - Production version baseline
  // --------------------------------------------------

  test('PMV-01: production schema remains version 1', () {
    expect(DatabaseSchema.version, 1);
  });

  // --------------------------------------------------
  // PMV-02 through PMV-11 - Request rejection
  // --------------------------------------------------

  final rejectionCases = [
    (
      id: 'PMV-02',
      description: 'negative source version',
      oldVersion: -1,
      newVersion: 1,
      message: 'Invalid database upgrade request: -1 -> 1.',
    ),
    (
      id: 'PMV-03',
      description: 'zero source version',
      oldVersion: 0,
      newVersion: 1,
      message: 'Invalid database upgrade request: 0 -> 1.',
    ),
    (
      id: 'PMV-04',
      description: 'same version',
      oldVersion: 1,
      newVersion: 1,
      message: 'Invalid database upgrade request: 1 -> 1.',
    ),
    (
      id: 'PMV-05',
      description: 'downgrade request',
      oldVersion: 2,
      newVersion: 1,
      message: 'Invalid database upgrade request: 2 -> 1.',
    ),
    (
      id: 'PMV-06',
      description: 'zero target version',
      oldVersion: 1,
      newVersion: 0,
      message: 'Invalid database upgrade request: 1 -> 0.',
    ),
    (
      id: 'PMV-07',
      description: 'negative target version',
      oldVersion: 1,
      newVersion: -1,
      message: 'Invalid database upgrade request: 1 -> -1.',
    ),
    (
      id: 'PMV-08',
      description: 'unsupported V1 to V2 upgrade',
      oldVersion: 1,
      newVersion: 2,
      message: 'Unsupported database upgrade target: 2.',
    ),
    (
      id: 'PMV-09',
      description: 'unsupported V1 to V3 upgrade',
      oldVersion: 1,
      newVersion: 3,
      message: 'Unsupported database upgrade target: 3.',
    ),
    (
      id: 'PMV-10',
      description: 'unsupported V2 to V3 upgrade',
      oldVersion: 2,
      newVersion: 3,
      message: 'Unsupported database upgrade target: 3.',
    ),
    (
      id: 'PMV-11',
      description: 'invalid direction before target validation',
      oldVersion: 3,
      newVersion: 2,
      message: 'Invalid database upgrade request: 3 -> 2.',
    ),
  ];

  for (final scenario in rejectionCases) {
    test('${scenario.id}: rejects ${scenario.description}', () async {
      final database = await openProductionDatabase();

      await expectLater(
        DatabaseMigrations.upgrade(
          database.database,
          scenario.oldVersion,
          scenario.newVersion,
        ),
        throwsA(stateErrorContaining(scenario.message)),
      );

      expect(database.isOpen, isTrue);

      expect(await readUserVersion(database.database), DatabaseSchema.version);

      await DatabaseSchema.validateSystemData(database.database);
    });
  }

  // --------------------------------------------------
  // PMV-12 - Rejected requests preserve all data
  // --------------------------------------------------

  test('PMV-12: rejected migration requests preserve all data', () async {
    final database = await openProductionDatabase();

    await seedBusinessData(database.database);

    final before = await snapshotDatabase(database.database);

    for (final scenario in rejectionCases) {
      await expectLater(
        DatabaseMigrations.upgrade(
          database.database,
          scenario.oldVersion,
          scenario.newVersion,
        ),
        throwsA(isA<StateError>()),
      );

      expect(await snapshotDatabase(database.database), equals(before));
    }

    await expectIntegrity(database.database);
  });

  // --------------------------------------------------
  // PMV-13 - Fresh production startup
  // --------------------------------------------------

  test('PMV-13: fresh V1 startup does not execute migration', () async {
    var upgradeCalls = 0;

    final database = createAppDatabase(
      onUpgrade: (db, oldVersion, newVersion) async {
        upgradeCalls++;

        await DatabaseMigrations.upgrade(db, oldVersion, newVersion);
      },
    );

    await database.open();

    expect(database.isOpen, isTrue);
    expect(upgradeCalls, 0);

    expect(await readUserVersion(database.database), DatabaseSchema.version);

    expect(
      await database.database.query(DatabaseSchema.configurationTable),
      hasLength(10),
    );

    expect(
      await database.database.query(DatabaseSchema.metadataTable),
      hasLength(2),
    );

    await expectIntegrity(database.database);
  });

  // --------------------------------------------------
  // PMV-14 - Existing production startup
  // --------------------------------------------------

  test(
    'PMV-14: existing V1 startup skips migration and preserves data',
    () async {
      final original = await openProductionDatabase();

      await seedBusinessData(original.database);

      final before = await snapshotDatabase(original.database);

      await original.close();

      var upgradeCalls = 0;

      final reopened = createAppDatabase(
        onUpgrade: (db, oldVersion, newVersion) async {
          upgradeCalls++;

          await DatabaseMigrations.upgrade(db, oldVersion, newVersion);
        },
      );

      await reopened.open();

      expect(reopened.isOpen, isTrue);
      expect(upgradeCalls, 0);

      expect(await snapshotDatabase(reopened.database), equals(before));

      await expectIntegrity(reopened.database);
    },
  );

  // --------------------------------------------------
  // PMV-15 - Unsupported upgrade through AppDatabase
  // --------------------------------------------------

  test('PMV-15: unsupported upgrade fails without modifying V1 data', () async {
    final original = await openProductionDatabase();

    await seedBusinessData(original.database);

    final before = await snapshotDatabase(original.database);

    await original.close();

    var upgradeCalls = 0;

    final unsupported = createAppDatabase(
      version: 2,
      onUpgrade: (db, oldVersion, newVersion) async {
        upgradeCalls++;

        expect(oldVersion, 1);
        expect(newVersion, 2);

        await DatabaseMigrations.upgrade(db, oldVersion, newVersion);
      },
    );

    await expectLater(
      unsupported.open(),
      throwsA(stateErrorContaining('Unsupported database upgrade target: 2.')),
    );

    expect(upgradeCalls, 1);
    expect(unsupported.isOpen, isFalse);

    expect(() => unsupported.database, throwsA(isA<StateError>()));

    final reopened = await openProductionDatabase();

    expect(await snapshotDatabase(reopened.database), equals(before));

    await expectIntegrity(reopened.database);
  });

  // --------------------------------------------------
  // PMV-16 - Downgrade protection
  // --------------------------------------------------

  test('PMV-16: downgrade rejection preserves newer database', () async {
    final original = await openProductionDatabase();

    await seedBusinessData(original.database);

    // Test fixture only.
    // Simulate a database carrying a newer schema version.
    // Production migration code never changes user_version.
    await original.database.execute('PRAGMA user_version = 2');

    final before = await snapshotDatabase(original.database);

    await original.close();

    var upgradeCalls = 0;

    final olderApplication = createAppDatabase(
      onUpgrade: (db, oldVersion, newVersion) async {
        upgradeCalls++;

        await DatabaseMigrations.upgrade(db, oldVersion, newVersion);
      },
    );

    await expectLater(olderApplication.open(), throwsA(isA<StateError>()));

    expect(upgradeCalls, 0);
    expect(olderApplication.isOpen, isFalse);

    expect(() => olderApplication.database, throwsA(isA<StateError>()));

    final inspectionDb = await databaseFactoryFfi.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );

    try {
      expect(await readUserVersion(inspectionDb), 2);

      expect(await snapshotDatabase(inspectionDb), equals(before));

      await expectIntegrity(inspectionDb);
    } finally {
      await inspectionDb.close();
    }
  });
}
