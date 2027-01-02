import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import '../localization/app_localizations.dart';
import '../screens/foundation_screen.dart';
import '../theme/app_theme.dart';
import '../settings/app_settings.dart';

class MyLookPlannerApp extends StatelessWidget {
  const MyLookPlannerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final localizations = context.watch<AppLocalizations>();

    final themeMode = context.select<AppSettings, ThemeMode>(
      (settings) => settings.themeMode,
    );

    return MaterialApp(
      title: 'My Look Planner',
      debugShowCheckedModeBanner: false,

      themeMode: themeMode,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,

      locale: localizations.locale,
      supportedLocales: AppLocalizations.supportedLocales,

      localizationsDelegates: GlobalMaterialLocalizations.delegates,

      home: const FoundationScreen(),
    );
  }
}
