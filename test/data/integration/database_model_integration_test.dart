import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/mappers/sqflite_model_mapper.dart';
import 'package:my_look_planner/models/collection_object.dart';
import 'package:my_look_planner/models/daily_plan.dart';
import 'package:my_look_planner/models/group_configuration.dart';
import 'package:my_look_planner/models/plan_selection.dart';
import 'package:my_look_planner/models/system_group.dart';

void main() {
  late Directory tempDirectory;
  late AppDatabase appDatabase;

  const timestamp = 1798588800000;

  const object = CollectionObject(
    objectId: 101,
    group: SystemGroup.clothes,
    name: 'Blue Shirt',
    note: 'Favorite shirt',
    imageRef: 'image.png',
    createdAt: timestamp,
    purchaseValue: 150000000,
    purchaseCurrency: 'VND',
    purchaseDate: '2026-12-30',
  );

  const styleObject = CollectionObject(
    objectId: 102,
    group: SystemGroup.hair,
    name: 'Short Hair',
    createdAt: timestamp,
  );

  const plan = DailyPlan(
    planId: 201,
    planDate: '2026-12-30',
    name: 'Daily Outfit',
    note: 'Office',
    rating: 4,
    createdAt: timestamp,
  );

  const selection = PlanSelection(
    planId: 201,
    objectId: 102,
    serviceCost: 50000000,
    serviceCurrency: 'VND',
  );

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_model_integration_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'integration_test.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
    );

    await appDatabase.open();
  });

  tearDown(() async {
    await appDatabase.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  // --------------------------------------------------
  // Integration Test Helpers
  // --------------------------------------------------

  Future<void> insertObject(CollectionObject value) async {
    await appDatabase.database.insert(
      DatabaseSchema.collectionTable,
      SqfliteModelMapper.collectionToRow(value),
    );
  }

  Future<CollectionObject> readObject(int objectId) async {
    final rows = await appDatabase.database.query(
      DatabaseSchema.collectionTable,
      where: 'object_id = ?',
      whereArgs: [objectId],
    );

    expect(rows.length, 1);

    return SqfliteModelMapper.collectionFromRow(rows.single);
  }

  Future<void> insertPlan(DailyPlan value) async {
    await appDatabase.database.insert(
      DatabaseSchema.planTable,
      SqfliteModelMapper.planToRow(value),
    );
  }

  Future<DailyPlan> readPlan(int planId) async {
    final rows = await appDatabase.database.query(
      DatabaseSchema.planTable,
      where: 'plan_id = ?',
      whereArgs: [planId],
    );

    expect(rows.length, 1);

    return SqfliteModelMapper.planFromRow(rows.single);
  }

  Future<void> insertSelection(PlanSelection value) async {
    await appDatabase.database.insert(
      DatabaseSchema.selectionTable,
      SqfliteModelMapper.selectionToRow(value),
    );
  }

  Future<PlanSelection> readSelection(int planId, int objectId) async {
    final rows = await appDatabase.database.query(
      DatabaseSchema.selectionTable,
      where: 'plan_id = ? AND object_id = ?',
      whereArgs: [planId, objectId],
    );

    expect(rows.length, 1);

    return SqfliteModelMapper.selectionFromRow(rows.single);
  }

  Future<GroupConfiguration> readConfiguration(SystemGroup group) async {
    final rows = await appDatabase.database.query(
      DatabaseSchema.configurationTable,
      where: 'group_id = ?',
      whereArgs: [group.id],
    );

    expect(rows.length, 1);

    return SqfliteModelMapper.configurationFromRow(rows.single);
  }

  Future<void> seedSelectionDependencies() async {
    await insertObject(styleObject);
    await insertPlan(plan);
  }

  // --------------------------------------------------
  // SQLite Integration Tests
  // --------------------------------------------------

  test('SIT-01: collection object persistence', () async {
    await insertObject(object);

    final restored = await readObject(object.objectId);

    expect(
      SqfliteModelMapper.collectionToRow(restored),
      SqfliteModelMapper.collectionToRow(object),
    );

    expect(restored.group, SystemGroup.clothes);
    expect(restored.isAvailable, isTrue);
  });

  test('SIT-02: collection nullable fields', () async {
    final value = object.copyWith(
      note: null,
      imageRef: null,
      purchaseValue: null,
      purchaseCurrency: null,
      purchaseDate: null,
    );

    await insertObject(value);

    final restored = await readObject(value.objectId);

    expect(restored.note, isNull);
    expect(restored.imageRef, isNull);
    expect(restored.purchaseValue, isNull);
    expect(restored.purchaseCurrency, isNull);
    expect(restored.purchaseDate, isNull);

    expect(
      SqfliteModelMapper.collectionToRow(restored),
      SqfliteModelMapper.collectionToRow(value),
    );
  });

  test('SIT-03: daily plan persistence', () async {
    await insertPlan(plan);

    final restored = await readPlan(plan.planId);

    expect(
      SqfliteModelMapper.planToRow(restored),
      SqfliteModelMapper.planToRow(plan),
    );

    expect(restored.rating, 4);
    expect(restored.isRated, isTrue);
  });

  test('SIT-04: plan selection persistence', () async {
    await seedSelectionDependencies();
    await insertSelection(selection);

    final restored = await readSelection(selection.planId, selection.objectId);

    expect(
      SqfliteModelMapper.selectionToRow(restored),
      SqfliteModelMapper.selectionToRow(selection),
    );

    expect(restored.serviceCost, 50000000);
    expect(restored.serviceCurrency, 'VND');
  });

  test('SIT-05: initial group configuration mapping', () async {
    final rows = await appDatabase.database.query(
      DatabaseSchema.configurationTable,
    );

    final configurations = rows
        .map(SqfliteModelMapper.configurationFromRow)
        .toList();

    expect(configurations.length, 10);

    expect(
      configurations.map((value) => value.group).toSet(),
      SystemGroup.values.toSet(),
    );

    for (final value in configurations) {
      expect(value.enabled, isTrue);
    }
  });

  test('SIT-06: group configuration update', () async {
    final original = await readConfiguration(SystemGroup.hair);

    final updated = original.copyWith(enabled: false);

    final affectedRows = await appDatabase.database.update(
      DatabaseSchema.configurationTable,
      SqfliteModelMapper.configurationToRow(updated),
      where: 'group_id = ?',
      whereArgs: [updated.group.id],
    );

    expect(affectedRows, 1);

    final restored = await readConfiguration(SystemGroup.hair);

    expect(restored.group, SystemGroup.hair);
    expect(restored.enabled, isFalse);
    expect(original.enabled, isTrue);

    final other = await readConfiguration(SystemGroup.clothes);

    expect(other.enabled, isTrue);
  });

  test('SIT-07: collection immutable update', () async {
    await insertObject(object);

    final updated = object.copyWith(
      name: 'Updated Shirt',
      note: null,
      imageRef: null,
      status: CollectionObjectStatus.ended,
      purchaseValue: null,
      purchaseCurrency: null,
      purchaseDate: null,
    );

    final affectedRows = await appDatabase.database.update(
      DatabaseSchema.collectionTable,
      SqfliteModelMapper.collectionToRow(updated),
      where: 'object_id = ?',
      whereArgs: [updated.objectId],
    );

    expect(affectedRows, 1);

    final restored = await readObject(object.objectId);

    expect(
      SqfliteModelMapper.collectionToRow(restored),
      SqfliteModelMapper.collectionToRow(updated),
    );

    expect(restored.objectId, object.objectId);
    expect(restored.createdAt, object.createdAt);
    expect(restored.isEnded, isTrue);
    expect(restored.note, isNull);
    expect(restored.imageRef, isNull);
    expect(restored.purchaseValue, isNull);
    expect(restored.purchaseCurrency, isNull);
    expect(restored.purchaseDate, isNull);

    expect(object.isAvailable, isTrue);
    expect(object.note, 'Favorite shirt');
  });

  test('SIT-08: daily plan immutable update', () async {
    await insertPlan(plan);

    final updated = plan.copyWith(name: 'Updated Plan', note: null, rating: 0);

    final affectedRows = await appDatabase.database.update(
      DatabaseSchema.planTable,
      SqfliteModelMapper.planToRow(updated),
      where: 'plan_id = ?',
      whereArgs: [updated.planId],
    );

    expect(affectedRows, 1);

    final restored = await readPlan(plan.planId);

    expect(
      SqfliteModelMapper.planToRow(restored),
      SqfliteModelMapper.planToRow(updated),
    );

    expect(restored.planId, plan.planId);
    expect(restored.createdAt, plan.createdAt);
    expect(restored.note, isNull);
    expect(restored.rating, 0);
    expect(restored.isRated, isFalse);

    expect(plan.rating, 4);
    expect(plan.note, 'Office');
  });

  test('SIT-09: plan selection immutable update', () async {
    await seedSelectionDependencies();
    await insertSelection(selection);

    final updated = selection.copyWith(
      serviceCost: null,
      serviceCurrency: null,
    );

    final affectedRows = await appDatabase.database.update(
      DatabaseSchema.selectionTable,
      SqfliteModelMapper.selectionToRow(updated),
      where: 'plan_id = ? AND object_id = ?',
      whereArgs: [updated.planId, updated.objectId],
    );

    expect(affectedRows, 1);

    final restored = await readSelection(selection.planId, selection.objectId);

    expect(restored.planId, selection.planId);
    expect(restored.objectId, selection.objectId);
    expect(restored.serviceCost, isNull);
    expect(restored.serviceCurrency, isNull);

    expect(selection.serviceCost, 50000000);
    expect(selection.serviceCurrency, 'VND');
  });

  test('SIT-10: monetary boundary persistence', () async {
    const maxMoney = DatabaseSchema.maxMonetaryValue;

    await seedSelectionDependencies();

    final values = <int?>[null, 0, 1, maxMoney];

    for (var index = 0; index < values.length; index++) {
      final value = values[index];

      final collection = CollectionObject(
        objectId: 1000 + index,
        group: SystemGroup.clothes,
        name: 'Boundary $index',
        createdAt: timestamp,
        purchaseValue: value,
        purchaseCurrency: value == null ? null : 'VND',
      );

      await insertObject(collection);

      final restored = await readObject(collection.objectId);

      expect(restored.purchaseValue, value);
      expect(restored.purchaseCurrency, collection.purchaseCurrency);

      final rawRows = await appDatabase.database.rawQuery(
        '''
        SELECT typeof(purchase_value) AS value_type
        FROM ${DatabaseSchema.collectionTable}
        WHERE object_id = ?
        ''',
        [collection.objectId],
      );

      expect(rawRows.single['value_type'], value == null ? 'null' : 'integer');
    }

    await insertSelection(selection);

    for (final value in values) {
      final updated = selection.copyWith(
        serviceCost: value,
        serviceCurrency: value == null ? null : 'VND',
      );

      final affectedRows = await appDatabase.database.update(
        DatabaseSchema.selectionTable,
        SqfliteModelMapper.selectionToRow(updated),
        where: 'plan_id = ? AND object_id = ?',
        whereArgs: [updated.planId, updated.objectId],
      );

      expect(affectedRows, 1);

      final restored = await readSelection(updated.planId, updated.objectId);

      expect(restored.serviceCost, value);
      expect(restored.serviceCurrency, updated.serviceCurrency);

      final rawRows = await appDatabase.database.rawQuery(
        '''
        SELECT typeof(service_cost) AS value_type
        FROM ${DatabaseSchema.selectionTable}
        WHERE plan_id = ? AND object_id = ?
        ''',
        [updated.planId, updated.objectId],
      );

      expect(rawRows.single['value_type'], value == null ? 'null' : 'integer');
    }
  });

  test('SIT-11: Unicode text preservation', () async {
    final unicodeObject = object.copyWith(
      name: 'Áo sơ mi 👕',
      note: 'Tiếng Việt · 日本語 · 한국어 · 中文 · 👩‍💻',
    );

    final unicodePlan = plan.copyWith(
      name: '今日のコーディネート',
      note: 'Trang phục hôm nay ❤️',
    );

    await insertObject(unicodeObject);
    await insertPlan(unicodePlan);

    final restoredObject = await readObject(unicodeObject.objectId);

    final restoredPlan = await readPlan(unicodePlan.planId);

    expect(restoredObject.name, unicodeObject.name);
    expect(restoredObject.note, unicodeObject.note);
    expect(restoredPlan.name, unicodePlan.name);
    expect(restoredPlan.note, unicodePlan.note);
  });

  test('SIT-12: database close and reopen persistence', () async {
    await insertObject(object);
    await seedSelectionDependencies();
    await insertSelection(selection);

    final original = await readConfiguration(SystemGroup.beard);

    final disabled = original.copyWith(enabled: false);

    final affectedRows = await appDatabase.database.update(
      DatabaseSchema.configurationTable,
      SqfliteModelMapper.configurationToRow(disabled),
      where: 'group_id = ?',
      whereArgs: [disabled.group.id],
    );

    expect(affectedRows, 1);

    await appDatabase.close();
    expect(appDatabase.isOpen, isFalse);

    await appDatabase.open();
    expect(appDatabase.isOpen, isTrue);

    final restoredObject = await readObject(object.objectId);

    final restoredStyle = await readObject(styleObject.objectId);

    final restoredPlan = await readPlan(plan.planId);

    final restoredSelection = await readSelection(
      selection.planId,
      selection.objectId,
    );

    final restoredConfiguration = await readConfiguration(SystemGroup.beard);

    expect(
      SqfliteModelMapper.collectionToRow(restoredObject),
      SqfliteModelMapper.collectionToRow(object),
    );

    expect(
      SqfliteModelMapper.collectionToRow(restoredStyle),
      SqfliteModelMapper.collectionToRow(styleObject),
    );

    expect(
      SqfliteModelMapper.planToRow(restoredPlan),
      SqfliteModelMapper.planToRow(plan),
    );

    expect(
      SqfliteModelMapper.selectionToRow(restoredSelection),
      SqfliteModelMapper.selectionToRow(selection),
    );

    expect(
      SqfliteModelMapper.configurationToRow(restoredConfiguration),
      SqfliteModelMapper.configurationToRow(disabled),
    );

    final foreignKeys = await appDatabase.database.rawQuery(
      'PRAGMA foreign_keys',
    );

    expect(foreignKeys.single['foreign_keys'], 1);
  });
}
