import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import '../models/models.dart';

// Máy chủ công cộng chỉ dùng để thử nghiệm. Trước khi phát hành thương mại,
// hãy truyền URL máy chủ riêng qua --dart-define.
const nominatimUrl = String.fromEnvironment(
  'NOMINATIM_URL',
  defaultValue: 'https://nominatim.openstreetmap.org/search',
);
const valhallaUrl = String.fromEnvironment(
  'VALHALLA_URL',
  defaultValue: 'https://valhalla1.openstreetmap.de/route',
);
const overpassUrl = String.fromEnvironment(
  'OVERPASS_URL',
  defaultValue: 'https://overpass-api.de/api/interpreter',
);

const appHeaders = {'User-Agent': 'LaiXeAnToan/0.2 (https://laixeantoan.vn)'};

final http.Client _httpClient = http.Client();

/// Phân tích chuỗi giới hạn tốc độ từ tag OSM (`50`, `50 km/h`, `VN:urban`, v.v.).
int? parseMaxSpeed(dynamic raw) {
  if (raw == null) return null;
  final s = raw.toString().trim().toLowerCase();
  if (s.isEmpty || s == 'none' || s == 'signals' || s == 'variable') return null;
  if (s == 'vn:urban') return 50;
  if (s == 'vn:rural') return 80;
  if (s == 'vn:motorway') return 120;

  final direct = int.tryParse(s);
  if (direct != null && direct > 0 && direct <= 150) return direct;

  final match = RegExp(r'^(\d{1,3})\s*(km/h|kph|mph)?$').firstMatch(s);
  if (match == null) return null;
  var val = int.tryParse(match.group(1)!);
  if (val == null || val <= 0) return null;
  if (match.group(2) == 'mph') {
    val = (val * 1.60934).round();
  }
  return val <= 150 ? val : null;
}

/// Phân tích hướng (0..360 độ) từ tag `direction` của OSM (nếu có).
double? parseDirection(dynamic raw) {
  if (raw == null) return null;
  final s = raw.toString().trim().toUpperCase();
  final numVal = double.tryParse(s);
  if (numVal != null) return numVal % 360;
  const compass = {
    'N': 0.0, 'NE': 45.0, 'E': 90.0, 'SE': 135.0,
    'S': 180.0, 'SW': 225.0, 'W': 270.0, 'NW': 315.0,
  };
  return compass[s];
}

int _parseOneway(dynamic raw) {
  final s = raw?.toString().trim().toLowerCase();
  if (s == 'yes' || s == '1' || s == 'true') return 1;
  if (s == '-1' || s == 'reverse') return -1;
  return 0;
}

Future<String> fetchAreaRaw(LatLng c, int radius) async {
  final at = '(around:$radius,${c.latitude},${c.longitude})';
  final q = '[out:json][timeout:90];('
      'way["highway"]["maxspeed"]$at;'
      'way["highway"]["maxspeed:forward"]$at;'
      'way["highway"]["maxspeed:backward"]$at;'
      'node["highway"~"^(speed_camera|stop|give_way)\$"]$at;'
      'node["traffic_sign"~"^(VN:|maxspeed|city_limit|danger|stop|give_way)"]$at;'
      ');out geom;';
  final res = await _httpClient
      .post(Uri.parse(overpassUrl), headers: appHeaders, body: {'data': q})
      .timeout(const Duration(seconds: 95));
  if (res.statusCode != 200) throw Exception('Overpass HTTP ${res.statusCode}');
  final body = utf8.decode(res.bodyBytes);
  final decoded = jsonDecode(body);
  if (decoded is Map && decoded['remark'] != null) {
    throw Exception('Overpass bị cắt dữ liệu: ${decoded['remark']}');
  }
  return body;
}

