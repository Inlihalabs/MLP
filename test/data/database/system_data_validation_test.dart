import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/database/system_data_access.dart';
import 'package:my_look_planner/models/system_group.dart';

void main() {
  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late Database db;

  const objectCounterKey = DatabaseSchema.nextObjectIdKey;
  const planCounterKey = DatabaseSchema.nextPlanIdKey;

  const maxEntityId = SystemDataAccess.maxEntityId;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_system_data_validation_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'mlp.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
    );

    await appDatabase.open();

    db = appDatabase.database;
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

  Future<void> validate() {
    return DatabaseSchema.validateSystemData(db);
  }

  Future<void> setCounter(String key, String value) async {
    final updatedCount = await db.update(
      DatabaseSchema.metadataTable,
      {'value': value},
      where: 'key = ?',
      whereArgs: [key],
    );

    expect(updatedCount, 1);
  }

  Future<void> removeCounter(String key) async {
    final deletedCount = await db.delete(
      DatabaseSchema.metadataTable,
      where: 'key = ?',
      whereArgs: [key],
    );

    expect(deletedCount, 1);
  }

  Future<void> setGroupEnabled(SystemGroup group, bool enabled) async {
    final updatedCount = await db.update(
      DatabaseSchema.configurationTable,
      {'enabled': enabled ? 1 : 0},
      where: 'group_id = ?',
      whereArgs: [group.id],
    );

    expect(updatedCount, 1);
  }

  Future<Map<String, List<Map<String, Object?>>>> readDatabaseState() async {
    return {
      DatabaseSchema.configurationTable: await db.query(
        DatabaseSchema.configurationTable,
        orderBy: 'group_id ASC',
      ),
      DatabaseSchema.metadataTable: await db.query(
        DatabaseSchema.metadataTable,
        orderBy: 'key ASC',
      ),
      DatabaseSchema.collectionTable: await db.query(
        DatabaseSchema.collectionTable,
        orderBy: 'object_id ASC',
      ),
      DatabaseSchema.planTable: await db.query(
        DatabaseSchema.planTable,
        orderBy: 'plan_id ASC',
      ),
      DatabaseSchema.selectionTable: await db.query(
        DatabaseSchema.selectionTable,
        orderBy: 'plan_id ASC, object_id ASC',
      ),
    };
  }

  Future<void> expectRejectedWithoutMutation() async {
    final before = await readDatabaseState();

    await expectLater(validate(), throwsA(isA<StateError>()));

    final after = await readDatabaseState();

    expect(after, equals(before));
  }

  Future<void> expectInvalidCounter(String value) async {
    await setCounter(objectCounterKey, value);

    await expectRejectedWithoutMutation();
  }

  // --------------------------------------------------
  // Group A - Valid system data
  // --------------------------------------------------

  group('Valid system data', () {
    test('SDV-01: fresh production database passes validation', () async {
      await expectLater(validate(), completes);

      final configurations = await db.query(DatabaseSchema.configurationTable);

      final metadata = await db.query(DatabaseSchema.metadataTable);

      expect(configurations.length, SystemGroup.values.length);
      expect(metadata.length, 2);
    });

    test('SDV-02: mixed enabled and disabled groups are valid', () async {
      await setGroupEnabled(SystemGroup.clothes, false);
      await setGroupEnabled(SystemGroup.hair, false);
      await setGroupEnabled(SystemGroup.nails, false);

      await expectLater(validate(), completes);
    });

    test('SDV-03: exactly one enabled group is valid', () async {
      for (final group in SystemGroup.values) {
        if (group != SystemGroup.clothes) {
          await setGroupEnabled(group, false);
        }
      }

      await expectLater(validate(), completes);
    });

    test('SDV-04: advanced identity counters are valid', () async {
      await setCounter(objectCounterKey, '1000000');
      await setCounter(planCounterKey, '500000');

      await expectLater(validate(), completes);
    });

    test('SDV-05: maximum counter minus one is valid', () async {
      final value = (maxEntityId - 1).toString();

      await setCounter(objectCounterKey, value);
      await setCounter(planCounterKey, value);

      await expectLater(validate(), completes);
    });

    test('SDV-06: exhausted identity counters remain valid', () async {
      final value = maxEntityId.toString();

      await setCounter(objectCounterKey, value);
      await setCounter(planCounterKey, value);

      await expectLater(validate(), completes);
    });

    test('SDV-07: additional metadata is allowed', () async {
      await db.insert(DatabaseSchema.metadataTable, {
        'key': 'futureMetadataKey',
        'value': 'arbitrary metadata value',
      });

      await expectLater(validate(), completes);

      final rows = await db.query(
        DatabaseSchema.metadataTable,
        where: 'key = ?',
        whereArgs: ['futureMetadataKey'],
      );

      expect(rows.single['value'], 'arbitrary metadata value');
    });
  });

  // --------------------------------------------------
  // Group B - Invalid group configuration
  // --------------------------------------------------

  group('Invalid group configuration', () {
    test('SDV-08: missing system group is rejected', () async {
      await db.delete(
        DatabaseSchema.configurationTable,
        where: 'group_id = ?',
        whereArgs: [SystemGroup.clothes.id],
      );

      await expectRejectedWithoutMutation();
    });

    test('SDV-09: missing all system groups is rejected', () async {
      await db.delete(DatabaseSchema.configurationTable);

      await expectRejectedWithoutMutation();
    });

    test('SDV-10: unknown group ID is rejected', () async {
      await db.insert(DatabaseSchema.configurationTable, {
        'group_id': 'unknown_group',
        'enabled': 1,
      });

      await expectRejectedWithoutMutation();
    });

    test('SDV-11: all system groups disabled is rejected', () async {
      await db.update(DatabaseSchema.configurationTable, {'enabled': 0});

      await expectRejectedWithoutMutation();
    });

    test('SDV-12: invalid enabled value is rejected', () async {
      await db.execute('PRAGMA ignore_check_constraints = ON');

      try {
        await db.update(
          DatabaseSchema.configurationTable,
          {'enabled': 2},
          where: 'group_id = ?',
          whereArgs: [SystemGroup.clothes.id],
        );
      } finally {
        await db.execute('PRAGMA ignore_check_constraints = OFF');
      }

      await expectRejectedWithoutMutation();
    });

    test('SDV-13: duplicate group configuration is rejected', () async {
      // Test-only malformed schema.
      // The production primary key normally prevents duplicates.
      final malformedDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDirectory.path, 'duplicate_groups.db'),
      );

      try {
        await malformedDb.execute('''
            CREATE TABLE ${DatabaseSchema.configurationTable} (
              group_id TEXT NOT NULL,
              enabled INTEGER NOT NULL
            )
          ''');

        for (final group in SystemGroup.values) {
          await malformedDb.insert(DatabaseSchema.configurationTable, {
            'group_id': group.id,
            'enabled': 1,
          });
        }

        await malformedDb.insert(DatabaseSchema.configurationTable, {
          'group_id': SystemGroup.clothes.id,
          'enabled': 0,
        });

        final before = await malformedDb.query(
          DatabaseSchema.configurationTable,
          orderBy: 'rowid ASC',
        );

        await expectLater(
          DatabaseSchema.validateSystemData(malformedDb),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('Duplicate group configuration'),
            ),
          ),
        );

        final after = await malformedDb.query(
          DatabaseSchema.configurationTable,
          orderBy: 'rowid ASC',
        );

        expect(after, equals(before));
      } finally {
        await malformedDb.close();
      }
    });
  });

  // --------------------------------------------------
  // Group C - Invalid persistent counters
  // --------------------------------------------------

  group('Invalid persistent counters', () {
    test('SDV-14: missing nextObjectId is rejected', () async {
      await removeCounter(objectCounterKey);

      await expectRejectedWithoutMutation();
    });

    test('SDV-15: missing nextPlanId is rejected', () async {
      await removeCounter(planCounterKey);

      await expectRejectedWithoutMutation();
    });

    test('SDV-16: empty counter is rejected', () async {
      await expectInvalidCounter('');
    });

    test('SDV-17: zero counter is rejected', () async {
      await expectInvalidCounter('0');
    });

    test('SDV-18: negative counter is rejected', () async {
      await expectInvalidCounter('-1');
    });

    test('SDV-19: leading zero is rejected', () async {
      await expectInvalidCounter('001');
    });

    test('SDV-20: explicit positive sign is rejected', () async {
      await expectInvalidCounter('+1');
    });

    test('SDV-21: whitespace is rejected', () async {
      for (final value in [' ', ' 1', '1 ', '1\n']) {
        await expectInvalidCounter(value);
      }
    });

    test('SDV-22: decimal counter is rejected', () async {
      await expectInvalidCounter('1.5');
    });

    test('SDV-23: non-numeric counter is rejected', () async {
      await expectInvalidCounter('invalid_counter');
    });

    test('SDV-24: integer overflow is rejected', () async {
      await expectInvalidCounter('9223372036854775808');

      await expectInvalidCounter('999999999999999999999999999999999');
    });

    test('SDV-25: invalid SQLite storage type is rejected', () async {
      // SQLite TEXT affinity does not convert a BLOB
      // into a String.
      await db.rawUpdate(
        '''
          UPDATE ${DatabaseSchema.metadataTable}
          SET value = X'313233'
          WHERE key = ?
          ''',
        [objectCounterKey],
      );

      final rows = await db.rawQuery(
        '''
          SELECT typeof(value) AS storage_type
          FROM ${DatabaseSchema.metadataTable}
          WHERE key = ?
          ''',
        [objectCounterKey],
      );

      expect(rows.single['storage_type'], 'blob');

      await expectRejectedWithoutMutation();
    });
  });

  // --------------------------------------------------
  // Group D - Read-only and transaction integrity
  // --------------------------------------------------

  group('Read-only and transaction integrity', () {
    test('SDV-26: successful validation does not modify data', () async {
      await db.insert(DatabaseSchema.collectionTable, {
        'object_id': 1,
        'group_id': SystemGroup.clothes.id,
        'name': 'Test shirt',
        'status': 0,
        'created_at': 1000,
        'purchase_value': 12500,
        'purchase_currency': 'USD',
        'purchase_date': '2027-01-01',
      });

      await db.insert(DatabaseSchema.planTable, {
        'plan_id': 1,
        'plan_date': '2027-01-01',
        'name': 'Test plan',
        'rating': 3,
        'created_at': 2000,
      });

      await db.insert(DatabaseSchema.selectionTable, {
        'plan_id': 1,
        'object_id': 1,
      });

      await setCounter(objectCounterKey, '2');
      await setCounter(planCounterKey, '2');

      await setGroupEnabled(SystemGroup.hair, false);

      await db.insert(DatabaseSchema.metadataTable, {
        'key': 'customMetadata',
        'value': 'preserve me',
      });

      final before = await readDatabaseState();

      for (var i = 0; i < 3; i++) {
        await validate();
      }

      final after = await readDatabaseState();

      expect(after, equals(before));
    });

    test('SDV-27: failed validation does not repair system data', () async {
      await setGroupEnabled(SystemGroup.hair, false);

      await setCounter(objectCounterKey, '500');

      await removeCounter(planCounterKey);

      await db.insert(DatabaseSchema.metadataTable, {
        'key': 'customMetadata',
        'value': 'preserve me',
      });

      await expectRejectedWithoutMutation();
      await expectRejectedWithoutMutation();

      final rows = await db.query(
        DatabaseSchema.metadataTable,
        where: 'key = ?',
        whereArgs: [planCounterKey],
      );

      expect(rows, isEmpty);
    });

    test('SDV-28: validation failure rolls back schema creation', () async {
      final failedPath = p.join(tempDirectory.path, 'failed_creation.db');

      final failingDatabase = AppDatabase(
        factory: databaseFactoryFfi,
        databasePath: failedPath,
        schemaVersion: DatabaseSchema.version,
        onCreate: (database, version) async {
          await DatabaseSchema.create(database, version);

          // Simulate invalid system data before the
          // onCreate transaction is committed.
          await database.delete(
            DatabaseSchema.metadataTable,
            where: 'key = ?',
            whereArgs: [planCounterKey],
          );

          await DatabaseSchema.validateSystemData(database);
        },
      );

      try {
        await expectLater(failingDatabase.open(), throwsA(isA<StateError>()));

        expect(failingDatabase.isOpen, isFalse);
      } finally {
        await failingDatabase.close();
      }

      // Inspect the database without creating a new schema.
      final inspectionDb = await databaseFactoryFfi.openDatabase(failedPath);

      try {
        final tables = await inspectionDb.rawQuery('''
            SELECT name
            FROM sqlite_master
            WHERE type = 'table'
              AND name NOT LIKE 'sqlite_%'
          ''');

        final versionRows = await inspectionDb.rawQuery('PRAGMA user_version');

        expect(tables, isEmpty);
        expect(versionRows.single['user_version'], 0);
      } finally {
        await inspectionDb.close();
      }

      // Retry using the real production creation callback.
      final recoveredDatabase = AppDatabase(
        factory: databaseFactoryFfi,
        databasePath: failedPath,
        schemaVersion: DatabaseSchema.version,
        onCreate: DatabaseSchema.create,
      );

      try {
        await recoveredDatabase.open();

        expect(recoveredDatabase.isOpen, isTrue);

        await DatabaseSchema.validateSystemData(recoveredDatabase.database);

        final groups = await recoveredDatabase.database.query(
          DatabaseSchema.configurationTable,
        );

        final metadata = await recoveredDatabase.database.query(
          DatabaseSchema.metadataTable,
        );

        expect(groups.length, SystemGroup.values.length);
        expect(metadata.length, 2);
      } finally {
        await recoveredDatabase.close();
      }
    });
  });
}
