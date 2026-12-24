import 'dart:math';
import 'package:latlong2/latlong.dart';

const dist = Distance();

/// Khoảng cách (m) từ điểm [p] đến đoạn thẳng [a]-[b] theo phép chiếu phẳng cục bộ.
double segmentDistance(LatLng p, LatLng a, LatLng b) {
  final k = cos(p.latitude * pi / 180);
  final ax = (a.longitude - p.longitude) * k * 111320;
  final ay = (a.latitude - p.latitude) * 110540;
  final bx = (b.longitude - p.longitude) * k * 111320;
  final by = (b.latitude - p.latitude) * 110540;
  final dx = bx - ax;
  final dy = by - ay;
  final len = dx * dx + dy * dy;
  final t = len == 0 ? 0.0 : (-(ax * dx + ay * dy) / len).clamp(0.0, 1.0);
  return sqrt(pow(ax + t * dx, 2) + pow(ay + t * dy, 2));
}

/// Độ lệch góc nhỏ nhất [0, 180] giữa hai góc phương vị (độ).
double angleDiff(double a, double b) => (((a - b) % 360 + 540) % 360 - 180).abs();

/// Dịch chuyển một điểm theo hướng [bearingDeg] một khoảng [meters]
/// (dùng để đặt camera nhìn trước đầu xe trong chế độ Heading-up / 3D).
LatLng offsetPoint(LatLng from, double bearingDeg, double meters) =>
    dist.offset(from, meters, bearingDeg);

/// Kết quả chiếu vị trí hiện tại lên tuyến đường (polyline).
class PolylineMatch {
  const PolylineMatch({
    required this.segmentIndex,
    required this.distanceMeters,
    required this.remainingMeters,
  });

  /// Chỉ số đỉnh bắt đầu của đoạn gần nhất trên polyline.
  final int segmentIndex;

  /// Khoảng cách vuông góc (m) từ xe tới tuyến đường.
  final double distanceMeters;

  /// Quãng đường còn lại (m) dọc theo tuyến đường tới đích.
  final double remainingMeters;
}

/// Tính mảng khoảng cách cộng dồn (m) từ mỗi đỉnh trên [points] tới đỉnh cuối.
List<double> computeRemainingDistances(List<LatLng> points) {
  if (points.isEmpty) return const [];
  final rem = List<double>.filled(points.length, 0);
  for (var i = points.length - 2; i >= 0; i--) {
    rem[i] = rem[i + 1] + dist.as(LengthUnit.Meter, points[i], points[i + 1]);
  }
  return rem;
}

/// Chiếu vị trí [p] lên [points], ưu tiên tìm trong cửa sổ quanh [hintIndex]
/// để tối ưu O(1) thay vì quét toàn bộ tuyến mỗi giây; tự mở rộng nếu lệch xa.
PolylineMatch projectOnPolyline(
  LatLng p,
  List<LatLng> points,
  List<double> remainingFromVertex, {
  int? hintIndex,
}) {
  if (points.length < 2) {
    return const PolylineMatch(
      segmentIndex: 0,
      distanceMeters: 0,
      remainingMeters: 0,
    );
  }

  int bestIdx = 0;
  double bestDist = double.infinity;

  void scanRange(int start, int end) {
    final s = start.clamp(0, points.length - 2);
    final e = end.clamp(0, points.length - 2);
    for (var i = s; i <= e; i++) {
      final d = segmentDistance(p, points[i], points[i + 1]);
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
  }

  if (hintIndex != null) {
    // Quét cửa sổ [-10, +40] đoạn quanh vị trí trước đó.
    scanRange(hintIndex - 10, hintIndex + 40);
  }
  // Nếu chưa có hint hoặc kết quả cục bộ lệch > 50m thì quét toàn tuyến.
  if (hintIndex == null || bestDist > 50) {
    scanRange(0, points.length - 2);
  }

  final distToNextVertex =
      dist.as(LengthUnit.Meter, p, points[bestIdx + 1]);
  final rem = distToNextVertex +
      (bestIdx + 1 < remainingFromVertex.length
          ? remainingFromVertex[bestIdx + 1]
          : 0.0);

  return PolylineMatch(
    segmentIndex: bestIdx,
    distanceMeters: bestDist,
    remainingMeters: rem,
  );
}

/// Chỉ mục không gian dạng lưới 2D (~550m mỗi ô) giúp truy vấn O(1)
/// thay vì duyệt tuyến tính toàn bộ đường/cảnh báo mỗi giây.
class SpatialGrid<T> {
  SpatialGrid({this.cellSize = 0.005});

  final double cellSize;
  final Map<int, List<T>> _cells = {};

  int _key(int cx, int cy) => (cx * 73856093) ^ (cy * 19349663);

  int _coord(double v) => (v / cellSize).floor();

  void addPoint(LatLng p, T item) {
    final k = _key(_coord(p.latitude), _coord(p.longitude));
    (_cells[k] ??= []).add(item);
  }

  void addBounds(Iterable<LatLng> pts, T item) {
    if (pts.isEmpty) return;
    double minLat = double.infinity, maxLat = -double.infinity;
    double minLon = double.infinity, maxLon = -double.infinity;
    for (final p in pts) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }
    final x0 = _coord(minLat), x1 = _coord(maxLat);
    final y0 = _coord(minLon), y1 = _coord(maxLon);
    for (var x = x0; x <= x1; x++) {
      for (var y = y0; y <= y1; y++) {
        (_cells[_key(x, y)] ??= []).add(item);
      }
    }
  }

  /// Trả về các phần tử nằm trong ô chứa [p] và [ring] ô lân cận (mặc định 3x3).
  Set<T> query(LatLng p, {int ring = 1}) {
    final cx = _coord(p.latitude);
    final cy = _coord(p.longitude);
    final out = <T>{};
    for (var dx = -ring; dx <= ring; dx++) {
      for (var dy = -ring; dy <= ring; dy++) {
        final bucket = _cells[_key(cx + dx, cy + dy)];
        if (bucket != null) out.addAll(bucket);
      }
    }
    return out;
  }
}
