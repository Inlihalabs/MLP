import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_look_planner/app/application_shell.dart';
import 'package:my_look_planner/screens/settings_screen.dart';
import 'package:my_look_planner/settings/settings_metadata_keys.dart';

import '../helpers/settings_test_helper.dart';

import 'package:my_look_planner/settings/landscape_navigation_position.dart';

// --------------------------------------------------
// Language settings constants
// --------------------------------------------------

const _languageKey = SettingsMetadataKeys.language;

const _englishFlag = '🇺🇸';
const _vietnameseFlag = '🇻🇳';

// --------------------------------------------------
// Settings screen finders
// --------------------------------------------------

Finder _settingsScreen() => find.byType(SettingsScreen);

Finder _languageTile() => find.byKey(const ValueKey('settings-language'));

Finder _settingsAppBar() =>
    find.descendant(of: _settingsScreen(), matching: find.byType(AppBar));

Finder _settingsTitle(String title) =>
    find.descendant(of: _settingsAppBar(), matching: find.text(title));

Finder _languageValue(String value) =>
    find.descendant(of: _languageTile(), matching: find.text(value));

Finder _languageSheet() =>
    find.byKey(const ValueKey('settings-language-sheet'));

Finder _sheetText(String text) =>
    find.descendant(of: _languageSheet(), matching: find.text(text));

Finder _languageOption(String label) {
  final languageCode = switch (label) {
    _englishFlag => 'en',
    _vietnameseFlag => 'vi',
    _ => throw ArgumentError.value(label, 'label'),
  };

  return find.descendant(
    of: _languageSheet(),
    matching: find.byKey(ValueKey('settings-language-option-$languageCode')),
  );
}

// --------------------------------------------------
// Appearance settings constants and finders
// --------------------------------------------------

const _themeKey = SettingsMetadataKeys.themeMode;

Finder _appearanceSection() =>
    find.byKey(const ValueKey('settings-appearance'));

Finder _appearanceControl() =>
    find.byKey(const ValueKey('settings-appearance-control'));

Finder _appearanceOption(ThemeMode mode) {
  final icon = switch (mode) {
    ThemeMode.light => Icons.light_mode_outlined,
    ThemeMode.dark => Icons.dark_mode_outlined,
    ThemeMode.system => Icons.smartphone_outlined,
  };

  return find.descendant(of: _appearanceControl(), matching: find.byIcon(icon));
}

String _appearanceLabelKey(ThemeMode mode) {
  return switch (mode) {
    ThemeMode.light => 'settings.theme_light',
    ThemeMode.dark => 'settings.theme_dark',
    ThemeMode.system => 'settings.theme_system',
  };
}

// --------------------------------------------------
// Landscape navigation position constants and finders
// --------------------------------------------------

const _navigationKey = SettingsMetadataKeys.landscapeNavigationPosition;

Finder _navigationPositionSection() =>
    find.byKey(const ValueKey('settings-landscape-navigation'));

Finder _navigationPositionOption(LandscapeNavigationPosition position) =>
    find.descendant(
      of: _navigationPositionSection(),
      matching: find.byKey(
        ValueKey('settings-landscape-option-${position.name}'),
      ),
    );

Finder _navigationPositionIcon(LandscapeNavigationPosition position) =>
    find.descendant(
      of: _navigationPositionOption(position),
      matching: find.byIcon(Icons.view_sidebar_outlined),
    );

// --------------------------------------------------
// Settings screen interactions
// --------------------------------------------------

