import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:my_look_planner/app/application_shell.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_look_planner/localization/app_localizations.dart';

import 'helpers/test_app.dart';

import 'dart:convert';

import 'package:flutter/services.dart';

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
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(393, 850);

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(await createTestApp(tester));
    await tester.pumpAndSettle();

    final shell = find.byType(ApplicationShell);

    expect(shell, findsOneWidget);

    final shellState = tester.state(shell);

    final localizations = tester.element(shell).read<AppLocalizations>();

    Finder appBarTitle(String title) {
      return find.descendant(
        of: find.byType(AppBar),
        matching: find.text(title),
      );
    }

    expect(localizations.currentLanguageCode, 'en');
    expect(appBarTitle('Planner'), findsOneWidget);
    expect(find.text('Collection'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Statistics'), findsOneWidget);

    await tester.runAsync(() async {
      await localizations.setLocale(const Locale('vi'));
    });

    await tester.pumpAndSettle();

    expect(localizations.currentLanguageCode, 'vi');
    expect(appBarTitle('Kế hoạch'), findsOneWidget);
    expect(find.text('Bộ sưu tập'), findsOneWidget);
    expect(find.text('Lịch sử'), findsOneWidget);
    expect(find.text('Thống kê'), findsOneWidget);

    expect(tester.state(shell), same(shellState));

    await tester.runAsync(() async {
      await localizations.setLocale(const Locale('en'));
    });

    await tester.pumpAndSettle();

    expect(localizations.currentLanguageCode, 'en');
    expect(appBarTitle('Planner'), findsOneWidget);
    expect(find.text('Collection'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Statistics'), findsOneWidget);

    expect(tester.state(shell), same(shellState));

    expect(tester.takeException(), isNull);
  });

  test('Missing localized translation falls back to English', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    rootBundle.clear();

    addTearDown(() {
      messenger.setMockMessageHandler('flutter/assets', null);
      rootBundle.clear();
    });

    const englishFixture = {
      'fixture': {
        'fallback_only': 'English fallback',
        'localized_value': 'English value',
      },
    };

    const vietnameseFixture = {
      'fixture': {'localized_value': 'Giá trị tiếng Việt'},
    };

    messenger.setMockMessageHandler('flutter/assets', (message) async {
      if (message == null) {
        return null;
      }

      final assetPath = utf8.decode(
        message.buffer.asUint8List(
          message.offsetInBytes,
          message.lengthInBytes,
        ),
      );

      final fixture = switch (assetPath) {
        'assets/lang/en.json' => englishFixture,
        'assets/lang/vi.json' => vietnameseFixture,
        _ => null,
      };

      if (fixture == null) {
        return null;
      }

      final bytes = utf8.encode(jsonEncode(fixture));

      return ByteData.sublistView(Uint8List.fromList(bytes));
    });

    final localizations = AppLocalizations();
    addTearDown(localizations.dispose);

    await localizations.initialize();
    await localizations.setLocale(const Locale('vi'));

    expect(localizations.currentLanguageCode, 'vi');

    expect(localizations.t('fixture.localized_value'), 'Giá trị tiếng Việt');

    expect(localizations.t('fixture.fallback_only'), 'English fallback');

    expect(localizations.t('fixture.unknown'), 'fixture.unknown');
  });
  test('Default currency localization in both languages', () async {
    final localizations = AppLocalizations();
    addTearDown(localizations.dispose);
    await localizations.initialize(preferredLocale: const Locale('en'));
    expect(localizations.t('settings.default_currency'), 'Default currency');
    await localizations.setLocale(const Locale('vi'));
    expect(localizations.t('settings.default_currency'), 'Tiền tệ mặc định');
  });
}
