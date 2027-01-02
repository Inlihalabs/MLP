import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/core/time/reference_date_provider.dart';
import 'package:my_look_planner/core/validation/domain_validation.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/group_configuration_repository.dart';
import 'package:my_look_planner/models/group_configuration.dart';
import 'package:my_look_planner/models/system_group.dart';
import 'package:my_look_planner/settings/group_configuration_state.dart';

// --------------------------------------------------
// Controlled repository
// --------------------------------------------------

class ControlledGroupRepository extends GroupConfigurationRepository {
  ControlledGroupRepository(super.appDatabase);

  bool failRead = false;
  bool failMutation = false;
  bool failRefreshAfterCommit = false;
  bool blockNextMutation = false;

  int readAttempts = 0;

  final List<(SystemGroup, bool, String?)> mutationAttempts = [];

  final Completer<void> mutationStarted = Completer<void>();

  final Completer<void> mutationRelease = Completer<void>();

  @override
  Future<List<GroupConfiguration>> getAllConfigurations() async {
    readAttempts++;

    if (failRead) {
      throw StateError('Simulated configuration read failure.');
    }

    return super.getAllConfigurations();
  }

  Future<void> _beforeMutation() async {
    if (blockNextMutation) {
      blockNextMutation = false;

      mutationStarted.complete();

      await mutationRelease.future;
    }

    if (failMutation) {
      throw StateError('Simulated group mutation failure.');
    }
  }

  void _afterCommit() {
    if (failRefreshAfterCommit) {
      failRefreshAfterCommit = false;

      failRead = true;
    }
  }

  @override
  Future<void> enableGroup(SystemGroup group) async {
    mutationAttempts.add((group, true, null));

    await _beforeMutation();

    await super.enableGroup(group);

    _afterCommit();
  }

  @override
  Future<void> disableGroup({
    required SystemGroup group,
    required String referenceDate,
  }) async {
    mutationAttempts.add((group, false, referenceDate));

    await _beforeMutation();

    await super.disableGroup(group: group, referenceDate: referenceDate);

    _afterCommit();
  }

  void releaseMutation() {
    if (!mutationRelease.isCompleted) {
      mutationRelease.complete();
    }
  }
}

// --------------------------------------------------
// Controlled reference date provider
// --------------------------------------------------

class ControlledReferenceDate {
  String value = '2027-01-01';

  int calls = 0;

  bool fail = false;

  bool blockNextRequest = false;

  final Completer<void> requestStarted = Completer<void>();

  final Completer<void> requestRelease = Completer<void>();

  Future<String> resolve() async {
    calls++;

    if (blockNextRequest) {
      blockNextRequest = false;

      requestStarted.complete();

      await requestRelease.future;
    }

    if (fail) {
      throw StateError('Simulated reference date failure.');
    }

    return value;
  }

  void releaseRequest() {
    if (!requestRelease.isCompleted) {
      requestRelease.complete();
    }
  }
}

