import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:webview_windows/webview_windows.dart';
import '../../controllers/navigation_controller.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../services/community_store.dart';
import '../../services/offline_store.dart';
import 'community_sheets.dart';
import 'vehicle_marker.dart';

/// Điều khiển camera bản đồ 3D (WebView MapLibre GL trên Windows, flutter_map fallback trên Mobile).
class Map3dBridge {
  void Function(LatLng center, double zoom, double bearing, bool is3d, bool animate)?
      _onCamera;
  void Function(List<LatLng> points)? _onFitBounds;
  Future<LatLng?> Function()? _onGetCenter;

  void moveCamera(
    LatLng center,
    double zoom,
    double bearing, {
    required bool is3d,
    bool animate = true,
  }) =>
      _onCamera?.call(center, zoom, bearing, is3d, animate);

  void fitRouteBounds(List<LatLng> points) => _onFitBounds?.call(points);

  Future<LatLng?> getCenter() async => _onGetCenter?.call();
}

/// Widget bản đồ 3D thật (WebGL MapLibre GL + tòa nhà 3D OpenFreeMap trên Windows),
/// tự động fallback sang `flutter_map` trên các nền tảng khác.
class Map3dView extends StatefulWidget {
  const Map3dView({
    super.key,
    required this.controller,
    required this.bridge,
    required this.isDark,
    required this.onCommunityTap,
  });

  final NavigationController controller;
  final Map3dBridge bridge;
  final bool isDark;
  final void Function(CommunityReport report) onCommunityTap;

  @override
  State<Map3dView> createState() => _Map3dViewState();
}

class _Map3dViewState extends State<Map3dView> {
  bool get _useWebView3d =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  final _wv = WebviewController();
  final _fallbackMap = MapController();

  StreamSubscription<dynamic>? _msgSub;
  bool _wvReady = false;
  bool _mapJsReady = false;
  bool _fallbackReady = false;

