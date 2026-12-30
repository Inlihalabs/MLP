import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

void main() {
  testWidgets('Application launches successfully', (tester) async {
    await tester.pumpWidget(await createTestApp(tester));

    expect(find.text('My Look Planner'), findsOneWidget);
    expect(find.text('Production Foundation'), findsOneWidget);
    expect(find.text('Small Tools. Real Value.'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Foundation supports portrait and landscape', (tester) async {
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    tester.view.physicalSize = const Size(393, 850);

    await tester.pumpWidget(await createTestApp(tester));
    await tester.pumpAndSettle();

    expect(find.text('My Look Planner'), findsOneWidget);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(850, 393);

    await tester.pumpAndSettle();

    expect(find.text('My Look Planner'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
