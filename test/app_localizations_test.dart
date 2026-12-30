import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_look_planner/localization/app_localizations.dart';

import 'helpers/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('English localization initializes correctly', () async {
    final localizations = AppLocalizations();
    addTearDown(localizations.dispose);

    await localizations.initialize();

    expect(localizations.currentLanguageCode, 'en');
    expect(localizations.t('common.save'), 'Save');
  });

  test('Vietnamese localization loads correctly', () async {
    final localizations = AppLocalizations();
    addTearDown(localizations.dispose);

    await localizations.initialize();
    await localizations.setLocale(const Locale('vi'));

    expect(localizations.currentLanguageCode, 'vi');
    expect(localizations.t('common.save'), 'Lưu');
  });

  test('Unsupported language falls back to English', () async {
    final localizations = AppLocalizations();
    addTearDown(localizations.dispose);

    await localizations.initialize(preferredLocale: const Locale('xx'));

    expect(localizations.currentLanguageCode, 'en');
    expect(localizations.t('common.save'), 'Save');
  });

  test('Unknown translation returns its key', () async {
    final localizations = AppLocalizations();
    addTearDown(localizations.dispose);

    await localizations.initialize();

    expect(localizations.t('unknown.translation'), 'unknown.translation');
  });

  test('Latest language request wins', () async {
    final localizations = AppLocalizations();
    addTearDown(localizations.dispose);

    await localizations.initialize();

    final first = localizations.setLocale(const Locale('vi'));

    final second = localizations.setLocale(const Locale('en'));

    await Future.wait([first, second]);

    expect(localizations.currentLanguageCode, 'en');
    expect(localizations.t('common.save'), 'Save');
  });

  testWidgets('Language switching updates the UI', (tester) async {
    await tester.pumpWidget(await createTestApp(tester));
    await tester.pumpAndSettle();

    expect(find.text('Production Foundation'), findsOneWidget);

    await tester.tap(find.text('Tiếng Việt'));
    await tester.pumpAndSettle();

    expect(find.text('Nền tảng phát triển'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();

    expect(find.text('Production Foundation'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  test('Missing localized translation falls back to English', () async {
    final localizations = AppLocalizations();
    addTearDown(localizations.dispose);

    await localizations.initialize();
    await localizations.setLocale(const Locale('vi'));

    expect(localizations.currentLanguageCode, 'vi');

    expect(localizations.t('foundation.fallback_test'), 'English fallback');
  });
}
