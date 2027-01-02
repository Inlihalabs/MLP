import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

import 'package:my_look_planner/app/application_shell.dart';
import 'package:my_look_planner/theme/app_theme.dart';

void main() {
  test('Light and dark themes are configured correctly', () {
    expect(AppTheme.light.brightness, Brightness.light);
    expect(AppTheme.dark.brightness, Brightness.dark);

    expect(AppTheme.light.useMaterial3, isTrue);
    expect(AppTheme.dark.useMaterial3, isTrue);
  });

  testWidgets('Application follows system theme changes', (tester) async {
    final dispatcher = tester.binding.platformDispatcher;

    addTearDown(dispatcher.clearPlatformBrightnessTestValue);

    dispatcher.platformBrightnessTestValue = Brightness.light;

    await tester.pumpWidget(await createTestApp(tester));
    await tester.pumpAndSettle();

    final screen = find.byType(ApplicationShell);

    expect(screen, findsOneWidget);

    final shellState = tester.state(screen);

    expect(Theme.of(tester.element(screen)).brightness, Brightness.light);

    dispatcher.platformBrightnessTestValue = Brightness.dark;

    await tester.pumpAndSettle();

    expect(Theme.of(tester.element(screen)).brightness, Brightness.dark);

    expect(tester.state(screen), same(shellState));

    expect(tester.takeException(), isNull);
  });
}
