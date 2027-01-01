import 'package:sqflite/sqflite.dart';

import '../../models/group_configuration.dart';
import '../../models/system_group.dart';
import '../mappers/sqflite_model_mapper.dart';
import 'database_schema.dart';

class SystemDataAccess {
  SystemDataAccess._();

  // --------------------------------------------------
  // Identity limits
  // --------------------------------------------------

  static const int maxEntityId = 9223372036854775807;

  static final RegExp _positiveDecimalPattern = RegExp(r'^[1-9][0-9]*$');

  // --------------------------------------------------
  // Metadata retrieval
  // --------------------------------------------------

  static Future<String?> readMetadataValue(
    DatabaseExecutor executor,
    String key,
  ) async {
    final rows = await executor.query(
      DatabaseSchema.metadataTable,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );

    if (rows.isEmpty) {
      return null;
    }

    final value = rows.single['value'];

    if (value is! String) {
      throw StateError('Invalid metadata value type for key: $key.');
    }

    return value;
  }

  static Future<String> readRequiredMetadataValue(
    DatabaseExecutor executor,
    String key,
  ) async {
    final value = await readMetadataValue(executor, key);

    if (value == null) {
      throw StateError('Required metadata key is missing: $key.');
    }

    return value;
  }

  // --------------------------------------------------
  // Identity counter validation
  // --------------------------------------------------

  static int parseIdentityCounter(String key, String value) {
    if (!_positiveDecimalPattern.hasMatch(value)) {
      throw StateError('Invalid identity counter format: $key.');
    }

    final parsed = int.tryParse(value, radix: 10);

    if (parsed == null || parsed <= 0 || parsed.toString() != value) {
      throw StateError('Invalid identity counter value: $key.');
    }

    return parsed;
  }

  // --------------------------------------------------
  // Group configuration retrieval
  // --------------------------------------------------

  static Future<List<GroupConfiguration>> readAllGroupConfigurations(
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
