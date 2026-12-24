import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../core/audio_queue.dart';
import '../core/geo_utils.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/community_store.dart';
import '../services/offline_store.dart';
import '../services/places_store.dart';
import '../services/route_simulator.dart';
import '../services/trip_log_store.dart';

/// Bộ điều khiển trung tâm quản lý GPS, dẫn đường A → B, chế độ 3D,
/// biểu tượng xe tùy biến, cảnh báo cộng đồng, giả lập và nhật ký chuyến đi.
class NavigationController extends ChangeNotifier {
  NavigationController({
    AudioQueue? audio,
    OfflineStore? store,
    PlacesStore? places,
    TripLogStore? tripLogs,
    CommunityStore? community,
    RouteSimulator? simulator,
  })  : audio = audio ?? AudioQueue(),
        store = store ?? OfflineStore(),
        places = places ?? PlacesStore(),
        tripLogs = tripLogs ?? TripLogStore(),
        community = community ?? CommunityStore(),
        simulator = simulator ?? RouteSimulator();

  final AudioQueue audio;
  final OfflineStore store;
  final PlacesStore places;
  final TripLogStore tripLogs;
  final CommunityStore community;
  final RouteSimulator simulator;

  StreamSubscription<Position>? _gpsSub;
  bool _disposed = false;

  bool storeReady = false;
  bool loadingArea = false;
  bool followUser = true;
  bool headingUp = true;
  bool hasHeading = false;

  /// Chế độ phối cảnh 3D khi lái xe (mặc định bật để thấy tòa nhà 3D nổi khối).
  bool is3dMode = true;

  /// True = hiển thị biểu tượng Xe (Moto/50cc/Ô tô/Xe tải), False = Mũi tên dẫn đường.
  bool useVehicleIcon = true;

  /// Dung sai cảnh báo vượt tốc độ (+0, +3, +5 km/h).
  int overspeedTolerance = 0;

  /// Khoảng cách báo trước camera / biển báo (300, 400, 600 m).
  int alertDistanceMeters = 400;

  /// Tốc độ chạy giả lập Demo (km/h).
  double simSpeedKmh = 58;

  LatLng? me;
  LatLng? _prevGpsPos;
  DateTime? _prevGpsTime;
  double _smoothSpeedKmh = 0;
  LatLng? _lastCamPos;
  double _lastCamHeading = -999;
  LatLng? _loadedAt;
  LatLng? origin; // Điểm đi A (null = đi từ vị trí hiện tại)
  LatLng? goal;   // Điểm đến B
  double heading = 0;
  Vehicle vehicle = Vehicle.moto;
  int speed = 0;
  int? limit;

  Area area = Area(const [], const []);
  Trip? trip;
  int stepIdx = 0;
  int? _polylineIdx;
  double? remainingMeters;

  final Set<String> _said = {};
  String notice = 'Đang tìm GPS…';
  String? activeWarning;

  DateTime _lastLoad = DateTime(0);
  DateTime _lastOver = DateTime(0);
  DateTime _lastLimitAnnounce = DateTime(0);
  DateTime _lastRoute = DateTime(0);

  // Thống kê chuyến đi đang chạy
  DateTime? _sessionStart;
  LatLng? _lastTrackedPos;
  double _sessionMeters = 0;
  int _sessionMaxSpeed = 0;
  int _sessionOverspeeds = 0;

  void Function(String message)? onToast;
  void Function(LatLng center, double zoom, double rotationDeg)? onCameraFollow;
  void Function(List<LatLng> points)? onFitRouteBounds;

  bool get isOverspeed =>
      limit != null && speed > (limit! + overspeedTolerance);
  bool get isSimulating => simulator.isRunning;
  List<CommunityReport> get communityReports => community.activeReports;

  String get currentInstruction {
    final t = trip;
    if (t == null) return '';
    return stepIdx < t.steps.length ? t.steps[stepIdx].text : 'Đã đến nơi';
  }

