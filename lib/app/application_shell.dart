import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../localization/app_localizations.dart';
import '../screens/collection_screen.dart';
import '../screens/history_screen.dart';
import '../screens/planner_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/statistics_screen.dart';
import '../settings/app_settings.dart';
import '../settings/landscape_navigation_position.dart';
import 'app_destination.dart';

class ApplicationShell extends StatefulWidget {
  const ApplicationShell({super.key});

  @override
  State<ApplicationShell> createState() => _ApplicationShellState();
}

class _ApplicationShellState extends State<ApplicationShell> {
  AppDestination _selectedDestination = AppDestination.planner;

  final Set<AppDestination> _initializedDestinations = {AppDestination.planner};
  bool _isSettingsRouteOpen = false;
  bool _isExitDialogOpen = false;

  void _selectDestination(AppDestination destination) {
    if (destination == _selectedDestination) {
      return;
    }

    setState(() {
      _initializedDestinations.add(destination);
      _selectedDestination = destination;
    });
  }

  Future<void> _openSettings() async {
    if (_isSettingsRouteOpen || !mounted) {
      return;
    }

    _isSettingsRouteOpen = true;

    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
      );
    } finally {
      _isSettingsRouteOpen = false;
    }
  }

  Future<void> _handleAndroidBack() async {
    if (!mounted ||
        defaultTargetPlatform != TargetPlatform.android ||
        _isSettingsRouteOpen ||
        _isExitDialogOpen) {
      return;
    }

    if (ModalRoute.of(context)?.isCurrent != true) {
      return;
    }

    if (_selectedDestination != AppDestination.planner) {
      _selectDestination(AppDestination.planner);
      return;
    }

    await _showExitConfirmation();
  }

  Future<void> _showExitConfirmation() async {
    if (!mounted || _isExitDialogOpen) {
      return;
    }

    _isExitDialogOpen = true;

    try {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) {
          final localizations = dialogContext.watch<AppLocalizations>();

          return AlertDialog(
            title: Text(localizations.t('exit_confirmation.title')),
            content: Text(localizations.t('exit_confirmation.message')),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop(false);
                },
                child: Text(localizations.t('common.cancel')),
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop(true);
                },
                child: Text(localizations.t('common.exit')),
              ),
            ],
          );
        },
      );

      if (!mounted ||
          confirmed != true ||
          defaultTargetPlatform != TargetPlatform.android) {
        return;
      }

      if (ModalRoute.of(context)?.isCurrent != true) {
        return;
      }

      await SystemNavigator.pop();
    } finally {
      _isExitDialogOpen = false;
    }
  }

  String _destinationLabel(
    AppLocalizations localizations,
    AppDestination destination,
  ) {
    return localizations.t('navigation.${destination.name}');
  }

  IconData _destinationIcon(AppDestination destination) {
    return switch (destination) {
      AppDestination.planner => Icons.calendar_today_outlined,
      AppDestination.collection => Icons.checkroom_outlined,
      AppDestination.history => Icons.history_outlined,
      AppDestination.statistics => Icons.bar_chart_outlined,
    };
  }

  IconData _selectedDestinationIcon(AppDestination destination) {
    return switch (destination) {
      AppDestination.planner => Icons.calendar_today,
      AppDestination.collection => Icons.checkroom,
      AppDestination.history => Icons.history,
      AppDestination.statistics => Icons.bar_chart,
    };
  }

  Widget _buildDestinationScreen(AppDestination destination) {
    return switch (destination) {
      AppDestination.planner => const PlannerScreen(),
      AppDestination.collection => const CollectionScreen(),
      AppDestination.history => const HistoryScreen(),
      AppDestination.statistics => const StatisticsScreen(),
    };
  }

  Widget _buildContentHost() {
    return IndexedStack(
      index: _selectedDestination.index,
      children: [
        for (final destination in AppDestination.values)
          TickerMode(
            key: ValueKey<AppDestination>(destination),
            enabled: destination == _selectedDestination,
            child: _initializedDestinations.contains(destination)
                ? _buildDestinationScreen(destination)
                : const SizedBox.shrink(),
          ),
      ],
    );
  }

  Widget _buildSettingsEntry(AppLocalizations localizations) {
    return IconButton(
      key: const ValueKey('settings-entry'),
      tooltip: localizations.t('navigation.settings'),
      icon: const Icon(Icons.menu),
      constraints: const BoxConstraints(minWidth: 48.0, minHeight: 48.0),
      onPressed: _openSettings,
    );
  }

  Widget _buildNavigationBar(AppLocalizations localizations) {
    return NavigationBar(
      selectedIndex: _selectedDestination.index,
      onDestinationSelected: (index) {
        _selectDestination(AppDestination.values[index]);
      },
      destinations: [
        for (final destination in AppDestination.values)
          NavigationDestination(
            icon: Icon(_destinationIcon(destination)),
            selectedIcon: Icon(_selectedDestinationIcon(destination)),
            label: _destinationLabel(localizations, destination),
          ),
      ],
    );
  }

  Widget _buildNavigationRail(AppLocalizations localizations) {
    return NavigationRail(
      selectedIndex: _selectedDestination.index,
      onDestinationSelected: (index) {
        _selectDestination(AppDestination.values[index]);
      },
      labelType: NavigationRailLabelType.none,
      scrollable: true,
      groupAlignment: -1.0,
      leadingAtTop: false,
      leading: _buildSettingsEntry(localizations),
      destinations: [
        for (final destination in AppDestination.values)
          NavigationRailDestination(
            padding: const EdgeInsets.symmetric(vertical: 2.0),
            icon: Tooltip(
              message: _destinationLabel(localizations, destination),
              excludeFromSemantics: true,
              child: Icon(_destinationIcon(destination)),
            ),
            selectedIcon: Tooltip(
              message: _destinationLabel(localizations, destination),
              excludeFromSemantics: true,
              child: Icon(_selectedDestinationIcon(destination)),
            ),
            label: Text(_destinationLabel(localizations, destination)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.watch<AppLocalizations>();

    final isAndroid = defaultTargetPlatform == TargetPlatform.android;

    final navigationPosition = context
        .select<AppSettings, LandscapeNavigationPosition>(
          (settings) => settings.landscapeNavigationPosition,
        );

    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    final showLeftRail =
        isLandscape && navigationPosition == LandscapeNavigationPosition.left;

    final showRightRail =
        isLandscape && navigationPosition == LandscapeNavigationPosition.right;

    return PopScope<Object?>(
      canPop: !isAndroid,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || !isAndroid) {
          return;
        }

        await _handleAndroidBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_destinationLabel(localizations, _selectedDestination)),
          actions: [if (!isLandscape) _buildSettingsEntry(localizations)],
        ),
        body: SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                key: const ValueKey('left-navigation-slot'),
                width: showLeftRail ? null : 0,
                child: showLeftRail
                    ? _buildNavigationRail(localizations)
                    : null,
              ),
              Expanded(
                key: const ValueKey('primary-content-slot'),
                child: _buildContentHost(),
              ),
              SizedBox(
                key: const ValueKey('right-navigation-slot'),
                width: showRightRail ? null : 0,
                child: showRightRail
                    ? _buildNavigationRail(localizations)
                    : null,
              ),
            ],
          ),
        ),
        bottomNavigationBar: isLandscape
            ? null
            : _buildNavigationBar(localizations),
      ),
    );
  }
}
