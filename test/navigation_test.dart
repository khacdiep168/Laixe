import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:lai_xe_an_toan/controllers/navigation_controller.dart';
import 'package:lai_xe_an_toan/core/geo_utils.dart';
import 'package:lai_xe_an_toan/models/models.dart';
import 'package:lai_xe_an_toan/services/api_service.dart';
import 'package:lai_xe_an_toan/services/community_store.dart';
import 'package:lai_xe_an_toan/services/route_simulator.dart';
import 'package:lai_xe_an_toan/services/trip_log_store.dart';

Position _pos(LatLng p, {double speedMs = 0, double heading = 0, double acc = 5}) =>
    Position(
      longitude: p.longitude,
      latitude: p.latitude,
      timestamp: DateTime.now(),
      accuracy: acc,
      altitude: 0,
      altitudeAccuracy: 5,
      heading: heading,
      headingAccuracy: 5,
      speed: speedMs,
      speedAccuracy: 1,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GeoUtils', () {
    test('angleDiff wraps around 360 degrees accurately', () {
      expect(angleDiff(350, 10), closeTo(20, 0.001));
      expect(angleDiff(10, 350), closeTo(20, 0.001));
      expect(angleDiff(0, 180), closeTo(180, 0.001));
      expect(angleDiff(90, 90), closeTo(0, 0.001));
    });

    test('segmentDistance returns near zero for point on segment', () {
      const a = LatLng(10.7700, 106.7000);
      const b = LatLng(10.7800, 106.7000);
      const mid = LatLng(10.7750, 106.7000);
      expect(segmentDistance(mid, a, b), lessThan(1.0));
    });

    test('projectOnPolyline tracks progress and remaining distance', () {
      const pts = [
        LatLng(10.7700, 106.7000),
        LatLng(10.7750, 106.7000),
        LatLng(10.7800, 106.7000),
      ];
      final rem = computeRemainingDistances(pts);
      final match = projectOnPolyline(
        const LatLng(10.7750, 106.7000),
        pts,
        rem,
        hintIndex: 0,
      );
      expect(match.distanceMeters, lessThan(2.0));
      expect(match.remainingMeters, greaterThan(450));
      expect(match.remainingMeters, lessThan(650));
    });
  });

  group('OSM MaxSpeed & Area Parser', () {
    test('parseMaxSpeed handles diverse OSM formats', () {
      expect(parseMaxSpeed('60'), 60);
      expect(parseMaxSpeed('50 km/h'), 50);
      expect(parseMaxSpeed('80 kph'), 80);
      expect(parseMaxSpeed('VN:urban'), 50);
      expect(parseMaxSpeed('VN:rural'), 80);
      expect(parseMaxSpeed('none'), isNull);
      expect(parseMaxSpeed('signals'), isNull);
    });

    test('parseArea supports maxspeed:forward/backward and oneway=-1', () {
      final raw = jsonEncode({
        'elements': [
          {
            'type': 'way',
            'tags': {
              'highway': 'primary',
              'maxspeed:forward': '80 km/h',
              'maxspeed:backward': '60',
              'oneway': 'no',
            },
            'geometry': [
              {'lat': 10.7700, 'lon': 106.7000},
              {'lat': 10.7800, 'lon': 106.7000},
            ],
          },
          {
            'type': 'node',
            'id': 12345,
            'lat': 10.7750,
            'lon': 106.7000,
            'tags': {'highway': 'speed_camera', 'direction': 'N'},
          },
        ],
      });

      final area = parseArea(raw);
      expect(area.roads.length, 1);
      expect(area.alerts.length, 1);
      expect(area.alerts.first.direction, 0.0);

      const pos = LatLng(10.7750, 106.7000);
      expect(area.limitAt(pos, 0, Vehicle.car), 80);
      expect(area.limitAt(pos, 0, Vehicle.truck), 70);
      expect(area.limitAt(pos, 0, Vehicle.moto), 70);
      expect(area.limitAt(pos, 0, Vehicle.moped), 40);
      expect(area.limitAt(pos, 180, Vehicle.car), 60);
      expect(area.limitAt(pos, 180, Vehicle.moto), 60);
      expect(area.limitAt(pos, 0, Vehicle.car, hasHeading: false), 80);
    });
  });

  group('TripRecord & Safety Score', () {
    test('calculates safetyScore, avgSpeedKmh, and JSON round-trip', () {
      final start = DateTime(2026, 12, 24, 9, 0, 0);
      final end = DateTime(2026, 12, 24, 9, 30, 0);
      final rec = TripRecord(
        startedAt: start,
        endedAt: end,
        destination: 'Sân bay Tân Sơn Nhất',
        vehicle: Vehicle.car,
        distanceKm: 15.0,
        maxSpeedKmh: 62,
        overspeedCount: 2,
      );
      expect(rec.safetyScore, 84);
      expect(rec.avgSpeedKmh, closeTo(30.0, 0.01));

      final restored = TripRecord.fromJson(jsonEncode(rec.toJson()));
      expect(restored, isNotNull);
      expect(restored!.destination, 'Sân bay Tân Sơn Nhất');
      expect(restored.safetyScore, 84);
      expect(restored.vehicle, Vehicle.car);
    });
  });

  group('NavigationController', () {
    test('detects overspeed, active camera warning, and advances turn step', () {
      final ctrl = NavigationController();
      ctrl.audio.enabled = false; // Tắt TTS trong môi trường unit test

      final demo = RouteSimulator.sampleDemo();
      ctrl.area = demo.area;
      ctrl.trip = demo.trip;
      ctrl.goal = demo.trip.points.last;

      // Xe đi hướng Đông Nam (~135°) tại pts[2] (cách camera ~218m < 400m) với 58 km/h (> giới hạn 50)
      final bearing = (dist.bearing(demo.trip.points[1], demo.trip.points[2]) + 360) % 360;
      ctrl.onMove(_pos(demo.trip.points[2], speedMs: 58 / 3.6, heading: bearing));

      expect(ctrl.speed, 58);
      expect(ctrl.limit, 50);
      expect(ctrl.isOverspeed, isTrue);
      expect(ctrl.activeWarning, isNotNull);
      expect(ctrl.activeWarning, contains('camera phạt nguội'));

      // Di chuyển qua bước rẽ đầu tiên (pts[2]) tới pts[4] -> stepIdx phải tự tăng
      ctrl.onMove(_pos(demo.trip.points[4], speedMs: 40 / 3.6, heading: bearing));
      expect(ctrl.stepIdx, greaterThanOrEqualTo(1));
      expect(ctrl.isOverspeed, isFalse);

      ctrl.dispose();
    });
  });

  group('CommunityReport & Look-Ahead', () {
    test('cross-verification hides report when dismissals exceed confirmations', () {
      final r = CommunityReport(
        id: 'r1',
        type: ReportType.speedLimit,
        pos: const LatLng(10.7769, 106.7009),
        createdAt: DateTime(2026, 12, 24),
        speedLimit: 60,
        confirmations: 1,
        dismissals: 1,
      );
      expect(r.isExpired, isFalse);
      r.dismissals = 2;
      expect(r.isExpired, isTrue);

      final restored = CommunityReport.fromJson(r.toJson());
      expect(restored, isNotNull);
      expect(restored!.speedLimit, 60);
      expect(restored.type, ReportType.speedLimit);
    });

    test('offsetPoint shifts coordinate forward along bearing', () {
      const origin = LatLng(10.7700, 106.7000);
      final ahead = offsetPoint(origin, 0, 100); // 100m về hướng Bắc
      expect(ahead.latitude, greaterThan(origin.latitude));
      expect(dist.as(LengthUnit.Meter, origin, ahead), closeTo(100, 2));
    });

    test('decodePolyline6 handles negative deltas safely across VM and Web JS', () {
      // Đoạn shape thực tế hoàn chỉnh từ Valhalla (Mộc Bài -> TP.HCM, có cả delta âm và dương)
      const sample = 'm~acTqikoiEAC~FiBfEtPbAbBnAhA';
      final pts = decodePolyline6(sample);
      expect(pts.length, greaterThanOrEqualTo(5));
      for (final p in pts) {
        expect(p.latitude, inInclusiveRange(10.0, 12.0));
        expect(p.longitude, inInclusiveRange(105.0, 108.0));
      }
      final rem = computeRemainingDistances(pts);
      // Đoạn mẫu ngắn < 5 km, tuyệt đối không bao giờ nhảy hàng triệu km.
      expect(rem.first, greaterThan(10));
      expect(rem.first, lessThan(5000));
    });

    test('computes real vehicle speed & heading from GPS fixes when pos.speed is 0', () {
      final ctrl = NavigationController();
      ctrl.audio.enabled = false;
      final t0 = DateTime(2026, 12, 24, 12, 0, 0);
      final t1 = t0.add(const Duration(seconds: 2));

      // Di chuyển ~22.2m về hướng Bắc trong 2 giây => ~40 km/h, heading ~0°
      ctrl.onMove(_pos(const LatLng(10.7700, 106.7000), speedMs: 0), nowOverride: t0);
      ctrl.onMove(_pos(const LatLng(10.7702, 106.7000), speedMs: 0), nowOverride: t1);

      expect(ctrl.speed, inInclusiveRange(35, 45));
      expect(ctrl.hasHeading, isTrue);
      expect(angleDiff(ctrl.heading, 0), lessThan(5));
      ctrl.dispose();
    });

    test('parseArea infers Vietnam default speed limits when OSM maxspeed is missing', () {
      final raw = jsonEncode({
        'elements': [
          {
            'type': 'way',
            'tags': {'highway': 'trunk'},
            'geometry': [
              {'lat': 11.0700, 'lon': 106.2000},
              {'lat': 11.0800, 'lon': 106.2000},
            ],
          },
        ],
      });
      final area = parseArea(raw);
      expect(area.roads.length, 1);
      const pos = LatLng(11.0750, 106.2000);
      expect(area.limitAt(pos, 0, Vehicle.car), 80);
      expect(area.limitAt(pos, 0, Vehicle.moto), 60);
      expect(area.limitAt(pos, 0, Vehicle.truck), 70);
      expect(area.limitAt(pos, 0, Vehicle.moped), 40);
    });

    test('overspeedTolerance suppresses minor exceedances until threshold', () {
      final ctrl = NavigationController();
      ctrl.audio.enabled = false;
      ctrl.overspeedTolerance = 5;
      ctrl.limit = 50;
      ctrl.speed = 54;
      expect(ctrl.isOverspeed, isFalse);
      ctrl.speed = 56;
      expect(ctrl.isOverspeed, isTrue);
      ctrl.dispose();
    });
  });
}