  String formatRemaining() {
    final t = trip;
    if (t == null) return '';
    final remM = remainingMeters ?? (t.km * 1000);
    final remKm = (remM / 1000).clamp(0.0, 9999.0);
    final remMin = (remM / t.metersPerMinute).clamp(0.0, 9999.0).round();
    final distText =
        remM < 1000 ? '${remM.round()} m' : '${remKm.toStringAsFixed(1)} km';
    return 'Còn $distText • ~$remMin phút';
  }

  double adaptiveZoom(int kmh) {
    final base = kmh < 30 ? 17.0 : (kmh < 60 ? 16.2 : 15.2);
    return is3dMode ? base + 0.35 : base;
  }

  Future<void> init() async {
    await WakelockPlus.enable().catchError((_) {});
    await Future.wait([
      store.init(),
      places.init(),
      tripLogs.init(),
      community.init(),
    ]);
    if (_disposed) return;
    storeReady = true;
    notifyListeners();

    store.autoUpdate();
    await audio.init();

    final prefs = await SharedPreferences.getInstance();
    final vIdx =
        (prefs.getInt('vehicle') ?? 0).clamp(0, Vehicle.values.length - 1);
    vehicle = Vehicle.values[vIdx];
    is3dMode = prefs.getBool('mode_3d') ?? true;
    useVehicleIcon = prefs.getBool('use_vehicle_icon') ?? true;
    overspeedTolerance = prefs.getInt('overspeed_tol') ?? 0;
    alertDistanceMeters = prefs.getInt('alert_dist') ?? 400;
    simSpeedKmh = prefs.getDouble('sim_speed') ?? 58;
    notifyListeners();

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        notice = 'Chưa có GPS • Dùng tìm đường A→B hoặc bấm Play Demo';
        notifyListeners();
        return;
      }

      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        notice = 'Chưa cấp quyền vị trí • Dùng A→B hoặc bấm Play Demo';
        notifyListeners();
        return;
      }
    } catch (_) {
      notice = 'Chưa có quyền GPS • Dùng tìm đường A→B hoặc bấm Play Demo';
      notifyListeners();
      return;
    }

    final LocationSettings settings = switch (defaultTargetPlatform) {
      TargetPlatform.iOS => AppleSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          activityType: ActivityType.automotiveNavigation,
          allowBackgroundLocationUpdates: true,
          showBackgroundLocationIndicator: true,
          pauseLocationUpdatesAutomatically: false,
        ),
      TargetPlatform.android => AndroidSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          intervalDuration: const Duration(seconds: 1),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationTitle: 'Lái Xe An Toàn',
            notificationText: 'Đang dẫn đường và cảnh báo tốc độ',
            enableWakeLock: true,
          ),
        ),
      _ => const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          distanceFilter: 2,
        ),
    };

    _gpsSub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (pos) {
        if (!simulator.isRunning) onMove(pos);
      },
      onError: (_) {
        if (!_disposed && !simulator.isRunning) {
          notice = 'Mất tín hiệu GPS… đang kết nối lại';
          notifyListeners();
        }
      },
    );
  }

  /// Xử lý mỗi mẫu vị trí mới (GPS thật hoặc RouteSimulator / Unit Test).
  void onMove(Position pos, {DateTime? nowOverride}) {
    if (_disposed) return;
    if (me != null && pos.accuracy > 35) return;

    final here = LatLng(pos.latitude, pos.longitude);
    final now = nowOverride ?? DateTime.now();

    // Tính tốc độ thực tế của xe: ưu tiên cảm biến GPS `pos.speed`;
    // nếu trình duyệt (Safari/Web) trả speed <= 0 thì tự tính từ quãng đường / thời gian giữa 2 mẫu GPS thật.
    double rawKmh = pos.speed > 0.3 ? (pos.speed.clamp(0, 100) * 3.6) : 0.0;
    double? computedBearing;

    if (_prevGpsPos != null && _prevGpsTime != null && !simulator.isRunning) {
      final dtSec = now.difference(_prevGpsTime!).inMilliseconds / 1000.0;
      if (dtSec >= 0.4 && dtSec <= 10.0) {
        final movedM = dist.as(LengthUnit.Meter, _prevGpsPos!, here);
        if (movedM >= 2.5 && movedM < 500) {
          computedBearing = (dist.bearing(_prevGpsPos!, here) + 360) % 360;
          if (rawKmh <= 0) {
            rawKmh = ((movedM / dtSec) * 3.6).clamp(0.0, 180.0);
          }
        }
      }
    }
    _prevGpsPos = here;
    _prevGpsTime = now;

    // Làm mượt tốc độ để đồng hồ không bị nhảy số đột ngột do nhiễu GPS.
    if (simulator.isRunning) {
      _smoothSpeedKmh = rawKmh;
    } else if (rawKmh < 1.5) {
      _smoothSpeedKmh = 0;
    } else {
      _smoothSpeedKmh =
          _smoothSpeedKmh == 0 ? rawKmh : (_smoothSpeedKmh * 0.35 + rawKmh * 0.65);
    }
    final kmh = _smoothSpeedKmh.round();

    if (kmh > 3) {
      if (pos.heading >= 0 && pos.heading <= 360 && !pos.heading.isNaN && pos.speed > 0.3) {
        heading = pos.heading;
        hasHeading = true;
      } else if (computedBearing != null) {
        heading = computedBearing;
        hasHeading = true;
      }
    }

    if (_sessionStart != null) {
      if (_lastTrackedPos != null) {
        final d = dist.as(LengthUnit.Meter, _lastTrackedPos!, here);
        if (d < 500) _sessionMeters += d;
      }
      _lastTrackedPos = here;
      if (kmh > _sessionMaxSpeed) _sessionMaxSpeed = kmh;
    }

    var newLimit = area.limitAt(
      here,
      heading,
      vehicle,
      hasHeading: hasHeading,
    );

    // Ưu tiên biển tốc độ do cộng đồng báo trong bán kính 60m nếu OSM thiếu dữ liệu.
    for (final r in communityReports) {
      if (r.type == ReportType.speedLimit &&
          r.speedLimit != null &&
          dist(here, r.pos) < 60) {
        newLimit = vehicle == Vehicle.moped
            ? (r.speedLimit! < 40 ? r.speedLimit! : 40)
            : (vehicle == Vehicle.moto
                ? (r.speedLimit! < 70 ? r.speedLimit! : 70)
                : r.speedLimit!);
        break;
      }
    }

    // Thông báo giọng nói khi đi vào đoạn đường có giới hạn tốc độ mới (giống Vietmap Live).
    final prevLimit = limit;
    if (kmh >= 15 &&
        newLimit != null &&
        prevLimit != null &&
        newLimit != prevLimit &&
        now.difference(_lastLimitAnnounce).inSeconds >= 10) {
      _lastLimitAnnounce = now;
      audio.enqueue(
        'Giới hạn tốc độ mới $newLimit ki lô mét trên giờ',
        priority: SpeechPriority.high,
      );
    }

    me = here;
    speed = kmh;
    limit = newLimit;
    notice = simulator.isRunning ? 'Đang chạy giả lập (Demo)' : '';

    if (followUser) {
      final movedEnough = _lastCamPos == null ||
          dist.as(LengthUnit.Meter, _lastCamPos!, here) >= 3.0;
      final bearing = (headingUp && hasHeading) ? heading : 0.0;
      final turnedEnough = angleDiff(_lastCamHeading, bearing) >= 4.0;
      if (movedEnough || turnedEnough) {
        _lastCamPos = here;
        _lastCamHeading = bearing;
        final z = adaptiveZoom(kmh);
        onCameraFollow?.call(here, z, bearing);
      }
    }

    if (!simulator.isRunning) {
      _refreshArea(here);
    }

    // 1. Cảnh báo vượt tốc độ (tính cả dung sai overspeedTolerance)
    if (newLimit != null &&
        kmh > (newLimit + overspeedTolerance) &&
        now.difference(_lastOver).inSeconds >= 8) {
      _lastOver = now;
      if (_sessionStart != null) _sessionOverspeeds++;
      HapticFeedback.heavyImpact();
      audio.enqueue(
        'Bạn đang vượt tốc độ. Giới hạn $newLimit',
        priority: SpeechPriority.critical,
      );
    }

    // 2. Cảnh báo camera, biển báo OSM và báo cáo cộng đồng phía trước
    String? nearestWarn;
    double nearestWarnDist = double.infinity;
    final nearby = [
      ...area.nearbyAlerts(here),
      for (final r in communityReports) r.toAlert(),
    ];
    for (final a in nearby) {
      final d = dist(here, a.pos);
      if (d < alertDistanceMeters) {
        final bearingToAlert = dist.bearing(here, a.pos);
        final ahead = !hasHeading || angleDiff(bearingToAlert, heading) < 40;
        final sameDir = a.direction == null ||
            !hasHeading ||
            angleDiff(a.direction!, heading) < 60;
        if (ahead && sameDir) {
          if (d < nearestWarnDist) {
            nearestWarnDist = d;
            final rounded = ((d / 10).round() * 10).clamp(10, alertDistanceMeters);
            nearestWarn = '${a.label} • ${rounded}m';
          }
          if (_said.add(a.id)) {
            final rounded = ((d / 10).round() * 10).clamp(10, alertDistanceMeters);
            audio.enqueue(
              'Phía trước $rounded mét có ${a.label}',
              priority:
                  a.isCamera ? SpeechPriority.critical : SpeechPriority.normal,
            );
          }
        }
      } else if (d > alertDistanceMeters + 400) {
        _said.remove(a.id);
      }
    }
    activeWarning = nearestWarn;

    // 3. Dẫn đường turn-by-turn
    _guide(here, now);
    notifyListeners();
  }

  void _guide(LatLng here, DateTime now) {
    final t = trip;
    if (t == null || t.points.length < 2) return;

    final match = projectOnPolyline(
      here,
      t.points,
      t.remainingFromVertex,
      hintIndex: _polylineIdx,
    );

    _polylineIdx = match.segmentIndex;
    remainingMeters = match.remainingMeters;

    var nextStep = stepIdx;
    while (nextStep < t.steps.length - 1 &&
        t.steps[nextStep].shapeIndex < match.segmentIndex) {
      nextStep++;
    }

    if (nextStep < t.steps.length) {
      final s = t.steps[nextStep];
      final d = dist(here, s.pos);
      if (d < 220 && _said.add('turn$nextStep')) {
        audio.enqueue('Sắp ${s.text}', priority: SpeechPriority.high);
      }
      if (d < 35 && nextStep < t.steps.length - 1) {
        nextStep++;
      }
    }
    stepIdx = nextStep;

    if (match.distanceMeters > 80 &&
        goal != null &&
        !simulator.isRunning &&
        now.difference(_lastRoute).inSeconds > 15) {
      _rerouteIfOnline();
    }
  }

  Future<void> _rerouteIfOnline() async {
    if (!await store.hasNetwork() || goal == null || me == null) return;
    final t = await previewRouteBetween(
      me!,
      goal!,
      destinationName: trip?.destinationName ?? '',
    );
    if (t != null) await beginTrip(t, from: me!, to: goal!);
  }

  Future<void> _refreshArea(LatLng here) async {
    if (!storeReady || loadingArea) return;
    loadingArea = true;
    try {
      final saved = await store.areaAt(here);
      if (_disposed) return;
      if (saved != null) {
        if (!identical(area, saved)) {
          area = saved;
          _loadedAt = null;
          notifyListeners();
        }
        return;
      }

      final moved = _loadedAt == null || dist(here, _loadedAt!) > 400;
      if (!moved || DateTime.now().difference(_lastLoad).inSeconds < 20) {
        return;
      }
      if (!await store.hasNetwork()) return;

      _lastLoad = DateTime.now();
      final a = await loadAreaOnline(here);
      if (_disposed) return;
      area = a;
      _loadedAt = here;
      notifyListeners();
    } catch (_) {
      // Bỏ qua lỗi tải nền.
    } finally {
      loadingArea = false;
    }
  }

  /// Tìm tuyến đường từ điểm A bất kỳ đến điểm B bất kỳ.
  Future<Trip?> previewRouteBetween(
    LatLng from,
    LatLng to, {
    String destinationName = '',
  }) async {
    try {
      return await findRoute(from, to, vehicle, destinationName: destinationName);
    } catch (_) {
      onToast?.call('Không tìm được đường A→B. Kiểm tra mạng rồi thử lại');
      return null;
    }
  }

  /// Tìm tuyến từ vị trí hiện tại tới điểm B.
  Future<Trip?> previewRoute(LatLng to, {String destinationName = ''}) async {
    if (me == null) {
      onToast?.call('Chưa có GPS — hãy dùng nút "A → B" để chọn cả điểm đi và điểm đến');
      return null;
    }
    return previewRouteBetween(me!, to, destinationName: destinationName);
  }

  /// Kích hoạt tuyến đường [readyTrip] (từ A đến B). Nếu [simulate] == true sẽ chạy giả lập luôn.
  Future<void> beginTrip(
    Trip readyTrip, {
    required LatLng from,
    required LatLng to,
    bool simulate = false,
    bool fitOverview = false,
  }) async {
    _lastRoute = DateTime.now();
    await store.saveTripJson(encodeTrip(readyTrip, to, vehicle.index));
    if (_disposed) return;

    origin = from;
    goal = to;
    trip = readyTrip;
    stepIdx = 0;
    _polylineIdx = 0;
    remainingMeters = readyTrip.km * 1000;
    _said.removeWhere((k) => k.startsWith('turn'));
    _startSessionStats();

    if (simulate) {
      followUser = true;
      notifyListeners();
      startSimulationOnTrip(readyTrip);
      return;
    }

    // Khi bấm "Bắt đầu đi (GPS)", luôn ưu tiên bám theo vị trí GPS thật của xe.
    // Nếu chỉ bấm "Xem tuyến" (fitOverview == true), zoom bao trọn toàn tuyến A → B.
    if (readyTrip.points.length >= 2 && !hasHeading) {
      heading = (dist.bearing(readyTrip.points[0], readyTrip.points[1]) + 360) % 360;
      hasHeading = true;
    }

    if (fitOverview) {
      followUser = false;
      notifyListeners();
      if (readyTrip.points.length >= 2) {
        onFitRouteBounds?.call(readyTrip.points);
      }
    } else {
      followUser = true;
      headingUp = true;
      notifyListeners();
      final focus = me ?? from;
      _lastCamPos = focus;
      _lastCamHeading = heading;
      onCameraFollow?.call(focus, adaptiveZoom(speed), heading);
      _refreshArea(focus);
    }

    audio.enqueue(
      'Bắt đầu dẫn đường, tổng ${readyTrip.km.toStringAsFixed(1)} ki lô mét',
      priority: SpeechPriority.high,
    );
  }

  void startSimulationOnTrip(Trip activeTrip, {double? speedKmh}) {
    if (activeTrip.points.length < 2) return;
    final targetSpeed = speedKmh ?? simSpeedKmh;
    _startSessionStats();
    headingUp = true;
    followUser = true;
    notifyListeners();

    onToast?.call('Đang chạy giả lập ${targetSpeed.round()} km/h dọc theo tuyến');
    simulator.start(
      activeTrip.points,
      speedKmh: targetSpeed,
      onPosition: onMove,
      onFinished: () async {
        await _finishSessionStats();
        if (_disposed) return;
        notice = '';
        notifyListeners();
        onToast?.call('Hoàn tất lộ trình giả lập (đã lưu vào Nhật ký)');
      },
    );
  }

  Future<void> loadSavedTrip() async {
    final raw = await store.loadTripJson();
    if (raw == null || raw.isEmpty) {
      onToast?.call('Chưa có tuyến nào được lưu');
      return;
    }
    try {
      final decoded = decodeSavedTrip(raw);
      if (_disposed) return;
      vehicle = decoded.vehicle;
      origin = decoded.trip.points.isNotEmpty ? decoded.trip.points.first : null;
      goal = decoded.goal;
      trip = decoded.trip;
      stepIdx = 0;
      _polylineIdx = 0;
      remainingMeters = decoded.trip.km * 1000;
      _said.removeWhere((k) => k.startsWith('turn'));
      _startSessionStats();
      notifyListeners();
      if (decoded.trip.points.length >= 2) {
        onFitRouteBounds?.call(decoded.trip.points);
      }
    } catch (_) {
      onToast?.call('Không đọc được tuyến đã lưu');
    }
  }

  Future<void> stopNavigation({bool saveLog = true}) async {
    if (simulator.isRunning) simulator.stop();
    if (saveLog) await _finishSessionStats();
    trip = null;
    origin = null;
    goal = null;
    remainingMeters = null;
    _polylineIdx = null;
    activeWarning = null;
    notice = '';
    notifyListeners();
  }

  void _startSessionStats() {
    _sessionStart = DateTime.now();
    _lastTrackedPos = me;
    _sessionMeters = 0;
    _sessionMaxSpeed = speed;
    _sessionOverspeeds = 0;
  }

  Future<void> _finishSessionStats() async {
    final start = _sessionStart;
    final t = trip;
    _sessionStart = null;
    _lastTrackedPos = null;
    if (start == null || _sessionMeters < 50) return;

    await tripLogs.add(TripRecord(
      startedAt: start,
      endedAt: DateTime.now(),
      destination: (t?.destinationName.isNotEmpty ?? false)
          ? t!.destinationName
          : 'Chuyến đi tự do',
      vehicle: vehicle,
      distanceKm: _sessionMeters / 1000.0,
      maxSpeedKmh: _sessionMaxSpeed,
      overspeedCount: _sessionOverspeeds,
    ));
  }

  Future<void> setVehicle(Vehicle v) async {
    vehicle = v;
    limit = me == null ? null : area.limitAt(me!, heading, v, hasHeading: hasHeading);
    notifyListeners();
    final startPos = origin ?? me;
    if (goal != null && startPos != null && !simulator.isRunning) {
      final t = await previewRouteBetween(
        startPos,
        goal!,
        destinationName: trip?.destinationName ?? '',
      );
      if (t != null) await beginTrip(t, from: startPos, to: goal!);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('vehicle', v.index);
  }

  Future<void> addCommunityReport({
    required ReportType type,
    int? speedLimit,
    String note = '',
    LatLng? at,
  }) async {
    final pos = at ?? me;
    if (pos == null) {
      onToast?.call('Chưa có vị trí để đánh dấu (hãy chạy Demo hoặc bật GPS)');
      return;
    }
    final report = CommunityReport(
      id: '${DateTime.now().millisecondsSinceEpoch}',
      type: type,
      pos: pos,
      createdAt: DateTime.now(),
      speedLimit: speedLimit,
      note: note,
    );
    final added = await community.addReport(report);
    if (!added) {
      onToast?.call('Đã có báo cáo ${type.label} ngay tại vị trí này');
      return;
    }
    _said.add(report.toAlert().id);
    notifyListeners();
    onToast?.call('Đã chia sẻ báo cáo: ${type.label}');
  }

  Future<void> voteCommunityReport(String id, {required bool confirm}) async {
    await community.vote(id, confirm: confirm);
    notifyListeners();
    onToast?.call(confirm ? 'Đã xác nhận vẫn còn' : 'Đã báo hết / không chính xác');
  }

  Future<void> deleteCommunityReport(String id) async {
    await community.remove(id);
    notifyListeners();
    onToast?.call('Đã xóa báo cáo');
  }

  void toggleSimulator() {
    if (simulator.isRunning) {
      simulator.stop();
      _finishSessionStats();
      notice = '';
      notifyListeners();
      onToast?.call('Đã dừng chế độ giả lập');
      return;
    }

    if (trip != null && trip!.points.length >= 2) {
      startSimulationOnTrip(trip!);
      return;
    }

    final demo = RouteSimulator.sampleDemo();
    origin = demo.trip.points.first;
    goal = demo.trip.points.last;
    trip = demo.trip;
    area = demo.area;
    stepIdx = 0;
    _polylineIdx = 0;
    remainingMeters = demo.trip.km * 1000;
    startSimulationOnTrip(demo.trip);
  }

  void showRouteOverview() {
    final t = trip;
    if (t == null || t.points.length < 2) return;
    followUser = false;
    notifyListeners();
    onFitRouteBounds?.call(t.points);
  }

  void setFollowUser(bool v) {
    if (followUser == v) return;
    followUser = v;
    notifyListeners();
  }

  /// Chủ động lấy vị trí GPS hiện tại (xin quyền nếu chưa cấp) để điền vào ô địa chỉ.
  Future<LatLng?> fetchCurrentGps() async {
    if (me != null) return me;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        onToast?.call('Hãy bật Dịch vụ định vị (GPS) trên điện thoại');
        return null;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        onToast?.call('Hãy cấp quyền vị trí cho trình duyệt / ứng dụng');
        return null;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      final loc = LatLng(pos.latitude, pos.longitude);
      me = loc;
      onCameraFollow?.call(loc, adaptiveZoom(0), 0);
      _refreshArea(loc);
      notifyListeners();
      return loc;
    } catch (_) {
      onToast?.call('Không lấy được tín hiệu GPS lúc này, thử lại ở nơi thoáng');
      return null;
    }
  }

  void recenter() {
    followUser = true;
    if (me != null) {
      final z = adaptiveZoom(speed);
      final bearing = (headingUp && hasHeading) ? heading : 0.0;
      onCameraFollow?.call(me!, z, bearing);
    }
    notifyListeners();
  }

  void toggleHeadingUp() {
    headingUp = !headingUp;
    if (me != null) {
      final z = adaptiveZoom(speed);
      final bearing = (headingUp && hasHeading) ? heading : 0.0;
      onCameraFollow?.call(me!, z, bearing);
    }
    notifyListeners();
  }

  Future<void> toggle3dMode() async {
    is3dMode = !is3dMode;
    if (is3dMode) {
      headingUp = true;
    }
    if (me != null && followUser) {
      final z = adaptiveZoom(speed);
      final bearing = (headingUp && hasHeading) ? heading : 0.0;
      onCameraFollow?.call(me!, z, bearing);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('mode_3d', is3dMode);
  }

  Future<void> toggleVehicleIcon() async {
    useVehicleIcon = !useVehicleIcon;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('use_vehicle_icon', useVehicleIcon);
    onToast?.call(
      useVehicleIcon
          ? 'Đã chuyển biểu tượng thành ${vehicle.label}'
          : 'Đã chuyển về mũi tên dẫn đường',
    );
  }

  void toggleVoice() {
    audio.enabled = !audio.enabled;
    if (!audio.enabled) {
      audio.clear();
    } else {
      // Đọc câu ngắn ngay trong thao tác chạm giúp mở khóa âm thanh TTS trên iOS Safari Web.
      audio.enqueue('Đã bật cảnh báo giọng nói', priority: SpeechPriority.high);
    }
    notifyListeners();
  }

  Future<void> setOverspeedTolerance(int kmh) async {
    overspeedTolerance = kmh;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('overspeed_tol', kmh);
  }

  Future<void> setAlertDistanceMeters(int meters) async {
    alertDistanceMeters = meters;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('alert_dist', meters);
  }

  Future<void> setSimSpeed(double kmh) async {
    simSpeedKmh = kmh;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('sim_speed', kmh);
  }

  @override
  void dispose() {
    _disposed = true;
    simulator.stop();
    _gpsSub?.cancel();
    audio.dispose();
    store.dispose();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }
}
