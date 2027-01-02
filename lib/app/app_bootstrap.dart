import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import '../core/time/reference_date_provider.dart';
import '../data/database/app_database.dart';
import '../data/database/database_migrations.dart';
import '../data/database/database_schema.dart';
import '../data/repositories/collection_repository.dart';
import '../data/repositories/group_configuration_repository.dart';
import '../data/repositories/metadata_repository.dart';
import '../data/repositories/planning_repository.dart';
import '../localization/app_localizations.dart';
import '../screens/startup_error_screen.dart';
import '../settings/app_settings.dart';
import '../settings/group_configuration_state.dart';
import '../settings/settings_initializer.dart';
import '../theme/app_theme.dart';
import 'app.dart';

// --------------------------------------------------
// Initialized application dependencies
// --------------------------------------------------

class _ApplicationDependencies {
  const _ApplicationDependencies({
    required this.appDatabase,
    required this.metadataRepository,
    required this.groupConfigurationRepository,
    required this.collectionRepository,
    required this.planningRepository,
    required this.localizations,
    required this.appSettings,
    required this.groupConfigurationState,
  });

  final AppDatabase appDatabase;

  final MetadataRepository metadataRepository;

  final GroupConfigurationRepository groupConfigurationRepository;

  final CollectionRepository collectionRepository;

  final PlanningRepository planningRepository;

  final AppLocalizations localizations;

  final AppSettings appSettings;

  final GroupConfigurationState groupConfigurationState;

  void dispose() {
    groupConfigurationState.dispose();

    appSettings.dispose();

    localizations.dispose();
  }
}

// --------------------------------------------------
// Application bootstrap
// --------------------------------------------------

class AppBootstrap extends StatefulWidget {
  const AppBootstrap({
    super.key,
    required this.appDatabase,
    required this.preferredLocale,
    this.referenceDateProvider = localCalendarReferenceDate,
  });

  final AppDatabase appDatabase;

  final Locale preferredLocale;

  final ReferenceDateProvider referenceDateProvider;

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  late Future<_ApplicationDependencies> _initialization;

  _ApplicationDependencies? _dependencies;

  AppLocalizations? _startupLocalizations;

  bool _isInitializing = false;

  bool _disposed = false;

  @override
  void initState() {
    super.initState();

    _initialization = _initialize();
  }

  // --------------------------------------------------
  // Initialization
  // --------------------------------------------------

  Future<_ApplicationDependencies> _initialize() async {
    _isInitializing = true;

    AppLocalizations? localizations;

    AppSettings? appSettings;

    GroupConfigurationState? groupConfigurationState;

    try {
      // Release localization resources retained by a
      // previous failed initialization attempt.
      _startupLocalizations?.dispose();

      _startupLocalizations = null;

      // 1. Open and validate the shared database.
      final appDatabase = widget.appDatabase;

      await appDatabase.open();

      _ensureActive();

      // 2. Construct shared repositories.
      final metadataRepository = MetadataRepository(appDatabase);

      final groupConfigurationRepository = GroupConfigurationRepository(
        appDatabase,
      );

      final collectionRepository = CollectionRepository(
        appDatabase,
        metadataRepository,
      );

      final planningRepository = PlanningRepository(
        appDatabase,
        metadataRepository,
      );

      // 3. Restore language and translation resources.
      localizations = AppLocalizations(metadataRepository: metadataRepository);

      await localizations.initialize(preferredLocale: widget.preferredLocale);

      _ensureActive();

      // 4. Restore application preferences.
      final initializedSettings = await SettingsInitializer(metadataRepository)
          .initialize(preferredLocale: widget.preferredLocale);

      _ensureActive();

      // 5. Load the validated group configuration.
      final configurations = await groupConfigurationRepository
          .getAllConfigurations();

      _ensureActive();

      // 6. Construct runtime state owners.
      appSettings = AppSettings(
        metadataRepository: metadataRepository,
        initialSettings: initializedSettings,
      );

      groupConfigurationState = GroupConfigurationState(
        repository: groupConfigurationRepository,
        referenceDateProvider: widget.referenceDateProvider,
        initialConfigurations: configurations,
      );

      // 7. Assemble the complete dependency scope.
      final dependencies = _ApplicationDependencies(
        appDatabase: appDatabase,
        metadataRepository: metadataRepository,
        groupConfigurationRepository: groupConfigurationRepository,
        collectionRepository: collectionRepository,
        planningRepository: planningRepository,
        localizations: localizations,
        appSettings: appSettings,
        groupConfigurationState: groupConfigurationState,
      );

      _dependencies = dependencies;

      return dependencies;
    } catch (error, stackTrace) {
      // Never retain partially initialized state owners.
      groupConfigurationState?.dispose();

      appSettings?.dispose();

      // Retain successfully initialized localization
      // only for the startup error presentation.
      if (!_disposed && localizations != null && localizations.isInitialized) {
        _startupLocalizations = localizations;
      } else {
        localizations?.dispose();
      }

      if (!_disposed) {
        debugPrint('MLP application initialization failed.');

        debugPrintStack(stackTrace: stackTrace);
      }

      rethrow;
    } finally {
      _isInitializing = false;
    }
  }

