import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:driveguard/models/trip_analytics_data.dart';
import 'package:driveguard/models/trip_history_data.dart';
import 'package:driveguard/services/api_service.dart';

const _validTripJson = {
  'trip_id': 'trip-1',
  'start_time': '2026-11-05T17:45:45.037969',
  'end_time': '2026-11-05T17:46:11.662339',
  'duration_seconds': 26,
  'distance_km': 0.03,
  'average_speed_kmh': 4.5,
  'max_speed_kmh': 0.26,
  'overall_status': 'Driving Events Detected',
  'event_count': 3,
};

const _validAnalyticsJson = {
  'total_trips': 2,
  'total_driving_time_seconds': 100,
  'total_distance_km': 1.5,
  'average_speed_kmh': 30.0,
  'max_speed_kmh': 60.0,
  'total_events': 4,
  'smooth_trips': 1,
  'trips_with_events': 1,
  'event_breakdown': {
    'suddenAcceleration': 1,
    'suddenBraking': 2,
    'harshTurn': 1,
  },
  'recent_trips': [_validTripJson],
};

void main() {
  late http.Client originalClient;
  late Duration originalTimeout;

  setUp(() {
    originalClient = ApiService.client;
    originalTimeout = ApiService.requestTimeout;
  });

  tearDown(() {
    ApiService.client = originalClient;
    ApiService.requestTimeout = originalTimeout;
  });

  void mockResponse(String body, [int status = 200]) {
    ApiService.client = MockClient(
      (request) async => http.Response(body, status),
    );
  }

  group('successful responses', () {
    test('checkHealth returns decoded JSON', () async {
      mockResponse('{"status":"healthy","database":"connected"}');

      final result = await ApiService.checkHealth();

      expect(result['success'], isTrue);
      expect((result['data'] as Map)['status'], 'healthy');
    });

    test('getTrips parses trip history models', () async {
      mockResponse('{"trips": [$_validTripJsonSource]}');

      final result = await ApiService.getTrips();

      expect(result['success'], isTrue);
      final trips = result['data'] as List<TripHistoryData>;
      expect(trips, hasLength(1));
      expect(trips.single.tripId, 'trip-1');
      expect(trips.single.eventCount, 3);
    });

    test('getTrips skips malformed records but keeps valid ones', () async {
      mockResponse(
        '{"trips": ['
        '{"trip_id":"bad","start_time":"not-a-date",'
        '"end_time":"2026-01-01T00:00:00","duration_seconds":1,'
        '"overall_status":"x","event_count":0},'
        '$_validTripJsonSource'
        ']}',
      );

      final result = await ApiService.getTrips();

      expect(result['success'], isTrue);
      expect(result['data'] as List, hasLength(1));
    });

    test('getTripAnalytics returns analytics model', () async {
      mockResponse(jsonEncode(_validAnalyticsJson));

      final result = await ApiService.getTripAnalytics();

      expect(result['success'], isTrue);
      final analytics = result['data'] as TripAnalyticsData;
      expect(analytics.totalTrips, 2);
      expect(analytics.recentTrips.single.tripId, 'trip-1');
    });

    test('getTripDetails returns raw trip JSON', () async {
      mockResponse(jsonEncode(_validTripJson));

      final result = await ApiService.getTripDetails('trip-1');

      expect(result['success'], isTrue);
      expect((result['data'] as Map)['trip_id'], 'trip-1');
    });
  });

  group('invalid responses', () {
    test('empty body is reported as non-JSON', () async {
      mockResponse('');

      final result = await ApiService.checkHealth();

      expect(result['success'], isFalse);
      expect(result['message'], contains('non-JSON'));
    });

    test('whitespace-only body is reported as non-JSON', () async {
      mockResponse('   ');

      final result = await ApiService.checkHealth();

      expect(result['success'], isFalse);
      expect(result['message'], contains('non-JSON'));
    });

    test('HTML body is reported as non-JSON', () async {
      mockResponse('<html><body>Bad Gateway</body></html>');

      final result = await ApiService.checkHealth();

      expect(result['success'], isFalse);
      expect(result['message'], contains('non-JSON'));
    });

    test('JSON array body is reported as non-object', () async {
      mockResponse('[1, 2, 3]');

      final result = await ApiService.checkHealth();

      expect(result['success'], isFalse);
      expect(result['message'], contains('non-JSON'));
    });
  });

  group('HTTP errors', () {
    test('404 includes status code and detail', () async {
      mockResponse('{"detail":"Trip not found"}', 404);

      final result = await ApiService.getTripDetails('missing');

      expect(result['success'], isFalse);
      expect(result['message'], contains('HTTP 404'));
      expect(result['message'], contains('Trip not found'));
    });

    test('500 includes status code', () async {
      mockResponse('{"detail":"Internal Server Error"}', 500);

      final result = await ApiService.getTrips();

      expect(result['success'], isFalse);
      expect(result['message'], contains('HTTP 500'));
    });

    test('non-JSON error body still reports status code', () async {
      mockResponse('<html>502 Bad Gateway</html>', 502);

      final result = await ApiService.getTrips();

      expect(result['success'], isFalse);
      expect(result['message'], contains('HTTP 502'));
    });
  });

  group('transport errors', () {
    test('timeout produces a clear message', () async {
      ApiService.requestTimeout = const Duration(milliseconds: 50);
      ApiService.client = MockClient(
        (request) => Future.delayed(
          const Duration(milliseconds: 500),
          () => http.Response('{}', 200),
        ),
      );

      final result = await ApiService.checkHealth();

      expect(result['success'], isFalse);
      expect(result['message'], contains('timed out'));
    });

    test('ClientException produces a reachability message', () async {
      ApiService.client = MockClient(
        (request) => throw http.ClientException('connection refused'),
      );

      final result = await ApiService.checkHealth();

      expect(result['success'], isFalse);
      expect(result['message'], contains('Cannot reach backend'));
    });
  });
}

// Trip JSON literal for embedding inside a trips list response.
const _validTripJsonSource =
    '{"trip_id":"trip-1","start_time":"2026-11-05T17:45:45.037969",'
    '"end_time":"2026-11-05T17:46:11.662339","duration_seconds":26,'
    '"distance_km":0.03,"average_speed_kmh":4.5,"max_speed_kmh":0.26,'
    '"overall_status":"Driving Events Detected","event_count":3}';
