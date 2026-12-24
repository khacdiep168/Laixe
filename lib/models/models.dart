import 'dart:math';
import 'package:latlong2/latlong.dart';
import '../core/geo_utils.dart';

/// moto: xe máy >50cc; moped: xe gắn máy <=50cc / điện <=4kW; car: ô tô con; truck: xe tải.
enum Vehicle { moto, moped, car, truck }

extension VehicleInfo on Vehicle {
  String get label => switch (this) {
        Vehicle.moto => 'Xe máy',
        Vehicle.moped => '50cc',
        Vehicle.car => 'Ô tô',
        Vehicle.truck => 'Xe tải',
      };
}

class Alert {
  Alert(
    this.id,
    this.pos,
    this.label,
    this.isCamera, {
    this.direction,
    this.isUserReport = false,
  });

  final String id;
  final String label;
  final LatLng pos;
  final bool isCamera;

  /// Hướng tác dụng (độ 0..360) nếu OSM có tag `direction`, null = mọi hướng.
  final double? direction;

  /// True nếu là camera do người dùng tự đánh dấu cục bộ.
  final bool isUserReport;
}

class Road {
  Road(
    this.points, {
    required this.limitForward,
    int? limitBackward,
    this.oneway = 0,
    this.motoLimit,
  }) : limitBackward = limitBackward ?? limitForward;

  final List<LatLng> points;

  /// Giới hạn tốc độ (km/h) theo chiều thuận của way OSM.
  final int limitForward;

  /// Giới hạn tốc độ (km/h) theo chiều ngược của way OSM.
  final int limitBackward;

  /// 0 = hai chiều, 1 = một chiều thuận, -1 = một chiều ngược (`oneway=-1`).
  final int oneway;

  final int? motoLimit;
}

class Area {
  Area(this.roads, this.alerts) {
    for (final r in roads) {
      _roadGrid.addBounds(r.points, r);
    }
    for (final a in alerts) {
      _alertGrid.addPoint(a.pos, a);
    }
  }

  final List<Road> roads;
  final List<Alert> alerts;

  final SpatialGrid<Road> _roadGrid = SpatialGrid<Road>();
  final SpatialGrid<Alert> _alertGrid = SpatialGrid<Alert>();

  /// Giới hạn tốc độ của đoạn đường gần nhất.
  /// Nếu [hasHeading] == false (xe mới khởi hành / đứng yên), nới lỏng điều kiện
  /// góc để vẫn hiển thị tốc độ của đường gần nhất thay vì `--`.
  int? limitAt(
    LatLng p,
    double heading,
    Vehicle v, {
    bool hasHeading = true,
  }) {
    Road? best;
    var bestD = 25.0;
    var bestAlongForward = true;

    final candidates = _roadGrid.query(p, ring: 1);
    for (final r in candidates) {
      for (var i = 0; i < r.points.length - 1; i++) {
        final a = r.points[i];
        final b = r.points[i + 1];
        final d = segmentDistance(p, a, b);
        if (d >= bestD) continue;

        final segBearing = dist.bearing(a, b);
        final diff = angleDiff(segBearing, heading);
        final isForward = diff < 40;
        final isBackward = diff > 140;

        bool allowed;
        if (!hasHeading) {
          allowed = true;
        } else if (r.oneway == 1) {
          allowed = isForward;
        } else if (r.oneway == -1) {
          allowed = isBackward;
        } else {
          allowed = isForward || isBackward;
        }

        if (allowed) {
          bestD = d;
          best = r;
          bestAlongForward = !hasHeading ? (r.oneway != -1) : isForward;
        }
      }
    }

    // Xe gắn máy: tối đa 40 km/h (Điều 7, Thông tư 38/2024/TT-BGTVT).
    if (v == Vehicle.moped) {
      final raw = best == null
          ? 40
          : (best.motoLimit ??
              (bestAlongForward ? best.limitForward : best.limitBackward));
      return min(raw, 40);
    }

    if (best == null) return null;
    final roadLimit = bestAlongForward ? best.limitForward : best.limitBackward;
    if (v == Vehicle.car) return roadLimit;
    if (v == Vehicle.truck) return min(roadLimit, 70);

    // Xe mô tô >50cc: trần 70 km/h khi bản đồ chỉ có số cho ô tô (Điều 6).
    return best.motoLimit ?? min(roadLimit, 70);
  }

  /// Lấy danh sách cảnh báo lân cận vị trí [p] trong O(1) qua SpatialGrid.
  Iterable<Alert> nearbyAlerts(LatLng p) => _alertGrid.query(p, ring: 1);
}

class NavStep {
  NavStep(this.pos, this.text, {this.shapeIndex = 0});
  final LatLng pos;
  final String text;

  /// Chỉ số đỉnh trên polyline tương ứng với điểm rẽ này.
  final int shapeIndex;
}

class Trip {
  Trip(
    this.points,
    this.steps,
    this.km,
    this.minutes, {
    this.destinationName = '',
  }) : remainingFromVertex = computeRemainingDistances(points);

  final List<LatLng> points;
  final List<NavStep> steps;
  final double km;
  final double minutes;
  final String destinationName;

  /// Khoảng cách còn lại (m) từ từng đỉnh polyline tới đích.
  final List<double> remainingFromVertex;

  /// Tốc độ trung bình dự kiến (m/phút) để ước lượng ETA còn lại.
  double get metersPerMinute =>
      minutes > 0 ? (km * 1000) / minutes : 500.0;
}

class PlaceResult {
  const PlaceResult({required this.name, required this.pos});
  final String name;
  final LatLng pos;
}

class Pack {
  Pack(this.id, this.center, this.km, this.updated, {this.name = ''});
  final String id;
  final LatLng center;
  final int km;
  final String name;
  DateTime updated;

  Map<String, dynamic> toJson() => {
        'id': id,
        'lat': center.latitude,
        'lon': center.longitude,
        'km': km,
        'name': name,
        'updated': updated.toIso8601String(),
      };

  static Pack fromJson(Map<String, dynamic> j) => Pack(
        j['id'] as String,
        LatLng((j['lat'] as num).toDouble(), (j['lon'] as num).toDouble()),
        j['km'] as int,
        DateTime.parse(j['updated'] as String),
        name: (j['name'] as String?) ?? '',
      );
}
