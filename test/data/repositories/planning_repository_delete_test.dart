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
      'mlp_planning_delete_test_',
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

  group('Deletion behavior and cleanup integrity', () {
    test('PDT-01 - Delete an empty plan', () async {
      final original = await createPlan(note: 'Empty plan');

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final beforeConfigurations = await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      );

      await planningRepository.deletePlan(original.plan.planId);

      expect(await planningRepository.getPlan(original.plan.planId), isNull);

      expect(await db.query(DatabaseSchema.planTable), isEmpty);

      expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      expect(
        await db.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id ASC',
        ),
        beforeConfigurations,
      );

      await expectForeignKeyIntegrity();
    });

    test('PDT-02 - Delete plan and cascade all selections', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Travel Bag',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Styling',
      );

      final target = await createPlan(
        name: 'Target Plan',
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: bag.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 50000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      final other = await createPlan(
        name: 'Other Plan',
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 75000,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      final before = await readDatabaseState();

      await planningRepository.deletePlan(target.plan.planId);

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where((row) => row['plan_id'] != target.plan.planId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != target.plan.planId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable],
      );

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable],
      );

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      final preserved = await planningRepository.requirePlan(other.plan.planId);

      expect(preserved.plan.name, 'Other Plan');
      expect(preserved.selections.length, 2);

      final preservedHair = preserved.selections.singleWhere(
        (selection) => selection.objectId == hair.objectId,
      );

      expect(preservedHair.serviceCost, 75000);
      expect(preservedHair.serviceCurrency, 'EUR');

      await expectForeignKeyIntegrity();
    });

    test('PDT-03 - Delete plans across all valid lifecycle states', () async {
      final plans = <PlanDetails>[];

      // Past plans: rating 0 through 5.
      // Use two dates to respect daily capacity.
      for (var rating = 0; rating <= 5; rating++) {
        plans.add(
          await createPlan(
            planDate: rating == 5 ? '2026-12-29' : yesterday,
            name: 'Past Plan $rating',
            rating: rating,
          ),
        );
      }

      // Today plans: rating 0 through 5.
      // Create and delete each plan individually.
      for (var rating = 0; rating <= 5; rating++) {
        final current = await createPlan(
          name: 'Today Plan $rating',
          rating: rating,
        );

        await planningRepository.deletePlan(current.plan.planId);

        expect(await planningRepository.getPlan(current.plan.planId), isNull);
      }

      // Future plan: rating must be zero.
      plans.add(await createPlan(planDate: tomorrow, name: 'Future Plan'));

      for (final details in plans) {
        await planningRepository.deletePlan(details.plan.planId);

        expect(await planningRepository.getPlan(details.plan.planId), isNull);
      }

      expect(await db.query(DatabaseSchema.planTable), isEmpty);

      expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

      await expectForeignKeyIntegrity();
    });

    test('PDT-04 - Reject invalid plan IDs', () async {
      await createPlan();

      for (final invalidId in [0, -1]) {
        await expectRejectedWithoutMutation(
          () => planningRepository.deletePlan(invalidId),
          throwsArgumentError,
        );
      }

      await expectForeignKeyIntegrity();
    });

    test('PDT-05 - Reject missing plan', () async {
      await createPlan();

      await expectRejectedWithoutMutation(
        () => planningRepository.deletePlan(999),
        throwsStateError,
      );

      await expectForeignKeyIntegrity();
    });

    test('PDT-06 - Reject repeated deletion', () async {
      final original = await createPlan();

      await planningRepository.deletePlan(original.plan.planId);

      expect(await planningRepository.getPlan(original.plan.planId), isNull);

      await expectRejectedWithoutMutation(
        () => planningRepository.deletePlan(original.plan.planId),
        throwsStateError,
      );

      await expectForeignKeyIntegrity();
    });

    test('PDT-07 - Preserve available objects after deletion', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Travel Bag',
      );

      final original = await createPlan(
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: bag.objectId),
        ],
      );

      // Available object in a disabled group must also survive.
      await markGroupDisabled(SystemGroup.bags);

      final beforeObjects = await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id ASC',
      );

      await planningRepository.deletePlan(original.plan.planId);

      expect(
        await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        ),
        beforeObjects,
      );

      expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

      final preservedShirt = await collectionRepository.requireObject(
        shirt.objectId,
      );

      final preservedBag = await collectionRepository.requireObject(
        bag.objectId,
      );

      expect(preservedShirt.isAvailable, isTrue);
      expect(preservedBag.isAvailable, isTrue);

      await expectForeignKeyIntegrity();
    });

    test('PDT-08 - Delete unreferenced ended objects', () async {
      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Previous Hair Style',
      );

      final original = await createPlan(
        rating: 5,
        selections: [
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 75000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      await markObjectEnded(shoes.objectId);
      await markObjectEnded(hair.objectId);

      // Group configuration does not affect cleanup eligibility.
      await markGroupDisabled(SystemGroup.hair);

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      await planningRepository.deletePlan(original.plan.planId);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      expect(await collectionRepository.getObject(hair.objectId), isNull);

      expect(await db.query(DatabaseSchema.collectionTable), isEmpty);

      expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

      expect(await db.query(DatabaseSchema.planTable), isEmpty);

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });

    test('PDT-09 - Preserve ended objects referenced elsewhere', () async {
      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final historical = await createPlan(
        planDate: yesterday,
        name: 'Previous Outfit',
        rating: 3,
        selections: [PlanSelectionInput(objectId: shoes.objectId)],
      );

      final target = await createPlan(
        name: 'Today Outfit',
        rating: 5,
        selections: [PlanSelectionInput(objectId: shoes.objectId)],
      );

      await markObjectEnded(shoes.objectId);

      await planningRepository.deletePlan(target.plan.planId);

      final preservedObject = await collectionRepository.requireObject(
        shoes.objectId,
      );

      expect(preservedObject.isEnded, isTrue);

      final preservedPlan = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preservedPlan.plan.name, 'Previous Outfit');
      expect(preservedPlan.plan.rating, 3);
      expect(preservedPlan.selections.single.objectId, shoes.objectId);

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(1));

      // Removing the final reference must now delete the object.
      await planningRepository.deletePlan(historical.plan.planId);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

      expect(await db.query(DatabaseSchema.planTable), isEmpty);

      await expectForeignKeyIntegrity();
    });

    test('PDT-10 - Verify mixed-state targeted cleanup', () async {
      final available = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Available Shirt',
      );

      final removableEnded = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Removable Sneakers',
      );

      final sharedEnded = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Shared Ended Bag',
      );

      final disabledAvailable = await collectionRepository.createObject(
        group: SystemGroup.accessories,
        name: 'Disabled Available Hat',
      );

      final disabledEnded = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Disabled Ended Style',
      );

      final unrelatedEnded = await collectionRepository.createObject(
        group: SystemGroup.fragrances,
        name: 'Unrelated Ended Fragrance',
      );

      final historical = await createPlan(
        planDate: yesterday,
        selections: [PlanSelectionInput(objectId: sharedEnded.objectId)],
      );

      final target = await createPlan(
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: available.objectId),
          PlanSelectionInput(objectId: removableEnded.objectId),
          PlanSelectionInput(objectId: sharedEnded.objectId),
          PlanSelectionInput(objectId: disabledAvailable.objectId),
          PlanSelectionInput(
            objectId: disabledEnded.objectId,
            serviceCost: 50000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      await markObjectEnded(removableEnded.objectId);
      await markObjectEnded(sharedEnded.objectId);
      await markObjectEnded(disabledEnded.objectId);

      // Deliberately create an unrelated unreferenced ended object.
      await markObjectEnded(unrelatedEnded.objectId);

      await markGroupDisabled(SystemGroup.accessories);
      await markGroupDisabled(SystemGroup.hair);

      final before = await readDatabaseState();

      await planningRepository.deletePlan(target.plan.planId);

      final after = await readDatabaseState();

      final deletedObjectIds = {
        removableEnded.objectId,
        disabledEnded.objectId,
      };

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => !deletedObjectIds.contains(row['object_id']))
            .toList(),
      );

      expect(
        after[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where((row) => row['plan_id'] != target.plan.planId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != target.plan.planId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable],
      );

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      final preservedPlan = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preservedPlan.selections.single.objectId, sharedEnded.objectId);

      expect(after[DatabaseSchema.collectionTable], hasLength(4));

      await expectForeignKeyIntegrity();
    });

    test(
      'PDT-11 - Preserve persistent counters and prevent ID reuse',
      () async {
        final shoes = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'Old Sneakers',
        );

        final original = await createPlan(
          rating: 4,
          selections: [PlanSelectionInput(objectId: shoes.objectId)],
        );

        await markObjectEnded(shoes.objectId);

        final nextPlanId = int.parse(
          await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
        );

        final nextObjectId = int.parse(
          await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
        );

        final beforeMetadata = await db.query(
          DatabaseSchema.metadataTable,
          orderBy: 'key ASC',
        );

        await planningRepository.deletePlan(original.plan.planId);

        expect(
          await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
          beforeMetadata,
        );

        expect(await collectionRepository.getObject(shoes.objectId), isNull);

        final newObject = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'New Sneakers',
        );

        final newPlan = await createPlan(
          name: 'New Plan',
          selections: [PlanSelectionInput(objectId: newObject.objectId)],
        );

        expect(newObject.objectId, nextObjectId);
        expect(newPlan.plan.planId, nextPlanId);

        expect(newObject.objectId, greaterThan(shoes.objectId));

        expect(newPlan.plan.planId, greaterThan(original.plan.planId));

        expect(
          await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
          '${nextObjectId + 1}',
        );

        expect(
          await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
          '${nextPlanId + 1}',
        );

        await expectForeignKeyIntegrity();
      },
    );

    test('PDT-12 - Release daily capacity after deletion', () async {
      final plans = <PlanDetails>[];

      for (var index = 1; index <= 5; index++) {
        plans.add(await createPlan(name: 'Plan $index'));
      }

      expect(await planningRepository.getPlansForDate(today), hasLength(5));

      await expectLater(
        createPlan(name: 'Overflow Plan'),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Daily plan limit reached'),
          ),
        ),
      );

      final target = plans[2];

      await planningRepository.deletePlan(target.plan.planId);

      expect(await planningRepository.getPlansForDate(today), hasLength(4));

      final replacement = await createPlan(name: 'Replacement Plan');

      expect(replacement.plan.planId, greaterThan(plans.last.plan.planId));

      final persistedPlans = await planningRepository.getPlansForDate(today);

      expect(persistedPlans, hasLength(5));

      expect(
        persistedPlans.any(
          (details) => details.plan.planId == target.plan.planId,
        ),
        isFalse,
      );

      expect(
        persistedPlans.any(
          (details) => details.plan.planId == replacement.plan.planId,
        ),
        isTrue,
      );

      for (final original in plans) {
        if (original.plan.planId == target.plan.planId) {
          continue;
        }

        final preserved = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(preserved.plan.name, original.plan.name);
        expect(preserved.plan.createdAt, original.plan.createdAt);
      }

      await expectForeignKeyIntegrity();
    });
  });

  group('Atomic rollback, concurrency and persistence', () {
    test('PDT-13 - Rollback when daily plan delete fails', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        rating: 4,
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      await markObjectEnded(shirt.objectId);

      await expectInjectedFailure(
        triggerName: 'fail_plan_delete',
        failureMessage: 'PDT13 injected plan delete failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_plan_delete
          BEFORE DELETE ON ${DatabaseSchema.planTable}
          WHEN OLD.plan_id = ${original.plan.planId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'PDT13 injected plan delete failure'
            );
          END
        ''',
        operation: () => planningRepository.deletePlan(original.plan.planId),
      );

      final preserved = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(preserved.plan.rating, 4);

      expect(preserved.selections.single.objectId, shirt.objectId);

      final preservedObject = await collectionRepository.requireObject(
        shirt.objectId,
      );

      expect(preservedObject.isEnded, isTrue);
    });

    test('PDT-14 - Rollback when selection cascade fails', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Styling',
      );

      final original = await createPlan(
        rating: 5,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 75000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      await markObjectEnded(shoes.objectId);

      await expectInjectedFailure(
        triggerName: 'fail_selection_cascade',
        failureMessage: 'PDT14 injected cascade failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_selection_cascade
          BEFORE DELETE ON ${DatabaseSchema.selectionTable}
          WHEN OLD.plan_id = ${original.plan.planId}
            AND OLD.object_id = ${hair.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'PDT14 injected cascade failure'
            );
          END
        ''',
        operation: () => planningRepository.deletePlan(original.plan.planId),
      );

      final preserved = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(preserved.plan.rating, 5);
      expect(preserved.selections.length, 3);

      final preservedHair = preserved.selections.singleWhere(
        (selection) => selection.objectId == hair.objectId,
      );

      expect(preservedHair.serviceCost, 75000);
      expect(preservedHair.serviceCurrency, 'USD');

      expect(await collectionRepository.getObject(shoes.objectId), isNotNull);
    });

    test('PDT-15 - Rollback when collection cleanup fails', () async {
      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Old Bag',
      );

      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(objectId: bag.objectId),
          PlanSelectionInput(objectId: shirt.objectId),
        ],
      );

      await markObjectEnded(shoes.objectId);
      await markObjectEnded(bag.objectId);

      await expectInjectedFailure(
        triggerName: 'fail_delete_cleanup',
        failureMessage: 'PDT15 injected cleanup failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_delete_cleanup
          BEFORE DELETE ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = ${bag.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'PDT15 injected cleanup failure'
            );
          END
        ''',
        operation: () => planningRepository.deletePlan(original.plan.planId),
      );

      final preserved = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(preserved.plan.rating, 4);

      expect(preserved.selections.map((selection) => selection.objectId), [
        shoes.objectId,
        bag.objectId,
        shirt.objectId,
      ]);

      final preservedShoes = await collectionRepository.requireObject(
        shoes.objectId,
      );

      final preservedBag = await collectionRepository.requireObject(
        bag.objectId,
      );

      expect(preservedShoes.isEnded, isTrue);
      expect(preservedBag.isEnded, isTrue);

      expect(await db.query(DatabaseSchema.collectionTable), hasLength(3));
    });

    test('PDT-16 - Retry successfully after deletion failure', () async {
      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        rating: 5,
        selections: [
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(objectId: shirt.objectId),
        ],
      );

      await markObjectEnded(shoes.objectId);

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      await expectInjectedFailure(
        triggerName: 'fail_retry_delete',
        failureMessage: 'PDT16 injected retry failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_retry_delete
          BEFORE DELETE ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = ${shoes.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'PDT16 injected retry failure'
            );
          END
        ''',
        operation: () => planningRepository.deletePlan(original.plan.planId),
      );

      // Retry after removing the failure trigger.
      await planningRepository.deletePlan(original.plan.planId);

      expect(await planningRepository.getPlan(original.plan.planId), isNull);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      final preservedShirt = await collectionRepository.requireObject(
        shirt.objectId,
      );

      expect(preservedShirt.isAvailable, isTrue);

      expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });

    test('PDT-17 - Concurrent deletions targeting the same plan', () async {
      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(objectId: shirt.objectId),
        ],
      );

      await markObjectEnded(shoes.objectId);

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final results = await Future.wait(
        List.generate(20, (_) async {
          try {
            await planningRepository.deletePlan(original.plan.planId);

            return true;
          } on StateError {
            return false;
          }
        }),
      );

      expect(results.where((success) => success), hasLength(1));

      expect(results.where((success) => !success), hasLength(19));

      expect(await db.query(DatabaseSchema.planTable), isEmpty);

      expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      final preservedShirt = await collectionRepository.requireObject(
        shirt.objectId,
      );

      expect(preservedShirt.isAvailable, isTrue);

      expect(await db.query(DatabaseSchema.collectionTable), hasLength(1));

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });

    test('PDT-18 - Concurrent update and delete of the same plan', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'New Bag',
      );

      // Exercise both request submission orders.
      for (final deleteFirst in [false, true]) {
        final endedObject = await collectionRepository.createObject(
          group: SystemGroup.accessories,
          name: 'Old Accessory',
        );

        final original = await createPlan(
          rating: 4,
          selections: [
            PlanSelectionInput(objectId: shirt.objectId),
            PlanSelectionInput(objectId: endedObject.objectId),
          ],
        );

        await markObjectEnded(endedObject.objectId);

        final beforeMetadata = await db.query(
          DatabaseSchema.metadataTable,
          orderBy: 'key ASC',
        );

        Future<bool> attemptUpdate() async {
          try {
            final updated = await planningRepository.updatePlan(
              plan: original.plan.copyWith(
                name: 'Concurrent Update',
                rating: 0,
              ),
              referenceDate: today,
              selections: [
                PlanSelectionInput(objectId: shoes.objectId),
                PlanSelectionInput(objectId: bag.objectId),
                PlanSelectionInput(objectId: endedObject.objectId),
              ],
            );

            expect(updated.plan.rating, 0);

            expect(updated.selections.map((selection) => selection.objectId), [
              shoes.objectId,
              bag.objectId,
            ]);

            return true;
          } on StateError {
            return false;
          }
        }

        Future<bool> attemptDelete() async {
          await planningRepository.deletePlan(original.plan.planId);

          return true;
        }

        final results = await Future.wait(
          deleteFirst
              ? [attemptDelete(), attemptUpdate()]
              : [attemptUpdate(), attemptDelete()],
        );

        final deleteResult = results[deleteFirst ? 0 : 1];

        expect(deleteResult, isTrue);

        expect(await planningRepository.getPlan(original.plan.planId), isNull);

        expect(
          await collectionRepository.getObject(endedObject.objectId),
          isNull,
        );

        expect(await db.query(DatabaseSchema.planTable), isEmpty);

        expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

        final remainingObjects = await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        );

        expect(remainingObjects.map((row) => row['object_id']), [
          shirt.objectId,
          shoes.objectId,
          bag.objectId,
        ]);

        expect(remainingObjects.every((row) => row['status'] == 0), isTrue);

        expect(
          await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
          beforeMetadata,
        );

        await expectForeignKeyIntegrity();
      }
    });

    test('PDT-19 - Multi-batch targeted cleanup', () async {
      const objectCount = 1201;
      const unrelatedObjectId = objectCount + 1;

      await db.transaction((txn) async {
        final batch = txn.batch();

        for (var id = 1; id <= unrelatedObjectId; id++) {
          batch.insert(DatabaseSchema.collectionTable, {
            'object_id': id,
            'group_id': SystemGroup.clothes.id,
            'name': 'Object $id',
            'status': 0,
            'created_at': 1,
          });
        }

        await batch.commit(noResult: true);

        final updatedCount = await txn.update(
          DatabaseSchema.metadataTable,
          {'value': '${unrelatedObjectId + 1}'},
          where: 'key = ?',
          whereArgs: [DatabaseSchema.nextObjectIdKey],
        );

        expect(updatedCount, 1);
      });

      final target = await createPlan(
        rating: 4,
        selections: List.generate(
          objectCount,
          (index) => PlanSelectionInput(objectId: index + 1),
        ),
      );

      expect(target.selections.length, objectCount);

      final historical = await createPlan(
        planDate: yesterday,
        selections: [const PlanSelectionInput(objectId: 500)],
      );

      // Object 1001 remains available.
      // Object 500 remains referenced by another plan.
      // Object 1202 is outside the cleanup candidate set.
      final endedCount = await db.update(
        DatabaseSchema.collectionTable,
        {'status': 1},
        where: 'object_id != ?',
        whereArgs: [1001],
      );

      expect(endedCount, 1201);

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final beforeConfigurations = await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      );

      // Inject a failure in the third cleanup batch.
      // Earlier cleanup batches must also roll back.
      await expectInjectedFailure(
        triggerName: 'fail_late_cleanup_batch',
        failureMessage: 'PDT19 injected late batch failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_late_cleanup_batch
          BEFORE DELETE ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = 1201
          BEGIN
            SELECT RAISE(
              ABORT,
              'PDT19 injected late batch failure'
            );
          END
        ''',
        operation: () => planningRepository.deletePlan(target.plan.planId),
      );

      // Retry with all cleanup batches allowed to complete.
      await planningRepository.deletePlan(target.plan.planId);

      expect(await planningRepository.getPlan(target.plan.planId), isNull);

      final remainingObjects = await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id ASC',
      );

      expect(remainingObjects.length, 3);

      expect(remainingObjects.map((row) => row['object_id']), [
        500,
        1001,
        unrelatedObjectId,
      ]);

      expect(remainingObjects.map((row) => row['status']), [1, 0, 1]);

      final preservedPlan = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preservedPlan.selections.single.objectId, 500);

      expect(await db.query(DatabaseSchema.planTable), hasLength(1));

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(1));

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      expect(
        await db.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id ASC',
        ),
        beforeConfigurations,
      );

      await expectForeignKeyIntegrity();
    });

    test(
      'PDT-20 - Verify deletion persistence after database reopen',
      () async {
        final shoes = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'Old Sneakers',
        );

        final bag = await collectionRepository.createObject(
          group: SystemGroup.bags,
          name: 'Old Bag',
        );

        final hair = await collectionRepository.createObject(
          group: SystemGroup.hair,
          name: 'Hair Styling',
        );

        final historical = await createPlan(
          planDate: yesterday,
          name: 'Preserved Historical Plan',
          rating: 5,
          selections: [
            PlanSelectionInput(objectId: bag.objectId),
            PlanSelectionInput(
              objectId: hair.objectId,
              serviceCost: 125000,
              serviceCurrency: 'EUR',
            ),
          ],
        );

        final target = await createPlan(
          name: 'Deleted Plan',
          rating: 4,
          selections: [
            PlanSelectionInput(objectId: shoes.objectId),
            PlanSelectionInput(objectId: bag.objectId),
            PlanSelectionInput(
              objectId: hair.objectId,
              serviceCost: 75000,
              serviceCurrency: 'USD',
            ),
          ],
        );

        await markObjectEnded(shoes.objectId);
        await markObjectEnded(bag.objectId);

        await planningRepository.deletePlan(target.plan.planId);

        expect(await planningRepository.getPlan(target.plan.planId), isNull);

        expect(await collectionRepository.getObject(shoes.objectId), isNull);

        final beforeReopen = await readDatabaseState();

        await appDatabase.close();
        await appDatabase.open();

        db = appDatabase.database;

        expect(await readDatabaseState(), beforeReopen);

        expect(await planningRepository.getPlan(target.plan.planId), isNull);

        expect(await collectionRepository.getObject(shoes.objectId), isNull);

        final preservedBag = await collectionRepository.requireObject(
          bag.objectId,
        );

        expect(preservedBag.isEnded, isTrue);

        final preservedHair = await collectionRepository.requireObject(
          hair.objectId,
        );

        expect(preservedHair.isAvailable, isTrue);

        final persisted = await planningRepository.requirePlan(
          historical.plan.planId,
        );

        expect(persisted.plan.name, 'Preserved Historical Plan');

        expect(persisted.plan.rating, 5);
        expect(persisted.selections.length, 2);

        final hairSelection = persisted.selections.singleWhere(
          (selection) => selection.objectId == hair.objectId,
        );

        expect(hairSelection.serviceCost, 125000);
        expect(hairSelection.serviceCurrency, 'EUR');

        // Confirm that ID allocation remains correct after reopen.
        final nextPlanId = int.parse(
          await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
        );

        final replacement = await createPlan(name: 'Replacement After Reopen');

        expect(replacement.plan.planId, nextPlanId);

        expect(replacement.plan.planId, greaterThan(target.plan.planId));

        await expectForeignKeyIntegrity();
      },
    );
  });
}
