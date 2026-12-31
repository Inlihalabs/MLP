import 'package:sqflite/sqflite.dart';

import '../../models/group_configuration.dart';
import '../../models/system_group.dart';
import '../database/app_database.dart';
import '../database/database_schema.dart';
import '../mappers/sqflite_model_mapper.dart';
import '../../core/validation/domain_validation.dart';
import '../database/plan_lifecycle_sql.dart';

class GroupConfigurationRepository {
  GroupConfigurationRepository(this._appDatabase);

  final AppDatabase _appDatabase;

  // --------------------------------------------------
  // Public read APIs
  // --------------------------------------------------

  Future<List<GroupConfiguration>> getAllConfigurations() {
    return _readAllConfigurations(_appDatabase.database);
  }

  Future<GroupConfiguration> getConfiguration(SystemGroup group) {
    return _readConfiguration(_appDatabase.database, group);
  }

  Future<bool> isGroupEnabled(SystemGroup group) async {
    final configuration = await getConfiguration(group);

    return configuration.enabled;
  }

  Future<List<SystemGroup>> getEnabledGroups() async {
    final configurations = await getAllConfigurations();

    return configurations
        .where((configuration) => configuration.enabled)
        .map((configuration) => configuration.group)
        .toList(growable: false);
  }

  Future<List<SystemGroup>> getDisabledGroups() async {
    final configurations = await getAllConfigurations();

    return configurations
        .where((configuration) => !configuration.enabled)
        .map((configuration) => configuration.group)
        .toList(growable: false);
  }

  // --------------------------------------------------
  // Public write APIs
  // --------------------------------------------------

  Future<void> enableGroup(SystemGroup group) async {
    final db = _appDatabase.database;

    await db.transaction((txn) async {
      final configurations = await _readAllConfigurations(txn);

      final configuration = configurations.firstWhere(
        (configuration) => configuration.group == group,
      );

      // Idempotent operation.
      if (configuration.enabled) {
        return;
      }

      final updatedCount = await txn.update(
        DatabaseSchema.configurationTable,
        {'enabled': 1},
        where: 'group_id = ? AND enabled = ?',
        whereArgs: [group.id, 0],
      );

      if (updatedCount != 1) {
        throw StateError('Failed to enable system group: ${group.id}.');
      }
    });
  }

  Future<void> disableGroup({
    required SystemGroup group,
    required String referenceDate,
  }) async {
    DomainValidation.validateCalendarDate(referenceDate);

    await _appDatabase.database.transaction((txn) async {
      final configurations = await _readAllConfigurations(txn);

      final target = configurations.singleWhere(
        (configuration) => configuration.group == group,
      );

      // Repeated Disable is a successful no-op.
      if (!target.enabled) {
        return;
      }

      // At least one System Group must remain enabled.
      final enabledCount = configurations
          .where((configuration) => configuration.enabled)
          .length;

      if (enabledCount <= 1) {
        throw StateError('At least one group must remain enabled.');
      }

      // Stage 1: Disable the target Group.
      final updatedCount = await txn.update(
        DatabaseSchema.configurationTable,
        {'enabled': 0},
        where: 'group_id = ? AND enabled = 1',
        whereArgs: [group.id],
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      if (updatedCount != 1) {
        throw StateError('Unable to disable group ${group.id}.');
      }

      // Stage 2: Remove Active Plan selections belonging
      // to the disabled Group.
      await txn.rawDelete(
        '''
      DELETE FROM ${DatabaseSchema.selectionTable}
      WHERE object_id IN (
        SELECT object_id
        FROM ${DatabaseSchema.collectionTable}
        WHERE group_id = ?
      )
      AND plan_id IN (
        SELECT plan_id
        FROM ${DatabaseSchema.planTable}
        WHERE ${PlanLifecycleSql.active()}
      )
      ''',
        [group.id, ...PlanLifecycleSql.arguments(referenceDate)],
      );
    });
  }

  // --------------------------------------------------
  // Transaction-aware read helpers
  // --------------------------------------------------

  Future<GroupConfiguration> _readConfiguration(
    DatabaseExecutor executor,
    SystemGroup group,
  ) async {
    final rows = await executor.query(
      DatabaseSchema.configurationTable,
      where: 'group_id = ?',
      whereArgs: [group.id],
      limit: 1,
    );

    if (rows.isEmpty) {
      throw StateError('Group configuration is missing: ${group.id}.');
    }

    return SqfliteModelMapper.configurationFromRow(rows.single);
  }

  Future<List<GroupConfiguration>> _readAllConfigurations(
    DatabaseExecutor executor,
  ) async {
    final rows = await executor.query(DatabaseSchema.configurationTable);

    final configurations = <SystemGroup, GroupConfiguration>{};

    for (final row in rows) {
      final configuration = SqfliteModelMapper.configurationFromRow(row);

      if (configurations.containsKey(configuration.group)) {
        throw StateError(
          'Duplicate group configuration: '
          '${configuration.group.id}.',
        );
      }

      configurations[configuration.group] = configuration;
    }

    final orderedConfigurations = <GroupConfiguration>[];

    for (final group in SystemGroup.values) {
      final configuration = configurations[group];

      if (configuration == null) {
        throw StateError('Group configuration is missing: ${group.id}.');
      }

      orderedConfigurations.add(configuration);
    }

    if (!orderedConfigurations.any((configuration) => configuration.enabled)) {
      throw StateError('At least one system group must be enabled.');
    }

    return List<GroupConfiguration>.unmodifiable(orderedConfigurations);
  }
}
