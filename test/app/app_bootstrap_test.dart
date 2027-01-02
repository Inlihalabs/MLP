import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_look_planner/app/app.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/localization/app_localizations.dart';
import 'package:my_look_planner/screens/foundation_screen.dart';
import 'package:my_look_planner/screens/startup_error_screen.dart';

import '../helpers/bootstrap_test_helper.dart';

void main() {
  late Directory tempDirectory;

  late BootstrapTestDatabase database;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_bootstrap_test_',
    );

    database = BootstrapTestDatabase(
      databasePath: p.join(tempDirectory.path, 'mlp.db'),
    );
  });

  tearDown(() async {
    try {
      await database.close();
    } finally {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    }
  });

  // --------------------------------------------------
  // Test helpers
  // --------------------------------------------------

  Future<void> pumpBootstrap(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
  }) async {
    await pumpTestBootstrap(tester, database, locale: locale);
  }

  Future<void> tapRetry(WidgetTester tester) async {
    await tester.tap(find.text('Try again'));

    await tester.pump();
  }

  Future<void> disposeBootstrap(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());

    await tester.pump();

    await tester.runAsync(() async {
      await database.close();
    });
  }

  // --------------------------------------------------
  // BST-01 - Loading state
  // --------------------------------------------------

  testWidgets('BST-01 - Loading state', (tester) async {
    await pumpBootstrap(tester);

    expect(database.openCalls, 1);
    expect(database.isOpen, isFalse);
    expect(database.hasPendingAttempt, isTrue);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    expect(find.byType(MyLookPlannerApp), findsNothing);

    expect(find.byType(StartupErrorScreen), findsNothing);

    await executeBootstrapAttempt(tester, database);

    await disposeBootstrap(tester);
  });

  // --------------------------------------------------
  // BST-02 - Successful startup
  // --------------------------------------------------

  testWidgets('BST-02 - Successful startup', (tester) async {
    await pumpBootstrap(tester);

    await executeBootstrapAttempt(tester, database);

    expect(database.isOpen, isTrue);
    expect(database.openCalls, 1);

    expect(find.byType(MyLookPlannerApp), findsOneWidget);

    expect(find.byType(FoundationScreen), findsOneWidget);

    expect(find.byType(CircularProgressIndicator), findsNothing);

    expect(find.byType(StartupErrorScreen), findsNothing);

    await disposeBootstrap(tester);
  });

  // --------------------------------------------------
  // BST-03 - Shared database injection
  // --------------------------------------------------

  testWidgets('BST-03 - Shared database injection', (tester) async {
    await pumpBootstrap(tester);

    await executeBootstrapAttempt(tester, database);

    final context = tester.element(find.byType(FoundationScreen));

    final injectedDatabase = context.read<AppDatabase>();

    expect(identical(injectedDatabase, database), isTrue);

    expect(injectedDatabase.isOpen, isTrue);
    expect(database.openCalls, 1);

    await tester.pump();

    expect(database.openCalls, 1);

    await disposeBootstrap(tester);
  });

  // --------------------------------------------------
  // BST-04 - Startup failure presentation
  // --------------------------------------------------

  testWidgets('BST-04 - Startup failure presentation', (tester) async {
    await pumpBootstrap(tester);

    await failBootstrapAttempt(tester, database);

    expect(database.isOpen, isFalse);
    expect(database.openCalls, 1);

    expect(find.byType(StartupErrorScreen), findsOneWidget);

    expect(find.text('Unable to start'), findsOneWidget);

    expect(find.text('Try again'), findsOneWidget);

    expect(
      find.textContaining('Simulated database startup failure'),
      findsNothing,
    );

    expect(find.byType(MyLookPlannerApp), findsNothing);

    expect(find.byType(CircularProgressIndicator), findsNothing);

    await disposeBootstrap(tester);
  });

  // --------------------------------------------------
  // BST-05 - Successful retry
  // --------------------------------------------------

  testWidgets('BST-05 - Successful retry', (tester) async {
    await pumpBootstrap(tester);

    await failBootstrapAttempt(tester, database);

    await tapRetry(tester);

    expect(database.openCalls, 2);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    expect(find.byType(StartupErrorScreen), findsNothing);

    await executeBootstrapAttempt(tester, database);

    expect(database.isOpen, isTrue);

    expect(find.byType(FoundationScreen), findsOneWidget);

    expect(find.byType(StartupErrorScreen), findsNothing);

    final context = tester.element(find.byType(FoundationScreen));

    expect(identical(context.read<AppDatabase>(), database), isTrue);

    await disposeBootstrap(tester);
  });

  // --------------------------------------------------
  // BST-06 - Repeated failure and recovery
  // --------------------------------------------------

  testWidgets('BST-06 - Repeated failure and recovery', (tester) async {
    await pumpBootstrap(tester, locale: const Locale('vi'));

    for (var attempt = 1; attempt <= 3; attempt++) {
      await failBootstrapAttempt(tester, database);

      expect(database.openCalls, attempt);
      expect(database.isOpen, isFalse);

      // Database initialization fails before language
      // initialization. English fallback is required.
      expect(find.text('Unable to start'), findsOneWidget);

      expect(find.text('Try again'), findsOneWidget);

      expect(find.byType(MyLookPlannerApp), findsNothing);

      await tapRetry(tester);

      expect(database.openCalls, attempt + 1);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    }

    await executeBootstrapAttempt(tester, database);

    expect(database.openCalls, 4);
    expect(database.isOpen, isTrue);

    expect(find.byType(FoundationScreen), findsOneWidget);

    expect(find.byType(StartupErrorScreen), findsNothing);

    final context = tester.element(find.byType(FoundationScreen));

    final localizations = context.read<AppLocalizations>();

    expect(localizations.isInitialized, isTrue);

    expect(localizations.currentLanguageCode, 'vi');

    await disposeBootstrap(tester);
  });
}
