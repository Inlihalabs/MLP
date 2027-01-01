import 'package:sqflite/sqflite.dart';

import '../../models/system_group.dart';
import '../../core/validation/domain_validation.dart';
import 'system_data_access.dart';

class DatabaseSchema {
  DatabaseSchema._();

  // --------------------------------------------------
  // Schema version
  // --------------------------------------------------

  static const int version = 1;

  // --------------------------------------------------
  // Table names
  // --------------------------------------------------

  static const String collectionTable = 'collection_objects';
  static const String planTable = 'daily_plans';
  static const String selectionTable = 'plan_selections';
  static const String configurationTable = 'group_configuration';
  static const String metadataTable = 'metadata';

  // --------------------------------------------------
  // Monetary storage
  // --------------------------------------------------

  static const int monetaryScale = 1000;
  static const int maxMonetaryValue = DomainValidation.maxMonetaryValue;

  // --------------------------------------------------
  // Persistent ID counter keys
  // --------------------------------------------------

  static const String nextObjectIdKey = 'nextObjectId';
  static const String nextPlanIdKey = 'nextPlanId';

  // --------------------------------------------------
  // System groups
  // --------------------------------------------------

  static final List<String> itemGroupIds = List<String>.unmodifiable(
    SystemGroup.values.where((group) => group.isItem).map((group) => group.id),
  );

  static final List<String> styleGroupIds = List<String>.unmodifiable(
    SystemGroup.values.where((group) => group.isStyle).map((group) => group.id),
  );

  static final List<String> groupIds = List<String>.unmodifiable(
    SystemGroup.values.map((group) => group.id),
  );

  // --------------------------------------------------
  // Physical tables
  // --------------------------------------------------

  static const List<String> tableStatements = [
    // 01 - Group Configuration.
    '''
    CREATE TABLE $configurationTable (
      group_id TEXT NOT NULL PRIMARY KEY,
      enabled INTEGER NOT NULL DEFAULT 1,

      CHECK (
        enabled IN (0, 1)
      )
    )
    ''',

    // 02 - Collection Objects.
    '''
    CREATE TABLE $collectionTable (
      object_id INTEGER PRIMARY KEY,
      group_id TEXT NOT NULL,
      name TEXT NOT NULL,
      note TEXT,
      status INTEGER NOT NULL DEFAULT 0,
      image_ref TEXT,
      created_at INTEGER NOT NULL,
      purchase_value INTEGER,
      purchase_currency TEXT,
      purchase_date TEXT,

      CHECK (object_id > 0),

      CHECK (status IN (0, 1)),

      CHECK (
        typeof(created_at) = 'integer'
      ),

      CHECK (
        purchase_value IS NULL
        OR (
          typeof(purchase_value) = 'integer'
          AND purchase_value BETWEEN
            0 AND $maxMonetaryValue
        )
      ),

      CHECK (
        purchase_value IS NULL
        OR purchase_currency IS NOT NULL
      ),

      FOREIGN KEY (group_id)
        REFERENCES $configurationTable (group_id)
        ON DELETE RESTRICT
    )
    ''',

    // 03 - Daily Plans.
    '''
    CREATE TABLE $planTable (
      plan_id INTEGER PRIMARY KEY,
      plan_date TEXT NOT NULL,
      name TEXT NOT NULL,
      note TEXT,
      rating INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,

      CHECK (plan_id > 0),

      CHECK (
        typeof(rating) = 'integer'
        AND rating BETWEEN 0 AND 5
      ),

      CHECK (
        typeof(created_at) = 'integer'
      )
    )
    ''',

    // 04 - Plan Selections.
    '''
    CREATE TABLE $selectionTable (
      plan_id INTEGER NOT NULL,
      object_id INTEGER NOT NULL,
      service_cost INTEGER,
      service_currency TEXT,

      PRIMARY KEY (plan_id, object_id),

      CHECK (
        service_cost IS NULL
        OR (
          typeof(service_cost) = 'integer'
          AND service_cost BETWEEN
            0 AND $maxMonetaryValue
        )
      ),

      CHECK (
        service_cost IS NULL
        OR service_currency IS NOT NULL
      ),

      FOREIGN KEY (plan_id)
        REFERENCES $planTable (plan_id)
        ON DELETE CASCADE,

      FOREIGN KEY (object_id)
        REFERENCES $collectionTable (object_id)
        ON DELETE RESTRICT
    )
    ''',

    // 05 - Metadata.
    '''
    CREATE TABLE $metadataTable (
      key TEXT NOT NULL PRIMARY KEY,
      value TEXT NOT NULL
    )
    ''',
  ];

  // --------------------------------------------------
  // Secondary indexes
  // --------------------------------------------------

  static const List<String> indexStatements = [
    '''
    CREATE INDEX idx_collection_group_status
    ON $collectionTable (group_id, status)
    ''',

    '''
    CREATE INDEX idx_daily_plans_date
    ON $planTable (plan_date)
    ''',

    '''
    CREATE INDEX idx_plan_selections_object
    ON $selectionTable (object_id)
    ''',

    '''
    CREATE INDEX idx_collection_purchase_date
    ON $collectionTable (purchase_date)
    ''',
  ];

  // --------------------------------------------------
  // Schema creation
  // --------------------------------------------------

  static Future<void> create(Database db, int requestedVersion) async {
    if (requestedVersion != version) {
      throw StateError(
        'Unsupported schema creation version: '
        '$requestedVersion. Expected: $version.',
      );
    }

    await _createTables(db);
    await _createIndexes(db);
    await _initializeGroups(db);
    await _initializeMetadata(db);

    await validateSystemData(db);
  }

  // --------------------------------------------------
  // System data validation
  // --------------------------------------------------

  static Future<void> validateSystemData(DatabaseExecutor executor) async {
    // Validate the complete system group configuration.
    await SystemDataAccess.readAllGroupConfigurations(executor);

    // Validate both persistent identity counters.
    for (final counterKey in [nextObjectIdKey, nextPlanIdKey]) {
      final rawValue = await SystemDataAccess.readRequiredMetadataValue(
        executor,
        counterKey,
      );

      SystemDataAccess.parseIdentityCounter(counterKey, rawValue);
    }
  }

  // --------------------------------------------------
  // Create physical tables
  // --------------------------------------------------

  static Future<void> _createTables(DatabaseExecutor executor) async {
    for (final statement in tableStatements) {
      await executor.execute(statement);
    }
  }

  // --------------------------------------------------
  // Create secondary indexes
  // --------------------------------------------------

  static Future<void> _createIndexes(DatabaseExecutor executor) async {
    for (final statement in indexStatements) {
      await executor.execute(statement);
    }
  }

  // --------------------------------------------------
  // Initialize system groups
  // --------------------------------------------------

  static Future<void> _initializeGroups(DatabaseExecutor executor) async {
    final batch = executor.batch();

    for (final groupId in groupIds) {
      batch.insert(configurationTable, {'group_id': groupId, 'enabled': 1});
    }

    await batch.commit(noResult: true);
  }

  // --------------------------------------------------
  // Initialize production metadata
  // --------------------------------------------------

  static Future<void> _initializeMetadata(DatabaseExecutor executor) async {
    final batch = executor.batch();

    batch.insert(metadataTable, {'key': nextObjectIdKey, 'value': '1'});

    batch.insert(metadataTable, {'key': nextPlanIdKey, 'value': '1'});

    await batch.commit(noResult: true);
  }
}
