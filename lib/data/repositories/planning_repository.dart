import 'package:sqflite/sqflite.dart';

import '../../core/validation/domain_validation.dart';
import '../../models/daily_plan.dart';
import '../../models/plan_details.dart';
import '../../models/plan_selection.dart';
import '../database/app_database.dart';
import '../database/database_schema.dart';
import '../mappers/sqflite_model_mapper.dart';

import '../../models/collection_object.dart';
import '../../models/plan_selection_input.dart';
import '../../models/system_group.dart';
import 'metadata_repository.dart';

class PlanningRepository {
  PlanningRepository(this._appDatabase, this._metadataRepository);

  final AppDatabase _appDatabase;
  final MetadataRepository _metadataRepository;

  static const int _queryBatchSize = 500;
  static const int _maxPlansPerDay = 5;
  static const String _planOrderBy =
      'plan_date ASC, created_at ASC, plan_id ASC';

  static const String _selectionOrderBy = 'plan_id ASC, object_id ASC';

  // --------------------------------------------------
  // Public read APIs
  // --------------------------------------------------

  Future<PlanDetails?> getPlan(int planId) async {
    DomainValidation.validateEntityId(planId);

    final db = _appDatabase.database;

    return db.transaction((txn) async {
      return _readPlanDetails(txn, planId);
    });
  }

  Future<PlanDetails> requirePlan(int planId) async {
    DomainValidation.validateEntityId(planId);

    final db = _appDatabase.database;

    return db.transaction((txn) async {
      return _readRequiredPlanDetails(txn, planId);
    });
  }

  Future<List<PlanDetails>> getPlansForDate(String planDate) async {
    DomainValidation.validateCalendarDate(planDate);

    final db = _appDatabase.database;

    return db.transaction((txn) async {
      return _readMatchingPlans(
        txn,
        where: 'plan_date = ?',
        whereArgs: [planDate],
      );
    });
  }

  Future<List<PlanDetails>> getTodayTomorrow({
    required String today,
    required String tomorrow,
  }) async {
    DomainValidation.validateCalendarDate(today);
    DomainValidation.validateCalendarDate(tomorrow);

    _validateTodayTomorrow(today, tomorrow);

    final db = _appDatabase.database;

    return db.transaction((txn) async {
      return _readMatchingPlans(
        txn,
        where: 'plan_date IN (?, ?)',
        whereArgs: [today, tomorrow],
      );
    });
  }

  Future<List<PlanDetails>> getPlansForDateRange({
    required String fromDate,
    required String toDate,
  }) async {
    DomainValidation.validateCalendarDate(fromDate);
    DomainValidation.validateCalendarDate(toDate);

    if (fromDate.compareTo(toDate) > 0) {
      throw ArgumentError('fromDate must not be later than toDate.');
    }

    final db = _appDatabase.database;

    return db.transaction((txn) async {
      return _readMatchingPlans(
        txn,
        where: 'plan_date >= ? AND plan_date <= ?',
        whereArgs: [fromDate, toDate],
      );
    });
  }

  // --------------------------------------------------
  // Atomic plan creation
  // --------------------------------------------------

