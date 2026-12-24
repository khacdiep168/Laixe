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
const _overpassBackupUrl = 'https://overpass.kumi.systems/api/interpreter';

const appHeaders = {'User-Agent': 'LaiXeAnToan/0.6 (https://laixeantoan.vn)'};

/// Trình duyệt Web cấm đặt header `User-Agent` trong Fetch API (gây lỗi CORS).
Map<String, String> get _safeHeaders => kIsWeb ? const {} : appHeaders;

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

/// Giới hạn tốc độ mặc định tại Việt Nam (Thông tư 38/2024/TT-BGTVT) khi OSM thiếu thẻ `maxspeed`.
({int car, int moto})? _defaultVietnamSpeedByHighway(dynamic highwayTag) {
  final hw = highwayTag?.toString().trim().toLowerCase() ?? '';
  return switch (hw) {
    'motorway' => (car: 100, moto: 70),
    'trunk' || 'trunk_link' => (car: 80, moto: 60),
    'primary' || 'primary_link' => (car: 60, moto: 50),
    'secondary' || 'secondary_link' => (car: 50, moto: 50),
    'tertiary' || 'tertiary_link' => (car: 50, moto: 50),
    'residential' || 'unclassified' || 'living_street' => (car: 40, moto: 40),
    _ => null,
  };
}

