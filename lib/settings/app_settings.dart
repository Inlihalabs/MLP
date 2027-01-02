import 'package:flutter/material.dart';

import '../core/validation/domain_validation.dart';
import '../data/repositories/metadata_repository.dart';
import 'landscape_navigation_position.dart';
import 'settings_initializer.dart';
import 'settings_metadata_keys.dart';

/// Runtime state owner for application preferences.
///
/// Language and group configuration are managed separately.
///
/// Preference mutations are persisted before runtime state is
/// updated. Mutations targeting the same preference are serialized.
class AppSettings extends ChangeNotifier {
  AppSettings({
    required this._metadataRepository,
    required InitializedSettings initialSettings,
  }) : _themeMode = initialSettings.themeMode,
       _landscapeNavigationPosition =
           initialSettings.landscapeNavigationPosition,
       _defaultCurrency = initialSettings.defaultCurrency;

  final MetadataRepository _metadataRepository;

  ThemeMode _themeMode;

  LandscapeNavigationPosition _landscapeNavigationPosition;

  String _defaultCurrency;

  bool _disposed = false;

  Future<void>? _themeMutationQueue;

  Future<void>? _navigationMutationQueue;

  Future<void>? _currencyMutationQueue;

  // --------------------------------------------------
  // Public state
  // --------------------------------------------------

  ThemeMode get themeMode => _themeMode;

  LandscapeNavigationPosition get landscapeNavigationPosition =>
      _landscapeNavigationPosition;

  String get defaultCurrency => _defaultCurrency;

  // --------------------------------------------------
  // Public mutation APIs
  // --------------------------------------------------

  Future<void> setThemeMode(ThemeMode value) async {
    final previous = _themeMutationQueue;

    final operation = previous == null
        ? Future<void>.microtask(() => _persistThemeMode(value))
        : previous.then((_) => _persistThemeMode(value));

    final queueTail = _continueAfter(operation);

    _themeMutationQueue = queueTail;

    try {
      await operation;
    } finally {
      if (identical(_themeMutationQueue, queueTail)) {
        _themeMutationQueue = null;
      }
    }
  }

  Future<void> setLandscapeNavigationPosition(
    LandscapeNavigationPosition value,
  ) async {
    final previous = _navigationMutationQueue;

    final operation = previous == null
        ? Future<void>.microtask(
            () => _persistLandscapeNavigationPosition(value),
          )
        : previous.then((_) => _persistLandscapeNavigationPosition(value));

    final queueTail = _continueAfter(operation);

    _navigationMutationQueue = queueTail;

    try {
      await operation;
    } finally {
      if (identical(_navigationMutationQueue, queueTail)) {
        _navigationMutationQueue = null;
      }
    }
  }

  Future<void> setDefaultCurrency(String value) async {
    final previous = _currencyMutationQueue;

    final operation = previous == null
        ? Future<void>.microtask(() => _persistDefaultCurrency(value))
        : previous.then((_) => _persistDefaultCurrency(value));

    final queueTail = _continueAfter(operation);

    _currencyMutationQueue = queueTail;

    try {
      await operation;
    } finally {
      if (identical(_currencyMutationQueue, queueTail)) {
        _currencyMutationQueue = null;
      }
    }
  }

  // --------------------------------------------------
  // Preference persistence
  // --------------------------------------------------

  Future<void> _persistThemeMode(ThemeMode value) async {
    _ensureNotDisposed();

    if (_themeMode == value) {
      return;
    }

    final storedValue = switch (value) {
      ThemeMode.system => 'system',
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
    };

    await _metadataRepository.setValue(
      SettingsMetadataKeys.themeMode,
      storedValue,
    );

    if (_disposed) {
      return;
    }

    _themeMode = value;

    notifyListeners();
  }

  Future<void> _persistLandscapeNavigationPosition(
    LandscapeNavigationPosition value,
  ) async {
    _ensureNotDisposed();

    if (_landscapeNavigationPosition == value) {
      return;
    }

    final storedValue = switch (value) {
      LandscapeNavigationPosition.left => 'left',
      LandscapeNavigationPosition.right => 'right',
    };

    await _metadataRepository.setValue(
      SettingsMetadataKeys.landscapeNavigationPosition,
      storedValue,
    );

    if (_disposed) {
      return;
    }

    _landscapeNavigationPosition = value;

    notifyListeners();
  }

  Future<void> _persistDefaultCurrency(String value) async {
    _ensureNotDisposed();

    final normalizedValue = value.toUpperCase();

    if (!DomainValidation.isValidCurrency(normalizedValue)) {
      throw ArgumentError.value(value, 'value', 'Invalid default currency.');
    }

    if (_defaultCurrency == normalizedValue) {
      return;
    }

    await _metadataRepository.setValue(
      SettingsMetadataKeys.defaultCurrency,
      normalizedValue,
    );

    if (_disposed) {
      return;
    }

    _defaultCurrency = normalizedValue;

    notifyListeners();
  }

  // --------------------------------------------------
  // Mutation coordination
  // --------------------------------------------------

  /// Keeps the queue usable after a failed mutation.
  ///
  /// The original operation still propagates its error
  /// to the caller.
  static Future<void> _continueAfter(Future<void> operation) {
    return operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
  }

  void _ensureNotDisposed() {
    if (_disposed) {
      throw StateError('AppSettings has been disposed.');
    }
  }

  // --------------------------------------------------
  // Lifecycle
  // --------------------------------------------------

  @override
  void dispose() {
    _disposed = true;

    super.dispose();
  }
}
