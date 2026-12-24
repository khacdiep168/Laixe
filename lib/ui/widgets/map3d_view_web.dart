import 'dart:convert';
import 'dart:js_interop';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:web/web.dart' as web;
import '../../controllers/navigation_controller.dart';
import '../../models/models.dart';
import '../../services/community_store.dart';
import 'community_sheets.dart';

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

/// Phiên bản Web của Map3dView: nhúng trực tiếp `assets/map3d.html` (MapLibre GL WebGL 3D)
/// qua iframe giúp Safari iPhone 16 Pro Max và trình duyệt PC hiển thị tòa nhà 3D nổi khối mượt 60fps.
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
  web.HTMLIFrameElement? _iframe;
  late final JSFunction _msgListener;
  bool _mapJsReady = false;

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
    _msgListener = ((web.MessageEvent ev) {
      _handleJsMessage(ev.data.dartify());
    }).toJS;
    web.window.addEventListener('message', _msgListener);
  }

  void _post(Map<String, dynamic> payload) {
    final win = _iframe?.contentWindow;
    if (win == null) return;
    win.postMessage(jsonEncode(payload).toJS, '*'.toJS);
  }

  void _bindBridge() {
    widget.bridge._onCamera = (center, zoom, bearing, is3d, animate) {
      if (!_mapJsReady) return;
      _post({
        'cmd': 'setCamera',
        'lat': center.latitude,
        'lon': center.longitude,
        'zoom': zoom,
        'bearing': bearing,
        'pitch': is3d ? 62.0 : 0.0,
        'animate': animate,
      });
    };

    widget.bridge._onFitBounds = (points) {
      if (!_mapJsReady || points.length < 2) return;
      _post({
        'cmd': 'fitRouteBounds',
        'coords': [
          for (final p in points) [p.longitude, p.latitude]
        ],
      });
    };

    widget.bridge._onGetCenter = () async =>
        widget.controller.me ?? const LatLng(10.7769, 106.7009);
  }

  void _handleJsMessage(dynamic message) {
    try {
      final data = message is String
          ? jsonDecode(message) as Map<String, dynamic>
          : (message is Map ? Map<String, dynamic>.from(message) : null);
      if (data == null) return;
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
    if (oldWidget.isDark != widget.isDark) _syncToMap();
  }

  void _syncToMap() {
    if (!_mapJsReady) return;
    final c = widget.controller;

    if (_lastDark != widget.isDark) {
      _lastDark = widget.isDark;
      _post({'cmd': 'setNightMode', 'night': widget.isDark});
    }

    if (_last3d != c.is3dMode) {
      _last3d = c.is3dMode;
      _post({'cmd': 'set3dMode', 'enabled': c.is3dMode});
    }

    if (!identical(_lastTrip, c.trip) ||
        _lastOrigin != c.origin ||
        _lastGoal != c.goal) {
      _lastTrip = c.trip;
      _lastOrigin = c.origin;
      _lastGoal = c.goal;
      _post({
        'cmd': 'setRoute',
        'coords': c.trip == null
            ? <List<double>>[]
            : [for (final p in c.trip!.points) [p.longitude, p.latitude]],
        'origin':
            c.origin == null ? null : [c.origin!.longitude, c.origin!.latitude],
        'goal': c.goal == null ? null : [c.goal!.longitude, c.goal!.latitude],
      });
    }

    if (c.me != null) {
      _post({
        'cmd': 'setVehicle',
        'lat': c.me!.latitude,
        'lon': c.me!.longitude,
        'heading': c.heading,
        'vehicle': c.vehicle.name,
        'useIcon': c.useVehicleIcon,
        'headingUp': c.headingUp,
      });
    }

    final markerHash = Object.hash(
      c.area.alerts.length,
      c.communityReports.length,
      c.communityReports
          .map((r) => '${r.id}:${r.confirmations}:${r.dismissals}')
          .join(','),
    );
    if (markerHash != _lastMarkerHash) {
      _lastMarkerHash = markerHash;
      _post({
        'cmd': 'setMarkers',
        'alerts': [
          for (final a in c.area.alerts)
            {'lat': a.pos.latitude, 'lon': a.pos.longitude, 'isCamera': a.isCamera},
        ],
        'community': [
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
        ],
      });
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
    web.window.removeEventListener('message', _msgListener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView.fromTagName(
      tagName: 'iframe',
      onElementCreated: (Object element) {
        final iframe = element as web.HTMLIFrameElement;
        iframe.src = 'assets/assets/map3d.html';
        iframe.style.border = 'none';
        iframe.style.width = '100%';
        iframe.style.height = '100%';
        _iframe = iframe;
      },
    );
  }
}