Future<String> fetchAreaRaw(LatLng c, int radius) async {
  final at = '(around:$radius,${c.latitude},${c.longitude})';
  // Lấy toàn bộ đường cơ giới (kể cả khi OSM chưa gắn maxspeed để áp dụng chuẩn VN)
  // kèm camera phạt nguội, biển dừng, nhường đường, đèn đỏ, khu dân cư.
  final q = '[out:json][timeout:30];('
      'way["highway"~"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential)\$"]$at;'
      'node["highway"~"^(speed_camera|stop|give_way|traffic_signals|crossing)\$"]$at;'
      'node["enforcement"="maxspeed"]$at;'
      'node["traffic_sign"]$at;'
      ');out geom;';

  for (final url in [overpassUrl, _overpassBackupUrl]) {
    try {
      final res = await _httpClient
          .post(Uri.parse(url), headers: _safeHeaders, body: {'data': q})
          .timeout(const Duration(seconds: 25));
      if (res.statusCode != 200) continue;
      final body = utf8.decode(res.bodyBytes);
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['remark'] != null) continue;
      return body;
    } catch (_) {
      // Thử máy chủ Overpass dự phòng tiếp theo.
    }
  }
  throw Exception('Không tải được dữ liệu Overpass');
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
      final explicitFwd = parseMaxSpeed(tags['maxspeed:forward']);
      final explicitBwd = parseMaxSpeed(tags['maxspeed:backward']);
      final hasExplicit = base != null || explicitFwd != null || explicitBwd != null;
      final fallback = _defaultVietnamSpeedByHighway(tags['highway']);
      final fwd = explicitFwd ?? base ?? fallback?.car;
      final bwd = explicitBwd ?? base ?? fallback?.car;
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
        motoLimit: parseMaxSpeed(tags['maxspeed:motorcycle']) ??
            (!hasExplicit ? fallback?.moto : null),
      ));
    } else if (e['type'] == 'node' && e['lat'] != null && e['lon'] != null) {
      final hw = tags['highway']?.toString();
      final ts = tags['traffic_sign']?.toString() ?? '';
      final isCamera = hw == 'speed_camera' || tags['enforcement'] == 'maxspeed';
      if (hw == 'traffic_signals' || hw == 'crossing') {
        // Chỉ lấy camera và biển báo quan trọng để tránh báo dày đặc đèn đỏ.
        continue;
      }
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
      .get(uri, headers: _safeHeaders)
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
/// Dùng phép toán số học `-((value >> 1) + 1)` thay cho `~` để tránh lỗi
/// unsigned 32-bit của JavaScript trên Flutter Web (dart2js).
List<LatLng> decodePolyline6(String s) {
  final out = <LatLng>[];
  var i = 0, lat = 0, lon = 0;
  int next() {
    var mult = 1, value = 0, b = 0;
    do {
      if (i >= s.length) break;
      b = s.codeUnitAt(i++) - 63;
      value += (b & 0x1f) * mult;
      mult *= 32;
    } while (b >= 0x20);
    final half = value ~/ 2;
    return (value % 2) != 0 ? -(half + 1) : half;
  }

  while (i < s.length) {
    lat += next();
    lon += next();
    final dLat = lat / 1e6;
    final dLon = lon / 1e6;
    if (dLat >= -90 && dLat <= 90 && dLon >= -180 && dLon <= 180) {
      out.add(LatLng(dLat, dLon));
    }
  }
  return out;
}

Future<Trip> findRoute(
  LatLng from,
  LatLng to,
  Vehicle v, {
  String destinationName = '',
}) async {
  try {
    return await _findRouteValhalla(
      from,
      to,
      v,
      destinationName: destinationName,
    );
  } catch (_) {
    // Dự phòng tự động sang OSRM (hỗ trợ CORS đầy đủ cho Safari/Web).
    return _findRouteOsrm(from, to, destinationName: destinationName);
  }
}

Future<Trip> _findRouteValhalla(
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
  final payload = {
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
  };

  // Trên Web dùng GET ?json=... để tránh CORS preflight bị chặn trên Safari/Chrome.
  final http.Response res;
  if (kIsWeb) {
    final uri = Uri.parse(valhallaUrl)
        .replace(queryParameters: {'json': jsonEncode(payload)});
    res = await _httpClient.get(uri).timeout(const Duration(seconds: 15));
  } else {
    res = await _httpClient
        .post(
          Uri.parse(valhallaUrl),
          headers: {...appHeaders, 'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 20));
  }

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

String _osrmTurnText(Map step) {
  final m = (step['maneuver'] as Map?) ?? const {};
  final type = m['type']?.toString() ?? '';
  final mod = m['modifier']?.toString() ?? '';
  final name = step['name']?.toString() ?? '';
  if (type == 'arrive') return 'đến nơi';
  final action = switch (type) {
    'roundabout' || 'rotary' =>
      'đi vào vòng xuyến, lối ra ${m['exit'] ?? ''}'.trim(),
    'uturn' => 'quay đầu',
    _ => switch (mod) {
        'right' => 'rẽ phải',
        'slight right' => 'chếch phải',
        'sharp right' => 'ngoặt phải',
        'left' => 'rẽ trái',
        'slight left' => 'chếch trái',
        'sharp left' => 'ngoặt trái',
        'uturn' => 'quay đầu',
        _ => 'đi tiếp',
      },
  };
  return name.isEmpty ? action : '$action vào $name';
}

Future<Trip> _findRouteOsrm(
  LatLng from,
  LatLng to, {
  String destinationName = '',
}) async {
  final uri = Uri.parse(
    'https://router.project-osrm.org/route/v1/driving/'
    '${from.longitude},${from.latitude};${to.longitude},${to.latitude}'
    '?overview=full&geometries=geojson&steps=true',
  );
  final res = await _httpClient
      .get(uri, headers: _safeHeaders)
      .timeout(const Duration(seconds: 20));
  if (res.statusCode != 200) throw Exception('OSRM HTTP ${res.statusCode}');

  final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  final routes = data['routes'] as List?;
  if (routes == null || routes.isEmpty) throw Exception('OSRM không có tuyến');
  final r = routes[0] as Map<String, dynamic>;
  final rawCoords = (r['geometry']?['coordinates'] as List?) ?? const [];
  final points = <LatLng>[
    for (final c in rawCoords)
      LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
  ];
  if (points.length < 2) throw Exception('OSRM không có tọa độ');
  final legs = (r['legs'] as List?) ?? const [];
  final rawSteps =
      legs.isNotEmpty ? ((legs[0]['steps'] as List?) ?? const []) : const [];

  final steps = <NavStep>[];
  for (final s in rawSteps) {
    final loc = (s['maneuver']?['location'] as List?);
    if (loc == null || loc.length < 2) continue;
    final pos = LatLng((loc[1] as num).toDouble(), (loc[0] as num).toDouble());
    // Tìm chỉ số gần nhất trên polyline cho bước rẽ OSRM.
    var bestIdx = 0;
    var bestD = double.infinity;
    for (var i = 0; i < points.length; i++) {
      final d = (points[i].latitude - pos.latitude).abs() +
          (points[i].longitude - pos.longitude).abs();
      if (d < bestD) {
        bestD = d;
        bestIdx = i;
      }
    }
    steps.add(NavStep(pos, _osrmTurnText(s as Map), shapeIndex: bestIdx));
  }

  return Trip(
    points,
    steps,
    ((r['distance'] as num).toDouble()) / 1000.0,
    ((r['duration'] as num).toDouble()) / 60.0,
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
