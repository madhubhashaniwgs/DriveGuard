import 'driving_event.dart';

class DrivingEventData {
  final DrivingEventType type;
  final DateTime timestamp;
  final double value;

  const DrivingEventData({
    required this.type,
    required this.timestamp,
    required this.value,
  });

  static DateTime _parseTimestamp(Object? value) {
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed;
    } else if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    }

    throw FormatException('Invalid or missing timestamp: $value');
  }

  factory DrivingEventData.fromJson(Map<String, dynamic> json) {
    return DrivingEventData(
      type: DrivingEventType.values.firstWhere(
        (eventType) => eventType.name == json['type'],
        orElse: () => DrivingEventType.normal,
      ),
      timestamp: _parseTimestamp(json['timestamp']),
      value: (json['value'] as num?)?.toDouble() ?? 0.0,
    );
  }
}
