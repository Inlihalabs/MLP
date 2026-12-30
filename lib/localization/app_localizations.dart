import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AppLocalizations extends ChangeNotifier {
  static const Locale defaultLocale = Locale('en');

  static const List<Locale> supportedLocales = [Locale('en'), Locale('vi')];

  Locale _locale = defaultLocale;

  Map<String, dynamic> _englishMap = {};
  Map<String, dynamic> _localizedMap = {};
  final Map<String, Map<String, dynamic>> _translationCache = {};

  int _requestId = 0;
  bool _disposed = false;

  Locale get locale => _locale;

  String get currentLanguageCode => _locale.languageCode;

  Future<void> initialize({Locale? preferredLocale}) async {
    _englishMap = await _loadJson(defaultLocale);

    await setLocale(preferredLocale ?? defaultLocale);
  }

  Future<void> setLocale(Locale requestedLocale) async {
    final requestId = ++_requestId;

    final targetLocale = supportedLocales.firstWhere(
      (locale) => locale.languageCode == requestedLocale.languageCode,
      orElse: () => defaultLocale,
    );

    Map<String, dynamic> nextMap;

    if (targetLocale == defaultLocale) {
      nextMap = _englishMap;
    } else {
      nextMap = await _loadJson(targetLocale);
    }

    if (_disposed || requestId != _requestId) {
      return;
    }

    _locale = targetLocale;
    _localizedMap = nextMap;

    notifyListeners();
  }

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

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
