import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:my_look_planner/app/app.dart';
import 'package:my_look_planner/localization/app_localizations.dart';

Future<Widget> createTestApp(WidgetTester tester) async {
  final localizations = AppLocalizations();

  await tester.runAsync(() async {
    await localizations.initialize();

    // Preload translation assets before entering FakeAsync.
    await localizations.setLocale(const Locale('vi'));
    await localizations.setLocale(const Locale('en'));
  });

  return ChangeNotifierProvider<AppLocalizations>(
    create: (_) => localizations,
    lazy: false,
    child: const MyLookPlannerApp(),
  );
}
