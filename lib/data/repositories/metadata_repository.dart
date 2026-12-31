import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../database/database_schema.dart';

class MetadataRepository {
  MetadataRepository(this._appDatabase);

  final AppDatabase _appDatabase;

  // --------------------------------------------------
  // Identity limits and protected metadata keys
  // --------------------------------------------------

  static const int maxEntityId = 9223372036854775807;

  static const Set<String> _protectedKeys = {
    DatabaseSchema.nextObjectIdKey,
    DatabaseSchema.nextPlanIdKey,
  };

  static final RegExp _positiveDecimalPattern = RegExp(r'^[1-9][0-9]*$');

  // --------------------------------------------------
  // Metadata retrieval
  // --------------------------------------------------

  Future<String?> getValue(String key) async {
    _validateKey(key);

    return _readValue(_appDatabase.database, key);
  }

  Future<String> requireValue(String key) async {
    _validateKey(key);

    return _readRequiredValue(_appDatabase.database, key);
  }

  // --------------------------------------------------
  // General metadata mutation
  // --------------------------------------------------

  Future<void> setValue(String key, String value) async {
    _validateKey(key);

    if (_protectedKeys.contains(key)) {
      throw ArgumentError.value(
        key,
        'key',
        'System-managed identity counters cannot be '
            'modified through general metadata APIs.',
      );
    }

    final db = _appDatabase.database;

    await db.rawInsert(
      '''
      INSERT INTO ${DatabaseSchema.metadataTable} (key, value)
      VALUES (?, ?)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value
      ''',
      [key, value],
    );
  }

  // --------------------------------------------------
  // Transaction-required identity allocation
  // --------------------------------------------------

  Future<int> allocateObjectId(Transaction txn) {
    return _allocateId(txn, DatabaseSchema.nextObjectIdKey);
  }

  Future<int> allocatePlanId(Transaction txn) {
    return _allocateId(txn, DatabaseSchema.nextPlanIdKey);
  }

  Future<int> _allocateId(Transaction txn, String counterKey) async {
    final rawValue = await _readRequiredValue(txn, counterKey);

    final currentId = _parseIdentityCounter(counterKey, rawValue);

    if (currentId >= maxEntityId) {
      throw StateError('Identity counter exhausted: $counterKey.');
    }

    final nextId = currentId + 1;

    final updatedCount = await txn.update(
      DatabaseSchema.metadataTable,
      {'value': nextId.toString()},
      where: 'key = ? AND value = ?',
      whereArgs: [counterKey, rawValue],
    );

    if (updatedCount != 1) {
      throw StateError('Failed to advance identity counter: $counterKey.');
    }

    return currentId;
  }

  // --------------------------------------------------
  // Transaction-aware metadata helpers
  // --------------------------------------------------

  Future<String?> _readValue(DatabaseExecutor executor, String key) async {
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

  Future<String> _readRequiredValue(
    DatabaseExecutor executor,
    String key,
  ) async {
    final value = await _readValue(executor, key);

    if (value == null) {
      throw StateError('Required metadata key is missing: $key.');
    }

    return value;
  }

  // --------------------------------------------------
  // Metadata integrity validation
  // --------------------------------------------------

  static void _validateKey(String key) {
    if (key.trim().isEmpty) {
      throw ArgumentError.value(key, 'key', 'Metadata key must not be blank.');
    }
  }

  static int _parseIdentityCounter(String key, String value) {
    if (!_positiveDecimalPattern.hasMatch(value)) {
      throw StateError('Invalid identity counter format: $key.');
    }

    final parsed = int.tryParse(value, radix: 10);

    if (parsed == null || parsed <= 0 || parsed.toString() != value) {
      throw StateError('Invalid identity counter value: $key.');
    }

    return parsed;
  }
}
