import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/trip_data.dart';
import '../models/driving_event_data.dart';
import '../models/trip_history_data.dart';
import '../models/trip_analytics_data.dart';

class ApiService {
  /// Shared HTTP client for all requests. Intended to live for the
  /// lifetime of the app; replace with a mock in tests.
  static http.Client client = http.Client();

  /// Timeout applied to every request.
  static Duration requestTimeout = const Duration(seconds: 15);

  /// JWT bearer token attached to protected requests. Managed by
  /// AuthService; null when the user is logged out.
  static String? authToken;

  /// Invoked when a protected request returns 401 so the app can end
  /// the session. Set by AuthService.
  static void Function()? onUnauthorized;

  static Map<String, String> _headers([Map<String, String>? extra]) {
    final headers = <String, String>{...?extra};
    final token = authToken;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  static Map<String, dynamic> _success(dynamic data) => {
    'success': true,
    'data': data,
  };

  static Map<String, dynamic> _failure(String message) => {
    'success': false,
    'message': message,
  };

  // Decode a response body that is expected to be a JSON object.
  // Throws FormatException for empty bodies, invalid JSON, or
  // non-object JSON values (arrays, strings, numbers).
  static Map<String, dynamic> _decodeJsonObject(http.Response response) {
    final body = response.body.trim();

    if (body.isEmpty) {
      throw const FormatException('Response body is empty');
    }

    final decoded = jsonDecode(body);

    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return decoded.cast<String, dynamic>();
    }

    throw const FormatException('Response is not a JSON object');
  }

  // Send a request, decode the JSON body, and normalize the result into
  // the {'success': ..., 'data'/'message': ...} contract used by callers.
  static Future<Map<String, dynamic>> _requestJson(
    Future<http.Response> Function(http.Client client) send,
  ) async {
    http.Response response;

    try {
      response = await send(client).timeout(requestTimeout);
    } on TimeoutException {
      return _failure(
        'Request timed out after ${requestTimeout.inSeconds}s. '
        'Check that the backend is running and reachable at '
        '${ApiConfig.baseUrl}.',
      );
    } on http.ClientException catch (e) {
      return _failure(
        'Cannot reach backend at ${ApiConfig.baseUrl}: ${e.message}',
      );
    } on SocketException catch (e) {
      return _failure(
        'Cannot reach backend at ${ApiConfig.baseUrl}: ${e.message}',
      );
    } catch (e) {
      return _failure('Request failed: $e');
    }

    Map<String, dynamic> data;

    try {
      data = _decodeJsonObject(response);
    } on FormatException catch (e) {
      return _failure(
        'Server returned a non-JSON response '
        '(HTTP ${response.statusCode}): ${e.message}',
      );
    }

    if (response.statusCode == 401 && authToken != null) {
      onUnauthorized?.call();
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return _success(data);
    }

    final detail = data['detail'];

    return _failure(
      'HTTP ${response.statusCode}'
      '${detail != null ? ': $detail' : ''}',
    );
  }

  // Check backend and database connection.
  static Future<Map<String, dynamic>> checkHealth() {
    return _requestJson(
      (c) => c.get(Uri.parse(ApiConfig.healthUrl), headers: _headers()),
    );
  }

  // Register a new user account.
  static Future<Map<String, dynamic>> register({
    required String name,
    required String email,
    required String password,
    required String confirmPassword,
  }) {
    return _requestJson(
      (c) => c.post(
        Uri.parse('${ApiConfig.baseUrl}/auth/register'),
        headers: _headers({'Content-Type': 'application/json'}),
        body: jsonEncode({
          'name': name,
          'email': email,
          'password': password,
          'confirm_password': confirmPassword,
        }),
      ),
    );
  }

