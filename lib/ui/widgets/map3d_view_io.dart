import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:webview_flutter/webview_flutter.dart' as mobile_wv;
import 'package:webview_windows/webview_windows.dart' as win_wv;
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

/// Widget bản đồ 3D WebGL thật (MapLibre GL + Tòa nhà 3D OpenFreeMap)
/// chạy thống nhất trên cả **Windows (`webview_windows`)**, **iOS & Android (`webview_flutter`)**.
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
  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  win_wv.WebviewController? _winWv;
  mobile_wv.WebViewController? _mobileWv;
  StreamSubscription<dynamic>? _winMsgSub;

  bool _viewReady = false;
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
    if (_isWindows) {
      _initWindowsWebView();
    } else {
      _initMobileWebView();
    }
  }

  void _runJs(String script) {
    if (!_mapJsReady) return;
    if (_isWindows) {
      _winWv?.executeScript(script);
    } else {
      _mobileWv?.runJavaScript(script);
    }
  }

  void _bindBridge() {
    widget.bridge._onCamera = (center, zoom, bearing, is3d, animate) {
      final pitch = is3d ? 62.0 : 0.0;
      _runJs(
        'window.setCamera(${center.latitude}, ${center.longitude}, '
        '${zoom.toStringAsFixed(2)}, ${bearing.toStringAsFixed(1)}, '
        '${pitch.toStringAsFixed(1)}, ${animate ? 'true' : 'false'});',
      );
    };

    widget.bridge._onFitBounds = (points) {
      if (points.length < 2) return;
      final coords = [
        for (final p in points) [p.longitude, p.latitude]
      ];
      _runJs('window.fitRouteBounds(${jsonEncode(coords)});');
    };

    widget.bridge._onGetCenter = () async {
      if (!_mapJsReady) return null;
      try {
        final raw = _isWindows
            ? await _winWv?.executeScript('window.getMapCenter();')
            : await _mobileWv?.runJavaScriptReturningResult('window.getMapCenter();');
        if (raw is String) {
          final clean = raw.startsWith('"') ? jsonDecode(raw) as String : raw;
          final j = jsonDecode(clean) as Map<String, dynamic>;
          return LatLng(
            (j['lat'] as num).toDouble(),
            (j['lon'] as num).toDouble(),
          );
        }
      } catch (_) {}
      return null;
    };
  }

  Future<void> _initWindowsWebView() async {
    try {
      final wv = win_wv.WebviewController();
      _winWv = wv;
      await wv.initialize();
      await wv.setPopupWindowPolicy(win_wv.WebviewPopupWindowPolicy.deny);
      _winMsgSub = wv.webMessage.listen(_handleJsMessage);

      final html = await rootBundle.loadString('assets/map3d.html');
      await wv.loadStringContent(html);
      if (mounted) setState(() => _viewReady = true);
    } catch (_) {}
  }

  Future<void> _initMobileWebView() async {
    try {
      final wv = mobile_wv.WebViewController()
        ..setJavaScriptMode(mobile_wv.JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFFE9EEF3))
        ..addJavaScriptChannel(
          'FlutterMap',
          onMessageReceived: (msg) => _handleJsMessage(msg.message),
        );
      _mobileWv = wv;
      await wv.loadFlutterAsset('assets/map3d.html');
      if (mounted) setState(() => _viewReady = true);
    } catch (_) {}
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
    if (oldWidget.isDark != widget.isDark) _syncToMap();
  }

  void _syncToMap() {
    if (!_mapJsReady) return;
    final c = widget.controller;

    if (_lastDark != widget.isDark) {
      _lastDark = widget.isDark;
      _runJs('window.setNightMode(${widget.isDark});');
    }

    if (_last3d != c.is3dMode) {
      _last3d = c.is3dMode;
      _runJs('window.set3dMode(${c.is3dMode});');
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
      _runJs(
        'window.setRoute(${jsonEncode(coords)}, ${jsonEncode(orig)}, ${jsonEncode(dest)});',
      );
    }

    if (c.me != null) {
      _runJs(
        'window.setVehicle(${c.me!.latitude}, ${c.me!.longitude}, '
        '${c.heading.toStringAsFixed(1)}, "${c.vehicle.name}", '
        '${c.useVehicleIcon}, ${c.headingUp});',
      );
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
      _runJs(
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
    _winMsgSub?.cancel();
    _winWv?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_viewReady) {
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
    if (_isWindows && _winWv != null) {
      return win_wv.Webview(_winWv!);
    }
    if (_mobileWv != null) {
      return mobile_wv.WebViewWidget(controller: _mobileWv!);
    }
    return const SizedBox.shrink();
  }
}
