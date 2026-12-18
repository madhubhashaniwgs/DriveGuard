import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_service.dart';

// Abstraction over token persistence so tests can use memory storage.
abstract class TokenStorage {
  Future<String?> readToken();
  Future<void> writeToken(String token);
  Future<void> deleteToken();
}

class SecureTokenStorage implements TokenStorage {
  static const _key = 'driveguard_auth_token';
  static const _timeout = Duration(seconds: 3);
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<String?> readToken() async {
    try {
      return await _storage.read(key: _key).timeout(_timeout);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeToken(String token) async {
    try {
      await _storage.write(key: _key, value: token).timeout(_timeout);
    } catch (_) {
      // Persistence failure must not break the login flow.
    }
  }

  @override
  Future<void> deleteToken() async {
    try {
      await _storage.delete(key: _key).timeout(_timeout);
    } catch (_) {
      // Best-effort cleanup.
    }
  }
}

class MemoryTokenStorage implements TokenStorage {
  String? _token;

  @override
  Future<String?> readToken() async => _token;

  @override
  Future<void> writeToken(String token) async => _token = token;

  @override
  Future<void> deleteToken() async => _token = null;
}

class AuthService extends ChangeNotifier {
  AuthService({TokenStorage? storage})
    : _storage = storage ?? SecureTokenStorage();

  static final AuthService instance = AuthService();

  final TokenStorage _storage;

  bool _initialized = false;
  bool _isAuthenticated = false;
  Map<String, dynamic>? _user;

  bool get isInitialized => _initialized;
  bool get isAuthenticated => _isAuthenticated;
  Map<String, dynamic>? get user => _user;

  /// Restore a persisted session. Validates the stored token against
  /// GET /auth/me; clears it if the session is no longer valid.
  Future<void> init() async {
    try {
      final token = await _storage.readToken();

      if (token == null || token.isEmpty) {
        _finishInit();
        return;
      }

      ApiService.authToken = token;
      final result = await ApiService.getCurrentUser();

      if (result['success'] == true) {
        _user = _extractUser(result['data']);
        _isAuthenticated = true;
      } else {
        await _clearSession();
      }
    } catch (_) {
      await _clearSession();
    } finally {
      _finishInit();
    }
  }

  /// Returns null on success, or a user-friendly error message.
  Future<String?> login({
    required String email,
    required String password,
  }) async {
    final result = await ApiService.login(email: email, password: password);
    return _handleAuthResult(result);
  }

  /// Returns null on success, or a user-friendly error message.
  Future<String?> register({
    required String name,
    required String email,
    required String password,
    required String confirmPassword,
  }) async {
    final result = await ApiService.register(
      name: name,
      email: email,
      password: password,
      confirmPassword: confirmPassword,
    );
    return _handleAuthResult(result);
  }

  Future<void> logout() async {
    ApiService.onUnauthorized = null;
    ApiService.authToken = null;
    _isAuthenticated = false;
    _user = null;
    // Notify before touching storage so the UI always reacts to logout,
    // even if the secure-storage plugin is slow or unavailable.
    notifyListeners();
    try {
      await _storage.deleteToken();
    } catch (_) {
      // Storage may be unavailable; the session is already cleared.
    }
  }

  // Called by ApiService when a protected request returns 401.
  void handleUnauthorized() {
    if (!_isAuthenticated) return;
    ApiService.authToken = null;
    _isAuthenticated = false;
    _user = null;
    _storage.deleteToken();
    notifyListeners();
  }

  /// Returns null on success, or a user-friendly error message.
  Future<String?> _handleAuthResult(Map<String, dynamic> result) async {
    if (result['success'] == true) {
      final data = result['data'];
      if (data is Map<String, dynamic>) {
        final token = data['token'];
        if (token is String && token.isNotEmpty) {
          ApiService.authToken = token;
          ApiService.onUnauthorized = handleUnauthorized;
          await _storage.writeToken(token);

          _user = _extractUser(data);
          _isAuthenticated = true;
          notifyListeners();
          return null;
        }
      }
      return 'Unexpected response from server.';
    }

    return _friendlyAuthError(result['message']);
  }

  // Convert raw API failure messages into user-friendly text without
  // leaking internals. Backend "detail" strings are safe to show.
  String _friendlyAuthError(Object? message) {
    final raw = message?.toString() ?? '';

    if (raw.contains('Invalid email or password')) {
      return 'Incorrect email or password. Please try again.';
    }
    if (raw.contains('already exists')) {
      return 'An account with this email already exists. Try logging in.';
    }
    if (raw.contains('timed out') || raw.contains('Cannot reach backend')) {
      return 'Cannot reach the server. Check your internet connection '
          'and try again.';
    }
    if (raw.contains('non-JSON') || raw.contains('HTTP ')) {
      return 'Server error. Please try again later.';
    }
    if (raw.isNotEmpty) return raw;
    return 'Something went wrong. Please try again.';
  }

  Map<String, dynamic>? _extractUser(dynamic data) {
    if (data is Map && data['user'] is Map) {
      return Map<String, dynamic>.from(data['user'] as Map);
    }
    return null;
  }

  Future<void> _clearSession() async {
    ApiService.authToken = null;
    _isAuthenticated = false;
    _user = null;
    try {
      await _storage.deleteToken();
    } catch (_) {
      // Storage may be unavailable (e.g. tests); session is still cleared.
    }
  }

  void _finishInit() {
    _initialized = true;
    notifyListeners();
  }
}
