import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/repositories/group_configuration_repository.dart';
import 'package:my_look_planner/models/system_group.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late GroupConfigurationRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_group_configuration_repository_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'group_configuration_test.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
    );

    await appDatabase.open();

    repository = GroupConfigurationRepository(appDatabase);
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

  // Test-only fixture mutation.
  //
  // Production group disabling must use the complete
  // composite operation implemented later in B.06.

  Future<void> forceGroupEnabled(SystemGroup group, bool enabled) async {
    final updatedCount = await appDatabase.database.update(
      DatabaseSchema.configurationTable,
      {'enabled': enabled ? 1 : 0},
      where: 'group_id = ?',
      whereArgs: [group.id],
    );

    expect(updatedCount, 1);
  }

  Future<void> disableAllExcept(SystemGroup enabledGroup) async {
    await appDatabase.database.update(
      DatabaseSchema.configurationTable,
      {'enabled': 0},
      where: 'group_id != ?',
      whereArgs: [enabledGroup.id],
    );

    await forceGroupEnabled(enabledGroup, true);
  }

  Future<List<Map<String, Object?>>> readRawConfigurations() {
    return appDatabase.database.query(
      DatabaseSchema.configurationTable,
      orderBy: 'group_id ASC',
    );
  }

  Future<List<List<Map<String, Object?>>>> readNonConfigurationTables() async {
    final db = appDatabase.database;

    return [
      await db.query(DatabaseSchema.collectionTable, orderBy: 'object_id ASC'),
      await db.query(DatabaseSchema.planTable, orderBy: 'plan_id ASC'),
      await db.query(
        DatabaseSchema.selectionTable,
        orderBy: 'plan_id ASC, object_id ASC',
      ),
      await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
    ];
  }

  // --------------------------------------------------
  // Initial configuration and typed access
  // --------------------------------------------------

  group('Initial configuration and typed access', () {
    test('GRT-01 - Read all initial configurations', () async {
      final configurations = await repository.getAllConfigurations();

      expect(configurations.length, 10);

      expect(
        configurations.map((item) => item.group).toList(),
        SystemGroup.values,
      );

      expect(configurations.every((item) => item.enabled), isTrue);
    });

    test('GRT-02 - Read each system group configuration', () async {
      for (final group in SystemGroup.values) {
        final configuration = await repository.getConfiguration(group);

        expect(configuration.group, group);
        expect(configuration.enabled, isTrue);
      }
    });

    test('GRT-03 - Read initial enabled and disabled groups', () async {
      expect(await repository.getEnabledGroups(), SystemGroup.values);

      expect(await repository.getDisabledGroups(), isEmpty);

      for (final group in SystemGroup.values) {
        expect(await repository.isGroupEnabled(group), isTrue);
      }
    });

    test('GRT-04 - Return unmodifiable configuration list', () async {
      final configurations = await repository.getAllConfigurations();

      expect(() => configurations.clear(), throwsUnsupportedError);

      expect(
        () => configurations[0] = configurations[1],
        throwsUnsupportedError,
      );

      expect((await repository.getAllConfigurations()).length, 10);
    });
  });

  // --------------------------------------------------
  // Ordering and filtering
  // --------------------------------------------------

  group('Ordering and filtering', () {
    test(
      'GRT-05 - Preserve canonical order after reversed insertion',
      () async {
        final db = appDatabase.database;

        await db.transaction((txn) async {
          await txn.delete(DatabaseSchema.configurationTable);

          for (final group in SystemGroup.values.reversed) {
            await txn.insert(DatabaseSchema.configurationTable, {
              'group_id': group.id,
              'enabled': 1,
            });
          }
        });

        final configurations = await repository.getAllConfigurations();

        expect(
          configurations.map((item) => item.group).toList(),
          SystemGroup.values,
        );
      },
    );

    test(
      'GRT-06 - Filter mixed configuration states in canonical order',
      () async {
        final disabledGroups = [
          SystemGroup.footwear,
          SystemGroup.cosmetics,
          SystemGroup.nails,
          SystemGroup.beard,
        ];

        for (final group in disabledGroups.reversed) {
          await forceGroupEnabled(group, false);
        }

        final expectedEnabled = SystemGroup.values
            .where((group) => !disabledGroups.contains(group))
            .toList();

        expect(await repository.getEnabledGroups(), expectedEnabled);

        expect(await repository.getDisabledGroups(), disabledGroups);

        final configurations = await repository.getAllConfigurations();

        expect(
          configurations.map((item) => item.group).toList(),
          SystemGroup.values,
        );

        for (final configuration in configurations) {
          expect(
            configuration.enabled,
            !disabledGroups.contains(configuration.group),
          );
        }
      },
    );

    test('GRT-07 - Read disabled group through typed APIs', () async {
      await forceGroupEnabled(SystemGroup.fragrances, false);

      final configuration = await repository.getConfiguration(
        SystemGroup.fragrances,
      );

      expect(configuration.group, SystemGroup.fragrances);

      expect(configuration.enabled, isFalse);

      expect(await repository.isGroupEnabled(SystemGroup.fragrances), isFalse);

      expect(await repository.isGroupEnabled(SystemGroup.clothes), isTrue);
    });

    test('GRT-08 - Accept exactly one enabled group', () async {
      // Every system group can independently satisfy
      // the minimum-one-enabled-group rule.

      for (final group in SystemGroup.values) {
        await disableAllExcept(group);

        expect(await repository.getEnabledGroups(), [group]);

        expect(
          await repository.getDisabledGroups(),
          SystemGroup.values.where((item) => item != group).toList(),
        );

        expect((await repository.getAllConfigurations()).length, 10);
      }
    });
  });

  // --------------------------------------------------
  // Configuration integrity
  // --------------------------------------------------

  group('Configuration integrity', () {
    test('GRT-09 - Reject missing requested configuration', () async {
      await appDatabase.database.delete(
        DatabaseSchema.configurationTable,
        where: 'group_id = ?',
        whereArgs: [SystemGroup.clothes.id],
      );

      await expectLater(
        () async => repository.getConfiguration(SystemGroup.clothes),
        throwsStateError,
      );

      await expectLater(
        repository.isGroupEnabled(SystemGroup.clothes),
        throwsStateError,
      );

      await expectLater(
        repository.enableGroup(SystemGroup.clothes),
        throwsStateError,
      );

      expect((await readRawConfigurations()).length, 9);
    });

    test('GRT-10 - Reject incomplete configuration set', () async {
      await appDatabase.database.delete(
        DatabaseSchema.configurationTable,
        where: 'group_id = ?',
        whereArgs: [SystemGroup.beard.id],
      );

      await expectLater(
        () async => repository.getAllConfigurations(),
        throwsStateError,
      );

      await expectLater(repository.getEnabledGroups(), throwsStateError);

      await expectLater(repository.getDisabledGroups(), throwsStateError);

      // Single-group reads validate only the requested group.

      expect(await repository.isGroupEnabled(SystemGroup.clothes), isTrue);

      expect((await readRawConfigurations()).length, 9);
    });

    test('GRT-11 - Reject unknown system group records', () async {
      await appDatabase.database.insert(DatabaseSchema.configurationTable, {
        'group_id': 'unknown_group',
        'enabled': 1,
      });

      final before = await readRawConfigurations();

      await expectLater(
        () async => repository.getAllConfigurations(),
        throwsStateError,
      );

      await expectLater(repository.getEnabledGroups(), throwsStateError);

      await expectLater(repository.getDisabledGroups(), throwsStateError);

      await expectLater(
        repository.enableGroup(SystemGroup.clothes),
        throwsStateError,
      );

      expect(await readRawConfigurations(), before);
    });

    test('GRT-12 - Reject all-disabled configuration set', () async {
      await appDatabase.database.update(DatabaseSchema.configurationTable, {
        'enabled': 0,
      });

      final before = await readRawConfigurations();

      await expectLater(
        () async => repository.getAllConfigurations(),
        throwsStateError,
      );

      await expectLater(repository.getEnabledGroups(), throwsStateError);

      await expectLater(repository.getDisabledGroups(), throwsStateError);

      await expectLater(
        repository.enableGroup(SystemGroup.clothes),
        throwsStateError,
      );

      // Single-group read remains valid within its scope.

      expect(await repository.isGroupEnabled(SystemGroup.clothes), isFalse);

      // No automatic repair or mutation.

      expect(await readRawConfigurations(), before);
    });

    test('GRT-13 - Reject invalid stored enabled value', () async {
      final db = appDatabase.database;

      // Test-only corruption fixture.
      //
      // Temporarily bypass CHECK constraints to verify
      // repository and mapper defensive validation.

      await db.execute('PRAGMA ignore_check_constraints = ON');

      try {
        final updatedCount = await db.update(
          DatabaseSchema.configurationTable,
          {'enabled': 2},
          where: 'group_id = ?',
          whereArgs: [SystemGroup.clothes.id],
        );

        expect(updatedCount, 1);
      } finally {
        await db.execute('PRAGMA ignore_check_constraints = OFF');
      }

      final before = await readRawConfigurations();

      await expectLater(
        () async => repository.getConfiguration(SystemGroup.clothes),
        throwsStateError,
      );

      await expectLater(
        repository.isGroupEnabled(SystemGroup.clothes),
        throwsStateError,
      );

      await expectLater(
        () async => repository.getAllConfigurations(),
        throwsStateError,
      );

      await expectLater(
        repository.enableGroup(SystemGroup.clothes),
        throwsStateError,
      );

      expect(await readRawConfigurations(), before);
    });
  });

  // --------------------------------------------------
  // Safe enable operation
  // --------------------------------------------------

  group('Safe enable operation', () {
    test('GRT-14 - Enable a disabled system group', () async {
      await forceGroupEnabled(SystemGroup.nails, false);

      expect(await repository.isGroupEnabled(SystemGroup.nails), isFalse);

      await repository.enableGroup(SystemGroup.nails);

      expect(await repository.isGroupEnabled(SystemGroup.nails), isTrue);

      expect(await repository.getEnabledGroups(), SystemGroup.values);

      expect(await repository.getDisabledGroups(), isEmpty);
    });

    test('GRT-15 - Enable an already-enabled group idempotently', () async {
      final before = await readRawConfigurations();

      for (var i = 0; i < 5; i++) {
        await repository.enableGroup(SystemGroup.clothes);
      }

      expect(await readRawConfigurations(), before);
    });

    test('GRT-16 - Enable only the requested group', () async {
      await forceGroupEnabled(SystemGroup.footwear, false);

      await forceGroupEnabled(SystemGroup.cosmetics, false);

      await forceGroupEnabled(SystemGroup.beard, false);

      await repository.enableGroup(SystemGroup.cosmetics);

      expect(await repository.getDisabledGroups(), [
        SystemGroup.footwear,
        SystemGroup.beard,
      ]);

      expect(await repository.isGroupEnabled(SystemGroup.cosmetics), isTrue);

      expect((await readRawConfigurations()).length, 10);
    });

    test(
      'GRT-17 - Preserve other tables and do not restore selections',
      () async {
        final db = appDatabase.database;

        // Create a consistent fixture representing a group
        // that was previously disabled.
        //
        // Historical selection remains.
        // Future plan remains without its removed selection.

        await db.transaction((txn) async {
          await txn.insert(DatabaseSchema.collectionTable, {
            'object_id': 1,
            'group_id': SystemGroup.hair.id,
            'name': 'Test Hairstyle',
            'status': 0,
            'created_at': 1798502400000,
          });

          await txn.insert(DatabaseSchema.planTable, {
            'plan_id': 1,
            'plan_date': '2026-12-30',
            'name': 'Historical Plan',
            'rating': 5,
            'created_at': 1798588800000,
          });

          await txn.insert(DatabaseSchema.planTable, {
            'plan_id': 2,
            'plan_date': '2027-01-01',
            'name': 'Future Plan',
            'rating': 0,
            'created_at': 1798588800000,
          });

          await txn.insert(DatabaseSchema.selectionTable, {
            'plan_id': 1,
            'object_id': 1,
            'service_cost': 100000,
            'service_currency': 'VND',
          });

          await txn.update(
            DatabaseSchema.metadataTable,
            {'value': '2'},
            where: 'key = ?',
            whereArgs: [DatabaseSchema.nextObjectIdKey],
          );

          await txn.update(
            DatabaseSchema.metadataTable,
            {'value': '3'},
            where: 'key = ?',
            whereArgs: [DatabaseSchema.nextPlanIdKey],
          );

          await txn.update(
            DatabaseSchema.configurationTable,
            {'enabled': 0},
            where: 'group_id = ?',
            whereArgs: [SystemGroup.hair.id],
          );
        });

        final before = await readNonConfigurationTables();

        expect(await repository.isGroupEnabled(SystemGroup.hair), isFalse);

        await repository.enableGroup(SystemGroup.hair);

        expect(await repository.isGroupEnabled(SystemGroup.hair), isTrue);

        expect(await readNonConfigurationTables(), before);

        final selections = await db.query(DatabaseSchema.selectionTable);

        expect(selections.length, 1);
        expect(selections.single['plan_id'], 1);
        expect(selections.single['object_id'], 1);

        final futureSelections = await db.query(
          DatabaseSchema.selectionTable,
          where: 'plan_id = ?',
          whereArgs: [2],
        );

        expect(futureSelections, isEmpty);
      },
    );
  });

  // --------------------------------------------------
  // Persistence and concurrency
  // --------------------------------------------------

  group('Persistence and concurrency', () {
    test('GRT-18 - Preserve configuration after database reopen', () async {
      await forceGroupEnabled(SystemGroup.footwear, false);

      await forceGroupEnabled(SystemGroup.nails, false);

      await repository.enableGroup(SystemGroup.nails);

      final before = await readRawConfigurations();

      await appDatabase.close();
      await appDatabase.open();

      repository = GroupConfigurationRepository(appDatabase);

      expect(await readRawConfigurations(), before);

      expect(await repository.getDisabledGroups(), [SystemGroup.footwear]);

      expect(await repository.isGroupEnabled(SystemGroup.nails), isTrue);
    });

    test('GRT-19 - Handle concurrent enable requests', () async {
      await disableAllExcept(SystemGroup.clothes);

      final requests = <Future<void>>[];

      for (var i = 0; i < 3; i++) {
        for (final group in SystemGroup.values) {
          requests.add(repository.enableGroup(group));
        }
      }

      expect(requests.length, 30);

      await Future.wait(requests);

      expect(await repository.getEnabledGroups(), SystemGroup.values);

      expect(await repository.getDisabledGroups(), isEmpty);

      expect((await readRawConfigurations()).length, 10);
    });

    test('GRT-20 - Reject repository access after database close', () async {
      await appDatabase.close();

      await expectLater(
        () async => repository.getAllConfigurations(),
        throwsStateError,
      );

      await expectLater(
        () async => repository.getConfiguration(SystemGroup.clothes),
        throwsStateError,
      );

      await expectLater(
        repository.isGroupEnabled(SystemGroup.clothes),
        throwsStateError,
      );

      await expectLater(repository.getEnabledGroups(), throwsStateError);

      await expectLater(repository.getDisabledGroups(), throwsStateError);

      await expectLater(
        repository.enableGroup(SystemGroup.clothes),
        throwsStateError,
      );
    });
  });
}