  // Cache để chỉ gửi JS khi dữ liệu thực sự thay đổi
  Trip? _lastTrip;
  LatLng? _lastOrigin;
  LatLng? _lastGoal;
  bool? _last3d;
  bool? _lastDark;
  int _lastMarkerHash = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncToMap);
    _bindBridge();
    if (_useWebView3d) {
      _initWebView();
    }
  }

  void _bindBridge() {
    widget.bridge._onCamera = (center, zoom, bearing, is3d, animate) {
      if (_useWebView3d) {
        if (!_mapJsReady) return;
        final pitch = is3d ? 62.0 : 0.0;
        _wv.executeScript(
          'window.setCamera(${center.latitude}, ${center.longitude}, '
          '${zoom.toStringAsFixed(2)}, ${bearing.toStringAsFixed(1)}, '
          '${pitch.toStringAsFixed(1)}, ${animate ? 'true' : 'false'});',
        );
      } else if (_fallbackReady) {
        _fallbackMap.moveAndRotate(center, zoom, -bearing);
      }
    };

    widget.bridge._onFitBounds = (points) {
      if (points.length < 2) return;
      if (_useWebView3d) {
        if (!_mapJsReady) return;
        final coords = [
          for (final p in points) [p.longitude, p.latitude]
        ];
        _wv.executeScript('window.fitRouteBounds(${jsonEncode(coords)});');
      } else if (_fallbackReady) {
        _fallbackMap.rotate(0);
        _fallbackMap.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(points),
            padding: const EdgeInsets.fromLTRB(48, 170, 48, 170),
          ),
        );
      }
    };

    widget.bridge._onGetCenter = () async {
      if (_useWebView3d && _mapJsReady) {
        try {
          final raw = await _wv.executeScript('window.getMapCenter();');
          if (raw is String) {
            final clean = raw.startsWith('"') ? jsonDecode(raw) as String : raw;
            final j = jsonDecode(clean) as Map<String, dynamic>;
            return LatLng(
              (j['lat'] as num).toDouble(),
              (j['lon'] as num).toDouble(),
            );
          }
        } catch (_) {}
      } else if (_fallbackReady) {
        return _fallbackMap.camera.center;
      }
      return null;
    };
  }

  Future<void> _initWebView() async {
    try {
      await _wv.initialize();
      await _wv.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      _msgSub = _wv.webMessage.listen(_handleJsMessage);

      final html = await rootBundle.loadString('assets/map3d.html');
      await _wv.loadStringContent(html);
      if (mounted) setState(() => _wvReady = true);
    } catch (_) {
      // Nếu WebView2 gặp lỗi, giữ fallback an toàn.
    }
  }

  void _handleJsMessage(dynamic message) {
    try {
      final data = message is String
          ? jsonDecode(message) as Map<String, dynamic>
          : message as Map<String, dynamic>;
      final type = data['type'];
      if (type == 'ready') {
        _mapJsReady = true;
        _forceFullSync();
      } else if (type == 'user_drag') {
        widget.controller.setFollowUser(false);
      } else if (type == 'community_tap') {
        final id = data['id']?.toString();
        final match = widget.controller.communityReports
            .where((r) => r.id == id)
            .firstOrNull;
        if (match != null) widget.onCommunityTap(match);
      }
    } catch (_) {}
  }

  void _forceFullSync() {
    _lastTrip = null;
    _lastOrigin = null;
    _lastGoal = null;
    _last3d = null;
    _lastDark = null;
    _lastMarkerHash = -1;
    _syncToMap();
  }

  @override
  void didUpdateWidget(covariant Map3dView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isDark != widget.isDark) {
      _syncToMap();
    }
  }

  void _syncToMap() {
    if (!_useWebView3d || !_mapJsReady) return;
    final c = widget.controller;

    if (_lastDark != widget.isDark) {
      _lastDark = widget.isDark;
      _wv.executeScript('window.setNightMode(${widget.isDark});');
    }

    if (_last3d != c.is3dMode) {
      _last3d = c.is3dMode;
      _wv.executeScript('window.set3dMode(${c.is3dMode});');
    }

    if (!identical(_lastTrip, c.trip) ||
        _lastOrigin != c.origin ||
        _lastGoal != c.goal) {
      _lastTrip = c.trip;
      _lastOrigin = c.origin;
      _lastGoal = c.goal;
      final coords = c.trip == null
          ? <List<double>>[]
          : [for (final p in c.trip!.points) [p.longitude, p.latitude]];
      final orig =
          c.origin == null ? null : [c.origin!.longitude, c.origin!.latitude];
      final dest = c.goal == null ? null : [c.goal!.longitude, c.goal!.latitude];
      _wv.executeScript(
        'window.setRoute(${jsonEncode(coords)}, ${jsonEncode(orig)}, ${jsonEncode(dest)});',
      );
    }

    if (c.me != null) {
      _wv.executeScript(
        'window.setVehicle(${c.me!.latitude}, ${c.me!.longitude}, '
        '${c.heading.toStringAsFixed(1)}, "${c.vehicle.name}", '
        '${c.useVehicleIcon}, ${c.headingUp});',
      );
    }

    final markerHash = Object.hash(
      c.area.alerts.length,
      c.communityReports.length,
      c.communityReports.map((r) => '${r.id}:${r.confirmations}:${r.dismissals}').join(','),
    );
    if (markerHash != _lastMarkerHash) {
      _lastMarkerHash = markerHash;
      final alertsJson = [
        for (final a in c.area.alerts)
          {'lat': a.pos.latitude, 'lon': a.pos.longitude, 'isCamera': a.isCamera},
      ];
      final commJson = [
        for (final r in c.communityReports)
          {
            'id': r.id,
            'lat': r.pos.latitude,
            'lon': r.pos.longitude,
            'color': _hexColor(reportColor(r.type)),
            'badge': r.type == ReportType.speedLimit && r.speedLimit != null
                ? '${r.speedLimit}'
                : _emoji(r.type),
          },
      ];
      _wv.executeScript(
        'window.setMarkers(${jsonEncode(alertsJson)}, ${jsonEncode(commJson)});',
      );
    }
  }

  String _hexColor(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  String _emoji(ReportType t) => switch (t) {
        ReportType.camera => '📷',
        ReportType.speedLimit => '60',
        ReportType.trafficJam => '🚦',
        ReportType.accident => '💥',
        ReportType.flood => '🌊',
      };

  @override
  void dispose() {
    widget.controller.removeListener(_syncToMap);
    _msgSub?.cancel();
    if (_useWebView3d) _wv.dispose();
    _fallbackMap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_useWebView3d) {
      if (!_wvReady) {
        return const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text('Đang khởi động bản đồ 3D WebGL…'),
            ],
          ),
        );
      }
      return Webview(_wv);
    }

    // Fallback cho Android / iOS (flutter_map)
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (_, __) {
        final c = widget.controller;
        final t = c.trip;
        final tileLayer = TileLayer(
          urlTemplate: tileUrl,
          tileProvider: c.storeReady ? OfflineTiles(c.store) : null,
          userAgentPackageName: 'vn.laixeantoan.app',
        );
        return FlutterMap(
          mapController: _fallbackMap,
          options: MapOptions(
            initialCenter: const LatLng(10.7769, 106.7009),
            initialZoom: 15,
            onMapReady: () => _fallbackReady = true,
            onPositionChanged: (_, hasGesture) {
              if (hasGesture && c.followUser) c.setFollowUser(false);
            },
          ),
          children: [
            if (widget.isDark)
              ColorFiltered(colorFilter: AppThemes.darkMapFilter, child: tileLayer)
            else
              tileLayer,
            if (t != null)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: t.points,
                    strokeWidth: 8,
                    borderStrokeWidth: 2,
                    borderColor: Colors.white,
                    color: const Color(0xFF3B5BFF),
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                if (c.origin != null)
                  Marker(
                    point: c.origin!,
                    width: 30,
                    height: 30,
                    child: const Icon(Icons.trip_origin, color: Colors.blue),
                  ),
                if (c.goal != null)
                  Marker(
                    point: c.goal!,
                    width: 34,
                    height: 34,
                    child: const Icon(Icons.flag_circle, color: Colors.green, size: 32),
                  ),
                if (c.me != null)
                  Marker(
                    point: c.me!,
                    width: 58,
                    height: 58,
                    child: VehicleMarker(
                      vehicle: c.vehicle,
                      useVehicleIcon: c.useVehicleIcon,
                      is3dMode: c.is3dMode,
                      rotationRad: c.headingUp ? 0 : (c.heading * math.pi / 180),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
