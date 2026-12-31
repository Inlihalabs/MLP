import 'package:sqflite/sqflite.dart';

import '../../core/validation/domain_validation.dart';
import 'database_schema.dart';

/// Transaction-aware cleanup operations for collection objects.
///
/// An object is eligible for automatic deletion only when:
/// - Its status is ended.
/// - No plan selection references the object.
///
/// The caller owns the transaction. This helper never opens,
/// commits, or rolls back a transaction independently.
class CollectionCleanup {
  CollectionCleanup._();

  static const int _queryBatchSize = 500;

  /// Shared eligibility predicate for automatic object cleanup.
  static const String _eligibilityPredicate =
      '''
    status = 1
    AND NOT EXISTS (
      SELECT 1
      FROM ${DatabaseSchema.selectionTable}
      WHERE ${DatabaseSchema.selectionTable}.object_id =
            ${DatabaseSchema.collectionTable}.object_id
    )
  ''';

  /// Deletes eligible ended objects from the supplied candidate IDs.
  ///
  /// Duplicate candidate IDs are ignored.
  /// Missing objects are not treated as errors.
  ///
  /// Returns the number of collection objects actually deleted.
  static Future<int> cleanupCandidates(
    Transaction txn,
    Iterable<int> objectIds,
  ) async {
    final uniqueIds = <int>{};

    for (final objectId in objectIds) {
      DomainValidation.validateEntityId(objectId);
      uniqueIds.add(objectId);
    }

    if (uniqueIds.isEmpty) {
      return 0;
    }

    final candidateIds = uniqueIds.toList(growable: false);

    var deletedCount = 0;

    for (
      var offset = 0;
      offset < candidateIds.length;
      offset += _queryBatchSize
    ) {
      final proposedEnd = offset + _queryBatchSize;

      final end = proposedEnd < candidateIds.length
          ? proposedEnd
          : candidateIds.length;

      final batchIds = candidateIds.sublist(offset, end);

      final placeholders = List<String>.filled(batchIds.length, '?').join(', ');

      deletedCount += await txn.rawDelete('''
        DELETE FROM ${DatabaseSchema.collectionTable}
        WHERE object_id IN ($placeholders)
          AND $_eligibilityPredicate
        ''', batchIds);
    }

    return deletedCount;
  }

  /// Deletes all ended objects that have no remaining references.
  ///
  /// Available objects are always preserved.
  ///
  /// Returns the number of collection objects actually deleted.
  static Future<int> cleanupAllUnreferencedEndedObjects(Transaction txn) async {
    return txn.rawDelete('''
      DELETE FROM ${DatabaseSchema.collectionTable}
      WHERE $_eligibilityPredicate
      ''');
  }
}
