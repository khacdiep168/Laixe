import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';

/// Bản ghi thống kê một chuyến đi đã hoàn thành.
class TripRecord {
  const TripRecord({
    required this.startedAt,
    required this.endedAt,
    required this.destination,
    required this.vehicle,
    required this.distanceKm,
    required this.maxSpeedKmh,
    required this.overspeedCount,
  });

  final DateTime startedAt;
  final DateTime endedAt;
  final String destination;
  final Vehicle vehicle;
  final double distanceKm;
  final int maxSpeedKmh;
  final int overspeedCount;

  Duration get duration => endedAt.difference(startedAt);

  double get avgSpeedKmh {
    final hours = duration.inSeconds / 3600.0;
    if (hours <= 0 || distanceKm <= 0) return 0;
    return (distanceKm / hours).clamp(0, 150);
  }

  /// Điểm lái xe an toàn (0..100): mỗi lần vượt tốc độ trừ 8 điểm.
  int get safetyScore => (100 - overspeedCount * 8).clamp(0, 100);

  Map<String, dynamic> toJson() => {
        'start': startedAt.toIso8601String(),
        'end': endedAt.toIso8601String(),
        'dest': destination,
        'v': vehicle.index,
        'km': distanceKm,
        'max': maxSpeedKmh,
        'over': overspeedCount,
      };

  static TripRecord? fromJson(String raw) {
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final vIdx = (j['v'] as num).toInt().clamp(0, Vehicle.values.length - 1);
      return TripRecord(
        startedAt: DateTime.parse(j['start'] as String),
        endedAt: DateTime.parse(j['end'] as String),
        destination: (j['dest'] as String?) ?? '',
        vehicle: Vehicle.values[vIdx],
        distanceKm: (j['km'] as num).toDouble(),
        maxSpeedKmh: (j['max'] as num).toInt(),
        overspeedCount: (j['over'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Lưu trữ Nhật ký hành trình cục bộ (tối đa 50 chuyến gần nhất).
class TripLogStore {
  static const _key = 'trip_logs';
  static const _maxRecords = 50;

  List<TripRecord> records = [];

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_key) ?? const [];
    records = raw.map(TripRecord.fromJson).whereType<TripRecord>().toList();
  }

  Future<void> add(TripRecord record) async {
    records.insert(0, record);
    if (records.length > _maxRecords) {
      records = records.sublist(0, _maxRecords);
    }
    await _save();
  }

  Future<void> removeAt(int index) async {
    if (index < 0 || index >= records.length) return;
    records.removeAt(index);
    await _save();
  }

  Future<void> clear() async {
    records.clear();
    await _save();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _key,
      [for (final r in records) jsonEncode(r.toJson())],
    );
  }
}
