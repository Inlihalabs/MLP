import 'package:flutter/material.dart';

import '../core/validation/domain_validation.dart';
import '../data/repositories/metadata_repository.dart';
import 'landscape_navigation_position.dart';
import 'settings_metadata_keys.dart';

/// Successfully initialized application preferences.
///
/// Language is initialized separately by AppLocalizations.
class InitializedSettings {
  const InitializedSettings({
    required this.themeMode,
    required this.landscapeNavigationPosition,
    required this.defaultCurrency,
  });

  final ThemeMode themeMode;

  final LandscapeNavigationPosition landscapeNavigationPosition;

  final String defaultCurrency;
}

/// Initializes application preferences in the existing metadata table.
///
/// Valid persisted values are preserved.
/// Missing or invalid values are replaced with safe defaults.
///
/// Database failures propagate to the caller.
class SettingsInitializer {
  SettingsInitializer(this._metadataRepository);

  final MetadataRepository _metadataRepository;

  Future<InitializedSettings> initialize({
    required Locale preferredLocale,
  }) async {
    final themeMode = await _initializeThemeMode();

    final landscapeNavigationPosition =
        await _initializeLandscapeNavigationPosition();

    final defaultCurrency = await _initializeDefaultCurrency(preferredLocale);

    return InitializedSettings(
      themeMode: themeMode,
      landscapeNavigationPosition: landscapeNavigationPosition,
      defaultCurrency: defaultCurrency,
    );
  }

  Future<ThemeMode> _initializeThemeMode() async {
    final storedValue = await _metadataRepository.getValue(
      SettingsMetadataKeys.themeMode,
    );

    switch (storedValue) {
      case 'system':
        return ThemeMode.system;

      case 'light':
        return ThemeMode.light;

      case 'dark':
        return ThemeMode.dark;

      default:
        await _metadataRepository.setValue(
          SettingsMetadataKeys.themeMode,
          'system',
        );

        return ThemeMode.system;
    }
  }

  Future<LandscapeNavigationPosition>
  _initializeLandscapeNavigationPosition() async {
    final storedValue = await _metadataRepository.getValue(
      SettingsMetadataKeys.landscapeNavigationPosition,
    );

    switch (storedValue) {
      case 'left':
        return LandscapeNavigationPosition.left;

      case 'right':
        return LandscapeNavigationPosition.right;

      default:
        await _metadataRepository.setValue(
          SettingsMetadataKeys.landscapeNavigationPosition,
          'right',
        );

        return LandscapeNavigationPosition.right;
    }
  }

  Future<String> _initializeDefaultCurrency(Locale preferredLocale) async {
    final storedValue = await _metadataRepository.getValue(
      SettingsMetadataKeys.defaultCurrency,
    );

    if (storedValue != null) {
      final normalizedValue = storedValue.toUpperCase();

      if (DomainValidation.isValidCurrency(normalizedValue)) {
        if (normalizedValue != storedValue) {
          await _metadataRepository.setValue(
            SettingsMetadataKeys.defaultCurrency,
            normalizedValue,
          );
        }

        return normalizedValue;
      }
    }

    final defaultCurrency = preferredLocale.languageCode == 'vi'
        ? 'VND'
        : 'USD';

    await _metadataRepository.setValue(
      SettingsMetadataKeys.defaultCurrency,
      defaultCurrency,
    );

    return defaultCurrency;
  }
}