  // Log in with email and password.
  static Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) {
    return _requestJson(
      (c) => c.post(
        Uri.parse('${ApiConfig.baseUrl}/auth/login'),
        headers: _headers({'Content-Type': 'application/json'}),
        body: jsonEncode({'email': email, 'password': password}),
      ),
    );
  }

  // Fetch the profile of the currently authenticated user.
  static Future<Map<String, dynamic>> getCurrentUser() {
    return _requestJson(
      (c) =>
          c.get(Uri.parse('${ApiConfig.baseUrl}/auth/me'), headers: _headers()),
    );
  }

  // Upload a completed trip to the backend.
  static Future<Map<String, dynamic>> createTrip(TripData trip) {
    final tripJson = trip.toJson();

    // Events are uploaded separately.
    tripJson['event_count'] = 0;

    return _requestJson(
      (c) => c.post(
        Uri.parse('${ApiConfig.baseUrl}/trips/'),
        headers: _headers({'Content-Type': 'application/json'}),
        body: jsonEncode(tripJson),
      ),
    );
  }

  // Mark the trip complete after its driving events have been uploaded.
  static Future<Map<String, dynamic>> completeTrip(String tripId) {
    return _requestJson(
      (c) => c.post(
        Uri.parse('${ApiConfig.baseUrl}/trips/$tripId/complete'),
        headers: _headers(),
      ),
    );
  }

  // Upload a driving event to the backend.
  static Future<Map<String, dynamic>> uploadDrivingEvent(
    String tripId,
    DrivingEventData event,
  ) {
    return _requestJson(
      (c) => c.post(
        Uri.parse('${ApiConfig.baseUrl}/trips/$tripId/events'),
        headers: _headers({'Content-Type': 'application/json'}),
        body: jsonEncode({
          'type': event.type.name,
          'timestamp': event.timestamp.toIso8601String(),
          'value': event.value,
        }),
      ),
    );
  }

  // Fetch all trips from the backend.
  static Future<Map<String, dynamic>> getTrips() async {
    final result = await _requestJson(
      (c) =>
          c.get(Uri.parse('${ApiConfig.baseUrl}/trips/'), headers: _headers()),
    );

    if (result['success'] != true) return result;

    final tripsField = (result['data'] as Map<String, dynamic>)['trips'];

    if (tripsField is! List) {
      return _failure('Unexpected trips response format.');
    }

    final trips = <TripHistoryData>[];

    for (final item in tripsField) {
      if (item is! Map<String, dynamic>) continue;

      try {
        trips.add(TripHistoryData.fromJson(item));
      } catch (e) {
        debugPrint('Skipping malformed trip record: $e');
      }
    }

    return _success(trips);
  }

  // Fetch a single trip from the backend.
  static Future<Map<String, dynamic>> getTripDetails(String tripId) {
    return _requestJson(
      (c) => c.get(
        Uri.parse('${ApiConfig.baseUrl}/trips/$tripId'),
        headers: _headers(),
      ),
    );
  }

  // Fetch driving events for a specific trip.
  static Future<Map<String, dynamic>> getDrivingEvents(String tripId) async {
    final result = await _requestJson(
      (c) => c.get(
        Uri.parse('${ApiConfig.baseUrl}/trips/$tripId/events'),
        headers: _headers(),
      ),
    );

    if (result['success'] != true) return result;

    final eventsField = (result['data'] as Map<String, dynamic>)['events'];

    if (eventsField is! List) {
      return _failure('Unexpected driving events response format.');
    }

    final events = <DrivingEventData>[];

    for (final item in eventsField) {
      if (item is! Map<String, dynamic>) continue;

      try {
        events.add(DrivingEventData.fromJson(item));
      } catch (e) {
        debugPrint('Skipping malformed driving event record: $e');
      }
    }

    return _success(events);
  }

  // Fetch trip analytics from the backend.
  static Future<Map<String, dynamic>> getTripAnalytics() async {
    final result = await _requestJson(
      (c) => c.get(
        Uri.parse('${ApiConfig.baseUrl}/trips/analytics/'),
        headers: _headers(),
      ),
    );

    if (result['success'] != true) return result;

    try {
      final analytics = TripAnalyticsData.fromJson(
        result['data'] as Map<String, dynamic>,
      );

      return _success(analytics);
    } catch (e) {
      return _failure('Failed to parse analytics response: $e');
    }
  }
}
