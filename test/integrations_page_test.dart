import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/habits/data/habit.dart';
import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/integration_store.dart';
import 'package:streak/features/integrations/pages/integrations_page.dart';

import 'support/app_harness.dart';

void main() {
  useEmptyStore();

  testWidgets('the page links GymMane to a habit', (tester) async {
    await seedHabits(tester, [
      testHabit(
        id: 'h1',
        name: 'Workout',
        kind: HabitKind.quantitative,
        perDayTarget: 10,
      ),
    ]);
    await pumpScreen(tester, const IntegrationsPage());

    expect(find.text('GymMane'), findsOneWidget);
    expect(find.text('Link a habit'), findsOneWidget);

    await tester.tap(find.text('Link a habit'));
    await tester.pumpAndSettle();
    expect(find.text('Link GymMane to a habit'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Workout').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final link = IntegrationStore.link(IntegrationSource.gymMane);
    expect(link?.habitId, 'h1');
  });
}
