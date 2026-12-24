import 'dart:async';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../core/geo_utils.dart';
import '../models/models.dart';

/// Bộ giả lập GPS dọc theo một tuyến đường (hoặc tuyến mẫu TP.HCM)
/// giúp kiểm thử dẫn đường, cảnh báo tốc độ, camera, rẽ và ETA mà không cần ra đường.
class RouteSimulator {
  Timer? _timer;
  bool get isRunning => _timer != null;

  /// Tuyến mẫu ngắn tại trung tâm TP.HCM (Lê Duẩn → Đồng Khởi → Tôn Đức Thắng)
  /// kèm dữ liệu giới hạn tốc độ & camera giả lập để test nhanh.
  static ({Trip trip, Area area}) sampleDemo() {
    const pts = [
      LatLng(10.7798, 106.6990),
      LatLng(10.7785, 106.7005),
      LatLng(10.7772, 106.7020),
      LatLng(10.7758, 106.7034),
      LatLng(10.7745, 106.7048),
      LatLng(10.7732, 106.7061),
    ];
    final steps = [
      NavStep(pts[2], 'rẽ phải vào Đồng Khởi', shapeIndex: 2),
      NavStep(pts[5], 'đến nơi', shapeIndex: 5),
    ];
    final trip = Trip(pts, steps, 1.1, 2.5, destinationName: 'Bến Bạch Đằng (Demo)');
    final area = Area(
      [Road(pts, limitForward: 50, limitBackward: 50, oneway: 0)],
      [Alert('demo_cam_1', pts[3], 'camera phạt nguội (Demo)', true)],
    );
    return (trip: trip, area: area);
  }

  /// Bắt đầu phát vị trí giả lập dọc theo [points] với tốc độ [speedKmh] (km/h).
  void start(
    List<LatLng> points, {
    double speedKmh = 58,
    required void Function(Position pos) onPosition,
    VoidCallback? onFinished,
  }) {
    stop();
    if (points.length < 2) return;

    var segIdx = 0;
    var segProgress = 0.0;
    final speedMs = speedKmh / 3.6;

    // Phát ngay điểm xuất phát đầu tiên để bản đồ lập tức xoay thẳng theo đầu xe.
    final initHeading = (dist.bearing(points[0], points[1]) + 360) % 360;
    onPosition(_fakePos(points[0], speedMs, initHeading));

    // Cập nhật mỗi 500ms cho chuyển động 3D và xoay bản đồ cực mượt.
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (segIdx >= points.length - 1) {
        stop();
        onFinished?.call();
        return;
      }

      var stepMeters = speedMs * 0.5;
      while (stepMeters > 0 && segIdx < points.length - 1) {
        final a = points[segIdx];
        final b = points[segIdx + 1];
        final segLen = dist.as(LengthUnit.Meter, a, b);
        if (segLen <= 0.1) {
          segIdx++;
          segProgress = 0;
          continue;
        }
        final remain = segLen - segProgress;
        if (stepMeters < remain) {
          segProgress += stepMeters;
          stepMeters = 0;
        } else {
          stepMeters -= remain;
          segIdx++;
          segProgress = 0;
        }
      }

      if (segIdx >= points.length - 1) {
        final end = points.last;
        onPosition(_fakePos(end, 0, 0));
        stop();
        onFinished?.call();
        return;
      }

      final a = points[segIdx];
      final b = points[segIdx + 1];
      final segLen = dist.as(LengthUnit.Meter, a, b);
      final t = segLen <= 0 ? 0.0 : (segProgress / segLen).clamp(0.0, 1.0);
      final cur = LatLng(
        a.latitude + (b.latitude - a.latitude) * t,
        a.longitude + (b.longitude - a.longitude) * t,
      );
      final heading = (dist.bearing(a, b) + 360) % 360;
      onPosition(_fakePos(cur, speedMs, heading));
    });
  }

  Position _fakePos(LatLng p, double speedMs, double heading) => Position(
        longitude: p.longitude,
        latitude: p.latitude,
        timestamp: DateTime.now(),
        accuracy: 5,
        altitude: 0,
        altitudeAccuracy: 5,
        heading: heading,
        headingAccuracy: 5,
        speed: speedMs,
        speedAccuracy: 1,
      );

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

typedef VoidCallback = void Function();
