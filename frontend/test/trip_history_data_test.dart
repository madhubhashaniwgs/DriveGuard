import 'package:flutter_test/flutter_test.dart';

import 'package:driveguard/models/trip_history_data.dart';

void main() {
  group('TripHistoryData.fromJson', () {
    test('parses a complete valid record', () {
      final trip = TripHistoryData.fromJson(const {
        'trip_id': 'trip-1',
        'start_time': '2026-11-05T17:45:45.037969',
        'end_time': '2026-11-05T17:46:11.662339',
        'duration_seconds': 26,
        'distance_km': 0.03,
        'average_speed_kmh': 4.5,
        'max_speed_kmh': 0.26,
        'overall_status': 'Driving Events Detected',
        'event_count': 3,
      });

      expect(trip.tripId, 'trip-1');
      expect(trip.startTime.year, 2026);
      expect(trip.durationSeconds, 26);
      expect(trip.overallStatus, 'Driving Events Detected');
      expect(trip.eventCount, 3);
      expect(trip.duration, const Duration(seconds: 26));
    });

    test('missing optional fields get safe defaults', () {
      final trip = TripHistoryData.fromJson(const {
        'trip_id': 'trip-2',
        'start_time': '2026-11-05T17:45:45',
        'end_time': '2026-11-05T17:46:11',
      });

      expect(trip.durationSeconds, 0);
      expect(trip.overallStatus, 'Unknown');
      expect(trip.eventCount, 0);
    });

    test('numeric fields accept int and double representations', () {
      final trip = TripHistoryData.fromJson(const {
        'trip_id': 'trip-3',
        'start_time': '2026-11-05T17:45:45',
        'end_time': '2026-11-05T17:46:11',
        'duration_seconds': 26.9,
        'event_count': 3.0,
      });

      expect(trip.durationSeconds, 26);
      expect(trip.eventCount, 3);
    });

    test('null optional fields get safe defaults', () {
      final trip = TripHistoryData.fromJson(const {
        'trip_id': 'trip-4',
        'start_time': '2026-11-05T17:45:45',
        'end_time': '2026-11-05T17:46:11',
        'duration_seconds': null,
        'overall_status': null,
        'event_count': null,
      });

      expect(trip.durationSeconds, 0);
      expect(trip.overallStatus, 'Unknown');
      expect(trip.eventCount, 0);
    });

    test('numeric epoch timestamps are accepted', () {
      final trip = TripHistoryData.fromJson(const {
        'trip_id': 'trip-5',
        'start_time': 1762369545037,
        'end_time': 1762369571662,
      });

      expect(trip.startTime.millisecondsSinceEpoch, 1762369545037);
    });

    test('invalid start_time throws FormatException', () {
      expect(
        () => TripHistoryData.fromJson(const {
          'trip_id': 'trip-6',
          'start_time': 'not-a-date',
          'end_time': '2026-11-05T17:46:11',
        }),
        throwsFormatException,
      );
    });

    test('missing end_time throws FormatException', () {
      expect(
        () => TripHistoryData.fromJson(const {
          'trip_id': 'trip-7',
          'start_time': '2026-11-05T17:45:45',
        }),
        throwsFormatException,
      );
    });

    test('missing trip_id throws FormatException', () {
      expect(
        () => TripHistoryData.fromJson(const {
          'start_time': '2026-11-05T17:45:45',
          'end_time': '2026-11-05T17:46:11',
        }),
        throwsFormatException,
      );
    });
  });
}
