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
import '../../core/lifecycle/plan_lifecycle_rules.dart';
import '../database/collection_cleanup.dart';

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

      final resolvedSelections = await _resolveSelections(
        txn,
        selectionInputs,
        existingObjectIds: const <int>{},
        resultingHistorical: PlanLifecycleRules.isHistorical(
          planDate: planDate,
          referenceDate: referenceDate,
          rating: rating,
        ),
      );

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

      final persistedSelections =
          resolvedSelections
              .map(
                (selection) => PlanSelection(
                  planId: planId,
                  objectId: selection.objectId,
                  serviceCost: selection.serviceCost,
                  serviceCurrency: selection.serviceCurrency,
                ),
              )
              .toList()
            ..sort((a, b) => a.objectId.compareTo(b.objectId));

      persistedSelections.sort((a, b) => a.objectId.compareTo(b.objectId));

      await _insertSelections(txn, persistedSelections);

      return PlanDetails(plan: plan, selections: persistedSelections);
    });
  }

  Future<PlanDetails> updatePlan({
    required DailyPlan plan,
    required String referenceDate,
    required List<PlanSelectionInput> selections,
  }) async {
    final selectionInputs = List<PlanSelectionInput>.unmodifiable(selections);

    DomainValidation.validateEntityId(plan.planId);

    _validatePlanFields(
      planDate: plan.planDate,
      name: plan.name,
      note: plan.note,
      rating: plan.rating,
      referenceDate: referenceDate,
    );

    _validateSelectionInputs(selectionInputs);

    return _appDatabase.database.transaction((txn) async {
      final existingDetails = await _readRequiredPlanDetails(txn, plan.planId);

      _validateProtectedPlanAttributes(
        existing: existingDetails.plan,
        updated: plan,
      );

      await _validateDailyCapacity(
        txn,
        plan.planDate,
        excludedPlanId: plan.planId,
      );

      final resultingHistorical = PlanLifecycleRules.isHistorical(
        planDate: plan.planDate,
        referenceDate: referenceDate,
        rating: plan.rating,
      );

      final existingObjectIds = existingDetails.selections
          .map((selection) => selection.objectId)
          .toSet();

      final resolvedSelections = await _resolveSelections(
        txn,
        selectionInputs,
        existingObjectIds: existingObjectIds,
        resultingHistorical: resultingHistorical,
      );

      final persistedSelections =
          resolvedSelections
              .map(
                (selection) => PlanSelection(
                  planId: plan.planId,
                  objectId: selection.objectId,
                  serviceCost: selection.serviceCost,
                  serviceCurrency: selection.serviceCurrency,
                ),
              )
              .toList()
            ..sort((a, b) => a.objectId.compareTo(b.objectId));

      final resultingObjectIds = persistedSelections
          .map((selection) => selection.objectId)
          .toSet();

      final removedObjectIds = existingObjectIds.difference(resultingObjectIds);

      final updatedCount = await txn.update(
        DatabaseSchema.planTable,
        {
          'plan_date': plan.planDate,
          'name': plan.name,
          'note': plan.note,
          'rating': plan.rating,
        },
        where: 'plan_id = ?',
        whereArgs: [plan.planId],
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      if (updatedCount != 1) {
        throw StateError('Unable to update plan ${plan.planId}.');
      }

      await _replaceSelections(
        txn,
        planId: plan.planId,
        selections: persistedSelections,
      );

      await CollectionCleanup.cleanupCandidates(txn, removedObjectIds);

      return PlanDetails(plan: plan, selections: persistedSelections);
    });
  }

  Future<void> deletePlan(int planId) async {
    DomainValidation.validateEntityId(planId);

    await _appDatabase.database.transaction((txn) async {
      final existingDetails = await _readRequiredPlanDetails(txn, planId);

      final candidateObjectIds = existingDetails.selections
          .map((selection) => selection.objectId)
          .toSet();

      final deletedCount = await txn.delete(
        DatabaseSchema.planTable,
        where: 'plan_id = ?',
        whereArgs: [planId],
      );

      if (deletedCount != 1) {
        throw StateError('Unable to delete plan $planId.');
      }

      await CollectionCleanup.cleanupCandidates(txn, candidateObjectIds);
    });
  }

  Future<void> cleanupExpiredHistory({
    required String cutoffDate,
    required String referenceDate,
  }) async {
    DomainValidation.validateCalendarDate(cutoffDate);
    DomainValidation.validateCalendarDate(referenceDate);

    if (cutoffDate.compareTo(referenceDate) > 0) {
      throw ArgumentError.value(
        cutoffDate,
        'cutoffDate',
        'Cutoff date must not exceed reference date.',
      );
    }

    await _appDatabase.database.transaction((txn) async {
      // Stage 1: Remove expired Daily Plans.
      // Associated Plan Selections are removed by FK cascade.
      await txn.delete(
        DatabaseSchema.planTable,
        where: 'plan_date < ?',
        whereArgs: [cutoffDate],
      );

      // Stage 2: Remove all unreferenced Ended Objects,
      // including those unrelated to the expired Plans.
      await CollectionCleanup.cleanupAllUnreferencedEndedObjects(txn);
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
    String planDate, {
    int? excludedPlanId,
  }) async {
    final arguments = <Object?>[planDate];

    var where = 'plan_date = ?';

    if (excludedPlanId != null) {
      DomainValidation.validateEntityId(excludedPlanId);

      where += ' AND plan_id != ?';
      arguments.add(excludedPlanId);
    }

    final rows = await executor.rawQuery('''
    SELECT COUNT(*) AS plan_count
    FROM ${DatabaseSchema.planTable}
    WHERE $where
    ''', arguments);

    if (rows.length != 1) {
      throw StateError('Unable to determine daily plan capacity.');
    }

    final count = rows.single['plan_count'];

    if (count is! int || count < 0) {
      throw StateError('Invalid daily plan count: $count');
    }

    if (count >= _maxPlansPerDay) {
      throw StateError('Daily plan limit reached for $planDate.');
    }
  }

  // --------------------------------------------------
  // Transaction-aware selection validation
  // --------------------------------------------------

  Future<List<PlanSelectionInput>> _resolveSelections(
    DatabaseExecutor executor,
    List<PlanSelectionInput> selections, {
    required Set<int> existingObjectIds,
    required bool resultingHistorical,
  }) async {
    if (selections.isEmpty) {
      return const [];
    }

    final resolvedSelections = <PlanSelectionInput>[];

    for (
      var offset = 0;
      offset < selections.length;
      offset += _queryBatchSize
    ) {
      final proposedEnd = offset + _queryBatchSize;

      final end = proposedEnd < selections.length
          ? proposedEnd
          : selections.length;

      final batch = selections.sublist(offset, end);

      final objectIds = batch
          .map((selection) => selection.objectId)
          .toList(growable: false);

      final placeholders = List<String>.filled(
        objectIds.length,
        '?',
      ).join(', ');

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

      final rowsByObjectId = <int, Map<String, Object?>>{};

      for (final row in rows) {
        final objectId = row['object_id'];

        if (objectId is! int || objectId <= 0) {
          throw StateError('Invalid collection object ID: $objectId');
        }

        rowsByObjectId[objectId] = row;
      }

      for (final selection in batch) {
        final row = rowsByObjectId[selection.objectId];

        if (row == null) {
          throw StateError(
            'Collection object not found: '
            '${selection.objectId}',
          );
        }

        final accepted = _shouldIncludeSelection(
          selection,
          row,
          isExistingSelection: existingObjectIds.contains(selection.objectId),
          resultingHistorical: resultingHistorical,
        );

        if (accepted) {
          resolvedSelections.add(selection);
        }
      }
    }

    return List<PlanSelectionInput>.unmodifiable(resolvedSelections);
  }

  static bool _shouldIncludeSelection(
    PlanSelectionInput selection,
    Map<String, Object?> row, {
    required bool isExistingSelection,
    required bool resultingHistorical,
  }) {
    final groupId = row['group_id'];

    if (groupId is! String) {
      throw StateError('Invalid collection object group ID: $groupId');
    }

    final group = SystemGroup.fromId(groupId);

    final status = switch (row['status']) {
      0 => CollectionObjectStatus.available,
      1 => CollectionObjectStatus.ended,
      _ => throw StateError(
        'Invalid collection object status: '
        '${row['status']}',
      ),
    };

    final groupEnabled = switch (row['group_enabled']) {
      0 => false,
      1 => true,
      _ => throw StateError('Invalid group configuration for $groupId.'),
    };

    if (group.isItem &&
        (selection.serviceCost != null || selection.serviceCurrency != null)) {
      throw ArgumentError(
        'Item selections cannot contain service costs '
        'or service currencies.',
      );
    }

    final selectable =
        status == CollectionObjectStatus.available && groupEnabled;

    if (selectable) {
      return true;
    }

    if (!isExistingSelection) {
      throw StateError(
        'Collection object ${selection.objectId} '
        'is not available for selection.',
      );
    }

    // Existing unavailable references may only remain
    // in historical plans.
    return resultingHistorical;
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
    DomainValidation.validateName(name);
    DomainValidation.validateNote(note);

    PlanLifecycleRules.validateRatingForDate(
      planDate: planDate,
      referenceDate: referenceDate,
      rating: rating,
    );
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

  static void _validateProtectedPlanAttributes({
    required DailyPlan existing,
    required DailyPlan updated,
  }) {
    if (existing.planId != updated.planId) {
      throw StateError('Plan ID cannot be changed.');
    }

    if (existing.createdAt != updated.createdAt) {
      throw StateError('Plan creation timestamp cannot be changed.');
    }
  }

  Future<void> _replaceSelections(
    Transaction txn, {
    required int planId,
    required List<PlanSelection> selections,
  }) async {
    await txn.delete(
      DatabaseSchema.selectionTable,
      where: 'plan_id = ?',
      whereArgs: [planId],
    );

    await _insertSelections(txn, selections);
  }
}
