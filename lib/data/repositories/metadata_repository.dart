import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../database/database_schema.dart';
import '../database/system_data_access.dart';

class MetadataRepository {
  MetadataRepository(this._appDatabase);

  final AppDatabase _appDatabase;

  // --------------------------------------------------
  // Identity limits and protected metadata keys
  // --------------------------------------------------

  static const int maxEntityId = SystemDataAccess.maxEntityId;

  static const Set<String> _protectedKeys = {
    DatabaseSchema.nextObjectIdKey,
    DatabaseSchema.nextPlanIdKey,
  };

  // --------------------------------------------------
  // Metadata retrieval
  // --------------------------------------------------

  Future<String?> getValue(String key) async {
    _validateKey(key);

    return SystemDataAccess.readMetadataValue(_appDatabase.database, key);
  }

  Future<String> requireValue(String key) async {
    _validateKey(key);

    return SystemDataAccess.readRequiredMetadataValue(
      _appDatabase.database,
      key,
    );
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
    final rawValue = await SystemDataAccess.readRequiredMetadataValue(
      txn,
      counterKey,
    );

    final currentId = SystemDataAccess.parseIdentityCounter(
      counterKey,
      rawValue,
    );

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
  // Metadata integrity validation
  // --------------------------------------------------

  static void _validateKey(String key) {
    if (key.trim().isEmpty) {
      throw ArgumentError.value(key, 'key', 'Metadata key must not be blank.');
    }
  }
}
