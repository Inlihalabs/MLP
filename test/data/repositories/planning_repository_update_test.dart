import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/collection_repository.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/data/repositories/planning_repository.dart';
import 'package:my_look_planner/models/daily_plan.dart';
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
      'mlp_planning_update_test_',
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

  List<PlanSelectionInput> selectionInputsOf(PlanDetails details) {
    return details.selections
        .map(
          (selection) => PlanSelectionInput(
            objectId: selection.objectId,
            serviceCost: selection.serviceCost,
            serviceCurrency: selection.serviceCurrency,
          ),
        )
        .toList(growable: false);
  }

  Future<PlanDetails> updatePlan(
    DailyPlan plan, {
    String referenceDate = today,
    List<PlanSelectionInput> selections = const [],
  }) {
    return planningRepository.updatePlan(
      plan: plan,
      referenceDate: referenceDate,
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
    Future<PlanDetails> Function() operation,
    Matcher matcher,
  ) async {
    final before = await readDatabaseState();

    await expectLater(operation(), matcher);

    expect(await readDatabaseState(), before);
  }

  Future<void> expectForeignKeyIntegrity() async {
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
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

  Future<void> expectInjectedFailure({
    required String triggerSql,
    required String triggerName,
    required String failureMessage,
    required Future<PlanDetails> Function() operation,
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

  group('Basic update, validation and capacity', () {
    test('PUT-01 - Update plan name and preserve identity', () async {
      final original = await createPlan(note: 'Original note');

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final updated = await updatePlan(
        original.plan.copyWith(name: 'Updated Plan'),
      );

      expect(updated.plan.name, 'Updated Plan');

      expect(updated.plan.planId, original.plan.planId);

      expect(updated.plan.createdAt, original.plan.createdAt);

      expect(updated.plan.planDate, original.plan.planDate);

      expect(updated.plan.note, 'Original note');
      expect(updated.plan.rating, 0);
      expect(updated.selections, isEmpty);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.name, 'Updated Plan');

      expect(persisted.plan.createdAt, original.plan.createdAt);

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );
    });

    test('PUT-02 - Update and clear optional note', () async {
      final original = await createPlan(note: 'Original note');

      final updated = await updatePlan(
        original.plan.copyWith(note: 'Updated note'),
      );

      expect(updated.plan.note, 'Updated note');

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.note, 'Updated note');

      final cleared = await updatePlan(persisted.plan.copyWith(note: null));

      expect(cleared.plan.note, isNull);

      final rows = await db.query(
        DatabaseSchema.planTable,
        where: 'plan_id = ?',
        whereArgs: [original.plan.planId],
      );

      expect(rows.single['note'], isNull);
    });

    test('PUT-03 - Move plan to another calendar date', () async {
      final original = await createPlan();

      final updated = await updatePlan(
        original.plan.copyWith(planDate: tomorrow),
      );

      expect(updated.plan.planDate, tomorrow);

      expect(updated.plan.planId, original.plan.planId);

      expect(updated.plan.createdAt, original.plan.createdAt);

      expect(await planningRepository.getPlansForDate(today), isEmpty);

      final tomorrowPlans = await planningRepository.getPlansForDate(tomorrow);

      expect(tomorrowPlans.length, 1);

      expect(tomorrowPlans.single.plan.planId, original.plan.planId);
    });

    test('PUT-04 - Update plan rating', () async {
      final original = await createPlan();

      final rated = await updatePlan(original.plan.copyWith(rating: 4));

      expect(rated.plan.rating, 4);
      expect(rated.plan.isRated, isTrue);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 4);

      final rerated = await updatePlan(persisted.plan.copyWith(rating: 5));

      expect(rerated.plan.rating, 5);

      final finalDetails = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(finalDetails.plan.rating, 5);
    });

    test('PUT-05 - Replace complete selection set', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Sneakers',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Styling',
      );

      final original = await createPlan(
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
        ],
      );

      final updated = await updatePlan(
        original.plan.copyWith(name: 'Updated Outfit'),
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 125000,
            serviceCurrency: 'USD',
          ),
          PlanSelectionInput(objectId: shirt.objectId),
        ],
      );

      expect(updated.selections.length, 2);

      expect(updated.selections.map((selection) => selection.objectId), [
        shirt.objectId,
        hair.objectId,
      ]);

      final hairSelection = updated.selections.last;

      expect(hairSelection.serviceCost, 125000);
      expect(hairSelection.serviceCurrency, 'USD');

      expect(hairSelection.planId, original.plan.planId);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.selections.map((selection) => selection.objectId), [
        shirt.objectId,
        hair.objectId,
      ]);

      expect(persisted.selections.last.serviceCost, 125000);

      expect(persisted.selections.last.serviceCurrency, 'USD');

      // Removed available objects must not be deleted.
      expect(await collectionRepository.getObject(shoes.objectId), isNotNull);

      await expectForeignKeyIntegrity();
    });

    test('PUT-06 - Update to an empty plan', () async {
      final object = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        selections: [PlanSelectionInput(objectId: object.objectId)],
      );

      final updated = await updatePlan(original.plan, selections: []);

      expect(updated.selections, isEmpty);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.selections, isEmpty);

      expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

      expect(await collectionRepository.getObject(object.objectId), isNotNull);

      expect(await db.query(DatabaseSchema.planTable), hasLength(1));

      await expectForeignKeyIntegrity();
    });

    test('PUT-07 - Reject missing plan without creating one', () async {
      await createPlan();

      const missingPlan = DailyPlan(
        planId: 999,
        planDate: today,
        name: 'Missing Plan',
        createdAt: 1,
      );

      await expectRejectedWithoutMutation(
        () => updatePlan(missingPlan),
        throwsStateError,
      );
    });

    test('PUT-08 - Reject invalid plan IDs', () async {
      await createPlan();

      for (final invalidId in [0, -1]) {
        final invalidPlan = DailyPlan(
          planId: invalidId,
          planDate: today,
          name: 'Invalid Plan',
          createdAt: 1,
        );

        await expectRejectedWithoutMutation(
          () => updatePlan(invalidPlan),
          throwsArgumentError,
        );
      }
    });

    test('PUT-09 - Reject modified creation timestamp', () async {
      final original = await createPlan(note: 'Original note');

      final invalidPlan = DailyPlan(
        planId: original.plan.planId,
        planDate: original.plan.planDate,
        name: 'Modified Plan',
        note: original.plan.note,
        rating: original.plan.rating,
        createdAt: original.plan.createdAt + 1,
      );

      await expectRejectedWithoutMutation(
        () => updatePlan(invalidPlan),
        throwsStateError,
      );
    });

    test('PUT-10 - Reject invalid name and note', () async {
      final original = await createPlan();

      final invalidNames = ['', '   ', List<String>.filled(41, 'a').join()];

      for (final invalidName in invalidNames) {
        await expectRejectedWithoutMutation(
          () => updatePlan(original.plan.copyWith(name: invalidName)),
          throwsArgumentError,
        );
      }

      final invalidNote = List<String>.filled(321, 'a').join();

      await expectRejectedWithoutMutation(
        () => updatePlan(original.plan.copyWith(note: invalidNote)),
        throwsArgumentError,
      );
    });

    test('PUT-11 - Reject invalid calendar dates', () async {
      final original = await createPlan();

      const invalidDates = ['', '2026-02-30', '2026-13-01', '2026-12-1'];

      for (final invalidDate in invalidDates) {
        await expectRejectedWithoutMutation(
          () => updatePlan(original.plan.copyWith(planDate: invalidDate)),
          throwsArgumentError,
        );

        await expectRejectedWithoutMutation(
          () => updatePlan(original.plan, referenceDate: invalidDate),
          throwsArgumentError,
        );
      }
    });

    test('PUT-12 - Reject invalid ratings and rated future plans', () async {
      final original = await createPlan();

      for (final invalidRating in [-1, 6]) {
        await expectRejectedWithoutMutation(
          () => updatePlan(original.plan.copyWith(rating: invalidRating)),
          throwsArgumentError,
        );
      }

      for (var rating = 1; rating <= 5; rating++) {
        await expectRejectedWithoutMutation(
          () => updatePlan(
            original.plan.copyWith(planDate: tomorrow, rating: rating),
          ),
          throwsArgumentError,
        );
      }

      final validFuturePlan = await updatePlan(
        original.plan.copyWith(planDate: tomorrow, rating: 0),
      );

      expect(validFuturePlan.plan.planDate, tomorrow);
      expect(validFuturePlan.plan.rating, 0);
    });

    test('PUT-13 - Allow same-date update at full capacity', () async {
      final plans = <PlanDetails>[];

      for (var index = 1; index <= 5; index++) {
        plans.add(await createPlan(name: 'Plan $index'));
      }

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final target = plans[2];

      final updated = await updatePlan(
        target.plan.copyWith(
          name: 'Updated Plan 3',
          note: 'Updated at full capacity',
        ),
      );

      expect(updated.plan.name, 'Updated Plan 3');

      final persistedPlans = await planningRepository.getPlansForDate(today);

      expect(persistedPlans.length, 5);

      final persistedTarget = persistedPlans.singleWhere(
        (details) => details.plan.planId == target.plan.planId,
      );

      expect(persistedTarget.plan.name, 'Updated Plan 3');

      expect(persistedTarget.plan.note, 'Updated at full capacity');

      for (final original in plans) {
        if (original.plan.planId == target.plan.planId) {
          continue;
        }

        final unchanged = persistedPlans.singleWhere(
          (details) => details.plan.planId == original.plan.planId,
        );

        expect(unchanged.plan.name, original.plan.name);

        expect(unchanged.plan.createdAt, original.plan.createdAt);
      }

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );
    });

    test('PUT-14 - Reject moving a plan to a full date', () async {
      final object = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        planDate: yesterday,
        name: 'Source Plan',
        rating: 4,
        selections: [PlanSelectionInput(objectId: object.objectId)],
      );

      for (var index = 1; index <= 5; index++) {
        await createPlan(planDate: today, name: 'Target Plan $index');
      }

      await expectRejectedWithoutMutation(
        () => updatePlan(
          original.plan.copyWith(planDate: today, name: 'Moved Plan'),
          selections: selectionInputsOf(original),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Daily plan limit reached'),
          ),
        ),
      );

      expect(await planningRepository.getPlansForDate(today), hasLength(5));

      final sourcePlans = await planningRepository.getPlansForDate(yesterday);

      expect(sourcePlans.length, 1);

      expect(sourcePlans.single.plan.name, 'Source Plan');

      expect(sourcePlans.single.selections.single.objectId, object.objectId);

      await expectForeignKeyIntegrity();
    });
  });

  group('Selection eligibility and historical preservation', () {
    test('PUT-15 - Accept existing and new available selections', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Sneakers',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'New Bag',
      );

      final original = await createPlan(
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      final beforeObjects = await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id ASC',
      );

      final updated = await updatePlan(
        original.plan,
        selections: [
          PlanSelectionInput(objectId: bag.objectId),
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
        ],
      );

      final expectedIds = [shirt.objectId, shoes.objectId, bag.objectId];

      expect(
        updated.selections.map((selection) => selection.objectId),
        expectedIds,
      );

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(
        persisted.selections.map((selection) => selection.objectId),
        expectedIds,
      );

      expect(
        await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        ),
        beforeObjects,
      );

      await expectForeignKeyIntegrity();
    });

    test('PUT-16 - Reject missing collection object', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      await expectRejectedWithoutMutation(
        () => updatePlan(
          original.plan.copyWith(name: 'Invalid Update'),
          selections: [
            PlanSelectionInput(objectId: shirt.objectId),
            const PlanSelectionInput(objectId: 999),
          ],
        ),
        throwsStateError,
      );

      await expectForeignKeyIntegrity();
    });

    test('PUT-17 - Reject duplicate selections', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'New Bag',
      );

      final original = await createPlan(
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      // Duplicate existing selection.
      await expectRejectedWithoutMutation(
        () => updatePlan(
          original.plan,
          selections: [
            PlanSelectionInput(objectId: shirt.objectId),
            PlanSelectionInput(objectId: shirt.objectId),
          ],
        ),
        throwsArgumentError,
      );

      // Duplicate new selection.
      await expectRejectedWithoutMutation(
        () => updatePlan(
          original.plan,
          selections: [
            PlanSelectionInput(objectId: bag.objectId),
            PlanSelectionInput(objectId: bag.objectId),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('PUT-18 - Reject invalid selection IDs', () async {
      final original = await createPlan();

      for (final invalidId in [0, -1]) {
        await expectRejectedWithoutMutation(
          () => updatePlan(
            original.plan,
            selections: [PlanSelectionInput(objectId: invalidId)],
          ),
          throwsArgumentError,
        );
      }
    });

    test('PUT-19 - Reject invalid service monetary fields', () async {
      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Styling',
      );

      final original = await createPlan(
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 50000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      final invalidInputs = [
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: -1,
          serviceCurrency: 'USD',
        ),
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: DatabaseSchema.maxMonetaryValue + 1,
          serviceCurrency: 'USD',
        ),
        PlanSelectionInput(objectId: hair.objectId, serviceCost: 1000),
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 1000,
          serviceCurrency: '',
        ),
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 1000,
          serviceCurrency: '   ',
        ),
        PlanSelectionInput(
          objectId: hair.objectId,
          serviceCost: 1000,
          serviceCurrency: List<String>.filled(13, 'a').join(),
        ),
        PlanSelectionInput(objectId: hair.objectId, serviceCurrency: ''),
      ];

      for (final invalidInput in invalidInputs) {
        await expectRejectedWithoutMutation(
          () => updatePlan(original.plan, selections: [invalidInput]),
          throwsArgumentError,
        );
      }
    });

    test('PUT-20 - Reject service fields on item selections', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'New Bag',
      );

      final original = await createPlan(
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      // Existing item and new item must follow the same rule.
      for (final objectId in [shirt.objectId, bag.objectId]) {
        final invalidInputs = [
          PlanSelectionInput(
            objectId: objectId,
            serviceCost: 1000,
            serviceCurrency: 'USD',
          ),
          PlanSelectionInput(
            objectId: objectId,
            serviceCost: 0,
            serviceCurrency: 'USD',
          ),
          PlanSelectionInput(objectId: objectId, serviceCurrency: 'USD'),
        ];

        for (final invalidInput in invalidInputs) {
          await expectRejectedWithoutMutation(
            () => updatePlan(original.plan, selections: [invalidInput]),
            throwsArgumentError,
          );
        }
      }
    });

    test('PUT-21 - Update and clear style service fields', () async {
      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Styling',
      );

      final original = await createPlan(
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 50000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      final updated = await updatePlan(
        original.plan,
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 125000,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      expect(updated.selections.single.serviceCost, 125000);
      expect(updated.selections.single.serviceCurrency, 'EUR');

      final zeroCost = await updatePlan(
        updated.plan,
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 0,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      expect(zeroCost.selections.single.serviceCost, 0);
      expect(zeroCost.selections.single.serviceCurrency, 'EUR');

      // Currency without a monetary value is permitted.
      final currencyOnly = await updatePlan(
        zeroCost.plan,
        selections: [
          PlanSelectionInput(objectId: hair.objectId, serviceCurrency: 'VND'),
        ],
      );

      expect(currencyOnly.selections.single.serviceCost, isNull);
      expect(currencyOnly.selections.single.serviceCurrency, 'VND');

      final cleared = await updatePlan(
        currencyOnly.plan,
        selections: [PlanSelectionInput(objectId: hair.objectId)],
      );

      expect(cleared.selections.single.serviceCost, isNull);
      expect(cleared.selections.single.serviceCurrency, isNull);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.selections.single.objectId, hair.objectId);
      expect(persisted.selections.single.serviceCost, isNull);
      expect(persisted.selections.single.serviceCurrency, isNull);

      await expectForeignKeyIntegrity();
    });

    test('PUT-22 - Reject new ended selection', () async {
      final endedObject = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Old Shirt',
      );

      // Keep the ended object referenced by another historical plan.
      final historical = await createPlan(
        planDate: yesterday,
        selections: [PlanSelectionInput(objectId: endedObject.objectId)],
      );

      final target = await createPlan();

      await markObjectEnded(endedObject.objectId);

      // Resulting active plan.
      await expectRejectedWithoutMutation(
        () => updatePlan(
          target.plan,
          selections: [PlanSelectionInput(objectId: endedObject.objectId)],
        ),
        throwsStateError,
      );

      // Resulting historical plan.
      await expectRejectedWithoutMutation(
        () => updatePlan(
          target.plan.copyWith(rating: 4),
          selections: [PlanSelectionInput(objectId: endedObject.objectId)],
        ),
        throwsStateError,
      );

      final preserved = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preserved.selections.single.objectId, endedObject.objectId);

      await expectForeignKeyIntegrity();
    });

    test('PUT-23 - Reject new disabled group selection', () async {
      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Travel Bag',
      );

      final historical = await createPlan(
        planDate: yesterday,
        selections: [PlanSelectionInput(objectId: bag.objectId)],
      );

      final target = await createPlan();

      await markGroupDisabled(SystemGroup.bags);

      // Resulting active plan.
      await expectRejectedWithoutMutation(
        () => updatePlan(
          target.plan,
          selections: [PlanSelectionInput(objectId: bag.objectId)],
        ),
        throwsStateError,
      );

      // Resulting historical plan.
      await expectRejectedWithoutMutation(
        () => updatePlan(
          target.plan.copyWith(rating: 5),
          selections: [PlanSelectionInput(objectId: bag.objectId)],
        ),
        throwsStateError,
      );

      final preserved = await planningRepository.requirePlan(
        historical.plan.planId,
      );

      expect(preserved.selections.single.objectId, bag.objectId);

      await expectForeignKeyIntegrity();
    });

    test('PUT-24 - Preserve existing ended historical selection', () async {
      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final original = await createPlan(
        planDate: yesterday,
        rating: 0,
        selections: [PlanSelectionInput(objectId: shoes.objectId)],
      );

      await markObjectEnded(shoes.objectId);

      final beforeObjects = await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id ASC',
      );

      final updated = await updatePlan(
        original.plan.copyWith(
          name: 'Updated Historical Plan',
          note: 'Preserve ended selection',
        ),
        selections: selectionInputsOf(original),
      );

      expect(updated.plan.name, 'Updated Historical Plan');
      expect(updated.plan.rating, 0);

      expect(updated.selections.single.objectId, shoes.objectId);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.selections.single.objectId, shoes.objectId);

      final preservedObject = await collectionRepository.requireObject(
        shoes.objectId,
      );

      expect(preservedObject.isEnded, isTrue);

      expect(
        await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        ),
        beforeObjects,
      );

      await expectForeignKeyIntegrity();
    });

    test('PUT-25 - Preserve existing disabled historical selection', () async {
      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Travel Bag',
      );

      final original = await createPlan(
        rating: 3,
        selections: [PlanSelectionInput(objectId: bag.objectId)],
      );

      await markGroupDisabled(SystemGroup.bags);

      final beforeConfigurations = await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      );

      final updated = await updatePlan(
        original.plan.copyWith(name: 'Updated Rated Plan', rating: 5),
        selections: selectionInputsOf(original),
      );

      expect(updated.plan.rating, 5);
      expect(updated.selections.single.objectId, bag.objectId);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 5);
      expect(persisted.selections.single.objectId, bag.objectId);

      final preservedObject = await collectionRepository.requireObject(
        bag.objectId,
      );

      expect(preservedObject.isAvailable, isTrue);

      expect(
        await db.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id ASC',
        ),
        beforeConfigurations,
      );

      await expectForeignKeyIntegrity();
    });

    test('PUT-26 - Preserve ended and disabled historical selection', () async {
      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Previous Hair Style',
      );

      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        rating: 4,
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 75000,
            serviceCurrency: 'USD',
          ),
          PlanSelectionInput(objectId: shirt.objectId),
        ],
      );

      await markObjectEnded(hair.objectId);
      await markGroupDisabled(SystemGroup.hair);

      final beforeObjects = await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id ASC',
      );

      final beforeConfigurations = await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      );

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final updated = await updatePlan(
        original.plan.copyWith(name: 'Updated Historical Style', rating: 5),
        selections: selectionInputsOf(original),
      );

      expect(updated.selections.length, 2);

      final preservedHair = updated.selections.singleWhere(
        (selection) => selection.objectId == hair.objectId,
      );

      expect(preservedHair.serviceCost, 75000);
      expect(preservedHair.serviceCurrency, 'USD');

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 5);
      expect(persisted.selections.length, 2);

      final persistedHair = persisted.selections.singleWhere(
        (selection) => selection.objectId == hair.objectId,
      );

      expect(persistedHair.serviceCost, 75000);
      expect(persistedHair.serviceCurrency, 'USD');

      expect(
        await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        ),
        beforeObjects,
      );

      expect(
        await db.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id ASC',
        ),
        beforeConfigurations,
      );

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });
  });

  group('Rating transitions, re-rating and targeted cleanup', () {
    test('PUT-27 - Rate today active plan', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      expect(original.plan.rating, 0);
      expect(original.plan.isRated, isFalse);

      final rated = await updatePlan(
        original.plan.copyWith(rating: 4),
        selections: selectionInputsOf(original),
      );

      expect(rated.plan.rating, 4);
      expect(rated.plan.isRated, isTrue);
      expect(rated.selections.single.objectId, shirt.objectId);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 4);
      expect(persisted.selections.single.objectId, shirt.objectId);

      await expectForeignKeyIntegrity();
    });

    test('PUT-28 - Remove rating and preserve available selections', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Styling',
      );

      final original = await createPlan(
        rating: 5,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 50000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      final beforeObjects = await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id ASC',
      );

      final unrated = await updatePlan(
        original.plan.copyWith(rating: 0),
        selections: selectionInputsOf(original),
      );

      expect(unrated.plan.rating, 0);
      expect(unrated.plan.isRated, isFalse);
      expect(unrated.selections.length, 2);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 0);

      expect(persisted.selections.map((selection) => selection.objectId), [
        shirt.objectId,
        hair.objectId,
      ]);

      final hairSelection = persisted.selections.singleWhere(
        (selection) => selection.objectId == hair.objectId,
      );

      expect(hairSelection.serviceCost, 50000);
      expect(hairSelection.serviceCurrency, 'USD');

      expect(
        await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        ),
        beforeObjects,
      );

      await expectForeignKeyIntegrity();
    });

    test(
      'PUT-29 - Remove rating and clean up unreferenced ended object',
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

        final beforeMetadata = await db.query(
          DatabaseSchema.metadataTable,
          orderBy: 'key ASC',
        );

        final unrated = await updatePlan(
          original.plan.copyWith(rating: 0),
          selections: selectionInputsOf(original),
        );

        expect(unrated.plan.rating, 0);
        expect(unrated.selections, isEmpty);

        expect(await collectionRepository.getObject(shoes.objectId), isNull);

        final persisted = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(persisted.plan.rating, 0);
        expect(persisted.selections, isEmpty);

        // The empty plan must remain.
        expect(await db.query(DatabaseSchema.planTable), hasLength(1));

        expect(await db.query(DatabaseSchema.selectionTable), isEmpty);

        expect(
          await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
          beforeMetadata,
        );

        await expectForeignKeyIntegrity();
      },
    );

    test('PUT-30 - Preserve ended object referenced elsewhere', () async {
      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final otherHistorical = await createPlan(
        planDate: yesterday,
        selections: [PlanSelectionInput(objectId: shoes.objectId)],
      );

      final original = await createPlan(
        rating: 4,
        selections: [PlanSelectionInput(objectId: shoes.objectId)],
      );

      await markObjectEnded(shoes.objectId);

      final unrated = await updatePlan(
        original.plan.copyWith(rating: 0),
        selections: selectionInputsOf(original),
      );

      expect(unrated.plan.rating, 0);
      expect(unrated.selections, isEmpty);

      final preservedObject = await collectionRepository.requireObject(
        shoes.objectId,
      );

      expect(preservedObject.isEnded, isTrue);

      final preservedPlan = await planningRepository.requirePlan(
        otherHistorical.plan.planId,
      );

      expect(preservedPlan.selections.single.objectId, shoes.objectId);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.selections, isEmpty);

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(1));

      await expectForeignKeyIntegrity();
    });

    test(
      'PUT-31 - Remove rating and detach disabled group selection',
      () async {
        final bag = await collectionRepository.createObject(
          group: SystemGroup.bags,
          name: 'Travel Bag',
        );

        final original = await createPlan(
          rating: 3,
          selections: [PlanSelectionInput(objectId: bag.objectId)],
        );

        await markGroupDisabled(SystemGroup.bags);

        final beforeObjects = await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        );

        final beforeConfigurations = await db.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id ASC',
        );

        final unrated = await updatePlan(
          original.plan.copyWith(rating: 0),
          selections: selectionInputsOf(original),
        );

        expect(unrated.plan.rating, 0);
        expect(unrated.selections, isEmpty);

        final preservedObject = await collectionRepository.requireObject(
          bag.objectId,
        );

        expect(preservedObject.isAvailable, isTrue);

        expect(
          await db.query(
            DatabaseSchema.collectionTable,
            orderBy: 'object_id ASC',
          ),
          beforeObjects,
        );

        expect(
          await db.query(
            DatabaseSchema.configurationTable,
            orderBy: 'group_id ASC',
          ),
          beforeConfigurations,
        );

        final persisted = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(persisted.plan.rating, 0);
        expect(persisted.selections, isEmpty);

        await expectForeignKeyIntegrity();
      },
    );

    test('PUT-32 - Remove rating with mixed selection states', () async {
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
        name: 'Travel Bag',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Previous Hair Style',
      );

      final original = await createPlan(
        rating: 5,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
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
      await markObjectEnded(hair.objectId);

      await markGroupDisabled(SystemGroup.bags);
      await markGroupDisabled(SystemGroup.hair);

      final beforeConfigurations = await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      );

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final unrated = await updatePlan(
        original.plan.copyWith(rating: 0),
        selections: selectionInputsOf(original),
      );

      expect(unrated.plan.rating, 0);
      expect(unrated.selections.length, 1);
      expect(unrated.selections.single.objectId, shirt.objectId);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      expect(await collectionRepository.getObject(hair.objectId), isNull);

      final preservedShirt = await collectionRepository.requireObject(
        shirt.objectId,
      );

      final preservedBag = await collectionRepository.requireObject(
        bag.objectId,
      );

      expect(preservedShirt.isAvailable, isTrue);
      expect(preservedBag.isAvailable, isTrue);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 0);
      expect(persisted.selections.single.objectId, shirt.objectId);

      expect(await db.query(DatabaseSchema.collectionTable), hasLength(2));

      expect(
        await db.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id ASC',
        ),
        beforeConfigurations,
      );

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });

    test('PUT-33 - Re-rating after ended object was deleted', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final original = await createPlan(
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
        ],
      );

      await markObjectEnded(shoes.objectId);

      // Step 1: Remove rating.
      final unrated = await updatePlan(
        original.plan.copyWith(rating: 0),
        selections: selectionInputsOf(original),
      );

      expect(unrated.plan.rating, 0);
      expect(unrated.selections.single.objectId, shirt.objectId);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      // Step 2: Reject stale selection input.
      await expectRejectedWithoutMutation(
        () => updatePlan(
          unrated.plan.copyWith(rating: 5),
          selections: selectionInputsOf(original),
        ),
        throwsStateError,
      );

      // Step 3: Re-rate using current persisted selections.
      final current = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(current.plan.rating, 0);

      final rerated = await updatePlan(
        current.plan.copyWith(rating: 5),
        selections: selectionInputsOf(current),
      );

      expect(rerated.plan.rating, 5);
      expect(rerated.selections.length, 1);
      expect(rerated.selections.single.objectId, shirt.objectId);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 5);
      expect(persisted.selections.single.objectId, shirt.objectId);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      await expectForeignKeyIntegrity();
    });

    test('PUT-34 - Re-rating while ended object still exists', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final otherHistorical = await createPlan(
        planDate: yesterday,
        rating: 3,
        selections: [PlanSelectionInput(objectId: shoes.objectId)],
      );

      final original = await createPlan(
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
        ],
      );

      await markObjectEnded(shoes.objectId);

      // Step 1: Remove rating.
      final unrated = await updatePlan(
        original.plan.copyWith(rating: 0),
        selections: selectionInputsOf(original),
      );

      expect(unrated.plan.rating, 0);
      expect(unrated.selections.single.objectId, shirt.objectId);

      final preservedObject = await collectionRepository.requireObject(
        shoes.objectId,
      );

      expect(preservedObject.isEnded, isTrue);

      // Step 2: Reject stale selection input even though
      // the ended object still exists in the collection.
      await expectRejectedWithoutMutation(
        () => updatePlan(
          unrated.plan.copyWith(rating: 5),
          selections: selectionInputsOf(original),
        ),
        throwsStateError,
      );

      // Step 3: Re-rate using current persisted selections.
      final current = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(current.plan.rating, 0);

      final rerated = await updatePlan(
        current.plan.copyWith(rating: 5),
        selections: selectionInputsOf(current),
      );

      expect(rerated.plan.rating, 5);
      expect(rerated.selections.length, 1);
      expect(rerated.selections.single.objectId, shirt.objectId);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 5);
      expect(persisted.selections.single.objectId, shirt.objectId);

      final preservedPlan = await planningRepository.requirePlan(
        otherHistorical.plan.planId,
      );

      expect(preservedPlan.plan.rating, 3);
      expect(preservedPlan.selections.single.objectId, shoes.objectId);

      final finalObject = await collectionRepository.requireObject(
        shoes.objectId,
      );

      expect(finalObject.isEnded, isTrue);

      await expectForeignKeyIntegrity();
    });

    test(
      'PUT-35 - Remove rating from past plan and preserve references',
      () async {
        final shoes = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'Old Sneakers',
        );

        final bag = await collectionRepository.createObject(
          group: SystemGroup.bags,
          name: 'Travel Bag',
        );

        final original = await createPlan(
          planDate: yesterday,
          rating: 4,
          selections: [
            PlanSelectionInput(objectId: shoes.objectId),
            PlanSelectionInput(objectId: bag.objectId),
          ],
        );

        await markObjectEnded(shoes.objectId);
        await markGroupDisabled(SystemGroup.bags);

        final beforeObjects = await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        );

        final unrated = await updatePlan(
          original.plan.copyWith(rating: 0),
          selections: selectionInputsOf(original),
        );

        expect(unrated.plan.planDate, yesterday);
        expect(unrated.plan.rating, 0);

        expect(unrated.selections.map((selection) => selection.objectId), [
          shoes.objectId,
          bag.objectId,
        ]);

        final persisted = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(persisted.plan.rating, 0);

        expect(persisted.selections.map((selection) => selection.objectId), [
          shoes.objectId,
          bag.objectId,
        ]);

        expect(
          await db.query(
            DatabaseSchema.collectionTable,
            orderBy: 'object_id ASC',
          ),
          beforeObjects,
        );

        await expectForeignKeyIntegrity();
      },
    );

    test('PUT-36 - Move historical plan to future and detach unavailable selections', () async {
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
        name: 'Travel Bag',
      );

      final original = await createPlan(
        planDate: yesterday,
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(objectId: bag.objectId),
        ],
      );

      await markObjectEnded(shoes.objectId);
      await markGroupDisabled(SystemGroup.bags);

      // A future plan cannot retain a non-zero rating.
      await expectRejectedWithoutMutation(
        () => updatePlan(
          original.plan.copyWith(planDate: tomorrow),
          selections: selectionInputsOf(original),
        ),
        throwsArgumentError,
      );

      final moved = await updatePlan(
        original.plan.copyWith(planDate: tomorrow, rating: 0),
        selections: selectionInputsOf(original),
      );

      expect(moved.plan.planDate, tomorrow);
      expect(moved.plan.rating, 0);
      expect(moved.plan.planId, original.plan.planId);
      expect(moved.plan.createdAt, original.plan.createdAt);

      expect(moved.selections.single.objectId, shirt.objectId);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      final preservedBag = await collectionRepository.requireObject(
        bag.objectId,
      );

      expect(preservedBag.isAvailable, isTrue);

      expect(await planningRepository.getPlansForDate(yesterday), isEmpty);

      final futurePlans = await planningRepository.getPlansForDate(tomorrow);

      expect(futurePlans.length, 1);
      expect(futurePlans.single.plan.rating, 0);
      expect(futurePlans.single.selections.single.objectId, shirt.objectId);

      await expectForeignKeyIntegrity();
    });

    test('PUT-37 - Explicitly remove ended historical selection', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final original = await createPlan(
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
        ],
      );

      await markObjectEnded(shoes.objectId);

      // Historical preservation is permission to retain
      // an existing reference, not mandatory retention.
      final updated = await updatePlan(
        original.plan.copyWith(name: 'Edited Historical Plan'),
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      expect(updated.plan.rating, 4);
      expect(updated.selections.length, 1);
      expect(updated.selections.single.objectId, shirt.objectId);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 4);
      expect(persisted.selections.single.objectId, shirt.objectId);

      await expectForeignKeyIntegrity();
    });

    test('PUT-38 - Verify targeted cleanup scope', () async {
      final removedEnded = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Removed Ended Object',
      );

      final retainedEnded = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Retained Ended Object',
      );

      final unrelatedEnded = await collectionRepository.createObject(
        group: SystemGroup.accessories,
        name: 'Unrelated Ended Object',
      );

      final removedAvailable = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Removed Available Object',
      );

      final original = await createPlan(
        rating: 5,
        selections: [
          PlanSelectionInput(objectId: removedEnded.objectId),
          PlanSelectionInput(objectId: retainedEnded.objectId),
          PlanSelectionInput(objectId: removedAvailable.objectId),
        ],
      );

      await markObjectEnded(removedEnded.objectId);
      await markObjectEnded(retainedEnded.objectId);

      // Deliberately seed an unrelated unreferenced ended
      // object to distinguish targeted from global cleanup.
      await markObjectEnded(unrelatedEnded.objectId);

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final updated = await updatePlan(
        original.plan,
        selections: [PlanSelectionInput(objectId: retainedEnded.objectId)],
      );

      expect(updated.plan.rating, 5);
      expect(updated.selections.single.objectId, retainedEnded.objectId);

      // Removed and unreferenced ended object is deleted.
      expect(
        await collectionRepository.getObject(removedEnded.objectId),
        isNull,
      );

      // Retained historical reference protects the object.
      final retained = await collectionRepository.requireObject(
        retainedEnded.objectId,
      );

      expect(retained.isEnded, isTrue);

      // Unrelated ended object is outside candidate scope.
      final unrelated = await collectionRepository.requireObject(
        unrelatedEnded.objectId,
      );

      expect(unrelated.isEnded, isTrue);

      // Removed available object must never be deleted.
      final available = await collectionRepository.requireObject(
        removedAvailable.objectId,
      );

      expect(available.isAvailable, isTrue);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.selections.single.objectId, retainedEnded.objectId);

      expect(await db.query(DatabaseSchema.collectionTable), hasLength(3));

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(1));

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });
  });

  group('Atomic rollback, concurrency and data integrity', () {
    test('PUT-39 - Rollback when daily plan update fails', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'New Bag',
      );

      final original = await createPlan(
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      await expectInjectedFailure(
        triggerName: 'fail_plan_update',
        failureMessage: 'PUT39 injected update failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_plan_update
          BEFORE UPDATE ON ${DatabaseSchema.planTable}
          WHEN OLD.plan_id = ${original.plan.planId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'PUT39 injected update failure'
            );
          END
        ''',
        operation: () => updatePlan(
          original.plan.copyWith(name: 'Failed Update', rating: 4),
          selections: [PlanSelectionInput(objectId: bag.objectId)],
        ),
      );

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.name, original.plan.name);
      expect(persisted.plan.rating, 0);
      expect(persisted.selections.single.objectId, shirt.objectId);
    });

    test('PUT-40 - Rollback when selection delete fails', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final original = await createPlan(
        note: 'Original note',
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      await expectInjectedFailure(
        triggerName: 'fail_selection_delete',
        failureMessage: 'PUT40 injected delete failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_selection_delete
          BEFORE DELETE ON ${DatabaseSchema.selectionTable}
          WHEN OLD.plan_id = ${original.plan.planId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'PUT40 injected delete failure'
            );
          END
        ''',
        operation: () => updatePlan(
          original.plan.copyWith(
            name: 'Failed Update',
            note: 'Failed note',
            rating: 5,
          ),
          selections: [],
        ),
      );

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.name, original.plan.name);
      expect(persisted.plan.note, 'Original note');
      expect(persisted.plan.rating, 0);
      expect(persisted.selections.single.objectId, shirt.objectId);
    });

    test('PUT-41 - Rollback when selection insert fails', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'New Bag',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Styling',
      );

      final original = await createPlan(
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      // Fail on the second resulting selection.
      await expectInjectedFailure(
        triggerName: 'fail_selection_insert',
        failureMessage: 'PUT41 injected insert failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_selection_insert
          BEFORE INSERT ON ${DatabaseSchema.selectionTable}
          WHEN NEW.plan_id = ${original.plan.planId}
            AND NEW.object_id = ${hair.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'PUT41 injected insert failure'
            );
          END
        ''',
        operation: () => updatePlan(
          original.plan.copyWith(name: 'Failed Replacement', rating: 4),
          selections: [
            PlanSelectionInput(objectId: bag.objectId),
            PlanSelectionInput(
              objectId: hair.objectId,
              serviceCost: 50000,
              serviceCurrency: 'USD',
            ),
          ],
        ),
      );

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.name, original.plan.name);
      expect(persisted.plan.rating, 0);
      expect(persisted.selections.length, 1);
      expect(persisted.selections.single.objectId, shirt.objectId);
    });

    test('PUT-42 - Rollback when collection cleanup fails', () async {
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

      await expectInjectedFailure(
        triggerName: 'fail_collection_cleanup',
        failureMessage: 'PUT42 injected cleanup failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_collection_cleanup
          BEFORE DELETE ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = ${shoes.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'PUT42 injected cleanup failure'
            );
          END
        ''',
        operation: () => updatePlan(
          original.plan.copyWith(name: 'Failed Remove Rating', rating: 0),
          selections: selectionInputsOf(original),
        ),
      );

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.name, original.plan.name);
      expect(persisted.plan.rating, 4);

      expect(persisted.selections.map((selection) => selection.objectId), [
        shoes.objectId,
        shirt.objectId,
      ]);

      final preservedObject = await collectionRepository.requireObject(
        shoes.objectId,
      );

      expect(preservedObject.isEnded, isTrue);
    });

    test('PUT-43 - Retry successfully after transaction failure', () async {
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

      final requestedPlan = original.plan.copyWith(
        name: 'Retried Update',
        rating: 0,
      );

      final requestedSelections = selectionInputsOf(original);

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      await expectInjectedFailure(
        triggerName: 'fail_retry_cleanup',
        failureMessage: 'PUT43 injected retry failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_retry_cleanup
          BEFORE DELETE ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = ${shoes.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'PUT43 injected retry failure'
            );
          END
        ''',
        operation: () =>
            updatePlan(requestedPlan, selections: requestedSelections),
      );

      // The failure trigger has been removed.
      final retried = await updatePlan(
        requestedPlan,
        selections: requestedSelections,
      );

      expect(retried.plan.name, 'Retried Update');
      expect(retried.plan.rating, 0);
      expect(retried.selections.single.objectId, shirt.objectId);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.name, 'Retried Update');
      expect(persisted.plan.rating, 0);
      expect(persisted.selections.single.objectId, shirt.objectId);

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });

    test('PUT-44 - Concurrent updates targeting the same plan', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'New Bag',
      );

      final original = await createPlan();

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final results = await Future.wait(
        List.generate(20, (index) {
          final objectId = index.isEven ? shirt.objectId : bag.objectId;

          return updatePlan(
            original.plan.copyWith(
              name: 'Concurrent Update $index',
              note: 'Note $index',
              rating: index % 6,
            ),
            selections: [PlanSelectionInput(objectId: objectId)],
          );
        }),
      );

      expect(results.length, 20);

      for (var index = 0; index < results.length; index++) {
        final result = results[index];

        expect(result.plan.name, 'Concurrent Update $index');
        expect(result.plan.note, 'Note $index');
        expect(result.plan.rating, index % 6);
        expect(result.plan.planId, original.plan.planId);
        expect(result.plan.createdAt, original.plan.createdAt);

        expect(
          result.selections.single.objectId,
          index.isEven ? shirt.objectId : bag.objectId,
        );
      }

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      // Do not assume a specific transaction execution order.
      final winningIndex = int.parse(persisted.plan.name.split(' ').last);

      expect(winningIndex, inInclusiveRange(0, 19));
      expect(persisted.plan.note, 'Note $winningIndex');
      expect(persisted.plan.rating, winningIndex % 6);

      expect(
        persisted.selections.single.objectId,
        winningIndex.isEven ? shirt.objectId : bag.objectId,
      );

      expect(await db.query(DatabaseSchema.planTable), hasLength(1));

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(1));

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });

    test('PUT-45 - Concurrent plan moves competing for capacity', () async {
      final sourcePlans = <PlanDetails>[];

      for (var index = 1; index <= 5; index++) {
        sourcePlans.add(
          await createPlan(planDate: yesterday, name: 'Source Plan $index'),
        );
      }

      // Leave exactly one available slot on the target date.
      for (var index = 1; index <= 4; index++) {
        await createPlan(planDate: today, name: 'Target Plan $index');
      }

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      final results = await Future.wait(
        sourcePlans.map((source) async {
          try {
            await updatePlan(
              source.plan.copyWith(planDate: today),
              selections: selectionInputsOf(source),
            );

            return true;
          } on StateError catch (error) {
            expect(error.message, contains('Daily plan limit reached'));

            return false;
          }
        }),
      );

      expect(results.where((success) => success), hasLength(1));

      expect(results.where((success) => !success), hasLength(4));

      expect(await planningRepository.getPlansForDate(today), hasLength(5));

      expect(await planningRepository.getPlansForDate(yesterday), hasLength(4));

      for (var index = 0; index < sourcePlans.length; index++) {
        final source = sourcePlans[index];

        final persisted = await planningRepository.requirePlan(
          source.plan.planId,
        );

        expect(persisted.plan.planDate, results[index] ? today : yesterday);

        expect(persisted.plan.name, source.plan.name);
        expect(persisted.plan.createdAt, source.plan.createdAt);
      }

      expect(await db.query(DatabaseSchema.planTable), hasLength(9));

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });

    test(
      'PUT-46 - Preserve input snapshot during asynchronous update',
      () async {
        final shirt = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'White Shirt',
        );

        final bag = await collectionRepository.createObject(
          group: SystemGroup.bags,
          name: 'New Bag',
        );

        final original = await createPlan();

        final mutableInputs = <PlanSelectionInput>[
          PlanSelectionInput(objectId: shirt.objectId),
        ];

        final pendingUpdate = updatePlan(
          original.plan.copyWith(name: 'Snapshot Update'),
          selections: mutableInputs,
        );

        // Mutate the caller-owned list immediately after
        // starting the asynchronous operation.
        mutableInputs
          ..clear()
          ..add(PlanSelectionInput(objectId: bag.objectId))
          ..add(const PlanSelectionInput(objectId: -1));

        final updated = await pendingUpdate;

        expect(updated.plan.name, 'Snapshot Update');
        expect(updated.selections.length, 1);
        expect(updated.selections.single.objectId, shirt.objectId);

        final persisted = await planningRepository.requirePlan(
          original.plan.planId,
        );

        expect(persisted.selections.single.objectId, shirt.objectId);

        expect(() => updated.selections.clear(), throwsUnsupportedError);

        await expectForeignKeyIntegrity();
      },
    );

    test('PUT-47 - Multi-batch selection resolution and cleanup', () async {
      const objectCount = 1201;

      // Seed a large collection efficiently while maintaining
      // the production persistent ID counter.
      await db.transaction((txn) async {
        final batch = txn.batch();

        for (var id = 1; id <= objectCount; id++) {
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
          {'value': '${objectCount + 1}'},
          where: 'key = ?',
          whereArgs: [DatabaseSchema.nextObjectIdKey],
        );

        expect(updatedCount, 1);
      });

      final allInputs = List.generate(
        objectCount,
        (index) => PlanSelectionInput(objectId: index + 1),
      );

      final original = await createPlan(rating: 4, selections: allInputs);

      expect(original.selections.length, objectCount);

      // Keep object 500 referenced by another historical plan.
      final otherHistorical = await createPlan(
        planDate: yesterday,
        selections: [const PlanSelectionInput(objectId: 500)],
      );

      // Keep object 1001 available. All others become ended.
      final endedCount = await db.update(
        DatabaseSchema.collectionTable,
        {'status': 1},
        where: 'object_id != ?',
        whereArgs: [1001],
      );

      expect(endedCount, 1200);

      final beforeMetadata = await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      );

      // Resolve 1201 selections across three query batches.
      // Remove 1200 ended references across three cleanup batches.
      final updated = await updatePlan(
        original.plan.copyWith(rating: 0),
        selections: selectionInputsOf(original),
      );

      expect(updated.plan.rating, 0);
      expect(updated.selections.length, 1);
      expect(updated.selections.single.objectId, 1001);

      final remainingObjects = await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id ASC',
      );

      expect(remainingObjects.length, 2);

      expect(remainingObjects.map((row) => row['object_id']), [500, 1001]);

      expect(remainingObjects.first['status'], 1);
      expect(remainingObjects.last['status'], 0);

      final preservedPlan = await planningRepository.requirePlan(
        otherHistorical.plan.planId,
      );

      expect(preservedPlan.selections.single.objectId, 500);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.rating, 0);
      expect(persisted.selections.single.objectId, 1001);

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(2));

      expect(
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
        beforeMetadata,
      );

      await expectForeignKeyIntegrity();
    });

    test('PUT-48 - Verify persistence after database reopen', () async {
      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Styling',
      );

      final original = await createPlan(
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 50000,
            serviceCurrency: 'USD',
          ),
        ],
      );

      await markObjectEnded(shoes.objectId);

      final updated = await updatePlan(
        original.plan.copyWith(
          name: 'Persisted Update',
          note: 'Updated before reopen',
          planDate: tomorrow,
          rating: 0,
        ),
        selections: [
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 125000,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      expect(updated.selections.length, 1);
      expect(updated.selections.single.objectId, hair.objectId);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      final beforeReopen = await readDatabaseState();

      await appDatabase.close();
      await appDatabase.open();

      db = appDatabase.database;

      expect(await readDatabaseState(), beforeReopen);

      final persisted = await planningRepository.requirePlan(
        original.plan.planId,
      );

      expect(persisted.plan.name, 'Persisted Update');
      expect(persisted.plan.note, 'Updated before reopen');
      expect(persisted.plan.planDate, tomorrow);
      expect(persisted.plan.rating, 0);
      expect(persisted.plan.planId, original.plan.planId);
      expect(persisted.plan.createdAt, original.plan.createdAt);

      expect(persisted.selections.length, 1);

      final selection = persisted.selections.single;

      expect(selection.objectId, hair.objectId);
      expect(selection.serviceCost, 125000);
      expect(selection.serviceCurrency, 'EUR');

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      expect(await collectionRepository.getObject(hair.objectId), isNotNull);

      await expectForeignKeyIntegrity();
    });
  });
}
