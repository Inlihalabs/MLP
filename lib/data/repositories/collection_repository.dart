import 'package:sqflite/sqflite.dart';

import '../../core/validation/domain_validation.dart';
import '../../models/collection_object.dart';
import '../../models/system_group.dart';
import '../database/app_database.dart';
import '../database/database_schema.dart';
import '../mappers/sqflite_model_mapper.dart';
import 'metadata_repository.dart';
import '../database/collection_cleanup.dart';
import '../database/plan_lifecycle_sql.dart';

class CollectionRepository {
  CollectionRepository(this._appDatabase, this._metadataRepository);

  final AppDatabase _appDatabase;
  final MetadataRepository _metadataRepository;

  // --------------------------------------------------
  // Public read APIs
  // --------------------------------------------------

  Future<CollectionObject?> getObject(int objectId) async {
    DomainValidation.validateEntityId(objectId);

    return _readObject(_appDatabase.database, objectId);
  }

  Future<CollectionObject> requireObject(int objectId) async {
    DomainValidation.validateEntityId(objectId);

    return _readRequiredObject(_appDatabase.database, objectId);
  }

  Future<List<CollectionObject>> getAvailableObjects(SystemGroup group) {
    return _readObjectsByStatus(
      _appDatabase.database,
      group,
      CollectionObjectStatus.available,
    );
  }

  Future<List<CollectionObject>> getEndedObjects(SystemGroup group) {
    return _readObjectsByStatus(
      _appDatabase.database,
      group,
      CollectionObjectStatus.ended,
    );
  }

  // --------------------------------------------------
  // Object creation
  // --------------------------------------------------

