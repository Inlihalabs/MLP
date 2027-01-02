import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_look_planner/app/app_destination.dart';
import 'package:my_look_planner/app/application_shell.dart';
import 'package:my_look_planner/screens/planner_screen.dart';

import 'helpers/test_app.dart';

void main() {
  testWidgets('Application launches successfully', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(393, 850);

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(await createTestApp(tester));
    await tester.pumpAndSettle();

    expect(find.byType(ApplicationShell), findsOneWidget);
    expect(find.byType(PlannerScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));

    expect(materialApp.title, 'My Look Planner');
    expect(materialApp.home, isA<ApplicationShell>());

    final navigationBar = tester.widget<NavigationBar>(
      find.byType(NavigationBar),
    );

    expect(navigationBar.selectedIndex, AppDestination.planner.index);

    expect(navigationBar.destinations.length, AppDestination.values.length);

    expect(tester.takeException(), isNull);
  });

  testWidgets('Application supports portrait and landscape', (tester) async {
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    tester.view.physicalSize = const Size(393, 850);

    await tester.pumpWidget(await createTestApp(tester));
    await tester.pumpAndSettle();

    expect(find.byType(ApplicationShell), findsOneWidget);
    expect(find.byType(PlannerScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);

    final shellState = tester.state(find.byType(ApplicationShell));

    final plannerElement = tester.element(find.byType(PlannerScreen));

    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(850, 393);

    await tester.pumpAndSettle();

    expect(find.byType(ApplicationShell), findsOneWidget);
    expect(find.byType(PlannerScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationRail), findsOneWidget);

    expect(tester.state(find.byType(ApplicationShell)), same(shellState));

    expect(tester.element(find.byType(PlannerScreen)), same(plannerElement));

    final navigationRail = tester.widget<NavigationRail>(
      find.byType(NavigationRail),
    );

    expect(navigationRail.selectedIndex, AppDestination.planner.index);

    expect(tester.takeException(), isNull);
  });
}