// --------------------------------------------------
// Tests
// --------------------------------------------------

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late AppDatabase appDatabase;

  late GroupConfigurationRepository realRepository;
  late ControlledGroupRepository repository;

  late ControlledReferenceDate referenceDate;

  late GroupConfigurationState state;

  late bool stateDisposed;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_group_configuration_state_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'mlp.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
      onValidate: DatabaseSchema.validateSystemData,
    );

    await appDatabase.open();

    realRepository = GroupConfigurationRepository(appDatabase);

    repository = ControlledGroupRepository(appDatabase);

    referenceDate = ControlledReferenceDate();

    state = GroupConfigurationState(
      repository: repository,
      referenceDateProvider: referenceDate.resolve,
      initialConfigurations: await realRepository.getAllConfigurations(),
    );

    stateDisposed = false;
  });

  void disposeState() {
    if (!stateDisposed) {
      state.dispose();

      stateDisposed = true;
    }
  }

  Future<void> recreateState() async {
    disposeState();

    state = GroupConfigurationState(
      repository: repository,
      referenceDateProvider: referenceDate.resolve,
      initialConfigurations: await realRepository.getAllConfigurations(),
    );

    stateDisposed = false;
  }

  Future<void> expectGroup(SystemGroup group, bool enabled) async {
    expect(state.isGroupEnabled(group), enabled);

    expect(await realRepository.isGroupEnabled(group), enabled);
  }

  tearDown(() async {
    repository.releaseMutation();

    referenceDate.releaseRequest();

    disposeState();

    await appDatabase.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  // --------------------------------------------------
  // Initial snapshot
  // --------------------------------------------------

  test('GCT-01 - Fresh initial snapshot', () {
    expect(state.configurations.length, 10);

    expect(state.enabledCount, 10);

    expect(state.enabledGroups, SystemGroup.values);

    expect(state.disabledGroups, isEmpty);

    expect(state.isSynchronized, isTrue);

    expect(state.isBusy, isFalse);

    expect(state.canMutate, isTrue);
  });

  test('GCT-02 - Existing disabled groups', () async {
    await realRepository.disableGroup(
      group: SystemGroup.hair,
      referenceDate: referenceDate.value,
    );

    await recreateState();

    expect(state.enabledCount, 9);

    expect(state.disabledGroups, [SystemGroup.hair]);

    expect(state.isGroupEnabled(SystemGroup.hair), isFalse);

    expect(state.isSynchronized, isTrue);
  });

  test('GCT-03 - Immutable configurations', () {
    expect(() => state.configurations.clear(), throwsUnsupportedError);
  });

  test('GCT-04 - Immutable group lists', () {
    expect(() => state.enabledGroups.clear(), throwsUnsupportedError);

    expect(
      () => state.disabledGroups.add(SystemGroup.hair),
      throwsUnsupportedError,
    );
  });

  test('GCT-05 - Defensive initial snapshot copy', () async {
    final source = List<GroupConfiguration>.of(
      await realRepository.getAllConfigurations(),
    );

    final independentState = GroupConfigurationState(
      repository: repository,
      referenceDateProvider: referenceDate.resolve,
      initialConfigurations: source,
    );

    addTearDown(independentState.dispose);

    source.clear();

    expect(independentState.configurations.length, 10);

    expect(independentState.enabledCount, 10);
  });

  // --------------------------------------------------
  // Enable and disable
  // --------------------------------------------------

  test('GCT-06 - Disable group', () async {
    await state.disableGroup(SystemGroup.hair);

    await expectGroup(SystemGroup.hair, false);

    expect(state.enabledCount, 9);

    expect(state.disabledGroups, [SystemGroup.hair]);

    expect(repository.readAttempts, 1);

    expect(state.isSynchronized, isTrue);
  });

  test('GCT-07 - Enable group', () async {
    await state.disableGroup(SystemGroup.hair);

    await state.enableGroup(SystemGroup.hair);

    await expectGroup(SystemGroup.hair, true);

    expect(state.enabledCount, 10);

    expect(state.disabledGroups, isEmpty);

    expect(repository.readAttempts, 2);
  });

  test('GCT-08 - Disable no-op', () async {
    await state.disableGroup(SystemGroup.hair);

    final snapshot = state.configurations;

    await state.disableGroup(SystemGroup.hair);

    expect(repository.mutationAttempts.length, 1);

    expect(repository.readAttempts, 1);

    expect(referenceDate.calls, 1);

    expect(identical(state.configurations, snapshot), isTrue);
  });

  test('GCT-09 - Enable no-op', () async {
    final snapshot = state.configurations;

    await state.enableGroup(SystemGroup.hair);

    expect(repository.mutationAttempts, isEmpty);

    expect(repository.readAttempts, 0);

    expect(referenceDate.calls, 0);

    expect(identical(state.configurations, snapshot), isTrue);
  });

  test('GCT-10 - Last enabled group protection', () async {
    for (final group in SystemGroup.values) {
      if (group != SystemGroup.clothes) {
        await state.disableGroup(group);
      }
    }

    expect(state.enabledCount, 1);

    await expectLater(
      state.disableGroup(SystemGroup.clothes),
      throwsA(isA<StateError>()),
    );

    await expectGroup(SystemGroup.clothes, true);

    expect(state.enabledCount, 1);

    expect(state.isSynchronized, isTrue);

    expect(state.canMutate, isTrue);
  });

  // --------------------------------------------------
  // Reference date boundary
  // --------------------------------------------------

  test('GCT-11 - Reference date captured once', () async {
    referenceDate.value = '2027-02-15';

    await state.disableGroup(SystemGroup.hair);

    expect(referenceDate.calls, 1);

    expect(repository.mutationAttempts, [
      (SystemGroup.hair, false, '2027-02-15'),
    ]);
  });

  test('GCT-12 - Enable does not request date', () async {
    await realRepository.disableGroup(
      group: SystemGroup.hair,
      referenceDate: referenceDate.value,
    );

    await recreateState();

    referenceDate.fail = true;

    await state.enableGroup(SystemGroup.hair);

    expect(referenceDate.calls, 0);

    await expectGroup(SystemGroup.hair, true);
  });

  test('GCT-13 - Invalid reference date', () async {
    referenceDate.value = '2027-02-30';

    await expectLater(
      state.disableGroup(SystemGroup.hair),
      throwsArgumentError,
    );

    expect(repository.mutationAttempts, isEmpty);

    expect(repository.readAttempts, 0);

    await expectGroup(SystemGroup.hair, true);

    expect(state.isSynchronized, isTrue);
  });

  test('GCT-14 - Reference date provider failure', () async {
    referenceDate.fail = true;

    await expectLater(
      state.disableGroup(SystemGroup.hair),
      throwsA(isA<StateError>()),
    );

    expect(repository.mutationAttempts, isEmpty);

    await expectGroup(SystemGroup.hair, true);

    expect(state.isSynchronized, isTrue);

    expect(state.canMutate, isTrue);
  });

  test('GCT-15 - Date captured at execution', () async {
    repository.blockNextMutation = true;

    final first = state.disableGroup(SystemGroup.hair);

    await repository.mutationStarted.future;

    final second = state.disableGroup(SystemGroup.nails);

    expect(referenceDate.calls, 1);

    referenceDate.value = '2027-01-02';

    repository.releaseMutation();

    await Future.wait([first, second]);

    expect(referenceDate.calls, 2);

    expect(repository.mutationAttempts, [
      (SystemGroup.hair, false, '2027-01-01'),
      (SystemGroup.nails, false, '2027-01-02'),
    ]);
  });

  // --------------------------------------------------
  // Commit-first and transaction failure
  // --------------------------------------------------

  test('GCT-16 - Commit-first publication', () async {
    repository.blockNextMutation = true;

    final snapshot = state.configurations;

    final operation = state.disableGroup(SystemGroup.hair);

    await repository.mutationStarted.future;

    expect(identical(state.configurations, snapshot), isTrue);

    await expectGroup(SystemGroup.hair, true);

    expect(state.isBusy, isTrue);

    expect(state.canMutate, isFalse);

    repository.releaseMutation();

    await operation;

    await expectGroup(SystemGroup.hair, false);

    expect(state.isBusy, isFalse);

    expect(state.canMutate, isTrue);
  });

  test('GCT-17 - Transaction failure', () async {
    repository.failMutation = true;

    final snapshot = state.configurations;

    await expectLater(
      state.disableGroup(SystemGroup.hair),
      throwsA(isA<StateError>()),
    );

    expect(identical(state.configurations, snapshot), isTrue);

    expect(repository.readAttempts, 0);

    await expectGroup(SystemGroup.hair, true);

    expect(state.isSynchronized, isTrue);

    expect(state.canMutate, isTrue);
  });

  test('GCT-18 - Queue recovery after failure', () async {
    repository.failMutation = true;

    await expectLater(
      state.disableGroup(SystemGroup.hair),
      throwsA(isA<StateError>()),
    );

    repository.failMutation = false;

    await state.disableGroup(SystemGroup.hair);

    await expectGroup(SystemGroup.hair, false);

    expect(repository.mutationAttempts.length, 2);

    expect(repository.readAttempts, 1);

    expect(state.canMutate, isTrue);
  });

  // --------------------------------------------------
  // Post-commit refresh failure
  // --------------------------------------------------

  test('GCT-19 - Post-commit refresh failure', () async {
    repository.failRefreshAfterCommit = true;

    final snapshot = state.configurations;

    await expectLater(
      state.disableGroup(SystemGroup.hair),
      throwsA(
        isA<GroupConfigurationRefreshException>().having(
          (error) => error.cause,
          'cause',
          isA<StateError>(),
        ),
      ),
    );

    expect(await realRepository.isGroupEnabled(SystemGroup.hair), isFalse);

    expect(state.isGroupEnabled(SystemGroup.hair), isTrue);

    expect(identical(state.configurations, snapshot), isTrue);

    expect(state.isSynchronized, isFalse);

    expect(state.canMutate, isFalse);

    expect(state.isBusy, isFalse);
  });

  test('GCT-20 - Stale snapshot blocks mutations', () async {
    repository.failRefreshAfterCommit = true;

    await expectLater(
      state.disableGroup(SystemGroup.hair),
      throwsA(isA<GroupConfigurationRefreshException>()),
    );

    await expectLater(
      state.disableGroup(SystemGroup.nails),
      throwsA(isA<StateError>()),
    );

    await expectLater(
      state.enableGroup(SystemGroup.hair),
      throwsA(isA<StateError>()),
    );

    expect(repository.mutationAttempts.length, 1);

    expect(referenceDate.calls, 1);

    expect(state.isSynchronized, isFalse);
  });

  test('GCT-21 - Successful synchronization retry', () async {
    repository.failRefreshAfterCommit = true;

    await expectLater(
      state.disableGroup(SystemGroup.hair),
      throwsA(isA<GroupConfigurationRefreshException>()),
    );

    repository.failRead = false;

    await state.retrySynchronization();

    await expectGroup(SystemGroup.hair, false);

    expect(state.isSynchronized, isTrue);

    expect(state.canMutate, isTrue);

    expect(repository.mutationAttempts.length, 1);

    expect(repository.readAttempts, 2);
  });

  test('GCT-22 - Failed synchronization retry', () async {
    repository.failRefreshAfterCommit = true;

    await expectLater(
      state.disableGroup(SystemGroup.hair),
      throwsA(isA<GroupConfigurationRefreshException>()),
    );

    final snapshot = state.configurations;

    await expectLater(state.retrySynchronization(), throwsA(isA<StateError>()));

    expect(identical(state.configurations, snapshot), isTrue);

    expect(state.isSynchronized, isFalse);

    expect(state.canMutate, isFalse);

    expect(state.isBusy, isFalse);

    expect(repository.mutationAttempts.length, 1);
  });

  test('GCT-23 - Synchronized retry no-op', () async {
    await state.retrySynchronization();

    expect(repository.readAttempts, 0);

    expect(repository.mutationAttempts, isEmpty);

    expect(state.isSynchronized, isTrue);
  });

  // --------------------------------------------------
  // Concurrent operations
  // --------------------------------------------------

  test('GCT-24 - Serialized mutations', () async {
    repository.blockNextMutation = true;

    final first = state.disableGroup(SystemGroup.hair);

    await repository.mutationStarted.future;

    final second = state.disableGroup(SystemGroup.nails);

    final third = state.enableGroup(SystemGroup.hair);

    expect(repository.mutationAttempts.length, 1);

    repository.releaseMutation();

    await Future.wait([first, second, third]);

    expect(repository.mutationAttempts, [
      (SystemGroup.hair, false, '2027-01-01'),
      (SystemGroup.nails, false, '2027-01-01'),
      (SystemGroup.hair, true, null),
    ]);

    await expectGroup(SystemGroup.hair, true);

    await expectGroup(SystemGroup.nails, false);

    expect(state.enabledCount, 9);

    expect(repository.readAttempts, 3);

    expect(state.canMutate, isTrue);
  });

  test('GCT-25 - Duplicate queued mutation', () async {
    repository.blockNextMutation = true;

    final first = state.disableGroup(SystemGroup.hair);

    await repository.mutationStarted.future;

    final second = state.disableGroup(SystemGroup.hair);

    repository.releaseMutation();

    await Future.wait([first, second]);

    expect(repository.mutationAttempts.length, 1);

    expect(referenceDate.calls, 1);

    expect(repository.readAttempts, 1);

    await expectGroup(SystemGroup.hair, false);
  });

  test('GCT-26 - Queued mutation blocked after refresh failure', () async {
    repository.blockNextMutation = true;

    repository.failRefreshAfterCommit = true;

    final first = state.disableGroup(SystemGroup.hair);

    await repository.mutationStarted.future;

    final second = state.disableGroup(SystemGroup.nails);

    final firstFailure = expectLater(
      first,
      throwsA(isA<GroupConfigurationRefreshException>()),
    );

    final secondFailure = expectLater(second, throwsA(isA<StateError>()));

    repository.releaseMutation();

    await Future.wait([firstFailure, secondFailure]);

    expect(repository.mutationAttempts.length, 1);

    expect(referenceDate.calls, 1);

    expect(await realRepository.isGroupEnabled(SystemGroup.hair), isFalse);

    expect(await realRepository.isGroupEnabled(SystemGroup.nails), isTrue);

    expect(state.isSynchronized, isFalse);

    expect(state.isBusy, isFalse);
  });

  // --------------------------------------------------
  // Operation status
  // --------------------------------------------------

  test('GCT-27 - Busy status and notifications', () async {
    final observedStates = <(bool, bool, int)>[];

    state.addListener(() {
      observedStates.add((
        state.isBusy,
        state.isSynchronized,
        state.enabledCount,
      ));
    });

    await state.disableGroup(SystemGroup.hair);

    expect(observedStates, [
      (true, true, 10),
      (true, true, 9),
      (false, true, 9),
    ]);

    expect(state.canMutate, isTrue);
  });

  // --------------------------------------------------
  // Lifecycle protection
  // --------------------------------------------------

  test('GCT-28 - Mutation after disposal', () async {
    disposeState();

    await expectLater(
      state.disableGroup(SystemGroup.hair),
      throwsA(isA<StateError>()),
    );

    expect(repository.mutationAttempts, isEmpty);

    expect(referenceDate.calls, 0);
  });

  test('GCT-29 - Disposal during mutation', () async {
    repository.blockNextMutation = true;

    int notifications = 0;

    state.addListener(() {
      notifications++;
    });

    final operation = state.disableGroup(SystemGroup.hair);

    await repository.mutationStarted.future;

    final notificationsBeforeDisposal = notifications;

    disposeState();

    repository.releaseMutation();

    await operation;

    expect(await realRepository.isGroupEnabled(SystemGroup.hair), isFalse);

    expect(repository.readAttempts, 0);

    expect(notifications, notificationsBeforeDisposal);
  });

  test('GCT-30 - Disposal with queued mutation', () async {
    repository.blockNextMutation = true;

    final first = state.disableGroup(SystemGroup.hair);

    await repository.mutationStarted.future;

    final second = state.disableGroup(SystemGroup.nails);

    final secondFailure = expectLater(second, throwsA(isA<StateError>()));

    disposeState();

    repository.releaseMutation();

    await first;

    await secondFailure;

    expect(repository.mutationAttempts.length, 1);

    expect(await realRepository.isGroupEnabled(SystemGroup.hair), isFalse);

    expect(await realRepository.isGroupEnabled(SystemGroup.nails), isTrue);
  });

  test('GCT-31 - Disposal during date resolution', () async {
    referenceDate.blockNextRequest = true;

    final operation = state.disableGroup(SystemGroup.hair);

    await referenceDate.requestStarted.future;

    final failure = expectLater(operation, throwsA(isA<StateError>()));

    disposeState();

    referenceDate.releaseRequest();

    await failure;

    expect(repository.mutationAttempts, isEmpty);

    expect(await realRepository.isGroupEnabled(SystemGroup.hair), isTrue);
  });

  // --------------------------------------------------
  // Local reference date
  // --------------------------------------------------

  test('GCT-32 - Local calendar date format', () async {
    String formatDate(DateTime date) {
      final year = date.year.toString().padLeft(4, '0');
      final month = date.month.toString().padLeft(2, '0');
      final day = date.day.toString().padLeft(2, '0');

      return '$year-$month-$day';
    }

    final before = formatDate(DateTime.now());

    final result = await localCalendarReferenceDate();

    final after = formatDate(DateTime.now());

    expect(DomainValidation.isValidCalendarDate(result), isTrue);

    expect(result, anyOf(before, after));
  });

  // --------------------------------------------------
  // State-to-repository integration
  // --------------------------------------------------

  test('GCT-33 - Preserve historical selections and remove '
      'active selections through state mutations', () async {
    final db = appDatabase.database;

    referenceDate.value = '2027-01-01';

    final createdAt = DateTime.utc(2026, 12, 30).millisecondsSinceEpoch;

    // ----------------------------------------------
    // Arrange: consistent database fixture
    // ----------------------------------------------

    await db.transaction((txn) async {
      await txn.insert(DatabaseSchema.collectionTable, {
        'object_id': 1,
        'group_id': SystemGroup.hair.id,
        'name': 'Test Hairstyle',
        'status': 0,
        'created_at': createdAt,
      });

      await txn.insert(DatabaseSchema.collectionTable, {
        'object_id': 2,
        'group_id': SystemGroup.clothes.id,
        'name': 'Test Shirt',
        'status': 0,
        'created_at': createdAt,
      });

      final plans = [
        {
          'plan_id': 1,
          'plan_date': '2026-12-31',
          'name': 'Past Plan',
          'rating': 0,
          'created_at': createdAt,
        },
        {
          'plan_id': 2,
          'plan_date': '2027-01-01',
          'name': 'Today Unrated Plan',
          'rating': 0,
          'created_at': createdAt,
        },
        {
          'plan_id': 3,
          'plan_date': '2027-01-01',
          'name': 'Today Rated Plan',
          'rating': 5,
          'created_at': createdAt,
        },
        {
          'plan_id': 4,
          'plan_date': '2027-01-02',
          'name': 'Tomorrow Plan',
          'rating': 0,
          'created_at': createdAt,
        },
      ];

      for (final plan in plans) {
        await txn.insert(DatabaseSchema.planTable, plan);
      }

      for (var planId = 1; planId <= 4; planId++) {
        await txn.insert(DatabaseSchema.selectionTable, {
          'plan_id': planId,
          'object_id': 1,
          'service_cost': 100000,
          'service_currency': 'VND',
        });

        await txn.insert(DatabaseSchema.selectionTable, {
          'plan_id': planId,
          'object_id': 2,
        });
      }

      expect(
        await txn.update(
          DatabaseSchema.metadataTable,
          {'value': '3'},
          where: 'key = ?',
          whereArgs: [DatabaseSchema.nextObjectIdKey],
        ),
        1,
      );

      expect(
        await txn.update(
          DatabaseSchema.metadataTable,
          {'value': '5'},
          where: 'key = ?',
          whereArgs: [DatabaseSchema.nextPlanIdKey],
        ),
        1,
      );
    });

    Future<List<Map<String, Object?>>> readSelections() {
      return db.query(
        DatabaseSchema.selectionTable,
        orderBy: 'plan_id ASC, object_id ASC',
      );
    }

    Future<List<List<Map<String, Object?>>>> readPreservedTables() async {
      return [
        await db.query(
          DatabaseSchema.collectionTable,
          orderBy: 'object_id ASC',
        ),
        await db.query(DatabaseSchema.planTable, orderBy: 'plan_id ASC'),
        await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
      ];
    }

    final initialSelections = await readSelections();

    final initialPreservedTables = await readPreservedTables();

    final initialConfigurations = await db.query(
      DatabaseSchema.configurationTable,
      orderBy: 'group_id ASC',
    );

    expect(initialSelections.length, 8);

    expect(state.enabledCount, 10);

    expect(state.isSynchronized, isTrue);

    // Only Hair selections belonging to active plans
    // should be removed.
    final expectedSelections = initialSelections
        .where(
          (selection) =>
              !(selection['object_id'] == 1 &&
                  (selection['plan_id'] == 2 || selection['plan_id'] == 4)),
        )
        .toList();

    expect(expectedSelections.length, 6);

    // ----------------------------------------------
    // Act: disable Hair through the state owner
    // ----------------------------------------------

    await state.disableGroup(SystemGroup.hair);

    // ----------------------------------------------
    // Assert: runtime and persisted configuration
    // ----------------------------------------------

    await expectGroup(SystemGroup.hair, false);

    expect(state.enabledCount, 9);

    expect(state.disabledGroups, [SystemGroup.hair]);

    expect(state.isSynchronized, isTrue);

    expect(state.isBusy, isFalse);

    expect(state.canMutate, isTrue);

    expect(referenceDate.calls, 1);

    expect(repository.mutationAttempts, [
      (SystemGroup.hair, false, '2027-01-01'),
    ]);

    expect(repository.readAttempts, 1);

    // ----------------------------------------------
    // Assert: exact selection preservation
    // ----------------------------------------------

    final selectionsAfterDisable = await readSelections();

    expect(selectionsAfterDisable.length, 6);

    expect(selectionsAfterDisable, expectedSelections);

    final hairSelections = selectionsAfterDisable
        .where((selection) => selection['object_id'] == 1)
        .toList();

    expect(hairSelections.map((selection) => selection['plan_id']).toList(), [
      1,
      3,
    ]);

    final clothesSelections = selectionsAfterDisable
        .where((selection) => selection['object_id'] == 2)
        .toList();

    expect(
      clothesSelections.map((selection) => selection['plan_id']).toList(),
      [1, 2, 3, 4],
    );

    // Collection objects, daily plans and metadata
    // must remain unchanged.
    expect(await readPreservedTables(), initialPreservedTables);

    // Only Hair configuration may change.
    final expectedDisabledConfigurations = initialConfigurations.map((
      configuration,
    ) {
      return {
        ...configuration,
        if (configuration['group_id'] == SystemGroup.hair.id) 'enabled': 0,
      };
    }).toList();

    expect(
      await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      ),
      expectedDisabledConfigurations,
    );

    // ----------------------------------------------
    // Act: enable Hair through the state owner
    // ----------------------------------------------

    await state.enableGroup(SystemGroup.hair);

    // ----------------------------------------------
    // Assert: enable does not restore selections
    // ----------------------------------------------

    await expectGroup(SystemGroup.hair, true);

    expect(state.enabledCount, 10);

    expect(state.disabledGroups, isEmpty);

    expect(state.isSynchronized, isTrue);

    expect(state.isBusy, isFalse);

    expect(state.canMutate, isTrue);

    // Enable must not request another reference date.
    expect(referenceDate.calls, 1);

    expect(repository.mutationAttempts, [
      (SystemGroup.hair, false, '2027-01-01'),
      (SystemGroup.hair, true, null),
    ]);

    expect(repository.readAttempts, 2);

    expect(await readSelections(), selectionsAfterDisable);

    expect(await readPreservedTables(), initialPreservedTables);

    expect(
      await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      ),
      initialConfigurations,
    );

    // System data must remain valid.
    await DatabaseSchema.validateSystemData(db);
  });
}
