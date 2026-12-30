import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDirectory;
  late String testDatabasePath;
  late AppDatabase appDatabase;
  late Database db;

  const collectionTable = DatabaseSchema.collectionTable;
  const planTable = DatabaseSchema.planTable;
  const selectionTable = DatabaseSchema.selectionTable;
  const configurationTable = DatabaseSchema.configurationTable;
  const metadataTable = DatabaseSchema.metadataTable;

  const maxMonetaryValue = DatabaseSchema.maxMonetaryValue;

  const testTimestamp = 1798588800000;

  Future<int> insertObject({Map<String, Object?> overrides = const {}}) {
    return db.insert(collectionTable, {
      'object_id': 1,
      'group_id': 'clothes',
      'name': 'Test object',
      'created_at': testTimestamp,
      ...overrides,
    });
  }

  Future<int> insertPlan({Map<String, Object?> overrides = const {}}) {
    return db.insert(planTable, {
      'plan_id': 1,
      'plan_date': '2026-12-30',
      'name': 'Test plan',
      'created_at': testTimestamp,
      ...overrides,
    });
  }

  Future<int> insertSelection({Map<String, Object?> overrides = const {}}) {
    return db.insert(selectionTable, {
      'plan_id': 1,
      'object_id': 1,
      ...overrides,
    });
  }

  Future<void> expectConstraintFailure(Future<Object?> operation) async {
    await expectLater(operation, throwsA(isA<DatabaseException>()));
  }

  Future<int> countRows(String table) async {
    final rows = await db.rawQuery('SELECT COUNT(*) AS count FROM $table');

    return rows.single['count'] as int;
  }

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('mlp_schema_test_');

    testDatabasePath = p.join(tempDirectory.path, 'schema_test.db');

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: testDatabasePath,
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
    );

    await appDatabase.open();

    db = appDatabase.database;
  });

  tearDown(() async {
    await appDatabase.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  group('Physical Schema', () {
    test('PST-01 - Schema version', () async {
      expect(await db.getVersion(), 1);
    });

    test('PST-02 - Physical tables', () async {
      final rows = await db.rawQuery('''
        SELECT name
        FROM sqlite_master
        WHERE type = 'table'
          AND name NOT LIKE 'sqlite_%'
      ''');

      expect(
        rows.map((row) => row['name']),
        unorderedEquals([
          'collection_objects',
          'daily_plans',
          'plan_selections',
          'group_configuration',
          'metadata',
        ]),
      );
    });

    test('PST-03 - Physical columns', () async {
      const expectedColumns = {
        'collection_objects': [
          'object_id',
          'group_id',
          'name',
          'note',
          'status',
          'image_ref',
          'created_at',
          'purchase_value',
          'purchase_currency',
          'purchase_date',
        ],
        'daily_plans': [
          'plan_id',
          'plan_date',
          'name',
          'note',
          'rating',
          'created_at',
        ],
        'plan_selections': [
          'plan_id',
          'object_id',
          'service_cost',
          'service_currency',
        ],
        'group_configuration': ['group_id', 'enabled'],
        'metadata': ['key', 'value'],
      };

      for (final entry in expectedColumns.entries) {
        final rows = await db.rawQuery('PRAGMA table_info(${entry.key})');

        expect(
          rows.map((row) => row['name']),
          orderedEquals(entry.value),
          reason: entry.key,
        );
      }
    });

    test('PST-04 - Secondary indexes', () async {
      final rows = await db.rawQuery('''
        SELECT name
        FROM sqlite_master
        WHERE type = 'index'
          AND sql IS NOT NULL
      ''');

      const expectedIndexes = {
        'idx_collection_group_status': ['group_id', 'status'],
        'idx_daily_plans_date': ['plan_date'],
        'idx_plan_selections_object': ['object_id'],
        'idx_collection_purchase_date': ['purchase_date'],
      };

      expect(
        rows.map((row) => row['name']),
        unorderedEquals(expectedIndexes.keys),
      );

      for (final entry in expectedIndexes.entries) {
        final columns = await db.rawQuery('PRAGMA index_info(${entry.key})');

        expect(
          columns.map((row) => row['name']),
          orderedEquals(entry.value),
          reason: entry.key,
        );
      }
    });
  });

  group('Initial Data', () {
    test('PST-05 - System group initialization', () async {
      final rows = await db.query(configurationTable);

      expect(rows.length, 10);

      expect(
        rows.map((row) => row['group_id']),
        unorderedEquals([
          'clothes',
          'footwear',
          'accessories',
          'bags',
          'fragrances',
          'cosmetics',
          'hair',
          'nails',
          'makeup',
          'beard',
        ]),
      );

      for (final row in rows) {
        expect(row['enabled'], 1);
      }
    });

    test('PST-06 - Persistent counter initialization', () async {
      final rows = await db.query(metadataTable);

      final metadata = {
        for (final row in rows) row['key'] as String: row['value'] as String,
      };

      expect(metadata, {'nextObjectId': '1', 'nextPlanId': '1'});
    });

    test('PST-07 - Empty business tables', () async {
      expect(await countRows(collectionTable), 0);
      expect(await countRows(planTable), 0);
      expect(await countRows(selectionTable), 0);
    });
  });

  group('Native Field Constraints', () {
    test('PST-08 - Group boolean constraint', () async {
      for (final invalidValue in [-1, 2, 0.5, 'invalid', null]) {
        await expectConstraintFailure(
          db.update(
            configurationTable,
            {'enabled': invalidValue},
            where: 'group_id = ?',
            whereArgs: ['clothes'],
          ),
        );
      }

      for (final validValue in [0, 1]) {
        expect(
          await db.update(
            configurationTable,
            {'enabled': validValue},
            where: 'group_id = ?',
            whereArgs: ['clothes'],
          ),
          1,
        );
      }
    });

    test('PST-09 - Collection status constraint', () async {
      for (final invalidValue in [-1, 2, 0.5, 'invalid', null]) {
        await expectConstraintFailure(
          insertObject(overrides: {'status': invalidValue}),
        );
      }

      await insertObject();

      final rows = await db.query(collectionTable);

      expect(rows.single['status'], 0);

      expect(await db.update(collectionTable, {'status': 1}), 1);
    });

    test('PST-10 - Positive entity IDs', () async {
      for (final invalidId in [-1, 0]) {
        await expectConstraintFailure(
          insertObject(overrides: {'object_id': invalidId}),
        );

        await expectConstraintFailure(
          insertPlan(overrides: {'plan_id': invalidId}),
        );
      }

      await insertObject();
      await insertPlan();

      expect(await countRows(collectionTable), 1);
      expect(await countRows(planTable), 1);
    });

    test('PST-11 - Rating constraint', () async {
      for (final invalidRating in [-1, 6, 2.5, 'invalid', null]) {
        await expectConstraintFailure(
          insertPlan(overrides: {'rating': invalidRating}),
        );
      }

      await insertPlan();

      final rows = await db.query(planTable);

      expect(rows.single['rating'], 0);

      for (var rating = 0; rating <= 5; rating++) {
        expect(await db.update(planTable, {'rating': rating}), 1);
      }
    });

    test('PST-12 - Purchase value constraint', () async {
      for (final invalidValue in [-1, maxMonetaryValue + 1, 1.5, 'invalid']) {
        await expectConstraintFailure(
          insertObject(
            overrides: {
              'purchase_value': invalidValue,
              'purchase_currency': 'USD',
            },
          ),
        );
      }

      await insertObject();

      for (final validValue in [0, maxMonetaryValue]) {
        expect(
          await db.update(collectionTable, {
            'purchase_value': validValue,
            'purchase_currency': 'USD',
          }),
          1,
        );
      }

      expect(
        await db.update(collectionTable, {
          'purchase_value': null,
          'purchase_currency': null,
        }),
        1,
      );
    });

    test('PST-13 - Purchase currency requirement', () async {
      for (final value in [0, 1000]) {
        await expectConstraintFailure(
          insertObject(
            overrides: {'purchase_value': value, 'purchase_currency': null},
          ),
        );
      }

      await insertObject(
        overrides: {'purchase_value': 1000, 'purchase_currency': 'USD'},
      );

      expect(await countRows(collectionTable), 1);
    });

    test('PST-14 - Service cost constraint', () async {
      await insertObject(overrides: {'group_id': 'hair'});

      await insertPlan();

      for (final invalidValue in [-1, maxMonetaryValue + 1, 1.5, 'invalid']) {
        await expectConstraintFailure(
          insertSelection(
            overrides: {
              'service_cost': invalidValue,
              'service_currency': 'USD',
            },
          ),
        );
      }

      await insertSelection();

      for (final validValue in [0, maxMonetaryValue]) {
        expect(
          await db.update(selectionTable, {
            'service_cost': validValue,
            'service_currency': 'USD',
          }),
          1,
        );
      }

      expect(
        await db.update(selectionTable, {
          'service_cost': null,
          'service_currency': null,
        }),
        1,
      );
    });

    test('PST-15 - Service currency requirement', () async {
      await insertObject(overrides: {'group_id': 'hair'});

      await insertPlan();

      for (final value in [0, 1000]) {
        await expectConstraintFailure(
          insertSelection(
            overrides: {'service_cost': value, 'service_currency': null},
          ),
        );
      }

      await insertSelection(
        overrides: {'service_cost': 1000, 'service_currency': 'USD'},
      );

      expect(await countRows(selectionTable), 1);
    });
  });

  group('Relational Integrity', () {
    test('PST-16 - Composite selection key', () async {
      await insertObject();
      await insertPlan();
      await insertSelection();

      await expectConstraintFailure(insertSelection());

      await insertObject(overrides: {'object_id': 2});

      await insertSelection(overrides: {'object_id': 2});

      await insertPlan(overrides: {'plan_id': 2});

      await insertSelection(overrides: {'plan_id': 2});

      expect(await countRows(selectionTable), 3);
    });

    test('PST-17 - Foreign key integrity', () async {
      final pragma = await db.rawQuery('PRAGMA foreign_keys');

      expect(pragma.single['foreign_keys'], 1);

      await expectConstraintFailure(
        insertObject(overrides: {'group_id': 'unknown_group'}),
      );

      await insertObject();
      await insertPlan();

      await expectConstraintFailure(
        insertSelection(overrides: {'plan_id': 999}),
      );

      await expectConstraintFailure(
        insertSelection(overrides: {'object_id': 999}),
      );

      await insertSelection();

      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    test('PST-18 - Cascade and restrict behavior', () async {
      await insertObject();
      await insertPlan();
      await insertSelection();

      await expectConstraintFailure(
        db.delete(
          configurationTable,
          where: 'group_id = ?',
          whereArgs: ['clothes'],
        ),
      );

      await expectConstraintFailure(
        db.delete(collectionTable, where: 'object_id = ?', whereArgs: [1]),
      );

      expect(await countRows(selectionTable), 1);

      expect(
        await db.delete(planTable, where: 'plan_id = ?', whereArgs: [1]),
        1,
      );

      expect(await countRows(selectionTable), 0);
      expect(await countRows(collectionTable), 1);

      expect(
        await db.delete(
          collectionTable,
          where: 'object_id = ?',
          whereArgs: [1],
        ),
        1,
      );

      expect(await countRows(collectionTable), 0);
    });
  });

  group('Initialization & Persistence', () {
    test('PST-19 - Reopen without reinitialization', () async {
      await insertObject();
      await insertPlan();
      await insertSelection();

      await db.update(
        configurationTable,
        {'enabled': 0},
        where: 'group_id = ?',
        whereArgs: ['beard'],
      );

      await db.update(
        metadataTable,
        {'value': '2'},
        where: 'key = ?',
        whereArgs: ['nextObjectId'],
      );

      await db.update(
        metadataTable,
        {'value': '2'},
        where: 'key = ?',
        whereArgs: ['nextPlanId'],
      );

      await appDatabase.close();
      await appDatabase.open();

      db = appDatabase.database;

      expect(await db.getVersion(), 1);
      expect(await countRows(configurationTable), 10);
      expect(await countRows(metadataTable), 2);

      expect(await countRows(collectionTable), 1);
      expect(await countRows(planTable), 1);
      expect(await countRows(selectionTable), 1);

      final groups = await db.query(
        configurationTable,
        where: 'group_id = ?',
        whereArgs: ['beard'],
      );

      expect(groups.single['enabled'], 0);

      final metadata = await db.query(metadataTable);

      expect(
        {for (final row in metadata) row['key']: row['value']},
        {'nextObjectId': '2', 'nextPlanId': '2'},
      );
    });

    test('PST-20 - Atomic schema initialization', () async {
      final failurePath = p.join(
        tempDirectory.path,
        'initialization_failure.db',
      );

      var creationAttempts = 0;

      final instance = AppDatabase(
        factory: databaseFactoryFfi,
        databasePath: failurePath,
        schemaVersion: DatabaseSchema.version,
        onCreate: (database, version) async {
          creationAttempts++;

          await DatabaseSchema.create(database, version);

          if (creationAttempts == 1) {
            throw StateError('Simulated schema initialization failure.');
          }
        },
      );

      try {
        await expectLater(instance.open(), throwsA(anything));

        expect(instance.isOpen, isFalse);

        await instance.open();

        expect(instance.isOpen, isTrue);
        expect(creationAttempts, 2);

        final groups = await instance.database.query(configurationTable);

        final metadata = await instance.database.query(metadataTable);

        expect(groups.length, 10);
        expect(metadata.length, 2);

        expect(await instance.database.getVersion(), 1);

        expect(
          await instance.database.rawQuery('PRAGMA foreign_key_check'),
          isEmpty,
        );
      } finally {
        await instance.close();
      }
    });
  });
}
