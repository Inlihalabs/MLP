/// Stable metadata keys for application preferences.
///
/// These keys are persisted in the existing metadata table.
/// They must not depend on localized labels or enum indexes.
class SettingsMetadataKeys {
  SettingsMetadataKeys._();

  static const String language = 'settings.language';

  static const String themeMode = 'settings.themeMode';

  static const String landscapeNavigationPosition =
      'settings.landscapeNavigationPosition';

  static const String defaultCurrency = 'settings.defaultCurrency';
}
