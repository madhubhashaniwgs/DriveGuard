import 'package:flutter_test/flutter_test.dart';

import 'package:driveguard/main.dart';

void main() {
  testWidgets('App launches and shows the landing screen', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const DriveGuardApp());
    await tester.pump();

    expect(find.text('GET STARTED'), findsOneWidget);
    expect(find.text('Safer Drives. Smarter Journeys.'), findsOneWidget);
  });
}
