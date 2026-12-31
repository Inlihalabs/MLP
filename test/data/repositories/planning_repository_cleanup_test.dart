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
  const today = '2026-12-31';
  const cutoff = '2023-12-31';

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
      'mlp_history_cleanup_test_',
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

  Future<void> cleanup({
    String cutoffDate = cutoff,
    String referenceDate = today,
  }) {
    return planningRepository.cleanupExpiredHistory(
      cutoffDate: cutoffDate,
      referenceDate: referenceDate,
    );
  }

  Future<PlanDetails> createPlan({
    required String planDate,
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

  Future<void> markObjectEnded(int objectId) async {
    final updatedCount = await db.update(
      DatabaseSchema.collectionTable,
      {'status': 1},
      where: 'object_id = ? AND status = 0',
      whereArgs: [objectId],
    );

    expect(updatedCount, 1);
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
    required bool cleanupFirst,
    required Future<void> Function() cleanupOperation,
    required Future<void> Function() other,
  }) async {
    await Future.wait([
      if (cleanupFirst) ...[
        cleanupOperation(),
        other(),
      ] else ...[
        other(),
        cleanupOperation(),
      ],
    ]);
  }

  group('Retention boundary and input validation', () {
    test('HCT-01 - Empty database cleanup', () async {
      final before = await readDatabaseState();

      expect(before[DatabaseSchema.collectionTable], isEmpty);

      expect(before[DatabaseSchema.planTable], isEmpty);

      expect(before[DatabaseSchema.selectionTable], isEmpty);

      expect(await configurationRepository.getEnabledGroups(), hasLength(10));

      await cleanup();

      expect(await readDatabaseState(), before);

      expect(
        await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
        '1',
      );

      expect(
        await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
        '1',
      );

      await expectForeignKeyIntegrity();
    });

    test('HCT-02 - Reject invalid cutoff dates', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      await createPlan(
        planDate: '2023-12-30',
        rating: 5,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      const invalidDates = [
        '',
        ' ',
        '2023-2-01',
        '2023-02-1',
        '2023-02-29',
        '2023-04-31',
        '2023-00-10',
        '2023-13-01',
        '2023-12-00',
        '0000-01-01',
        '10000-01-01',
        '2023-12-31T00:00:00',
        '2023-12-31 ',
        ' 2023-12-31',
      ];

      for (final invalidDate in invalidDates) {
        await expectRejectedWithoutMutation(
          () => cleanup(cutoffDate: invalidDate),
          throwsArgumentError,
        );
      }

      await expectForeignKeyIntegrity();
    });

    test('HCT-03 - Reject invalid reference dates', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Historical Hair Style',
      );

      await createPlan(
        planDate: '2023-12-30',
        rating: 4,
        selections: [
          PlanSelectionInput(
            objectId: target.objectId,
            serviceCost: 125000,
            serviceCurrency: 'USD',
          ),
        ],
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
        '10000-01-01',
        '2026-12-31T00:00:00',
        '2026-12-31 ',
      ];

      for (final invalidDate in invalidDates) {
        await expectRejectedWithoutMutation(
          () => cleanup(referenceDate: invalidDate),
          throwsArgumentError,
        );
      }

      await expectForeignKeyIntegrity();
    });

    test('HCT-04 - Reject cutoff exceeding reference date', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      await createPlan(
        planDate: today,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await createPlan(
        planDate: '2027-01-01',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      for (final invalidCutoff in ['2027-01-01', '2027-12-31', '9999-12-31']) {
        await expectRejectedWithoutMutation(
          () => cleanup(cutoffDate: invalidCutoff),
          throwsA(
            isA<ArgumentError>()
                .having((error) => error.name, 'name', 'cutoffDate')
                .having(
                  (error) => error.message,
                  'message',
                  'Cutoff date must not exceed reference date.',
                ),
          ),
        );
      }

      await expectForeignKeyIntegrity();
    });

    test('HCT-05 - Strict cutoff boundary', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final expiredIds = <int>{};
      final retainedIds = <int>{};

      final fixtures = [
        (date: '2020-01-01', expired: true),
        (date: '2023-12-29', expired: true),
        (date: '2023-12-30', expired: true),
        (date: cutoff, expired: false),
        (date: '2024-01-01', expired: false),
        (date: today, expired: false),
        (date: '2027-01-01', expired: false),
      ];

      for (final fixture in fixtures) {
        final plan = await createPlan(
          planDate: fixture.date,
          name: 'Plan ${fixture.date}',
          note: 'Preserve retained plan attributes',
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        if (fixture.expired) {
          expiredIds.add(plan.plan.planId);
        } else {
          retainedIds.add(plan.plan.planId);
        }
      }

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      for (final planId in expiredIds) {
        expect(await planningRepository.getPlan(planId), isNull);
      }

      for (final planId in retainedIds) {
        final persisted = await planningRepository.requirePlan(planId);

        expect(persisted.selections.single.objectId, target.objectId);
      }

      expect(
        after[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where((row) => retainedIds.contains(row['plan_id']))
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => retainedIds.contains(row['plan_id']))
            .toList(),
      );

      expect(after[DatabaseSchema.planTable], hasLength(4));

      expect(after[DatabaseSchema.selectionTable], hasLength(4));

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('HCT-06 - Cutoff equals reference date', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'White Sneakers',
      );

      final past = await createPlan(
        planDate: '2026-12-30',
        rating: 5,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final activeToday = await createPlan(
        planDate: today,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final ratedToday = await createPlan(
        planDate: today,
        rating: 4,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final future = await createPlan(
        planDate: '2027-01-01',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final before = await readDatabaseState();

      await cleanup(cutoffDate: today, referenceDate: today);

      final after = await readDatabaseState();

      expect(await planningRepository.getPlan(past.plan.planId), isNull);

      for (final plan in [activeToday, ratedToday, future]) {
        final persisted = await planningRepository.requirePlan(
          plan.plan.planId,
        );

        expect(persisted.plan.rating, plan.plan.rating);

        expect(persisted.selections.single.objectId, target.objectId);
      }

      expect(
        after[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where((row) => row['plan_id'] != past.plan.planId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != past.plan.planId)
            .toList(),
      );

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('HCT-07 - Expiration independent of rating', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Historical Shirt',
      );

      final expiredIds = <int>{};
      final retainedIds = <int>{};

      for (var rating = 0; rating <= 5; rating++) {
        final expired = await createPlan(
          planDate: rating < 5 ? '2023-12-30' : '2023-12-29',
          rating: rating,
          selections: rating.isEven
              ? [PlanSelectionInput(objectId: target.objectId)]
              : const [],
        );

        expiredIds.add(expired.plan.planId);

        final retained = await createPlan(
          planDate: rating < 5 ? cutoff : '2024-01-01',
          rating: rating,
          selections: rating.isEven
              ? [PlanSelectionInput(objectId: target.objectId)]
              : const [],
        );

        retainedIds.add(retained.plan.planId);
      }

      final before = await readDatabaseState();

      expect(before[DatabaseSchema.planTable], hasLength(12));

      await cleanup();

      final after = await readDatabaseState();

      for (final planId in expiredIds) {
        expect(await planningRepository.getPlan(planId), isNull);
      }

      expect(
        after[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where((row) => retainedIds.contains(row['plan_id']))
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => retainedIds.contains(row['plan_id']))
            .toList(),
      );

      expect(
        after[DatabaseSchema.planTable]!.map((row) => row['rating']),
        unorderedEquals([0, 1, 2, 3, 4, 5]),
      );

      expect(after[DatabaseSchema.planTable], hasLength(6));

      expect(after[DatabaseSchema.selectionTable], hasLength(3));

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('HCT-08 - Expiration independent of created at and plan ID', () async {
      // The retained Plan deliberately receives
      // the lower ID and older creation timestamp.
      final retained = await createPlan(
        planDate: cutoff,
        name: 'Retained Older Record',
      );

      final expired = await createPlan(
        planDate: '2023-12-30',
        name: 'Expired Newer Record',
      );

      final oldTimestamp = DateTime.utc(2020, 1, 1).millisecondsSinceEpoch;

      final newTimestamp = DateTime.utc(2026, 12, 31).millisecondsSinceEpoch;

      expect(
        await db.update(
          DatabaseSchema.planTable,
          {'created_at': oldTimestamp},
          where: 'plan_id = ?',
          whereArgs: [retained.plan.planId],
        ),
        1,
      );

      expect(
        await db.update(
          DatabaseSchema.planTable,
          {'created_at': newTimestamp},
          where: 'plan_id = ?',
          whereArgs: [expired.plan.planId],
        ),
        1,
      );

      expect(retained.plan.planId, lessThan(expired.plan.planId));

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      expect(await planningRepository.getPlan(expired.plan.planId), isNull);

      final persisted = await planningRepository.requirePlan(
        retained.plan.planId,
      );

      expect(persisted.plan.createdAt, oldTimestamp);

      expect(
        after[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where((row) => row['plan_id'] == retained.plan.planId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      await expectForeignKeyIntegrity();
    });

    test('HCT-09 - Leap year and calendar boundaries', () async {
      final fixtures = [
        '2023-12-31',
        '2024-01-01',
        '2024-02-28',
        '2024-02-29',
        '2024-03-01',
        '2024-12-31',
        '2025-01-01',
      ];

      for (final date in fixtures) {
        await createPlan(planDate: date, name: 'Plan $date');
      }

      final before = await readDatabaseState();

      // A valid leap-day cutoff must be accepted.
      await cleanup(cutoffDate: '2024-02-29', referenceDate: '2027-02-28');

      final afterLeapDay = await readDatabaseState();

      expect(
        afterLeapDay[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where(
              (row) =>
                  (row['plan_date'] as String).compareTo('2024-02-29') >= 0,
            )
            .toList(),
      );

      expect(
        await planningRepository.getPlansForDate('2024-02-29'),
        hasLength(1),
      );

      await cleanup(cutoffDate: '2024-03-01', referenceDate: '2027-03-01');

      expect(await planningRepository.getPlansForDate('2024-02-29'), isEmpty);

      expect(
        await planningRepository.getPlansForDate('2024-03-01'),
        hasLength(1),
      );

      await cleanup(cutoffDate: '2025-01-01', referenceDate: '2028-01-01');

      final afterYearBoundary = await readDatabaseState();

      expect(
        afterYearBoundary[DatabaseSchema.planTable]!.single['plan_date'],
        '2025-01-01',
      );

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(afterYearBoundary[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test(
      'HCT-10 - Explicit cutoff independent of retention duration',
      () async {
        final fixtures = [
          '2019-12-31',
          '2020-01-01',
          '2023-12-30',
          '2023-12-31',
          '2026-12-29',
          '2026-12-30',
          today,
          '2027-01-01',
        ];

        for (final date in fixtures) {
          await createPlan(planDate: date, name: 'Plan $date');
        }

        final before = await readDatabaseState();

        // Minimum supported date: no Plan is expired.
        await cleanup(cutoffDate: '0001-01-01');

        expect(await readDatabaseState(), before);

        // A cutoff older than the normal three-year
        // retention window must be accepted.
        await cleanup(cutoffDate: '2020-01-01');

        final afterLongRetention = await readDatabaseState();

        expect(
          afterLongRetention[DatabaseSchema.planTable]!.map(
            (row) => row['plan_date'],
          ),
          fixtures.skip(1).toList(),
        );

        // A cutoff newer than the normal three-year
        // retention window must also be accepted.
        await cleanup(cutoffDate: '2026-12-30');

        final afterShortRetention = await readDatabaseState();

        expect(
          afterShortRetention[DatabaseSchema.planTable]!.map(
            (row) => row['plan_date'],
          ),
          ['2026-12-30', today, '2027-01-01'],
        );

        expect(
          afterShortRetention[DatabaseSchema.planTable],
          before[DatabaseSchema.planTable]!
              .where(
                (row) =>
                    (row['plan_date'] as String).compareTo('2026-12-30') >= 0,
              )
              .toList(),
        );

        for (final table in [
          DatabaseSchema.collectionTable,
          DatabaseSchema.configurationTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(afterShortRetention[table], before[table]);
        }

        await expectForeignKeyIntegrity();
      },
    );
  });

  group('Collection object cleanup eligibility', () {
    test('HCT-11 - Preserve unreferenced available objects', () async {
      for (final group in SystemGroup.values) {
        await collectionRepository.createObject(
          group: group,
          name: '${group.id} Object',
          note: 'Unreferenced available object',
          imageRef: '${group.id}.jpg',
        );
      }

      final before = await readDatabaseState();

      expect(before[DatabaseSchema.collectionTable], hasLength(10));

      expect(before[DatabaseSchema.selectionTable], isEmpty);

      await cleanup();

      expect(await readDatabaseState(), before);

      await expectForeignKeyIntegrity();
    });

    test(
      'HCT-12 - Preserve available objects losing expired references',
      () async {
        final shirt = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'White Shirt',
          note: 'Still available',
          imageRef: 'white_shirt.jpg',
          purchaseValue: 125000,
          purchaseCurrency: 'USD',
          purchaseDate: '2020-01-01',
        );

        final hair = await collectionRepository.createObject(
          group: SystemGroup.hair,
          name: 'Hair Style',
        );

        final expired = await createPlan(
          planDate: '2023-12-30',
          rating: 5,
          selections: [
            PlanSelectionInput(objectId: shirt.objectId),
            PlanSelectionInput(
              objectId: hair.objectId,
              serviceCost: 85000,
              serviceCurrency: 'EUR',
            ),
          ],
        );

        final before = await readDatabaseState();

        await cleanup();

        final after = await readDatabaseState();

        expect(await planningRepository.getPlan(expired.plan.planId), isNull);

        expect(after[DatabaseSchema.selectionTable], isEmpty);

        expect(
          after[DatabaseSchema.collectionTable],
          before[DatabaseSchema.collectionTable],
        );

        for (final objectId in [shirt.objectId, hair.objectId]) {
          final persisted = await collectionRepository.requireObject(objectId);

          expect(persisted.isAvailable, isTrue);
        }

        for (final table in [
          DatabaseSchema.configurationTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(after[table], before[table]);
        }

        await expectForeignKeyIntegrity();
      },
    );

    test(
      'HCT-13 - Delete ended objects losing their last references',
      () async {
        final shoes = await collectionRepository.createObject(
          group: SystemGroup.footwear,
          name: 'Old Sneakers',
          imageRef: 'old_sneakers.jpg',
        );

        final hair = await collectionRepository.createObject(
          group: SystemGroup.hair,
          name: 'Old Hair Style',
        );

        final selections = [
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 95000,
            serviceCurrency: 'USD',
          ),
        ];

        await createPlan(
          planDate: '2023-12-29',
          rating: 5,
          selections: selections,
        );

        await createPlan(planDate: '2023-12-30', selections: selections);

        for (final objectId in [shoes.objectId, hair.objectId]) {
          await collectionRepository.endObject(
            objectId: objectId,
            referenceDate: today,
          );

          expect(
            (await collectionRepository.requireObject(objectId)).isEnded,
            isTrue,
          );
        }

        final before = await readDatabaseState();

        expect(before[DatabaseSchema.collectionTable], hasLength(2));

        expect(before[DatabaseSchema.selectionTable], hasLength(4));

        await cleanup();

        final after = await readDatabaseState();

        for (final table in [
          DatabaseSchema.collectionTable,
          DatabaseSchema.planTable,
          DatabaseSchema.selectionTable,
        ]) {
          expect(after[table], isEmpty);
        }

        for (final table in [
          DatabaseSchema.configurationTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(after[table], before[table]);
        }

        await expectForeignKeyIntegrity();
      },
    );

    test('HCT-14 - Preserve ended objects with retained references', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
        imageRef: 'old_sneakers.jpg',
        purchaseValue: 250000,
        purchaseCurrency: 'EUR',
        purchaseDate: '2021-01-01',
      );

      final expired = await createPlan(
        planDate: '2023-12-30',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final boundary = await createPlan(
        planDate: cutoff,
        rating: 4,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final ratedToday = await createPlan(
        planDate: today,
        rating: 5,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await collectionRepository.endObject(
        objectId: target.objectId,
        referenceDate: today,
      );

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      expect(await planningRepository.getPlan(expired.plan.planId), isNull);

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable],
      );

      expect(
        (await collectionRepository.requireObject(target.objectId)).isEnded,
        isTrue,
      );

      for (final plan in [boundary, ratedToday]) {
        final persisted = await planningRepository.requirePlan(
          plan.plan.planId,
        );

        expect(persisted.selections.single.objectId, target.objectId);

        expect(persisted.plan.rating, plan.plan.rating);
      }

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != expired.plan.planId)
            .toList(),
      );

      await expectForeignKeyIntegrity();
    });
  });

  group('Global collection cleanup scope', () {
    test('HCT-15 - Cleanup pre-existing unreferenced ended objects', () async {
      final available = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Available Shirt',
      );

      final orphan = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Pre-existing Ended Sneakers',
        imageRef: 'orphan.jpg',
      );

      await markObjectEnded(orphan.objectId);

      final expired = await createPlan(
        planDate: '2023-12-30',
        selections: [PlanSelectionInput(objectId: available.objectId)],
      );

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      expect(await collectionRepository.getObject(orphan.objectId), isNull);

      expect(await planningRepository.getPlan(expired.plan.planId), isNull);

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] != orphan.objectId)
            .toList(),
      );

      expect(after[DatabaseSchema.selectionTable], isEmpty);

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      await expectForeignKeyIntegrity();
    });

    test('HCT-16 - Global cleanup without expired plans', () async {
      final orphan = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Unreferenced Ended Hair Style',
      );

      final available = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      await markObjectEnded(orphan.objectId);

      final retained = await createPlan(
        planDate: cutoff,
        selections: [PlanSelectionInput(objectId: available.objectId)],
      );

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      expect(await collectionRepository.getObject(orphan.objectId), isNull);

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] != orphan.objectId)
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

      expect(
        (await planningRepository.requirePlan(retained.plan.planId))
            .selections
            .single
            .objectId,
        available.objectId,
      );

      await expectForeignKeyIntegrity();
    });

    test('HCT-17 - Cleanup independent of group configuration', () async {
      final expectedRetainedIds = <int>{};
      final expectedDeletedIds = <int>{};

      for (final group in [SystemGroup.clothes, SystemGroup.footwear]) {
        final available = await collectionRepository.createObject(
          group: group,
          name: '${group.id} Available',
        );

        final orphan = await collectionRepository.createObject(
          group: group,
          name: '${group.id} Ended Orphan',
        );

        final expiredOnly = await collectionRepository.createObject(
          group: group,
          name: '${group.id} Expired Only',
        );

        final retainedReference = await collectionRepository.createObject(
          group: group,
          name: '${group.id} Retained Reference',
        );

        await createPlan(
          planDate: '2023-12-30',
          selections: [PlanSelectionInput(objectId: expiredOnly.objectId)],
        );

        await createPlan(
          planDate: cutoff,
          selections: [
            PlanSelectionInput(objectId: retainedReference.objectId),
          ],
        );

        await markObjectEnded(orphan.objectId);

        for (final objectId in [
          expiredOnly.objectId,
          retainedReference.objectId,
        ]) {
          await collectionRepository.endObject(
            objectId: objectId,
            referenceDate: today,
          );
        }

        expectedRetainedIds.addAll([
          available.objectId,
          retainedReference.objectId,
        ]);

        expectedDeletedIds.addAll([orphan.objectId, expiredOnly.objectId]);
      }

      await configurationRepository.disableGroup(
        group: SystemGroup.footwear,
        referenceDate: today,
      );

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.collectionTable]!.map((row) => row['object_id']),
        unorderedEquals(expectedRetainedIds),
      );

      for (final objectId in expectedDeletedIds) {
        expect(await collectionRepository.getObject(objectId), isNull);
      }

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => expectedRetainedIds.contains(row['object_id']))
            .toList(),
      );

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable],
      );

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.clothes),
        isTrue,
      );

      expect(
        await configurationRepository.isGroupEnabled(SystemGroup.footwear),
        isFalse,
      );

      expect(after[DatabaseSchema.selectionTable], hasLength(2));

      await expectForeignKeyIntegrity();
    });

    test('HCT-18 - Cleanup independent of object age', () async {
      final oldTimestamp = DateTime.utc(2000, 1, 1).millisecondsSinceEpoch;

      final recentTimestamp = DateTime.utc(2026, 12, 31).millisecondsSinceEpoch;

      final expectedRetainedIds = <int>{};
      final expectedDeletedIds = <int>{};

      for (final timestamp in [oldTimestamp, recentTimestamp]) {
        final available = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'Available Object',
          purchaseValue: 125000,
          purchaseCurrency: 'USD',
          purchaseDate: timestamp == oldTimestamp ? '2000-01-01' : today,
        );

        final ended = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'Ended Object',
        );

        for (final objectId in [available.objectId, ended.objectId]) {
          expect(
            await db.update(
              DatabaseSchema.collectionTable,
              {'created_at': timestamp},
              where: 'object_id = ?',
              whereArgs: [objectId],
            ),
            1,
          );
        }

        await markObjectEnded(ended.objectId);

        expectedRetainedIds.add(available.objectId);
        expectedDeletedIds.add(ended.objectId);
      }

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => expectedRetainedIds.contains(row['object_id']))
            .toList(),
      );

      for (final objectId in expectedDeletedIds) {
        expect(await collectionRepository.getObject(objectId), isNull);
      }

      expect(after[DatabaseSchema.collectionTable], hasLength(2));

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      await expectForeignKeyIntegrity();
    });
  });

  group('Data and persistent identity preservation', () {
    test('HCT-19 - Preserve retained service costs and currencies', () async {
      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Hair Style',
      );

      final nails = await collectionRepository.createObject(
        group: SystemGroup.nails,
        name: 'Nail Style',
      );

      final makeup = await collectionRepository.createObject(
        group: SystemGroup.makeup,
        name: 'Makeup Style',
      );

      final expired = await createPlan(
        planDate: '2023-12-30',
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 999000,
            serviceCurrency: 'USD',
          ),
          PlanSelectionInput(
            objectId: nails.objectId,
            serviceCost: 500000,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      final retained = await createPlan(
        planDate: cutoff,
        rating: 5,
        selections: [
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 0,
            serviceCurrency: 'USD',
          ),
          PlanSelectionInput(
            objectId: nails.objectId,
            serviceCost: 999999999999,
            serviceCurrency: 'VND',
          ),
          PlanSelectionInput(objectId: makeup.objectId),
        ],
      );

      final active = await createPlan(
        planDate: today,
        selections: [
          PlanSelectionInput(
            objectId: makeup.objectId,
            serviceCost: 125001,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      for (final objectId in [hair.objectId, nails.objectId]) {
        await collectionRepository.endObject(
          objectId: objectId,
          referenceDate: today,
        );
      }

      await configurationRepository.disableGroup(
        group: SystemGroup.nails,
        referenceDate: today,
      );

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] != expired.plan.planId)
            .toList(),
      );

      final persisted = await planningRepository.requirePlan(
        retained.plan.planId,
      );

      final selections = {
        for (final selection in persisted.selections)
          selection.objectId: selection,
      };

      expect(selections[hair.objectId]!.serviceCost, 0);

      expect(selections[hair.objectId]!.serviceCurrency, 'USD');

      expect(selections[nails.objectId]!.serviceCost, 999999999999);

      expect(selections[nails.objectId]!.serviceCurrency, 'VND');

      expect(selections[makeup.objectId]!.serviceCost, isNull);

      expect(selections[makeup.objectId]!.serviceCurrency, isNull);

      final activeSelection = (await planningRepository.requirePlan(
        active.plan.planId,
      )).selections.single;

      expect(activeSelection.serviceCost, 125001);
      expect(activeSelection.serviceCurrency, 'EUR');

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable],
      );

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable],
      );

      await expectForeignKeyIntegrity();
    });

    test('HCT-20 - Preserve group configuration and metadata', () async {
      await configurationRepository.disableGroup(
        group: SystemGroup.footwear,
        referenceDate: today,
      );

      await configurationRepository.disableGroup(
        group: SystemGroup.beard,
        referenceDate: today,
      );

      await metadataRepository.setValue('test.defaultCurrency', 'VND');

      await metadataRepository.setValue('test.lastCleanupDate', '2026-12-30');

      await metadataRepository.setValue('test.lastObservedLocalDate', today);

      await metadataRepository.setValue(
        'test.customMetadata',
        'Preserve this value exactly',
      );

      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Expired Shirt',
      );

      await createPlan(
        planDate: '2023-12-30',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await collectionRepository.endObject(
        objectId: target.objectId,
        referenceDate: today,
      );

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
      ]) {
        expect(after[table], isEmpty);
      }

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable],
      );

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      expect(
        await configurationRepository.getDisabledGroups(),
        unorderedEquals([SystemGroup.footwear, SystemGroup.beard]),
      );

      expect(
        await metadataRepository.requireValue('test.lastCleanupDate'),
        '2026-12-30',
      );

      await expectForeignKeyIntegrity();
    });

    test('HCT-21 - Persistent ID allocation after cleanup', () async {
      final removedObjectIds = <int>{};
      final removedPlanIds = <int>{};

      for (var index = 0; index < 5; index++) {
        final object = await collectionRepository.createObject(
          group: SystemGroup.clothes,
          name: 'Expired Object $index',
        );

        final plan = await createPlan(
          planDate: '2023-12-30',
          name: 'Expired Plan $index',
          selections: [PlanSelectionInput(objectId: object.objectId)],
        );

        await collectionRepository.endObject(
          objectId: object.objectId,
          referenceDate: today,
        );

        removedObjectIds.add(object.objectId);
        removedPlanIds.add(plan.plan.planId);
      }

      final nextObjectId = int.parse(
        await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
      );

      final nextPlanId = int.parse(
        await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
      );

      expect(nextObjectId, 6);
      expect(nextPlanId, 6);

      final before = await readDatabaseState();

      await cleanup();

      final after = await readDatabaseState();

      for (final table in [
        DatabaseSchema.collectionTable,
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
      ]) {
        expect(after[table], isEmpty);
      }

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      final newObject = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'New Object After Cleanup',
      );

      expect(newObject.objectId, nextObjectId);

      expect(removedObjectIds.contains(newObject.objectId), isFalse);

      final newPlan = await createPlan(
        planDate: today,
        selections: [PlanSelectionInput(objectId: newObject.objectId)],
      );

      expect(newPlan.plan.planId, nextPlanId);

      expect(removedPlanIds.contains(newPlan.plan.planId), isFalse);

      expect(
        await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
        '${nextObjectId + 1}',
      );

      expect(
        await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
        '${nextPlanId + 1}',
      );

      await expectForeignKeyIntegrity();
    });

    test('HCT-22 - Complete mixed-state cleanup and idempotency', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final shoes = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final watch = await collectionRepository.createObject(
        group: SystemGroup.accessories,
        name: 'Old Watch',
      );

      final bag = await collectionRepository.createObject(
        group: SystemGroup.bags,
        name: 'Black Bag',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Old Hair Style',
      );

      final jacket = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Blue Jacket',
      );

      final expired = await createPlan(
        planDate: '2023-12-30',
        rating: 5,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(objectId: shoes.objectId),
          PlanSelectionInput(objectId: watch.objectId),
        ],
      );

      final boundary = await createPlan(
        planDate: cutoff,
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: watch.objectId),
          PlanSelectionInput(objectId: jacket.objectId),
        ],
      );

      for (final objectId in [shoes.objectId, watch.objectId]) {
        await collectionRepository.endObject(
          objectId: objectId,
          referenceDate: today,
        );
      }

      await markObjectEnded(hair.objectId);

      for (final group in [SystemGroup.bags, SystemGroup.hair]) {
        await configurationRepository.disableGroup(
          group: group,
          referenceDate: today,
        );
      }

      final before = await readDatabaseState();

      expect(before[DatabaseSchema.collectionTable], hasLength(6));

      expect(before[DatabaseSchema.planTable], hasLength(2));

      expect(before[DatabaseSchema.selectionTable], hasLength(5));

      await cleanup();

      final after = await readDatabaseState();

      final retainedObjectIds = {
        shirt.objectId,
        watch.objectId,
        bag.objectId,
        jacket.objectId,
      };

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => retainedObjectIds.contains(row['object_id']))
            .toList(),
      );

      expect(
        after[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where((row) => row['plan_id'] == boundary.plan.planId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] == boundary.plan.planId)
            .toList(),
      );

      expect(await planningRepository.getPlan(expired.plan.planId), isNull);

      expect(await collectionRepository.getObject(shoes.objectId), isNull);

      expect(await collectionRepository.getObject(hair.objectId), isNull);

      expect(
        (await collectionRepository.requireObject(watch.objectId)).isEnded,
        isTrue,
      );

      expect(
        after[DatabaseSchema.configurationTable],
        before[DatabaseSchema.configurationTable],
      );

      expect(
        after[DatabaseSchema.metadataTable],
        before[DatabaseSchema.metadataTable],
      );

      await expectForeignKeyIntegrity();

      // Repeated cleanup must not mutate persisted data.
      for (var index = 0; index < 5; index++) {
        await cleanup();

        expect(await readDatabaseState(), after);
      }

      await expectForeignKeyIntegrity();
    });
  });

  group('Atomic history cleanup rollback', () {
    test('HCT-23 - Rollback when history removal fails', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final orphan = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Ended Hair Style',
      );

      await markObjectEnded(orphan.objectId);

      await createPlan(
        planDate: '2023-12-29',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final expired = await createPlan(
        planDate: '2023-12-30',
        rating: 5,
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      await collectionRepository.endObject(
        objectId: target.objectId,
        referenceDate: today,
      );

      await createPlan(planDate: cutoff);

      await expectInjectedFailure(
        triggerName: 'fail_history_removal',
        failureMessage: 'HCT23 injected history failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_history_removal
          BEFORE DELETE ON ${DatabaseSchema.planTable}
          WHEN OLD.plan_id = ${expired.plan.planId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'HCT23 injected history failure'
            );
          END
        ''',
        operation: () => cleanup(),
      );

      expect(await db.query(DatabaseSchema.planTable), hasLength(3));

      expect(await db.query(DatabaseSchema.selectionTable), hasLength(2));

      expect(await db.query(DatabaseSchema.collectionTable), hasLength(2));
    });

    test('HCT-24 - Rollback when selection cascade fails', () async {
      final shirt = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final hair = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Historical Hair Style',
      );

      final expired = await createPlan(
        planDate: '2023-12-30',
        rating: 4,
        selections: [
          PlanSelectionInput(objectId: shirt.objectId),
          PlanSelectionInput(
            objectId: hair.objectId,
            serviceCost: 125000,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      await createPlan(
        planDate: cutoff,
        selections: [PlanSelectionInput(objectId: shirt.objectId)],
      );

      await collectionRepository.endObject(
        objectId: hair.objectId,
        referenceDate: today,
      );

      await expectInjectedFailure(
        triggerName: 'fail_history_cascade',
        failureMessage: 'HCT24 injected cascade failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_history_cascade
          BEFORE DELETE ON ${DatabaseSchema.selectionTable}
          WHEN OLD.plan_id = ${expired.plan.planId}
            AND OLD.object_id = ${hair.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'HCT24 injected cascade failure'
            );
          END
        ''',
        operation: () => cleanup(),
      );

      final persisted = await planningRepository.requirePlan(
        expired.plan.planId,
      );

      expect(persisted.selections, hasLength(2));

      final serviceSelection = persisted.selections.singleWhere(
        (selection) => selection.objectId == hair.objectId,
      );

      expect(serviceSelection.serviceCost, 125000);
      expect(serviceSelection.serviceCurrency, 'EUR');

      expect(
        (await collectionRepository.requireObject(hair.objectId)).isEnded,
        isTrue,
      );
    });

    test('HCT-25 - Rollback global collection cleanup and retry', () async {
      final expiredOnly = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Expired Sneakers',
      );

      final orphan = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Pre-existing Ended Hair Style',
      );

      final available = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Available Shirt',
      );

      final expired = await createPlan(
        planDate: '2023-12-30',
        selections: [
          PlanSelectionInput(objectId: expiredOnly.objectId),
          PlanSelectionInput(objectId: available.objectId),
        ],
      );

      final retained = await createPlan(
        planDate: cutoff,
        selections: [PlanSelectionInput(objectId: available.objectId)],
      );

      await collectionRepository.endObject(
        objectId: expiredOnly.objectId,
        referenceDate: today,
      );

      await markObjectEnded(orphan.objectId);

      final before = await readDatabaseState();

      await expectInjectedFailure(
        triggerName: 'fail_global_collection_cleanup',
        failureMessage: 'HCT25 injected collection failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_global_collection_cleanup
          BEFORE DELETE ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = ${orphan.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'HCT25 injected collection failure'
            );
          END
        ''',
        operation: () => cleanup(),
      );

      // Both history removal and collection cleanup
      // must have been rolled back.
      expect(await readDatabaseState(), before);

      expect(await planningRepository.getPlan(expired.plan.planId), isNotNull);

      // Retry on the same open database.
      await cleanup();

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] == available.objectId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where((row) => row['plan_id'] == retained.plan.planId)
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => row['plan_id'] == retained.plan.planId)
            .toList(),
      );

      for (final table in [
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('HCT-26 - Cleanup failure without expired plans and retry', () async {
      final orphan = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Unreferenced Ended Hair Style',
      );

      final available = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      await markObjectEnded(orphan.objectId);

      await createPlan(
        planDate: cutoff,
        selections: [PlanSelectionInput(objectId: available.objectId)],
      );

      final before = await readDatabaseState();

      await expectInjectedFailure(
        triggerName: 'fail_orphan_cleanup',
        failureMessage: 'HCT26 injected orphan failure',
        triggerSql:
            '''
          CREATE TRIGGER fail_orphan_cleanup
          BEFORE DELETE ON ${DatabaseSchema.collectionTable}
          WHEN OLD.object_id = ${orphan.objectId}
          BEGIN
            SELECT RAISE(
              ABORT,
              'HCT26 injected orphan failure'
            );
          END
        ''',
        operation: () => cleanup(),
      );

      await cleanup();

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] != orphan.objectId)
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

      await expectForeignKeyIntegrity();
    });
  });

  group('Concurrent history cleanup operations', () {
    test('HCT-27 - Concurrent repeated cleanup', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Old Sneakers',
      );

      final orphan = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Ended Hair Style',
      );

      final available = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      await createPlan(
        planDate: '2023-12-30',
        selections: [PlanSelectionInput(objectId: target.objectId)],
      );

      final retained = await createPlan(
        planDate: cutoff,
        selections: [PlanSelectionInput(objectId: available.objectId)],
      );

      await collectionRepository.endObject(
        objectId: target.objectId,
        referenceDate: today,
      );

      await markObjectEnded(orphan.objectId);

      final before = await readDatabaseState();

      // All requests must succeed.
      await Future.wait(List.generate(20, (_) => cleanup()));

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => row['object_id'] == available.objectId)
            .toList(),
      );

      for (final table in [
        DatabaseSchema.planTable,
        DatabaseSchema.selectionTable,
      ]) {
        expect(
          after[table],
          before[table]!
              .where((row) => row['plan_id'] == retained.plan.planId)
              .toList(),
        );
      }

      for (final table in [
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();
    });

    test('HCT-28 - Concurrent cleanup with different cutoff dates', () async {
      const laterCutoff = '2024-12-31';

      for (final cleanupFirst in [false, true]) {
        final expectedRetainedIds = <int>{};

        for (final date in [
          '2023-12-30',
          cutoff,
          '2024-12-30',
          laterCutoff,
          today,
        ]) {
          final object = await collectionRepository.createObject(
            group: SystemGroup.clothes,
            name: 'Object $date',
          );

          final plan = await createPlan(
            planDate: date,
            rating: 5,
            selections: [PlanSelectionInput(objectId: object.objectId)],
          );

          await collectionRepository.endObject(
            objectId: object.objectId,
            referenceDate: today,
          );

          if (date.compareTo(laterCutoff) >= 0) {
            expectedRetainedIds.add(plan.plan.planId);
          }
        }

        final before = await readDatabaseState();

        await runConcurrentOperations(
          cleanupFirst: cleanupFirst,
          cleanupOperation: () => cleanup(),
          other: () => cleanup(cutoffDate: laterCutoff),
        );

        final after = await readDatabaseState();

        final retainedSelections = before[DatabaseSchema.selectionTable]!
            .where((row) => expectedRetainedIds.contains(row['plan_id']))
            .toList();

        final retainedObjectIds = retainedSelections
            .map((row) => row['object_id'])
            .toSet();

        expect(
          after[DatabaseSchema.planTable],
          before[DatabaseSchema.planTable]!
              .where((row) => expectedRetainedIds.contains(row['plan_id']))
              .toList(),
        );

        expect(after[DatabaseSchema.selectionTable], retainedSelections);

        expect(
          after[DatabaseSchema.collectionTable],
          before[DatabaseSchema.collectionTable]!
              .where((row) => retainedObjectIds.contains(row['object_id']))
              .toList(),
        );

        for (final table in [
          DatabaseSchema.configurationTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(after[table], before[table]);
        }

        await expectForeignKeyIntegrity();

        // Reset this scenario through the owning API.
        for (final planId in expectedRetainedIds) {
          await planningRepository.deletePlan(planId);
        }

        expect(await db.query(DatabaseSchema.collectionTable), isEmpty);
      }
    });
  });

  group('Concurrent cleanup and planning operations', () {
    test('HCT-29 - Concurrent cleanup and create plan', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      for (final planDate in ['2023-12-30', cutoff, today, '2027-01-01']) {
        for (final cleanupFirst in [false, true]) {
          final nextPlanId = int.parse(
            await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
          );

          final before = await readDatabaseState();

          late PlanDetails created;

          await runConcurrentOperations(
            cleanupFirst: cleanupFirst,
            cleanupOperation: () => cleanup(),
            other: () async {
              created = await createPlan(
                planDate: planDate,
                selections: [PlanSelectionInput(objectId: target.objectId)],
              );
            },
          );

          expect(created.plan.planId, nextPlanId);

          final persisted = await planningRepository.getPlan(nextPlanId);

          if (planDate.compareTo(cutoff) >= 0) {
            expect(persisted, isNotNull);
          }

          // Expired-date creation may survive if it
          // executes after cleanup (HCI-26).
          if (persisted != null) {
            expect(persisted.plan.planDate, planDate);

            expect(persisted.selections.single.objectId, target.objectId);
          }

          final after = await readDatabaseState();

          expect(
            after[DatabaseSchema.planTable],
            hasLength(persisted == null ? 0 : 1),
          );

          expect(
            after[DatabaseSchema.selectionTable],
            hasLength(persisted == null ? 0 : 1),
          );

          for (final table in [
            DatabaseSchema.collectionTable,
            DatabaseSchema.configurationTable,
          ]) {
            expect(after[table], before[table]);
          }

          expect(
            after[DatabaseSchema.metadataTable],
            before[DatabaseSchema.metadataTable]!
                .map(
                  (row) => row['key'] == DatabaseSchema.nextPlanIdKey
                      ? <String, Object?>{...row, 'value': '${nextPlanId + 1}'}
                      : row,
                )
                .toList(),
          );

          // A subsequent cleanup must remove any
          // expired-date Plan created after cleanup.
          await cleanup();

          final afterSecondCleanup = await planningRepository.getPlan(
            nextPlanId,
          );

          if (planDate.compareTo(cutoff) < 0) {
            expect(afterSecondCleanup, isNull);
          } else {
            expect(afterSecondCleanup, isNotNull);

            await planningRepository.deletePlan(nextPlanId);
          }

          await expectForeignKeyIntegrity();
        }
      }
    });

    test('HCT-30 - Concurrent cleanup and update plan', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      final scenarios = [
        (originalDate: '2023-12-30', updatedDate: cutoff),
        (originalDate: cutoff, updatedDate: '2023-12-30'),
        (originalDate: cutoff, updatedDate: today),
      ];

      for (final scenario in scenarios) {
        for (final cleanupFirst in [false, true]) {
          final original = await createPlan(
            planDate: scenario.originalDate,
            name: 'Original Plan',
            selections: [PlanSelectionInput(objectId: target.objectId)],
          );

          final before = await readDatabaseState();

          var updated = false;

          await runConcurrentOperations(
            cleanupFirst: cleanupFirst,
            cleanupOperation: () => cleanup(),
            other: () async {
              updated = await attemptOperation(() async {
                await planningRepository.updatePlan(
                  plan: original.plan.copyWith(
                    planDate: scenario.updatedDate,
                    name: 'Updated Plan',
                  ),
                  referenceDate: today,
                  selections: [PlanSelectionInput(objectId: target.objectId)],
                );
              });
            },
          );

          final persisted = await planningRepository.getPlan(
            original.plan.planId,
          );

          final originalExpired = scenario.originalDate.compareTo(cutoff) < 0;

          final updatedExpired = scenario.updatedDate.compareTo(cutoff) < 0;

          if (originalExpired) {
            // Update can rescue the Plan only if it
            // commits before cleanup.
            expect(persisted != null, updated);
          } else {
            // Original Plan is not expired when
            // cleanup starts.
            expect(updated, isTrue);

            if (!updatedExpired) {
              expect(persisted, isNotNull);
            }
          }

          if (persisted != null) {
            expect(persisted.plan.name, 'Updated Plan');

            expect(persisted.plan.planDate, scenario.updatedDate);

            expect(persisted.plan.createdAt, original.plan.createdAt);

            expect(persisted.selections.single.objectId, target.objectId);
          }

          final after = await readDatabaseState();

          expect(
            after[DatabaseSchema.planTable],
            hasLength(persisted == null ? 0 : 1),
          );

          expect(
            after[DatabaseSchema.selectionTable],
            hasLength(persisted == null ? 0 : 1),
          );

          for (final table in [
            DatabaseSchema.collectionTable,
            DatabaseSchema.configurationTable,
            DatabaseSchema.metadataTable,
          ]) {
            expect(after[table], before[table]);
          }

          await cleanup();

          final afterSecondCleanup = await planningRepository.getPlan(
            original.plan.planId,
          );

          if (updatedExpired || !updated) {
            expect(afterSecondCleanup, isNull);
          } else {
            expect(afterSecondCleanup, isNotNull);

            await planningRepository.deletePlan(original.plan.planId);
          }

          await expectForeignKeyIntegrity();
        }
      }
    });

    test('HCT-31 - Concurrent cleanup and delete plan', () async {
      for (final planDate in ['2023-12-30', cutoff]) {
        for (final cleanupFirst in [false, true]) {
          final target = await collectionRepository.createObject(
            group: SystemGroup.footwear,
            name: 'Old Sneakers',
          );

          final original = await createPlan(
            planDate: planDate,
            selections: [PlanSelectionInput(objectId: target.objectId)],
          );

          await collectionRepository.endObject(
            objectId: target.objectId,
            referenceDate: today,
          );

          final before = await readDatabaseState();

          var deleted = false;

          await runConcurrentOperations(
            cleanupFirst: cleanupFirst,
            cleanupOperation: () => cleanup(),
            other: () async {
              deleted = await attemptOperation(
                () => planningRepository.deletePlan(original.plan.planId),
              );
            },
          );

          // A non-expired Plan must remain available
          // for explicit deletion.
          if (planDate == cutoff) {
            expect(deleted, isTrue);
          }

          final after = await readDatabaseState();

          expect(
            await planningRepository.getPlan(original.plan.planId),
            isNull,
          );

          expect(await collectionRepository.getObject(target.objectId), isNull);

          for (final table in [
            DatabaseSchema.collectionTable,
            DatabaseSchema.planTable,
            DatabaseSchema.selectionTable,
          ]) {
            expect(after[table], isEmpty);
          }

          for (final table in [
            DatabaseSchema.configurationTable,
            DatabaseSchema.metadataTable,
          ]) {
            expect(after[table], before[table]);
          }

          await expectForeignKeyIntegrity();
        }
      }
    });
  });

  group('Concurrent cleanup and collection operations', () {
    test('HCT-32 - Concurrent cleanup and create object', () async {
      for (final cleanupFirst in [false, true]) {
        final orphan = await collectionRepository.createObject(
          group: SystemGroup.hair,
          name: 'Ended Hair Style',
        );

        await markObjectEnded(orphan.objectId);

        final nextObjectId = int.parse(
          await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
        );

        final before = await readDatabaseState();

        await runConcurrentOperations(
          cleanupFirst: cleanupFirst,
          cleanupOperation: () => cleanup(),
          other: () async {
            final created = await collectionRepository.createObject(
              group: SystemGroup.clothes,
              name: 'New Available Shirt',
              purchaseValue: 125000,
              purchaseCurrency: 'USD',
              purchaseDate: today,
            );

            expect(created.objectId, nextObjectId);
          },
        );

        final after = await readDatabaseState();

        expect(await collectionRepository.getObject(orphan.objectId), isNull);

        final persisted = await collectionRepository.requireObject(
          nextObjectId,
        );

        expect(persisted.isAvailable, isTrue);
        expect(persisted.purchaseValue, 125000);
        expect(persisted.purchaseCurrency, 'USD');
        expect(persisted.purchaseDate, today);

        expect(
          after[DatabaseSchema.collectionTable],
          hasLength(before[DatabaseSchema.collectionTable]!.length),
        );

        for (final table in [
          DatabaseSchema.planTable,
          DatabaseSchema.selectionTable,
          DatabaseSchema.configurationTable,
        ]) {
          expect(after[table], before[table]);
        }

        expect(
          after[DatabaseSchema.metadataTable],
          before[DatabaseSchema.metadataTable]!
              .map(
                (row) => row['key'] == DatabaseSchema.nextObjectIdKey
                    ? <String, Object?>{...row, 'value': '${nextObjectId + 1}'}
                    : row,
              )
              .toList(),
        );

        await expectForeignKeyIntegrity();
      }
    });

    test('HCT-33 - Concurrent cleanup and update object', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Original Shirt',
        note: 'Original Note',
        imageRef: 'original.jpg',
        purchaseValue: 125000,
        purchaseCurrency: 'USD',
        purchaseDate: '2020-01-01',
      );

      for (final cleanupFirst in [false, true]) {
        final original = await collectionRepository.updateObject(target);

        final expired = await createPlan(
          planDate: '2023-12-30',
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        final before = await readDatabaseState();

        await runConcurrentOperations(
          cleanupFirst: cleanupFirst,
          cleanupOperation: () => cleanup(),
          other: () async {
            await collectionRepository.updateObject(
              original.copyWith(
                name: 'Updated Shirt',
                note: 'Updated Note',
                imageRef: 'updated.jpg',
                purchaseValue: 250000,
                purchaseCurrency: 'EUR',
                purchaseDate: '2026-01-01',
              ),
            );
          },
        );

        final persisted = await collectionRepository.requireObject(
          target.objectId,
        );

        expect(persisted.isAvailable, isTrue);
        expect(persisted.group, target.group);
        expect(persisted.createdAt, target.createdAt);

        expect(persisted.name, 'Updated Shirt');
        expect(persisted.note, 'Updated Note');
        expect(persisted.imageRef, 'updated.jpg');
        expect(persisted.purchaseValue, 250000);
        expect(persisted.purchaseCurrency, 'EUR');
        expect(persisted.purchaseDate, '2026-01-01');

        expect(await planningRepository.getPlan(expired.plan.planId), isNull);

        final after = await readDatabaseState();

        expect(after[DatabaseSchema.collectionTable], hasLength(1));

        expect(after[DatabaseSchema.planTable], isEmpty);

        expect(after[DatabaseSchema.selectionTable], isEmpty);

        for (final table in [
          DatabaseSchema.configurationTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(after[table], before[table]);
        }

        await expectForeignKeyIntegrity();
      }
    });

    test('HCT-34 - Concurrent cleanup and end object', () async {
      for (final hasRetainedReference in [false, true]) {
        for (final cleanupFirst in [false, true]) {
          final target = await collectionRepository.createObject(
            group: SystemGroup.footwear,
            name: 'Old Sneakers',
          );

          final expired = await createPlan(
            planDate: '2023-12-30',
            selections: [PlanSelectionInput(objectId: target.objectId)],
          );

          PlanDetails? retained;

          if (hasRetainedReference) {
            retained = await createPlan(
              planDate: cutoff,
              rating: 5,
              selections: [PlanSelectionInput(objectId: target.objectId)],
            );
          }

          final before = await readDatabaseState();

          await runConcurrentOperations(
            cleanupFirst: cleanupFirst,
            cleanupOperation: () => cleanup(),
            other: () => collectionRepository.endObject(
              objectId: target.objectId,
              referenceDate: today,
            ),
          );

          expect(await planningRepository.getPlan(expired.plan.planId), isNull);

          final persisted = await collectionRepository.getObject(
            target.objectId,
          );

          if (hasRetainedReference) {
            expect(persisted, isNotNull);
            expect(persisted!.isEnded, isTrue);

            final persistedPlan = await planningRepository.requirePlan(
              retained!.plan.planId,
            );

            expect(persistedPlan.selections.single.objectId, target.objectId);
          } else {
            expect(persisted, isNull);
          }

          final after = await readDatabaseState();

          expect(
            after[DatabaseSchema.collectionTable],
            hasLength(hasRetainedReference ? 1 : 0),
          );

          expect(
            after[DatabaseSchema.planTable],
            hasLength(hasRetainedReference ? 1 : 0),
          );

          expect(
            after[DatabaseSchema.selectionTable],
            hasLength(hasRetainedReference ? 1 : 0),
          );

          for (final table in [
            DatabaseSchema.configurationTable,
            DatabaseSchema.metadataTable,
          ]) {
            expect(after[table], before[table]);
          }

          await expectForeignKeyIntegrity();

          if (retained != null) {
            await planningRepository.deletePlan(retained.plan.planId);
          }

          expect(await collectionRepository.getObject(target.objectId), isNull);
        }
      }
    });

    test('HCT-35 - Concurrent cleanup and group configuration', () async {
      final target = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Available Sneakers',
      );

      final unrelated = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'White Shirt',
      );

      for (final cleanupFirst in [false, true]) {
        await configurationRepository.enableGroup(SystemGroup.footwear);

        final expired = await createPlan(
          planDate: '2023-12-30',
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        final retained = await createPlan(
          planDate: cutoff,
          rating: 5,
          selections: [PlanSelectionInput(objectId: target.objectId)],
        );

        final active = await createPlan(
          planDate: today,
          selections: [
            PlanSelectionInput(objectId: target.objectId),
            PlanSelectionInput(objectId: unrelated.objectId),
          ],
        );

        final before = await readDatabaseState();

        await runConcurrentOperations(
          cleanupFirst: cleanupFirst,
          cleanupOperation: () => cleanup(),
          other: () => configurationRepository.disableGroup(
            group: SystemGroup.footwear,
            referenceDate: today,
          ),
        );

        final after = await readDatabaseState();

        expect(
          await configurationRepository.isGroupEnabled(SystemGroup.footwear),
          isFalse,
        );

        expect(
          after[DatabaseSchema.collectionTable],
          before[DatabaseSchema.collectionTable],
        );

        expect(
          after[DatabaseSchema.metadataTable],
          before[DatabaseSchema.metadataTable],
        );

        expect(
          after[DatabaseSchema.planTable],
          before[DatabaseSchema.planTable]!
              .where((row) => row['plan_id'] != expired.plan.planId)
              .toList(),
        );

        expect(
          after[DatabaseSchema.selectionTable],
          before[DatabaseSchema.selectionTable]!
              .where(
                (row) =>
                    row['plan_id'] != expired.plan.planId &&
                    !(row['plan_id'] == active.plan.planId &&
                        row['object_id'] == target.objectId),
              )
              .toList(),
        );

        expect(
          (await planningRepository.requirePlan(retained.plan.planId))
              .selections
              .single
              .objectId,
          target.objectId,
        );

        expect(
          (await planningRepository.requirePlan(active.plan.planId))
              .selections
              .single
              .objectId,
          unrelated.objectId,
        );

        // Verify concurrent Enable does not restore
        // removed references.
        await runConcurrentOperations(
          cleanupFirst: cleanupFirst,
          cleanupOperation: () => cleanup(),
          other: () =>
              configurationRepository.enableGroup(SystemGroup.footwear),
        );

        final enabledState = await readDatabaseState();

        for (final table in [
          DatabaseSchema.collectionTable,
          DatabaseSchema.planTable,
          DatabaseSchema.selectionTable,
          DatabaseSchema.metadataTable,
        ]) {
          expect(enabledState[table], after[table]);
        }

        expect(
          enabledState[DatabaseSchema.configurationTable],
          before[DatabaseSchema.configurationTable],
        );

        await expectForeignKeyIntegrity();

        await planningRepository.deletePlan(retained.plan.planId);

        await planningRepository.deletePlan(active.plan.planId);
      }
    });
  });

  group('Large-scale history cleanup and persistence', () {
    test('HCT-36 - Large-scale cleanup and persistence', () async {
      const expiredCount = 1201;

      final sharedEnded = await collectionRepository.createObject(
        group: SystemGroup.hair,
        name: 'Retained Ended Hair Style',
      );

      final available = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'Available Shirt',
      );

      final orphan = await collectionRepository.createObject(
        group: SystemGroup.footwear,
        name: 'Pre-existing Ended Object',
      );

      await markObjectEnded(orphan.objectId);

      final boundary = await createPlan(
        planDate: cutoff,
        rating: 5,
        selections: [
          PlanSelectionInput(
            objectId: sharedEnded.objectId,
            serviceCost: 125000,
            serviceCurrency: 'EUR',
          ),
        ],
      );

      final active = await createPlan(
        planDate: today,
        selections: [PlanSelectionInput(objectId: available.objectId)],
      );

      final future = await createPlan(
        planDate: '2027-01-01',
        selections: [PlanSelectionInput(objectId: available.objectId)],
      );

      await collectionRepository.endObject(
        objectId: sharedEnded.objectId,
        referenceDate: today,
      );

      final timestamp = DateTime.utc(2026, 12, 31).millisecondsSinceEpoch;

      // Seed a large valid historical dataset.
      // Every allocated ID is persisted in the same
      // transaction as its associated record.
      await db.transaction((txn) async {
        final batch = txn.batch();

        for (var index = 0; index < expiredCount; index++) {
          final objectId = await metadataRepository.allocateObjectId(txn);

          final planId = await metadataRepository.allocatePlanId(txn);

          final date = DateTime.utc(
            2023,
            12,
            30,
          ).subtract(Duration(days: index));

          final planDate = date.toIso8601String().substring(0, 10);

          batch.insert(DatabaseSchema.collectionTable, {
            'object_id': objectId,
            'group_id': SystemGroup.footwear.id,
            'name': 'Expired Object $index',
            'note': null,
            'status': 1,
            'image_ref': null,
            'created_at': timestamp,
            'purchase_value': null,
            'purchase_currency': null,
            'purchase_date': null,
          }, conflictAlgorithm: ConflictAlgorithm.abort);

          batch.insert(DatabaseSchema.planTable, {
            'plan_id': planId,
            'plan_date': planDate,
            'name': 'Expired Plan $index',
            'note': null,
            'rating': index % 6,
            'created_at': timestamp,
          }, conflictAlgorithm: ConflictAlgorithm.abort);

          batch.insert(DatabaseSchema.selectionTable, {
            'plan_id': planId,
            'object_id': objectId,
            'service_cost': null,
            'service_currency': null,
          }, conflictAlgorithm: ConflictAlgorithm.abort);

          batch.insert(DatabaseSchema.selectionTable, {
            'plan_id': planId,
            'object_id': sharedEnded.objectId,
            'service_cost': 85000,
            'service_currency': 'USD',
          }, conflictAlgorithm: ConflictAlgorithm.abort);

          batch.insert(DatabaseSchema.selectionTable, {
            'plan_id': planId,
            'object_id': available.objectId,
            'service_cost': null,
            'service_currency': null,
          }, conflictAlgorithm: ConflictAlgorithm.abort);
        }

        await batch.commit(noResult: true);
      });

      await expectForeignKeyIntegrity();

      final before = await readDatabaseState();

      expect(
        before[DatabaseSchema.collectionTable],
        hasLength(expiredCount + 3),
      );

      expect(before[DatabaseSchema.planTable], hasLength(expiredCount + 3));

      expect(
        before[DatabaseSchema.selectionTable],
        hasLength(expiredCount * 3 + 3),
      );

      final retainedPlanIds = {
        boundary.plan.planId,
        active.plan.planId,
        future.plan.planId,
      };

      final retainedObjectIds = {sharedEnded.objectId, available.objectId};

      // Execute the real production operation.
      await cleanup();

      final after = await readDatabaseState();

      expect(
        after[DatabaseSchema.collectionTable],
        before[DatabaseSchema.collectionTable]!
            .where((row) => retainedObjectIds.contains(row['object_id']))
            .toList(),
      );

      expect(
        after[DatabaseSchema.planTable],
        before[DatabaseSchema.planTable]!
            .where((row) => retainedPlanIds.contains(row['plan_id']))
            .toList(),
      );

      expect(
        after[DatabaseSchema.selectionTable],
        before[DatabaseSchema.selectionTable]!
            .where((row) => retainedPlanIds.contains(row['plan_id']))
            .toList(),
      );

      expect(after[DatabaseSchema.collectionTable], hasLength(2));

      expect(after[DatabaseSchema.planTable], hasLength(3));

      expect(after[DatabaseSchema.selectionTable], hasLength(3));

      for (final table in [
        DatabaseSchema.configurationTable,
        DatabaseSchema.metadataTable,
      ]) {
        expect(after[table], before[table]);
      }

      await expectForeignKeyIntegrity();

      // Reopen the same persistent database.
      await appDatabase.close();
      await appDatabase.open();

      db = appDatabase.database;

      expect(await readDatabaseState(), after);

      final persistedBoundary = await planningRepository.requirePlan(
        boundary.plan.planId,
      );

      expect(persistedBoundary.plan.rating, 5);

      expect(
        persistedBoundary.selections.single.objectId,
        sharedEnded.objectId,
      );

      expect(persistedBoundary.selections.single.serviceCost, 125000);

      expect(persistedBoundary.selections.single.serviceCurrency, 'EUR');

      expect(
        (await collectionRepository.requireObject(sharedEnded.objectId))
            .isEnded,
        isTrue,
      );

      expect(
        (await collectionRepository.requireObject(available.objectId))
            .isAvailable,
        isTrue,
      );

      // Repeated cleanup after reopen is idempotent.
      await cleanup();

      expect(await readDatabaseState(), after);

      final nextObjectId = int.parse(
        await metadataRepository.requireValue(DatabaseSchema.nextObjectIdKey),
      );

      final nextPlanId = int.parse(
        await metadataRepository.requireValue(DatabaseSchema.nextPlanIdKey),
      );

      expect(nextObjectId, expiredCount + 4);
      expect(nextPlanId, expiredCount + 4);

      final newObject = await collectionRepository.createObject(
        group: SystemGroup.clothes,
        name: 'New Object After Reopen',
      );

      expect(newObject.objectId, nextObjectId);

      final newPlan = await createPlan(
        planDate: today,
        selections: [PlanSelectionInput(objectId: newObject.objectId)],
      );

      expect(newPlan.plan.planId, nextPlanId);

      expect(newPlan.selections.single.objectId, newObject.objectId);

      await expectForeignKeyIntegrity();
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
