import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:driveguard/screens/auth_gate.dart';
import 'package:driveguard/services/api_service.dart';
import 'package:driveguard/services/auth_service.dart';

void main() {
  late http.Client originalClient;
  late String? originalToken;
  late void Function()? originalOnUnauthorized;

  setUp(() {
    originalClient = ApiService.client;
    originalToken = ApiService.authToken;
    originalOnUnauthorized = ApiService.onUnauthorized;
    ApiService.authToken = null;
    ApiService.onUnauthorized = null;

    // flutter_secure_storage has no implementation in widget tests;
    // mock its method channel so AuthService.instance can init/logout.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => call.method == 'containsKey' ? false : null,
        );
  });

  tearDown(() {
    ApiService.client = originalClient;
    ApiService.authToken = originalToken;
    ApiService.onUnauthorized = originalOnUnauthorized;
  });

  // Mock backend: login, /auth/me and analytics all succeed.
  void mockBackend() {
    ApiService.client = MockClient((request) async {
      final path = request.url.path;
      if (path == '/auth/login' || path == '/auth/register') {
        return http.Response(
          jsonEncode({
            'user': {
              'id': '507f1f77bcf86cd799439011',
              'name': 'Test User',
              'email': 'user@example.com',
            },
            'token': 'jwt-token',
            'token_type': 'bearer',
          }),
          200,
        );
      }
      if (path == '/auth/me') {
        return http.Response(
          jsonEncode({
            'user': {
              'id': '507f1f77bcf86cd799439011',
              'name': 'Test User',
              'email': 'user@example.com',
            },
          }),
          200,
        );
      }
      if (path == '/trips/analytics/') {
        return http.Response(
          jsonEncode({
            'total_trips': 0,
            'total_driving_time_seconds': 0,
            'total_distance_km': 0.0,
            'average_speed_kmh': 0.0,
            'max_speed_kmh': 0.0,
            'total_events': 0,
            'smooth_trips': 0,
            'trips_with_events': 0,
            'event_breakdown': {
              'suddenAcceleration': 0,
              'suddenBraking': 0,
              'harshTurn': 0,
            },
            'recent_trips': [],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'detail': 'not found'}), 404);
    });
  }

  testWidgets('logout clears session and returns to landing screen', (
    tester,
  ) async {
    mockBackend();
    final storage = MemoryTokenStorage();
    final auth = AuthService(storage: storage);

    // Log in first so the gate shows Home.
    final error = await auth.login(
      email: 'user@example.com',
      password: 'password123',
    );
    expect(error, isNull);

    await tester.pumpWidget(MaterialApp(home: AuthGate(auth: auth)));
    await tester.pumpAndSettle();

    // Home screen is visible (logout button in app bar).
    expect(find.byIcon(Icons.logout_rounded), findsOneWidget);
    expect(find.byIcon(Icons.home_rounded), findsWidgets);

    // Tap logout and confirm.
    await tester.tap(find.byIcon(Icons.logout_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LOG OUT'));
    await tester.pumpAndSettle();

    // HomeScreen performs logout through the AuthService.instance
    // singleton, so assert on the shared session state it cleared.
    expect(AuthService.instance.isAuthenticated, isFalse);
    expect(ApiService.authToken, isNull);
    expect(find.text('GET STARTED'), findsOneWidget);

    // Home screen is gone from the tree — back button cannot return.
    expect(find.byIcon(Icons.logout_rounded), findsNothing);
    expect(find.byType(BottomNavigationBar), findsNothing);
  });
}
