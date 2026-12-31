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

  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late Database db;

  late MetadataRepository metadataRepository;
  late GroupConfigurationRepository configurationRepository;
  late CollectionRepository collectionRepository;
  late PlanningRepository planningRepository;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_group_disable_test_',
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

    configurationRepository = GroupConfigurationRepository(appDatabase);

    collectionRepository = CollectionRepository(
      appDatabase,
      metadataRepository,
    );

    planningRepository = PlanningRepository(appDatabase, metadataRepository);
  });

  tearDown(() async {
    await appDatabase.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  Future<void> disableGroup(SystemGroup group, {String referenceDate = today}) {
    return configurationRepository.disableGroup(
      group: group,
      referenceDate: referenceDate,
    );
  }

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

  Future<void> disableAllExcept(Set<SystemGroup> retainedGroups) async {
    for (final group in SystemGroup.values) {
      if (!retainedGroups.contains(group)) {
        await disableGroup(group);
      }
    }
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

  Future<bool> attemptOperation(Future<void> Function() operation) async {
    try {
      await operation();
      return true;
    } on StateError {
      return false;
    }
  }

  Future<void> runConcurrentOperations({
    required bool disableFirst,
    required Future<void> Function() disable,
    required Future<void> Function() other,
  }) async {
    await Future.wait([
      if (disableFirst) ...[disable(), other()] else ...[other(), disable()],
    ]);
  }

  group('Group configuration and validation', () {
    test('DGT-01 - Disable empty item group', () async {
      final before = await readDatabaseState();

      await disableGroup(SystemGroup.clothes);

      final after = await readDatabaseState();

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.clothes),
        isFalse,
      );

      expect(await configurationRepository.getEnabledGroups(), hasLength(9));

      expect(await configurationRepository.getDisabledGroups(), [
        SystemGroup.clothes,
      ]);

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable]!
            .map(
              (row) => row['group_id'] == SystemGroup.clothes.id
                  ? <String, Object?>{...row, 'enabled': 0}
                  : row,
            )
            .toList(),
      );

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-02 - Disable empty style group', () async {
      final before = await readDatabaseState();

      await disableGroup(SystemGroup.hair);

      final after = await readDatabaseState();

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.hair),
        isFalse,
      );

      expect(await configurationRepository.getEnabledGroups(), hasLength(9));

      expect(await configurationRepository.getDisabledGroups(), [
        SystemGroup.hair,
      ]);

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable]!
            .map(
              (row) => row['group_id'] == SystemGroup.hair.id
                  ? <String, Object?>{...row, 'enabled': 0}
                  : row,
            )
            .toList(),
      );

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-03 - Preserve all collection object attributes', () async {
      final available = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
        note: 'Original purchase information',
        imageRef: 'white_sneakers.jpg',
        purchaseValue: 125000,
        purchaseCurrency: 'USD',
        purchaseDate: '2026-01-15',
      );

      final ended = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
        note: 'Preserve historical information',
        imageRef: 'old_sneakers.jpg',
        purchaseValue: 85000,
        purchaseCurrency: 'EUR',
        purchaseDate: '2025-06-01',
      );

      final style = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Style',
        note: 'Original style note',
        imageRef: 'hair_style.jpg',
      );

      final historical = await createPlan(
        planDate: yesterday,
        rating: 5,
        selections: [
          PlanSelectionInput(objectId: ended.objectId),
          PlanSelectionInput(
            objectId: style.objectId,
            serviceCost: 75000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      await collectionRepository.endObject(
        objectId: ended.objectId,
        referenceDate: today,
      );

      final before = await readDatabaseState();

      await disableGroup(SystemGroup.footwear);
      await disableGroup(SystemGroup.hair);

      final after = await readDatabaseState();

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      expect(
        (await collectionRepository.requireObject(available.objectId))
            .isAvailable,
        isTrue,
      );

      expect(
        (await collectionRepository.requireObject(ended.objectId)).isEnded,
        isTrue,
      );

      expect(
        (await collectionRepository.requireObject(style.objectId)).isAvailable,
        isTrue,
      );

      expect(
        await collectionRepository.getAvailableObjects(SystemGroup.footwear),
        hasLength(1),
      );

      expect(
        await collectionRepository.getEndedObjects(SystemGroup.footwear),
        hasLength(1),
      );

      final preserved = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preserved.selections, hasLength(2));

      expect(await configurationRepository.getEnabledGroups(), hasLength(8));

      await expectForeignKeyIntegrity();
    });

    test('DGT-04 - Repeated disable is a successful no-op', () async {
      await disableGroup(SystemGroup.clothes);

      final before = await readDatabaseState();

      // A repeated Disable must not attempt another UPDATE.
      await db.execute('''
          CREATE TRIGGER reject_repeated_disable
          BEFORE UPDATE OF enabled
          ON ${DatabaseSchema.configurationTable}
          WHEN OLD.group_id = 'clothes'
          BEGIN
            SELECT RAISE(
              ABORT,
              'Repeated disable attempted an update'
            );
          END
        ''');

      try {
        for (var index = 0; index < 5; index++) {
          await disableGroup(SystemGroup.clothes);
        }

        expect(await readDatabaseState(), before);
      } finally {
        await db.execute('DROP TRIGGER IF EXISTS reject_repeated_disable');
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-05 - Reject invalid reference dates', () async {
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
        '2026-02-1',
        '2026-02-29',
        '2026-04-31',
        '2026-00-10',
        '2026-13-01',
        '2026-12-00',
        '0000-01-01',
        '2026-12-31T00:00:00',
        '2026-12-31 ',
      ];

      for (final invalidDate in invalidDates) {
        await expectRejectedWithoutMutation(
          () => disableGroup(SystemGroup.clothes, referenceDate: invalidDate),
          throwsArgumentError,
        );
      }

      // Reference Date validation also applies to no-op calls.
      await disableGroup(SystemGroup.hair);

      await expectRejectedWithoutMutation(
        () => disableGroup(SystemGroup.hair, referenceDate: 'invalid'),
        throwsArgumentError,
      );

      await expectForeignKeyIntegrity();
    });

    test('DGT-06 - Reject missing target group configuration', () async {
      // Deliberately establish an incomplete configuration.
      final deletedCount = await db.delete(
        DatabaseSchema.configurationTable,
        where: 'group_id = ?',
        whereArgs: [SystemGroup.clothes.id],
      );

      expect(deletedCount, 1);

      await expectRejectedWithoutMutation(
        () => disableGroup(SystemGroup.clothes),
        throwsStateError,
      );

      expect(await db.query(DatabaseSchema.configurationTable), hasLength(9));

      await expectForeignKeyIntegrity();
    });

    test('DGT-07 - Reject incomplete unrelated configuration', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      await createPlan(
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await disableGroup(SystemGroup.hair);

      // Remove an unrelated configuration record.
      final deletedCount = await db.delete(
        DatabaseSchema.configurationTable,
        where: 'group_id = ?',
        whereArgs: [SystemGroup.beard.id],
      );

      expect(deletedCount, 1);

      // An Enabled Group cannot be disabled while
      // the complete configuration is invalid.
      await expectRejectedWithoutMutation(
        () => disableGroup(SystemGroup.clothes),
        throwsStateError,
      );

      // An already Disabled Group must not bypass
      // complete configuration validation.
      await expectRejectedWithoutMutation(
        () => disableGroup(SystemGroup.hair),
        throwsStateError,
      );

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(1));

      await expectForeignKeyIntegrity();
    });

    test('DGT-08 - Reject disabling the last enabled group', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final active = await createPlan(
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await disableAllExcept({SystemGroup.clothes});

      expect(await configurationRepository.getEnabledGroups(), [
        SystemGroup.clothes,
      ]);

      expect(await configurationRepository.getDisabledGroups(), hasLength(9));

      await expectRejectedWithoutMutation(
        () => disableGroup(SystemGroup.clothes),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'At least one group must remain enabled.',
          ),
        ),
      );

      final preserved = await planningRepository.requirePlan(
        active.plan.planId,
      );

      expect(preserved.selections.single.objectId, target.objectId);

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.clothes),
        isTrue,
      );

      await expectForeignKeyIntegrity();
    });

    test(
      'DGT-09 - Repeated disable with one enabled group remaining',
      () async {
        await disableAllExcept({SystemGroup.beard});

        final before = await readDatabaseState();

        for (final group in SystemGroup.values) {
          if (group != SystemGroup.beard) {
            await disableGroup(group);
          }
        }

        expect(await readDatabaseState(), before);

        expect(await configurationRepository.getEnabledGroups(), [
          SystemGroup.beard,
        ]);

        expect(await configurationRepository.getDisabledGroups(), hasLength(9));

        await expectForeignKeyIntegrity();
      },
    );

    test('DGT-10 - Disable enable and disable again', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
        imageRef: 'white_sneakers.jpg',
      );

      final before = await readDatabaseState();

      for (var cycle = 0; cycle < 3; cycle++) {
        await disableGroup(SystemGroup.footwear);

        expect(
          await configurationRepository.isGroupEnabled(SystemGroup.footwear),
          isFalse,
        );

        expect(
          (await collectionRepository.requireObject(target.objectId))
              .isAvailable,
          isTrue,
        );

        final disabledState = await readDatabaseState();

        for (final table in [
          DatabaseSchema.collectionTable,
          DatabaseSchema.planTable,
          DatabaseSchema.selectionTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(disabledState[table], before[table]);
        }

        await configurationRepository.enableGroup(SystemGroup.footwear);

        expect(
          await configurationRepository.isGroupEnabled(SystemGroup.footwear),
          isTrue,
        );

        expect(await readDatabaseState(), before);
      }

      await disableGroup(SystemGroup.footwear);

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.footwear),
        isFalse,
      );

      expect(await configurationRepository.getEnabledGroups(), hasLength(9));

      expect(
        await db.query(DatabaseSchema.collectionTable),
        before[DatabaseSchema.collectionTable],
      );

      await expectForeignKeyIntegrity();
    });
  });

  group('Reference lifecycle and data preservation', () {
    test('DGT-11 - Remove today unrated references', () async {
      final sneakers = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      final boots = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Black Boots',
      );

      final active = await createPlan(
        name: 'Today Active Plan',
        selections: [
          PlanSelectionInput(objectId: sneakers.objectId),
          PlanSelectionInput(objectId: boots.objectId),
        ],
      );

      final before = await readDatabaseState();

      await disableGroup(SystemGroup.footwear);

      final after = await readDatabaseState();

      final persisted = await planningRepository.requirePlan(
        active.plan.planId,
      );

      expect(persisted.selections, isEmpty);

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      expect(after[DatabaseSchema.selectionTable], isEmpty);

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.footwear),
        isFalse,
      );

      for (final object in [sneakers, boots]) {
        expect(
          (await collectionRepository.requireObject(object.objectId))
              .isAvailable,
          isTrue,
        );
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-12 - Remove future references across multiple dates', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final planIds = <int>[];

      for (final date in [
        tomorrow,
        '2027-01-02',
        '2027-02-01',
        '2027-12-31',
        '2028-01-01',
      ]) {
        final plan = await createPlan(
          planDate: date,
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        planIds.add(plan.plan.planId);
      }

      final before = await readDatabaseState();

      await disableGroup(SystemGroup.clothes);

      final after = await readDatabaseState();

      for (final planId in planIds) {
        final persisted = await planningRepository.requirePlan(planId);

        expect(persisted.selections, isEmpty);
        expect(persisted.plan.rating, 0);
      }

      expect(after[DatabaseSchema.planTable], hasLength(5));

      expect(after[DatabaseSchema.selectionTable], isEmpty);

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-13 - Preserve all historical rating states', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Historical Sneakers',
      );

      final historicalPlanIds = <int>[];

      // Six past rating states, including unrated history.
      for (var rating = 0; rating <= 5; rating++) {
        final plan = await createPlan(
          planDate: rating < 5 ? yesterday : '2026-12-29',
          rating: rating,
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        historicalPlanIds.add(plan.plan.planId);
      }

      // Five rated Today plans.
      for (var rating = 1; rating <= 5; rating++) {
        final plan = await createPlan(
          rating: rating,
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        historicalPlanIds.add(plan.plan.planId);
      }

      final before = await readDatabaseState();

      await disableGroup(SystemGroup.footwear);

      final after = await readDatabaseState();

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      expect(historicalPlanIds, hasLength(11));

      for (final planId in historicalPlanIds) {
        final persisted = await planningRepository.requirePlan(planId);

        expect(persisted.selections.single.objectId, target.objectId);
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-14 - Mixed lifecycle and multiple group integrity', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final sneakers = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      final boots = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Black Boots',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Style',
      );

      final historicalIds = <int>{};
      final activeIds = <int>{};

      final fixtures = [
        (date: yesterday, rating: 0, historical: true),
        (date: yesterday, rating: 5, historical: true),
        (date: today, rating: 4, historical: true),
        (date: today, rating: 0, historical: false),
        (date: tomorrow, rating: 0, historical: false),
      ];

      for (final fixture in fixtures) {
        final plan = await createPlan(
          planDate: fixture.date,
          rating: fixture.rating,
          selections: [
            PlanSelectionInput(objectId: shirt.objectId),
            PlanSelectionInput(objectId: sneakers.objectId),
            PlanSelectionInput(objectId: boots.objectId),
            PlanSelectionInput(
              objectId: hair.objectId,
              serviceCost: 75000,
              serviceCurrency: 'EUR',
            ),
          ],
        );

        if (fixture.historical) {
          historicalIds.add(plan.plan.planId);
        } else {
          activeIds.add(plan.plan.planId);
        }
      }

      final before = await readDatabaseState();

      await disableGroup(SystemGroup.footwear);

      final after = await readDatabaseState();

      final targetObjectIds = {sneakers.objectId, boots.objectId};

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where(
              (row) =>
                  !(activeIds.contains(row['plan_id']) &&
                      targetObjectIds.contains(row['object_id'])),
            )
            .toList(),
      );

      expect(before[DatabaseSchema.selectionTable], hasLength(20));

      expect(after[DatabaseSchema.selectionTable], hasLength(16));

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable]!
            .map(
              (row) => row['group_id'] == SystemGroup.footwear.id
                  ? <String, Object?>{...row, 'enabled': 0}
                  : row,
            )
            .toList(),
      );

      for (final planId in historicalIds) {
        final persisted = await planningRepository.requirePlan(planId);

        expect(persisted.selections, hasLength(4));
      }

      for (final planId in activeIds) {
        final persisted = await planningRepository.requirePlan(planId);

        expect(
          persisted.selections.map((selection) => selection.objectId),
          unorderedEquals([shirt.objectId, hair.objectId]),
        );

        final preservedHair = persisted.selections.singleWhere(
          (selection) => selection.objectId == hair.objectId,
        );

        expect(preservedHair.serviceCost, 75000);
        expect(preservedHair.serviceCurrency, 'EUR');
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-15 - Preserve historical service costs and currencies', () async {
      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Style',
      );

      final historicalIds = <int>[];

      final costs = [
        (cost: 125000, currency: 'USD'),
        (cost: 0, currency: 'EUR'),
        (cost: null, currency: null),
        (cost: null, currency: 'VND'),
      ];

      for (final entry in costs) {
        final plan = await createPlan(
          planDate: yesterday,
          rating: 5,
          selections: [
            PlanSelectionInput(
              objectId: hair.objectId,
              serviceCost: entry.cost,
              serviceCurrency: entry.currency,
            ),
          ],
        );

        historicalIds.add(plan.plan.planId);
      }

      final active = await createPlan(
        planDate: tomorrow,
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 250000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      final before = await readDatabaseState();

      await disableGroup(SystemGroup.hair);

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != active.plan.planId)
            .toList(),
      );

      for (var index = 0; index < costs.length; index++) {
        final persisted = await planningRepository.requirePlan(
          historicalIds[index],
        );

        final selection = persisted.selections.single;

        expect(selection.objectId, hair.objectId);
        expect(selection.serviceCost, costs[index].cost);
        expect(selection.serviceCurrency, costs[index].currency);
      }

      expect(
        (await planningRepository.requirePlan(active.plan.planId)).selections,
        isEmpty,
      );

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-16 - Preserve empty plans and daily capacity', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final planIds = <int>[];

      for (var index = 0; index < 5; index++) {
        final plan = await createPlan(
          name: 'Plan ${index + 1}',
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        planIds.add(plan.plan.planId);
      }

      final before = await readDatabaseState();

      await disableGroup(SystemGroup.clothes);

      expect(
        await db.query(DatabaseSchema.planTable),
        before[DatabaseSchema.planTable],
      );

      expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

      for (final planId in planIds) {
        expect(
          (await planningRepository.requirePlan(planId)).selections,
          isEmpty,
        );
      }

      await expectRejectedWithoutMutation(
        () async {
          await createPlan(name: 'Sixth Plan');
        },
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Daily plan limit reached for $today.',
          ),
        ),
      );

      await planningRepository.deletePlan(planIds.first);

      final replacement = await createPlan(name: 'Replacement Plan');

      expect(replacement.plan.planId, greaterThan(planIds.last));

      expect(await planningRepository.getPlansForDate(today), hasLength(5));

      expect(
        (await collectionRepository.requireObject(target.objectId)).isAvailable,
        isTrue,
      );

      await expectForeignKeyIntegrity();
    });

    test('DGT-17 - No collection cleanup including ended objects', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Ended Sneakers Fixture',
      );

      final unreferenced = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Unreferenced Ended Boots Fixture',
      );

      final unrelated = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Unrelated Ended Bag Fixture',
      );

      final active = await createPlan(
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      // Deliberately establish abnormal lifecycle fixtures.
      // Production End Object would normally clean these up.
      for (final object in [target, unreferenced, unrelated]) {
        final updatedCount = await db.update(
          DatabaseSchema.collectionTable,
          {'status': 1},
          where: 'object_id = ?',
          whereArgs: [object.objectId],
        );

        expect(updatedCount, 1);
      }

      final before = await readDatabaseState();

      // Disable Group must never attempt Collection deletion.
      await db.execute('''
        CREATE TRIGGER reject_disable_collection_cleanup
        BEFORE DELETE ON ${DatabaseSchema.collectionTable}
        BEGIN
          SELECT RAISE(
            ABORT,
            'Disable Group attempted Collection Cleanup'
          );
        END
      ''');

      try {
        await disableGroup(SystemGroup.footwear);
      } finally {
        await db.execute(
          'DROP TRIGGER IF EXISTS '
          'reject_disable_collection_cleanup',
        );
      }

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable],
      );

      expect(after[DatabaseSchema.collectionTable], hasLength(3));

      expect(after[DatabaseSchema.selectionTable], isEmpty);

      expect(
        (await planningRepository.requirePlan(active.plan.planId)).selections,
        isEmpty,
      );

      for (final object in [target, unreferenced, unrelated]) {
        expect(
          (await collectionRepository.requireObject(object.objectId)).isEnded,
          isTrue,
        );
      }

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test(
      'DGT-18 - Repeated disable does not reconcile abnormal references',
      () async {
        final target = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'White Shirt',
        );

        final active = await createPlan(
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        // Simulate a disabled Group with an abnormal Active
        // Reference, bypassing the production disable API.
        final updatedCount = await db.update(
          DatabaseSchema.configurationTable,
          {'enabled': 0},
          where: 'group_id = ?',
          whereArgs: [SystemGroup.clothes.id],
        );

        expect(updatedCount, 1);

        final before = await readDatabaseState();

        await db.execute('''
        CREATE TRIGGER reject_repeated_disable_detach
        BEFORE DELETE ON ${DatabaseSchema.selectionTable}
        BEGIN
          SELECT RAISE(
            ABORT,
            'Repeated Disable attempted reference removal'
          );
        END
      ''');

        try {
          for (var index = 0; index < 3; index++) {
            await disableGroup(SystemGroup.clothes);
          }

          expect(await readDatabaseState(), before);
        } finally {
          await db.execute(
            'DROP TRIGGER IF EXISTS '
            'reject_repeated_disable_detach',
          );
        }

        final persisted = await planningRepository.requirePlan(
          active.plan.planId,
        );

        expect(persisted.selections.single.objectId, target.objectId);

        expect(
          await configurationRepository.isGroupEnabled(SystemGroup.clothes),
          isFalse,
        );

        await expectForeignKeyIntegrity();
      },
    );

    test('DGT-19 - Explicit reference date and year boundary', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      final previousToday = await createPlan(
        planDate: today,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final nextToday = await createPlan(
        planDate: tomorrow,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final nextFuture = await createPlan(
        planDate: '2027-01-02',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final before = await readDatabaseState();

      // Advance the operation's explicit Reference Date.
      await disableGroup(SystemGroup.footwear, referenceDate: tomorrow);

      final after = await readDatabaseState();

      expect(
        (await planningRepository.requirePlan(previousToday.plan.planId))
            .selections
            .single
            .objectId,
        target.objectId,
      );

      for (final plan in [nextToday, nextFuture]) {
        expect(
          (await planningRepository.requirePlan(plan.plan.planId)).selections,
          isEmpty,
        );
      }

      expect(after[DatabaseSchema.selectionTable], hasLength(1));

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test(
      'DGT-20 - Disabled group collection and planning eligibility',
      () async {
        final target = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'White Sneakers',
        );

        final another = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'Black Boots',
        );

        final historical = await createPlan(
          planDate: yesterday,
          rating: 4,
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        final active = await createPlan(
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        await disableGroup(SystemGroup.footwear);

        // Collection creation is prohibited.
        await expectRejectedWithoutMutation(() async {
          await collectionRepository.createObject(
            group: SystemGroup.footwear,
            name: 'Forbidden New Object',
          );
        }, throwsStateError);

        // Collection update is prohibited.
        await expectRejectedWithoutMutation(() async {
          await collectionRepository.updateObject(
            target.copyWith(name: 'Forbidden Update'),
          );
        }, throwsStateError);

        // New Active and Historical References are prohibited.
        for (final date in [today, yesterday, tomorrow]) {
          await expectRejectedWithoutMutation(() async {
            await createPlan(
              planDate: date,
              selections: [PlanSelectionInput(objectId: target.objectId)],
            );
          }, throwsStateError);
        }

        // A detached Active Reference cannot be restored
        // by submitting a stale Update Request.
        await expectRejectedWithoutMutation(() async {
          await planningRepository.updatePlan(
            plan: active.plan.copyWith(name: 'Forbidden Active Update'),
            referenceDate: today,
            selections: [PlanSelectionInput(objectId: target.objectId)],
          );
        }, throwsStateError);

        // A new disabled-group Object cannot be added
        // to an existing Historical Plan.
        await expectRejectedWithoutMutation(() async {
          await planningRepository.updatePlan(
            plan: historical.plan,
            referenceDate: today,
            selections: [
              PlanSelectionInput(objectId: target.objectId),
              PlanSelectionInput(objectId: another.objectId),
            ],
          );
        }, throwsStateError);

        // Existing Historical References remain eligible
        // for preservation.
        final updated = await planningRepository.updatePlan(
          plan: historical.plan.copyWith(name: 'Updated Historical Plan'),
          referenceDate: today,
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        expect(updated.plan.name, 'Updated Historical Plan');

        expect(updated.selections.single.objectId, target.objectId);

        expect(
          (await collectionRepository.requireObject(target.objectId))
              .isAvailable,
          isTrue,
        );

        expect(
          await collectionRepository.getAvailableObjects(SystemGroup.footwear),
          hasLength(2),
        );

        await expectForeignKeyIntegrity();
      },
    );

    test(
      'DGT-21 - Remove rating and historical reference transition',
      () async {
        final shirt = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'White Shirt',
        );

        final sneakers = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'White Sneakers',
        );

        final original = await createPlan(
          rating: 4,
          selections: [
            PlanSelectionInput(objectId: shirt.objectId),
            PlanSelectionInput(objectId: sneakers.objectId),
          ],
        );

        await disableGroup(SystemGroup.footwear);

        final historical = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(historical.selections, hasLength(2));
        expect(historical.plan.rating, 4);

        final beforeTransition = await readDatabaseState();

        final unrated = await planningRepository.updatePlan(
          plan: historical.plan.copyWith(rating: 0),
          referenceDate: today,
          selections: historical.selections
              .map(
                (selection) => PlanSelectionInput(
                  objectId: selection.objectId,
                  serviceCost: selection.serviceCost,
                  serviceCurrency: selection.serviceCurrency,
                ),
              )
              .toList(),
        );

        expect(unrated.plan.rating, 0);

        expect(unrated.selections.single.objectId, shirt.objectId);

        // The detached Object is Available, not Ended.
        // Targeted Cleanup must therefore preserve it.
        expect(
          (await collectionRepository.requireObject(sneakers.objectId))
              .isAvailable,
          isTrue,
        );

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

        final afterTransition = await readDatabaseState();

        for (final table in [
          DatabaseSchema.collectionTable,
          DatabaseSchema.configurationTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(afterTransition[table], beforeTransition[table]);
        }

        expect(afterTransition[DatabaseSchema.selectionTable], hasLength(1));

        await expectForeignKeyIntegrity();
      },
    );

    test(
      'DGT-22 - Re-enable without automatic selection restoration',
      () async {
        final shirt = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'White Shirt',
        );

        final sneakers = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'White Sneakers',
        );

        final ended = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'Old Sneakers',
        );

        final historical = await createPlan(
          planDate: yesterday,
          rating: 5,
          selections: [PlanSelectionInput(objectId: ended.objectId)],
        );

        await collectionRepository.endObject(
          objectId: ended.objectId,
          referenceDate: today,
        );

        final active = await createPlan(
          selections: [
            PlanSelectionInput(objectId: shirt.objectId),
            PlanSelectionInput(objectId: sneakers.objectId),
          ],
        );

        await disableGroup(SystemGroup.footwear);

        final detached = await planningRepository.requirePlan(
          active.plan.planId,
        );

        expect(detached.selections.single.objectId, shirt.objectId);

        final disabledState = await readDatabaseState();

        await configurationRepository.enableGroup(SystemGroup.footwear);

        final enabledState = await readDatabaseState();

        for (final table in [
          DatabaseSchema.collectionTable,
          DatabaseSchema.planTable,
          DatabaseSchema.selectionTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(enabledState[table], disabledState[table]);
        }

        expect(
          await configurationRepository.isGroupEnabled(SystemGroup.footwear),
          isTrue,
        );

        // No automatic restoration.
        final afterEnable = await planningRepository.requirePlan(
          active.plan.planId,
        );

        expect(afterEnable.selections.single.objectId, shirt.objectId);

        // Available Object may be selected manually again.
        final manuallyRestored = await planningRepository.updatePlan(
          plan: afterEnable.plan,
          referenceDate: today,
          selections: [
            PlanSelectionInput(objectId: shirt.objectId),
            PlanSelectionInput(objectId: sneakers.objectId),
          ],
        );

        expect(manuallyRestored.selections, hasLength(2));

        // Ended Object remains ineligible despite re-enable.
        await expectRejectedWithoutMutation(() async {
          await planningRepository.updatePlan(
            plan: manuallyRestored.plan,
            referenceDate: today,
            selections: [
              PlanSelectionInput(objectId: shirt.objectId),
              PlanSelectionInput(objectId: sneakers.objectId),
              PlanSelectionInput(objectId: ended.objectId),
            ],
          );
        }, throwsStateError);

        // Collection creation and update are allowed again.
        final updatedObject = await collectionRepository.updateObject(
          sneakers.copyWith(name: 'Updated White Sneakers'),
        );

        expect(updatedObject.name, 'Updated White Sneakers');

        final newObject = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'New Boots',
        );

        expect(newObject.objectId, greaterThan(ended.objectId));

        // Disable again removes manually added references.
        await disableGroup(SystemGroup.footwear);

        expect(
          (await planningRepository.requirePlan(active.plan.planId))
              .selections
              .single
              .objectId,
          shirt.objectId,
        );

        expect(
          (await planningRepository.requirePlan(historical.plan.planId))
              .selections
              .single
              .objectId,
          ended.objectId,
        );

        expect(
          (await collectionRepository.requireObject(ended.objectId)).isEnded,
          isTrue,
        );

        expect(
          await collectionRepository.getAvailableObjects(SystemGroup.footwear),
          hasLength(2),
        );

        await expectForeignKeyIntegrity();
      },
    );
  });

  group('Atomic rollback and configuration integrity', () {
    test('DGT-23 - Rollback when configuration update fails', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      await createPlan(
        planDate: yesterday,
        rating: 5,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await createPlan(
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await createPlan(
        planDate: tomorrow,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await expectInjectedFailure(
        triggerName: 'fail_disable_configuration',
        failureMessage: 'DGT23 injected configuration failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_disable_configuration
          BEFORE UPDATE OF enabled
          ON ${DatabaseSchema.configurationTable}
          WHEN OLD.group_id = 'footwear'
          BEGIN
            SELECT RAISE(
              ABORT,
              'DGT23 injected configuration failure'
            );
          END
        ''',
        operation: () => disableGroup(SystemGroup.footwear),
      );

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.footwear),
        isTrue,
      );

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(3));
    });

    test('DGT-24 - Rollback reference removal and retry', () async {
      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Style',
      );

      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final historical = await createPlan(
        planDate: yesterday,
        rating: 5,
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 125000,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      final activeToday = await createPlan(
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 85000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      final activeFuture = await createPlan(
        planDate: tomorrow,
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 95000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      final before = await readDatabaseState();

      await expectInjectedFailure(
        triggerName: 'fail_disable_reference_removal',
        failureMessage: 'DGT24 injected detach failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_disable_reference_removal
          BEFORE DELETE ON ${DatabaseSchema.selectionTable}
          WHEN OLD.plan_id = ${activeFuture.plan.planId}
            AND OLD.object_id = ${hair.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'DGT24 injected detach failure'
            );
          END
        ''',
        operation: () => disableGroup(SystemGroup.hair),
      );

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.hair),
        isTrue,
      );

      expect(await readDatabaseState(), before);

      // Retry without reopening or resetting the database.
      await disableGroup(SystemGroup.hair);

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable]!
            .map(
              (row) => row['group_id'] == SystemGroup.hair.id
                  ? <String, Object?>{...row, 'enabled': 0}
                  : row,
            )
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where(
              (row) =>
                  row['object_id'] != hair.objectId ||
                  row['plan_id'] == historical.plan.planId,
            )
            .toList(),
      );

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      final preserved = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preserved.selections.single.serviceCost, 125000);

      expect(preserved.selections.single.serviceCurrency, 'EUR');

      expect(
        (await planningRepository.requirePlan(activeToday.plan.planId))
            .selections
            .single
            .objectId,
        shirt.objectId,
      );

      expect(
        (await planningRepository.requirePlan(activeFuture.plan.planId))
            .selections,
        isEmpty,
      );

      await expectForeignKeyIntegrity();
    });

    test('DGT-25 - Reject persisted zero-enabled configuration', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      await createPlan(
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      // Deliberately bypass the Repository invariant.
      final updatedCount = await db.update(DatabaseSchema.configurationTable, {
        'enabled': 0,
      });

      expect(updatedCount, SystemGroup.values.length);

      // Even an already Disabled Group must not bypass
      // complete configuration validation.
      for (final group in SystemGroup.values) {
        await expectRejectedWithoutMutation(
          () => disableGroup(group),
          throwsStateError,
        );
      }

      expect(
        await db.query(DatabaseSchema.configurationTable, where: 'enabled = 1'),
        isEmpty,
      );

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(1));

      await expectForeignKeyIntegrity();
    });
  });

  group('Concurrent group configuration operations', () {
    test('DGT-26 - Concurrent repeated disable requests', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      final historical = await createPlan(
        planDate: yesterday,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final active = await createPlan(
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final before = await readDatabaseState();

      // All 20 requests must succeed.
      await Future.wait(
        List.generate(20, (_) => disableGroup(SystemGroup.footwear)),
      );

      final after = await readDatabaseState();

      expect(await configurationRepository.getDisabledGroups(), [
        SystemGroup.footwear,
      ]);

      expect(await configurationRepository.getEnabledGroups(), hasLength(9));

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != active.plan.planId)
            .toList(),
      );

      expect(
        (await planningRepository.requirePlan(historical.plan.planId))
            .selections
            .single
            .objectId,
        target.objectId,
      );

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-27 - Concurrent disable of last two enabled groups', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      final active = await createPlan(
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
        ],
      );

      await disableAllExcept({SystemGroup.clothes, SystemGroup.footwear});

      final before = await readDatabaseState();

      final results = await Future.wait(
        [SystemGroup.clothes, SystemGroup.footwear].map((group) async {
          try {
            await disableGroup(group);

            return (group: group, success: true);
          } on StateError catch (error) {
            expect(error.message, 'At least one group must remain enabled.');

            return (group: group, success: false);
          }
        }),
      );

      expect(results.where((result) => result.success), hasLength(1));

      expect(results.where((result) => !result.success), hasLength(1));

      final retainedGroup = results
          .singleWhere((result) => !result.success)
          .group;

      expect(await configurationRepository.getEnabledGroups(), [retainedGroup]);

      final persisted = await planningRepository.requirePlan(
        active.plan.planId,
      );

      expect(
        persisted.selections.single.objectId,
        retainedGroup == SystemGroup.clothes ? shirt.objectId : shoes.objectId,
      );

      final after = await readDatabaseState();

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-28 - Concurrent disable of all ten groups', () async {
      final objectIds = <SystemGroup, int>{};

      for (final group in SystemGroup.values) {
        final object = await collectionRepository.createObject(
          group: group,
          name: '${group.id} Object',
        );

        objectIds[group] = object.objectId;
      }

      final selections = objectIds.values
          .map((objectId) => PlanSelectionInput(objectId: objectId))
          .toList();

      final historical = await createPlan(
        planDate: yesterday,
        rating: 5,
        selections: selections,
      );

      final active = await createPlan(selections: selections);

      final before = await readDatabaseState();

      final results = await Future.wait(
        SystemGroup.values.map((group) async {
          try {
            await disableGroup(group);

            return (group: group, success: true);
          } on StateError catch (error) {
            expect(error.message, 'At least one group must remain enabled.');

            return (group: group, success: false);
          }
        }),
      );

      expect(results.where((result) => result.success), hasLength(9));

      expect(results.where((result) => !result.success), hasLength(1));

      final retainedGroup = results
          .singleWhere((result) => !result.success)
          .group;

      expect(await configurationRepository.getEnabledGroups(), [retainedGroup]);

      expect(await configurationRepository.getDisabledGroups(), hasLength(9));

      expect(
        (await planningRepository.requirePlan(historical.plan.planId))
            .selections,
        hasLength(10),
      );

      expect(
        (await planningRepository.requirePlan(active.plan.planId))
            .selections
            .single
            .objectId,
        objectIds[retainedGroup],
      );

      final after = await readDatabaseState();

      expect(after[DatabaseSchema.selectionTable], hasLength(11));

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('DGT-29 - Concurrent disable and enable', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      for (final disableFirst in [false, true]) {
        await configurationRepository.enableGroup(SystemGroup.footwear);

        final active = await createPlan(
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        final before = await readDatabaseState();

        await runConcurrentOperations(
          disableFirst: disableFirst,
          disable: () => disableGroup(SystemGroup.footwear),
          other: () =>
              configurationRepository.enableGroup(SystemGroup.footwear),
        );

        final after = await readDatabaseState();

        // Both serial outcomes remove the Active Reference.
        // Enable never restores a detached Selection.
        expect(
          (await planningRepository.requirePlan(active.plan.planId)).selections,
          isEmpty,
        );

        final enabled = await configurationRepository.isGroupEnabled(
          SystemGroup.footwear,
        );

        expect(
          await configurationRepository.getEnabledGroups(),
          hasLength(enabled ? 10 : 9),
        );

        for (final table in [
          DatabaseSchema.collectionTable,
          DatabaseSchema.planTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(after[table], before[table]);
        }

        await expectForeignKeyIntegrity();

        await planningRepository.deletePlan(active.plan.planId);
      }

      // Scenario B: Enable another Group concurrently
      // with disabling the last currently Enabled Group.
      await configurationRepository.enableGroup(SystemGroup.clothes);

      await disableAllExcept({SystemGroup.clothes});

      var disableSucceeded = false;

      await Future.wait([
        () async {
          disableSucceeded = await attemptOperation(
            () => disableGroup(SystemGroup.clothes),
          );
        }(),
        configurationRepository.enableGroup(SystemGroup.footwear),
      ]);

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.footwear),
        isTrue,
      );

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.clothes),
        !disableSucceeded,
      );

      expect(
        await configurationRepository.getEnabledGroups(),
        hasLength(disableSucceeded ? 1 : 2),
      );

      await expectForeignKeyIntegrity();
    });
  });

  group('Concurrent cross-repository operations', () {
    test('DGT-30 - Concurrent disable and create object', () async {
      for (final disableFirst in [false, true]) {
        await configurationRepository.enableGroup(SystemGroup.footwear);

        final before = await readDatabaseState();

        final nextObjectId = int.parse(
          await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
        );

        var created = false;

        await runConcurrentOperations(
          disableFirst: disableFirst,
          disable: () => disableGroup(SystemGroup.footwear),
          other: () async {
            created = await attemptOperation(() async {
              final object = await collectionRepository.createObject(
                group: SystemGroup.footwear,
                name: 'Concurrent Sneakers',
              );

              expect(object.objectId, nextObjectId);
            });
          },
        );

        expect(
          await configurationRepository.isGroupEnabled(SystemGroup.footwear),
          isFalse,
        );

        final persisted = await collectionRepository.getObject(nextObjectId);

        if (created) {
          expect(persisted, isNotNull);
          expect(persisted!.isAvailable, isTrue);
          expect(persisted.group, SystemGroup.footwear);
        } else {
          expect(persisted, isNull);
        }

        expect(
          await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
          '${nextObjectId + (created ? 1 : 0)}',
        );

        final after = await readDatabaseState();

        expect(
          after[DatabaseSchema.collectionTable],
          hasLength(
            before[DatabaseSchema.collectionTable]!.length + (created ? 1 : 0),
          ),
        );

        for (final table in [
          DatabaseSchema.planTable,
          DatabaseSchema.selectionTable,
        ]) {
          expect(after[table], before[table]);
        }

        expect(
          after[DatabaseSchema.metadataTable],
          before[DatabaseSchema.metadataTable]!
              .map(
                (row) => row['key'] == DatabaseSchema.nextObjectIdKey
                    ? <String, Object?>{
                        ...row,
                        'value': '${nextObjectId + (created ? 1 : 0)}',
                      }
                    : row,
              )
              .toList(),
        );

        await expectForeignKeyIntegrity();
      }
    });

    test('DGT-31 - Concurrent disable and update object', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Original Sneakers',
        note: 'Original Note',
        imageRef: 'original.jpg',
        purchaseValue: 125000,
        purchaseCurrency: 'USD',
        purchaseDate: '2026-01-01',
      );

      for (final disableFirst in [false, true]) {
        await configurationRepository.enableGroup(SystemGroup.footwear);

        final original = await collectionRepository.updateObject(target);

        final before = await readDatabaseState();

        var updated = false;

        await runConcurrentOperations(
          disableFirst: disableFirst,
          disable: () => disableGroup(SystemGroup.footwear),
          other: () async {
            updated = await attemptOperation(() async {
              await collectionRepository.updateObject(
                original.copyWith(
                  name: 'Updated Sneakers',
                  note: 'Updated Note',
                  imageRef: 'updated.jpg',
                  purchaseValue: 250000,
                  purchaseCurrency: 'EUR',
                  purchaseDate: '2026-06-01',
                ),
              );
            });
          },
        );

        final persisted = await collectionRepository.requireObject(
          target.objectId,
        );

        expect(persisted.isAvailable, isTrue);
        expect(persisted.group, target.group);
        expect(persisted.createdAt, target.createdAt);

        expect(
          persisted.name,
          updated ? 'Updated Sneakers' : 'Original Sneakers',
        );

        expect(persisted.note, updated ? 'Updated Note' : 'Original Note');

        expect(persisted.imageRef, updated ? 'updated.jpg' : 'original.jpg');

        expect(persisted.purchaseValue, updated ? 250000 : 125000);

        expect(persisted.purchaseCurrency, updated ? 'EUR' : 'USD');

        expect(persisted.purchaseDate, updated ? '2026-06-01' : '2026-01-01');

        expect(
          await configurationRepository.isGroupEnabled(SystemGroup.footwear),
          isFalse,
        );

        final after = await readDatabaseState();

        for (final table in [
          DatabaseSchema.planTable,
          DatabaseSchema.selectionTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(after[table], before[table]);
        }

        await expectRejectedWithoutMutation(() async {
          await collectionRepository.updateObject(
            persisted.copyWith(name: 'Forbidden Update'),
          );
        }, throwsStateError);

        await expectForeignKeyIntegrity();
      }
    });

    test('DGT-32 - Concurrent disable and create plan', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      for (final historical in [false, true]) {
        for (final disableFirst in [false, true]) {
          await configurationRepository.enableGroup(SystemGroup.footwear);

          final before = await readDatabaseState();

          final nextPlanId = int.parse(
            await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
          );

          PlanDetails? created;

          await runConcurrentOperations(
            disableFirst: disableFirst,
            disable: () => disableGroup(SystemGroup.footwear),
            other: () async {
              await attemptOperation(() async {
                created = await createPlan(
                  planDate: historical ? yesterday : tomorrow,
                  selections: [PlanSelectionInput(objectId: target.objectId)],
                );
              });
            },
          );

          final createdPlan = created;

          expect(
            await configurationRepository.isGroupEnabled(SystemGroup.footwear),
            isFalse,
          );

          if (createdPlan == null) {
            expect(await planningRepository.getPlan(nextPlanId), isNull);
          } else {
            expect(createdPlan.plan.planId, nextPlanId);

            final persisted = await planningRepository.requirePlan(nextPlanId);

            if (historical) {
              expect(persisted.selections.single.objectId, target.objectId);
            } else {
              expect(persisted.selections, isEmpty);
            }
          }

          expect(
            await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
            '${nextPlanId + (createdPlan == null ? 0 : 1)}',
          );

          final after = await readDatabaseState();

          expect(
            after[DatabaseSchema.collectionTable],
            before[DatabaseSchema.collectionTable],
          );

          expect(
            after[DatabaseSchema.planTable],
            hasLength(createdPlan == null ? 0 : 1),
          );

          expect(
            after[DatabaseSchema.selectionTable],
            hasLength(createdPlan != null && historical ? 1 : 0),
          );

          if (createdPlan != null) {
            await planningRepository.deletePlan(createdPlan.plan.planId);
          }

          await expectForeignKeyIntegrity();
        }
      }
    });

    test('DGT-33 - Concurrent disable and update plan', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      for (final historical in [false, true]) {
        for (final disableFirst in [false, true]) {
          await configurationRepository.enableGroup(SystemGroup.footwear);

          final original = await createPlan(
            planDate: historical ? yesterday : today,
            name: 'Original Plan',
            selections: [PlanSelectionInput(objectId: shoes.objectId)],
          );

          final before = await readDatabaseState();

          var updated = false;

          await runConcurrentOperations(
            disableFirst: disableFirst,
            disable: () => disableGroup(SystemGroup.footwear),
            other: () async {
              updated = await attemptOperation(() async {
                await planningRepository.updatePlan(
                  plan: original.plan.copyWith(name: 'Updated Plan'),
                  referenceDate: today,
                  selections: [
                    PlanSelectionInput(objectId: shoes.objectId),
                    PlanSelectionInput(objectId: shirt.objectId),
                  ],
                );
              });
            },
          );

          final persisted = await planningRepository.requirePlan(
            original.plan.planId,
          );

          if (historical) {
            // Existing Historical References remain
            // eligible in both execution orders.
            expect(updated, isTrue);

            expect(persisted.plan.name, 'Updated Plan');

            expect(
              persisted.selections.map((selection) => selection.objectId),
              unorderedEquals([shoes.objectId, shirt.objectId]),
            );
          } else if (updated) {
            expect(persisted.plan.name, 'Updated Plan');

            expect(persisted.selections.single.objectId, shirt.objectId);
          } else {
            expect(persisted.plan.name, 'Original Plan');

            expect(persisted.selections, isEmpty);
          }

          final after = await readDatabaseState();

          for (final table in [
            DatabaseSchema.collectionTable,
            DatabaseSchema.metadataTable,
          ]) {
            expect(after[table], before[table]);
          }

          expect(
            await configurationRepository.isGroupEnabled(SystemGroup.footwear),
            isFalse,
          );

          await expectForeignKeyIntegrity();

          await planningRepository.deletePlan(original.plan.planId);
        }
      }
    });

    test('DGT-34 - Concurrent disable and delete plan', () async {
      final available = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Available Sneakers',
      );

      for (final historical in [false, true]) {
        for (final disableFirst in [false, true]) {
          await configurationRepository.enableGroup(SystemGroup.footwear);

          final original = await createPlan(
            planDate: historical ? yesterday : tomorrow,
            selections: [PlanSelectionInput(objectId: available.objectId)],
          );

          final before = await readDatabaseState();

          await runConcurrentOperations(
            disableFirst: disableFirst,
            disable: () => disableGroup(SystemGroup.footwear),
            other: () => planningRepository.deletePlan(original.plan.planId),
          );

          final after = await readDatabaseState();

          expect(
            await planningRepository.getPlan(original.plan.planId),
            isNull,
          );

          expect(after[DatabaseSchema.planTable], isEmpty);

          expect(after[DatabaseSchema.selectionTable], isEmpty);

          expect(
            after[DatabaseSchema.collectionTable],
            before[DatabaseSchema.collectionTable],
          );

          expect(
            after[DatabaseSchema.metadataTable],
            before[DatabaseSchema.metadataTable],
          );

          expect(
            await configurationRepository.isGroupEnabled(SystemGroup.footwear),
            isFalse,
          );

          await expectForeignKeyIntegrity();
        }
      }

      // Scenario B: Delete the last Historical Reference
      // of an Ended Object while disabling its Group.
      for (final disableFirst in [false, true]) {
        await configurationRepository.enableGroup(SystemGroup.footwear);

        final ended = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'Ended Sneakers',
        );

        final historical = await createPlan(
          planDate: yesterday,
          selections: [PlanSelectionInput(objectId: ended.objectId)],
        );

        await collectionRepository.endObject(
          objectId: ended.objectId,
          referenceDate: today,
        );

        final before = await readDatabaseState();

        await runConcurrentOperations(
          disableFirst: disableFirst,
          disable: () => disableGroup(SystemGroup.footwear),
          other: () => planningRepository.deletePlan(historical.plan.planId),
        );

        final after = await readDatabaseState();

        expect(await collectionRepository.getObject(ended.objectId), isNull);

        expect(
          after[DatabaseSchema.collectionTable],
          before[DatabaseSchema.collectionTable]!
              .where((row) => row['object_id'] != ended.objectId)
              .toList(),
        );

        expect(after[DatabaseSchema.planTable], isEmpty);

        expect(after[DatabaseSchema.selectionTable], isEmpty);

        expect(
          after[DatabaseSchema.metadataTable],
          before[DatabaseSchema.metadataTable],
        );

        expect(
          await configurationRepository.isGroupEnabled(SystemGroup.footwear),
          isFalse,
        );

        await expectForeignKeyIntegrity();
      }
    });

    test('DGT-35 - Concurrent disable and end object', () async {
      final unrelated = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      for (final historical in [false, true]) {
        for (final disableFirst in [false, true]) {
          await configurationRepository.enableGroup(SystemGroup.footwear);

          final target = await collectionRepository.createObject(
            group: SystemGroup.footwear,
            name: 'Old Sneakers',
          );

          final sibling = await collectionRepository.createObject(
            group: SystemGroup.footwear,
            name: 'Available Boots',
          );

          final original = await createPlan(
            planDate: historical ? yesterday : tomorrow,
            selections: [
              PlanSelectionInput(objectId: target.objectId),
              PlanSelectionInput(objectId: sibling.objectId),
              PlanSelectionInput(objectId: unrelated.objectId),
            ],
          );

          final before = await readDatabaseState();

          await runConcurrentOperations(
            disableFirst: disableFirst,
            disable: () => disableGroup(SystemGroup.footwear),
            other: () => collectionRepository.endObject(
              objectId: target.objectId,
              referenceDate: today,
            ),
          );

          final persisted = await planningRepository.requirePlan(
            original.plan.planId,
          );

          final persistedTarget = await collectionRepository.getObject(
            target.objectId,
          );

          if (historical) {
            expect(persistedTarget, isNotNull);
            expect(persistedTarget!.isEnded, isTrue);
            expect(persisted.selections, hasLength(3));
          } else {
            expect(persistedTarget, isNull);

            expect(persisted.selections.single.objectId, unrelated.objectId);
          }

          expect(
            (await collectionRepository.requireObject(sibling.objectId))
                .isAvailable,
            isTrue,
          );

          expect(
            await configurationRepository.isGroupEnabled(SystemGroup.footwear),
            isFalse,
          );

          final after = await readDatabaseState();

          expect(
            after[DatabaseSchema.planTable],
            before[DatabaseSchema.planTable],
          );

          expect(
            after[DatabaseSchema.metadataTable],
            before[DatabaseSchema.metadataTable],
          );

          await expectForeignKeyIntegrity();

          await planningRepository.deletePlan(original.plan.planId);

          expect(await collectionRepository.getObject(target.objectId), isNull);

          // Clean up this scenario's sibling through
          // its owning lifecycle operation.
          await collectionRepository.endObject(
            objectId: sibling.objectId,
            referenceDate: today,
          );
        }
      }
    });
  });

  group('Large-scale removal and persistence', () {
    test('DGT-36 - Large-scale reference removal and persistence', () async {
      const targetCount = 1201;

      final targetObjectIds = <int>[];

      for (var index = 0; index < targetCount; index++) {
        final object = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'Footwear ${index + 1}',
        );

        targetObjectIds.add(object.objectId);
      }

      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Style',
      );

      final selections = [
        ...targetObjectIds.map(
          (objectId) => PlanSelectionInput(objectId: objectId),
        ),
        PlanSelectionInput(objectId: shirt.objectId),
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 125000,
          serviceCurrency: 'EUR',
        ),
      ];

      final historical = await createPlan(
        planDate: yesterday,
        rating: 5,
        selections: selections,
      );

      final activeToday = await createPlan(selections: selections);

      final activeFuture = await createPlan(
        planDate: tomorrow,
        selections: selections,
      );

      final before = await readDatabaseState();

      expect(
        before[DatabaseSchema.collectionTable],
        hasLength(targetCount + 2),
      );

      expect(
        before[DatabaseSchema.selectionTable],
        hasLength((targetCount + 2) * 3),
      );

      await disableGroup(SystemGroup.footwear);

      final after = await readDatabaseState();

      final targetIdSet = targetObjectIds.toSet();

      final activePlanIds = {activeToday.plan.planId, activeFuture.plan.planId};

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where(
              (row) =>
                  !(targetIdSet.contains(row['object_id']) &&
                      activePlanIds.contains(row['plan_id'])),
            )
            .toList(),
      );

      expect(after[DatabaseSchema.selectionTable], hasLength(targetCount + 6));

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable]!
            .map(
              (row) => row['group_id'] == SystemGroup.footwear.id
                  ? <String, Object?>{...row, 'enabled': 0}
                  : row,
            )
            .toList(),
      );

      await expectForeignKeyIntegrity();

      // Close and reopen the same persistent database.
      await appDatabase.close();
      await appDatabase.open();

      db = appDatabase.database;

      expect(await readDatabaseState(), after);

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.footwear),
        isFalse,
      );

      expect(
        await collectionRepository.getAvailableObjects(SystemGroup.footwear),
        hasLength(targetCount),
      );

      final persistedHistorical = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(persistedHistorical.selections, hasLength(targetCount + 2));

      for (final plan in [activeToday, activeFuture]) {
        final persisted = await planningRepository.requirePlan(
          plan.plan.planId,
        );

        expect(
          persisted.selections.map((selection) => selection.objectId),
          unorderedEquals([shirt.objectId, hair.objectId]),
        );

        final serviceSelection = persisted.selections.singleWhere(
          (selection) => selection.objectId == hair.objectId,
        );

        expect(serviceSelection.serviceCost, 125000);
        expect(serviceSelection.serviceCurrency, 'EUR');
      }

      // Re-enable after reopen must not restore references.
      await configurationRepository.enableGroup(SystemGroup.footwear);

      final enabledState = await readDatabaseState();

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(enabledState[table], after[table]);
      }

      final nextObjectId = int.parse(
        await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
      );

      final nextPlanId = int.parse(
        await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
      );

      final newObject = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'New Footwear After Reopen',
      );

      expect(newObject.objectId, nextObjectId);

      final newPlan = await createPlan(
        planDate: tomorrow,
        selections: [PlanSelectionInput(objectId: newObject.objectId)],
      );

      expect(newPlan.plan.planId, nextPlanId);

      expect(newPlan.selections.single.objectId, newObject.objectId);

      await expectForeignKeyIntegrity();
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
