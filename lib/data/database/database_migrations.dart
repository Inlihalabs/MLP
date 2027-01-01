import 'package:sqflite/sqflite.dart';

import 'database_schema.dart';

class DatabaseMigrations {
  DatabaseMigrations._();

  // --------------------------------------------------
  // Production migration entry point
  // --------------------------------------------------

  static Future<void> upgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    _validateUpgradeRequest(oldVersion, newVersion);

    for (var version = oldVersion; version < newVersion; version++) {
      await _migrateToNextVersion(db, version);
    }

    await DatabaseSchema.validateSystemData(db);
  }

  // --------------------------------------------------
  // Upgrade request validation
  // --------------------------------------------------

  static void _validateUpgradeRequest(int oldVersion, int newVersion) {
    if (oldVersion < 1 || oldVersion >= newVersion) {
      throw StateError(
        'Invalid database upgrade request: '
        '$oldVersion -> $newVersion.',
      );
    }

    if (newVersion != DatabaseSchema.version) {
      throw StateError(
        'Unsupported database upgrade target: '
        '$newVersion. Expected: ${DatabaseSchema.version}.',
      );
    }
  }

  // --------------------------------------------------
  // Sequential migration execution
  // --------------------------------------------------

  static Future<void> _migrateToNextVersion(
    Database db,
    int currentVersion,
  ) async {
    // Production schema is currently version 1.
    //
    // Future migrations must explicitly implement each
    // supported version transition.
    //
    // Never silently skip an unsupported migration step.

    throw StateError(
      'Missing database migration step: '
      '$currentVersion -> ${currentVersion + 1}.',
    );
  }
}
