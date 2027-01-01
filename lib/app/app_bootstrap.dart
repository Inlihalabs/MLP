import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import '../data/database/app_database.dart';
import '../data/database/database_migrations.dart';
import '../data/database/database_schema.dart';
import '../localization/app_localizations.dart';
import '../screens/startup_error_screen.dart';
import '../theme/app_theme.dart';
import 'app.dart';

class AppBootstrap extends StatefulWidget {
  const AppBootstrap({
    super.key,
    required this.localizations,
    required this.appDatabase,
  });

  final AppLocalizations localizations;
  final AppDatabase appDatabase;

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  late Future<void> _initialization;

  @override
  void initState() {
    super.initState();

    _initialization = _initialize();
  }

  Future<void> _initialize() async {
    try {
      await widget.appDatabase.open();
    } catch (error, stackTrace) {
      debugPrint('MLP database initialization failed.');

      debugPrintStack(stackTrace: stackTrace);

      rethrow;
    }
  }

  void _retry() {
    setState(() {
      _initialization = _initialize();
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _initialization,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return _buildStartupApp(
            const Scaffold(body: Center(child: CircularProgressIndicator())),
          );
        }

        if (snapshot.hasError) {
          return _buildStartupApp(
            StartupErrorScreen(
              localizations: widget.localizations,
              onRetry: _retry,
            ),
          );
        }

        return MultiProvider(
          providers: [
            ChangeNotifierProvider<AppLocalizations>.value(
              value: widget.localizations,
            ),
            Provider<AppDatabase>.value(value: widget.appDatabase),
          ],
          child: const MyLookPlannerApp(),
        );
      },
    );
  }

  Widget _buildStartupApp(Widget home) {
    return MaterialApp(
      title: 'My Look Planner',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      locale: widget.localizations.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );
  }

  @override
  void dispose() {
    widget.localizations.dispose();

    super.dispose();
  }
}

Future<void> bootstrapApplication() async {
  final localizations = AppLocalizations();

  await localizations.initialize(
    preferredLocale: WidgetsBinding.instance.platformDispatcher.locale,
  );

  final appDatabase = AppDatabase(
    schemaVersion: DatabaseSchema.version,
    onCreate: DatabaseSchema.create,
    onUpgrade: DatabaseMigrations.upgrade,
    onValidate: DatabaseSchema.validateSystemData,
  );

  runApp(AppBootstrap(localizations: localizations, appDatabase: appDatabase));
}
