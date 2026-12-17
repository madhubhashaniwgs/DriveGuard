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
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<String?> readToken() => _storage.read(key: _key);

  @override
  Future<void> writeToken(String token) =>
      _storage.write(key: _key, value: token);

  @override
  Future<void> deleteToken() => _storage.delete(key: _key);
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

  Future<bool> login({required String email, required String password}) async {
    final result = await ApiService.login(email: email, password: password);
    return _handleAuthResult(result);
  }

  Future<bool> register({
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
    await _clearSession();
    notifyListeners();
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

  Future<bool> _handleAuthResult(Map<String, dynamic> result) async {
    if (result['success'] != true) return false;

    final data = result['data'];
    if (data is! Map<String, dynamic>) return false;

    final token = data['token'];
    if (token is! String || token.isEmpty) return false;

    ApiService.authToken = token;
    ApiService.onUnauthorized = handleUnauthorized;
    await _storage.writeToken(token);

    _user = _extractUser(data);
    _isAuthenticated = true;
    notifyListeners();
    return true;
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
