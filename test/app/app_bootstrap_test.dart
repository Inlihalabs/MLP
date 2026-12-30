import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/app/app.dart';
import 'package:my_look_planner/app/app_bootstrap.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/localization/app_localizations.dart';
import 'package:my_look_planner/screens/foundation_screen.dart';
import 'package:my_look_planner/screens/startup_error_screen.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class ControlledAppDatabase extends AppDatabase {
  ControlledAppDatabase()
    : super(
        factory: databaseFactoryFfi,
        schemaVersion: 1,
        onCreate: (_, _) async {},
      );

  final List<Completer<void>> _attempts = [];

  bool _opened = false;

  int get openCalls => _attempts.length;

  @override
  bool get isOpen => _opened;

  @override
  Future<void> open() async {
    final attempt = Completer<void>();

    _attempts.add(attempt);

    await attempt.future;

    _opened = true;
  }

  void succeed() {
    _attempts.last.complete();
  }

  void fail() {
    _attempts.last.completeError(
      StateError('Simulated database startup failure.'),
    );
  }

  @override
  Future<void> close() async {
    _opened = false;
  }
}

void main() {
  Future<ControlledAppDatabase> pumpBootstrap(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
  }) async {
    final localizations = AppLocalizations();

    await tester.runAsync(() async {
      await localizations.initialize(preferredLocale: locale);
    });

    final appDatabase = ControlledAppDatabase();

    await tester.pumpWidget(
      AppBootstrap(localizations: localizations, appDatabase: appDatabase),
    );

    return appDatabase;
  }

  testWidgets('BST-01 - Loading state', (tester) async {
    final database = await pumpBootstrap(tester);

    expect(database.openCalls, 1);
    expect(database.isOpen, isFalse);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    expect(find.byType(MyLookPlannerApp), findsNothing);

    expect(find.byType(StartupErrorScreen), findsNothing);

    database.succeed();

    await tester.pumpAndSettle();
  });

  testWidgets('BST-02 - Successful startup', (tester) async {
    final database = await pumpBootstrap(tester);

    database.succeed();

    await tester.pumpAndSettle();

    expect(database.isOpen, isTrue);
    expect(database.openCalls, 1);

    expect(find.byType(MyLookPlannerApp), findsOneWidget);

    expect(find.byType(FoundationScreen), findsOneWidget);

    expect(find.byType(CircularProgressIndicator), findsNothing);

    expect(find.byType(StartupErrorScreen), findsNothing);
  });

  testWidgets('BST-03 - Shared database injection', (tester) async {
    final database = await pumpBootstrap(tester);

    database.succeed();

    await tester.pumpAndSettle();

    final context = tester.element(find.byType(FoundationScreen));

    final injectedDatabase = context.read<AppDatabase>();

    expect(identical(injectedDatabase, database), isTrue);

    expect(injectedDatabase.isOpen, isTrue);
    expect(database.openCalls, 1);

    await tester.pump();

    expect(database.openCalls, 1);
  });

  testWidgets('BST-04 - Startup failure presentation', (tester) async {
    final database = await pumpBootstrap(tester);

    database.fail();

    await tester.pumpAndSettle();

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
  });

  testWidgets('BST-05 - Successful retry', (tester) async {
    final database = await pumpBootstrap(tester);

    database.fail();

    await tester.pumpAndSettle();

    await tester.tap(find.text('Try again'));

    await tester.pump();

    expect(database.openCalls, 2);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    expect(find.byType(StartupErrorScreen), findsNothing);

    database.succeed();

    await tester.pumpAndSettle();

    expect(database.isOpen, isTrue);

    expect(find.byType(FoundationScreen), findsOneWidget);

    expect(find.byType(StartupErrorScreen), findsNothing);

    final context = tester.element(find.byType(FoundationScreen));

    expect(identical(context.read<AppDatabase>(), database), isTrue);
  });

  testWidgets('BST-06 - Repeated failure and recovery', (tester) async {
    final database = await pumpBootstrap(tester, locale: const Locale('vi'));

    for (var attempt = 1; attempt <= 3; attempt++) {
      database.fail();

      await tester.pumpAndSettle();

      expect(database.openCalls, attempt);
      expect(database.isOpen, isFalse);

      expect(find.text('Không thể khởi động'), findsOneWidget);

      expect(find.text('Thử lại'), findsOneWidget);

      expect(find.byType(MyLookPlannerApp), findsNothing);

      await tester.tap(find.text('Thử lại'));

      await tester.pump();

      expect(database.openCalls, attempt + 1);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    }

    database.succeed();

    await tester.pumpAndSettle();

    expect(database.openCalls, 4);
    expect(database.isOpen, isTrue);

    expect(find.byType(FoundationScreen), findsOneWidget);

    expect(find.byType(StartupErrorScreen), findsNothing);
  });
}
