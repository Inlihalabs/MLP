import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/collection_repository.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/data/repositories/planning_repository.dart';
import 'package:my_look_planner/models/plan_details.dart';
import 'package:my_look_planner/models/plan_selection_input.dart';
import 'package:my_look_planner/models/system_group.dart';

void main() {
  const yesterday = '2026-12-30';
  const today = '2026-12-31';
  const tomorrow = '2027-01-01';

  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late Database db;

  late MetadataRepository metadataRepository;
  late CollectionRepository collectionRepository;
  late PlanningRepository planningRepository;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_collection_end_test_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: '${tempDirectory.path}/${AppDatabase.databaseFileName}',
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
    );

    await appDatabase.open();

    db = appDatabase.database;

    metadataRepository = MetadataRepository(appDatabase);

    collectionRepository = CollectionRepository(
      appDatabase,
      metadataRepository,
    );

    planningRepository = PlanningRepository(appDatabase, metadataRepository);
  });

  tearDown(() async {
    await appDatabase.close();
    await tempDirectory.delete(recursive: true);
  });

  Future<PlanDetails> createPlan({
    String planDate = today,
    String name = 'Original Plan',
    String? note,
    int rating = 0,
    List<PlanSelectionInput> selections = const [],
  }) {
    return planningRepository.createPlan(
      planDate: planDate,
      name: name,
      note: note,
      rating: rating,
      referenceDate: today,
      selections: selections,
    );
  }

  Future<void> endObject(int objectId, {String referenceDate = today}) {
    return collectionRepository.endObject(
      objectId: objectId,
      referenceDate: referenceDate,
    );
  }

  Future<void> markObjectEnded(int objectId) async {
    final updatedCount = await db.update(
      DatabaseSchema.collectionTable,
      {'status': 1},
      where: 'object_id = ?',
      whereArgs: [objectId],
    );

    expect(updatedCount, 1);
  }

  Future<void> markGroupDisabled(SystemGroup group) async {
    final updatedCount = await db.update(
      DatabaseSchema.configurationTable,
      {'enabled': 0},
      where: 'group_id = ?',
      whereArgs: [group.id],
    );

    expect(updatedCount, 1);
  }

  Future<Map<String, List<Map<String, Object?>>>> readDatabaseState() async {
    return {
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
      DatabaseSchema.configurationTable: await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      ),
      DatabaseSchema.metadataTable: await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      ),
    };
  }

  Future<void> expectRejectedWithoutMutation(
    Future<void> Function() operation,
    Matcher matcher,
  ) async {
    final before = await readDatabaseState();

    await expectLater(operation(), matcher);

    expect(await readDatabaseState(), before);
  }

  Future<void> expectForeignKeyIntegrity() async {
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  }

  Future<void> expectInjectedFailure({
    required String triggerSql,
    required String triggerName,
    required String failureMessage,
    required Future<void> Function() operation,
  }) async {
    await db.execute(triggerSql);

    try {
      await expectRejectedWithoutMutation(
        operation,
        throwsA(
          isA<DatabaseException>().having(
            (error) => error.toString(),
            'message',
            contains(failureMessage),
          ),
        ),
      );

      await expectForeignKeyIntegrity();
    } finally {
      await db.execute('DROP TRIGGER IF EXISTS $triggerName');
    }
  }

  group('End object behavior and validation', () {
    test('EOT-01 - End unreferenced available item', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Old Shirt',
        note: 'No longer used',
        imageRef: 'old_shirt.jpg',
        purchaseValue: 125000,
        purchaseCurrency: 'USD',
        purchaseDate: yesterday,
      );

      final unrelated = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'New Shirt',
      );

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(await collectionRepository.getObject(target.objectId), isNull);

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] != target.objectId)
            .toList(),
      );

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      final preserved = await collectionRepository.requireObject(
        unrelated.objectId,
      );

      expect(preserved.isAvailable, isTrue);

      await expectForeignKeyIntegrity();
    });

    test('EOT-02 - End unreferenced available style', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Previous Hair Style',
        note: 'No longer preferred',
        imageRef: 'old_hair.jpg',
      );

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(await collectionRepository.getObject(target.objectId), isNull);

      expect(after[DatabaseSchema.collectionTable], isEmpty);

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('EOT-03 - End object with historical reference', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
        note: 'Favorite sneakers',
        imageRef: 'old_sneakers.jpg',
        purchaseValue: 85000,
        purchaseCurrency: 'USD',
        purchaseDate: '2026-01-15',
      );

      final historical = await createPlan(
        planDate: yesterday,
        name: 'Historical Outfit',
        rating: 5,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      final expectedObjects = before[DatabaseSchema.collectionTable]!
          .map(
            (row) => row['object_id'] == target.objectId
                ? <String, Object?>{...row, 'status': 1}
                : row,
          )
          .toList();

      expect(after[DatabaseSchema.collectionTable], expectedObjects);

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      final retained = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(retained.isEnded, isTrue);
      expect(retained.name, target.name);
      expect(retained.note, target.note);
      expect(retained.imageRef, target.imageRef);
      expect(retained.createdAt, target.createdAt);
      expect(retained.purchaseValue, target.purchaseValue);
      expect(retained.purchaseCurrency, target.purchaseCurrency);
      expect(retained.purchaseDate, target.purchaseDate);

      final preservedPlan = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preservedPlan.selections.single.objectId, target.objectId);

      expect(
        await collectionRepository.getAvailableObjects(SystemGroup.footwear),
        isEmpty,
      );

      expect(
        await collectionRepository.getEndedObjects(SystemGroup.footwear),
        hasLength(1),
      );

      await expectForeignKeyIntegrity();
    });

    test('EOT-04 - End available object in disabled group', () async {
      final referenced = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Historical Bag',
      );

      final unreferenced = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Unused Bag',
      );

      final historical = await createPlan(
        rating: 4,
        selections: [PlanSelectionInput(objectId: referenced.objectId)],
      );

      await markGroupDisabled(SystemGroup.bags);

      final before = await readDatabaseState();

      await endObject(referenced.objectId);
      await endObject(unreferenced.objectId);

      final after = await readDatabaseState();

      expect(after[DatabaseSchema.collectionTable], [
        {
          ...before[DatabaseSchema.collectionTable]!.singleWhere(
            (row) => row['object_id'] == referenced.objectId,
          ),
          'status': 1,
        },
      ]);

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      final retained = await collectionRepository.requireObject(
        referenced.objectId,
      );

      expect(retained.isEnded, isTrue);

      expect(
        await collectionRepository.getObject(unreferenced.objectId),
        isNull,
      );

      final preservedPlan = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preservedPlan.selections.single.objectId, referenced.objectId);

      await expectForeignKeyIntegrity();
    });

    test('EOT-05 - Reject invalid object IDs', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      await createPlan(
        planDate: tomorrow,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      for (final invalidId in [0, -1]) {
        await expectRejectedWithoutMutation(
          () => endObject(invalidId),
          throwsArgumentError,
        );
      }

      await expectForeignKeyIntegrity();
    });

    test('EOT-06 - Reject invalid reference dates', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      await createPlan(
        planDate: tomorrow,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      const invalidDates = [
        '',
        ' ',
        '2026-2-01',
        '2026-02-30',
        '2026-02-29',
        '2026-13-01',
        '2026-12-00',
        '0000-01-01',
        '10000-01-01',
        '2026-12-31T00:00:00Z',
        ' 2026-12-31',
        '2026-12-31 ',
      ];

      for (final invalidDate in invalidDates) {
        await expectRejectedWithoutMutation(
          () => endObject(target.objectId, referenceDate: invalidDate),
          throwsArgumentError,
        );
      }

      final preserved = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(preserved.isAvailable, isTrue);

      await expectForeignKeyIntegrity();
    });

    test('EOT-07 - Reject missing object', () async {
      final unrelated = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      await createPlan(
        selections: [PlanSelectionInput(objectId: unrelated.objectId)],
      );

      await expectRejectedWithoutMutation(
        () => endObject(999),
        throwsStateError,
      );

      await expectForeignKeyIntegrity();
    });

    test('EOT-08 - Repeat end on retained ended object', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      await createPlan(
        planDate: yesterday,
        rating: 4,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await endObject(target.objectId);

      final retained = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(retained.isEnded, isTrue);

      final before = await readDatabaseState();

      // A repeated End must not attempt another status update.
      await db.execute('''
          CREATE TRIGGER fail_repeated_status_update
          BEFORE UPDATE OF status
          ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = ${target.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'Repeated status update is not allowed'
            );
          END
        ''');

      try {
        for (var index = 0; index < 3; index++) {
          await endObject(target.objectId);

          expect(await readDatabaseState(), before);
        }
      } finally {
        await db.execute('DROP TRIGGER IF EXISTS fail_repeated_status_update');
      }

      // Repeated End must also work in a disabled group.
      await markGroupDisabled(SystemGroup.footwear);

      final disabledState = await readDatabaseState();

      await endObject(target.objectId);

      expect(await readDatabaseState(), disabledState);

      await expectForeignKeyIntegrity();
    });

    test('EOT-09 - Reconcile unreferenced ended object', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Target Ended Shirt',
      );

      final unrelated = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Unrelated Ended Shirt',
      );

      // Deliberately establish a reconciliation fixture.
      await markObjectEnded(target.objectId);
      await markObjectEnded(unrelated.objectId);

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(await collectionRepository.getObject(target.objectId), isNull);

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] != target.objectId)
            .toList(),
      );

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      final preserved = await collectionRepository.requireObject(
        unrelated.objectId,
      );

      expect(preserved.isEnded, isTrue);

      await expectForeignKeyIntegrity();
    });

    test('EOT-10 - Reject repeated end after object deletion', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final nextObjectId = int.parse(
        await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
      );

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      await endObject(target.objectId);

      expect(await collectionRepository.getObject(target.objectId), isNull);

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectRejectedWithoutMutation(
        () => endObject(target.objectId),
        throwsStateError,
      );

      final replacement = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'New Sneakers',
      );

      expect(replacement.objectId, nextObjectId);

      expect(replacement.objectId, greaterThan(target.objectId));

      expect(
        await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
        '${nextObjectId + 1}',
      );

      // A stale request targeting the deleted ID must not
      // affect the newly created object.
      await expectRejectedWithoutMutation(
        () => endObject(target.objectId),
        throwsStateError,
      );

      final preserved = await collectionRepository.requireObject(
        replacement.objectId,
      );

      expect(preserved.isAvailable, isTrue);

      await expectForeignKeyIntegrity();
    });
  });

  group('Reference lifecycle and cleanup integrity', () {
    test('EOT-11 - Remove reference from today unrated plan', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Old Shirt',
      );

      final active = await createPlan(
        name: 'Today Outfit',
        note: 'Keep this plan',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(await collectionRepository.getObject(target.objectId), isNull);

      expect(after[DatabaseSchema.selectionTable], isEmpty);

      expect(after[DatabaseSchema.planTable], before[DatabaseSchema.planTable]);

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable],
      );

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      final preserved = await planningRepository.requirePlan(
        active.plan.planId,
      );

      expect(preserved.plan.rating, 0);
      expect(preserved.plan.note, 'Keep this plan');
      expect(preserved.selections, isEmpty);

      await expectForeignKeyIntegrity();
    });

    test('EOT-12 - Remove references from multiple future plans', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final plans = <PlanDetails>[];

      for (final date in [tomorrow, '2027-01-02', '2027-02-01', '2027-12-31']) {
        plans.add(
          await createPlan(
            planDate: date,
            name: 'Future Outfit',
            selections: [PlanSelectionInput(objectId: target.objectId)],
          ),
        );
      }

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(await collectionRepository.getObject(target.objectId), isNull);

      expect(after[DatabaseSchema.selectionTable], isEmpty);

      expect(after[DatabaseSchema.planTable], before[DatabaseSchema.planTable]);

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      for (final original in plans) {
        final preserved = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(preserved.plan.planDate, original.plan.planDate);

        expect(preserved.plan.rating, 0);
        expect(preserved.selections, isEmpty);
      }

      await expectForeignKeyIntegrity();
    });

    test('EOT-13 - Preserve past unrated plan references', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Old Bag',
      );

      final historical = await createPlan(
        planDate: yesterday,
        name: 'Past Unrated Outfit',
        rating: 0,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      final retained = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(retained.isEnded, isTrue);

      expect(after[DatabaseSchema.planTable], before[DatabaseSchema.planTable]);

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable],
      );

      final preserved = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preserved.plan.rating, 0);

      expect(preserved.selections.single.objectId, target.objectId);

      await expectForeignKeyIntegrity();
    });

    test('EOT-14 - Preserve all valid historical rating states', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Historical Shirt',
      );

      final historicalPlans = <PlanDetails>[];

      // Past plans: rating 0 through 5.
      // Distribute across two dates to respect daily capacity.
      for (var rating = 0; rating <= 5; rating++) {
        historicalPlans.add(
          await createPlan(
            planDate: rating == 5 ? '2026-12-29' : yesterday,
            name: 'Past Rating $rating',
            rating: rating,
            selections: [PlanSelectionInput(objectId: target.objectId)],
          ),
        );
      }

      // Today plans: rating 1 through 5.
      for (var rating = 1; rating <= 5; rating++) {
        historicalPlans.add(
          await createPlan(
            name: 'Today Rating $rating',
            rating: rating,
            selections: [PlanSelectionInput(objectId: target.objectId)],
          ),
        );
      }

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(historicalPlans.length, 11);

      expect(after[DatabaseSchema.planTable], before[DatabaseSchema.planTable]);

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable],
      );

      expect(after[DatabaseSchema.selectionTable], hasLength(11));

      final retained = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(retained.isEnded, isTrue);

      for (final original in historicalPlans) {
        final preserved = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(preserved.plan.rating, original.plan.rating);

        expect(preserved.selections.single.objectId, target.objectId);
      }

      await expectForeignKeyIntegrity();
    });

    test('EOT-15 - Mixed active and historical reference matrix', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
        note: 'Preserve historical information',
        imageRef: 'old_sneakers.jpg',
        purchaseValue: 125000,
        purchaseCurrency: 'USD',
        purchaseDate: '2026-01-15',
      );

      final unrelated = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final unrelatedEnded = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Unrelated Ended Bag',
      );

      final historicalPlans = <PlanDetails>[];
      final activePlans = <PlanDetails>[];

      final selections = [
        PlanSelectionInput(objectId: target.objectId),
        PlanSelectionInput(objectId: unrelated.objectId),
      ];

      historicalPlans.add(
        await createPlan(
          planDate: yesterday,
          name: 'Past Unrated',
          selections: selections,
        ),
      );

      historicalPlans.add(
        await createPlan(
          planDate: yesterday,
          name: 'Past Rated',
          rating: 5,
          selections: selections,
        ),
      );

      historicalPlans.add(
        await createPlan(
          name: 'Today Rated',
          rating: 4,
          selections: selections,
        ),
      );

      activePlans.add(
        await createPlan(name: 'Today Unrated', selections: selections),
      );

      activePlans.add(
        await createPlan(
          planDate: tomorrow,
          name: 'Tomorrow Outfit',
          selections: selections,
        ),
      );

      await markObjectEnded(unrelatedEnded.objectId);

      final activePlanIds = activePlans
          .map((details) => details.plan.planId)
          .toSet();

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      final expectedObjects = before[DatabaseSchema.collectionTable]!
          .map(
            (row) => row['object_id'] == target.objectId
                ? <String, Object?>{...row, 'status': 1}
                : row,
          )
          .toList();

      final expectedSelections = before[DatabaseSchema.selectionTable]!
          .where(
            (row) =>
                row['object_id'] != target.objectId ||
                !activePlanIds.contains(row['plan_id']),
          )
          .toList();

      expect(after[DatabaseSchema.collectionTable], expectedObjects);

      expect(after[DatabaseSchema.selectionTable], expectedSelections);

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      for (final original in historicalPlans) {
        final preserved = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(preserved.selections.length, 2);
      }

      for (final original in activePlans) {
        final preserved = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(preserved.selections.single.objectId, unrelated.objectId);
      }

      expect(after[DatabaseSchema.planTable], hasLength(5));

      expect(after[DatabaseSchema.selectionTable], hasLength(8));

      expect(after[DatabaseSchema.collectionTable], hasLength(3));

      await expectForeignKeyIntegrity();
    });

    test('EOT-16 - Preserve unrelated selections in active plans', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Old Shirt',
      );

      final otherShirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'New Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Sneakers',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Styling',
      );

      final active = await createPlan(
        planDate: tomorrow,
        selections: [
          PlanSelectionInput(objectId: target.objectId),
          PlanSelectionInput(objectId: otherShirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 75000,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['object_id'] != target.objectId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] != target.objectId)
            .toList(),
      );

      expect(after[DatabaseSchema.planTable], before[DatabaseSchema.planTable]);

      final preserved = await planningRepository.requirePlan(
        active.plan.planId,
      );

      expect(preserved.selections.map((selection) => selection.objectId), [
        otherShirt.objectId,
        shoes.objectId,
        hair.objectId,
      ]);

      final hairSelection = preserved.selections.singleWhere(
        (selection) => selection.objectId == hair.objectId,
      );

      expect(hairSelection.serviceCost, 75000);
      expect(hairSelection.serviceCurrency, 'EUR');

      await expectForeignKeyIntegrity();
    });

    test('EOT-17 - Preserve historical service costs and currencies', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Previous Hair Style',
        imageRef: 'previous_hair.jpg',
      );

      final historicalPlans = <PlanDetails>[];

      historicalPlans.add(
        await createPlan(
          planDate: yesterday,
          name: 'Historical USD',
          selections: [
            PlanSelectionInput(
              objectId: target.objectId,
              serviceCost: 125000,
              serviceCurrency: 'USD',
            ),
          ],
        ),
      );

      historicalPlans.add(
        await createPlan(
          planDate: yesterday,
          name: 'Historical EUR',
          rating: 5,
          selections: [
            PlanSelectionInput(
              objectId: target.objectId,
              serviceCost: 85000,
              serviceCurrency: 'EUR',
            ),
          ],
        ),
      );

      historicalPlans.add(
        await createPlan(
          name: 'Historical Free Service',
          rating: 4,
          selections: [
            PlanSelectionInput(
              objectId: target.objectId,
              serviceCost: 0,
              serviceCurrency: 'VND',
            ),
          ],
        ),
      );

      historicalPlans.add(
        await createPlan(
          name: 'Historical Unknown Cost',
          rating: 3,
          selections: [PlanSelectionInput(objectId: target.objectId)],
        ),
      );

      final active = await createPlan(
        planDate: tomorrow,
        name: 'Future Service',
        selections: [
          PlanSelectionInput(
            objectId: target.objectId,
            serviceCost: 200000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != active.plan.planId)
            .toList(),
      );

      expect(after[DatabaseSchema.planTable], before[DatabaseSchema.planTable]);

      for (final original in historicalPlans) {
        final preserved = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(
          preserved.selections.single.serviceCost,
          original.selections.single.serviceCost,
        );

        expect(
          preserved.selections.single.serviceCurrency,
          original.selections.single.serviceCurrency,
        );
      }

      final preservedActive = await planningRepository.requirePlan(
        active.plan.planId,
      );

      expect(preservedActive.selections, isEmpty);

      final retained = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(retained.isEnded, isTrue);
      expect(retained.imageRef, target.imageRef);

      await expectForeignKeyIntegrity();
    });

    test('EOT-18 - Preserve empty plans and daily capacity', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Old Shirt',
      );

      final plans = <PlanDetails>[];

      for (var index = 1; index <= 5; index++) {
        plans.add(
          await createPlan(
            name: 'Today Plan $index',
            note: 'Original Note $index',
            selections: [PlanSelectionInput(objectId: target.objectId)],
          ),
        );
      }

      final before = await readDatabaseState();

      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(after[DatabaseSchema.planTable], before[DatabaseSchema.planTable]);

      expect(after[DatabaseSchema.selectionTable], isEmpty);

      expect(after[DatabaseSchema.collectionTable], isEmpty);

      final persisted = await planningRepository.getPlansForDate(today);

      expect(persisted.length, 5);

      expect(persisted.every((details) => details.selections.isEmpty), isTrue);

      // Empty plans still consume daily capacity.
      await expectRejectedWithoutMutation(
        () async {
          await createPlan(name: 'Overflow Plan');
        },
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Daily plan limit reached'),
          ),
        ),
      );

      // Explicit deletion releases one daily slot.
      await planningRepository.deletePlan(plans.first.plan.planId);

      final replacement = await createPlan(name: 'Replacement Plan');

      expect(replacement.plan.planId, greaterThan(plans.last.plan.planId));

      expect(await planningRepository.getPlansForDate(today), hasLength(5));

      await expectForeignKeyIntegrity();
    });

    test('EOT-19 - Reconcile ended object with active references', () async {
      final retainedTarget = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Historically Referenced Sneakers',
      );

      final removableTarget = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Active Only Sneakers',
      );

      final historical = await createPlan(
        planDate: yesterday,
        selections: [PlanSelectionInput(objectId: retainedTarget.objectId)],
      );

      final active = await createPlan(
        selections: [
          PlanSelectionInput(objectId: retainedTarget.objectId),
          PlanSelectionInput(objectId: removableTarget.objectId),
        ],
      );

      // Deliberately establish inconsistent lifecycle fixtures.
      await markObjectEnded(retainedTarget.objectId);
      await markObjectEnded(removableTarget.objectId);

      await markGroupDisabled(SystemGroup.footwear);

      final before = await readDatabaseState();

      await endObject(retainedTarget.objectId);
      await endObject(removableTarget.objectId);

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] != removableTarget.objectId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != active.plan.planId)
            .toList(),
      );

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      final retained = await collectionRepository.requireObject(
        retainedTarget.objectId,
      );

      expect(retained.isEnded, isTrue);

      expect(
        await collectionRepository.getObject(removableTarget.objectId),
        isNull,
      );

      final preservedHistorical = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(
        preservedHistorical.selections.single.objectId,
        retainedTarget.objectId,
      );

      final preservedActive = await planningRepository.requirePlan(
        active.plan.planId,
      );

      expect(preservedActive.selections, isEmpty);

      await expectForeignKeyIntegrity();
    });

    test('EOT-20 - Verify reference date boundary transition', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Old Shirt',
      );

      final previousDay = await createPlan(
        planDate: today,
        name: 'Previous Day Unrated',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final currentDay = await createPlan(
        planDate: tomorrow,
        name: 'Current Day Unrated',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final future = await createPlan(
        planDate: '2027-01-02',
        name: 'Future Unrated',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final before = await readDatabaseState();

      // Explicitly advance the operation reference date.
      await endObject(target.objectId, referenceDate: tomorrow);

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] == previousDay.plan.planId)
            .toList(),
      );

      expect(after[DatabaseSchema.planTable], before[DatabaseSchema.planTable]);

      final preservedPreviousDay = await planningRepository.requirePlan(
        previousDay.plan.planId,
      );

      expect(preservedPreviousDay.selections.single.objectId, target.objectId);

      expect(preservedPreviousDay.plan.rating, 0);

      final preservedCurrentDay = await planningRepository.requirePlan(
        currentDay.plan.planId,
      );

      final preservedFuture = await planningRepository.requirePlan(
        future.plan.planId,
      );

      expect(preservedCurrentDay.selections, isEmpty);
      expect(preservedFuture.selections, isEmpty);

      final retained = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(retained.isEnded, isTrue);

      await expectForeignKeyIntegrity();
    });

    test('EOT-21 - Reject new selections of retained ended object', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final historical = await createPlan(
        planDate: yesterday,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final active = await createPlan(name: 'Existing Active Plan');

      final otherHistorical = await createPlan(
        planDate: yesterday,
        name: 'Other Historical Plan',
      );

      await endObject(target.objectId);

      final retained = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(retained.isEnded, isTrue);

      final invalidSelections = [PlanSelectionInput(objectId: target.objectId)];

      // A new Active Plan cannot select an Ended Object.
      await expectRejectedWithoutMutation(() async {
        await createPlan(planDate: tomorrow, selections: invalidSelections);
      }, throwsStateError);

      // A new Historical Plan cannot select an Ended Object.
      await expectRejectedWithoutMutation(() async {
        await createPlan(planDate: yesterday, selections: invalidSelections);
      }, throwsStateError);

      // An existing Active Plan cannot add the Ended Object.
      await expectRejectedWithoutMutation(() async {
        await planningRepository.updatePlan(
          plan: active.plan,
          referenceDate: today,
          selections: invalidSelections,
        );
      }, throwsStateError);

      // An existing Historical Plan cannot add a new
      // reference to the Ended Object either.
      await expectRejectedWithoutMutation(() async {
        await planningRepository.updatePlan(
          plan: otherHistorical.plan,
          referenceDate: today,
          selections: invalidSelections,
        );
      }, throwsStateError);

      // The original Historical Plan may preserve its
      // existing reference.
      final updated = await planningRepository.updatePlan(
        plan: historical.plan.copyWith(
          name: 'Updated Historical Plan',
          rating: 5,
        ),
        referenceDate: today,
        selections: invalidSelections,
      );

      expect(updated.plan.rating, 5);

      expect(updated.selections.single.objectId, target.objectId);

      final preserved = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(preserved.isEnded, isTrue);

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(1));

      await expectForeignKeyIntegrity();
    });

    test('EOT-22 - Cleanup after final historical reference removal', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final historical = await createPlan(
        planDate: yesterday,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final ratedToday = await createPlan(
        name: 'Rated Today',
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: target.objectId),
          PlanSelectionInput(objectId: shirt.objectId),
        ],
      );

      final future = await createPlan(
        planDate: tomorrow,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      // Stage 1: End Object removes only the Future reference.
      await endObject(target.objectId);

      expect(
        (await collectionRepository.requireObject(target.objectId)).isEnded,
        isTrue,
      );

      expect(
        (await planningRepository.requirePlan(future.plan.planId)).selections,
        isEmpty,
      );

      // Stage 2: Remove Today's Rating.
      // The Ended Object reference must be removed.
      final unrated = await planningRepository.updatePlan(
        plan: ratedToday.plan.copyWith(rating: 0),
        referenceDate: today,
        selections: [
          PlanSelectionInput(objectId: target.objectId),
          PlanSelectionInput(objectId: shirt.objectId),
        ],
      );

      expect(unrated.plan.rating, 0);

      expect(unrated.selections.single.objectId, shirt.objectId);

      // The Ended Object must still exist because the
      // Past Plan retains its historical reference.
      expect(
        (await collectionRepository.requireObject(target.objectId)).isEnded,
        isTrue,
      );

      // Stage 3: Re-rate Today's Plan using persisted selections.
      // The removed Ended Object must not be restored.
      final rerated = await planningRepository.updatePlan(
        plan: unrated.plan.copyWith(rating: 5),
        referenceDate: today,
        selections: unrated.selections
            .map(
              (selection) => PlanSelectionInput(
                objectId: selection.objectId,
                serviceCost: selection.serviceCost,
                serviceCurrency: selection.serviceCurrency,
              ),
            )
            .toList(),
      );

      expect(rerated.plan.rating, 5);

      expect(rerated.selections.single.objectId, shirt.objectId);

      // Stage 4: Delete the final Historical Plan referencing
      // the Ended Object.
      await planningRepository.deletePlan(historical.plan.planId);

      expect(await collectionRepository.getObject(target.objectId), isNull);

      expect(
        (await collectionRepository.requireObject(shirt.objectId)).isAvailable,
        isTrue,
      );

      expect(await db.query(DatabaseSchema.planTable), hasLength(2));

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(1));

      expect(await db.query(DatabaseSchema.collectionTable), hasLength(1));

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });
  });

  group('Atomic rollback, concurrency and persistence', () {
    test('EOT-23 - Rollback when object status update fails', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final historical = await createPlan(
        planDate: yesterday,
        rating: 5,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final active = await createPlan(
        planDate: tomorrow,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await expectInjectedFailure(
        triggerName: 'fail_end_status_update',
        failureMessage: 'EOT23 injected status failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_end_status_update
          BEFORE UPDATE OF status
          ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = ${target.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'EOT23 injected status failure'
            );
          END
        ''',
        operation: () => endObject(target.objectId),
      );

      final preserved = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(preserved.isAvailable, isTrue);

      for (final original in [historical, active]) {
        final persisted = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(persisted.selections.single.objectId, target.objectId);
      }
    });

    test('EOT-24 - Rollback when active reference removal fails', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Previous Hair Style',
      );

      final historical = await createPlan(
        planDate: yesterday,
        rating: 5,
        selections: [
          PlanSelectionInput(
            objectId: target.objectId,
            serviceCost: 125000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      final activeToday = await createPlan(
        selections: [
          PlanSelectionInput(
            objectId: target.objectId,
            serviceCost: 85000,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      final activeFuture = await createPlan(
        planDate: tomorrow,
        selections: [
          PlanSelectionInput(
            objectId: target.objectId,
            serviceCost: 95000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      await expectInjectedFailure(
        triggerName: 'fail_active_reference_removal',
        failureMessage: 'EOT24 injected detach failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_active_reference_removal
          BEFORE DELETE ON ${DatabaseSchema.selectionTable}
          WHEN OLD.object_id = ${target.objectId}
            AND OLD.plan_id = ${activeFuture.plan.planId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'EOT24 injected detach failure'
            );
          END
        ''',
        operation: () => endObject(target.objectId),
      );

      final preserved = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(preserved.isAvailable, isTrue);

      for (final original in [historical, activeToday, activeFuture]) {
        final persisted = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(persisted.selections.single.objectId, target.objectId);

        expect(
          persisted.selections.single.serviceCost,
          original.selections.single.serviceCost,
        );

        expect(
          persisted.selections.single.serviceCurrency,
          original.selections.single.serviceCurrency,
        );
      }

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(3));
    });

    test('EOT-25 - Rollback when cleanup fails and retry succeeds', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
        imageRef: 'old_sneakers.jpg',
      );

      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final activeToday = await createPlan(
        selections: [
          PlanSelectionInput(objectId: target.objectId),
          PlanSelectionInput(objectId: shirt.objectId),
        ],
      );

      final activeFuture = await createPlan(
        planDate: tomorrow,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final before = await readDatabaseState();

      await expectInjectedFailure(
        triggerName: 'fail_end_cleanup',
        failureMessage: 'EOT25 injected cleanup failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_end_cleanup
          BEFORE DELETE ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = ${target.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'EOT25 injected cleanup failure'
            );
          END
        ''',
        operation: () => endObject(target.objectId),
      );

      final restored = await collectionRepository.requireObject(
        target.objectId,
      );

      expect(restored.isAvailable, isTrue);
      expect(restored.imageRef, target.imageRef);

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(3));

      // Retry without reopening or resetting the database.
      await endObject(target.objectId);

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] != target.objectId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['object_id'] != target.objectId)
            .toList(),
      );

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      final preservedToday = await planningRepository.requirePlan(
        activeToday.plan.planId,
      );

      final preservedFuture = await planningRepository.requirePlan(
        activeFuture.plan.planId,
      );

      expect(preservedToday.selections.single.objectId, shirt.objectId);

      expect(preservedFuture.selections, isEmpty);

      expect(await collectionRepository.getObject(target.objectId), isNull);

      await expectForeignKeyIntegrity();
    });

    test('EOT-26 - Concurrent end object requests', () async {
      // Scenario A: Object is deleted after the first End.
      final removable = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Removable Sneakers',
      );

      final active = await createPlan(
        selections: [PlanSelectionInput(objectId: removable.objectId)],
      );

      final beforeRemoval = await readDatabaseState();

      final removalResults = await Future.wait(
        List.generate(20, (_) async {
          try {
            await endObject(removable.objectId);
            return true;
          } on StateError catch (error) {
            expect(
              error.message.toString(),
              contains('Collection object does not exist'),
            );

            return false;
          }
        }),
      );

      expect(removalResults.where((success) => success), hasLength(1));

      expect(removalResults.where((success) => !success), hasLength(19));

      expect(await collectionRepository.getObject(removable.objectId), isNull);

      expect(
        (await planningRepository.requirePlan(active.plan.planId)).selections,
        isEmpty,
      );

      final afterRemoval = await readDatabaseState();

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(afterRemoval[table], beforeRemoval[table]);
      }

      // Scenario B: Historical reference retains the Object.
      final retained = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Historical Sneakers',
      );

      final historical = await createPlan(
        planDate: yesterday,
        selections: [PlanSelectionInput(objectId: retained.objectId)],
      );

      final future = await createPlan(
        planDate: tomorrow,
        selections: [PlanSelectionInput(objectId: retained.objectId)],
      );

      final beforeRetention = await readDatabaseState();

      // Every repeated End must succeed because the Object
      // remains present through its historical reference.
      await Future.wait(List.generate(20, (_) => endObject(retained.objectId)));

      final afterRetention = await readDatabaseState();

      expect(
        afterRetention[DatabaseSchema.collectionTable],
        beforeRetention[DatabaseSchema.collectionTable]!
            .map(
              (row) => row['object_id'] == retained.objectId
                  ? <String, Object?>{...row, 'status': 1}
                  : row,
            )
            .toList(),
      );

      expect(
        afterRetention[DatabaseSchema.selectionTable],
        beforeRetention[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != future.plan.planId)
            .toList(),
      );

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(afterRetention[table], beforeRetention[table]);
      }

      expect(
        (await collectionRepository.requireObject(retained.objectId)).isEnded,
        isTrue,
      );

      expect(
        (await planningRepository.requirePlan(historical.plan.planId))
            .selections
            .single
            .objectId,
        retained.objectId,
      );

      expect(
        (await planningRepository.requirePlan(future.plan.planId)).selections,
        isEmpty,
      );

      await expectForeignKeyIntegrity();
    });

    test('EOT-27 - Concurrent end object and create plan', () async {
      for (final historical in [false, true]) {
        for (final endFirst in [false, true]) {
          final target = await collectionRepository.createObject(
            group: SystemGroup.clothes,
            name: 'Concurrent Shirt',
          );

          final nextPlanId = int.parse(
            await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
          );

          final nextObjectId = await metadataRepository.requireValue(
            DatabaseSchema.nextObjectIdKey,
          );

          PlanDetails? created;

          Future<void> attemptCreate() async {
            try {
              created = await createPlan(
                planDate: historical ? yesterday : tomorrow,
                selections: [PlanSelectionInput(objectId: target.objectId)],
              );
            } on StateError catch (error) {
              expect(error.message.toString(), contains('not found'));
            }
          }

          Future<void> attemptEnd() {
            return endObject(target.objectId);
          }

          await Future.wait([
            if (endFirst) ...[
              attemptEnd(),
              attemptCreate(),
            ] else ...[
              attemptCreate(),
              attemptEnd(),
            ],
          ]);

          final persistedObject = await collectionRepository.getObject(
            target.objectId,
          );

          final createdPlan = created;

          if (createdPlan == null) {
            // End committed before Create.
            expect(persistedObject, isNull);

            expect(await planningRepository.getPlan(nextPlanId), isNull);

            expect(
              await metadataRepository.requireValue(
                DatabaseSchema.nextPlanIdKey,
              ),
              '$nextPlanId',
            );
          } else {
            // Create committed before End.
            expect(createdPlan.plan.planId, nextPlanId);

            final persisted = await planningRepository.requirePlan(
              createdPlan.plan.planId,
            );

            if (historical) {
              expect(persistedObject, isNotNull);
              expect(persistedObject!.isEnded, isTrue);

              expect(persisted.selections.single.objectId, target.objectId);
            } else {
              expect(persistedObject, isNull);
              expect(persisted.selections, isEmpty);
            }

            expect(
              await metadataRepository.requireValue(
                DatabaseSchema.nextPlanIdKey,
              ),
              '${nextPlanId + 1}',
            );

            // Restore an empty plan set for the next scenario.
            await planningRepository.deletePlan(createdPlan.plan.planId);
          }

          expect(
            await metadataRepository.requireValue(
              DatabaseSchema.nextObjectIdKey,
            ),
            nextObjectId,
          );

          expect(await db.query(DatabaseSchema.collectionTable), isEmpty);

          expect(await db.query(DatabaseSchema.planTable), isEmpty);

          expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

          await expectForeignKeyIntegrity();
        }
      }
    });

    test('EOT-28 - Concurrent end object and update plan', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      for (final endFirst in [false, true]) {
        final target = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'Old Sneakers',
        );

        // Keep the target alive regardless of operation order.
        final historical = await createPlan(
          planDate: yesterday,
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        final active = await createPlan(
          name: 'Original Active Plan',
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        final before = await readDatabaseState();

        PlanDetails? updated;

        Future<void> attemptUpdate() async {
          try {
            updated = await planningRepository.updatePlan(
              plan: active.plan.copyWith(name: 'Updated Active Plan'),
              referenceDate: today,
              selections: [
                PlanSelectionInput(objectId: target.objectId),
                PlanSelectionInput(objectId: shirt.objectId),
              ],
            );
          } on StateError catch (error) {
            expect(
              error.message.toString(),
              contains('not available for selection'),
            );
          }
        }

        Future<void> attemptEnd() {
          return endObject(target.objectId);
        }

        await Future.wait([
          if (endFirst) ...[
            attemptEnd(),
            attemptUpdate(),
          ] else ...[
            attemptUpdate(),
            attemptEnd(),
          ],
        ]);

        final persisted = await planningRepository.requirePlan(
          active.plan.planId,
        );

        final retained = await collectionRepository.requireObject(
          target.objectId,
        );

        expect(retained.isEnded, isTrue);

        if (updated == null) {
          // End removed the original active reference first.
          // The stale Update attempts to add an Ended Object.
          expect(persisted.plan.name, 'Original Active Plan');

          expect(persisted.selections, isEmpty);
        } else {
          // Update committed first. End subsequently removes
          // the target reference but preserves the shirt.
          expect(persisted.plan.name, 'Updated Active Plan');

          expect(persisted.selections.single.objectId, shirt.objectId);
        }

        final preservedHistorical = await planningRepository.requirePlan(
          historical.plan.planId,
        );

        expect(preservedHistorical.selections.single.objectId, target.objectId);

        final after = await readDatabaseState();

        expect(
          after[DatabaseSchema.metadataTable],
          before[DatabaseSchema.metadataTable],
        );

        expect(
          after[DatabaseSchema.configurationTable],
          before[DatabaseSchema.configurationTable],
        );

        expect(after[DatabaseSchema.planTable], hasLength(2));

        await expectForeignKeyIntegrity();

        await planningRepository.deletePlan(active.plan.planId);

        await planningRepository.deletePlan(historical.plan.planId);

        expect(await collectionRepository.getObject(target.objectId), isNull);
      }
    });

    test('EOT-29 - Concurrent end object and delete plan', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      for (final historical in [false, true]) {
        for (final endFirst in [false, true]) {
          final target = await collectionRepository.createObject(
            group: SystemGroup.footwear,
            name: 'Old Sneakers',
          );

          final original = await createPlan(
            planDate: historical ? yesterday : tomorrow,
            selections: [
              PlanSelectionInput(objectId: target.objectId),
              PlanSelectionInput(objectId: shirt.objectId),
            ],
          );

          final before = await readDatabaseState();

          Future<void> attemptEnd() {
            return endObject(target.objectId);
          }

          Future<void> attemptDelete() {
            return planningRepository.deletePlan(original.plan.planId);
          }

          // Both operations must succeed in either order.
          await Future.wait([
            if (endFirst) ...[
              attemptEnd(),
              attemptDelete(),
            ] else ...[
              attemptDelete(),
              attemptEnd(),
            ],
          ]);

          final after = await readDatabaseState();

          expect(
            await planningRepository.getPlan(original.plan.planId),
            isNull,
          );

          expect(await collectionRepository.getObject(target.objectId), isNull);

          expect(
            after[DatabaseSchema.collectionTable],
            before[DatabaseSchema.collectionTable]!
                .where((row) => row['object_id'] != target.objectId)
                .toList(),
          );

          expect(after[DatabaseSchema.planTable], isEmpty);

          expect(after[DatabaseSchema.selectionTable], isEmpty);

          for (final table in [
            DatabaseSchema.configurationTable,
            DatabaseSchema.metadataTable,
          ]) {
            expect(after[table], before[table]);
          }

          expect(
            (await collectionRepository.requireObject(shirt.objectId))
                .isAvailable,
            isTrue,
          );

          await expectForeignKeyIntegrity();
        }
      }
    });

    test(
      'EOT-30 - Concurrent end and update object with persistence',
      () async {
        final retainedIds = <int>[];
        final historicalPlanIds = <int>[];
        final futurePlanIds = <int>[];

        for (final endFirst in [false, true]) {
          final target = await collectionRepository.createObject(
            group: SystemGroup.hair,
            name: 'Original Hair Style',
            note: 'Original Note',
            imageRef: 'original_hair.jpg',
          );

          retainedIds.add(target.objectId);

          final historical = await createPlan(
            planDate: yesterday,
            rating: 5,
            selections: [
              PlanSelectionInput(
                objectId: target.objectId,
                serviceCost: 125000,
                serviceCurrency: 'EUR',
              ),
            ],
          );

          historicalPlanIds.add(historical.plan.planId);

          final future = await createPlan(
            planDate: tomorrow,
            selections: [
              PlanSelectionInput(
                objectId: target.objectId,
                serviceCost: 85000,
                serviceCurrency: 'USD',
              ),
            ],
          );

          futurePlanIds.add(future.plan.planId);

          final before = await readDatabaseState();

          var updateSucceeded = false;

          Future<void> attemptUpdate() async {
            try {
              await collectionRepository.updateObject(
                target.copyWith(
                  name: 'Updated Hair Style',
                  note: 'Updated Note',
                  imageRef: 'updated_hair.jpg',
                ),
              );

              updateSucceeded = true;
            } on ArgumentError catch (error) {
              expect(
                error.message.toString(),
                contains(
                  'Object status cannot be changed through the general update API',
                ),
              );

              updateSucceeded = false;
            }
          }

          Future<void> attemptEnd() {
            return endObject(target.objectId);
          }

          await Future.wait([
            if (endFirst) ...[
              attemptEnd(),
              attemptUpdate(),
            ] else ...[
              attemptUpdate(),
              attemptEnd(),
            ],
          ]);

          final persisted = await collectionRepository.requireObject(
            target.objectId,
          );

          expect(persisted.isEnded, isTrue);
          expect(persisted.objectId, target.objectId);
          expect(persisted.group, target.group);
          expect(persisted.createdAt, target.createdAt);

          expect(
            persisted.name,
            updateSucceeded ? 'Updated Hair Style' : 'Original Hair Style',
          );

          expect(
            persisted.note,
            updateSucceeded ? 'Updated Note' : 'Original Note',
          );

          expect(
            persisted.imageRef,
            updateSucceeded ? 'updated_hair.jpg' : 'original_hair.jpg',
          );

          final preservedHistorical = await planningRepository.requirePlan(
            historical.plan.planId,
          );

          expect(
            preservedHistorical.selections.single.objectId,
            target.objectId,
          );

          expect(preservedHistorical.selections.single.serviceCost, 125000);

          expect(preservedHistorical.selections.single.serviceCurrency, 'EUR');

          expect(
            (await planningRepository.requirePlan(future.plan.planId))
                .selections,
            isEmpty,
          );

          final after = await readDatabaseState();

          for (final table in [
            DatabaseSchema.planTable,
            DatabaseSchema.configurationTable,
            DatabaseSchema.metadataTable,
          ]) {
            expect(after[table], before[table]);
          }

          // Once End has committed, a fresh Update request
          // must always be rejected.
          await expectRejectedWithoutMutation(() async {
            await collectionRepository.updateObject(
              persisted.copyWith(name: 'Forbidden Update'),
            );
          }, throwsStateError);

          await expectForeignKeyIntegrity();
        }

        // Also establish a physically deleted Object.
        final removable = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'Removable Shirt',
        );

        await endObject(removable.objectId);

        final beforeReopen = await readDatabaseState();

        await appDatabase.close();
        await appDatabase.open();

        db = appDatabase.database;

        expect(await readDatabaseState(), beforeReopen);

        expect(
          await collectionRepository.getObject(removable.objectId),
          isNull,
        );

        for (var index = 0; index < retainedIds.length; index++) {
          final retained = await collectionRepository.requireObject(
            retainedIds[index],
          );

          expect(retained.isEnded, isTrue);

          final historical = await planningRepository.requirePlan(
            historicalPlanIds[index],
          );

          expect(historical.selections.single.objectId, retainedIds[index]);

          expect(historical.selections.single.serviceCost, 125000);

          expect(historical.selections.single.serviceCurrency, 'EUR');

          final future = await planningRepository.requirePlan(
            futurePlanIds[index],
          );

          expect(future.selections, isEmpty);
        }

        final nextObjectId = int.parse(
          await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
        );

        final replacement = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'Replacement After Reopen',
        );

        expect(replacement.objectId, nextObjectId);

        expect(replacement.objectId, greaterThan(removable.objectId));

        await expectForeignKeyIntegrity();
      },
    );
  });
}
