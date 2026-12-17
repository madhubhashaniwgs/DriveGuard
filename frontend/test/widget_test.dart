import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:driveguard/screens/auth_gate.dart';
import 'package:driveguard/services/auth_service.dart';

void main() {
  testWidgets('Unauthenticated user sees the landing screen', (
    WidgetTester tester,
  ) async {
    final auth = AuthService(storage: MemoryTokenStorage());

    await tester.pumpWidget(MaterialApp(home: AuthGate(auth: auth)));
    await tester.pumpAndSettle();

    expect(find.text('GET STARTED'), findsOneWidget);
    expect(find.text('Safer Drives. Smarter Journeys.'), findsOneWidget);
  });
}
