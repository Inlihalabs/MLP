import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/repositories/metadata_repository.dart';
import '../settings/settings_metadata_keys.dart';

class AppLocalizations extends ChangeNotifier {
  AppLocalizations({this._metadataRepository});

  static const Locale defaultLocale = Locale('en');

  static const List<Locale> supportedLocales = [Locale('en'), Locale('vi')];

  final MetadataRepository? _metadataRepository;

  Locale _locale = defaultLocale;

  Map<String, dynamic> _englishMap = {};
  Map<String, dynamic> _localizedMap = {};

  final Map<String, Map<String, dynamic>> _translationCache = {};

  int _requestId = 0;

  bool _disposed = false;

  bool _initialized = false;

  Future<void>? _mutationQueue;

  Locale get locale => _locale;

  String get currentLanguageCode => _locale.languageCode;

  bool get isInitialized => _initialized;

  // --------------------------------------------------
  // Initialization
  // --------------------------------------------------

  Future<void> initialize({Locale? preferredLocale}) async {
    _ensureNotDisposed();

    if (_initialized) {
      return;
    }

    final repository = _metadataRepository;

    final storedValue = await repository?.getValue(
      SettingsMetadataKeys.language,
    );

    final targetLocale = _resolveInitialLocale(
      storedValue: storedValue,
      preferredLocale: preferredLocale,
    );

    final englishMap = await _loadJson(defaultLocale);

    final localizedMap = targetLocale == defaultLocale
        ? englishMap
        : await _loadJson(targetLocale);

    _ensureNotDisposed();

    if (repository != null && storedValue != targetLocale.languageCode) {
      await repository.setValue(
        SettingsMetadataKeys.language,
        targetLocale.languageCode,
      );
    }

    if (_disposed) {
      return;
    }

    _englishMap = englishMap;
    _localizedMap = localizedMap;
    _locale = targetLocale;
    _initialized = true;

    notifyListeners();
  }

  Locale _resolveInitialLocale({
    required String? storedValue,
    required Locale? preferredLocale,
  }) {
    if (storedValue == null) {
      return _resolveLocale(preferredLocale ?? defaultLocale);
    }

    for (final locale in supportedLocales) {
      if (locale.languageCode == storedValue) {
        return locale;
      }
    }

    return defaultLocale;
  }

  Locale _resolveLocale(Locale requestedLocale) {
    return supportedLocales.firstWhere(
      (locale) => locale.languageCode == requestedLocale.languageCode,
      orElse: () => defaultLocale,
    );
  }

  // --------------------------------------------------
  // Runtime language mutation
  // --------------------------------------------------

  Future<void> setLocale(Locale requestedLocale) async {
    _ensureNotDisposed();

    if (!_initialized) {
      throw StateError('AppLocalizations has not been initialized.');
    }

    final requestId = ++_requestId;

    final targetLocale = _resolveLocale(requestedLocale);

    final nextMap = targetLocale == defaultLocale
        ? _englishMap
        : await _loadJson(targetLocale);

    if (_disposed || requestId != _requestId) {
      return;
    }

    final previousOperation = _mutationQueue;

    Future<void> execute() {
      return _persistAndPublishLocale(
        requestId: requestId,
        targetLocale: targetLocale,
        nextMap: nextMap,
      );
    }

    final operation = previousOperation == null
        ? execute()
        : previousOperation.then((_) => execute());

    final queueTail = _continueAfter(operation);

    _mutationQueue = queueTail;

    try {
      await operation;
    } finally {
      if (identical(_mutationQueue, queueTail)) {
        _mutationQueue = null;
      }
    }
  }

  Future<void> _persistAndPublishLocale({
    required int requestId,
    required Locale targetLocale,
    required Map<String, dynamic> nextMap,
  }) async {
    if (_disposed || requestId != _requestId) {
      return;
    }

    if (_locale == targetLocale) {
      return;
    }

    final repository = _metadataRepository;

    if (repository != null) {
      await repository.setValue(
        SettingsMetadataKeys.language,
        targetLocale.languageCode,
      );
    }

    if (_disposed) {
      return;
    }

    // Once persistence succeeds, publish the committed state
    // even if a newer request is waiting in the queue.
    _locale = targetLocale;
    _localizedMap = nextMap;

    notifyListeners();
  }

  static Future<void> _continueAfter(Future<void> operation) {
    return operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
  }

  // --------------------------------------------------
  // Translation resources
  // --------------------------------------------------

  Future<Map<String, dynamic>> _loadJson(Locale locale) async {
    final languageCode = locale.languageCode;

    final cachedMap = _translationCache[languageCode];

    if (cachedMap != null) {
      return cachedMap;
    }

    final jsonString = await rootBundle.loadString(
      'assets/lang/$languageCode.json',
    );

    final decodedMap = jsonDecode(jsonString) as Map<String, dynamic>;

    _translationCache[languageCode] = decodedMap;

    return decodedMap;
  }

  String t(String key) {
    return _findValue(_localizedMap, key) ??
        _findValue(_englishMap, key) ??
        key;
  }

  String? _findValue(Map<String, dynamic> map, String key) {
    dynamic value = map;

    for (final part in key.split('.')) {
      if (value is! Map<String, dynamic>) {
        return null;
      }

      value = value[part];

      if (value == null) {
        return null;
      }
    }

    return value is String ? value : null;
  }

  // --------------------------------------------------
  // Lifecycle
  // --------------------------------------------------

  void _ensureNotDisposed() {
    if (_disposed) {
      throw StateError('AppLocalizations has been disposed.');
    }
  }

  @override
  void dispose() {
    _disposed = true;

    super.dispose();
  }
}
