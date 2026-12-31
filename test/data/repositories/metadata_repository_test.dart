import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/mappers/sqflite_model_mapper.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/models/collection_object.dart';
import 'package:my_look_planner/models/daily_plan.dart';
import 'package:my_look_planner/models/system_group.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late MetadataRepository repository;

  const objectCounter = DatabaseSchema.nextObjectIdKey;
  const planCounter = DatabaseSchema.nextPlanIdKey;

  const createdAt = 1798588800000;
  const planDate = '2026-12-30';

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_metadata_repository_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'metadata_test.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
    );

    await appDatabase.open();

    repository = MetadataRepository(appDatabase);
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

  Future<int> insertObject(
    Transaction txn, {
    String name = 'Test Object',
  }) async {
    final objectId = await repository.allocateObjectId(txn);

    final object = CollectionObject(
      objectId: objectId,
      group: SystemGroup.clothes,
      name: name,
      createdAt: createdAt,
    );

    await txn.insert(
      DatabaseSchema.collectionTable,
      SqfliteModelMapper.collectionToRow(object),
      conflictAlgorithm: ConflictAlgorithm.abort,
    );

    return objectId;
  }

  Future<int> insertPlan(Transaction txn, {String name = 'Test Plan'}) async {
    final planId = await repository.allocatePlanId(txn);

    final plan = DailyPlan(
      planId: planId,
      planDate: planDate,
      name: name,
      createdAt: createdAt,
    );

    await txn.insert(
      DatabaseSchema.planTable,
      SqfliteModelMapper.planToRow(plan),
      conflictAlgorithm: ConflictAlgorithm.abort,
    );

    return planId;
  }

  Future<int> createObject({String name = 'Test Object'}) {
    return appDatabase.database.transaction(
      (txn) => insertObject(txn, name: name),
    );
  }

  Future<int> createPlan({String name = 'Test Plan'}) {
    return appDatabase.database.transaction(
      (txn) => insertPlan(txn, name: name),
    );
  }

  Future<int> countRows(String table) async {
    final rows = await appDatabase.database.rawQuery(
      'SELECT COUNT(*) AS row_count FROM $table',
    );

    return rows.single['row_count'] as int;
  }

  Future<List<int>> readObjectIds() async {
    final rows = await appDatabase.database.query(
      DatabaseSchema.collectionTable,
      columns: ['object_id'],
      orderBy: 'object_id ASC',
    );

    return rows.map((row) => row['object_id'] as int).toList();
  }

  Future<List<int>> readPlanIds() async {
    final rows = await appDatabase.database.query(
      DatabaseSchema.planTable,
      columns: ['plan_id'],
      orderBy: 'plan_id ASC',
    );

    return rows.map((row) => row['plan_id'] as int).toList();
  }

  // Test-only helper for simulating corrupted counters.
  //
  // Production code must not directly modify these records.

  Future<void> forceCounterValue(String key, String value) async {
    final updated = await appDatabase.database.update(
      DatabaseSchema.metadataTable,
      {'value': value},
      where: 'key = ?',
      whereArgs: [key],
    );

    expect(updated, 1);
  }

  // --------------------------------------------------
  // Metadata retrieval
  // --------------------------------------------------

  group('Metadata retrieval', () {
    test('MRT-01 - Read initial identity counters', () async {
      expect(await repository.getValue(objectCounter), '1');
      expect(await repository.getValue(planCounter), '1');

      expect(await repository.requireValue(objectCounter), '1');
      expect(await repository.requireValue(planCounter), '1');
    });

    test('MRT-02 - Return null for missing optional key', () async {
      expect(await repository.getValue('missingKey'), isNull);
    });

    test('MRT-03 - Reject missing required key', () async {
      await expectLater(
        repository.requireValue('missingKey'),
        throwsStateError,
      );
    });

    test('MRT-04 - Reject blank metadata keys', () async {
      for (final key in ['', ' ', '   ', '\t', '\n']) {
        await expectLater(repository.getValue(key), throwsArgumentError);

        await expectLater(repository.requireValue(key), throwsArgumentError);

        await expectLater(
          repository.setValue(key, 'value'),
          throwsArgumentError,
        );
      }

      expect(await countRows(DatabaseSchema.metadataTable), 2);
    });
  });

  // --------------------------------------------------
  // Metadata mutation
  // --------------------------------------------------

  group('Metadata mutation', () {
    test('MRT-05 - Insert general metadata', () async {
      await repository.setValue('customKey', 'value');

      expect(await repository.getValue('customKey'), 'value');

      expect(await repository.requireValue('customKey'), 'value');

      expect(await countRows(DatabaseSchema.metadataTable), 3);
    });

    test('MRT-06 - Update metadata without duplicate rows', () async {
      await repository.setValue('customKey', 'first');
      await repository.setValue('customKey', 'second');
      await repository.setValue('customKey', 'third');

      expect(await repository.requireValue('customKey'), 'third');

      expect(await countRows(DatabaseSchema.metadataTable), 3);
    });

    test('MRT-07 - Preserve metadata values exactly', () async {
      for (final value in [
        '',
        ' ',
        '  value  ',
        'Tiếng Việt 👩‍💻',
        '日本語',
        '第一',
        'Line 1\nLine 2',
      ]) {
        await repository.setValue('customKey', value);

        expect(await repository.requireValue('customKey'), value);
      }
    });

    test('MRT-08 - Parameterize metadata keys and values', () async {
      const key = "key' OR 1=1 --";
      const value = "value'); DELETE FROM metadata; --";

      await repository.setValue(key, value);

      expect(await repository.requireValue(key), value);

      expect(await repository.requireValue(objectCounter), '1');
      expect(await repository.requireValue(planCounter), '1');

      expect(await countRows(DatabaseSchema.metadataTable), 3);
    });

    test('MRT-09 - Reject access when database is closed', () async {
      await appDatabase.close();

      await expectLater(repository.getValue('customKey'), throwsStateError);

      await expectLater(
        repository.requireValue(objectCounter),
        throwsStateError,
      );

      await expectLater(
        repository.setValue('customKey', 'value'),
        throwsStateError,
      );
    });
  });

  // --------------------------------------------------
  // Counter protection
  // --------------------------------------------------

  group('Counter protection', () {
    test('MRT-10 - Protect object identity counter', () async {
      await expectLater(
        repository.setValue(objectCounter, '100'),
        throwsArgumentError,
      );

      expect(await repository.requireValue(objectCounter), '1');
    });

    test('MRT-11 - Protect plan identity counter', () async {
      await expectLater(
        repository.setValue(planCounter, '100'),
        throwsArgumentError,
      );

      expect(await repository.requireValue(planCounter), '1');
    });
  });

  // --------------------------------------------------
  // Identity allocation
  // --------------------------------------------------

  group('Identity allocation', () {
    test('MRT-12 - Allocate sequential object IDs', () async {
      final ids = <int>[];

      for (var i = 0; i < 5; i++) {
        ids.add(await createObject());
      }

      expect(ids, [1, 2, 3, 4, 5]);
      expect(await readObjectIds(), ids);

      expect(await repository.requireValue(objectCounter), '6');

      expect(await repository.requireValue(planCounter), '1');
    });

    test('MRT-13 - Allocate sequential plan IDs', () async {
      final ids = <int>[];

      for (var i = 0; i < 5; i++) {
        ids.add(await createPlan());
      }

      expect(ids, [1, 2, 3, 4, 5]);
      expect(await readPlanIds(), ids);

      expect(await repository.requireValue(planCounter), '6');

      expect(await repository.requireValue(objectCounter), '1');
    });

    test('MRT-14 - Maintain independent identity counters', () async {
      expect(await createObject(), 1);
      expect(await createObject(), 2);
      expect(await createPlan(), 1);
      expect(await createObject(), 3);
      expect(await createPlan(), 2);

      expect(await readObjectIds(), [1, 2, 3]);
      expect(await readPlanIds(), [1, 2]);

      expect(await repository.requireValue(objectCounter), '4');
      expect(await repository.requireValue(planCounter), '3');
    });

    test('MRT-15 - Allocate multiple IDs in one transaction', () async {
      final ids = await appDatabase.database.transaction((txn) async {
        return [
          await insertObject(txn),
          await insertObject(txn),
          await insertObject(txn),
          await insertPlan(txn),
          await insertPlan(txn),
        ];
      });

      expect(ids, [1, 2, 3, 1, 2]);

      expect(await readObjectIds(), [1, 2, 3]);
      expect(await readPlanIds(), [1, 2]);

      expect(await repository.requireValue(objectCounter), '4');
      expect(await repository.requireValue(planCounter), '3');
    });
  });

  // --------------------------------------------------
  // Counter integrity
  // --------------------------------------------------

  group('Counter integrity', () {
    test('MRT-16 - Reject missing identity counters', () async {
      for (final key in [objectCounter, planCounter]) {
        await appDatabase.database.delete(
          DatabaseSchema.metadataTable,
          where: 'key = ?',
          whereArgs: [key],
        );

        await expectLater(
          key == objectCounter ? createObject() : createPlan(),
          throwsStateError,
        );

        expect(await repository.getValue(key), isNull);

        // Restore the fixture for the remaining checks.
        await appDatabase.database.insert(DatabaseSchema.metadataTable, {
          'key': key,
          'value': '1',
        });
      }

      expect(await readObjectIds(), isEmpty);
      expect(await readPlanIds(), isEmpty);
    });

    test('MRT-17 - Reject malformed identity counters', () async {
      final invalidValues = [
        '',
        ' ',
        '0',
        '-1',
        '+1',
        '001',
        '01',
        ' 1',
        '1 ',
        '1\n',
        '1.0',
        '1e3',
        '0x10',
        'abc',
        '１',
        '9223372036854775808',
        '999999999999999999999999999999',
      ];

      for (final key in [objectCounter, planCounter]) {
        for (final value in invalidValues) {
          await forceCounterValue(key, value);

          await expectLater(
            key == objectCounter ? createObject() : createPlan(),
            throwsStateError,
            reason: '$key: "$value"',
          );

          expect(await repository.requireValue(key), value);
        }
      }

      expect(await readObjectIds(), isEmpty);
      expect(await readPlanIds(), isEmpty);
    });

    test('MRT-18 - Reject exhausted identity counters', () async {
      const maxId = MetadataRepository.maxEntityId;

      for (final key in [objectCounter, planCounter]) {
        await forceCounterValue(key, maxId.toString());

        await expectLater(
          key == objectCounter ? createObject() : createPlan(),
          throwsStateError,
        );

        expect(await repository.requireValue(key), maxId.toString());
      }

      expect(await readObjectIds(), isEmpty);
      expect(await readPlanIds(), isEmpty);
    });

    test('MRT-19 - Allocate last supported identity safely', () async {
      const maxId = MetadataRepository.maxEntityId;
      const lastId = maxId - 1;

      await forceCounterValue(objectCounter, lastId.toString());

      await forceCounterValue(planCounter, lastId.toString());

      expect(await createObject(), lastId);
      expect(await createPlan(), lastId);

      expect(await readObjectIds(), [lastId]);
      expect(await readPlanIds(), [lastId]);

      expect(await repository.requireValue(objectCounter), maxId.toString());

      expect(await repository.requireValue(planCounter), maxId.toString());

      await expectLater(createObject(), throwsStateError);
      await expectLater(createPlan(), throwsStateError);

      expect(await readObjectIds(), [lastId]);
      expect(await readPlanIds(), [lastId]);
    });
  });

  // --------------------------------------------------
  // Transaction rollback
  // --------------------------------------------------

  group('Transaction rollback', () {
    test('MRT-20 - Roll back allocation before insertion', () async {
      await expectLater(
        appDatabase.database.transaction<void>((txn) async {
          final id = await repository.allocateObjectId(txn);

          expect(id, 1);

          throw StateError('Simulated creation failure.');
        }),
        throwsStateError,
      );

      expect(await repository.requireValue(objectCounter), '1');

      expect(await readObjectIds(), isEmpty);

      expect(await createObject(), 1);

      expect(await repository.requireValue(objectCounter), '2');
    });

    test('MRT-21 - Roll back counter after SQLite insert failure', () async {
      await expectLater(
        appDatabase.database.transaction<void>((txn) async {
          final objectId = await repository.allocateObjectId(txn);

          // Invalid group ID triggers a foreign key failure.

          await txn.insert(DatabaseSchema.collectionTable, {
            'object_id': objectId,
            'group_id': 'unknown_group',
            'name': 'Invalid Object',
            'created_at': createdAt,
          }, conflictAlgorithm: ConflictAlgorithm.abort);
        }),
        throwsA(isA<DatabaseException>()),
      );

      expect(await readObjectIds(), isEmpty);

      expect(await repository.requireValue(objectCounter), '1');

      expect(await createObject(), 1);
    });

    test('MRT-22 - Roll back both counters and inserted entities', () async {
      await expectLater(
        appDatabase.database.transaction<void>((txn) async {
          expect(await insertObject(txn), 1);
          expect(await insertObject(txn), 2);
          expect(await insertPlan(txn), 1);

          throw StateError('Simulated transaction failure.');
        }),
        throwsStateError,
      );

      expect(await readObjectIds(), isEmpty);
      expect(await readPlanIds(), isEmpty);

      expect(await repository.requireValue(objectCounter), '1');
      expect(await repository.requireValue(planCounter), '1');

      expect(await createObject(), 1);
      expect(await createPlan(), 1);
    });
  });

  // --------------------------------------------------
  // Persistence and non-reuse
  // --------------------------------------------------

  group('Persistence and non-reuse', () {
    test('MRT-23 - Preserve metadata and counters after reopen', () async {
      await repository.setValue('customKey', 'persistent');

      expect(await createObject(), 1);
      expect(await createObject(), 2);
      expect(await createPlan(), 1);

      await appDatabase.close();
      await appDatabase.open();

      repository = MetadataRepository(appDatabase);

      expect(await repository.requireValue('customKey'), 'persistent');

      expect(await repository.requireValue(objectCounter), '3');
      expect(await repository.requireValue(planCounter), '2');

      expect(await readObjectIds(), [1, 2]);
      expect(await readPlanIds(), [1]);

      expect(await createObject(), 3);
      expect(await createPlan(), 2);
    });

    test('MRT-24 - Never reuse committed IDs after deletion', () async {
      expect(await createObject(), 1);
      expect(await createObject(), 2);

      expect(await createPlan(), 1);
      expect(await createPlan(), 2);

      await appDatabase.database.delete(
        DatabaseSchema.collectionTable,
        where: 'object_id = ?',
        whereArgs: [2],
      );

      await appDatabase.database.delete(
        DatabaseSchema.planTable,
        where: 'plan_id = ?',
        whereArgs: [2],
      );

      expect(await createObject(), 3);
      expect(await createPlan(), 3);

      expect(await readObjectIds(), [1, 3]);
      expect(await readPlanIds(), [1, 3]);

      // Even deleting all entities must not reset counters.

      await appDatabase.database.delete(DatabaseSchema.planTable);

      await appDatabase.database.delete(DatabaseSchema.collectionTable);

      await appDatabase.close();
      await appDatabase.open();

      expect(await createObject(), 4);
      expect(await createPlan(), 4);

      expect(await readObjectIds(), [4]);
      expect(await readPlanIds(), [4]);

      expect(await repository.requireValue(objectCounter), '5');
      expect(await repository.requireValue(planCounter), '5');
    });
  });

  // --------------------------------------------------
  // Concurrent allocation
  // --------------------------------------------------

  group('Concurrent allocation', () {
    test(
      'MRT-25 - Allocate unique IDs across concurrent transactions',
      () async {
        const operationCount = 20;

        final objectOperations = List.generate(
          operationCount,
          (index) => createObject(name: 'Concurrent Object $index'),
        );

        final planOperations = List.generate(
          operationCount,
          (index) => createPlan(name: 'Concurrent Plan $index'),
        );

        final results = await Future.wait([
          Future.wait(objectOperations),
          Future.wait(planOperations),
        ]);

        final objectIds = results[0];
        final planIds = results[1];

        final expectedIds = List.generate(operationCount, (index) => index + 1);

        expect(objectIds.toSet().length, operationCount);
        expect(planIds.toSet().length, operationCount);

        expect(objectIds.toList()..sort(), expectedIds);
        expect(planIds.toList()..sort(), expectedIds);

        expect(await readObjectIds(), expectedIds);
        expect(await readPlanIds(), expectedIds);

        expect(await repository.requireValue(objectCounter), '21');

        expect(await repository.requireValue(planCounter), '21');
      },
    );
  });
}
