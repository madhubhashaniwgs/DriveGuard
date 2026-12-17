import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:driveguard/services/api_service.dart';
import 'package:driveguard/services/auth_service.dart';

const _userJson = {
  'id': '507f1f77bcf86cd799439011',
  'name': 'Test User',
  'email': 'user@example.com',
};

const _loginResponse = {
  'user': _userJson,
  'token': 'test-jwt-token',
  'token_type': 'bearer',
};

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

  AuthService makeService() => AuthService(storage: MemoryTokenStorage());

  void mockJson(Map<String, dynamic> body, [int status = 200]) {
    ApiService.client = MockClient(
      (request) async => http.Response(jsonEncode(body), status),
    );
  }

  group('login', () {
    test('success stores token and marks authenticated', () async {
      mockJson(_loginResponse);
      final service = makeService();
      final storage = MemoryTokenStorage();
      final svc = AuthService(storage: storage);

      final ok = await svc.login(
        email: 'user@example.com',
        password: 'password123',
      );

      expect(ok, isTrue);
      expect(svc.isAuthenticated, isTrue);
      expect(svc.user?['email'], 'user@example.com');
      expect(ApiService.authToken, 'test-jwt-token');
      expect(await storage.readToken(), 'test-jwt-token');
      service; // keep helper referenced
    });

    test('failure returns false and stays logged out', () async {
      mockJson({'detail': 'Invalid email or password'}, 401);
      final svc = AuthService(storage: MemoryTokenStorage());

      final ok = await svc.login(email: 'user@example.com', password: 'wrong');

      expect(ok, isFalse);
      expect(svc.isAuthenticated, isFalse);
      expect(ApiService.authToken, isNull);
    });
  });

  group('session restore', () {
    test('valid stored token restores session via /auth/me', () async {
      final storage = MemoryTokenStorage();
      await storage.writeToken('stored-token');

      ApiService.client = MockClient((request) async {
        expect(request.url.path, '/auth/me');
        expect(request.headers['Authorization'], 'Bearer stored-token');
        return http.Response(jsonEncode({'user': _userJson}), 200);
      });

      final svc = AuthService(storage: storage);
      await svc.init();

      expect(svc.isInitialized, isTrue);
      expect(svc.isAuthenticated, isTrue);
      expect(svc.user?['email'], 'user@example.com');
      expect(ApiService.authToken, 'stored-token');
    });

    test('expired token clears stored session', () async {
      final storage = MemoryTokenStorage();
      await storage.writeToken('expired-token');
      mockJson({'detail': 'Invalid or expired authentication token'}, 401);

      final svc = AuthService(storage: storage);
      await svc.init();

      expect(svc.isInitialized, isTrue);
      expect(svc.isAuthenticated, isFalse);
      expect(await storage.readToken(), isNull);
      expect(ApiService.authToken, isNull);
    });

    test('no stored token starts unauthenticated', () async {
      final svc = AuthService(storage: MemoryTokenStorage());
      await svc.init();

      expect(svc.isInitialized, isTrue);
      expect(svc.isAuthenticated, isFalse);
    });
  });

  group('logout and unauthorized handling', () {
    test('logout clears token, storage and state', () async {
      mockJson(_loginResponse);
      final storage = MemoryTokenStorage();
      final svc = AuthService(storage: storage);
      await svc.login(email: 'u@e.com', password: 'password123');

      await svc.logout();

      expect(svc.isAuthenticated, isFalse);
      expect(ApiService.authToken, isNull);
      expect(await storage.readToken(), isNull);
    });

    test('401 on protected request ends the session', () async {
      mockJson(_loginResponse);
      final storage = MemoryTokenStorage();
      final svc = AuthService(storage: storage);
      await svc.login(email: 'u@e.com', password: 'password123');
      expect(svc.isAuthenticated, isTrue);

      ApiService.client = MockClient(
        (request) async => http.Response(
          jsonEncode({'detail': 'Invalid or expired authentication token'}),
          401,
        ),
      );

      final result = await ApiService.getTrips();

      expect(result['success'], isFalse);
      expect(svc.isAuthenticated, isFalse);
      expect(await storage.readToken(), isNull);
    });
  });
}
