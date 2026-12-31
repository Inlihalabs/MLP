import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/collection_repository.dart';
import 'package:my_look_planner/data/repositories/group_configuration_repository.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/data/repositories/planning_repository.dart';
import 'package:my_look_planner/models/plan_details.dart';
import 'package:my_look_planner/models/plan_selection_input.dart';
import 'package:my_look_planner/models/system_group.dart';

void main() {
  const yesterday = '2026-12-30';
  const today = '2026-12-31';
  const tomorrow = '2027-01-01';

  const cutoff = '2023-12-31';
  const expiredDate = '2023-12-30';

  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late Database db;

  late MetadataRepository metadataRepository;
  late CollectionRepository collectionRepository;
  late GroupConfigurationRepository configurationRepository;
  late PlanningRepository planningRepository;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_repository_lifecycle_test_',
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

    configurationRepository = GroupConfigurationRepository(appDatabase);

    planningRepository = PlanningRepository(appDatabase, metadataRepository);
  });

  tearDown(() async {
    await appDatabase.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  Future<PlanDetails> createPlan({
    String planDate = today,
    String name = 'Original Plan',
    String? note,
    int rating = 0,
    String referenceDate = today,
    List<PlanSelectionInput> selections = const [],
  }) {
    return planningRepository.createPlan(
      planDate: planDate,
      name: name,
      note: note,
      rating: rating,
      referenceDate: referenceDate,
      selections: selections,
    );
  }

  Future<PlanDetails> changeRating(
    int planId,
    int rating, {
    String referenceDate = today,
  }) async {
    final current = await planningRepository.requirePlan(planId);

    return planningRepository.updatePlan(
      plan: current.plan.copyWith(rating: rating),
      referenceDate: referenceDate,
      selections: [
        for (final selection in current.selections)
          PlanSelectionInput(
            objectId: selection.objectId,
            serviceCost: selection.serviceCost,
            serviceCurrency: selection.serviceCurrency,
          ),
      ],
    );
  }

  Future<void> endObject(int objectId) {
    return collectionRepository.endObject(
      objectId: objectId,
      referenceDate: today,
    );
  }

  Future<void> disableGroup(SystemGroup group) {
    return configurationRepository.disableGroup(
      group: group,
      referenceDate: today,
    );
  }

  Future<void> cleanup({
    String cutoffDate = cutoff,
    String referenceDate = today,
  }) {
    return planningRepository.cleanupExpiredHistory(
      cutoffDate: cutoffDate,
      referenceDate: referenceDate,
    );
  }

  Future<void> expectSelections(
    int planId,
    Iterable<int> expectedObjectIds,
  ) async {
    final persisted = await planningRepository.requirePlan(planId);

    expect(
      persisted.selections.map((selection) => selection.objectId),
      unorderedEquals(expectedObjectIds),
    );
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

  Future<void> expectCounters({
    required int nextObjectId,
    required int nextPlanId,
  }) async {
    expect(
      await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
      '$nextObjectId',
    );

    expect(
      await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
      '$nextPlanId',
    );
  }

  Future<void> expectIntegrity() async {
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

    expect(await db.rawQuery('PRAGMA integrity_check'), [
      {'integrity_check': 'ok'},
    ]);

    expect(await configurationRepository.getEnabledGroups(), isNotEmpty);

    final overCapacity = await db.rawQuery('''
      SELECT plan_date
      FROM ${DatabaseSchema.planTable}
      GROUP BY plan_date
      HAVING COUNT(*) > 5
    ''');

    expect(overCapacity, isEmpty);

    final unavailableActiveSelections = await db.rawQuery(
      '''
      SELECT s.plan_id, s.object_id
      FROM ${DatabaseSchema.selectionTable} AS s
      JOIN ${DatabaseSchema.planTable} AS p
        ON p.plan_id = s.plan_id
      JOIN ${DatabaseSchema.collectionTable} AS o
        ON o.object_id = s.object_id
      JOIN ${DatabaseSchema.configurationTable} AS g
        ON g.group_id = o.group_id
      WHERE (
        p.plan_date > ?
        OR (p.plan_date = ? AND p.rating = 0)
      )
      AND (o.status = 1 OR g.enabled = 0)
      ''',
      [today, today],
    );

    expect(unavailableActiveSelections, isEmpty);

    final unreferencedEndedObjects = await db.rawQuery('''
      SELECT o.object_id
      FROM ${DatabaseSchema.collectionTable} AS o
      WHERE o.status = 1
      AND NOT EXISTS (
        SELECT 1
        FROM ${DatabaseSchema.selectionTable} AS s
        WHERE s.object_id = o.object_id
      )
    ''');

    expect(unreferencedEndedObjects, isEmpty);
  }

  test('LIT-01 - Complete collection object lifecycle', () async {
    final shoes = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'Original Sneakers',
      note: 'Original purchase',
      imageRef: 'sneakers.jpg',
      purchaseValue: 125000,
      purchaseCurrency: 'USD',
      purchaseDate: '2026-01-01',
    );

    final updated = await collectionRepository.updateObject(
      shoes.copyWith(
        name: 'Favorite Sneakers',
        note: 'Updated purchase information',
        purchaseValue: 150000,
      ),
    );

    expect(updated.objectId, shoes.objectId);
    expect(updated.createdAt, shoes.createdAt);
    expect(updated.purchaseValue, 150000);

    final past = await createPlan(
      planDate: yesterday,
      rating: 5,
      selections: [PlanSelectionInput(objectId: shoes.objectId)],
    );

    final active = await createPlan(
      selections: [PlanSelectionInput(objectId: shoes.objectId)],
    );

    final future = await createPlan(
      planDate: tomorrow,
      selections: [PlanSelectionInput(objectId: shoes.objectId)],
    );

    await expectIntegrity();

    await endObject(shoes.objectId);

    final ended = await collectionRepository.requireObject(shoes.objectId);

    expect(ended.isEnded, isTrue);
    expect(ended.name, 'Favorite Sneakers');
    expect(ended.purchaseValue, 150000);
    expect(ended.imageRef, 'sneakers.jpg');
    expect(ended.createdAt, shoes.createdAt);

    await expectSelections(past.plan.planId, [shoes.objectId]);

    await expectSelections(active.plan.planId, []);
    await expectSelections(future.plan.planId, []);

    await expectIntegrity();

    await planningRepository.deletePlan(past.plan.planId);

    expect(await collectionRepository.getObject(shoes.objectId), isNull);

    // Active and future Plans must remain intact.
    await expectSelections(active.plan.planId, []);
    await expectSelections(future.plan.planId, []);

    final replacement = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'New Sneakers',
    );

    expect(replacement.objectId, 2);

    await expectCounters(nextObjectId: 3, nextPlanId: 4);

    await expectIntegrity();
  });

  test('LIT-02 - Complete group disable and enable lifecycle', () async {
    final shirt = await collectionRepository.createObject(
      group: SystemGroup.clothes,
      name: 'White Shirt',
    );

    final shoes = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'White Sneakers',
    );

    final selections = [
      PlanSelectionInput(objectId: shirt.objectId),
      PlanSelectionInput(objectId: shoes.objectId),
    ];

    final historical = await createPlan(
      planDate: yesterday,
      rating: 5,
      selections: selections,
    );

    final active = await createPlan(selections: selections);

    final future = await createPlan(planDate: tomorrow, selections: selections);

    final before = await readDatabaseState();

    await disableGroup(SystemGroup.footwear);

    expect(
      await configurationRepository.isGroupEnabled(SystemGroup.footwear),
      isFalse,
    );

    await expectSelections(historical.plan.planId, [
      shirt.objectId,
      shoes.objectId,
    ]);

    await expectSelections(active.plan.planId, [shirt.objectId]);

    await expectSelections(future.plan.planId, [shirt.objectId]);

    final disabledState = await readDatabaseState();

    for (final table in [
      DatabaseSchema.collectionTable,
      DatabaseSchema.planTable,
      DatabaseSchema.metadataTable,
    ]) {
      expect(disabledState[table], before[table]);
    }

    await expectLater(
      collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Rejected Sneakers',
      ),
      throwsStateError,
    );

    await expectLater(
      createPlan(selections: [PlanSelectionInput(objectId: shoes.objectId)]),
      throwsStateError,
    );

    expect(await readDatabaseState(), disabledState);

    await expectIntegrity();

    await configurationRepository.enableGroup(SystemGroup.footwear);

    final enabledState = await readDatabaseState();

    expect(
      enabledState[DatabaseSchema.configurationTable],
      before[DatabaseSchema.configurationTable],
    );

    for (final table in [
      DatabaseSchema.collectionTable,
      DatabaseSchema.planTable,
      DatabaseSchema.selectionTable,
      DatabaseSchema.metadataTable,
    ]) {
      expect(enabledState[table], disabledState[table]);
    }

    // Explicit user selection after re-enable is allowed.
    final current = await planningRepository.requirePlan(active.plan.planId);

    await planningRepository.updatePlan(
      plan: current.plan,
      referenceDate: today,
      selections: selections,
    );

    await expectSelections(active.plan.planId, [
      shirt.objectId,
      shoes.objectId,
    ]);

    // Other Plans must not be restored automatically.
    await expectSelections(future.plan.planId, [shirt.objectId]);

    await expectCounters(nextObjectId: 3, nextPlanId: 4);

    await expectIntegrity();
  });

  test('LIT-03 - Rating removal and re-rating without restoration', () async {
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
      name: 'Hair Style',
    );

    final past = await createPlan(
      planDate: yesterday,
      rating: 5,
      selections: [PlanSelectionInput(objectId: shoes.objectId)],
    );

    final current = await createPlan(
      selections: [
        PlanSelectionInput(objectId: shirt.objectId),
        PlanSelectionInput(objectId: shoes.objectId),
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 125000,
          serviceCurrency: 'EUR',
        ),
      ],
    );

    final rated = await changeRating(current.plan.planId, 4);

    expect(rated.plan.rating, 4);
    expect(rated.selections, hasLength(3));

    await endObject(shoes.objectId);
    await disableGroup(SystemGroup.hair);

    // Rated Today remains Historical.
    await expectSelections(current.plan.planId, [
      shirt.objectId,
      shoes.objectId,
      hair.objectId,
    ]);

    final beforeRemoval = await planningRepository.requirePlan(
      current.plan.planId,
    );

    final hairSelection = beforeRemoval.selections.singleWhere(
      (selection) => selection.objectId == hair.objectId,
    );

    expect(hairSelection.serviceCost, 125000);
    expect(hairSelection.serviceCurrency, 'EUR');

    await expectIntegrity();

    final unrated = await changeRating(current.plan.planId, 0);

    expect(unrated.plan.rating, 0);
    expect(unrated.selections, hasLength(1));

    await expectSelections(current.plan.planId, [shirt.objectId]);

    // Shoes still exist because another Historical
    // Plan references them.
    expect(
      (await collectionRepository.requireObject(shoes.objectId)).isEnded,
      isTrue,
    );

    // Disabled Group does not delete Available Objects.
    expect(
      (await collectionRepository.requireObject(hair.objectId)).isAvailable,
      isTrue,
    );

    final rerated = await changeRating(current.plan.planId, 5);

    expect(rerated.plan.rating, 5);

    await configurationRepository.enableGroup(SystemGroup.hair);

    await expectSelections(current.plan.planId, [shirt.objectId]);

    // Re-submitting the old Ended Object is not allowed.
    final beforeRejectedUpdate = await readDatabaseState();

    await expectLater(
      planningRepository.updatePlan(
        plan: rerated.plan,
        referenceDate: today,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
        ],
      ),
      throwsStateError,
    );

    expect(await readDatabaseState(), beforeRejectedUpdate);

    await planningRepository.deletePlan(past.plan.planId);

    expect(await collectionRepository.getObject(shoes.objectId), isNull);

    await expectSelections(current.plan.planId, [shirt.objectId]);

    await expectCounters(nextObjectId: 4, nextPlanId: 3);

    await expectIntegrity();
  });

  test('LIT-04 - Multiple plans sharing an ended object', () async {
    final hair = await collectionRepository.createObject(
      group: SystemGroup.hair,
      name: 'Historical Hair Style',
      imageRef: 'hair_style.jpg',
    );

    final expired = await createPlan(
      planDate: expiredDate,
      rating: 3,
      selections: [
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 100000,
          serviceCurrency: 'USD',
        ),
      ],
    );

    final boundary = await createPlan(
      planDate: cutoff,
      rating: 4,
      selections: [
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 125000,
          serviceCurrency: 'EUR',
        ),
      ],
    );

    final ratedToday = await createPlan(
      rating: 5,
      selections: [
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 150000,
          serviceCurrency: 'USD',
        ),
      ],
    );

    await endObject(hair.objectId);

    Future<void> expectReferenceCount(int count) async {
      final rows = await db.query(
        DatabaseSchema.selectionTable,
        where: 'object_id = ?',
        whereArgs: [hair.objectId],
      );

      expect(rows, hasLength(count));

      if (count > 0) {
        final object = await collectionRepository.requireObject(hair.objectId);

        expect(object.isEnded, isTrue);
        expect(object.imageRef, 'hair_style.jpg');
      } else {
        expect(await collectionRepository.getObject(hair.objectId), isNull);
      }

      await expectIntegrity();
    }

    await expectReferenceCount(3);

    // Global cleanup removes only the expired reference.
    await cleanup();

    expect(await planningRepository.getPlan(expired.plan.planId), isNull);

    await expectReferenceCount(2);

    final retained = await planningRepository.requirePlan(boundary.plan.planId);

    expect(retained.selections.single.serviceCost, 125000);
    expect(retained.selections.single.serviceCurrency, 'EUR');

    // Explicit deletion removes another reference.
    await planningRepository.deletePlan(boundary.plan.planId);

    await expectReferenceCount(1);

    final lastReference = await planningRepository.requirePlan(
      ratedToday.plan.planId,
    );

    expect(lastReference.selections.single.serviceCost, 150000);

    // Rating removal eliminates the final reference.
    final unrated = await changeRating(ratedToday.plan.planId, 0);

    expect(unrated.plan.rating, 0);
    expect(unrated.selections, isEmpty);

    await expectReferenceCount(0);

    await changeRating(ratedToday.plan.planId, 5);

    await expectSelections(ratedToday.plan.planId, []);

    await expectCounters(nextObjectId: 2, nextPlanId: 4);

    await expectIntegrity();
  });

  test('LIT-05 - Combined group and object lifecycle', () async {
    final oldShoes = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'Old Sneakers',
    );

    final newShoes = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'New Sneakers',
    );

    final shirt = await collectionRepository.createObject(
      group: SystemGroup.clothes,
      name: 'White Shirt',
    );

    final historical = await createPlan(
      planDate: yesterday,
      rating: 5,
      selections: [
        PlanSelectionInput(objectId: oldShoes.objectId),
        PlanSelectionInput(objectId: newShoes.objectId),
      ],
    );

    final active = await createPlan(
      selections: [
        PlanSelectionInput(objectId: oldShoes.objectId),
        PlanSelectionInput(objectId: newShoes.objectId),
        PlanSelectionInput(objectId: shirt.objectId),
      ],
    );

    await disableGroup(SystemGroup.footwear);

    await expectSelections(historical.plan.planId, [
      oldShoes.objectId,
      newShoes.objectId,
    ]);

    await expectSelections(active.plan.planId, [shirt.objectId]);

    // Ending an Object in a disabled Group is allowed.
    await endObject(oldShoes.objectId);

    expect(
      (await collectionRepository.requireObject(oldShoes.objectId)).isEnded,
      isTrue,
    );

    expect(
      (await collectionRepository.requireObject(newShoes.objectId)).isAvailable,
      isTrue,
    );

    await expectIntegrity();

    await configurationRepository.enableGroup(SystemGroup.footwear);

    await expectSelections(active.plan.planId, [shirt.objectId]);

    final current = await planningRepository.requirePlan(active.plan.planId);

    final beforeRejectedUpdate = await readDatabaseState();

    // Re-enable does not make an Ended Object available.
    await expectLater(
      planningRepository.updatePlan(
        plan: current.plan,
        referenceDate: today,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: oldShoes.objectId),
        ],
      ),
      throwsStateError,
    );

    expect(await readDatabaseState(), beforeRejectedUpdate);

    // Available Object can be explicitly selected again.
    await planningRepository.updatePlan(
      plan: current.plan,
      referenceDate: today,
      selections: [
        PlanSelectionInput(objectId: shirt.objectId),
        PlanSelectionInput(objectId: newShoes.objectId),
      ],
    );

    await expectSelections(active.plan.planId, [
      shirt.objectId,
      newShoes.objectId,
    ]);

    await planningRepository.deletePlan(historical.plan.planId);

    expect(await collectionRepository.getObject(oldShoes.objectId), isNull);

    expect(
      (await collectionRepository.requireObject(newShoes.objectId)).isAvailable,
      isTrue,
    );

    await endObject(newShoes.objectId);

    expect(await collectionRepository.getObject(newShoes.objectId), isNull);

    await expectSelections(active.plan.planId, [shirt.objectId]);

    expect(
      await configurationRepository.isGroupEnabled(SystemGroup.footwear),
      isTrue,
    );

    await expectCounters(nextObjectId: 4, nextPlanId: 3);

    await expectIntegrity();
  });

  test('LIT-06 - Complete history retention lifecycle', () async {
    final expiredOnly = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'Expired Sneakers',
    );

    final shared = await collectionRepository.createObject(
      group: SystemGroup.hair,
      name: 'Historical Hair Style',
    );

    final available = await collectionRepository.createObject(
      group: SystemGroup.clothes,
      name: 'White Shirt',
      purchaseValue: 125000,
      purchaseCurrency: 'USD',
      purchaseDate: '2020-01-01',
    );

    final expired = await createPlan(
      planDate: expiredDate,
      rating: 5,
      selections: [
        PlanSelectionInput(objectId: expiredOnly.objectId),
        PlanSelectionInput(
          objectId: shared.objectId,
          serviceCost: 85000,
          serviceCurrency: 'USD',
        ),
        PlanSelectionInput(objectId: available.objectId),
      ],
    );

    final boundary = await createPlan(
      planDate: cutoff,
      rating: 4,
      selections: [
        PlanSelectionInput(
          objectId: shared.objectId,
          serviceCost: 125000,
          serviceCurrency: 'EUR',
        ),
      ],
    );

    final active = await createPlan(
      selections: [PlanSelectionInput(objectId: available.objectId)],
    );

    final future = await createPlan(
      planDate: tomorrow,
      selections: [PlanSelectionInput(objectId: available.objectId)],
    );

    await endObject(expiredOnly.objectId);
    await endObject(shared.objectId);

    await disableGroup(SystemGroup.hair);

    await metadataRepository.setValue('test.lifecycleMarker', 'Preserve');

    final before = await readDatabaseState();

    await expectIntegrity();

    await cleanup();

    final firstCleanup = await readDatabaseState();

    expect(await planningRepository.getPlan(expired.plan.planId), isNull);

    expect(await collectionRepository.getObject(expiredOnly.objectId), isNull);

    expect(
      (await collectionRepository.requireObject(shared.objectId)).isEnded,
      isTrue,
    );

    final retained = await planningRepository.requirePlan(boundary.plan.planId);

    expect(retained.selections.single.serviceCost, 125000);
    expect(retained.selections.single.serviceCurrency, 'EUR');

    expect(
      firstCleanup[DatabaseSchema.planTable],
      before[DatabaseSchema.planTable]!
          .where((row) => row['plan_id'] != expired.plan.planId)
          .toList(),
    );

    expect(
      firstCleanup[DatabaseSchema.selectionTable],
      before[DatabaseSchema.selectionTable]!
          .where((row) => row['plan_id'] != expired.plan.planId)
          .toList(),
    );

    await expectIntegrity();

    // Simulate the next retention boundary.
    await cleanup(cutoffDate: '2024-01-01', referenceDate: tomorrow);

    expect(await planningRepository.getPlan(boundary.plan.planId), isNull);

    expect(await collectionRepository.getObject(shared.objectId), isNull);

    final finalState = await readDatabaseState();

    expect(
      finalState[DatabaseSchema.collectionTable],
      before[DatabaseSchema.collectionTable]!
          .where((row) => row['object_id'] == available.objectId)
          .toList(),
    );

    final retainedPlanIds = {active.plan.planId, future.plan.planId};

    for (final table in [
      DatabaseSchema.planTable,
      DatabaseSchema.selectionTable,
    ]) {
      expect(
        finalState[table],
        before[table]!
            .where((row) => retainedPlanIds.contains(row['plan_id']))
            .toList(),
      );
    }

    for (final table in [
      DatabaseSchema.configurationTable,
      DatabaseSchema.metadataTable,
    ]) {
      expect(finalState[table], before[table]);
    }

    await cleanup(cutoffDate: '2024-01-01', referenceDate: tomorrow);

    expect(await readDatabaseState(), finalState);

    await expectCounters(nextObjectId: 4, nextPlanId: 5);

    await expectIntegrity();
  });

  test('LIT-07 - Failure rollback and lifecycle continuation', () async {
    final shoes = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'Old Sneakers',
    );

    final historical = await createPlan(
      planDate: yesterday,
      rating: 5,
      selections: [PlanSelectionInput(objectId: shoes.objectId)],
    );

    final active = await createPlan(
      selections: [PlanSelectionInput(objectId: shoes.objectId)],
    );

    final beforeEnd = await readDatabaseState();

    // Fail after the Object status mutation,
    // during Active Selection removal.
    await db.execute('''
      CREATE TRIGGER fail_lifecycle_end
      BEFORE DELETE ON ${DatabaseSchema.selectionTable}
      WHEN OLD.plan_id = ${active.plan.planId}
        AND OLD.object_id = ${shoes.objectId}
      BEGIN
        SELECT RAISE(
          ABORT,
          'LIT07 injected end failure'
        );
      END
    ''');

    try {
      await expectLater(
        endObject(shoes.objectId),
        throwsA(
          isA<DatabaseException>().having(
            (error) => error.toString(),
            'message',
            contains('LIT07 injected end failure'),
          ),
        ),
      );

      expect(await readDatabaseState(), beforeEnd);

      expect(
        (await collectionRepository.requireObject(shoes.objectId)).isAvailable,
        isTrue,
      );

      await expectIntegrity();
    } finally {
      await db.execute('DROP TRIGGER IF EXISTS fail_lifecycle_end');
    }

    // Retry and continue the Business Lifecycle.
    await endObject(shoes.objectId);

    await expectSelections(historical.plan.planId, [shoes.objectId]);

    await expectSelections(active.plan.planId, []);

    expect(
      (await collectionRepository.requireObject(shoes.objectId)).isEnded,
      isTrue,
    );

    await disableGroup(SystemGroup.footwear);

    final beforeDelete = await readDatabaseState();

    // Fail during cleanup after Plan deletion
    // and Foreign Key Cascade.
    await db.execute('''
      CREATE TRIGGER fail_lifecycle_cleanup
      BEFORE DELETE ON ${DatabaseSchema.collectionTable}
      WHEN OLD.object_id = ${shoes.objectId}
      BEGIN
        SELECT RAISE(
          ABORT,
          'LIT07 injected cleanup failure'
        );
      END
    ''');

    try {
      await expectLater(
        planningRepository.deletePlan(historical.plan.planId),
        throwsA(
          isA<DatabaseException>().having(
            (error) => error.toString(),
            'message',
            contains('LIT07 injected cleanup failure'),
          ),
        ),
      );

      expect(await readDatabaseState(), beforeDelete);

      await expectSelections(historical.plan.planId, [shoes.objectId]);

      await expectIntegrity();
    } finally {
      await db.execute('DROP TRIGGER IF EXISTS fail_lifecycle_cleanup');
    }

    await planningRepository.deletePlan(historical.plan.planId);

    expect(await collectionRepository.getObject(shoes.objectId), isNull);

    expect(await planningRepository.getPlan(historical.plan.planId), isNull);

    await configurationRepository.enableGroup(SystemGroup.footwear);

    final replacement = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'Replacement Sneakers',
    );

    expect(replacement.objectId, 2);

    final current = await planningRepository.requirePlan(active.plan.planId);

    await planningRepository.updatePlan(
      plan: current.plan,
      referenceDate: today,
      selections: [PlanSelectionInput(objectId: replacement.objectId)],
    );

    await changeRating(active.plan.planId, 5);

    await expectSelections(active.plan.planId, [replacement.objectId]);

    final finalPlan = await planningRepository.requirePlan(active.plan.planId);

    expect(finalPlan.plan.rating, 5);

    await expectCounters(nextObjectId: 3, nextPlanId: 3);

    await expectIntegrity();
  });

  test('LIT-08 - Complete multi-repository lifecycle with reopen', () async {
    final shirt = await collectionRepository.createObject(
      group: SystemGroup.clothes,
      name: 'White Shirt',
      purchaseValue: 125000,
      purchaseCurrency: 'USD',
      purchaseDate: '2026-01-01',
    );

    final shoes = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'Old Sneakers',
      imageRef: 'old_sneakers.jpg',
    );

    final hair = await collectionRepository.createObject(
      group: SystemGroup.hair,
      name: 'Hair Style',
    );

    final expired = await createPlan(
      planDate: expiredDate,
      rating: 4,
      selections: [PlanSelectionInput(objectId: shoes.objectId)],
    );

    final historical = await createPlan(
      planDate: cutoff,
      rating: 5,
      selections: [
        PlanSelectionInput(objectId: shoes.objectId),
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 125000,
          serviceCurrency: 'EUR',
        ),
      ],
    );

    final active = await createPlan(
      selections: [
        PlanSelectionInput(objectId: shirt.objectId),
        PlanSelectionInput(objectId: shoes.objectId),
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 85000,
          serviceCurrency: 'USD',
        ),
      ],
    );

    final future = await createPlan(
      planDate: tomorrow,
      selections: [
        PlanSelectionInput(objectId: shirt.objectId),
        PlanSelectionInput(objectId: shoes.objectId),
      ],
    );

    await changeRating(active.plan.planId, 4);

    await endObject(shoes.objectId);
    await disableGroup(SystemGroup.hair);

    await cleanup();

    expect(await planningRepository.getPlan(expired.plan.planId), isNull);

    await expectSelections(historical.plan.planId, [
      shoes.objectId,
      hair.objectId,
    ]);

    await expectSelections(active.plan.planId, [
      shirt.objectId,
      shoes.objectId,
      hair.objectId,
    ]);

    await expectSelections(future.plan.planId, [shirt.objectId]);

    await metadataRepository.setValue(
      'test.lifecycleCheckpoint',
      'Before reopen',
    );

    await expectCounters(nextObjectId: 4, nextPlanId: 5);

    await expectIntegrity();

    final beforeReopen = await readDatabaseState();

    // Simulate rebuilding the Database and Repository
    // instances against the same persistent file.
    await appDatabase.close();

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

    configurationRepository = GroupConfigurationRepository(appDatabase);

    planningRepository = PlanningRepository(appDatabase, metadataRepository);

    expect(await readDatabaseState(), beforeReopen);

    expect(
      await metadataRepository.requireValue('test.lifecycleCheckpoint'),
      'Before reopen',
    );

    expect(
      await configurationRepository.isGroupEnabled(SystemGroup.hair),
      isFalse,
    );

    expect(
      (await collectionRepository.requireObject(shoes.objectId)).isEnded,
      isTrue,
    );

    final persistedHistorical = await planningRepository.requirePlan(
      historical.plan.planId,
    );

    final historicalHair = persistedHistorical.selections.singleWhere(
      (selection) => selection.objectId == hair.objectId,
    );

    expect(historicalHair.serviceCost, 125000);
    expect(historicalHair.serviceCurrency, 'EUR');

    await expectIntegrity();

    // Continue the Lifecycle after reopen.
    await changeRating(active.plan.planId, 0);

    await expectSelections(active.plan.planId, [shirt.objectId]);

    await changeRating(active.plan.planId, 5);

    await configurationRepository.enableGroup(SystemGroup.hair);

    await expectSelections(active.plan.planId, [shirt.objectId]);

    // Delete the last Historical reference to Shoes.
    await planningRepository.deletePlan(historical.plan.planId);

    expect(await collectionRepository.getObject(shoes.objectId), isNull);

    expect(
      (await collectionRepository.requireObject(hair.objectId)).isAvailable,
      isTrue,
    );

    final replacement = await collectionRepository.createObject(
      group: SystemGroup.footwear,
      name: 'New Sneakers',
    );

    expect(replacement.objectId, 4);

    final newPlan = await createPlan(
      planDate: tomorrow,
      name: 'New Tomorrow Plan',
      selections: [
        PlanSelectionInput(objectId: shirt.objectId),
        PlanSelectionInput(objectId: replacement.objectId),
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 95000,
          serviceCurrency: 'EUR',
        ),
      ],
    );

    expect(newPlan.plan.planId, 5);

    await expectCounters(nextObjectId: 5, nextPlanId: 6);

    await expectSelections(active.plan.planId, [shirt.objectId]);

    await expectSelections(future.plan.planId, [shirt.objectId]);

    await expectSelections(newPlan.plan.planId, [
      shirt.objectId,
      replacement.objectId,
      hair.objectId,
    ]);

    expect(await configurationRepository.getEnabledGroups(), hasLength(10));

    await expectIntegrity();

    final finalState = await readDatabaseState();

    expect(finalState[DatabaseSchema.collectionTable], hasLength(3));

    expect(finalState[DatabaseSchema.planTable], hasLength(3));

    expect(finalState[DatabaseSchema.selectionTable], hasLength(5));

    // Verify the final committed state survives
    // another close/open cycle.
    await appDatabase.close();
    await appDatabase.open();

    db = appDatabase.database;

    expect(await readDatabaseState(), finalState);

    await expectIntegrity();
  });
}
