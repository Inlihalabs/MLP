import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class AppDatabase {
  AppDatabase({
    DatabaseFactory? factory,
    this._databasePath,
    required this.schemaVersion,
    required this.onCreate,
    this.onUpgrade,
    this.onValidate,
  }) : _factory = factory ?? databaseFactory;

  static const String databaseFileName = 'mlp.db';

  final DatabaseFactory _factory;
  final String? _databasePath;

  final int schemaVersion;
  final OnDatabaseCreateFn onCreate;
  final OnDatabaseVersionChangeFn? onUpgrade;
  final Future<void> Function(Database db)? onValidate;

  Database? _database;
  Future<void>? _openingFuture;
  Future<void>? _closingFuture;

  // --------------------------------------------------
  // Database state
  // --------------------------------------------------

  bool get isOpen => _database?.isOpen ?? false;

  Database get database {
    final current = _database;

    if (current == null || !current.isOpen) {
      throw StateError('Application database is not open.');
    }

    return current;
  }

  // --------------------------------------------------
  // Database path
  // --------------------------------------------------

  Future<String> resolveDatabasePath() async {
    final customPath = _databasePath;

    if (customPath != null) {
      return customPath;
    }

    final directoryPath = await _factory.getDatabasesPath();

    return p.join(directoryPath, databaseFileName);
  }

  // --------------------------------------------------
  // Open
  // --------------------------------------------------

  Future<void> open() async {
    final closing = _closingFuture;

    if (closing != null) {
      await closing;
    }

    if (isOpen) {
      return;
    }

    final opening = _openingFuture;

    if (opening != null) {
      await opening;
      return;
    }

    final operation = _openDatabase();

    _openingFuture = operation;

    try {
      await operation;
    } finally {
      _openingFuture = null;
    }
  }

  Future<void> _openDatabase() async {
    final path = await resolveDatabasePath();

    final openedDatabase = await _factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        singleInstance: true,
        onConfigure: _configureDatabase,
        onCreate: onCreate,
        onUpgrade: onUpgrade ?? _rejectVersionChange,
        onDowngrade: _rejectVersionChange,
      ),
    );

    try {
      final validate = onValidate;

      if (validate != null) {
        await validate(openedDatabase);
      }
    } catch (_) {
      try {
        await openedDatabase.close();
      } catch (_) {
        // Preserve the original validation exception.
      }

      rethrow;
    }

    _database = openedDatabase;
  }

  // --------------------------------------------------
  // Configuration
  // --------------------------------------------------

  Future<void> _configureDatabase(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');

    final rows = await db.rawQuery('PRAGMA foreign_keys');

    if (rows.length != 1 || rows.single['foreign_keys'] != 1) {
      throw StateError('Failed to enable SQLite foreign keys.');
    }
  }

  // --------------------------------------------------
  // Version protection
  // --------------------------------------------------

  Future<void> _rejectVersionChange(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    throw StateError(
      'Unsupported schema version change: '
      '$oldVersion -> $newVersion.',
    );
  }

  // --------------------------------------------------
  // Close
  // --------------------------------------------------

  Future<void> close() async {
    final closing = _closingFuture;

    if (closing != null) {
      await closing;
      return;
    }

    final operation = _closeDatabase();

    _closingFuture = operation;

    try {
      await operation;
    } finally {
      _closingFuture = null;
    }
  }

  Future<void> _closeDatabase() async {
    final opening = _openingFuture;

    if (opening != null) {
      try {
        await opening;
      } catch (_) {
        // Opening errors are reported to the open() callers.
        // Continue closing any available connection.
      }
    }

    final current = _database;

    if (current == null) {
      return;
    }

    if (current.isOpen) {
      await current.close();
    }

    _database = null;
  }
}