  Future<PlanDetails> createPlan({
    required String planDate,
    required String name,
    required String referenceDate,
    String? note,
    int rating = 0,
    List<PlanSelectionInput> selections = const [],
  }) async {
    // Capture the submitted selection set before any
    // asynchronous database operation.

    final selectionInputs = List<PlanSelectionInput>.unmodifiable(selections);

    _validatePlanFields(
      planDate: planDate,
      name: name,
      note: note,
      rating: rating,
      referenceDate: referenceDate,
    );

    _validateSelectionInputs(selectionInputs);

    final db = _appDatabase.database;

    return db.transaction((txn) async {
      await _validateDailyCapacity(txn, planDate);

      await _validateNewSelections(txn, selectionInputs);

      final planId = await _metadataRepository.allocatePlanId(txn);

      final plan = DailyPlan(
        planId: planId,
        planDate: planDate,
        name: name,
        note: note,
        rating: rating,
        createdAt: DateTime.now().toUtc().millisecondsSinceEpoch,
      );

      await txn.insert(
        DatabaseSchema.planTable,
        SqfliteModelMapper.planToRow(plan),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      final persistedSelections = selectionInputs
          .map(
            (input) => PlanSelection(
              planId: planId,
              objectId: input.objectId,
              serviceCost: input.serviceCost,
              serviceCurrency: input.serviceCurrency,
            ),
          )
          .toList();

      persistedSelections.sort((a, b) => a.objectId.compareTo(b.objectId));

      await _insertSelections(txn, persistedSelections);

      return PlanDetails(plan: plan, selections: persistedSelections);
    });
  }

  // --------------------------------------------------
  // Transaction-aware selection insertion
  // --------------------------------------------------

  Future<void> _insertSelections(
    DatabaseExecutor executor,
    List<PlanSelection> selections,
  ) async {
    if (selections.isEmpty) {
      return;
    }

    final batch = executor.batch();

    for (final selection in selections) {
      batch.insert(
        DatabaseSchema.selectionTable,
        SqfliteModelMapper.selectionToRow(selection),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
    }

    await batch.commit(noResult: true);
  }

  // --------------------------------------------------
  // Daily plan capacity validation
  // --------------------------------------------------

  Future<void> _validateDailyCapacity(
    DatabaseExecutor executor,
    String planDate,
  ) async {
    final rows = await executor.rawQuery(
      '''
    SELECT COUNT(*) AS plan_count
    FROM ${DatabaseSchema.planTable}
    WHERE plan_date = ?
    ''',
      [planDate],
    );

    final count = rows.single['plan_count'];

    if (count is! int || count < 0) {
      throw StateError('Invalid daily plan count for $planDate.');
    }

    if (count >= _maxPlansPerDay) {
      throw StateError(
        'Daily plan limit reached for $planDate. '
        'Maximum: $_maxPlansPerDay.',
      );
    }
  }

  // --------------------------------------------------
  // Transaction-aware selection validation
  // --------------------------------------------------

  Future<void> _validateNewSelections(
    DatabaseExecutor executor,
    List<PlanSelectionInput> selections,
  ) async {
    if (selections.isEmpty) {
      return;
    }

    for (
      var offset = 0;
      offset < selections.length;
      offset += _queryBatchSize
    ) {
      final remaining = selections.length - offset;

      final batchLength = remaining < _queryBatchSize
          ? remaining
          : _queryBatchSize;

      final selectionBatch = selections.sublist(offset, offset + batchLength);

      final objectIds = selectionBatch
          .map((selection) => selection.objectId)
          .toList(growable: false);

      final placeholders = List.filled(objectIds.length, '?').join(', ');

      final rows = await executor.rawQuery('''
      SELECT
        o.object_id,
        o.group_id,
        o.status,
        g.enabled AS group_enabled
      FROM ${DatabaseSchema.collectionTable} AS o
      LEFT JOIN ${DatabaseSchema.configurationTable} AS g
        ON g.group_id = o.group_id
      WHERE o.object_id IN ($placeholders)
      ''', objectIds);

      final objectsById = <int, Map<String, Object?>>{};

      for (final row in rows) {
        final objectId = row['object_id'];

        if (objectId is! int || objectId <= 0) {
          throw StateError('Invalid collection object identity.');
        }

        objectsById[objectId] = row;
      }

      for (final selection in selectionBatch) {
        final row = objectsById[selection.objectId];

        if (row == null) {
          throw StateError(
            'Selected object does not exist: '
            '${selection.objectId}.',
          );
        }

        _validateNewSelection(selection, row);
      }
    }
  }

  static void _validateNewSelection(
    PlanSelectionInput selection,
    Map<String, Object?> row,
  ) {
    final groupId = row['group_id'];

    if (groupId is! String) {
      throw StateError(
        'Invalid group ID for object '
        '${selection.objectId}.',
      );
    }

    final group = SystemGroup.fromId(groupId);

    final status = switch (row['status']) {
      0 => CollectionObjectStatus.available,
      1 => CollectionObjectStatus.ended,
      _ => throw StateError(
        'Invalid status for object '
        '${selection.objectId}.',
      ),
    };

    final groupEnabled = switch (row['group_enabled']) {
      0 => false,
      1 => true,
      _ => throw StateError(
        'Missing or invalid group configuration: '
        '${group.id}.',
      ),
    };

    if (status != CollectionObjectStatus.available) {
      throw StateError(
        'Selected object is not available: '
        '${selection.objectId}.',
      );
    }

    if (!groupEnabled) {
      throw StateError(
        'Selected object belongs to a disabled group: '
        '${group.id}.',
      );
    }

    if (group.isItem &&
        (selection.serviceCost != null || selection.serviceCurrency != null)) {
      throw ArgumentError(
        'Item selections cannot contain service costs '
        'or service currencies: '
        '${selection.objectId}.',
      );
    }
  }

  // --------------------------------------------------
  // Plan domain validation
  // --------------------------------------------------

  static void _validatePlanFields({
    required String planDate,
    required String name,
    required String? note,
    required int rating,
    required String referenceDate,
  }) {
    DomainValidation.validateCalendarDate(planDate);
    DomainValidation.validateCalendarDate(referenceDate);
    DomainValidation.validateName(name);
    DomainValidation.validateNote(note);
    DomainValidation.validateRating(rating);

    final isFuture = planDate.compareTo(referenceDate) > 0;

    if (isFuture && rating != 0) {
      throw ArgumentError('Future plans cannot be rated.');
    }
  }

  static void _validateSelectionInputs(List<PlanSelectionInput> selections) {
    final selectedObjectIds = <int>{};

    for (final selection in selections) {
      DomainValidation.validateEntityId(selection.objectId);

      DomainValidation.validateMonetary(
        selection.serviceCost,
        selection.serviceCurrency,
      );

      if (!selectedObjectIds.add(selection.objectId)) {
        throw ArgumentError(
          'Duplicate selected object ID: '
          '${selection.objectId}.',
        );
      }
    }
  }

  // --------------------------------------------------
  // Transaction-aware single plan retrieval
  // --------------------------------------------------

  Future<PlanDetails?> _readPlanDetails(
    DatabaseExecutor executor,
    int planId,
  ) async {
    final rows = await executor.query(
      DatabaseSchema.planTable,
      where: 'plan_id = ?',
      whereArgs: [planId],
      limit: 1,
    );

    if (rows.isEmpty) {
      return null;
    }

    final plan = SqfliteModelMapper.planFromRow(rows.single);

    final details = await _loadPlanDetails(executor, [plan]);

    return details.single;
  }

  Future<PlanDetails> _readRequiredPlanDetails(
    DatabaseExecutor executor,
    int planId,
  ) async {
    final details = await _readPlanDetails(executor, planId);

    if (details == null) {
      throw StateError('Daily plan does not exist: $planId.');
    }

    return details;
  }

  // --------------------------------------------------
  // Transaction-aware multiple plan retrieval
  // --------------------------------------------------

  Future<List<PlanDetails>> _readMatchingPlans(
    DatabaseExecutor executor, {
    required String where,
    required List<Object?> whereArgs,
  }) async {
    final rows = await executor.query(
      DatabaseSchema.planTable,
      where: where,
      whereArgs: whereArgs,
      orderBy: _planOrderBy,
    );

    final plans = rows
        .map(SqfliteModelMapper.planFromRow)
        .toList(growable: false);

    return _loadPlanDetails(executor, plans);
  }

  // --------------------------------------------------
  // Bounded aggregate loading
  // --------------------------------------------------

  Future<List<PlanDetails>> _loadPlanDetails(
    DatabaseExecutor executor,
    List<DailyPlan> plans,
  ) async {
    if (plans.isEmpty) {
      return const <PlanDetails>[];
    }

    final planIds = plans.map((plan) => plan.planId).toList(growable: false);

    final selectionsByPlanId = <int, List<PlanSelection>>{};

    for (var offset = 0; offset < planIds.length; offset += _queryBatchSize) {
      final remaining = planIds.length - offset;

      final batchLength = remaining < _queryBatchSize
          ? remaining
          : _queryBatchSize;

      final batchIds = planIds.sublist(offset, offset + batchLength);

      final placeholders = List.filled(batchIds.length, '?').join(', ');

      final rows = await executor.query(
        DatabaseSchema.selectionTable,
        where: 'plan_id IN ($placeholders)',
        whereArgs: batchIds,
        orderBy: _selectionOrderBy,
      );

      for (final row in rows) {
        final selection = SqfliteModelMapper.selectionFromRow(row);

        selectionsByPlanId
            .putIfAbsent(selection.planId, () => <PlanSelection>[])
            .add(selection);
      }
    }

    return List<PlanDetails>.unmodifiable(
      plans.map(
        (plan) => PlanDetails(
          plan: plan,
          selections:
              selectionsByPlanId[plan.planId] ?? const <PlanSelection>[],
        ),
      ),
    );
  }

  // --------------------------------------------------
  // Calendar input validation
  // --------------------------------------------------

  static void _validateTodayTomorrow(String today, String tomorrow) {
    final todayDate = DateTime.utc(
      int.parse(today.substring(0, 4)),
      int.parse(today.substring(5, 7)),
      int.parse(today.substring(8, 10)),
    );

    final tomorrowDate = DateTime.utc(
      int.parse(tomorrow.substring(0, 4)),
      int.parse(tomorrow.substring(5, 7)),
      int.parse(tomorrow.substring(8, 10)),
    );

    if (tomorrowDate.difference(todayDate).inDays != 1) {
      throw ArgumentError(
        'tomorrow must be the calendar day '
        'immediately after today.',
      );
    }
  }
}