  Future<CollectionObject> createObject({
    required SystemGroup group,
    required String name,
    String? note,
    String? imageRef,
    int? purchaseValue,
    String? purchaseCurrency,
    String? purchaseDate,
  }) async {
    _validateObjectFields(
      group: group,
      name: name,
      note: note,
      purchaseValue: purchaseValue,
      purchaseCurrency: purchaseCurrency,
      purchaseDate: purchaseDate,
    );

    final db = _appDatabase.database;

    return db.transaction((txn) async {
      await _requireEnabledGroup(txn, group);

      final objectId = await _metadataRepository.allocateObjectId(txn);

      final object = CollectionObject(
        objectId: objectId,
        group: group,
        name: name,
        note: note,
        status: CollectionObjectStatus.available,
        imageRef: imageRef,
        createdAt: DateTime.now().toUtc().millisecondsSinceEpoch,
        purchaseValue: purchaseValue,
        purchaseCurrency: purchaseCurrency,
        purchaseDate: purchaseDate,
      );

      await txn.insert(
        DatabaseSchema.collectionTable,
        SqfliteModelMapper.collectionToRow(object),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      return object;
    });
  }

  // --------------------------------------------------
  // Object update
  // --------------------------------------------------

  Future<CollectionObject> updateObject(CollectionObject object) async {
    DomainValidation.validateEntityId(object.objectId);

    _validateObjectFields(
      group: object.group,
      name: object.name,
      note: object.note,
      purchaseValue: object.purchaseValue,
      purchaseCurrency: object.purchaseCurrency,
      purchaseDate: object.purchaseDate,
    );

    final db = _appDatabase.database;

    return db.transaction((txn) async {
      final existingObject = await _readRequiredObject(txn, object.objectId);

      _validateProtectedAttributes(existingObject, object);

      if (!existingObject.isAvailable) {
        throw StateError(
          'Ended objects cannot be updated: '
          '${object.objectId}.',
        );
      }

      await _requireEnabledGroup(txn, existingObject.group);

      final row = SqfliteModelMapper.collectionToRow(object);

      // Only editable attributes are included in UPDATE.
      final updatedCount = await txn.update(
        DatabaseSchema.collectionTable,
        {
          'name': row['name'],
          'note': row['note'],
          'image_ref': row['image_ref'],
          'purchase_value': row['purchase_value'],
          'purchase_currency': row['purchase_currency'],
          'purchase_date': row['purchase_date'],
        },
        where: 'object_id = ? AND status = ?',
        whereArgs: [object.objectId, 0],
        conflictAlgorithm: ConflictAlgorithm.abort,
      );

      if (updatedCount != 1) {
        throw StateError(
          'Failed to update collection object: '
          '${object.objectId}.',
        );
      }

      return object;
    });
  }

  Future<void> endObject({
    required int objectId,
    required String referenceDate,
  }) async {
    DomainValidation.validateEntityId(objectId);
    DomainValidation.validateCalendarDate(referenceDate);

    await _appDatabase.database.transaction((txn) async {
      final existingObject = await _readRequiredObject(txn, objectId);

      if (existingObject.isAvailable) {
        final updatedCount = await txn.update(
          DatabaseSchema.collectionTable,
          {'status': 1},
          where: 'object_id = ? AND status = 0',
          whereArgs: [objectId],
          conflictAlgorithm: ConflictAlgorithm.abort,
        );

        if (updatedCount != 1) {
          throw StateError('Unable to end collection object $objectId.');
        }
      }

      await txn.rawDelete(
        '''
      DELETE FROM ${DatabaseSchema.selectionTable}
      WHERE object_id = ?
        AND plan_id IN (
          SELECT plan_id
          FROM ${DatabaseSchema.planTable}
          WHERE ${PlanLifecycleSql.active()}
        )
      ''',
        [objectId, ...PlanLifecycleSql.arguments(referenceDate)],
      );

      await CollectionCleanup.cleanupCandidates(txn, [objectId]);
    });
  }

  // --------------------------------------------------
  // Transaction-aware object retrieval
  // --------------------------------------------------

  Future<CollectionObject?> _readObject(
    DatabaseExecutor executor,
    int objectId,
  ) async {
    final rows = await executor.query(
      DatabaseSchema.collectionTable,
      where: 'object_id = ?',
      whereArgs: [objectId],
      limit: 1,
    );

    if (rows.isEmpty) {
      return null;
    }

    return SqfliteModelMapper.collectionFromRow(rows.single);
  }

  Future<CollectionObject> _readRequiredObject(
    DatabaseExecutor executor,
    int objectId,
  ) async {
    final object = await _readObject(executor, objectId);

    if (object == null) {
      throw StateError('Collection object does not exist: $objectId.');
    }

    return object;
  }

  Future<List<CollectionObject>> _readObjectsByStatus(
    DatabaseExecutor executor,
    SystemGroup group,
    CollectionObjectStatus status,
  ) async {
    final statusValue = switch (status) {
      CollectionObjectStatus.available => 0,
      CollectionObjectStatus.ended => 1,
    };

    final rows = await executor.query(
      DatabaseSchema.collectionTable,
      where: 'group_id = ? AND status = ?',
      whereArgs: [group.id, statusValue],
      orderBy: 'object_id ASC',
    );

    return List<CollectionObject>.unmodifiable(
      rows.map(SqfliteModelMapper.collectionFromRow),
    );
  }

  // --------------------------------------------------
  // Transaction-aware group validation
  // --------------------------------------------------

  Future<void> _requireEnabledGroup(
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

    final configuration = SqfliteModelMapper.configurationFromRow(rows.single);

    if (!configuration.enabled) {
      throw StateError('System group is disabled: ${group.id}.');
    }
  }

  // --------------------------------------------------
  // Domain validation
  // --------------------------------------------------

  static void _validateObjectFields({
    required SystemGroup group,
    required String name,
    required String? note,
    required int? purchaseValue,
    required String? purchaseCurrency,
    required String? purchaseDate,
  }) {
    DomainValidation.validateName(name);
    DomainValidation.validateNote(note);

    DomainValidation.validateMonetary(purchaseValue, purchaseCurrency);

    if (purchaseDate != null) {
      DomainValidation.validateCalendarDate(purchaseDate);
    }

    if (group.isStyle &&
        (purchaseValue != null ||
            purchaseCurrency != null ||
            purchaseDate != null)) {
      throw ArgumentError('Style objects cannot contain purchase information.');
    }
  }

  static void _validateProtectedAttributes(
    CollectionObject existing,
    CollectionObject updated,
  ) {
    if (existing.objectId != updated.objectId) {
      throw ArgumentError('Object identity cannot be changed.');
    }

    if (existing.group != updated.group) {
      throw ArgumentError('Object group cannot be changed.');
    }

    if (existing.createdAt != updated.createdAt) {
      throw ArgumentError('Object creation timestamp cannot be changed.');
    }

    if (existing.status != updated.status) {
      throw ArgumentError(
        'Object status cannot be changed through '
        'the general update API.',
      );
    }
  }
}
