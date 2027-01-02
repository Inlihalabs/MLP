import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/data/database/database_schema.dart';

import 'bootstrap_test_helper.dart';

/// Test-only database adapter that rejects group snapshot
/// queries after the underlying database has been validated.
class GroupSnapshotFailureDatabase extends BootstrapTestDatabase {
  GroupSnapshotFailureDatabase({required super.databasePath});

  bool rejectGroupSnapshot = true;

  int rejectedGroupQueries = 0;

  Database get underlyingDatabase => super.database;

  @override
  Database get database {
    final connection = super.database;

    if (!rejectGroupSnapshot) {
      return connection;
    }

    return _GroupSnapshotQueryProxy(
      connection: connection,
      onRejectedQuery: () {
        rejectedGroupQueries++;
      },
    );
  }
}

/// Narrow test proxy.
///
/// Only the query and rawInsert operations required by
/// bootstrap initialization are supported.
class _GroupSnapshotQueryProxy implements Database {
  _GroupSnapshotQueryProxy({
    required this._connection,
    required this._onRejectedQuery,
  });

  final Database _connection;

  final void Function() _onRejectedQuery;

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
    if (table == DatabaseSchema.configurationTable) {
      _onRejectedQuery();

      throw StateError('Simulated group snapshot query failure.');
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
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) {
    return _connection.rawInsert(sql, arguments);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    throw UnsupportedError(
      'Unexpected database operation in group snapshot '
      'failure test: ${invocation.memberName}',
    );
  }
}
