import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app/app.dart';
import 'localization/app_localizations.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final localizations = AppLocalizations();

  await localizations.initialize(
    preferredLocale: WidgetsBinding.instance.platformDispatcher.locale,
  );

  runApp(
    ChangeNotifierProvider<AppLocalizations>(
      create: (_) => localizations,
      lazy: false,
      child: const MyLookPlannerApp(),
    ),
  );
}
