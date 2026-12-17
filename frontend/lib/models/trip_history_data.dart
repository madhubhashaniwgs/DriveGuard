class TripHistoryData {
  final String tripId;
  final DateTime startTime;
  final DateTime endTime;
  final int durationSeconds;
  final String overallStatus;
  final int eventCount;

  const TripHistoryData({
    required this.tripId,
    required this.startTime,
    required this.endTime,
    required this.durationSeconds,
    required this.overallStatus,
    required this.eventCount,
  });

  static int _parseInt(Object? value) {
    if (value is num) return value.toInt();
    return int.tryParse('$value') ?? 0;
  }

  // start_time/end_time are required: throw FormatException rather than
  // silently substituting a bogus date.
  static DateTime _parseRequiredDateTime(Object? value, String field) {
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed;
    } else if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    }

    throw FormatException('Invalid or missing $field: $value');
  }

  factory TripHistoryData.fromJson(Map<String, dynamic> json) {
    final tripId = json['trip_id']?.toString();
    if (tripId == null || tripId.isEmpty) {
      throw const FormatException('Missing or invalid trip_id');
    }

    return TripHistoryData(
      tripId: tripId,
      startTime: _parseRequiredDateTime(json['start_time'], 'start_time'),
      endTime: _parseRequiredDateTime(json['end_time'], 'end_time'),
      durationSeconds: _parseInt(json['duration_seconds']),
      overallStatus: json['overall_status']?.toString() ?? 'Unknown',
      eventCount: _parseInt(json['event_count']),
    );
  }

  Duration get duration => Duration(seconds: durationSeconds);
}