/// Parse dữ liệu Overpass JSON thành [Area].
Area parseArea(String body) {
  final decoded = jsonDecode(body);
  final elements = (decoded is Map ? decoded['elements'] : null) as List? ?? const [];
  final roads = <Road>[];
  final alerts = <Alert>[];

  for (final e in elements) {
    if (e is! Map) continue;
    final tags = (e['tags'] as Map?) ?? const {};
    if (e['type'] == 'way') {
      final base = parseMaxSpeed(tags['maxspeed']);
      final fwd = parseMaxSpeed(tags['maxspeed:forward']) ?? base;
      final bwd = parseMaxSpeed(tags['maxspeed:backward']) ?? base;
      if (fwd == null && bwd == null) continue;

      final geom = e['geometry'] as List?;
      if (geom == null || geom.length < 2) continue;

      final pts = <LatLng>[
        for (final g in geom)
          LatLng((g['lat'] as num).toDouble(), (g['lon'] as num).toDouble()),
      ];
      roads.add(Road(
        pts,
        limitForward: fwd ?? bwd!,
        limitBackward: bwd ?? fwd!,
        oneway: _parseOneway(tags['oneway']),
        motoLimit: parseMaxSpeed(tags['maxspeed:motorcycle']),
      ));
    } else if (e['type'] == 'node' && e['lat'] != null && e['lon'] != null) {
      final hw = tags['highway']?.toString();
      final ts = tags['traffic_sign']?.toString() ?? '';
      final isCamera = hw == 'speed_camera';
      final label = isCamera
          ? 'camera phạt nguội'
          : hw == 'stop'
              ? 'biển dừng lại'
              : hw == 'give_way'
                  ? 'biển nhường đường'
                  : ts.contains('city_limit')
                      ? 'biển khu đông dân cư'
                      : 'biển báo giao thông';
      alerts.add(Alert(
        '${e['id']}',
        LatLng((e['lat'] as num).toDouble(), (e['lon'] as num).toDouble()),
        label,
        isCamera,
        direction: parseDirection(tags['direction']),
      ));
    }
  }
  return Area(roads, alerts);
}

/// Chạy `parseArea` trên Isolate riêng (Mobile/Desktop) hoặc async (Web) để không đơ UI.
Future<Area> parseAreaInIsolate(String body) => compute(parseArea, body);

Future<Area> loadAreaOnline(LatLng c, {int radius = 1200}) async {
  final raw = await fetchAreaRaw(c, radius);
  return parseAreaInIsolate(raw);
}

/// Tìm danh sách địa điểm gợi ý (Autocomplete) ưu tiên gần [near].
Future<List<PlaceResult>> searchPlaces(String query, {LatLng? near}) async {
  final params = <String, String>{
    'q': query.trim(),
    'format': 'json',
    'limit': '5',
    'countrycodes': 'vn',
    'accept-language': 'vi',
  };
  if (near != null) {
    // Ưu tiên kết quả quanh vị trí hiện tại (~50km) nhưng không khóa cứng.
    const delta = 0.45;
    params['viewbox'] =
        '${near.longitude - delta},${near.latitude + delta},${near.longitude + delta},${near.latitude - delta}';
  }

  final uri = Uri.parse(nominatimUrl).replace(queryParameters: params);
  final res = await _httpClient
      .get(uri, headers: appHeaders)
      .timeout(const Duration(seconds: 15));
  if (res.statusCode != 200) throw Exception('Nominatim HTTP ${res.statusCode}');

  final list = jsonDecode(utf8.decode(res.bodyBytes)) as List;
  return [
    for (final item in list)
      PlaceResult(
        name: (item['display_name'] as String?) ?? query,
        pos: LatLng(
          double.parse(item['lat'].toString()),
          double.parse(item['lon'].toString()),
        ),
      ),
  ];
}

String _turnText(Map m) {
  const turns = {
    9: 'chếch phải',
    10: 'rẽ phải',
    11: 'ngoặt phải',
    12: 'quay đầu',
    13: 'quay đầu',
    14: 'ngoặt trái',
    15: 'rẽ trái',
    16: 'chếch trái',
  };
  final type = (m['type'] as num).toInt();
  if (type >= 4 && type <= 6) return 'đến nơi';
  final action = type == 26
      ? 'đi vào vòng xuyến, lối ra ${m['roundabout_exit_count'] ?? ''}'.trim()
      : turns[type] ?? 'đi tiếp';
  final names = m['street_names'] as List?;
  if (names == null || names.isEmpty) return action;
  return '$action vào ${names.first}';
}

