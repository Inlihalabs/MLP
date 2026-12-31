import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/core/validation/domain_validation.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/mappers/sqflite_model_mapper.dart';
import 'package:my_look_planner/data/repositories/collection_repository.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/data/repositories/planning_repository.dart';
import 'package:my_look_planner/models/collection_object.dart';
import 'package:my_look_planner/models/daily_plan.dart';
import 'package:my_look_planner/models/plan_details.dart';
import 'package:my_look_planner/models/plan_selection.dart';
import 'package:my_look_planner/models/plan_selection_input.dart';
import 'package:my_look_planner/models/system_group.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late MetadataRepository metadataRepository;
  late CollectionRepository collectionRepository;
  late PlanningRepository repository;

  const today = '2026-12-31';
  const tomorrow = '2027-01-01';
  const yesterday = '2026-12-30';

  const objectCounter = DatabaseSchema.nextObjectIdKey;
  const planCounter = DatabaseSchema.nextPlanIdKey;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_planning_repository_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'planning_test.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
    );

    await appDatabase.open();

    metadataRepository = MetadataRepository(appDatabase);

    collectionRepository = CollectionRepository(
      appDatabase,
      metadataRepository,
    );

    repository = PlanningRepository(appDatabase, metadataRepository);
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

  Future<CollectionObject> createObject({
    SystemGroup group = SystemGroup.clothes,
    String name = 'Test Object',
  }) {
    return collectionRepository.createObject(group: group, name: name);
  }

  Future<PlanDetails> createPlan({
    String date = today,
    String referenceDate = today,
    String name = 'Test Plan',
    String? note,
    int rating = 0,
    List<PlanSelectionInput> selections = const [],
  }) {
    return repository.createPlan(
      planDate: date,
      referenceDate: referenceDate,
      name: name,
      note: note,
      rating: rating,
      selections: selections,
    );
  }

  Future<List<Map<String, Object?>>> readPlans() {
    return appDatabase.database.query(
      DatabaseSchema.planTable,
      orderBy: 'plan_id ASC',
    );
  }

  Future<List<Map<String, Object?>>> readSelections() {
    return appDatabase.database.query(
      DatabaseSchema.selectionTable,
      orderBy: 'plan_id ASC, object_id ASC',
    );
  }

  List<int> planIds(List<PlanDetails> details) {
    return details.map((item) => item.plan.planId).toList();
  }

  List<int> selectionIds(PlanDetails details) {
    return details.selections.map((item) => item.objectId).toList();
  }

  Future<void> expectCounters({required String plan, String? object}) async {
    expect(await metadataRepository.requireValue(planCounter), plan);

    if (object != null) {
      expect(await metadataRepository.requireValue(objectCounter), object);
    }
  }

  Future<void> expectNoPlans() async {
    expect(await readPlans(), isEmpty);
    expect(await readSelections(), isEmpty);
    await expectCounters(plan: '1');
  }

  void expectSameDetails(PlanDetails actual, PlanDetails expected) {
    expect(
      SqfliteModelMapper.planToRow(actual.plan),
      SqfliteModelMapper.planToRow(expected.plan),
    );

    expect(
      actual.selections.map(SqfliteModelMapper.selectionToRow).toList(),
      expected.selections.map(SqfliteModelMapper.selectionToRow).toList(),
    );
  }

  // Test-only lifecycle fixtures.
  //
  // Production lifecycle operations belong to B.06.

  Future<void> forceObjectEnded(int objectId) async {
    final count = await appDatabase.database.update(
      DatabaseSchema.collectionTable,
      {'status': 1},
      where: 'object_id = ?',
      whereArgs: [objectId],
    );

    expect(count, 1);
  }

  Future<void> forceGroupDisabled(SystemGroup group) async {
    final count = await appDatabase.database.update(
      DatabaseSchema.configurationTable,
      {'enabled': 0},
      where: 'group_id = ?',
      whereArgs: [group.id],
    );

    expect(count, 1);
  }

  Future<void> forcePlanCounter(String value) async {
    final count = await appDatabase.database.update(
      DatabaseSchema.metadataTable,
      {'value': value},
      where: 'key = ?',
      whereArgs: [planCounter],
    );

    expect(count, 1);
  }

  String formatDate(DateTime date) {
    final year = date.year.toString().padLeft(4, '0');
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');

    return '$year-$month-$day';
  }

  // --------------------------------------------------
  // Aggregate models
  // --------------------------------------------------

  group('Aggregate models', () {
    test('PRT-01 - PlanDetails defensively copies its selections', () {
      const plan = DailyPlan(
        planId: 1,
        planDate: today,
        name: 'Test Plan',
        createdAt: 1000,
      );

      final source = <PlanSelection>[
        const PlanSelection(planId: 1, objectId: 2),
      ];

      final details = PlanDetails(plan: plan, selections: source);

      source.clear();

      expect(details.plan, same(plan));
      expect(details.selections.length, 1);
      expect(details.selections.single.objectId, 2);

      expect(() => details.selections.clear(), throwsUnsupportedError);

      expect(
        () =>
            details.selections.add(const PlanSelection(planId: 1, objectId: 3)),
        throwsUnsupportedError,
      );
    });

    test('PRT-02 - PlanSelectionInput preserves typed values', () {
      const minimal = PlanSelectionInput(objectId: 1);

      expect(minimal.objectId, 1);
      expect(minimal.serviceCost, isNull);
      expect(minimal.serviceCurrency, isNull);

      const full = PlanSelectionInput(
        objectId: 2,
        serviceCost: 150000000,
        serviceCurrency: 'VND',
      );

      expect(full.objectId, 2);
      expect(full.serviceCost, 150000000);
      expect(full.serviceCurrency, 'VND');
    });

    test('PRT-03 - Capture selection inputs before async writes', () async {
      final first = await createObject();
      final second = await createObject();

      final inputs = <PlanSelectionInput>[
        PlanSelectionInput(objectId: first.objectId),
        PlanSelectionInput(objectId: second.objectId),
      ];

      final pending = createPlan(selections: inputs);

      inputs.clear();

      final created = await pending;

      expect(selectionIds(created), [first.objectId, second.objectId]);

      expectSameDetails(
        await repository.requirePlan(created.plan.planId),
        created,
      );
    });
  });

  // --------------------------------------------------
  // Plan retrieval and calendar queries
  // --------------------------------------------------

  group('Plan retrieval and calendar queries', () {
    test('PRT-04 - Read empty planning data', () async {
      expect(await repository.getPlansForDate(today), isEmpty);

      expect(
        await repository.getTodayTomorrow(today: today, tomorrow: tomorrow),
        isEmpty,
      );

      expect(
        await repository.getPlansForDateRange(
          fromDate: yesterday,
          toDate: tomorrow,
        ),
        isEmpty,
      );

      await expectNoPlans();
    });

    test('PRT-05 - Retrieve an existing plan aggregate', () async {
      final object = await createObject();

      final created = await createPlan(
        name: 'Existing Plan',
        note: 'Existing note',
        selections: [PlanSelectionInput(objectId: object.objectId)],
      );

      final optional = await repository.getPlan(created.plan.planId);

      expect(optional, isNotNull);
      expectSameDetails(optional!, created);

      expectSameDetails(
        await repository.requirePlan(created.plan.planId),
        created,
      );
    });

    test('PRT-06 - Handle missing and invalid plan IDs', () async {
      expect(await repository.getPlan(999), isNull);

      await expectLater(repository.requirePlan(999), throwsStateError);

      for (final id in [0, -1, -999]) {
        await expectLater(repository.getPlan(id), throwsArgumentError);

        await expectLater(repository.requirePlan(id), throwsArgumentError);
      }
    });

    test('PRT-07 - Retrieve plans for an exact date', () async {
      await createPlan(date: yesterday);

      final first = await createPlan(name: 'First');
      final second = await createPlan(name: 'Second');

      await createPlan(date: tomorrow);

      final details = await repository.getPlansForDate(today);

      expect(planIds(details), [first.plan.planId, second.plan.planId]);

      expect(() => details.clear(), throwsUnsupportedError);
    });

    test('PRT-08 - Retrieve Today and Tomorrow across year boundary', () async {
      final next = await createPlan(date: tomorrow);

      await createPlan(date: yesterday);

      final current = await createPlan(date: today);

      await createPlan(date: '2027-01-02');

      final details = await repository.getTodayTomorrow(
        today: today,
        tomorrow: tomorrow,
      );

      expect(planIds(details), [current.plan.planId, next.plan.planId]);
    });

    test('PRT-09 - Retrieve inclusive calendar date ranges', () async {
      await createPlan(date: '2026-12-29');

      final last = await createPlan(date: tomorrow);
      final first = await createPlan(date: yesterday);
      final middle = await createPlan(date: today);

      await createPlan(date: '2027-01-02');

      final details = await repository.getPlansForDateRange(
        fromDate: yesterday,
        toDate: tomorrow,
      );

      expect(planIds(details), [
        first.plan.planId,
        middle.plan.planId,
        last.plan.planId,
      ]);

      final singleDate = await repository.getPlansForDateRange(
        fromDate: today,
        toDate: today,
      );

      expect(planIds(singleDate), [middle.plan.planId]);
    });

    test('PRT-10 - Validate calendar query inputs', () async {
      for (final invalid in [
        '',
        '2026-2-01',
        '2026-02-29',
        '2026-13-01',
        '0000-01-01',
      ]) {
        await expectLater(
          repository.getPlansForDate(invalid),
          throwsArgumentError,
        );

        await expectLater(
          repository.getPlansForDateRange(fromDate: invalid, toDate: today),
          throwsArgumentError,
        );

        await expectLater(
          repository.getTodayTomorrow(today: invalid, tomorrow: tomorrow),
          throwsArgumentError,
        );
      }

      await expectLater(
        repository.getPlansForDateRange(fromDate: tomorrow, toDate: today),
        throwsArgumentError,
      );

      for (final invalidTomorrow in [
        yesterday,
        today,
        '2027-01-02',
        '2027-02-30',
      ]) {
        await expectLater(
          repository.getTodayTomorrow(today: today, tomorrow: invalidTomorrow),
          throwsArgumentError,
        );
      }

      expect(
        await repository.getTodayTomorrow(
          today: '2028-02-28',
          tomorrow: '2028-02-29',
        ),
        isEmpty,
      );

      expect(
        await repository.getTodayTomorrow(
          today: '2028-02-29',
          tomorrow: '2028-03-01',
        ),
        isEmpty,
      );
    });

    test(
      'PRT-11 - Preserve deterministic plan and selection ordering',
      () async {
        final firstObject = await createObject();
        final secondObject = await createObject();
        final thirdObject = await createObject();

        final first = await createPlan(
          name: 'Zulu',
          selections: [
            PlanSelectionInput(objectId: thirdObject.objectId),
            PlanSelectionInput(objectId: firstObject.objectId),
            PlanSelectionInput(objectId: secondObject.objectId),
          ],
        );

        final second = await createPlan(name: 'Alpha');
        final third = await createPlan(name: 'Bravo');

        final db = appDatabase.database;

        // Force deterministic timestamp ties.

        await db.update(DatabaseSchema.planTable, {'created_at': 2000});

        await db.update(
          DatabaseSchema.planTable,
          {'created_at': 1000},
          where: 'plan_id = ?',
          whereArgs: [third.plan.planId],
        );

        final details = await repository.getPlansForDate(today);

        expect(planIds(details), [
          third.plan.planId,
          first.plan.planId,
          second.plan.planId,
        ]);

        expect(selectionIds(details[1]), [
          firstObject.objectId,
          secondObject.objectId,
          thirdObject.objectId,
        ]);

        expect(details[0].selections, isEmpty);
        expect(details[2].selections, isEmpty);
      },
    );
  });

  // --------------------------------------------------
  // Bounded aggregate loading
  // --------------------------------------------------

  group('Bounded aggregate loading', () {
    test('PRT-12 - Load more than 500 plans across query batches', () async {
      const count = 1001;

      final firstObject = await createObject();
      final secondObject = await createObject();

      final db = appDatabase.database;
      final startDate = DateTime.utc(2024, 1, 1);

      // Efficient test-only fixture.
      // Five plans maximum per calendar day.

      await db.transaction((txn) async {
        final batch = txn.batch();

        for (var i = 0; i < count; i++) {
          final id = i + 1;

          final date = formatDate(startDate.add(Duration(days: i ~/ 5)));

          batch.insert(DatabaseSchema.planTable, {
            'plan_id': id,
            'plan_date': date,
            'name': 'Fixture Plan $id',
            'rating': 0,
            'created_at': 1000,
          });

          // Preserve some valid empty plans.

          if (id % 10 != 0) {
            batch.insert(DatabaseSchema.selectionTable, {
              'plan_id': id,
              'object_id': secondObject.objectId,
            });

            batch.insert(DatabaseSchema.selectionTable, {
              'plan_id': id,
              'object_id': firstObject.objectId,
            });
          }
        }

        batch.update(
          DatabaseSchema.metadataTable,
          {'value': '${count + 1}'},
          where: 'key = ?',
          whereArgs: [planCounter],
        );

        await batch.commit(noResult: true);
      });

      final details = await repository.getPlansForDateRange(
        fromDate: '2024-01-01',
        toDate: '2024-12-31',
      );

      expect(details.length, count);

      expect(planIds(details), List.generate(count, (index) => index + 1));

      for (final detail in details) {
        final id = detail.plan.planId;

        if (id % 10 == 0) {
          expect(detail.selections, isEmpty);
        } else {
          expect(selectionIds(detail), [
            firstObject.objectId,
            secondObject.objectId,
          ]);

          expect(
            detail.selections.every((selection) => selection.planId == id),
            isTrue,
          );
        }
      }

      await expectCounters(plan: '1002', object: '3');
    });

    test('PRT-13 - Validate more than 500 selected objects', () async {
      const count = 1001;

      final db = appDatabase.database;

      // Efficient test-only collection fixture.

      await db.transaction((txn) async {
        final batch = txn.batch();

        for (var id = 1; id <= count; id++) {
          batch.insert(DatabaseSchema.collectionTable, {
            'object_id': id,
            'group_id': SystemGroup.clothes.id,
            'name': 'Fixture Object $id',
            'status': 0,
            'created_at': 1000,
          });
        }

        batch.update(
          DatabaseSchema.metadataTable,
          {'value': '${count + 1}'},
          where: 'key = ?',
          whereArgs: [objectCounter],
        );

        await batch.commit(noResult: true);
      });

      final inputs = List.generate(
        count,
        (index) => PlanSelectionInput(objectId: count - index),
      );

      final created = await createPlan(selections: inputs);

      expect(created.selections.length, count);

      expect(selectionIds(created), List.generate(count, (index) => index + 1));

      expectSameDetails(
        await repository.requirePlan(created.plan.planId),
        created,
      );

      expect((await readSelections()).length, count);

      // Reject a missing object in a later query batch.

      await expectLater(
        createPlan(
          selections: [...inputs, const PlanSelectionInput(objectId: 999999)],
        ),
        throwsStateError,
      );

      expect((await readPlans()).length, 1);
      expect((await readSelections()).length, count);

      await expectCounters(plan: '2', object: '1002');
    });
  });

  // --------------------------------------------------
  // Plan creation
  // --------------------------------------------------

  group('Plan creation', () {
    test('PRT-14 - Create a minimal empty plan', () async {
      final before = DateTime.now().millisecondsSinceEpoch;

      final created = await createPlan();

      final after = DateTime.now().millisecondsSinceEpoch;

      expect(created.plan.planId, 1);
      expect(created.plan.planDate, today);
      expect(created.plan.name, 'Test Plan');
      expect(created.plan.note, isNull);
      expect(created.plan.rating, 0);
      expect(created.selections, isEmpty);

      expect(created.plan.createdAt, inInclusiveRange(before, after));

      expectSameDetails(await repository.requirePlan(1), created);

      await expectCounters(plan: '2', object: '1');
    });

    test('PRT-15 - Preserve Unicode and optional plan fields', () async {
      const name = '  Outfit 👩‍💻 日本語  ';
      const note = '  Ghi chú\nSecond line  ';

      final created = await createPlan(name: name, note: note, rating: 5);

      expect(created.plan.name, name);
      expect(created.plan.note, note);
      expect(created.plan.rating, 5);
      expect(created.plan.isRated, isTrue);

      expectSameDetails(await repository.requirePlan(1), created);
    });

    test('PRT-16 - Create a partial plan with one selection', () async {
      final object = await createObject();

      final created = await createPlan(
        selections: [PlanSelectionInput(objectId: object.objectId)],
      );

      final selection = created.selections.single;

      expect(selection.planId, created.plan.planId);
      expect(selection.objectId, object.objectId);
      expect(selection.serviceCost, isNull);
      expect(selection.serviceCurrency, isNull);

      expectSameDetails(await repository.requirePlan(1), created);
    });

    test('PRT-17 - Allow multiple objects from the same group', () async {
      final first = await createObject(name: 'White shirt');
      final second = await createObject(name: 'Black jeans');
      final third = await createObject(name: 'Jacket');

      final created = await createPlan(
        selections: [
          PlanSelectionInput(objectId: third.objectId),
          PlanSelectionInput(objectId: first.objectId),
          PlanSelectionInput(objectId: second.objectId),
        ],
      );

      expect(selectionIds(created), [
        first.objectId,
        second.objectId,
        third.objectId,
      ]);

      expectSameDetails(await repository.requirePlan(1), created);
    });

    test('PRT-18 - Create a plan using all ten system groups', () async {
      final inputs = <PlanSelectionInput>[];

      for (final group in SystemGroup.values) {
        final object = await createObject(
          group: group,
          name: 'Object ${group.id}',
        );

        inputs.add(
          PlanSelectionInput(
            objectId: object.objectId,
            serviceCost: group.isStyle ? 150000000 : null,
            serviceCurrency: group.isStyle ? 'VND' : null,
          ),
        );
      }

      final created = await createPlan(selections: inputs.reversed.toList());

      expect(created.selections.length, 10);

      expect(selectionIds(created), List.generate(10, (index) => index + 1));

      expect(
        created.selections
            .where((selection) => selection.serviceCost != null)
            .length,
        4,
      );

      expectSameDetails(await repository.requirePlan(1), created);

      await expectCounters(plan: '2', object: '11');
    });

    test('PRT-19 - Create past, present and future plans', () async {
      final past = await createPlan(date: yesterday, rating: 4);

      final present = await createPlan(date: today, rating: 5);

      final future = await createPlan(date: tomorrow);

      expect(past.plan.rating, 4);
      expect(present.plan.rating, 5);
      expect(future.plan.rating, 0);

      expect(
        planIds(
          await repository.getPlansForDateRange(
            fromDate: yesterday,
            toDate: tomorrow,
          ),
        ),
        [1, 2, 3],
      );

      await expectCounters(plan: '4');
    });
  });

  // --------------------------------------------------
  // Domain validation
  // --------------------------------------------------

  group('Domain validation', () {
    test('PRT-20 - Reject invalid names without consuming IDs', () async {
      for (final name in [
        '',
        ' ',
        '\n\t',
        List.filled(41, 'a').join(),
        List.filled(41, '👩‍💻').join(),
      ]) {
        await expectLater(createPlan(name: name), throwsArgumentError);
      }

      await expectNoPlans();
    });

    test('PRT-21 - Enforce grapheme-safe name and note limits', () async {
      final name = List.filled(40, '👩‍💻').join();
      final note = List.filled(320, '🇻🇳').join();

      final created = await createPlan(name: name, note: note);

      expect(created.plan.name, name);
      expect(created.plan.note, note);

      await expectLater(
        createPlan(note: List.filled(321, '🇻🇳').join()),
        throwsArgumentError,
      );

      expect((await readPlans()).length, 1);

      await expectCounters(plan: '2');
    });

    test('PRT-22 - Reject invalid plan and reference dates', () async {
      for (final date in [
        '',
        '2026-2-01',
        '2026-02-29',
        '2026-04-31',
        '2026-13-01',
        '0000-01-01',
        '2026-12-31 ',
        '2026-12-31T00:00:00',
      ]) {
        await expectLater(createPlan(date: date), throwsArgumentError);

        await expectLater(createPlan(referenceDate: date), throwsArgumentError);
      }

      await expectNoPlans();
    });

    test('PRT-23 - Validate rating boundaries', () async {
      for (final rating in [-1, 6, 999]) {
        await expectLater(createPlan(rating: rating), throwsArgumentError);
      }

      await expectNoPlans();

      for (var rating = 0; rating <= 5; rating++) {
        final date = formatDate(
          DateTime.utc(2026, 12, 20).add(Duration(days: rating)),
        );

        final created = await createPlan(date: date, rating: rating);

        expect(created.plan.rating, rating);
      }

      await expectCounters(plan: '7');
    });

    test('PRT-24 - Reject every nonzero future rating', () async {
      for (var rating = 1; rating <= 5; rating++) {
        await expectLater(
          createPlan(date: tomorrow, rating: rating),
          throwsArgumentError,
        );
      }

      await expectNoPlans();

      final created = await createPlan(date: tomorrow, rating: 0);

      expect(created.plan.planId, 1);
      expect(created.plan.rating, 0);
    });

    test('PRT-25 - Reject invalid selection IDs and duplicates', () async {
      final object = await createObject();

      for (final id in [0, -1, -999]) {
        await expectLater(
          createPlan(selections: [PlanSelectionInput(objectId: id)]),
          throwsArgumentError,
        );
      }

      await expectLater(
        createPlan(
          selections: [
            PlanSelectionInput(objectId: object.objectId),
            PlanSelectionInput(objectId: object.objectId),
          ],
        ),
        throwsArgumentError,
      );

      await expectNoPlans();

      await expectCounters(object: '2', plan: '1');
    });
  });

  // --------------------------------------------------
  // Selection business rules
  // --------------------------------------------------

  group('Selection business rules', () {
    test('PRT-26 - Reject nonexistent selected objects', () async {
      final object = await createObject();

      await expectLater(
        createPlan(
          selections: [
            PlanSelectionInput(objectId: object.objectId),
            const PlanSelectionInput(objectId: 999),
          ],
        ),
        throwsStateError,
      );

      await expectNoPlans();
    });

    test('PRT-27 - Reject ended objects for every new plan date', () async {
      final object = await createObject();

      await forceObjectEnded(object.objectId);

      for (final date in [yesterday, today, tomorrow]) {
        await expectLater(
          createPlan(
            date: date,
            selections: [PlanSelectionInput(objectId: object.objectId)],
          ),
          throwsStateError,
        );
      }

      await expectNoPlans();
    });

    test('PRT-28 - Reject objects in disabled groups', () async {
      final object = await createObject(group: SystemGroup.hair);

      await forceGroupDisabled(SystemGroup.hair);

      for (final date in [yesterday, today, tomorrow]) {
        await expectLater(
          createPlan(
            date: date,
            selections: [PlanSelectionInput(objectId: object.objectId)],
          ),
          throwsStateError,
        );
      }

      await expectNoPlans();
    });

    test('PRT-29 - Reject service information for every item group', () async {
      final combinations = <(int?, String?)>[
        (null, 'VND'),
        (0, 'VND'),
        (1000, 'VND'),
      ];

      for (final group in SystemGroup.values.where((group) => group.isItem)) {
        final object = await createObject(group: group);

        for (final (cost, currency) in combinations) {
          await expectLater(
            createPlan(
              selections: [
                PlanSelectionInput(
                  objectId: object.objectId,
                  serviceCost: cost,
                  serviceCurrency: currency,
                ),
              ],
            ),
            throwsArgumentError,
          );
        }
      }

      await expectNoPlans();

      await expectCounters(plan: '1', object: '7');
    });

    test('PRT-30 - Accept valid style monetary combinations', () async {
      final object = await createObject(group: SystemGroup.hair);

      final combinations = <(int?, String?)>[
        (null, null),
        (null, 'VND'),
        (0, 'VND'),
        (150000000, 'VND'),
        (DomainValidation.maxMonetaryValue, 'USD'),
      ];

      for (final (cost, currency) in combinations) {
        final created = await createPlan(
          selections: [
            PlanSelectionInput(
              objectId: object.objectId,
              serviceCost: cost,
              serviceCurrency: currency,
            ),
          ],
        );

        expect(created.selections.single.serviceCost, cost);

        expect(created.selections.single.serviceCurrency, currency);

        expectSameDetails(
          await repository.requirePlan(created.plan.planId),
          created,
        );
      }

      await expectCounters(plan: '6');
    });

    test('PRT-31 - Reject invalid style monetary combinations', () async {
      final object = await createObject(group: SystemGroup.nails);

      final combinations = <(int?, String?)>[
        (-1, 'VND'),
        (DomainValidation.maxMonetaryValue + 1, 'VND'),
        (0, null),
        (1000, null),
        (1000, ''),
        (1000, ' '),
        (null, ''),
        (1000, List.filled(13, 'a').join()),
        (null, List.filled(13, '🇻🇳').join()),
      ];

      for (final (cost, currency) in combinations) {
        await expectLater(
          createPlan(
            selections: [
              PlanSelectionInput(
                objectId: object.objectId,
                serviceCost: cost,
                serviceCurrency: currency,
              ),
            ],
          ),
          throwsArgumentError,
        );
      }

      await expectNoPlans();
    });

    test('PRT-32 - Preserve historical references during reads', () async {
      final endedObject = await createObject(group: SystemGroup.clothes);

      final disabledObject = await createObject(group: SystemGroup.hair);

      final created = await createPlan(
        date: yesterday,
        rating: 5,
        selections: [
          PlanSelectionInput(objectId: endedObject.objectId),
          PlanSelectionInput(
            objectId: disabledObject.objectId,
            serviceCost: 150000000,
            serviceCurrency: 'VND',
          ),
        ],
      );

      await forceObjectEnded(endedObject.objectId);
      await forceGroupDisabled(SystemGroup.hair);

      expectSameDetails(
        await repository.requirePlan(created.plan.planId),
        created,
      );

      expectSameDetails(
        (await repository.getPlansForDate(yesterday)).single,
        created,
      );

      expectSameDetails(
        (await repository.getPlansForDateRange(
          fromDate: yesterday,
          toDate: today,
        )).single,
        created,
      );
    });
  });

  // --------------------------------------------------
  // Daily capacity and concurrency
  // --------------------------------------------------

  group('Daily capacity and concurrency', () {
    test('PRT-33 - Accept five plans and reject the sixth', () async {
      for (var i = 1; i <= 5; i++) {
        final created = await createPlan(name: 'Plan $i');

        expect(created.plan.planId, i);
      }

      final before = await readPlans();

      await expectLater(createPlan(name: 'Rejected Plan'), throwsStateError);

      expect(await readPlans(), before);

      expect((await repository.getPlansForDate(today)).length, 5);

      await expectCounters(plan: '6');
    });

    test('PRT-34 - Maintain independent daily capacities', () async {
      for (final date in [yesterday, today, tomorrow]) {
        for (var i = 1; i <= 5; i++) {
          await createPlan(date: date, name: 'Plan $i');
        }

        await expectLater(createPlan(date: date), throwsStateError);

        expect((await repository.getPlansForDate(date)).length, 5);
      }

      expect((await readPlans()).length, 15);

      await expectCounters(plan: '16');
    });

    test('PRT-35 - Enforce capacity under concurrent creation', () async {
      const requestCount = 20;

      final object = await createObject();

      final requests = List.generate(requestCount, (index) async {
        try {
          return await createPlan(
            name: 'Concurrent Plan $index',
            selections: [PlanSelectionInput(objectId: object.objectId)],
          );
        } on StateError catch (error) {
          expect(error.message, contains('Daily plan limit reached'));

          return null;
        }
      });

      final results = await Future.wait(requests);

      final accepted = results.whereType<PlanDetails>().toList();

      expect(accepted.length, 5);

      expect(results.where((result) => result == null).length, 15);

      expect(planIds(accepted)..sort(), [1, 2, 3, 4, 5]);

      expect((await readPlans()).length, 5);
      expect((await readSelections()).length, 5);

      for (final detail in accepted) {
        expectSameDetails(
          await repository.requirePlan(detail.plan.planId),
          detail,
        );
      }

      await expectCounters(plan: '6', object: '2');
    });
  });

  // --------------------------------------------------
  // Atomic integrity and persistence
  // --------------------------------------------------

  group('Atomic integrity and persistence', () {
    test(
      'PRT-36 - Roll back plan and counter after selection insert failure',
      () async {
        final first = await createObject();
        final second = await createObject();

        final db = appDatabase.database;

        // Test-only failure injection.
        //
        // Reject the second selection after the plan
        // and first selection have been inserted.

        await db.execute('''
        CREATE TRIGGER test_reject_plan_selection
        BEFORE INSERT ON ${DatabaseSchema.selectionTable}
        WHEN NEW.object_id = ${second.objectId}
        BEGIN
          SELECT RAISE(
            ABORT,
            'Simulated selection insertion failure'
          );
        END
      ''');

        final inputs = [
          PlanSelectionInput(objectId: first.objectId),
          PlanSelectionInput(objectId: second.objectId),
        ];

        try {
          await expectLater(
            createPlan(selections: inputs),
            throwsA(isA<DatabaseException>()),
          );

          await expectNoPlans();

          await expectCounters(plan: '1', object: '3');
        } finally {
          await db.execute('DROP TRIGGER test_reject_plan_selection');
        }

        final created = await createPlan(selections: inputs);

        expect(created.plan.planId, 1);
        expect(created.selections.length, 2);

        expect((await readPlans()).length, 1);
        expect((await readSelections()).length, 2);

        await expectCounters(plan: '2', object: '3');
      },
    );

    test(
      'PRT-37 - Reject invalid counters and plan identity collisions',
      () async {
        final original = await createPlan();

        final before = await readPlans();

        for (final invalid in [
          '0',
          '-1',
          '001',
          'abc',
          '9223372036854775808',
          MetadataRepository.maxEntityId.toString(),
        ]) {
          await forcePlanCounter(invalid);

          await expectLater(createPlan(), throwsStateError);

          expect(await readPlans(), before);
          expect(await readSelections(), isEmpty);

          await expectCounters(plan: invalid);
        }

        await forcePlanCounter('1');

        await expectLater(
          createPlan(name: 'Conflicting Plan'),
          throwsA(isA<DatabaseException>()),
        );

        expect(await readPlans(), before);

        expectSameDetails(await repository.requirePlan(1), original);

        await expectCounters(plan: '1');
      },
    );

    test(
      'PRT-38 - Preserve plan data and monotonic IDs after reopen',
      () async {
        final object = await createObject();

        final first = await createPlan(
          selections: [PlanSelectionInput(objectId: object.objectId)],
        );

        final second = await createPlan();

        // Test-only deletion.
        // Production deletion belongs to B.06.

        await appDatabase.database.delete(
          DatabaseSchema.planTable,
          where: 'plan_id = ?',
          whereArgs: [second.plan.planId],
        );

        await appDatabase.close();
        await appDatabase.open();

        metadataRepository = MetadataRepository(appDatabase);

        repository = PlanningRepository(appDatabase, metadataRepository);

        expectSameDetails(
          await repository.requirePlan(first.plan.planId),
          first,
        );

        expect(await repository.getPlan(second.plan.planId), isNull);

        final third = await createPlan();

        expect(third.plan.planId, 3);

        expect(planIds(await repository.getPlansForDate(today)), [1, 3]);

        await expectCounters(plan: '4', object: '2');
      },
    );

    test('PRT-39 - Preserve collection and configuration data', () async {
      final item = await createObject();

      final style = await createObject(group: SystemGroup.hair);

      final db = appDatabase.database;

      final beforeObjects = await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id ASC',
      );

      final beforeConfigurations = await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      );

      final created = await createPlan(
        selections: [
          PlanSelectionInput(objectId: item.objectId),
          PlanSelectionInput(
            objectId: style.objectId,
            serviceCost: 150000000,
            serviceCurrency: 'VND',
          ),
        ],
      );

      expect(created.selections.length, 2);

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

      await expectCounters(plan: '2', object: '3');
    });

    test('PRT-40 - Reject operations when database is closed', () async {
      await appDatabase.close();

      await expectLater(repository.getPlan(1), throwsStateError);

      await expectLater(repository.requirePlan(1), throwsStateError);

      await expectLater(repository.getPlansForDate(today), throwsStateError);

      await expectLater(
        repository.getTodayTomorrow(today: today, tomorrow: tomorrow),
        throwsStateError,
      );

      await expectLater(
        repository.getPlansForDateRange(fromDate: yesterday, toDate: tomorrow),
        throwsStateError,
      );

      await expectLater(createPlan(), throwsStateError);

      await appDatabase.open();

      await expectNoPlans();
    });
  });
}