Future<void> _openSettings(WidgetTester tester) async {
  final entry = find.byKey(const ValueKey('settings-entry'));

  expect(entry, findsOneWidget);

  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();

  await tester.tap(entry.hitTestable());
  await tester.pumpAndSettle();

  expect(_settingsScreen(), findsOneWidget);
  expect(_languageTile(), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _openLanguageSheet(WidgetTester tester) async {
  expect(_languageSheet(), findsNothing);

  await tester.ensureVisible(_languageTile());
  await tester.pumpAndSettle();

  await tester.tap(_languageTile().hitTestable());
  await tester.pumpAndSettle();

  expect(_languageSheet(), findsOneWidget);
  expect(find.byType(BottomSheet), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _selectLanguageOption(WidgetTester tester, String label) async {
  final option = _languageOption(label);

  expect(option, findsOneWidget);

  await tester.ensureVisible(option);
  await tester.pumpAndSettle();

  await tester.tap(option.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _dismissLanguageSheet(WidgetTester tester) async {
  expect(_languageSheet(), findsOneWidget);

  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();

  expect(_languageSheet(), findsNothing);
  expect(tester.takeException(), isNull);
}

// --------------------------------------------------
// Shared assertions
// --------------------------------------------------

void _expectLanguageTileEnabled(WidgetTester tester) {
  final tile = tester.widget<ListTile>(_languageTile());

  expect(tile.enabled, isTrue);
  expect(tile.onTap, isNotNull);
}

Future<void> _expectStoredLanguage(
  WidgetTester tester,
  SettingsTestHarness harness,
  String languageCode,
) async {
  final storedValue = await tester.runAsync(
    () => harness.repository.getValue(_languageKey),
  );

  expect(storedValue, languageCode);
}

Future<void> _expectUnchangedLanguage(
  WidgetTester tester,
  SettingsTestHarness harness,
  String languageCode,
) async {
  expect(harness.localizations.currentLanguageCode, languageCode);

  expect(
    _languageValue(languageCode == 'vi' ? _vietnameseFlag : _englishFlag),
    findsOneWidget,
  );

  expect(harness.repository.writeCount(_languageKey), 0);

  expect(harness.repository.successfulWriteCount(_languageKey), 0);

  await _expectStoredLanguage(tester, harness, languageCode);

  expect(_settingsScreen(), findsOneWidget);
  expect(_languageSheet(), findsNothing);

  _expectLanguageTileEnabled(tester);

  expect(tester.takeException(), isNull);
}

Future<void> _waitForLanguageMutation(
  WidgetTester tester,
  SettingsTestHarness harness,
  String expectedLanguageCode,
) async {
  final stopwatch = Stopwatch()..start();

  while (true) {
    await tester.pump();

    final tile = tester.widget<ListTile>(_languageTile());

    if (harness.localizations.currentLanguageCode == expectedLanguageCode &&
        tile.enabled &&
        tile.onTap != null) {
      break;
    }

    if (stopwatch.elapsed > const Duration(seconds: 10)) {
      fail(
        'Language mutation did not complete: '
        '$expectedLanguageCode',
      );
    }

    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
  }

  await tester.pumpAndSettle();

  expect(tester.takeException(), isNull);
}

Future<void> _expectCommittedLanguage(
  WidgetTester tester,
  SettingsTestHarness harness, {
  required String languageCode,
  required int expectedWrites,
}) async {
  final isVietnamese = languageCode == 'vi';

  expect(harness.localizations.currentLanguageCode, languageCode);

  expect(harness.localizations.locale, Locale(languageCode));

  expect(
    tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
    Locale(languageCode),
  );

  expect(_settingsTitle(isVietnamese ? 'Cài đặt' : 'Settings'), findsOneWidget);

  final sectionHeader = find.text(
    isVietnamese ? 'Tùy chọn ứng dụng' : 'App preferences',
  );

  final settingsList = find.descendant(
    of: _settingsScreen(),
    matching: find.byType(ListView),
  );

  await tester.scrollUntilVisible(
    sectionHeader,
    -100,
    scrollable: find.descendant(
      of: settingsList,
      matching: find.byType(Scrollable),
    ),
  );

  await tester.pumpAndSettle();

  expect(sectionHeader, findsOneWidget);

  // Restore visibility of the language preference
  // before verifying its committed presentation.

  await tester.scrollUntilVisible(
    _languageTile(),
    100,
    scrollable: find.descendant(
      of: settingsList,
      matching: find.byType(Scrollable),
    ),
  );

  await tester.pumpAndSettle();

  expect(
    _languageValue(isVietnamese ? _vietnameseFlag : _englishFlag),
    findsOneWidget,
  );

  expect(harness.repository.writeCount(_languageKey), expectedWrites);

  expect(harness.repository.successfulWriteCount(_languageKey), expectedWrites);

  await _expectStoredLanguage(tester, harness, languageCode);

  expect(_settingsScreen(), findsOneWidget);
  expect(_languageSheet(), findsNothing);

  _expectLanguageTileEnabled(tester);

  expect(tester.takeException(), isNull);
}

void _expectLanguageTileDisabled(WidgetTester tester) {
  final tile = tester.widget<ListTile>(_languageTile());

  expect(tile.enabled, isFalse);
  expect(tile.onTap, isNull);
}

Future<void> _waitForSettingsCondition(
  WidgetTester tester, {
  required bool Function() condition,
  required String description,
}) async {
  final stopwatch = Stopwatch()..start();

  while (true) {
    await tester.pump();

    if (condition()) {
      break;
    }

    if (stopwatch.elapsed > const Duration(seconds: 10)) {
      fail(
        'Settings condition did not complete: '
        '$description',
      );
    }

    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
  }

  await tester.pumpAndSettle();

  expect(tester.takeException(), isNull);
}

Future<void> _waitForLanguageFailure(WidgetTester tester) async {
  await _waitForSettingsCondition(
    tester,
    description: 'Language failure feedback',
    condition: () {
      if (_languageTile().evaluate().length != 1) {
        return false;
      }

      final tile = tester.widget<ListTile>(_languageTile());

      return tile.enabled &&
          tile.onTap != null &&
          find.byType(SnackBar).evaluate().isNotEmpty;
    },
  );
}

Future<void> _expectFailedLanguageMutation(
  WidgetTester tester,
  SettingsTestHarness harness, {
  required String originalLanguageCode,
  required String attemptedLanguageCode,
}) async {
  final isVietnamese = originalLanguageCode == 'vi';

  expect(harness.localizations.currentLanguageCode, originalLanguageCode);

  expect(
    tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
    Locale(originalLanguageCode),
  );

  expect(_settingsTitle(isVietnamese ? 'Cài đặt' : 'Settings'), findsOneWidget);

  expect(
    _languageValue(isVietnamese ? _vietnameseFlag : _englishFlag),
    findsOneWidget,
  );

  expect(harness.repository.writeAttempts, [
    (_languageKey, attemptedLanguageCode),
  ]);

  expect(harness.repository.successfulWrites, isEmpty);

  await _expectStoredLanguage(tester, harness, originalLanguageCode);

  final errorMessage = isVietnamese
      ? 'Không thể cập nhật cài đặt. Vui lòng thử lại.'
      : 'Unable to update settings. Please try again.';

  expect(
    find.descendant(
      of: find.byType(SnackBar),
      matching: find.text(errorMessage),
    ),
    findsOneWidget,
  );

  expect(_languageSheet(), findsNothing);
  expect(_settingsScreen(), findsOneWidget);

  _expectLanguageTileEnabled(tester);

  expect(tester.takeException(), isNull);
}

// --------------------------------------------------
// Appearance settings interactions
// --------------------------------------------------

Future<void> _ensureAppearanceVisible(WidgetTester tester) async {
  final settingsList = find.descendant(
    of: _settingsScreen(),
    matching: find.byType(ListView),
  );

  await tester.scrollUntilVisible(
    _appearanceControl(),
    -100,
    scrollable: find.descendant(
      of: settingsList,
      matching: find.byType(Scrollable),
    ),
  );

  await tester.pumpAndSettle();

  expect(_appearanceControl(), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _selectAppearanceOption(
  WidgetTester tester,
  ThemeMode mode,
) async {
  await _ensureAppearanceVisible(tester);

  final option = _appearanceOption(mode);

  expect(option, findsOneWidget);

  await tester.ensureVisible(option);
  await tester.pumpAndSettle();

  await tester.tap(option.hitTestable());
  await tester.pumpAndSettle();
}

// --------------------------------------------------
// Landscape navigation position interactions
// --------------------------------------------------

Future<void> _ensureNavigationPositionVisible(WidgetTester tester) async {
  final settingsList = find.descendant(
    of: _settingsScreen(),
    matching: find.byType(ListView),
  );

  await tester.scrollUntilVisible(
    _navigationPositionSection(),
    100,
    scrollable: find.descendant(
      of: settingsList,
      matching: find.byType(Scrollable),
    ),
  );

  await tester.pumpAndSettle();

  expect(_navigationPositionSection(), findsOneWidget);

  expect(tester.takeException(), isNull);
}

Future<void> _selectNavigationPosition(
  WidgetTester tester,
  LandscapeNavigationPosition position,
) async {
  await _ensureNavigationPositionVisible(tester);

  final option = _navigationPositionOption(position);

  expect(option, findsOneWidget);

  await tester.ensureVisible(option);
  await tester.pumpAndSettle();

  await tester.tap(option.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _closeSettingsForNavigationVerification(
  WidgetTester tester,
) async {
  final backButton = find.descendant(
    of: _settingsAppBar(),
    matching: find.byType(BackButton),
  );

  expect(backButton, findsOneWidget);

  await tester.tap(backButton);
  await tester.pumpAndSettle();

  expect(_settingsScreen(), findsNothing);

  expect(find.byType(ApplicationShell), findsOneWidget);

  expect(tester.takeException(), isNull);
}

// --------------------------------------------------
// Appearance settings assertions
// --------------------------------------------------

void _expectAppearanceControlEnabled(WidgetTester tester) {
  final control = tester.widget<SegmentedButton<ThemeMode>>(
    _appearanceControl(),
  );

  expect(control.onSelectionChanged, isNotNull);
}

Future<void> _expectStoredAppearance(
  WidgetTester tester,
  SettingsTestHarness harness,
  ThemeMode mode,
) async {
  final storedValue = await tester.runAsync(
    () => harness.repository.getValue(_themeKey),
  );

  expect(storedValue, mode.name);
}

Future<void> _expectCommittedAppearance(
  WidgetTester tester,
  SettingsTestHarness harness, {
  required ThemeMode mode,
  required int expectedWrites,
}) async {
  await _ensureAppearanceVisible(tester);

  expect(harness.settings.themeMode, mode);

  expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode, mode);

  final control = tester.widget<SegmentedButton<ThemeMode>>(
    _appearanceControl(),
  );

  expect(control.selected, equals({mode}));

  final expectedBrightness = switch (mode) {
    ThemeMode.light => Brightness.light,
    ThemeMode.dark => Brightness.dark,
    ThemeMode.system => tester.binding.platformDispatcher.platformBrightness,
  };

  expect(
    Theme.of(tester.element(_settingsScreen())).brightness,
    expectedBrightness,
  );

  expect(harness.repository.writeCount(_themeKey), expectedWrites);

  expect(harness.repository.successfulWriteCount(_themeKey), expectedWrites);

  await _expectStoredAppearance(tester, harness, mode);

  expect(_settingsScreen(), findsOneWidget);

  _expectAppearanceControlEnabled(tester);

  expect(tester.takeException(), isNull);
}

void _expectAppearanceControlDisabled(WidgetTester tester) {
  final control = tester.widget<SegmentedButton<ThemeMode>>(
    _appearanceControl(),
  );

  expect(control.onSelectionChanged, isNull);
}

Future<void> _waitForAppearanceMutation(
  WidgetTester tester,
  SettingsTestHarness harness,
  ThemeMode expectedMode,
) async {
  await _waitForSettingsCondition(
    tester,
    description: 'Appearance mutation to ${expectedMode.name}',
    condition: () {
      if (_appearanceControl().evaluate().length != 1) {
        return false;
      }

      final control = tester.widget<SegmentedButton<ThemeMode>>(
        _appearanceControl(),
      );

      return harness.settings.themeMode == expectedMode &&
          control.selected.contains(expectedMode) &&
          control.onSelectionChanged != null;
    },
  );
}

Future<void> _waitForAppearanceFailure(WidgetTester tester) async {
  await _waitForSettingsCondition(
    tester,
    description: 'Appearance persistence failure',
    condition: () {
      if (_appearanceControl().evaluate().length != 1) {
        return false;
      }

      final control = tester.widget<SegmentedButton<ThemeMode>>(
        _appearanceControl(),
      );

      return control.onSelectionChanged != null &&
          find.byType(SnackBar).evaluate().length == 1;
    },
  );
}

Future<void> _expectFailedAppearanceMutation(
  WidgetTester tester,
  SettingsTestHarness harness, {
  required ThemeMode originalMode,
  required ThemeMode attemptedMode,
  required String expectedErrorMessage,
}) async {
  expect(harness.settings.themeMode, originalMode);

  expect(
    tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
    originalMode,
  );

  expect(
    tester.widget<SegmentedButton<ThemeMode>>(_appearanceControl()).selected,
    equals({originalMode}),
  );

  final expectedBrightness = switch (originalMode) {
    ThemeMode.light => Brightness.light,
    ThemeMode.dark => Brightness.dark,
    ThemeMode.system => tester.binding.platformDispatcher.platformBrightness,
  };

  expect(
    Theme.of(tester.element(_settingsScreen())).brightness,
    expectedBrightness,
  );

  expect(harness.repository.writeAttempts, [(_themeKey, attemptedMode.name)]);

  expect(harness.repository.successfulWrites, isEmpty);

  await _expectStoredAppearance(tester, harness, originalMode);

  expect(find.byType(SnackBar), findsOneWidget);

  expect(
    find.descendant(
      of: find.byType(SnackBar),
      matching: find.text(expectedErrorMessage),
    ),
    findsOneWidget,
  );

  expect(_settingsScreen(), findsOneWidget);

  _expectAppearanceControlEnabled(tester);

  expect(tester.takeException(), isNull);
}

// --------------------------------------------------
// Landscape navigation position assertions
// --------------------------------------------------

void _expectNavigationPositionEnabled(WidgetTester tester) {
  for (final position in LandscapeNavigationPosition.values) {
    final option = tester.widget<InkWell>(_navigationPositionOption(position));

    expect(option.onTap, isNotNull);
  }
}

Future<void> _expectStoredNavigationPosition(
  WidgetTester tester,
  SettingsTestHarness harness,
  LandscapeNavigationPosition position,
) async {
  final storedValue = await tester.runAsync(
    () => harness.repository.getValue(_navigationKey),
  );

  expect(storedValue, position.name);
}

Future<void> _expectCommittedNavigationPosition(
  WidgetTester tester,
  SettingsTestHarness harness, {
  required LandscapeNavigationPosition position,
  required int expectedWrites,
}) async {
  await _ensureNavigationPositionVisible(tester);

  expect(harness.settings.landscapeNavigationPosition, position);

  for (final candidate in LandscapeNavigationPosition.values) {
    final option = _navigationPositionOption(candidate);

    expect(option, findsOneWidget);

    final isSelected = candidate == position;

    expect(
      find.descendant(
        of: option,
        matching: find.byIcon(
          isSelected
              ? Icons.check_circle_outline
              : Icons.radio_button_unchecked,
        ),
      ),
      findsOneWidget,
    );

    expect(
      find.descendant(
        of: option,
        matching: find.byIcon(
          isSelected
              ? Icons.radio_button_unchecked
              : Icons.check_circle_outline,
        ),
      ),
      findsNothing,
    );
  }

  expect(harness.repository.writeCount(_navigationKey), expectedWrites);

  expect(
    harness.repository.successfulWriteCount(_navigationKey),
    expectedWrites,
  );

  await _expectStoredNavigationPosition(tester, harness, position);

  _expectNavigationPositionEnabled(tester);

  expect(_settingsScreen(), findsOneWidget);

  expect(tester.takeException(), isNull);
}

void _expectNavigationPositionDisabled(WidgetTester tester) {
  for (final position in LandscapeNavigationPosition.values) {
    final option = tester.widget<InkWell>(_navigationPositionOption(position));

    expect(option.onTap, isNull);
  }
}

Future<void> _waitForNavigationPositionMutation(
  WidgetTester tester,
  SettingsTestHarness harness,
  LandscapeNavigationPosition expectedPosition,
) async {
  await _waitForSettingsCondition(
    tester,
    description:
        'Navigation position mutation to '
        '${expectedPosition.name}',
    condition: () {
      if (harness.settings.landscapeNavigationPosition != expectedPosition) {
        return false;
      }

      for (final position in LandscapeNavigationPosition.values) {
        final finder = _navigationPositionOption(position);

        if (finder.evaluate().length != 1) {
          return false;
        }

        final option = tester.widget<InkWell>(finder);

        if (option.onTap == null) {
          return false;
        }
      }

      return true;
    },
  );
}

Future<void> _waitForNavigationPositionFailure(WidgetTester tester) async {
  await _waitForSettingsCondition(
    tester,
    description: 'Navigation position persistence failure',
    condition: () {
      for (final position in LandscapeNavigationPosition.values) {
        final finder = _navigationPositionOption(position);

        if (finder.evaluate().length != 1) {
          return false;
        }

        final option = tester.widget<InkWell>(finder);

        if (option.onTap == null) {
          return false;
        }
      }

      return find.byType(SnackBar).evaluate().length == 1;
    },
  );
}

Future<void> _expectFailedNavigationPositionMutation(
  WidgetTester tester,
  SettingsTestHarness harness, {
  required LandscapeNavigationPosition originalPosition,
  required LandscapeNavigationPosition attemptedPosition,
  required String expectedErrorMessage,
}) async {
  expect(harness.settings.landscapeNavigationPosition, originalPosition);

  for (final position in LandscapeNavigationPosition.values) {
    final option = _navigationPositionOption(position);

    final isSelected = position == originalPosition;

    expect(
      find.descendant(
        of: option,
        matching: find.byIcon(
          isSelected
              ? Icons.check_circle_outline
              : Icons.radio_button_unchecked,
        ),
      ),
      findsOneWidget,
    );

    expect(
      find.descendant(
        of: option,
        matching: find.byIcon(
          isSelected
              ? Icons.radio_button_unchecked
              : Icons.check_circle_outline,
        ),
      ),
      findsNothing,
    );
  }

  expect(harness.repository.writeAttempts, [
    (_navigationKey, attemptedPosition.name),
  ]);

  expect(harness.repository.successfulWrites, isEmpty);

  await _expectStoredNavigationPosition(tester, harness, originalPosition);

  expect(find.byType(SnackBar), findsOneWidget);

  expect(
    find.descendant(
      of: find.byType(SnackBar),
      matching: find.text(expectedErrorMessage),
    ),
    findsOneWidget,
  );

  _expectNavigationPositionEnabled(tester);

  _expectActualNavigationRailPosition(
    tester,
    originalPosition,
    skipOffstage: false,
  );

  expect(_settingsScreen(), findsOneWidget);

  expect(tester.takeException(), isNull);
}

void _expectActualNavigationRailPosition(
  WidgetTester tester,
  LandscapeNavigationPosition position, {
  bool skipOffstage = true,
}) {
  final shell = find.byType(ApplicationShell, skipOffstage: skipOffstage);

  expect(shell, findsOneWidget);

  final leftSlot = find.descendant(
    of: shell,
    matching: find.byKey(
      const ValueKey('left-navigation-slot'),
      skipOffstage: skipOffstage,
    ),
    skipOffstage: skipOffstage,
  );

  final rightSlot = find.descendant(
    of: shell,
    matching: find.byKey(
      const ValueKey('right-navigation-slot'),
      skipOffstage: skipOffstage,
    ),
    skipOffstage: skipOffstage,
  );

  final contentSlot = find.descendant(
    of: shell,
    matching: find.byKey(
      const ValueKey('primary-content-slot'),
      skipOffstage: skipOffstage,
    ),
    skipOffstage: skipOffstage,
  );

  final rail = find.descendant(
    of: shell,
    matching: find.byType(NavigationRail, skipOffstage: skipOffstage),
    skipOffstage: skipOffstage,
  );

  expect(leftSlot, findsOneWidget);
  expect(rightSlot, findsOneWidget);
  expect(contentSlot, findsOneWidget);
  expect(rail, findsOneWidget);

  final selectedSlot = position == LandscapeNavigationPosition.left
      ? leftSlot
      : rightSlot;

  final unselectedSlot = position == LandscapeNavigationPosition.left
      ? rightSlot
      : leftSlot;

  expect(
    find.descendant(
      of: selectedSlot,
      matching: find.byType(NavigationRail, skipOffstage: skipOffstage),
      skipOffstage: skipOffstage,
    ),
    findsOneWidget,
  );

  expect(
    find.descendant(
      of: unselectedSlot,
      matching: find.byType(NavigationRail, skipOffstage: skipOffstage),
      skipOffstage: skipOffstage,
    ),
    findsNothing,
  );

  expect(
    find.descendant(
      of: shell,
      matching: find.byType(NavigationBar, skipOffstage: skipOffstage),
      skipOffstage: skipOffstage,
    ),
    findsNothing,
  );

  // Geometry is verified when the shell is visible.
  // Offstage routes are checked structurally only.

  if (skipOffstage) {
    final railRect = tester.getRect(rail);
    final contentRect = tester.getRect(contentSlot);

    expect(railRect.width, greaterThan(0));
    expect(contentRect.width, greaterThan(0));

    if (position == LandscapeNavigationPosition.left) {
      expect(railRect.right, lessThanOrEqualTo(contentRect.left + 1.0));
    } else {
      expect(railRect.left, greaterThanOrEqualTo(contentRect.right - 1.0));
    }

    expect(tester.getSize(unselectedSlot).width, 0.0);
  }

  expect(tester.takeException(), isNull);
}

// --------------------------------------------------
// Shared preference interaction assertions
// --------------------------------------------------

void _expectAllPreferencesEnabled(WidgetTester tester) {
  _expectAppearanceControlEnabled(tester);
  _expectLanguageTileEnabled(tester);
  _expectNavigationPositionEnabled(tester);
}

void _expectAllPreferencesDisabled(WidgetTester tester) {
  _expectAppearanceControlDisabled(tester);
  _expectLanguageTileDisabled(tester);
  _expectNavigationPositionDisabled(tester);
}

Future<void> _expectCombinedPreferenceState(
  WidgetTester tester,
  SettingsTestHarness harness, {
  required ThemeMode themeMode,
  required Locale locale,
  required LandscapeNavigationPosition position,
}) async {
  expect(harness.settings.themeMode, themeMode);

  expect(harness.localizations.locale, locale);

  expect(harness.settings.landscapeNavigationPosition, position);

  final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));

  expect(materialApp.themeMode, themeMode);
  expect(materialApp.locale, locale);

  final expectedBrightness = switch (themeMode) {
    ThemeMode.light => Brightness.light,
    ThemeMode.dark => Brightness.dark,
    ThemeMode.system => tester.binding.platformDispatcher.platformBrightness,
  };

  expect(
    Theme.of(tester.element(_settingsScreen())).brightness,
    expectedBrightness,
  );

  await _expectStoredAppearance(tester, harness, themeMode);

  await _expectStoredNavigationPosition(tester, harness, position);

  final storedLanguage = await tester.runAsync(
    () => harness.repository.getValue(SettingsMetadataKeys.language),
  );

  expect(storedLanguage, locale.languageCode);

  expect(_settingsScreen(), findsOneWidget);

  expect(tester.takeException(), isNull);
}

// --------------------------------------------------
// Language settings tests
// --------------------------------------------------

const _currencyKey = SettingsMetadataKeys.defaultCurrency;
Finder _currencyTile() =>
    find.byKey(const ValueKey('settings-default-currency'));
Finder _currencyDialog() =>
    find.byKey(const ValueKey('settings-default-currency-dialog'));
Finder _currencyInput() =>
    find.byKey(const ValueKey('settings-default-currency-input'));
Finder _currencySave() =>
    find.byKey(const ValueKey('settings-default-currency-save'));
Finder _currencyCancel() =>
    find.byKey(const ValueKey('settings-default-currency-cancel'));

Future<void> _showCurrency(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    _currencyTile(),
    100,
    scrollable: find.descendant(
      of: _settingsScreen(),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.ensureVisible(_currencyTile());
  await tester.pumpAndSettle();
}

Future<void> _openCurrency(WidgetTester tester) async {
  await _showCurrency(tester);
  await tester.tap(_currencyTile().hitTestable());
  await tester.pumpAndSettle();
  expect(_currencyDialog(), findsOneWidget);
  expect(tester.takeException(), isNull);
}

String _currencyDraft(WidgetTester tester) =>
    tester.widget<TextField>(_currencyInput()).controller!.text;

bool _currencyCanSave(WidgetTester tester) =>
    tester.widget<TextButton>(_currencySave()).onPressed != null;

Future<void> _enterCurrency(WidgetTester tester, String text) async {
  await tester.enterText(_currencyInput(), text);
  await tester.pumpAndSettle();
}

Future<void> _saveCurrency(WidgetTester tester) async {
  expect(_currencyCanSave(tester), isTrue);
  await tester.ensureVisible(_currencySave());
  await tester.tap(_currencySave().hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _expectCurrency(
  WidgetTester tester,
  SettingsTestHarness harness,
  String value,
  int writes,
) async {
  await _waitForSettingsCondition(
    tester,
    description: 'Currency $value',
    condition: () =>
        harness.settings.defaultCurrency == value &&
        _currencyTile().evaluate().length == 1 &&
        tester.widget<ListTile>(_currencyTile()).enabled,
  );
  expect(
    find.descendant(of: _currencyTile(), matching: find.text(value)),
    findsOneWidget,
  );
  expect(
    await tester.runAsync(() => harness.repository.getValue(_currencyKey)),
    value,
  );
  expect(harness.repository.successfulWriteCount(_currencyKey), writes);
  expect(_currencyDialog(), findsNothing);
}

void main() {
  group('SettingsScreen language presentation', () {
    testWidgets('LST-01 - English Settings presentation', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      expect(_settingsTitle('Settings'), findsOneWidget);

      expect(find.text('App preferences'), findsOneWidget);

      expect(
        find.descendant(of: _languageTile(), matching: find.text('Language')),
        findsOneWidget,
      );

      expect(_languageValue(_englishFlag), findsOneWidget);

      await _expectUnchangedLanguage(tester, harness, 'en');
    });

    testWidgets('LST-02 - Vietnamese Settings presentation', (tester) async {
      final harness = await createSettingsTestHarness(
        tester,
        locale: const Locale('vi'),
      );

      await _openSettings(tester);

      expect(_settingsTitle('Cài đặt'), findsOneWidget);

      expect(find.text('Tùy chọn ứng dụng'), findsOneWidget);

      expect(
        find.descendant(of: _languageTile(), matching: find.text('Ngôn ngữ')),
        findsOneWidget,
      );

      expect(_languageValue(_vietnameseFlag), findsOneWidget);

      await _expectUnchangedLanguage(tester, harness, 'vi');
    });

    testWidgets('LST-03 - Language tile minimum touch target', (tester) async {
      await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final size = tester.getSize(_languageTile());

      expect(size.width, greaterThanOrEqualTo(48.0));

      expect(size.height, greaterThanOrEqualTo(48.0));

      _expectLanguageTileEnabled(tester);

      expect(tester.takeException(), isNull);
    });
  });

  group('SettingsScreen language selection sheet', () {
    testWidgets('LST-04 - Language sheet native options', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);
      await _openLanguageSheet(tester);

      expect(_sheetText('Select language'), findsOneWidget);

      expect(
        find.descendant(
          of: _languageSheet(),
          matching: find.byType(Radio<Locale>),
        ),
        findsNWidgets(2),
      );

      expect(_languageOption(_englishFlag), findsOneWidget);

      expect(_languageOption(_vietnameseFlag), findsOneWidget);

      for (final label in [_englishFlag, _vietnameseFlag]) {
        final option = _languageOption(label);

        expect(
          find.descendant(of: option, matching: find.text(label)),
          findsOneWidget,
        );

        final size = tester.getSize(option);

        expect(size.width, greaterThanOrEqualTo(48.0));

        expect(size.height, greaterThanOrEqualTo(48.0));
      }

      // Language names are not visually displayed.

      expect(_sheetText('English'), findsNothing);

      expect(_sheetText('Tiếng Việt'), findsNothing);

      expect(harness.repository.writeCount(_languageKey), 0);

      await _dismissLanguageSheet(tester);

      await _expectUnchangedLanguage(tester, harness, 'en');
    });

    testWidgets('LST-05 - Radio selection reflects current locale', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      for (final locale in const [Locale('en'), Locale('vi')]) {
        await tester.runAsync(() async {
          await harness.localizations.setLocale(locale);
        });

        await tester.pumpAndSettle();

        harness.repository.clearWriteHistory();

        await _openLanguageSheet(tester);

        final radioGroup = tester.widget<RadioGroup<Locale>>(
          find.descendant(
            of: _languageSheet(),
            matching: find.byType(RadioGroup<Locale>),
          ),
        );

        expect(radioGroup.groupValue, locale);

        final englishRadio = tester.widget<Radio<Locale>>(
          find.descendant(
            of: _languageOption(_englishFlag),
            matching: find.byType(Radio<Locale>),
          ),
        );

        final vietnameseRadio = tester.widget<Radio<Locale>>(
          find.descendant(
            of: _languageOption(_vietnameseFlag),
            matching: find.byType(Radio<Locale>),
          ),
        );

        expect(englishRadio.value, const Locale('en'));

        expect(vietnameseRadio.value, const Locale('vi'));

        expect(englishRadio.toggleable, isTrue);
        expect(vietnameseRadio.toggleable, isTrue);

        await _dismissLanguageSheet(tester);

        await _expectUnchangedLanguage(tester, harness, locale.languageCode);
      }
    });

    testWidgets('LST-06 - Selecting current language does not write', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      for (final locale in const [Locale('en'), Locale('vi')]) {
        await tester.runAsync(() async {
          await harness.localizations.setLocale(locale);
        });

        await tester.pumpAndSettle();

        harness.repository.clearWriteHistory();

        final label = locale.languageCode == 'vi'
            ? _vietnameseFlag
            : _englishFlag;

        await _openLanguageSheet(tester);

        await _selectLanguageOption(tester, label);

        await _expectUnchangedLanguage(tester, harness, locale.languageCode);

        // Also exercise the native Radio directly.

        await _openLanguageSheet(tester);

        final radio = find.descendant(
          of: _languageOption(label),
          matching: find.byType(Radio<Locale>),
        );

        await tester.ensureVisible(radio);
        await tester.pumpAndSettle();

        await tester.tap(radio.hitTestable());
        await tester.pumpAndSettle();

        await _expectUnchangedLanguage(tester, harness, locale.languageCode);
      }
    });

    testWidgets('LST-07 - Swipe dismissal does not change language', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(
        tester,
        locale: const Locale('vi'),
      );

      await _openSettings(tester);
      await _openLanguageSheet(tester);

      expect(_sheetText('Chọn ngôn ngữ'), findsOneWidget);

      expect(_languageOption(_englishFlag), findsOneWidget);

      expect(_languageOption(_vietnameseFlag), findsOneWidget);

      final sheet = find.byType(BottomSheet);

      final sheetRect = tester.getRect(sheet);

      final dragStart = Offset(sheetRect.center.dx, sheetRect.top + 16);

      await tester.flingFrom(dragStart, const Offset(0, 300), 1200);

      await tester.pumpAndSettle();

      await _expectUnchangedLanguage(tester, harness, 'vi');
    });

    testWidgets('LST-08 - Outside tap does not change language', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);
      await _openLanguageSheet(tester);

      final sheet = find.byType(BottomSheet);

      expect(sheet, findsOneWidget);

      const outsidePoint = Offset(10, 10);

      expect(tester.getRect(sheet).contains(outsidePoint), isFalse);

      await tester.tapAt(outsidePoint);
      await tester.pumpAndSettle();

      await _expectUnchangedLanguage(tester, harness, 'en');
    });

    testWidgets('LST-09 - Back dismisses language sheet only', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      await _openLanguageSheet(tester);

      await _dismissLanguageSheet(tester);

      await _expectUnchangedLanguage(tester, harness, 'en');

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(find.byType(ApplicationShell), findsNothing);

      expect(
        find.byType(ApplicationShell, skipOffstage: false),
        findsOneWidget,
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('SettingsScreen language mutation', () {
    testWidgets('LST-10 - English to Vietnamese', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      await _openLanguageSheet(tester);

      await _selectLanguageOption(tester, _vietnameseFlag);

      await _waitForLanguageMutation(tester, harness, 'vi');

      await _expectCommittedLanguage(
        tester,
        harness,
        languageCode: 'vi',
        expectedWrites: 1,
      );

      expect(harness.repository.writeAttempts, [(_languageKey, 'vi')]);

      expect(tester.element(_settingsScreen()), same(settingsElement));
    });

    testWidgets('LST-11 - Vietnamese to English', (tester) async {
      final harness = await createSettingsTestHarness(
        tester,
        locale: const Locale('vi'),
      );

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      await _openLanguageSheet(tester);

      await _selectLanguageOption(tester, _englishFlag);

      await _waitForLanguageMutation(tester, harness, 'en');

      await _expectCommittedLanguage(
        tester,
        harness,
        languageCode: 'en',
        expectedWrites: 1,
      );

      expect(harness.repository.writeAttempts, [(_languageKey, 'en')]);

      expect(tester.element(_settingsScreen()), same(settingsElement));
    });

    testWidgets('LST-12 - Repeated language switching', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      const languageCodes = ['vi', 'en', 'vi', 'en'];

      for (var index = 0; index < languageCodes.length; index++) {
        final languageCode = languageCodes[index];

        final label = languageCode == 'vi' ? _vietnameseFlag : _englishFlag;

        await _openLanguageSheet(tester);

        await _selectLanguageOption(tester, label);

        await _waitForLanguageMutation(tester, harness, languageCode);

        await _expectCommittedLanguage(
          tester,
          harness,
          languageCode: languageCode,
          expectedWrites: index + 1,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(tester.state(shellFinder), same(shellState));
      }

      expect(harness.repository.writeAttempts, [
        (_languageKey, 'vi'),
        (_languageKey, 'en'),
        (_languageKey, 'vi'),
        (_languageKey, 'en'),
      ]);

      expect(
        harness.repository.successfulWrites,
        harness.repository.writeAttempts,
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('LST-13 - Language mutation is commit-first', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      final control = harness.repository.blockNextWrite(_languageKey);

      try {
        await _openLanguageSheet(tester);

        await _selectLanguageOption(tester, _vietnameseFlag);

        expect(control.hasStarted, isTrue);

        // --------------------------------------
        // Persistence pending
        // --------------------------------------

        expect(harness.repository.writeAttempts, [(_languageKey, 'vi')]);

        expect(harness.repository.successfulWriteCount(_languageKey), 0);

        expect(harness.localizations.currentLanguageCode, 'en');

        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
          const Locale('en'),
        );

        expect(_settingsTitle('Settings'), findsOneWidget);

        expect(_languageValue(_englishFlag), findsOneWidget);

        expect(_languageValue(_vietnameseFlag), findsNothing);

        expect(_languageSheet(), findsNothing);

        _expectLanguageTileDisabled(tester);

        await _expectStoredLanguage(tester, harness, 'en');

        expect(tester.takeException(), isNull);
      } finally {
        control.release();
      }

      // ----------------------------------------
      // Persistence completed
      // ----------------------------------------

      await _waitForLanguageMutation(tester, harness, 'vi');

      await _expectCommittedLanguage(
        tester,
        harness,
        languageCode: 'vi',
        expectedWrites: 1,
      );

      expect(tester.element(_settingsScreen()), same(settingsElement));
    });
  });

  group('SettingsScreen language resilience', () {
    testWidgets('LST-14 - Persistence failure preserves committed language', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      for (final originalCode in ['en', 'vi']) {
        await tester.runAsync(() async {
          await harness.localizations.setLocale(Locale(originalCode));
        });

        await tester.pumpAndSettle();

        harness.repository.clearWriteHistory();

        final attemptedCode = originalCode == 'en' ? 'vi' : 'en';

        final attemptedLabel = attemptedCode == 'vi'
            ? _vietnameseFlag
            : _englishFlag;

        harness.repository.failNextWrite(_languageKey);

        await _openLanguageSheet(tester);

        await _selectLanguageOption(tester, attemptedLabel);

        await _waitForLanguageFailure(tester);

        await _expectFailedLanguageMutation(
          tester,
          harness,
          originalLanguageCode: originalCode,
          attemptedLanguageCode: attemptedCode,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        final settingsContext = tester.element(_settingsScreen());

        ScaffoldMessenger.of(settingsContext).removeCurrentSnackBar();

        await tester.pumpAndSettle();

        expect(find.byType(SnackBar), findsNothing);
      }
    });

    testWidgets('LST-15 - Retry succeeds after persistence failure', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      harness.repository.failNextWrite(_languageKey);

      await _openLanguageSheet(tester);

      await _selectLanguageOption(tester, _vietnameseFlag);

      await _waitForLanguageFailure(tester);

      await _expectFailedLanguageMutation(
        tester,
        harness,
        originalLanguageCode: 'en',
        attemptedLanguageCode: 'vi',
      );

      final settingsContext = tester.element(_settingsScreen());

      ScaffoldMessenger.of(settingsContext).removeCurrentSnackBar();

      await tester.pumpAndSettle();

      // Retry without resetting the repository
      // or recreating runtime owners.

      await _openLanguageSheet(tester);

      await _selectLanguageOption(tester, _vietnameseFlag);

      await _waitForLanguageMutation(tester, harness, 'vi');

      expect(harness.repository.writeAttempts, [
        (_languageKey, 'vi'),
        (_languageKey, 'vi'),
      ]);

      expect(harness.repository.successfulWrites, [(_languageKey, 'vi')]);

      expect(harness.localizations.currentLanguageCode, 'vi');

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        const Locale('vi'),
      );

      expect(_settingsTitle('Cài đặt'), findsOneWidget);

      expect(_languageValue(_vietnameseFlag), findsOneWidget);

      await _expectStoredLanguage(tester, harness, 'vi');

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(_languageSheet(), findsNothing);
      expect(find.byType(SnackBar), findsNothing);

      _expectLanguageTileEnabled(tester);

      expect(tester.takeException(), isNull);
    });

    testWidgets('LST-16 - Duplicate language interaction is prevented', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final originalOnTap = tester.widget<ListTile>(_languageTile()).onTap!;

      final control = harness.repository.blockNextWrite(_languageKey);

      try {
        // Simulate repeated callbacks before
        // the next widget rebuild.

        originalOnTap();
        originalOnTap();
        originalOnTap();

        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet, skipOffstage: false), findsOneWidget);

        expect(harness.repository.writeCount(_languageKey), 0);

        await _selectLanguageOption(tester, _vietnameseFlag);

        expect(control.hasStarted, isTrue);

        _expectLanguageTileDisabled(tester);

        // Repeat a previously captured callback
        // while persistence is pending.

        originalOnTap();
        originalOnTap();

        await tester.pumpAndSettle();

        // Also exercise actual disabled tile
        // interaction.

        await tester.tap(_languageTile());
        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet, skipOffstage: false), findsNothing);

        expect(harness.repository.writeAttempts, [(_languageKey, 'vi')]);

        expect(harness.repository.successfulWrites, isEmpty);

        expect(harness.localizations.currentLanguageCode, 'en');

        await _expectStoredLanguage(tester, harness, 'en');

        _expectLanguageTileDisabled(tester);

        expect(tester.takeException(), isNull);
      } finally {
        control.release();
      }

      await _waitForLanguageMutation(tester, harness, 'vi');

      await _expectCommittedLanguage(
        tester,
        harness,
        languageCode: 'vi',
        expectedWrites: 1,
      );
    });

    testWidgets('LST-17 - Leaving Settings during pending mutation is safe', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      final control = harness.repository.blockNextWrite(_languageKey);

      try {
        await _openLanguageSheet(tester);

        await _selectLanguageOption(tester, _vietnameseFlag);

        expect(control.hasStarted, isTrue);

        _expectLanguageTileDisabled(tester);

        expect(harness.localizations.currentLanguageCode, 'en');

        final backButton = find.descendant(
          of: _settingsAppBar(),
          matching: find.byType(BackButton),
        );

        expect(backButton, findsOneWidget);

        await tester.tap(backButton);
        await tester.pumpAndSettle();

        expect(find.byType(SettingsScreen, skipOffstage: false), findsNothing);

        expect(settingsElement.mounted, isFalse);

        expect(find.byType(ApplicationShell), findsOneWidget);

        expect(tester.state(shellFinder), same(shellState));

        expect(harness.repository.successfulWrites, isEmpty);

        expect(harness.localizations.currentLanguageCode, 'en');

        await _expectStoredLanguage(tester, harness, 'en');

        expect(tester.takeException(), isNull);
      } finally {
        control.release();
      }

      await _waitForSettingsCondition(
        tester,
        description: 'Language commit after Settings disposal',
        condition: () =>
            harness.localizations.currentLanguageCode == 'vi' &&
            harness.repository.successfulWriteCount(_languageKey) == 1,
      );

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        const Locale('vi'),
      );

      expect(tester.state(shellFinder), same(shellState));

      expect(find.byType(SettingsScreen, skipOffstage: false), findsNothing);

      expect(find.byType(SnackBar), findsNothing);

      await _expectStoredLanguage(tester, harness, 'vi');

      // Reopen Settings and verify the committed
      // preference is immediately available.

      await _openSettings(tester);

      expect(tester.element(_settingsScreen()), isNot(same(settingsElement)));

      await _expectCommittedLanguage(
        tester,
        harness,
        languageCode: 'vi',
        expectedWrites: 1,
      );
    });

    testWidgets('LST-18 - Language settings adapt to landscape viewports', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      const viewports = [Size(850, 393), Size(640, 240), Size(640, 160)];

      var currentCode = 'en';
      var expectedWrites = 0;

      for (final viewport in viewports) {
        tester.view.physicalSize = viewport;

        await tester.pumpAndSettle();

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(tester.takeException(), isNull);

        await _openLanguageSheet(tester);

        expect(_languageOption(_englishFlag), findsOneWidget);

        expect(_languageOption(_vietnameseFlag), findsOneWidget);

        final nextCode = currentCode == 'en' ? 'vi' : 'en';

        final nextLabel = nextCode == 'vi' ? _vietnameseFlag : _englishFlag;

        await _selectLanguageOption(tester, nextLabel);

        await _waitForLanguageMutation(tester, harness, nextCode);

        expectedWrites++;
        currentCode = nextCode;

        await _expectCommittedLanguage(
          tester,
          harness,
          languageCode: currentCode,
          expectedWrites: expectedWrites,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        // Verify that Back dismissal remains available
        // at the current viewport.

        await _openLanguageSheet(tester);

        await _dismissLanguageSheet(tester);

        await _expectCommittedLanguage(
          tester,
          harness,
          languageCode: currentCode,
          expectedWrites: expectedWrites,
        );
      }

      tester.view.physicalSize = const Size(393, 850);

      await tester.pumpAndSettle();

      expect(tester.element(_settingsScreen()), same(settingsElement));

      await _expectCommittedLanguage(
        tester,
        harness,
        languageCode: 'vi',
        expectedWrites: 3,
      );
    });
  });

  // --------------------------------------------------
  // Appearance settings tests
  // --------------------------------------------------

  group('SettingsScreen appearance presentation', () {
    testWidgets('APT-01 - English Appearance presentation', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);
      await _ensureAppearanceVisible(tester);

      expect(_appearanceSection(), findsOneWidget);

      expect(
        find.descendant(
          of: _appearanceSection(),
          matching: find.text('Appearance'),
        ),
        findsOneWidget,
      );

      expect(
        find.descendant(of: _appearanceControl(), matching: find.text('Light')),
        findsOneWidget,
      );

      expect(
        find.descendant(of: _appearanceControl(), matching: find.text('Dark')),
        findsOneWidget,
      );

      expect(
        find.descendant(
          of: _appearanceControl(),
          matching: find.text('System'),
        ),
        findsOneWidget,
      );

      for (final mode in ThemeMode.values) {
        expect(_appearanceOption(mode), findsOneWidget);
      }

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.system,
        expectedWrites: 0,
      );
    });

    testWidgets('APT-02 - Vietnamese Appearance presentation', (tester) async {
      final harness = await createSettingsTestHarness(
        tester,
        locale: const Locale('vi'),
      );

      await _openSettings(tester);
      await _ensureAppearanceVisible(tester);

      expect(_settingsTitle('Cài đặt'), findsOneWidget);

      expect(
        find.descendant(
          of: _appearanceSection(),
          matching: find.text(harness.localizations.t('settings.appearance')),
        ),
        findsOneWidget,
      );

      for (final mode in ThemeMode.values) {
        final label = harness.localizations.t(_appearanceLabelKey(mode));

        expect(
          find.descendant(of: _appearanceControl(), matching: find.text(label)),
          findsOneWidget,
        );

        expect(_appearanceOption(mode), findsOneWidget);
      }

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.system,
        expectedWrites: 0,
      );
    });

    testWidgets('APT-03 - Native SegmentedButton configuration', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);
      await _ensureAppearanceVisible(tester);

      final control = tester.widget<SegmentedButton<ThemeMode>>(
        _appearanceControl(),
      );

      expect(control.segments.length, 3);

      expect(control.segments.map((segment) => segment.value).toList(), [
        ThemeMode.light,
        ThemeMode.dark,
        ThemeMode.system,
      ]);

      expect(control.direction, Axis.horizontal);
      expect(control.multiSelectionEnabled, isFalse);
      expect(control.emptySelectionAllowed, isFalse);
      expect(control.showSelectedIcon, isFalse);

      expect(
        control.style?.minimumSize?.resolve(<WidgetState>{})?.height,
        greaterThanOrEqualTo(48.0),
      );

      final lightRect = tester.getRect(_appearanceOption(ThemeMode.light));

      final darkRect = tester.getRect(_appearanceOption(ThemeMode.dark));

      final systemRect = tester.getRect(_appearanceOption(ThemeMode.system));

      expect(lightRect.center.dx, lessThan(darkRect.center.dx));

      expect(darkRect.center.dx, lessThan(systemRect.center.dx));

      expect(lightRect.center.dy, closeTo(darkRect.center.dy, 1.0));

      expect(darkRect.center.dy, closeTo(systemRect.center.dy, 1.0));

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.system,
        expectedWrites: 0,
      );
    });

    testWidgets('APT-04 - Selection reflects committed ThemeMode', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      for (final mode in const [
        ThemeMode.light,
        ThemeMode.dark,
        ThemeMode.system,
      ]) {
        await tester.runAsync(() async {
          await harness.settings.setThemeMode(mode);
        });

        await tester.pumpAndSettle();

        harness.repository.clearWriteHistory();

        await _openSettings(tester);

        await _expectCommittedAppearance(
          tester,
          harness,
          mode: mode,
          expectedWrites: 0,
        );

        final backButton = find.descendant(
          of: _settingsAppBar(),
          matching: find.byType(BackButton),
        );

        expect(backButton, findsOneWidget);

        await tester.tap(backButton);
        await tester.pumpAndSettle();

        expect(_settingsScreen(), findsNothing);

        expect(find.byType(ApplicationShell), findsOneWidget);

        expect(harness.repository.writeAttempts, isEmpty);

        expect(tester.takeException(), isNull);
      }
    });
  });

  group('SettingsScreen appearance mutation', () {
    testWidgets('APT-05 - Light mode selection', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.dark;

      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );

      await tester.pumpAndSettle();

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.system,
        expectedWrites: 0,
      );

      await _selectAppearanceOption(tester, ThemeMode.light);

      await _waitForAppearanceMutation(tester, harness, ThemeMode.light);

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.light,
        expectedWrites: 1,
      );

      expect(harness.repository.writeAttempts, [(_themeKey, 'light')]);

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(tester.takeException(), isNull);
    });

    testWidgets('APT-06 - Dark mode selection', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.light;

      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );

      await tester.pumpAndSettle();

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.system,
        expectedWrites: 0,
      );

      await _selectAppearanceOption(tester, ThemeMode.dark);

      await _waitForAppearanceMutation(tester, harness, ThemeMode.dark);

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.dark,
        expectedWrites: 1,
      );

      expect(harness.repository.writeAttempts, [(_themeKey, 'dark')]);

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(tester.takeException(), isNull);
    });

    testWidgets('APT-07 - System follows platform brightness', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      final dispatcher = tester.binding.platformDispatcher;

      dispatcher.platformBrightnessTestValue = Brightness.light;

      addTearDown(dispatcher.clearPlatformBrightnessTestValue);

      await tester.runAsync(() async {
        await harness.settings.setThemeMode(ThemeMode.dark);
      });

      await tester.pumpAndSettle();

      harness.repository.clearWriteHistory();

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.dark,
        expectedWrites: 0,
      );

      await _selectAppearanceOption(tester, ThemeMode.system);

      await _waitForAppearanceMutation(tester, harness, ThemeMode.system);

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.system,
        expectedWrites: 1,
      );

      // System appearance changes must not
      // mutate the committed preference.

      for (final brightness in const [
        Brightness.dark,
        Brightness.light,
        Brightness.dark,
      ]) {
        dispatcher.platformBrightnessTestValue = brightness;

        await tester.pumpAndSettle();

        await _expectCommittedAppearance(
          tester,
          harness,
          mode: ThemeMode.system,
          expectedWrites: 1,
        );

        expect(
          Theme.of(tester.element(_settingsScreen())).brightness,
          brightness,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));
      }

      expect(harness.repository.writeAttempts, [(_themeKey, 'system')]);

      expect(tester.takeException(), isNull);
    });

    testWidgets('APT-08 - Repeated appearance switching', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      const modes = [
        ThemeMode.light,
        ThemeMode.dark,
        ThemeMode.system,
        ThemeMode.dark,
        ThemeMode.light,
        ThemeMode.system,
      ];

      for (var index = 0; index < modes.length; index++) {
        final mode = modes[index];

        await _selectAppearanceOption(tester, mode);

        await _waitForAppearanceMutation(tester, harness, mode);

        await _expectCommittedAppearance(
          tester,
          harness,
          mode: mode,
          expectedWrites: index + 1,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(tester.state(shellFinder), same(shellState));
      }

      expect(harness.repository.writeAttempts, [
        for (final mode in modes) (_themeKey, mode.name),
      ]);

      expect(
        harness.repository.successfulWrites,
        harness.repository.writeAttempts,
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('APT-09 - Same-value selection does not write', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      for (final mode in ThemeMode.values) {
        await tester.runAsync(() async {
          await harness.settings.setThemeMode(mode);
        });

        await tester.pumpAndSettle();

        harness.repository.clearWriteHistory();

        await _selectAppearanceOption(tester, mode);

        await _expectCommittedAppearance(
          tester,
          harness,
          mode: mode,
          expectedWrites: 0,
        );

        expect(harness.repository.writeAttempts, isEmpty);

        expect(tester.element(_settingsScreen()), same(settingsElement));
      }

      expect(tester.takeException(), isNull);
    });

    testWidgets('APT-10 - Appearance mutation is commit-first', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.light;

      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );

      await tester.pumpAndSettle();

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      final control = harness.repository.blockNextWrite(_themeKey);

      try {
        await _selectAppearanceOption(tester, ThemeMode.dark);

        expect(control.hasStarted, isTrue);

        // ----------------------------------------
        // Persistence pending
        // ----------------------------------------

        expect(harness.repository.writeAttempts, [(_themeKey, 'dark')]);

        expect(harness.repository.successfulWrites, isEmpty);

        expect(harness.settings.themeMode, ThemeMode.system);

        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
          ThemeMode.system,
        );

        expect(
          tester
              .widget<SegmentedButton<ThemeMode>>(_appearanceControl())
              .selected,
          equals({ThemeMode.system}),
        );

        expect(
          Theme.of(tester.element(_settingsScreen())).brightness,
          Brightness.light,
        );

        _expectAppearanceControlDisabled(tester);

        await _expectStoredAppearance(tester, harness, ThemeMode.system);

        expect(tester.takeException(), isNull);
      } finally {
        control.release();
      }

      // ------------------------------------------
      // Persistence completed
      // ------------------------------------------

      await _waitForAppearanceMutation(tester, harness, ThemeMode.dark);

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.dark,
        expectedWrites: 1,
      );

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(tester.takeException(), isNull);
    });
  });

  group('SettingsScreen appearance resilience', () {
    testWidgets('APT-11 - Persistence failure preserves committed appearance', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      final dispatcher = tester.binding.platformDispatcher;

      dispatcher.platformBrightnessTestValue = Brightness.light;

      addTearDown(dispatcher.clearPlatformBrightnessTestValue);

      await tester.pumpAndSettle();

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      for (final locale in const [Locale('en'), Locale('vi')]) {
        await tester.runAsync(() async {
          await harness.localizations.setLocale(locale);
        });

        await tester.pumpAndSettle();

        harness.repository.clearWriteHistory();

        harness.repository.failNextWrite(_themeKey);

        await _selectAppearanceOption(tester, ThemeMode.dark);

        await _waitForAppearanceFailure(tester);

        await _expectFailedAppearanceMutation(
          tester,
          harness,
          originalMode: ThemeMode.system,
          attemptedMode: ThemeMode.dark,
          expectedErrorMessage: locale.languageCode == 'vi'
              ? 'Không thể cập nhật cài đặt. Vui lòng thử lại.'
              : 'Unable to update settings. Please try again.',
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        ScaffoldMessenger.of(tester.element(_settingsScreen()))
            .removeCurrentSnackBar();

        await tester.pumpAndSettle();

        expect(find.byType(SnackBar), findsNothing);
      }

      expect(tester.takeException(), isNull);
    });

    testWidgets('APT-12 - Retry succeeds after persistence failure', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      harness.repository.failNextWrite(_themeKey);

      await _selectAppearanceOption(tester, ThemeMode.dark);

      await _waitForAppearanceFailure(tester);

      await _expectFailedAppearanceMutation(
        tester,
        harness,
        originalMode: ThemeMode.system,
        attemptedMode: ThemeMode.dark,
        expectedErrorMessage: 'Unable to update settings. Please try again.',
      );

      ScaffoldMessenger.of(tester.element(_settingsScreen()))
          .removeCurrentSnackBar();

      await tester.pumpAndSettle();

      // Retry without recreating SettingsScreen
      // or the application runtime owners.

      await _selectAppearanceOption(tester, ThemeMode.dark);

      await _waitForAppearanceMutation(tester, harness, ThemeMode.dark);

      expect(harness.settings.themeMode, ThemeMode.dark);

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );

      expect(
        tester
            .widget<SegmentedButton<ThemeMode>>(_appearanceControl())
            .selected,
        equals({ThemeMode.dark}),
      );

      expect(
        Theme.of(tester.element(_settingsScreen())).brightness,
        Brightness.dark,
      );

      expect(harness.repository.writeAttempts, [
        (_themeKey, 'dark'),
        (_themeKey, 'dark'),
      ]);

      expect(harness.repository.successfulWrites, [(_themeKey, 'dark')]);

      await _expectStoredAppearance(tester, harness, ThemeMode.dark);

      _expectAppearanceControlEnabled(tester);

      expect(find.byType(SnackBar), findsNothing);

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(tester.takeException(), isNull);
    });

    testWidgets('APT-13 - Duplicate appearance interaction is prevented', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final callback = tester
          .widget<SegmentedButton<ThemeMode>>(_appearanceControl())
          .onSelectionChanged!;

      final writeControl = harness.repository.blockNextWrite(_themeKey);

      try {
        // Multiple callbacks before the next rebuild.
        callback({ThemeMode.dark});
        callback({ThemeMode.light});
        callback({ThemeMode.dark});

        await tester.pumpAndSettle();

        expect(writeControl.hasStarted, isTrue);

        _expectAppearanceControlDisabled(tester);

        expect(harness.repository.writeAttempts, [(_themeKey, 'dark')]);

        // Invoke the previously captured callback
        // while persistence is still pending.
        callback({ThemeMode.light});

        await tester.pumpAndSettle();

        // Attempt an actual interaction with the
        // disabled appearance control.
        await tester.tap(
          _appearanceOption(ThemeMode.light),
          warnIfMissed: false,
        );

        await tester.pumpAndSettle();

        expect(harness.repository.writeAttempts, [(_themeKey, 'dark')]);

        expect(harness.repository.successfulWrites, isEmpty);

        expect(harness.settings.themeMode, ThemeMode.system);

        expect(
          tester
              .widget<SegmentedButton<ThemeMode>>(_appearanceControl())
              .selected,
          equals({ThemeMode.system}),
        );

        await _expectStoredAppearance(tester, harness, ThemeMode.system);

        expect(tester.takeException(), isNull);
      } finally {
        writeControl.release();
      }

      await _waitForAppearanceMutation(tester, harness, ThemeMode.dark);

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.dark,
        expectedWrites: 1,
      );

      expect(harness.repository.writeAttempts, [(_themeKey, 'dark')]);

      expect(tester.takeException(), isNull);
    });

    testWidgets('APT-14 - Leaving Settings during pending mutation is safe', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      await _openSettings(tester);

      final originalSettingsElement = tester.element(_settingsScreen());

      final writeControl = harness.repository.blockNextWrite(_themeKey);

      try {
        await _selectAppearanceOption(tester, ThemeMode.dark);

        expect(writeControl.hasStarted, isTrue);

        _expectAppearanceControlDisabled(tester);

        final backButton = find.descendant(
          of: _settingsAppBar(),
          matching: find.byType(BackButton),
        );

        await tester.tap(backButton);
        await tester.pumpAndSettle();

        expect(_settingsScreen(), findsNothing);

        expect(originalSettingsElement.mounted, isFalse);

        expect(tester.state(shellFinder), same(shellState));

        expect(harness.settings.themeMode, ThemeMode.system);

        expect(tester.takeException(), isNull);
      } finally {
        writeControl.release();
      }

      await _waitForSettingsCondition(
        tester,
        description: 'Appearance commit after Settings disposal',
        condition: () =>
            harness.settings.themeMode == ThemeMode.dark &&
            harness.repository.successfulWriteCount(_themeKey) == 1,
      );

      expect(_settingsScreen(), findsNothing);

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );

      expect(Theme.of(tester.element(shellFinder)).brightness, Brightness.dark);

      expect(tester.state(shellFinder), same(shellState));

      await _expectStoredAppearance(tester, harness, ThemeMode.dark);

      expect(find.byType(SnackBar), findsNothing);

      expect(tester.takeException(), isNull);

      // Reopening Settings must display the
      // committed appearance on a new route.

      await _openSettings(tester);

      expect(
        tester.element(_settingsScreen()),
        isNot(same(originalSettingsElement)),
      );

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.dark,
        expectedWrites: 1,
      );
    });

    testWidgets('APT-15 - Appearance adapts to landscape viewports', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      const viewports = [Size(850, 393), Size(640, 240), Size(640, 160)];

      const modes = [ThemeMode.dark, ThemeMode.light, ThemeMode.system];

      for (var index = 0; index < viewports.length; index++) {
        tester.view.physicalSize = viewports[index];

        await tester.pumpAndSettle();

        await _ensureAppearanceVisible(tester);

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(
          tester
              .widget<SegmentedButton<ThemeMode>>(_appearanceControl())
              .direction,
          Axis.horizontal,
        );

        for (final mode in ThemeMode.values) {
          expect(_appearanceOption(mode), findsOneWidget);
        }

        final selectedMode = modes[index];

        await _selectAppearanceOption(tester, selectedMode);

        await _waitForAppearanceMutation(tester, harness, selectedMode);

        await _expectCommittedAppearance(
          tester,
          harness,
          mode: selectedMode,
          expectedWrites: index + 1,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(tester.takeException(), isNull);
      }

      // Return to the original portrait viewport.

      tester.view.physicalSize = const Size(393, 850);

      await tester.pumpAndSettle();

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.system,
        expectedWrites: 3,
      );

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(harness.repository.writeAttempts, [
        (_themeKey, 'dark'),
        (_themeKey, 'light'),
        (_themeKey, 'system'),
      ]);

      expect(tester.takeException(), isNull);
    });
  });

  // --------------------------------------------------
  // Landscape navigation position tests
  // --------------------------------------------------

  group('SettingsScreen navigation position presentation', () {
    testWidgets('NPT-01 - English navigation position presentation', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      await _ensureNavigationPositionVisible(tester);

      expect(
        find.descendant(
          of: _navigationPositionSection(),
          matching: find.text('Menu position in landscape'),
        ),
        findsOneWidget,
      );

      for (final position in LandscapeNavigationPosition.values) {
        expect(_navigationPositionOption(position), findsOneWidget);

        expect(_navigationPositionIcon(position), findsOneWidget);
      }

      expect(
        find.descendant(
          of: _navigationPositionSection(),
          matching: find.text('Left'),
        ),
        findsNothing,
      );

      expect(
        find.descendant(
          of: _navigationPositionSection(),
          matching: find.text('Right'),
        ),
        findsNothing,
      );

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.right,
        expectedWrites: 0,
      );
    });

    testWidgets('NPT-02 - Vietnamese navigation position presentation', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(
        tester,
        locale: const Locale('vi'),
      );

      await _openSettings(tester);

      await _ensureNavigationPositionVisible(tester);

      expect(_settingsTitle('Cài đặt'), findsOneWidget);

      expect(
        find.descendant(
          of: _navigationPositionSection(),
          matching: find.text('Vị trí menu khi xoay ngang'),
        ),
        findsOneWidget,
      );

      for (final position in LandscapeNavigationPosition.values) {
        expect(_navigationPositionOption(position), findsOneWidget);

        expect(_navigationPositionIcon(position), findsOneWidget);

        final labelKey = switch (position) {
          LandscapeNavigationPosition.left => 'settings.navigation_left',
          LandscapeNavigationPosition.right => 'settings.navigation_right',
        };

        expect(
          find.descendant(
            of: _navigationPositionSection(),
            matching: find.text(harness.localizations.t(labelKey)),
          ),
          findsNothing,
        );
      }

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.right,
        expectedWrites: 0,
      );
    });

    testWidgets('NPT-03 - Icon-only horizontal selector', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      await _ensureNavigationPositionVisible(tester);

      const left = LandscapeNavigationPosition.left;

      const right = LandscapeNavigationPosition.right;

      final leftOption = _navigationPositionOption(left);

      final rightOption = _navigationPositionOption(right);

      final leftRect = tester.getRect(leftOption);
      final rightRect = tester.getRect(rightOption);

      expect(leftRect.center.dx, lessThan(rightRect.center.dx));

      expect(leftRect.center.dy, closeTo(rightRect.center.dy, 1.0));

      expect(leftRect.width, greaterThanOrEqualTo(48.0));

      expect(leftRect.height, greaterThanOrEqualTo(48.0));

      expect(rightRect.width, greaterThanOrEqualTo(48.0));

      expect(rightRect.height, greaterThanOrEqualTo(48.0));

      for (final position in LandscapeNavigationPosition.values) {
        final option = _navigationPositionOption(position);

        final iconFinder = _navigationPositionIcon(position);

        final icon = tester.widget<Icon>(iconFinder);

        expect(icon.size, 48.0);

        final transformFinder = find.descendant(
          of: option,
          matching: find.byType(Transform),
        );

        final transforms = tester.widgetList<Transform>(transformFinder);

        final expectedScaleX = position == LandscapeNavigationPosition.left
            ? -1.0
            : 1.0;

        expect(
          transforms.any(
            (widget) =>
                widget.transform.entry(0, 0) == expectedScaleX &&
                widget.transform.entry(1, 1) == 1.0,
          ),
          isTrue,
        );

        final checker = find.descendant(
          of: option,
          matching: find.byIcon(
            position == right
                ? Icons.check_circle_outline
                : Icons.radio_button_unchecked,
          ),
        );

        expect(checker, findsOneWidget);

        expect(
          tester.getCenter(checker).dx,
          lessThan(tester.getCenter(iconFinder).dx),
        );
      }

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: right,
        expectedWrites: 0,
      );
    });

    testWidgets('NPT-04 - Selection reflects committed position', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      for (final position in LandscapeNavigationPosition.values) {
        await tester.runAsync(() async {
          await harness.settings.setLandscapeNavigationPosition(position);
        });

        await tester.pumpAndSettle();

        harness.repository.clearWriteHistory();

        await _openSettings(tester);

        await _expectCommittedNavigationPosition(
          tester,
          harness,
          position: position,
          expectedWrites: 0,
        );

        final backButton = find.descendant(
          of: _settingsAppBar(),
          matching: find.byType(BackButton),
        );

        expect(backButton, findsOneWidget);

        await tester.tap(backButton);
        await tester.pumpAndSettle();

        expect(_settingsScreen(), findsNothing);

        expect(find.byType(ApplicationShell), findsOneWidget);

        expect(harness.repository.writeAttempts, isEmpty);

        expect(tester.takeException(), isNull);
      }
    });
  });

  // --------------------------------------------------
  // Shared preference interaction tests
  // --------------------------------------------------

  group('SettingsScreen shared interactions', () {
    testWidgets('SIT-01 - Appearance pending blocks other preferences', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      _expectAllPreferencesEnabled(tester);

      final languageCallback = tester.widget<ListTile>(_languageTile()).onTap!;

      final navigationCallback = tester
          .widget<InkWell>(
            _navigationPositionOption(LandscapeNavigationPosition.left),
          )
          .onTap!;

      final writeControl = harness.repository.blockNextWrite(_themeKey);

      try {
        await _selectAppearanceOption(tester, ThemeMode.dark);

        expect(writeControl.hasStarted, isTrue);

        _expectAllPreferencesDisabled(tester);

        // Attempt previously captured callbacks.

        languageCallback();
        navigationCallback();

        await tester.pumpAndSettle();

        // Attempt actual disabled UI interactions.

        await tester.tap(_languageTile(), warnIfMissed: false);

        await tester.tap(
          _navigationPositionOption(LandscapeNavigationPosition.left),
          warnIfMissed: false,
        );

        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsNothing);

        expect(harness.repository.writeAttempts, [(_themeKey, 'dark')]);

        expect(harness.repository.successfulWrites, isEmpty);

        await _expectCombinedPreferenceState(
          tester,
          harness,
          themeMode: ThemeMode.system,
          locale: const Locale('en'),
          position: LandscapeNavigationPosition.right,
        );

        _expectAllPreferencesDisabled(tester);
      } finally {
        writeControl.release();
      }

      await _waitForAppearanceMutation(tester, harness, ThemeMode.dark);

      _expectAllPreferencesEnabled(tester);

      await _expectCombinedPreferenceState(
        tester,
        harness,
        themeMode: ThemeMode.dark,
        locale: const Locale('en'),
        position: LandscapeNavigationPosition.right,
      );

      expect(harness.repository.successfulWrites, [(_themeKey, 'dark')]);
    });

    testWidgets(
      'SIT-02 - Language sheet and mutation block other preferences',
      (tester) async {
        final harness = await createSettingsTestHarness(tester);

        await _openSettings(tester);

        _expectAllPreferencesEnabled(tester);

        final appearanceCallback = tester
            .widget<SegmentedButton<ThemeMode>>(_appearanceControl())
            .onSelectionChanged!;

        final navigationCallback = tester
            .widget<InkWell>(
              _navigationPositionOption(LandscapeNavigationPosition.left),
            )
            .onTap!;

        // ------------------------------------------
        // Language selection pending
        // ------------------------------------------

        await _openLanguageSheet(tester);

        appearanceCallback({ThemeMode.dark});
        navigationCallback();

        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsOneWidget);

        expect(harness.repository.writeAttempts, isEmpty);

        // Cancellation must release the shared guard.

        await _dismissLanguageSheet(tester);

        _expectAllPreferencesEnabled(tester);

        expect(harness.repository.writeAttempts, isEmpty);

        // ------------------------------------------
        // Language persistence pending
        // ------------------------------------------

        final writeControl = harness.repository.blockNextWrite(
          SettingsMetadataKeys.language,
        );

        try {
          await _openLanguageSheet(tester);

          await _selectLanguageOption(tester, _vietnameseFlag);

          expect(writeControl.hasStarted, isTrue);

          expect(find.byType(BottomSheet), findsNothing);

          _expectAllPreferencesDisabled(tester);

          appearanceCallback({ThemeMode.dark});
          navigationCallback();

          await tester.pumpAndSettle();

          expect(harness.repository.writeAttempts, [
            (SettingsMetadataKeys.language, 'vi'),
          ]);

          expect(harness.repository.successfulWrites, isEmpty);

          await _expectCombinedPreferenceState(
            tester,
            harness,
            themeMode: ThemeMode.system,
            locale: const Locale('en'),
            position: LandscapeNavigationPosition.right,
          );

          _expectAllPreferencesDisabled(tester);
        } finally {
          writeControl.release();
        }

        await _waitForSettingsCondition(
          tester,
          description: 'Shared language interaction completed',
          condition: () =>
              harness.localizations.locale == const Locale('vi') &&
              tester.widget<ListTile>(_languageTile()).onTap != null,
        );

        _expectAllPreferencesEnabled(tester);

        await _expectCombinedPreferenceState(
          tester,
          harness,
          themeMode: ThemeMode.system,
          locale: const Locale('vi'),
          position: LandscapeNavigationPosition.right,
        );

        expect(harness.repository.successfulWrites, [
          (SettingsMetadataKeys.language, 'vi'),
        ]);
      },
    );

    testWidgets('SIT-03 - Navigation pending blocks other preferences', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      _expectAllPreferencesEnabled(tester);

      final appearanceCallback = tester
          .widget<SegmentedButton<ThemeMode>>(_appearanceControl())
          .onSelectionChanged!;

      final languageCallback = tester.widget<ListTile>(_languageTile()).onTap!;

      final writeControl = harness.repository.blockNextWrite(_navigationKey);

      try {
        await _selectNavigationPosition(
          tester,
          LandscapeNavigationPosition.left,
        );

        expect(writeControl.hasStarted, isTrue);

        _expectAllPreferencesDisabled(tester);

        appearanceCallback({ThemeMode.dark});
        languageCallback();

        await tester.pumpAndSettle();

        await tester.tap(
          _appearanceOption(ThemeMode.dark),
          warnIfMissed: false,
        );

        await tester.tap(_languageTile(), warnIfMissed: false);

        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsNothing);

        expect(harness.repository.writeAttempts, [(_navigationKey, 'left')]);

        expect(harness.repository.successfulWrites, isEmpty);

        await _expectCombinedPreferenceState(
          tester,
          harness,
          themeMode: ThemeMode.system,
          locale: const Locale('en'),
          position: LandscapeNavigationPosition.right,
        );

        _expectAllPreferencesDisabled(tester);
      } finally {
        writeControl.release();
      }

      await _waitForNavigationPositionMutation(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      _expectAllPreferencesEnabled(tester);

      await _expectCombinedPreferenceState(
        tester,
        harness,
        themeMode: ThemeMode.system,
        locale: const Locale('en'),
        position: LandscapeNavigationPosition.left,
      );

      expect(harness.repository.successfulWrites, [(_navigationKey, 'left')]);
    });

    testWidgets('SIT-04 - Failure releases all preference controls', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      // ------------------------------------------
      // Appearance failure
      // ------------------------------------------

      harness.repository.failNextWrite(_themeKey);

      await _selectAppearanceOption(tester, ThemeMode.dark);

      await _waitForAppearanceFailure(tester);

      _expectAllPreferencesEnabled(tester);

      ScaffoldMessenger.of(settingsElement).removeCurrentSnackBar();

      await tester.pumpAndSettle();

      // ------------------------------------------
      // Language failure
      // ------------------------------------------

      harness.repository.failNextWrite(SettingsMetadataKeys.language);

      await _openLanguageSheet(tester);

      await _selectLanguageOption(tester, _vietnameseFlag);

      await _waitForSettingsCondition(
        tester,
        description: 'Shared language failure recovery',
        condition: () =>
            find.byType(SnackBar).evaluate().length == 1 &&
            tester.widget<ListTile>(_languageTile()).onTap != null,
      );

      _expectAllPreferencesEnabled(tester);

      ScaffoldMessenger.of(settingsElement).removeCurrentSnackBar();

      await tester.pumpAndSettle();

      // ------------------------------------------
      // Navigation position failure
      // ------------------------------------------

      harness.repository.failNextWrite(_navigationKey);

      await _selectNavigationPosition(tester, LandscapeNavigationPosition.left);

      await _waitForNavigationPositionFailure(tester);

      _expectAllPreferencesEnabled(tester);

      ScaffoldMessenger.of(settingsElement).removeCurrentSnackBar();

      await tester.pumpAndSettle();

      expect(harness.repository.writeAttempts, [
        (_themeKey, 'dark'),
        (SettingsMetadataKeys.language, 'vi'),
        (_navigationKey, 'left'),
      ]);

      expect(harness.repository.successfulWrites, isEmpty);

      await _expectCombinedPreferenceState(
        tester,
        harness,
        themeMode: ThemeMode.system,
        locale: const Locale('en'),
        position: LandscapeNavigationPosition.right,
      );

      // A different preference must remain usable
      // after the previous preference has failed.

      await _selectAppearanceOption(tester, ThemeMode.dark);

      await _waitForAppearanceMutation(tester, harness, ThemeMode.dark);

      _expectAllPreferencesEnabled(tester);

      await _expectCombinedPreferenceState(
        tester,
        harness,
        themeMode: ThemeMode.dark,
        locale: const Locale('en'),
        position: LandscapeNavigationPosition.right,
      );

      expect(harness.repository.writeAttempts, [
        (_themeKey, 'dark'),
        (SettingsMetadataKeys.language, 'vi'),
        (_navigationKey, 'left'),
        (_themeKey, 'dark'),
      ]);

      expect(harness.repository.successfulWrites, [(_themeKey, 'dark')]);

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('SettingsScreen combined preferences', () {
    testWidgets('SIT-05 - Combined mutations preserve runtime identity', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      // ------------------------------------------
      // Appearance: System -> Dark
      // ------------------------------------------

      await _selectAppearanceOption(tester, ThemeMode.dark);

      await _waitForAppearanceMutation(tester, harness, ThemeMode.dark);

      await _expectCombinedPreferenceState(
        tester,
        harness,
        themeMode: ThemeMode.dark,
        locale: const Locale('en'),
        position: LandscapeNavigationPosition.right,
      );

      // ------------------------------------------
      // Language: English -> Vietnamese
      // ------------------------------------------

      await _openLanguageSheet(tester);

      await _selectLanguageOption(tester, _vietnameseFlag);

      await _waitForSettingsCondition(
        tester,
        description: 'Combined language mutation',
        condition: () =>
            harness.localizations.locale == const Locale('vi') &&
            tester.widget<ListTile>(_languageTile()).onTap != null,
      );

      await _expectCombinedPreferenceState(
        tester,
        harness,
        themeMode: ThemeMode.dark,
        locale: const Locale('vi'),
        position: LandscapeNavigationPosition.right,
      );

      // ------------------------------------------
      // Navigation position: Right -> Left
      // ------------------------------------------

      await _selectNavigationPosition(tester, LandscapeNavigationPosition.left);

      await _waitForNavigationPositionMutation(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      await _expectCombinedPreferenceState(
        tester,
        harness,
        themeMode: ThemeMode.dark,
        locale: const Locale('vi'),
        position: LandscapeNavigationPosition.left,
      );

      _expectAllPreferencesEnabled(tester);

      await _expectCommittedAppearance(
        tester,
        harness,
        mode: ThemeMode.dark,
        expectedWrites: 1,
      );

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.left,
        expectedWrites: 1,
      );

      expect(_settingsTitle('Cài đặt'), findsOneWidget);

      expect(
        find.descendant(
          of: _languageTile(),
          matching: find.text(_vietnameseFlag),
        ),
        findsOneWidget,
      );

      expect(harness.repository.writeAttempts, [
        (_themeKey, 'dark'),
        (SettingsMetadataKeys.language, 'vi'),
        (_navigationKey, 'left'),
      ]);

      expect(
        harness.repository.successfulWrites,
        harness.repository.writeAttempts,
      );

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(tester.state(shellFinder), same(shellState));

      await _closeSettingsForNavigationVerification(tester);

      tester.view.physicalSize = const Size(850, 393);

      await tester.pumpAndSettle();

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expect(Theme.of(tester.element(shellFinder)).brightness, Brightness.dark);

      expect(tester.state(shellFinder), same(shellState));

      expect(harness.repository.writeAttempts.length, 3);

      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'SIT-06 - Combined adaptive layout and orientation continuity',
      (tester) async {
        final harness = await createSettingsTestHarness(tester);

        final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

        final shellState = tester.state(shellFinder);

        await _openSettings(tester);

        final settingsElement = tester.element(_settingsScreen());

        // ------------------------------------------
        // Standard landscape: Appearance mutation
        // ------------------------------------------

        tester.view.physicalSize = const Size(850, 393);

        await tester.pumpAndSettle();

        await _selectAppearanceOption(tester, ThemeMode.dark);

        await _waitForAppearanceMutation(tester, harness, ThemeMode.dark);

        await _expectCombinedPreferenceState(
          tester,
          harness,
          themeMode: ThemeMode.dark,
          locale: const Locale('en'),
          position: LandscapeNavigationPosition.right,
        );

        // ------------------------------------------
        // Compact landscape: Language mutation
        // ------------------------------------------

        tester.view.physicalSize = const Size(640, 240);

        await tester.pumpAndSettle();

        final settingsList = find.descendant(
          of: _settingsScreen(),
          matching: find.byType(ListView),
        );

        await tester.scrollUntilVisible(
          _languageTile(),
          100,
          scrollable: find.descendant(
            of: settingsList,
            matching: find.byType(Scrollable),
          ),
        );

        await tester.pumpAndSettle();

        await _openLanguageSheet(tester);

        await _selectLanguageOption(tester, _vietnameseFlag);

        await _waitForSettingsCondition(
          tester,
          description: 'Compact landscape language mutation',
          condition: () =>
              harness.localizations.locale == const Locale('vi') &&
              _languageTile().evaluate().length == 1 &&
              tester.widget<ListTile>(_languageTile()).onTap != null,
        );

        await _expectCombinedPreferenceState(
          tester,
          harness,
          themeMode: ThemeMode.dark,
          locale: const Locale('vi'),
          position: LandscapeNavigationPosition.right,
        );

        // ------------------------------------------
        // Extreme landscape: Navigation mutation
        // ------------------------------------------

        tester.view.physicalSize = const Size(640, 160);

        await tester.pumpAndSettle();

        await _selectNavigationPosition(
          tester,
          LandscapeNavigationPosition.left,
        );

        await _waitForNavigationPositionMutation(
          tester,
          harness,
          LandscapeNavigationPosition.left,
        );

        await _expectCombinedPreferenceState(
          tester,
          harness,
          themeMode: ThemeMode.dark,
          locale: const Locale('vi'),
          position: LandscapeNavigationPosition.left,
        );

        _expectActualNavigationRailPosition(
          tester,
          LandscapeNavigationPosition.left,
          skipOffstage: false,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        // ------------------------------------------
        // Portrait: All preferences remain committed
        // ------------------------------------------

        tester.view.physicalSize = const Size(393, 850);

        await tester.pumpAndSettle();

        await _ensureAppearanceVisible(tester);

        _expectAllPreferencesEnabled(tester);

        await _expectCommittedAppearance(
          tester,
          harness,
          mode: ThemeMode.dark,
          expectedWrites: 1,
        );

        await _expectCommittedNavigationPosition(
          tester,
          harness,
          position: LandscapeNavigationPosition.left,
          expectedWrites: 1,
        );

        expect(_settingsTitle('Cài đặt'), findsOneWidget);

        expect(
          find.descendant(
            of: _languageTile(),
            matching: find.text(_vietnameseFlag),
          ),
          findsOneWidget,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        await _closeSettingsForNavigationVerification(tester);

        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.byType(NavigationRail), findsNothing);

        // ------------------------------------------
        // Final landscape verification
        // ------------------------------------------

        tester.view.physicalSize = const Size(850, 393);

        await tester.pumpAndSettle();

        _expectActualNavigationRailPosition(
          tester,
          LandscapeNavigationPosition.left,
        );

        expect(
          Theme.of(tester.element(shellFinder)).brightness,
          Brightness.dark,
        );

        expect(tester.state(shellFinder), same(shellState));

        expect(harness.repository.writeAttempts, [
          (_themeKey, 'dark'),
          (SettingsMetadataKeys.language, 'vi'),
          (_navigationKey, 'left'),
        ]);

        expect(
          harness.repository.successfulWrites,
          harness.repository.writeAttempts,
        );

        expect(tester.takeException(), isNull);
      },
    );
  });

  group('SettingsScreen navigation position mutation', () {
    testWidgets('NPT-05 - Select Left and verify actual rail', (tester) async {
      final harness = await createSettingsTestHarness(
        tester,
        viewport: const Size(850, 393),
      );

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.right,
      );

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      await _selectNavigationPosition(tester, LandscapeNavigationPosition.left);

      await _waitForNavigationPositionMutation(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.left,
        expectedWrites: 1,
      );

      expect(tester.element(_settingsScreen()), same(settingsElement));

      expect(harness.repository.writeAttempts, [(_navigationKey, 'left')]);

      await _closeSettingsForNavigationVerification(tester);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expect(tester.state(shellFinder), same(shellState));

      expect(tester.takeException(), isNull);
    });

    testWidgets('NPT-06 - Select Right and verify actual rail', (tester) async {
      final harness = await createSettingsTestHarness(
        tester,
        viewport: const Size(850, 393),
      );

      await tester.runAsync(() async {
        await harness.settings.setLandscapeNavigationPosition(
          LandscapeNavigationPosition.left,
        );
      });

      await tester.pumpAndSettle();

      harness.repository.clearWriteHistory();

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      await _openSettings(tester);

      await _selectNavigationPosition(
        tester,
        LandscapeNavigationPosition.right,
      );

      await _waitForNavigationPositionMutation(
        tester,
        harness,
        LandscapeNavigationPosition.right,
      );

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.right,
        expectedWrites: 1,
      );

      expect(harness.repository.writeAttempts, [(_navigationKey, 'right')]);

      await _closeSettingsForNavigationVerification(tester);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.right,
      );

      expect(tester.state(shellFinder), same(shellState));

      expect(tester.takeException(), isNull);
    });

    testWidgets('NPT-07 - Portrait preference applied in landscape', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      expect(find.byType(NavigationBar), findsOneWidget);

      expect(find.byType(NavigationRail), findsNothing);

      await _openSettings(tester);

      await _selectNavigationPosition(tester, LandscapeNavigationPosition.left);

      await _waitForNavigationPositionMutation(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.left,
        expectedWrites: 1,
      );

      await _closeSettingsForNavigationVerification(tester);

      // Portrait navigation remains unchanged.

      expect(find.byType(NavigationBar), findsOneWidget);

      expect(find.byType(NavigationRail), findsNothing);

      tester.view.physicalSize = const Size(850, 393);

      await tester.pumpAndSettle();

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expect(tester.state(shellFinder), same(shellState));

      // Return to portrait.

      tester.view.physicalSize = const Size(393, 850);

      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsOneWidget);

      expect(find.byType(NavigationRail), findsNothing);

      // Rotate again. The committed preference
      // must remain effective without new writes.

      tester.view.physicalSize = const Size(850, 393);

      await tester.pumpAndSettle();

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expect(harness.repository.writeAttempts, [(_navigationKey, 'left')]);

      expect(
        harness.repository.successfulWrites,
        harness.repository.writeAttempts,
      );

      await _expectStoredNavigationPosition(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      expect(tester.state(shellFinder), same(shellState));

      expect(tester.takeException(), isNull);
    });

    testWidgets('NPT-08 - Repeated position switching', (tester) async {
      final harness = await createSettingsTestHarness(
        tester,
        viewport: const Size(850, 393),
      );

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      const positions = [
        LandscapeNavigationPosition.left,
        LandscapeNavigationPosition.right,
        LandscapeNavigationPosition.left,
        LandscapeNavigationPosition.right,
      ];

      for (var index = 0; index < positions.length; index++) {
        final position = positions[index];

        await _openSettings(tester);

        final settingsElement = tester.element(_settingsScreen());

        await _selectNavigationPosition(tester, position);

        await _waitForNavigationPositionMutation(tester, harness, position);

        await _expectCommittedNavigationPosition(
          tester,
          harness,
          position: position,
          expectedWrites: index + 1,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        await _closeSettingsForNavigationVerification(tester);

        _expectActualNavigationRailPosition(tester, position);

        expect(tester.state(shellFinder), same(shellState));
      }

      expect(harness.repository.writeAttempts, [
        for (final position in positions) (_navigationKey, position.name),
      ]);

      expect(
        harness.repository.successfulWrites,
        harness.repository.writeAttempts,
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('NPT-09 - Same-value selection does not write', (tester) async {
      final harness = await createSettingsTestHarness(
        tester,
        viewport: const Size(850, 393),
      );

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      for (final position in LandscapeNavigationPosition.values) {
        await tester.runAsync(() async {
          await harness.settings.setLandscapeNavigationPosition(position);
        });

        await tester.pumpAndSettle();

        harness.repository.clearWriteHistory();

        await _selectNavigationPosition(tester, position);

        await _expectCommittedNavigationPosition(
          tester,
          harness,
          position: position,
          expectedWrites: 0,
        );

        expect(harness.repository.writeAttempts, isEmpty);

        expect(tester.element(_settingsScreen()), same(settingsElement));
      }

      await _closeSettingsForNavigationVerification(tester);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.right,
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('NPT-10 - Navigation position mutation is commit-first', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(
        tester,
        viewport: const Size(850, 393),
      );

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.right,
      );

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      final writeControl = harness.repository.blockNextWrite(_navigationKey);

      try {
        await _selectNavigationPosition(
          tester,
          LandscapeNavigationPosition.left,
        );

        expect(writeControl.hasStarted, isTrue);

        expect(harness.repository.writeAttempts, [(_navigationKey, 'left')]);

        expect(harness.repository.successfulWrites, isEmpty);

        expect(
          harness.settings.landscapeNavigationPosition,
          LandscapeNavigationPosition.right,
        );

        expect(
          find.descendant(
            of: _navigationPositionOption(LandscapeNavigationPosition.right),
            matching: find.byIcon(Icons.check_circle_outline),
          ),
          findsOneWidget,
        );

        expect(
          find.descendant(
            of: _navigationPositionOption(LandscapeNavigationPosition.left),
            matching: find.byIcon(Icons.radio_button_unchecked),
          ),
          findsOneWidget,
        );

        _expectNavigationPositionDisabled(tester);

        await _expectStoredNavigationPosition(
          tester,
          harness,
          LandscapeNavigationPosition.right,
        );

        _expectActualNavigationRailPosition(
          tester,
          LandscapeNavigationPosition.right,
          skipOffstage: false,
        );

        expect(tester.takeException(), isNull);
      } finally {
        writeControl.release();
      }

      await _waitForNavigationPositionMutation(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.left,
        expectedWrites: 1,
      );

      expect(tester.element(_settingsScreen()), same(settingsElement));

      await _closeSettingsForNavigationVerification(tester);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expect(tester.state(shellFinder), same(shellState));

      expect(tester.takeException(), isNull);
    });
  });

  group('SettingsScreen navigation position resilience', () {
    testWidgets('NPT-11 - Persistence failure preserves committed position', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(
        tester,
        viewport: const Size(850, 393),
      );

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      for (final locale in const [Locale('en'), Locale('vi')]) {
        await tester.runAsync(() async {
          await harness.localizations.setLocale(locale);
        });

        await tester.pumpAndSettle();

        harness.repository.clearWriteHistory();

        harness.repository.failNextWrite(_navigationKey);

        await _selectNavigationPosition(
          tester,
          LandscapeNavigationPosition.left,
        );

        await _waitForNavigationPositionFailure(tester);

        await _expectFailedNavigationPositionMutation(
          tester,
          harness,
          originalPosition: LandscapeNavigationPosition.right,
          attemptedPosition: LandscapeNavigationPosition.left,
          expectedErrorMessage: locale.languageCode == 'vi'
              ? 'Không thể cập nhật cài đặt. Vui lòng thử lại.'
              : 'Unable to update settings. Please try again.',
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(tester.state(shellFinder), same(shellState));

        ScaffoldMessenger.of(tester.element(_settingsScreen()))
            .removeCurrentSnackBar();

        await tester.pumpAndSettle();

        expect(find.byType(SnackBar), findsNothing);
      }

      await _closeSettingsForNavigationVerification(tester);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.right,
      );

      expect(tester.state(shellFinder), same(shellState));

      expect(tester.takeException(), isNull);
    });

    testWidgets('NPT-12 - Retry succeeds after persistence failure', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(
        tester,
        viewport: const Size(850, 393),
      );

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      harness.repository.failNextWrite(_navigationKey);

      await _selectNavigationPosition(tester, LandscapeNavigationPosition.left);

      await _waitForNavigationPositionFailure(tester);

      await _expectFailedNavigationPositionMutation(
        tester,
        harness,
        originalPosition: LandscapeNavigationPosition.right,
        attemptedPosition: LandscapeNavigationPosition.left,
        expectedErrorMessage: 'Unable to update settings. Please try again.',
      );

      ScaffoldMessenger.of(tester.element(_settingsScreen()))
          .removeCurrentSnackBar();

      await tester.pumpAndSettle();

      // Retry without recreating the route
      // or application runtime owners.

      await _selectNavigationPosition(tester, LandscapeNavigationPosition.left);

      await _waitForNavigationPositionMutation(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      expect(
        harness.settings.landscapeNavigationPosition,
        LandscapeNavigationPosition.left,
      );

      expect(
        find.descendant(
          of: _navigationPositionOption(LandscapeNavigationPosition.left),
          matching: find.byIcon(Icons.check_circle_outline),
        ),
        findsOneWidget,
      );

      expect(
        find.descendant(
          of: _navigationPositionOption(LandscapeNavigationPosition.right),
          matching: find.byIcon(Icons.radio_button_unchecked),
        ),
        findsOneWidget,
      );

      expect(harness.repository.writeAttempts, [
        (_navigationKey, 'left'),
        (_navigationKey, 'left'),
      ]);

      expect(harness.repository.successfulWrites, [(_navigationKey, 'left')]);

      await _expectStoredNavigationPosition(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      _expectNavigationPositionEnabled(tester);

      expect(find.byType(SnackBar), findsNothing);

      expect(tester.element(_settingsScreen()), same(settingsElement));

      await _closeSettingsForNavigationVerification(tester);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expect(tester.state(shellFinder), same(shellState));

      expect(tester.takeException(), isNull);
    });

    testWidgets('NPT-13 - Duplicate navigation interaction is prevented', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(
        tester,
        viewport: const Size(850, 393),
      );

      await _openSettings(tester);

      await _ensureNavigationPositionVisible(tester);

      final leftCallback = tester
          .widget<InkWell>(
            _navigationPositionOption(LandscapeNavigationPosition.left),
          )
          .onTap!;

      final rightCallback = tester
          .widget<InkWell>(
            _navigationPositionOption(LandscapeNavigationPosition.right),
          )
          .onTap!;

      final writeControl = harness.repository.blockNextWrite(_navigationKey);

      try {
        // Multiple callbacks before the next rebuild.

        leftCallback();
        leftCallback();
        rightCallback();

        await tester.pumpAndSettle();

        expect(writeControl.hasStarted, isTrue);

        _expectNavigationPositionDisabled(tester);

        expect(harness.repository.writeAttempts, [(_navigationKey, 'left')]);

        // Previously captured callbacks must not
        // start another interaction while busy.

        leftCallback();
        rightCallback();

        await tester.pumpAndSettle();

        // Attempt an actual interaction with
        // the disabled navigation option.

        await tester.tap(
          _navigationPositionOption(LandscapeNavigationPosition.left),
          warnIfMissed: false,
        );

        await tester.pumpAndSettle();

        expect(harness.repository.writeAttempts, [(_navigationKey, 'left')]);

        expect(harness.repository.successfulWrites, isEmpty);

        expect(
          harness.settings.landscapeNavigationPosition,
          LandscapeNavigationPosition.right,
        );

        expect(
          find.descendant(
            of: _navigationPositionOption(LandscapeNavigationPosition.right),
            matching: find.byIcon(Icons.check_circle_outline),
          ),
          findsOneWidget,
        );

        await _expectStoredNavigationPosition(
          tester,
          harness,
          LandscapeNavigationPosition.right,
        );

        _expectActualNavigationRailPosition(
          tester,
          LandscapeNavigationPosition.right,
          skipOffstage: false,
        );

        expect(tester.takeException(), isNull);
      } finally {
        writeControl.release();
      }

      await _waitForNavigationPositionMutation(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.left,
        expectedWrites: 1,
      );

      expect(harness.repository.writeAttempts, [(_navigationKey, 'left')]);

      await _closeSettingsForNavigationVerification(tester);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('NPT-14 - Leaving Settings during pending mutation is safe', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(
        tester,
        viewport: const Size(850, 393),
      );

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      await _openSettings(tester);

      final originalSettingsElement = tester.element(_settingsScreen());

      final writeControl = harness.repository.blockNextWrite(_navigationKey);

      try {
        await _selectNavigationPosition(
          tester,
          LandscapeNavigationPosition.left,
        );

        expect(writeControl.hasStarted, isTrue);

        _expectNavigationPositionDisabled(tester);

        await _closeSettingsForNavigationVerification(tester);

        expect(originalSettingsElement.mounted, isFalse);

        expect(tester.state(shellFinder), same(shellState));

        expect(
          harness.settings.landscapeNavigationPosition,
          LandscapeNavigationPosition.right,
        );

        _expectActualNavigationRailPosition(
          tester,
          LandscapeNavigationPosition.right,
        );

        await _expectStoredNavigationPosition(
          tester,
          harness,
          LandscapeNavigationPosition.right,
        );

        expect(tester.takeException(), isNull);
      } finally {
        writeControl.release();
      }

      await _waitForSettingsCondition(
        tester,
        description: 'Navigation position commit after Settings disposal',
        condition: () =>
            harness.settings.landscapeNavigationPosition ==
                LandscapeNavigationPosition.left &&
            harness.repository.successfulWriteCount(_navigationKey) == 1,
      );

      expect(_settingsScreen(), findsNothing);

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expect(tester.state(shellFinder), same(shellState));

      expect(harness.repository.writeAttempts, [(_navigationKey, 'left')]);

      await _expectStoredNavigationPosition(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      expect(find.byType(SnackBar), findsNothing);

      expect(tester.takeException(), isNull);

      // Reopen Settings on a new route.

      await _openSettings(tester);

      expect(
        tester.element(_settingsScreen()),
        isNot(same(originalSettingsElement)),
      );

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.left,
        expectedWrites: 1,
      );
    });

    testWidgets('NPT-15 - Navigation position adapts to landscape viewports', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);

      final shellFinder = find.byType(ApplicationShell, skipOffstage: false);

      final shellState = tester.state(shellFinder);

      await _openSettings(tester);

      final settingsElement = tester.element(_settingsScreen());

      const viewports = [Size(850, 393), Size(640, 240), Size(640, 160)];

      const positions = [
        LandscapeNavigationPosition.left,
        LandscapeNavigationPosition.right,
        LandscapeNavigationPosition.left,
      ];

      for (var index = 0; index < viewports.length; index++) {
        tester.view.physicalSize = viewports[index];

        await tester.pumpAndSettle();

        await _ensureNavigationPositionVisible(tester);

        expect(tester.element(_settingsScreen()), same(settingsElement));

        for (final position in LandscapeNavigationPosition.values) {
          expect(_navigationPositionOption(position), findsOneWidget);

          expect(_navigationPositionIcon(position), findsOneWidget);
        }

        final leftRect = tester.getRect(
          _navigationPositionOption(LandscapeNavigationPosition.left),
        );

        final rightRect = tester.getRect(
          _navigationPositionOption(LandscapeNavigationPosition.right),
        );

        expect(leftRect.center.dx, lessThan(rightRect.center.dx));

        expect(leftRect.center.dy, closeTo(rightRect.center.dy, 1.0));

        final selectedPosition = positions[index];

        await _selectNavigationPosition(tester, selectedPosition);

        await _waitForNavigationPositionMutation(
          tester,
          harness,
          selectedPosition,
        );

        await _expectCommittedNavigationPosition(
          tester,
          harness,
          position: selectedPosition,
          expectedWrites: index + 1,
        );

        _expectActualNavigationRailPosition(
          tester,
          selectedPosition,
          skipOffstage: false,
        );

        expect(tester.element(_settingsScreen()), same(settingsElement));

        expect(tester.state(shellFinder), same(shellState));

        expect(tester.takeException(), isNull);
      }

      // Return to portrait without recreating
      // the Settings route.

      tester.view.physicalSize = const Size(393, 850);

      await tester.pumpAndSettle();

      await _expectCommittedNavigationPosition(
        tester,
        harness,
        position: LandscapeNavigationPosition.left,
        expectedWrites: 3,
      );

      expect(tester.element(_settingsScreen()), same(settingsElement));

      await _closeSettingsForNavigationVerification(tester);

      expect(find.byType(NavigationBar), findsOneWidget);

      expect(find.byType(NavigationRail), findsNothing);

      // Verify actual geometry after returning
      // to a visible landscape ApplicationShell.

      tester.view.physicalSize = const Size(850, 393);

      await tester.pumpAndSettle();

      _expectActualNavigationRailPosition(
        tester,
        LandscapeNavigationPosition.left,
      );

      expect(harness.repository.writeAttempts, [
        (_navigationKey, 'left'),
        (_navigationKey, 'right'),
        (_navigationKey, 'left'),
      ]);

      expect(
        harness.repository.successfulWrites,
        harness.repository.writeAttempts,
      );

      await _expectStoredNavigationPosition(
        tester,
        harness,
        LandscapeNavigationPosition.left,
      );

      expect(tester.state(shellFinder), same(shellState));

      expect(tester.takeException(), isNull);
    });
  });

  group('SettingsScreen default currency', () {
    for (final locale in const [Locale('en'), Locale('vi')]) {
      testWidgets(
        'DCT-01-${locale.languageCode} - localized presentation and prefill',
        (tester) async {
          final harness = await createSettingsTestHarness(
            tester,
            locale: locale,
          );
          final vi = locale.languageCode == 'vi';
          final value = vi ? 'VND' : 'USD';
          final title = vi ? 'Tiền tệ mặc định' : 'Default currency';
          await _openSettings(tester);
          await _showCurrency(tester);
          expect(
            find.descendant(of: _currencyTile(), matching: find.text(title)),
            findsOneWidget,
          );
          expect(
            tester.getSize(_currencyTile()).height,
            greaterThanOrEqualTo(48),
          );
          await _openCurrency(tester);
          expect(
            find.descendant(of: _currencyDialog(), matching: find.text(title)),
            findsOneWidget,
          );
          expect(_currencyDraft(tester), value);
          expect(_currencyCanSave(tester), isFalse);
          expect(
            find.descendant(
              of: _currencySave(),
              matching: find.text(vi ? 'Lưu' : 'Save'),
            ),
            findsOneWidget,
          );
          await tester.tap(_currencyCancel());
          await tester.pumpAndSettle();
          await _expectCurrency(tester, harness, value, 0);
          expect(harness.repository.writeAttempts, isEmpty);
        },
      );
    }
    testWidgets('DCT-02 - uppercase and validation', (tester) async {
      final harness = await createSettingsTestHarness(tester);
      await _openSettings(tester);
      await _openCurrency(tester);
      for (final value in ['', '   ', 'usd']) {
        await _enterCurrency(tester, value);
        expect(_currencyCanSave(tester), isFalse);
      }
      for (final pair in [
        ('vnđ', 'VNĐ'),
        ('uds', 'UDS'),
        ('US Dollar', 'US DOLLAR'),
        ('€', '€'),
      ]) {
        await _enterCurrency(tester, pair.$1);
        expect(_currencyDraft(tester), pair.$2);
        expect(_currencyCanSave(tester), isTrue);
      }
      await tester.tap(_currencyCancel());
      await tester.pumpAndSettle();
      await _expectCurrency(tester, harness, 'USD', 0);
      expect(harness.repository.writeAttempts, isEmpty);
    });
    testWidgets('DCT-03 - grapheme limit', (tester) async {
      final harness = await createSettingsTestHarness(tester);

      await _openSettings(tester);
      await _openCurrency(tester);

      // ASCII length enforcement.
      await _enterCurrency(tester, 'abcdefghijklmnop');
      expect(_currencyDraft(tester), 'ABCDEFGHIJKL');

      // Reset before testing a different grapheme sequence.
      await _enterCurrency(tester, '');
      expect(_currencyDraft(tester), '');
      expect(_currencyCanSave(tester), isFalse);

      // Unicode grapheme length enforcement.
      final cluster = '👩‍💻';
      final twelve = List.filled(12, cluster).join();

      await _enterCurrency(tester, '$twelve$cluster');
      expect(_currencyDraft(tester), twelve);

      await _saveCurrency(tester);
      await _expectCurrency(tester, harness, twelve, 1);

      expect(harness.repository.writeAttempts, [(_currencyKey, twelve)]);
    });
    testWidgets('DCT-04 - cancel, back and barrier discard draft', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);
      await _openSettings(tester);
      for (var i = 0; i < 3; i++) {
        await _openCurrency(tester);
        await _enterCurrency(tester, 'eur');
        if (i == 0) {
          await tester.tap(_currencyCancel());
        } else if (i == 1) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tapAt(const Offset(5, 5));
        }
        await tester.pumpAndSettle();
        await _expectCurrency(tester, harness, 'USD', 0);
      }
      expect(harness.repository.writeAttempts, isEmpty);
    });
    testWidgets('DCT-05 - commit first and duplicate interaction guard', (
      tester,
    ) async {
      final harness = await createSettingsTestHarness(tester);
      await _openSettings(tester);
      await _showCurrency(tester);
      final callback = tester.widget<ListTile>(_currencyTile()).onTap!;
      final gate = harness.repository.blockNextWrite(_currencyKey);
      try {
        callback();
        callback();
        await tester.pumpAndSettle();
        expect(_currencyDialog(), findsOneWidget);
        await _enterCurrency(tester, 'eur');
        await _saveCurrency(tester);
        expect(gate.hasStarted, isTrue);
        expect(harness.settings.defaultCurrency, 'USD');
        expect(
          await tester.runAsync(
            () => harness.repository.getValue(_currencyKey),
          ),
          'USD',
        );
        expect(tester.widget<ListTile>(_currencyTile()).enabled, isFalse);
        callback();
        await tester.pumpAndSettle();
        expect(_currencyDialog(), findsNothing);
        expect(harness.repository.writeAttempts, [(_currencyKey, 'EUR')]);
        expect(harness.repository.successfulWrites, isEmpty);
      } finally {
        gate.release();
      }
      await _expectCurrency(tester, harness, 'EUR', 1);
    });
    for (final locale in const [Locale('en'), Locale('vi')]) {
      testWidgets('DCT-06-${locale.languageCode} - failure and retry', (
        tester,
      ) async {
        final harness = await createSettingsTestHarness(tester, locale: locale);
        final vi = locale.languageCode == 'vi';
        final original = vi ? 'VND' : 'USD';
        await _openSettings(tester);
        harness.repository.failNextWrite(_currencyKey);
        await _openCurrency(tester);
        await _enterCurrency(tester, 'eur');
        await _saveCurrency(tester);
        await _waitForSettingsCondition(
          tester,
          description: 'Currency failure',
          condition: () =>
              tester.widget<ListTile>(_currencyTile()).enabled &&
              find.byType(SnackBar).evaluate().isNotEmpty,
        );
        await _expectCurrency(tester, harness, original, 0);
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(
              vi
                  ? 'Không thể cập nhật cài đặt. Vui lòng thử lại.'
                  : 'Unable to update settings. Please try again.',
            ),
          ),
          findsOneWidget,
        );
        ScaffoldMessenger.of(tester.element(_settingsScreen()))
            .removeCurrentSnackBar();
        await tester.pumpAndSettle();
        await _openCurrency(tester);
        await _enterCurrency(tester, 'eur');
        await _saveCurrency(tester);
        await _expectCurrency(tester, harness, 'EUR', 1);
        expect(harness.repository.writeAttempts, [
          (_currencyKey, 'EUR'),
          (_currencyKey, 'EUR'),
        ]);
      });
    }
    testWidgets('DCT-07 - landscape and long currency', (tester) async {
      final harness = await createSettingsTestHarness(tester);
      await _openSettings(tester);
      final element = tester.element(_settingsScreen());
      await _openCurrency(tester);
      await _enterCurrency(tester, 'abcdefghijkl');
      await _saveCurrency(tester);
      await _expectCurrency(tester, harness, 'ABCDEFGHIJKL', 1);
      for (final size in const [
        Size(850, 393),
        Size(640, 240),
        Size(393, 850),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        await _openCurrency(tester);
        expect(_currencyDraft(tester), 'ABCDEFGHIJKL');
        expect(_currencyCanSave(tester), isFalse);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.element(_settingsScreen()), same(element));
        await _expectCurrency(tester, harness, 'ABCDEFGHIJKL', 1);
      }
    });
    testWidgets('DCT-08 - language change preserves currency', (tester) async {
      final harness = await createSettingsTestHarness(tester);
      await _openSettings(tester);
      await _openLanguageSheet(tester);
      await _selectLanguageOption(tester, _vietnameseFlag);
      await _waitForLanguageMutation(tester, harness, 'vi');
      await _showCurrency(tester);
      await _expectCurrency(tester, harness, 'USD', 0);
      expect(harness.repository.writeAttempts, [(_languageKey, 'vi')]);
    });
  });
}