/// Giải mã polyline độ chính xác 6 chữ số của Valhalla.
List<LatLng> decodePolyline6(String s) {
  final out = <LatLng>[];
  var i = 0, lat = 0, lon = 0;
  int next() {
    var shift = 0, value = 0, b = 0;
    do {
      b = s.codeUnitAt(i++) - 63;
      value |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    return (value & 1) != 0 ? ~(value >> 1) : value >> 1;
  }

  while (i < s.length) {
    lat += next();
    lon += next();
    out.add(LatLng(lat / 1e6, lon / 1e6));
  }
  return out;
}

Future<Trip> findRoute(
  LatLng from,
  LatLng to,
  Vehicle v, {
  String destinationName = '',
}) async {
  // motor_scooter tránh cao tốc; truck tránh đường cấm tải/cầu thấp; auto cho ô tô con.
  final costing = switch (v) {
    Vehicle.car => 'auto',
    Vehicle.truck => 'truck',
    Vehicle.moto || Vehicle.moped => 'motor_scooter',
  };
  final isScooter = v == Vehicle.moto || v == Vehicle.moped;
  final res = await _httpClient
      .post(
        Uri.parse(valhallaUrl),
        headers: {...appHeaders, 'Content-Type': 'application/json'},
        body: jsonEncode({
          'locations': [
            {'lat': from.latitude, 'lon': from.longitude},
            {'lat': to.latitude, 'lon': to.longitude},
          ],
          'costing': costing,
          if (isScooter)
            'costing_options': {
              costing: {
                'top_speed': v == Vehicle.moto ? 60 : 40,
                'use_primary': v == Vehicle.moto ? 0.8 : 0.4,
              }
            },
          'directions_type': 'maneuvers',
        }),
      )
      .timeout(const Duration(seconds: 20));
  if (res.statusCode != 200) throw Exception('Valhalla HTTP ${res.statusCode}');

  final trip = jsonDecode(utf8.decode(res.bodyBytes))['trip'];
  final legs = trip['legs'] as List?;
  if (legs == null || legs.isEmpty) throw Exception('Không có dữ liệu tuyến');
  final leg = legs[0];
  final points = decodePolyline6(leg['shape'] as String);
  final maneuvers = (leg['maneuvers'] as List?) ?? const [];

  final steps = <NavStep>[];
  for (final m in maneuvers) {
    final type = (m['type'] as num).toInt();
    if (type <= 3 || type == 27) continue;
    final idx = ((m['begin_shape_index'] as num).toInt())
        .clamp(0, points.length - 1);
    steps.add(NavStep(points[idx], _turnText(m as Map), shapeIndex: idx));
  }

  return Trip(
    points,
    steps,
    (trip['summary']['length'] as num).toDouble(),
    (trip['summary']['time'] as num).toDouble() / 60,
    destinationName: destinationName,
  );
}

String encodeTrip(Trip t, LatLng goal, int vehicle) => jsonEncode({
      'p': [
        for (final p in t.points) [p.latitude, p.longitude]
      ],
      's': [
        for (final s in t.steps)
          [s.pos.latitude, s.pos.longitude, s.text, s.shapeIndex]
      ],
      'km': t.km,
      'min': t.minutes,
      'name': t.destinationName,
      'goal': [goal.latitude, goal.longitude],
      'v': vehicle,
    });

({Trip trip, LatLng goal, Vehicle vehicle}) decodeSavedTrip(String raw) {
  final j = jsonDecode(raw) as Map<String, dynamic>;
  LatLng ll(List c) => LatLng((c[0] as num).toDouble(), (c[1] as num).toDouble());
  final pts = [for (final c in j['p'] as List) ll(c as List)];
  final steps = [
    for (final s in j['s'] as List)
      NavStep(
        ll(s as List),
        s[2] as String,
        shapeIndex: s.length > 3 ? (s[3] as num).toInt() : 0,
      ),
  ];
  final trip = Trip(
    pts,
    steps,
    (j['km'] as num).toDouble(),
    (j['min'] as num).toDouble(),
    destinationName: (j['name'] as String?) ?? '',
  );
  return (
    trip: trip,
    goal: ll(j['goal'] as List),
    vehicle: Vehicle.values[(j['v'] as num).toInt()],
  );
}