  void _ensureActive() {
    if (_disposed) {
      throw StateError('Application bootstrap has been disposed.');
    }
  }

  // --------------------------------------------------
  // Retry
  // --------------------------------------------------

  void _retry() {
    if (_disposed || _isInitializing || _dependencies != null) {
      return;
    }

    setState(() {
      _initialization = _initialize();
    });
  }

  // --------------------------------------------------
  // Application presentation
  // --------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ApplicationDependencies>(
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
              localizations: _startupLocalizations,
              onRetry: _retry,
            ),
          );
        }

        final dependencies = snapshot.requireData;

        return MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: dependencies.appDatabase),
            Provider<MetadataRepository>.value(
              value: dependencies.metadataRepository,
            ),
            Provider<GroupConfigurationRepository>.value(
              value: dependencies.groupConfigurationRepository,
            ),
            Provider<CollectionRepository>.value(
              value: dependencies.collectionRepository,
            ),
            Provider<PlanningRepository>.value(
              value: dependencies.planningRepository,
            ),
            ChangeNotifierProvider<AppLocalizations>.value(
              value: dependencies.localizations,
            ),
            ChangeNotifierProvider<AppSettings>.value(
              value: dependencies.appSettings,
            ),
            ChangeNotifierProvider<GroupConfigurationState>.value(
              value: dependencies.groupConfigurationState,
            ),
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

      locale: _startupLocalizations?.locale ?? AppLocalizations.defaultLocale,

      supportedLocales: AppLocalizations.supportedLocales,

      localizationsDelegates: GlobalMaterialLocalizations.delegates,

      home: home,
    );
  }

  // --------------------------------------------------
  // Lifecycle
  // --------------------------------------------------

  Future<void> _closeDatabaseAfterInitialization(
    Future<_ApplicationDependencies> initialization,
    AppDatabase appDatabase,
  ) async {
    try {
      await initialization;
    } catch (_) {
      // Initialization failures do not prevent cleanup.
    }

    try {
      await appDatabase.close();
    } catch (error, stackTrace) {
      debugPrint('MLP database cleanup failed.');

      debugPrintStack(stackTrace: stackTrace);
    }
  }

  @override
  void dispose() {
    _disposed = true;

    _dependencies?.dispose();

    _dependencies = null;

    _startupLocalizations?.dispose();

    _startupLocalizations = null;

    unawaited(
      _closeDatabaseAfterInitialization(_initialization, widget.appDatabase),
    );

    super.dispose();
  }
}

// --------------------------------------------------
// Production entry point
// --------------------------------------------------

Future<void> bootstrapApplication() async {
  final appDatabase = AppDatabase(
    schemaVersion: DatabaseSchema.version,
    onCreate: DatabaseSchema.create,
    onUpgrade: DatabaseMigrations.upgrade,
    onValidate: DatabaseSchema.validateSystemData,
  );

  runApp(
    AppBootstrap(
      appDatabase: appDatabase,
      preferredLocale: WidgetsBinding.instance.platformDispatcher.locale,
    ),
  );
}
