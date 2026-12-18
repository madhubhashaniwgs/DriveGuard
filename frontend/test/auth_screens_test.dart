import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:driveguard/screens/login_screen.dart';
import 'package:driveguard/screens/register_screen.dart';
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
  });

  tearDown(() {
    ApiService.client = originalClient;
    ApiService.authToken = originalToken;
    ApiService.onUnauthorized = originalOnUnauthorized;
  });

  AuthService makeAuth() => AuthService(storage: MemoryTokenStorage());

  Future<void> pumpLogin(
    WidgetTester tester, {
    AuthService? auth,
    VoidCallback? onAuthenticated,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginScreen(auth: auth, onAuthenticated: onAuthenticated),
      ),
    );
    await tester.pump();
  }

  group('LoginScreen', () {
    testWidgets('shows validation errors for empty fields', (tester) async {
      await pumpLogin(tester, auth: makeAuth());

      await tester.tap(find.text('LOG IN'));
      await tester.pump();

      expect(find.text('Enter your email'), findsOneWidget);
      expect(find.text('Enter your password'), findsOneWidget);
    });

    testWidgets('rejects malformed email', (tester) async {
      await pumpLogin(tester, auth: makeAuth());

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'not-an-email',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'password123',
      );
      await tester.tap(find.text('LOG IN'));
      await tester.pump();

      expect(find.text('Enter a valid email address'), findsOneWidget);
    });

    testWidgets('successful login calls onAuthenticated', (tester) async {
      ApiService.client = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'user': {'id': 'u1', 'name': 'Test', 'email': 'user@example.com'},
            'token': 'jwt',
            'token_type': 'bearer',
          }),
          200,
        ),
      );

      var authenticated = false;
      final auth = makeAuth();
      await pumpLogin(
        tester,
        auth: auth,
        onAuthenticated: () => authenticated = true,
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'user@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'password123',
      );
      await tester.tap(find.text('LOG IN'));
      await tester.pumpAndSettle();

      expect(authenticated, isTrue);
      expect(auth.isAuthenticated, isTrue);
    });

    testWidgets('failed login shows error message', (tester) async {
      ApiService.client = MockClient(
        (request) async => http.Response(
          jsonEncode({'detail': 'Invalid email or password'}),
          401,
        ),
      );

      await pumpLogin(tester, auth: makeAuth());

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'user@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'wrong',
      );
      await tester.tap(find.text('LOG IN'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Incorrect email or password'),
        findsOneWidget,
      );
    });

    testWidgets('navigates to register screen', (tester) async {
      await pumpLogin(tester, auth: makeAuth());

      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();

      expect(find.text('CREATE ACCOUNT'), findsOneWidget);
    });
  });

  group('RegisterScreen', () {
    testWidgets('password mismatch shows validation error', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: RegisterScreen(auth: makeAuth())),
      );
      await tester.pump();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Full name'),
        'Test User',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'user@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'password123',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirm password'),
        'different',
      );
      await tester.tap(find.text('CREATE ACCOUNT'));
      await tester.pump();

      expect(find.text('Passwords do not match'), findsOneWidget);
    });

    testWidgets('short password shows validation error', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: RegisterScreen(auth: makeAuth())),
      );
      await tester.pump();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Full name'),
        'Test User',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'),
        'user@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'short',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirm password'),
        'short',
      );
      await tester.tap(find.text('CREATE ACCOUNT'));
      await tester.pump();

      expect(
        find.text('Password must be at least 8 characters'),
        findsOneWidget,
      );
    });
  });
}
