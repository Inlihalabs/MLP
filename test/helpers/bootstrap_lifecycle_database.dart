import 'dart:async';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/database_schema.dart';

import 'bootstrap_test_helper.dart';

/// Test-only adapter that pauses the first metadata read
/// after database opening and validation have completed.
class BootstrapLifecycleDatabase extends BootstrapTestDatabase {
  BootstrapLifecycleDatabase({required super.databasePath});

  final Completer<void> _metadataReadGate = Completer<void>();

  int interceptedMetadataReads = 0;

  bool get hasPendingMetadataRead =>
      interceptedMetadataReads > 0 && !_metadataReadGate.isCompleted;

  void releaseMetadataRead() {
    if (!_metadataReadGate.isCompleted) {
      _metadataReadGate.complete();
    }
  }

  Database get underlyingDatabase => super.database;

  @override
  Database get database {
    final connection = super.database;

    if (_metadataReadGate.isCompleted) {
      return connection;
    }

    return _LifecycleQueryProxy(
      connection: connection,
      beforeMetadataRead: () async {
        interceptedMetadataReads++;

        await _metadataReadGate.future;
      },
    );
  }
}

class _LifecycleQueryProxy implements Database {
  _LifecycleQueryProxy({
    required this._connection,
    required this._beforeMetadataRead,
  });

  final Database _connection;

  final Future<void> Function() _beforeMetadataRead;

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (table == DatabaseSchema.metadataTable) {
      await _beforeMetadataRead();
    }

    return _connection.query(
      table,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    throw UnsupportedError(
      'Unexpected database operation in lifecycle test: '
      '${invocation.memberName}',
    );
  }
}
