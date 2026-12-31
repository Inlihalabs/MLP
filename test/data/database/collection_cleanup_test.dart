import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/collection_cleanup.dart';
import 'package:my_look_planner/data/database/database_schema.dart';

void main() {
  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_collection_cleanup_test_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: '${tempDirectory.path}/${AppDatabase.databaseFileName}',
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
    );

    await appDatabase.open();
    db = appDatabase.database;
  });

  tearDown(() async {
    await appDatabase.close();
    await tempDirectory.delete(recursive: true);
  });

  Future<void> insertObject({
    required int objectId,
    bool ended = false,
    String groupId = 'clothes',
  }) async {
    await db.insert(DatabaseSchema.collectionTable, {
      'object_id': objectId,
      'group_id': groupId,
      'name': 'Object $objectId',
      'status': ended ? 1 : 0,
      'created_at': objectId,
    }, conflictAlgorithm: ConflictAlgorithm.abort);
  }

  Future<void> insertPlan({
    required int planId,
    String planDate = '2026-12-31',
    int rating = 0,
  }) async {
    await db.insert(DatabaseSchema.planTable, {
      'plan_id': planId,
      'plan_date': planDate,
      'name': 'Plan $planId',
      'rating': rating,
      'created_at': planId,
    }, conflictAlgorithm: ConflictAlgorithm.abort);
  }

  Future<void> insertSelection({
    required int planId,
    required int objectId,
  }) async {
    await db.insert(DatabaseSchema.selectionTable, {
      'plan_id': planId,
      'object_id': objectId,
    }, conflictAlgorithm: ConflictAlgorithm.abort);
  }

  Future<void> seedMixedObjects() async {
    // Available, unreferenced.
    await insertObject(objectId: 1);

    // Available, referenced.
    await insertObject(objectId: 2);

    // Ended, unreferenced.
    await insertObject(objectId: 3, ended: true);

    // Ended, referenced.
    await insertObject(objectId: 4, ended: true);

    // Another ended, unreferenced object.
    await insertObject(objectId: 5, ended: true);

    await insertPlan(planId: 1, planDate: '2026-12-30');

    await insertSelection(planId: 1, objectId: 2);
    await insertSelection(planId: 1, objectId: 4);
  }

  Future<void> seedEndedObjects(int count) async {
    await db.transaction((txn) async {
      final batch = txn.batch();

      for (var id = 1; id <= count; id++) {
        batch.insert(DatabaseSchema.collectionTable, {
          'object_id': id,
          'group_id': 'clothes',
          'name': 'Object $id',
          'status': 1,
          'created_at': id,
        }, conflictAlgorithm: ConflictAlgorithm.abort);
      }

      await batch.commit(noResult: true);
    });
  }

  Future<List<int>> readObjectIds() async {
    final rows = await db.query(
      DatabaseSchema.collectionTable,
      columns: ['object_id'],
      orderBy: 'object_id ASC',
    );

    return rows.map((row) => row['object_id'] as int).toList(growable: false);
  }

  Future<List<Map<String, Object?>>> readObjects() {
    return db.query(DatabaseSchema.collectionTable, orderBy: 'object_id ASC');
  }

  Future<List<Map<String, Object?>>> readPlans() {
    return db.query(DatabaseSchema.planTable, orderBy: 'plan_id ASC');
  }

  Future<List<Map<String, Object?>>> readSelections() {
    return db.query(
      DatabaseSchema.selectionTable,
      orderBy: 'plan_id ASC, object_id ASC',
    );
  }

  Future<List<Map<String, Object?>>> readMetadata() {
    return db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC');
  }

  Future<List<Map<String, Object?>>> readConfigurations() {
    return db.query(DatabaseSchema.configurationTable, orderBy: 'group_id ASC');
  }

  Future<int> cleanupCandidates(Iterable<int> objectIds) {
    return db.transaction((txn) {
      return CollectionCleanup.cleanupCandidates(txn, objectIds);
    });
  }

  Future<int> cleanupAll() {
    return db.transaction((txn) {
      return CollectionCleanup.cleanupAllUnreferencedEndedObjects(txn);
    });
  }

  Future<void> expectForeignKeyIntegrity() async {
    final violations = await db.rawQuery('PRAGMA foreign_key_check');

    expect(violations, isEmpty);
  }

  group('CollectionCleanup', () {
    test('CC-01: empty candidate set is a no-op', () async {
      await seedMixedObjects();

      final before = await readObjects();

      expect(await cleanupCandidates([]), 0);
      expect(await readObjects(), before);
    });

    test('CC-02: missing candidate objects are ignored', () async {
      await insertObject(objectId: 1, ended: true);

      expect(await cleanupCandidates([99, 100, 101]), 0);

      expect(await readObjectIds(), [1]);
    });

    test('CC-03: duplicate candidate IDs are ignored', () async {
      await insertObject(objectId: 1, ended: true);
      await insertObject(objectId: 2, ended: true);

      expect(await cleanupCandidates([1, 1, 2, 2, 1]), 2);

      expect(await readObjectIds(), isEmpty);
    });

    test('CC-04: validates every candidate before deleting', () async {
      await seedEndedObjects(501);

      final validIds = List<int>.generate(501, (index) => index + 1);

      // Catch validation failures inside the transaction
      // deliberately. This verifies that validation occurs
      // before any SQL DELETE, not merely that rollback works.
      await db.transaction((txn) async {
        await expectLater(
          CollectionCleanup.cleanupCandidates(txn, [...validIds, 0]),
          throwsArgumentError,
        );

        await expectLater(
          CollectionCleanup.cleanupCandidates(txn, [...validIds, -1]),
          throwsArgumentError,
        );

        final rows = await txn.query(DatabaseSchema.collectionTable);

        expect(rows.length, 501);
      });

      expect(await readObjectIds(), validIds);
    });

    test('CC-05: preserves available objects', () async {
      await insertObject(objectId: 1);
      await insertObject(objectId: 2);

      await insertPlan(planId: 1);

      await insertSelection(planId: 1, objectId: 2);

      final beforeObjects = await readObjects();
      final beforeSelections = await readSelections();

      expect(await cleanupCandidates([1, 2]), 0);
      expect(await cleanupAll(), 0);

      expect(await readObjects(), beforeObjects);
      expect(await readSelections(), beforeSelections);

      await expectForeignKeyIntegrity();
    });

    test('CC-06: preserves ended objects with references', () async {
      await insertObject(objectId: 1, ended: true);

      await insertPlan(planId: 1, planDate: '2026-12-30');

      await insertPlan(planId: 2, planDate: '2026-12-31', rating: 5);

      await insertSelection(planId: 1, objectId: 1);
      await insertSelection(planId: 2, objectId: 1);

      final beforeObjects = await readObjects();
      final beforeSelections = await readSelections();

      expect(await cleanupCandidates([1]), 0);
      expect(await cleanupAll(), 0);

      expect(await readObjects(), beforeObjects);
      expect(await readSelections(), beforeSelections);

      await expectForeignKeyIntegrity();
    });

    test('CC-07: deletes unreferenced ended objects', () async {
      await insertObject(objectId: 1, ended: true);
      await insertObject(objectId: 2, ended: true);

      expect(await cleanupCandidates([1, 2]), 2);
      expect(await readObjectIds(), isEmpty);

      // Repeated cleanup remains a successful no-op.
      expect(await cleanupCandidates([1, 2]), 0);

      await expectForeignKeyIntegrity();
    });

    test('CC-08: targeted cleanup does not expand its scope', () async {
      await insertObject(objectId: 1, ended: true);
      await insertObject(objectId: 2, ended: true);
      await insertObject(objectId: 3, ended: true);

      expect(await cleanupCandidates([2]), 1);
      expect(await readObjectIds(), [1, 3]);

      expect(await cleanupCandidates([2]), 0);
      expect(await readObjectIds(), [1, 3]);
    });

    test('CC-09: handles mixed candidate eligibility', () async {
      await seedMixedObjects();

      final beforePlans = await readPlans();
      final beforeSelections = await readSelections();

      expect(await cleanupCandidates([1, 2, 3, 4, 99, 3]), 1);

      expect(await readObjectIds(), [1, 2, 4, 5]);

      expect(await readPlans(), beforePlans);
      expect(await readSelections(), beforeSelections);

      await expectForeignKeyIntegrity();
    });

    test('CC-10: global cleanup deletes only eligible objects', () async {
      await seedMixedObjects();

      final beforePlans = await readPlans();
      final beforeSelections = await readSelections();
      final beforeMetadata = await readMetadata();
      final beforeConfigurations = await readConfigurations();

      expect(await cleanupAll(), 2);
      expect(await readObjectIds(), [1, 2, 4]);

      expect(await readPlans(), beforePlans);
      expect(await readSelections(), beforeSelections);
      expect(await readMetadata(), beforeMetadata);
      expect(await readConfigurations(), beforeConfigurations);

      expect(await cleanupAll(), 0);

      await expectForeignKeyIntegrity();
    });

    test('CC-11: cleanup is independent of group configuration', () async {
      // Enabled group.
      await insertObject(objectId: 1, ended: true, groupId: 'clothes');

      // Objects belonging to a group that will be disabled.
      await insertObject(objectId: 2, ended: true, groupId: 'footwear');

      await insertObject(objectId: 3, groupId: 'footwear');

      await insertObject(objectId: 4, ended: true, groupId: 'footwear');

      await insertPlan(planId: 1, planDate: '2026-12-30');

      await insertSelection(planId: 1, objectId: 4);

      await db.update(
        DatabaseSchema.configurationTable,
        {'enabled': 0},
        where: 'group_id = ?',
        whereArgs: ['footwear'],
      );

      final beforeConfigurations = await readConfigurations();

      expect(await cleanupCandidates([1, 2, 3, 4]), 2);

      expect(await readObjectIds(), [3, 4]);

      expect(await readConfigurations(), beforeConfigurations);

      expect(await cleanupAll(), 0);

      await expectForeignKeyIntegrity();
    });

    test('CC-12: preserves persistent ID allocation counters', () async {
      await insertObject(objectId: 1, ended: true);
      await insertObject(objectId: 2, ended: true);

      await db.update(
        DatabaseSchema.metadataTable,
        {'value': '100'},
        where: 'key = ?',
        whereArgs: [DatabaseSchema.nextObjectIdKey],
      );

      await db.update(
        DatabaseSchema.metadataTable,
        {'value': '200'},
        where: 'key = ?',
        whereArgs: [DatabaseSchema.nextPlanIdKey],
      );

      final beforeMetadata = await readMetadata();

      expect(await cleanupCandidates([1]), 1);
      expect(await readMetadata(), beforeMetadata);

      expect(await cleanupAll(), 1);
      expect(await readMetadata(), beforeMetadata);

      expect(await readObjectIds(), isEmpty);
    });

    test('CC-13: handles candidates across multiple batches', () async {
      const candidateCount = 1201;

      await seedEndedObjects(candidateCount);

      // Available object within the candidate range.
      await db.update(
        DatabaseSchema.collectionTable,
        {'status': 0},
        where: 'object_id = ?',
        whereArgs: [500],
      );

      // Referenced ended object within the candidate range.
      await insertPlan(planId: 1, planDate: '2026-12-30');

      await insertSelection(planId: 1, objectId: 1001);

      // Eligible object outside the candidate range.
      await insertObject(objectId: 1202, ended: true);

      final candidateIds = List<int>.generate(
        candidateCount,
        (index) => index + 1,
      );

      expect(
        await cleanupCandidates([...candidateIds, 1, 500, 1001, 1201]),
        1199,
      );

      expect(await readObjectIds(), [500, 1001, 1202]);

      expect((await readSelections()).length, 1);

      expect(await cleanupAll(), 1);

      expect(await readObjectIds(), [500, 1001]);

      await expectForeignKeyIntegrity();
    });

    test(
      'CC-14: cleanup participates in owning transaction rollback',
      () async {
        await insertObject(objectId: 1, ended: true);
        await insertObject(objectId: 2, ended: true);

        await insertPlan(planId: 1, planDate: '2026-12-30');

        await insertSelection(planId: 1, objectId: 1);

        final beforeObjects = await readObjects();
        final beforePlans = await readPlans();
        final beforeSelections = await readSelections();
        final beforeMetadata = await readMetadata();

        await expectLater(
          db.transaction<void>((txn) async {
            // Simulate a composite plan deletion.
            final deletedPlans = await txn.delete(
              DatabaseSchema.planTable,
              where: 'plan_id = ?',
              whereArgs: [1],
            );

            expect(deletedPlans, 1);

            // The cascade has removed the last reference.
            final deletedObjects = await CollectionCleanup.cleanupCandidates(
              txn,
              [1],
            );

            expect(deletedObjects, 1);

            final remainingObjects = await txn.query(
              DatabaseSchema.collectionTable,
            );

            expect(remainingObjects.length, 1);
            expect(remainingObjects.single['object_id'], 2);

            // Verify global cleanup participates in the
            // same transaction as well.
            expect(
              await CollectionCleanup.cleanupAllUnreferencedEndedObjects(txn),
              1,
            );

            expect(await txn.query(DatabaseSchema.collectionTable), isEmpty);

            throw StateError('Simulated failure after collection cleanup.');
          }),
          throwsStateError,
        );

        // All business changes and cleanup changes
        // must have been rolled back.
        expect(await readObjects(), beforeObjects);
        expect(await readPlans(), beforePlans);
        expect(await readSelections(), beforeSelections);
        expect(await readMetadata(), beforeMetadata);

        await expectForeignKeyIntegrity();
      },
    );

    test('CC-15: later batch failure rolls back earlier batches', () async {
      const objectCount = 1201;

      await seedEndedObjects(objectCount);

      final beforeObjects = await readObjects();
      final beforeMetadata = await readMetadata();

      // A real SQLite trigger forces a DELETE failure
      // in the third cleanup batch.
      await db.execute('''
          CREATE TRIGGER test_abort_cleanup
          BEFORE DELETE ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = 1001
          BEGIN
            SELECT RAISE(
              ABORT,
              'Simulated cleanup batch failure'
            );
          END
          ''');

      final candidateIds = List<int>.generate(
        objectCount,
        (index) => index + 1,
      );

      try {
        await expectLater(
          db.transaction<void>((txn) async {
            // Simulate a preceding business change.
            await txn.update(
              DatabaseSchema.metadataTable,
              {'value': '9999'},
              where: 'key = ?',
              whereArgs: [DatabaseSchema.nextObjectIdKey],
            );

            try {
              await CollectionCleanup.cleanupCandidates(txn, candidateIds);
            } on DatabaseException {
              // RAISE(ABORT) cancels the failing SQL
              // statement, but not earlier statements.
              //
              // Confirm that batches 1 and 2 really ran
              // before the third batch failed.
              final remaining = await txn.query(
                DatabaseSchema.collectionTable,
                columns: ['object_id'],
                orderBy: 'object_id ASC',
              );

              expect(remaining.length, 201);
              expect(remaining.first['object_id'], 1001);
              expect(remaining.last['object_id'], 1201);

              // Propagate the failure so the owning
              // transaction rolls back everything.
              rethrow;
            }
          }),
          throwsA(isA<DatabaseException>()),
        );

        // Earlier successful batches and the metadata
        // update must both have been rolled back.
        expect(await readObjects(), beforeObjects);
        expect(await readMetadata(), beforeMetadata);

        await expectForeignKeyIntegrity();
      } finally {
        await db.execute('DROP TRIGGER test_abort_cleanup');
      }

      // The database remains usable after rollback.
      expect(await cleanupCandidates(candidateIds), objectCount);

      expect(await readObjectIds(), isEmpty);
      expect(await readMetadata(), beforeMetadata);

      await expectForeignKeyIntegrity();
    });
  });
}
