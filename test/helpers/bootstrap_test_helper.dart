import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/app/app.dart';
import 'package:my_look_planner/app/app_bootstrap.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/screens/startup_error_screen.dart';

import 'package:flutter/services.dart';

// --------------------------------------------------
// Controlled database opening
// --------------------------------------------------

class BootstrapTestDatabase extends AppDatabase {
  BootstrapTestDatabase({
    required String databasePath,
    Future<void> Function(Database db)? validator,
  }) : super(
         factory: databaseFactoryFfi,
         databasePath: databasePath,
         schemaVersion: DatabaseSchema.version,
         onCreate: DatabaseSchema.create,
         onValidate: validator ?? DatabaseSchema.validateSystemData,
       );

  Completer<void>? _pendingAttempt;

  int openCalls = 0;
  int openInvocations = 0;

  bool get hasPendingAttempt => _pendingAttempt != null;

  @override
  Future<void> open() {
    openInvocations++;

    final pendingAttempt = _pendingAttempt;

    if (pendingAttempt != null) {
      return pendingAttempt.future;
    }

    openCalls++;

    final attempt = Completer<void>();

    _pendingAttempt = attempt;

    return attempt.future;
  }

  Future<void> executePendingAttempt() async {
    final attempt = _requirePendingAttempt();

    try {
      await super.open();

      _pendingAttempt = null;

      attempt.complete();
    } catch (error, stackTrace) {
      _pendingAttempt = null;

      attempt.completeError(error, stackTrace);
    }
  }

  void failPendingAttempt() {
    final attempt = _requirePendingAttempt();

    _pendingAttempt = null;

    attempt.completeError(StateError('Simulated database startup failure.'));
  }

  Completer<void> _requirePendingAttempt() {
    final attempt = _pendingAttempt;

    if (attempt == null) {
      throw StateError('No pending database opening attempt.');
    }

    return attempt;
  }
}

// --------------------------------------------------
// Widget test coordination
// --------------------------------------------------

Future<void> pumpTestBootstrap(
  WidgetTester tester,
  BootstrapTestDatabase database, {
  Locale locale = const Locale('en'),
}) async {
  // Prevent cached asset Futures from crossing test zones.
  rootBundle.clear();

  await tester.pumpWidget(
    AppBootstrap(appDatabase: database, preferredLocale: locale),
  );
}

Future<void> waitForBootstrapOutcome(WidgetTester tester) async {
  final stopwatch = Stopwatch()..start();

  while (stopwatch.elapsed < const Duration(seconds: 10)) {
    // Advance FakeAsync timers and process microtasks.
    await tester.pump(const Duration(milliseconds: 20));

    final isReady = find.byType(MyLookPlannerApp).evaluate().isNotEmpty;

    final isFailed = find.byType(StartupErrorScreen).evaluate().isNotEmpty;

    if (isReady || isFailed) {
      await tester.pumpAndSettle();

      return;
    }

    // Allow real asynchronous operations to progress.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
  }

  throw StateError(
    'Bootstrap did not reach Ready or Failed '
    'within the test timeout.',
  );
}

Future<void> executeBootstrapAttempt(
  WidgetTester tester,
  BootstrapTestDatabase database,
) async {
  await tester.runAsync(() async {
    await database.executePendingAttempt();
  });

  await waitForBootstrapOutcome(tester);
}

Future<void> failBootstrapAttempt(
  WidgetTester tester,
  BootstrapTestDatabase database,
) async {
  database.failPendingAttempt();

  await waitForBootstrapOutcome(tester);
}
