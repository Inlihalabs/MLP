import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/validation/domain_validation.dart';
import '../localization/app_localizations.dart';
import '../settings/app_settings.dart';
import '../settings/landscape_navigation_position.dart';
import '../theme/app_dimensions.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isApplyingPreference = false;

  // --------------------------------------------------
  // Shared preference interaction
  // --------------------------------------------------

  Future<void> _runPreferenceInteraction(
    Future<void> Function() interaction,
  ) async {
    if (!mounted || _isApplyingPreference) {
      return;
    }

    setState(() {
      _isApplyingPreference = true;
    });

    try {
      await interaction();
    } catch (error, stackTrace) {
      debugPrint('Unable to update application preference: $error');

      debugPrintStack(stackTrace: stackTrace);

      if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }

      final localizations = context.read<AppLocalizations>();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(localizations.t('settings.update_error'))),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isApplyingPreference = false;
        });
      }
    }
  }

  Future<void> _applyPreference<T extends Object>({
    required T currentValue,
    required T selectedValue,
    required Future<void> Function(T value) apply,
  }) async {
    if (selectedValue == currentValue) {
      return;
    }

    await _runPreferenceInteraction(() => apply(selectedValue));
  }

  // --------------------------------------------------
  // Appearance preference
  // --------------------------------------------------

  String _themeModeLabel(ThemeMode value, AppLocalizations localizations) {
    return switch (value) {
      ThemeMode.light => localizations.t('settings.theme_light'),
      ThemeMode.dark => localizations.t('settings.theme_dark'),
      ThemeMode.system => localizations.t('settings.theme_system'),
    };
  }

  Future<void> _selectAppearance(ThemeMode value) {
    final settings = context.read<AppSettings>();

    return _applyPreference<ThemeMode>(
      currentValue: settings.themeMode,
      selectedValue: value,
      apply: settings.setThemeMode,
    );
  }

  Widget _buildAppearancePreference(
    ThemeMode currentValue,
    AppLocalizations localizations,
  ) {
    return Column(
      key: const ValueKey('settings-appearance'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPreferenceTitle(
          icon: Icons.palette_outlined,
          title: localizations.t('settings.appearance'),
        ),
        const SizedBox(height: AppDimensions.spacingMd),
        SegmentedButton<ThemeMode>(
          key: const ValueKey('settings-appearance-control'),
          direction: Axis.horizontal,
          showSelectedIcon: false,
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(
              Size(0, AppDimensions.minTouchTarget),
            ),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(
                horizontal: AppDimensions.spacingSm,
                vertical: AppDimensions.spacingMd,
              ),
            ),
          ),
          segments: [
            for (final mode in [
              ThemeMode.light,
              ThemeMode.dark,
              ThemeMode.system,
            ])
              ButtonSegment<ThemeMode>(
                value: mode,
                label: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(switch (mode) {
                      ThemeMode.light => Icons.light_mode_outlined,
                      ThemeMode.dark => Icons.dark_mode_outlined,
                      ThemeMode.system => Icons.smartphone_outlined,
                    }),
                    const SizedBox(height: AppDimensions.spacingXs),
                    Text(
                      _themeModeLabel(mode, localizations),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
          ],
          selected: {currentValue},
          onSelectionChanged: _isApplyingPreference
              ? null
              : (selection) {
                  _selectAppearance(selection.single);
                },
        ),
      ],
    );
  }

  // --------------------------------------------------
  // Language preference
  // --------------------------------------------------

  String _languageFlag(Locale locale) {
    return switch (locale.languageCode) {
      'vi' => '🇻🇳',
      _ => '🇺🇸',
    };
  }

  String _languageName(Locale locale) {
    return switch (locale.languageCode) {
      'vi' => 'Tiếng Việt',
      _ => 'English',
    };
  }

  Widget _buildLanguageFlag(Locale locale, {required double fontSize}) {
    return ExcludeSemantics(
      child: Text(_languageFlag(locale), style: TextStyle(fontSize: fontSize)),
    );
  }

  Future<void> _selectLanguage() async {
    final localizations = context.read<AppLocalizations>();

    await _runPreferenceInteraction(() async {
      final currentLocale = localizations.locale;

      final selectedLocale = await showModalBottomSheet<Locale>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (sheetContext) {
          final sheetLocalizations = sheetContext.watch<AppLocalizations>();

          final theme = Theme.of(sheetContext);

          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppDimensions.spacingLg,
                0,
                AppDimensions.spacingLg,
                AppDimensions.spacingXl,
              ),
              child: Column(
                key: const ValueKey('settings-language-sheet'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    sheetLocalizations.t('settings.select_language'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: AppDimensions.spacingXl),
                  RadioGroup<Locale>(
                    groupValue: currentLocale,
                    onChanged: (value) {
                      if (ModalRoute.of(sheetContext)?.isCurrent == true) {
                        Navigator.of(sheetContext).pop(value);
                      }
                    },
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: AppDimensions.spacingLg,
                      runSpacing: AppDimensions.spacingLg,
                      children: [
                        for (final locale in AppLocalizations.supportedLocales)
                          _buildLanguageOption(
                            locale: locale,
                            currentLocale: currentLocale,
                            onTap: () {
                              if (ModalRoute.of(sheetContext)?.isCurrent ==
                                  true) {
                                Navigator.of(sheetContext).pop(locale);
                              }
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

      if (!mounted ||
          selectedLocale == null ||
          selectedLocale == currentLocale) {
        return;
      }

      await localizations.setLocale(selectedLocale);
    });
  }

  Widget _buildLanguageOption({
    required Locale locale,
    required Locale currentLocale,
    required VoidCallback onTap,
  }) {
    final isSelected = locale == currentLocale;

    return Semantics(
      label: _languageName(locale),
      checked: isSelected,
      inMutuallyExclusiveGroup: true,
      button: true,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Tooltip(
          message: _languageName(locale),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey(
                'settings-language-option-'
                '${locale.languageCode}',
              ),
              borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: 112,
                  minHeight: AppDimensions.minTouchTarget,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimensions.spacingSm,
                    vertical: AppDimensions.spacingXs,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Radio<Locale>(value: locale, toggleable: true),
                      const SizedBox(width: AppDimensions.spacingSm),
                      _buildLanguageFlag(locale, fontSize: 40),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLanguagePreference(
    Locale currentLocale,
    AppLocalizations localizations,
  ) {
    return ListTile(
      key: const ValueKey('settings-language'),
      enabled: !_isApplyingPreference,
      minTileHeight: AppDimensions.minTouchTarget,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.language),
      title: Text(localizations.t('common.language')),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: _languageName(currentLocale),
            child: _buildLanguageFlag(currentLocale, fontSize: 28),
          ),
          const SizedBox(width: AppDimensions.spacingSm),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: _isApplyingPreference ? null : _selectLanguage,
    );
  }

  // --------------------------------------------------
  // Landscape menu position preference
  // --------------------------------------------------

  String _landscapeNavigationLabel(
    LandscapeNavigationPosition value,
    AppLocalizations localizations,
  ) {
    return switch (value) {
      LandscapeNavigationPosition.left => localizations.t(
        'settings.navigation_left',
      ),
      LandscapeNavigationPosition.right => localizations.t(
        'settings.navigation_right',
      ),
    };
  }

  Future<void> _selectLandscapeNavigation(LandscapeNavigationPosition value) {
    final settings = context.read<AppSettings>();

    return _applyPreference<LandscapeNavigationPosition>(
      currentValue: settings.landscapeNavigationPosition,
      selectedValue: value,
      apply: settings.setLandscapeNavigationPosition,
    );
  }

  Widget _buildLandscapePositionIcon(LandscapeNavigationPosition position) {
    final isLeft = position == LandscapeNavigationPosition.left;

    return Transform.flip(
      flipX: isLeft,
      child: const Icon(Icons.view_sidebar_outlined, size: 48),
    );
  }

  Widget _buildLandscapeNavigationPreference(
    LandscapeNavigationPosition currentValue,
    AppLocalizations localizations,
  ) {
    return Column(
      key: const ValueKey('settings-landscape-navigation'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPreferenceTitle(
          title: localizations.t('settings.landscape_navigation'),
        ),
        const SizedBox(height: AppDimensions.spacingMd),
        Row(
          children: [
            for (final position in LandscapeNavigationPosition.values) ...[
              if (position == LandscapeNavigationPosition.right)
                const SizedBox(width: AppDimensions.spacingMd),
              Expanded(
                child: _buildLandscapePositionOption(
                  position: position,
                  currentValue: currentValue,
                  localizations: localizations,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildLandscapePositionOption({
    required LandscapeNavigationPosition position,
    required LandscapeNavigationPosition currentValue,
    required AppLocalizations localizations,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final isSelected = position == currentValue;

    final label = _landscapeNavigationLabel(position, localizations);

    final VoidCallback? onTap = _isApplyingPreference
        ? null
        : () {
            _selectLandscapeNavigation(position);
          };

    final iconColor = _isApplyingPreference
        ? colorScheme.onSurface.withValues(alpha: 0.38)
        : colorScheme.onSurfaceVariant;

    final checkerColor = _isApplyingPreference
        ? iconColor
        : isSelected
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;

    return Semantics(
      label: label,
      checked: isSelected,
      enabled: !_isApplyingPreference,
      inMutuallyExclusiveGroup: true,
      button: true,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Tooltip(
          message: label,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey(
                'settings-landscape-option-'
                '${position.name}',
              ),
              borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: AppDimensions.minTouchTarget,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppDimensions.spacingXs,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        isSelected
                            ? Icons.check_circle_outline
                            : Icons.radio_button_unchecked,
                        size: 24,
                        color: checkerColor,
                      ),
                      const SizedBox(width: AppDimensions.spacingMd),
                      IconTheme(
                        data: IconThemeData(color: iconColor),
                        child: _buildLandscapePositionIcon(position),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------
  // Default currency preference
  // --------------------------------------------------

  Future<void> _selectDefaultCurrency() async {
    final settings = context.read<AppSettings>();

    await _runPreferenceInteraction(() async {
      final currentValue = settings.defaultCurrency;

      final selectedValue = await showDialog<String>(
        context: context,
        builder: (_) => _DefaultCurrencyDialog(currentValue: currentValue),
      );

      if (!mounted || selectedValue == null || selectedValue == currentValue) {
        return;
      }

      await settings.setDefaultCurrency(selectedValue);
    });
  }

  Widget _buildDefaultCurrencyPreference(
    String currentValue,
    AppLocalizations localizations,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return ListTile(
          key: const ValueKey('settings-default-currency'),
          enabled: !_isApplyingPreference,
          minTileHeight: AppDimensions.minTouchTarget,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.account_balance_wallet_outlined),
          title: Text(localizations.t('settings.default_currency')),
          trailing: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.40),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    currentValue,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: AppDimensions.spacingSm),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
          onTap: _isApplyingPreference ? null : _selectDefaultCurrency,
        );
      },
    );
  }

  // --------------------------------------------------
  // Reusable presentation
  // --------------------------------------------------

  Widget _buildSectionHeader(String title) {
    final theme = Theme.of(context);

    return Text(
      title,
      style: theme.textTheme.titleSmall?.copyWith(
        color: theme.colorScheme.primary,
      ),
    );
  }

  Widget _buildPreferenceTitle({IconData? icon, required String title}) {
    final theme = Theme.of(context);

    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon),
          const SizedBox(width: AppDimensions.spacingMd),
        ],
        Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
      ],
    );
  }

  Widget _buildPreferenceDivider() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: AppDimensions.spacingLg),
      child: Divider(height: 1),
    );
  }

  // --------------------------------------------------
  // Screen layout
  // --------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final localizations = context.watch<AppLocalizations>();

    final themeMode = context.select<AppSettings, ThemeMode>(
      (settings) => settings.themeMode,
    );

    final landscapeNavigationPosition = context
        .select<AppSettings, LandscapeNavigationPosition>(
          (settings) => settings.landscapeNavigationPosition,
        );

    final defaultCurrency = context.select<AppSettings, String>(
      (settings) => settings.defaultCurrency,
    );

    return Scaffold(
      appBar: AppBar(title: Text(localizations.t('navigation.settings'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppDimensions.spacingLg),
          children: [
            _buildSectionHeader(localizations.t('settings.app_preferences')),
            const SizedBox(height: AppDimensions.spacingLg),
            _buildAppearancePreference(themeMode, localizations),
            _buildPreferenceDivider(),
            _buildLanguagePreference(localizations.locale, localizations),
            _buildPreferenceDivider(),
            _buildLandscapeNavigationPreference(
              landscapeNavigationPosition,
              localizations,
            ),
            _buildPreferenceDivider(),
            _buildDefaultCurrencyPreference(defaultCurrency, localizations),
          ],
        ),
      ),
    );
  }
}

// Keep the controller alive for the entire dialog route lifecycle.
class _DefaultCurrencyDialog extends StatefulWidget {
  const _DefaultCurrencyDialog({required this.currentValue});

  final String currentValue;

  @override
  State<_DefaultCurrencyDialog> createState() => _DefaultCurrencyDialogState();
}

class _DefaultCurrencyDialogState extends State<_DefaultCurrencyDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.currentValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.watch<AppLocalizations>();

    return AlertDialog(
      key: const ValueKey('settings-default-currency-dialog'),
      scrollable: true,
      title: Text(localizations.t('settings.default_currency')),
      content: TextField(
        key: const ValueKey('settings-default-currency-input'),
        controller: _controller,
        maxLines: 1,
        maxLength: DomainValidation.maxCurrencyLength,
        maxLengthEnforcement: MaxLengthEnforcement.truncateAfterCompositionEnds,
        textCapitalization: TextCapitalization.characters,
        inputFormatters: const [_UppercaseCurrencyFormatter()],
        decoration: const InputDecoration(border: OutlineInputBorder()),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-default-currency-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(localizations.t('common.cancel')),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) {
            final normalized = value.text.toUpperCase();
            final canSave =
                value.composing.isCollapsed &&
                normalized != widget.currentValue &&
                DomainValidation.isValidCurrency(normalized);

            return TextButton(
              key: const ValueKey('settings-default-currency-save'),
              onPressed: canSave
                  ? () {
                      if (ModalRoute.of(context)?.isCurrent == true) {
                        Navigator.of(context).pop(normalized);
                      }
                    }
                  : null,
              child: Text(localizations.t('common.save')),
            );
          },
        ),
      ],
    );
  }
}

// Normalize committed text before TextField applies its grapheme limit.
// Do not interrupt an active IME composition (e.g. Vietnamese typing).
class _UppercaseCurrencyFormatter extends TextInputFormatter {
  const _UppercaseCurrencyFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (!newValue.composing.isCollapsed) {
      return newValue;
    }

    final text = newValue.text;
    final uppercase = text.toUpperCase();

    if (uppercase == text) {
      return newValue;
    }

    int uppercaseOffset(int offset) {
      if (offset < 0) {
        return offset;
      }
      return text
          .substring(0, offset.clamp(0, text.length).toInt())
          .toUpperCase()
          .length;
    }

    return newValue.copyWith(
      text: uppercase,
      selection: TextSelection(
        baseOffset: uppercaseOffset(newValue.selection.baseOffset),
        extentOffset: uppercaseOffset(newValue.selection.extentOffset),
        affinity: newValue.selection.affinity,
        isDirectional: newValue.selection.isDirectional,
      ),
      composing: TextRange.empty,
    );
  }
}
