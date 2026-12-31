import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/core/lifecycle/plan_lifecycle_rules.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/database/plan_lifecycle_sql.dart';

void main() {
  const yesterday = '2026-12-30';
  const today = '2026-12-31';
  const tomorrow = '2027-01-01';

  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_lifecycle_sql_test_',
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

  Future<void> insertPlan({
    required int planId,
    required String planDate,
    required int rating,
  }) async {
    await db.insert(DatabaseSchema.planTable, {
      'plan_id': planId,
      'plan_date': planDate,
      'name': 'Plan $planId',
      'rating': rating,
      'created_at': planId,
    }, conflictAlgorithm: ConflictAlgorithm.abort);
  }

  Future<void> seedStandardPlans() async {
    await insertPlan(planId: 1, planDate: yesterday, rating: 0);

    await insertPlan(planId: 2, planDate: yesterday, rating: 4);

    await insertPlan(planId: 3, planDate: today, rating: 0);

    await insertPlan(planId: 4, planDate: today, rating: 5);

    await insertPlan(planId: 5, planDate: tomorrow, rating: 0);
  }

  Future<List<int>> queryPlanIds({
    required String predicate,
    required String referenceDate,
  }) async {
    final rows = await db.query(
      DatabaseSchema.planTable,
      columns: ['plan_id'],
      where: predicate,
      whereArgs: PlanLifecycleSql.arguments(referenceDate),
      orderBy: 'plan_id ASC',
    );

    return rows.map((row) => row['plan_id'] as int).toList(growable: false);
  }

  Future<List<int>> queryHistoricalIds(String referenceDate) {
    return queryPlanIds(
      predicate: PlanLifecycleSql.historical(),
      referenceDate: referenceDate,
    );
  }

  Future<List<int>> queryActiveIds(String referenceDate) {
    return queryPlanIds(
      predicate: PlanLifecycleSql.active(),
      referenceDate: referenceDate,
    );
  }

  group('PlanLifecycleSql', () {
    test('SQL-LC-01: generates historical predicate without alias', () {
      expect(
        PlanLifecycleSql.historical(),
        '(plan_date < ? '
        'OR (plan_date = ? AND rating > 0))',
      );
    });

    test('SQL-LC-02: generates active predicate without alias', () {
      expect(
        PlanLifecycleSql.active(),
        '(plan_date > ? '
        'OR (plan_date = ? AND rating = 0))',
      );
    });

    test('SQL-LC-03: supports valid SQL table aliases', () {
      expect(
        PlanLifecycleSql.historical(alias: 'p'),
        '(p.plan_date < ? '
        'OR (p.plan_date = ? AND p.rating > 0))',
      );

      expect(
        PlanLifecycleSql.active(alias: 'p'),
        '(p.plan_date > ? '
        'OR (p.plan_date = ? AND p.rating = 0))',
      );

      for (final alias in ['p', 'plans', 'p1', '_plan', 'P']) {
        expect(
          PlanLifecycleSql.historical(alias: alias),
          contains('$alias.plan_date'),
        );

        expect(
          PlanLifecycleSql.active(alias: alias),
          contains('$alias.rating'),
        );
      }
    });

    test('SQL-LC-04: returns immutable bound arguments', () {
      final arguments = PlanLifecycleSql.arguments(today);

      expect(arguments, [today, today]);
      expect(arguments.length, 2);

      expect(() => arguments[0] = tomorrow, throwsUnsupportedError);

      expect(() => arguments.add(tomorrow), throwsUnsupportedError);

      expect(PlanLifecycleSql.arguments(tomorrow), [tomorrow, tomorrow]);

      expect(arguments, [today, today]);
    });

    test('SQL-LC-05: rejects invalid reference dates', () {
      const invalidDates = [
        '',
        '2026-2-01',
        '2026-02-29',
        '2026-12-32',
        '0000-01-01',
        '10000-01-01',
        '31/12/2026',
        '2026-12-31T00:00:00',
        '2026-12-31\n',
        '2026-12-31 ',
      ];

      for (final date in invalidDates) {
        expect(
          () => PlanLifecycleSql.arguments(date),
          throwsArgumentError,
          reason: 'Invalid reference date: $date',
        );
      }
    });

    test('SQL-LC-06: rejects invalid SQL table aliases', () {
      const invalidAliases = [
        '',
        ' ',
        '1p',
        'p.name',
        'p-name',
        'p name',
        'p;',
        'p--',
        'p/*',
        'p\n',
        'p"',
        "p'",
        'p OR 1=1',
      ];

      for (final alias in invalidAliases) {
        expect(
          () => PlanLifecycleSql.historical(alias: alias),
          throwsArgumentError,
        );

        expect(
          () => PlanLifecycleSql.active(alias: alias),
          throwsArgumentError,
        );
      }
    });

    test('SQL-LC-07: queries historical plans on SQLite', () async {
      await seedStandardPlans();

      expect(await queryHistoricalIds(today), [1, 2, 4]);
    });

    test('SQL-LC-08: queries active plans on SQLite', () async {
      await seedStandardPlans();

      expect(await queryActiveIds(today), [3, 5]);
    });

    test('SQL-LC-09: Dart and SQL agree for all valid states', () async {
      final expectedHistoricalIds = <int>[];
      final expectedActiveIds = <int>[];

      var planId = 1;

      for (final date in [yesterday, today, tomorrow]) {
        for (var rating = 0; rating <= 5; rating++) {
          if (date == tomorrow && rating > 0) {
            continue;
          }

          await insertPlan(planId: planId, planDate: date, rating: rating);

          if (PlanLifecycleRules.isHistorical(
            planDate: date,
            referenceDate: today,
            rating: rating,
          )) {
            expectedHistoricalIds.add(planId);
          }

          if (PlanLifecycleRules.isActive(
            planDate: date,
            referenceDate: today,
            rating: rating,
          )) {
            expectedActiveIds.add(planId);
          }

          planId++;
        }
      }

      final historicalIds = await queryHistoricalIds(today);
      final activeIds = await queryActiveIds(today);

      expect(historicalIds, expectedHistoricalIds);
      expect(activeIds, expectedActiveIds);

      expect(historicalIds.length, 11);
      expect(activeIds.length, 2);

      expect(historicalIds.toSet().intersection(activeIds.toSet()), isEmpty);

      expect(historicalIds.toSet().union(activeIds.toSet()).length, 13);
    });

    test('SQL-LC-10: lifecycle changes across calendar boundaries', () async {
      await insertPlan(planId: 1, planDate: '2026-12-31', rating: 0);

      await insertPlan(planId: 2, planDate: '2027-01-01', rating: 0);

      await insertPlan(planId: 3, planDate: '2028-02-29', rating: 0);

      expect(await queryHistoricalIds('2026-12-31'), isEmpty);

      expect(await queryActiveIds('2026-12-31'), [1, 2, 3]);

      expect(await queryHistoricalIds('2027-01-01'), [1]);

      expect(await queryActiveIds('2027-01-01'), [2, 3]);

      expect(await queryHistoricalIds('2028-02-29'), [1, 2]);

      expect(await queryActiveIds('2028-02-29'), [3]);

      expect(await queryHistoricalIds('2028-03-01'), [1, 2, 3]);

      expect(await queryActiveIds('2028-03-01'), isEmpty);

      final rows = await db.query(DatabaseSchema.planTable);

      expect(rows.length, 3);
    });

    test('SQL-LC-11: supports JOIN and DELETE subqueries', () async {
      await seedStandardPlans();

      await db.insert(DatabaseSchema.collectionTable, {
        'object_id': 1,
        'group_id': 'clothes',
        'name': 'Test shirt',
        'status': 0,
        'created_at': 1,
      });

      for (var planId = 1; planId <= 5; planId++) {
        await db.insert(DatabaseSchema.selectionTable, {
          'plan_id': planId,
          'object_id': 1,
        });
      }

      final historicalRows = await db.rawQuery(
        '''
          SELECT s.plan_id
          FROM ${DatabaseSchema.selectionTable} AS s
          INNER JOIN ${DatabaseSchema.planTable} AS p
            ON p.plan_id = s.plan_id
          WHERE s.object_id = ?
            AND ${PlanLifecycleSql.historical(alias: 'p')}
          ORDER BY s.plan_id ASC
          ''',
        [1, ...PlanLifecycleSql.arguments(today)],
      );

      expect(historicalRows.map((row) => row['plan_id']).toList(), [1, 2, 4]);

      final deletedCount = await db.transaction((txn) async {
        return txn.rawDelete(
          '''
            DELETE FROM ${DatabaseSchema.selectionTable}
            WHERE object_id = ?
              AND plan_id IN (
                SELECT p.plan_id
                FROM ${DatabaseSchema.planTable} AS p
                WHERE ${PlanLifecycleSql.active(alias: 'p')}
              )
            ''',
          [1, ...PlanLifecycleSql.arguments(today)],
        );
      });

      expect(deletedCount, 2);

      final remainingSelections = await db.query(
        DatabaseSchema.selectionTable,
        orderBy: 'plan_id ASC',
      );

      expect(remainingSelections.map((row) => row['plan_id']).toList(), [
        1,
        2,
        4,
      ]);

      final remainingPlans = await db.query(DatabaseSchema.planTable);

      final remainingObjects = await db.query(DatabaseSchema.collectionTable);

      expect(remainingPlans.length, 5);
      expect(remainingObjects.length, 1);
    });

    test(
      'SQL-LC-12: documents previously rated future plan behavior',
      () async {
        await insertPlan(planId: 1, planDate: today, rating: 4);

        // Valid lifecycle state before the reference date changes.
        expect(
          PlanLifecycleRules.isHistorical(
            planDate: today,
            referenceDate: today,
            rating: 4,
          ),
          isTrue,
        );

        expect(await queryHistoricalIds(today), [1]);

        expect(await queryActiveIds(today), isEmpty);

        // Simulate a backward reference date change.
        // The persisted plan now appears to be a rated future plan.
        expect(
          () => PlanLifecycleRules.isHistorical(
            planDate: today,
            referenceDate: yesterday,
            rating: 4,
          ),
          throwsArgumentError,
        );

        expect(
          () => PlanLifecycleRules.isActive(
            planDate: today,
            referenceDate: yesterday,
            rating: 4,
          ),
          throwsArgumentError,
        );

        // SQL predicates classify persisted records without
        // enforcing strict domain validation.
        expect(await queryHistoricalIds(yesterday), isEmpty);

        expect(await queryActiveIds(yesterday), [1]);

        // Classification must not modify persisted data.
        final rows = await db.query(DatabaseSchema.planTable);

        expect(rows.length, 1);
        expect(rows.single['plan_date'], today);
        expect(rows.single['rating'], 4);
      },
    );
  });
}
