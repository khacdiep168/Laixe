import 'dart:async';
import 'package:flutter/material.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import '../controllers/navigation_controller.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/community_store.dart';
import 'fine_lookup_page.dart';
import 'hud_page.dart';
import 'offline_page.dart';
import 'settings_page.dart';
import 'trip_log_page.dart';
import 'widgets/community_sheets.dart';
import 'widgets/map3d_view.dart';

class DrivePage extends StatefulWidget {
  const DrivePage({
    super.key,
    required this.themeMode,
    required this.isDark,
    required this.onCycleTheme,
  });

  final DriveThemeMode themeMode;
  final bool isDark;
  final VoidCallback onCycleTheme;

  @override
  State<DrivePage> createState() => _DrivePageState();
}

class _DrivePageState extends State<DrivePage> {
  final _ctrl = NavigationController();
  final _mapBridge = Map3dBridge();

  final _fromCtrl = TextEditingController();
  final _toCtrl = TextEditingController();
  final _fromFocus = FocusNode();
  final _toFocus = FocusNode();

  Timer? _searchDebounce;
  PlaceResult? _fromPlace;
  PlaceResult? _toPlace;
  bool _editingFrom = false;
  bool _searching = false;
  bool _routing = false;
  bool _locatingGps = false;
  List<PlaceResult> _suggestions = [];

  @override
  void initState() {
    super.initState();
    _ctrl.onToast = _toast;
    _ctrl.onCameraFollow = (center, zoom, bearing) {
      _mapBridge.moveCamera(center, zoom, bearing, is3d: _ctrl.is3dMode);
    };
    _ctrl.onFitRouteBounds = (points) {
      _mapBridge.fitRouteBounds(points);
    };
    _fromFocus.addListener(() {
      if (_fromFocus.hasFocus && mounted) setState(() => _editingFrom = true);
    });
    _toFocus.addListener(() {
      if (_toFocus.hasFocus && mounted) setState(() => _editingFrom = false);
    });
    _ctrl.init();
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  void _onFieldChanged(String q, {required bool isFrom}) {
    _editingFrom = isFrom;
    if (isFrom) {
      _fromPlace = null;
    } else {
      _toPlace = null;
    }
    _searchDebounce?.cancel();
    if (q.trim().length < 2) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = []);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 420), () async {
      if (!mounted) return;
      setState(() => _searching = true);
      try {
        final results = await searchPlaces(q, near: _ctrl.me);
        if (!mounted) return;
        setState(() => _suggestions = results);
      } catch (_) {
        // Bỏ qua lỗi mạng khi gõ dở.
      } finally {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  void _pickSuggestion(PlaceResult p) {
    setState(() {
      if (_editingFrom) {
        _fromPlace = p;
        _fromCtrl.text = p.name;
        _fromFocus.unfocus();
        _toFocus.requestFocus();
      } else {
        _toPlace = p;
        _toCtrl.text = p.name;
        _toFocus.unfocus();
      }
      _suggestions = [];
    });
  }

  void _swapAB() {
    setState(() {
      final tmpP = _fromPlace;
      _fromPlace = _toPlace;
      _toPlace = tmpP;
      final tmpT = _fromCtrl.text;
      _fromCtrl.text = _toCtrl.text;
      _toCtrl.text = tmpT;
    });
  }

  /// Chọn vị trí GPS hiện tại điền trực tiếp vào ô Điểm đi (A) hoặc Điểm đến (B).
  Future<void> _useCurrentGps({required bool forFrom}) async {
    setState(() => _locatingGps = true);
    final loc = await _ctrl.fetchCurrentGps();
    if (!mounted) return;
    setState(() => _locatingGps = false);
    if (loc == null) return;

    final place = PlaceResult(name: 'Vị trí hiện tại của tôi (GPS)', pos: loc);
    setState(() {
      if (forFrom) {
        _fromPlace = place;
        _fromCtrl.text = place.name;
        _fromFocus.unfocus();
      } else {
        _toPlace = place;
        _toCtrl.text = place.name;
        _toFocus.unfocus();
      }
      _suggestions = [];
    });
    _toast('Đã chọn vị trí hiện tại theo GPS');
  }

  /// Tự động tìm tọa độ A và B (kể cả khi người dùng chỉ gõ chữ mà chưa bấm gợi ý) rồi dẫn đường theo GPS thật.
  Future<void> _executeRouteAB({required bool fitOverview}) async {
    _fromFocus.unfocus();
    _toFocus.unfocus();
    setState(() {
      _suggestions = [];
      _routing = true;
    });

    try {
      // 1. Xác định điểm đi (A)
      PlaceResult? from = _fromPlace;
      final fromText = _fromCtrl.text.trim();
      if (from == null) {
        if (fromText.isEmpty || fromText.startsWith('Vị trí hiện tại')) {
          final gps = await _ctrl.fetchCurrentGps();
          if (gps != null) {
            from = PlaceResult(name: 'Vị trí hiện tại của tôi (GPS)', pos: gps);
            _fromPlace = from;
            _fromCtrl.text = from.name;
          } else {
            _toast('Hãy nhập Điểm đi (A) hoặc cấp quyền GPS');
            return;
          }
        } else {
          final found = await searchPlaces(fromText, near: _ctrl.me);
          if (found.isEmpty) {
            _toast('Không tìm thấy Điểm đi (A): "$fromText"');
            return;
          }
          from = found.first;
          _fromPlace = from;
          _fromCtrl.text = from.name;
        }
      }

      // 2. Xác định điểm đến (B)
      PlaceResult? to = _toPlace;
      final toText = _toCtrl.text.trim();
      if (to == null) {
        if (toText.isEmpty) {
          _toast('Hãy nhập Điểm đến (B)');
          return;
        }
        final found = await searchPlaces(toText, near: from.pos);
        if (found.isEmpty) {
          _toast('Không tìm thấy Điểm đến (B): "$toText"');
          return;
        }
        to = found.first;
        _toPlace = to;
        _toCtrl.text = to.name;
      }

      await _ctrl.places.addHistory(to);
      final trip = await _ctrl.previewRouteBetween(
        from.pos,
        to.pos,
        destinationName: to.name,
      );
      if (trip == null || !mounted) return;

      await _ctrl.beginTrip(
        trip,
        from: from.pos,
        to: to.pos,
        simulate: false,
        fitOverview: fitOverview,
      );
    } catch (_) {
      _toast('Lỗi tìm đường A → B. Kiểm tra kết nối mạng rồi thử lại');
    } finally {
      if (mounted) setState(() => _routing = false);
    }
  }

  Future<void> _openCommunityReport() async {
    final input = await showCommunityReportSheet(context);
    if (input == null || !mounted) return;
    final pos = _ctrl.me ?? await _mapBridge.getCenter();
    await _ctrl.addCommunityReport(
      type: input.type,
      speedLimit: input.speedLimit,
      at: pos,
    );
  }

  Future<void> _openCommunityDetail(CommunityReport report) async {
    final res = await showCommunityDetailSheet(context, report);
    if (res == 'up') {
      await _ctrl.voteCommunityReport(report.id, confirm: true);
    } else if (res == 'down') {
      await _ctrl.voteCommunityReport(report.id, confirm: false);
    } else if (res == 'delete') {
      await _ctrl.deleteCommunityReport(report.id);
    }
  }

  Future<void> _openOffline() async {
    final openSaved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => OfflinePage(
          _ctrl.store,
          here: _ctrl.me,
          goal: _ctrl.goal,
        ),
      ),
    );
    if (openSaved == true && mounted) {
      await _ctrl.loadSavedTrip();
    }
  }

  Future<void> _openHud() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => HudPage(controller: _ctrl)),
    );
  }

  Future<void> _openTripLogs() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => TripLogPage(store: _ctrl.tripLogs)),
    );
  }

  Future<void> _openFineLookup() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const FineLookupPage()),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => SettingsPage(controller: _ctrl)),
    );
  }

  String _formatEtaClock(Trip t) {
    final remM = _ctrl.remainingMeters ?? (t.km * 1000);
    final remMin = (remM / t.metersPerMinute).clamp(0.0, 9999.0).round();
    final arrival = DateTime.now().add(Duration(minutes: remMin));
    final hh = arrival.hour.toString().padLeft(2, '0');
    final mm = arrival.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _formatRemainMinutes(Trip t) {
    final remM = _ctrl.remainingMeters ?? (t.km * 1000);
    final remMin = (remM / t.metersPerMinute).clamp(1.0, 9999.0).round();
    return '$remMin phút';
  }

  String _formatRemainDist(Trip t) {
    final remM = _ctrl.remainingMeters ?? (t.km * 1000);
    return remM < 1000
        ? '${remM.round()} m'
        : '${(remM / 1000).toStringAsFixed(1)} km';
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _fromCtrl.dispose();
    _toCtrl.dispose();
    _fromFocus.dispose();
    _toFocus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  /// Nút tròn trắng tối giản chuẩn Google Maps 3D.
  Widget _circleBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
    Color? iconColor,
    String? textLabel,
  }) {
    final bg = widget.isDark ? const Color(0xFF1E293B) : Colors.white;
    final fg = iconColor ?? (widget.isDark ? Colors.white : const Color(0xFF1F2937));
    return Tooltip(
      message: tooltip,
      child: Material(
        color: bg,
        shape: const CircleBorder(),
        elevation: 4,
        shadowColor: Colors.black38,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 46,
            height: 46,
            child: Center(
              child: textLabel != null
                  ? Text(
                      textLabel,
                      style: TextStyle(
                        color: fg,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    )
                  : Icon(icon, color: fg, size: 22),
            ),
          ),
        ),
      ),
    );
  }

  /// Cụm nhập trực tiếp Điểm đi (A) & Điểm đến (B) khi chưa bắt đầu dẫn đường.
  Widget _buildPlannerTopCard(NavigationController c) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Card(
          elevation: 6,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          TextField(
                            controller: _fromCtrl,
                            focusNode: _fromFocus,
                            textInputAction: TextInputAction.next,
                            onChanged: (q) => _onFieldChanged(q, isFrom: true),
                            decoration: InputDecoration(
                              hintText: c.me != null
                                  ? 'Điểm đi (A) — Mặc định: Vị trí hiện tại'
                                  : 'Nhập Điểm đi (A) hoặc bấm biểu tượng GPS',
                              prefixIcon: const Icon(
                                Icons.trip_origin,
                                color: Color(0xFF1E88E5),
                                size: 20,
                              ),
                              suffixIcon: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Lấy vị trí hiện tại (GPS)',
                                    icon: _locatingGps
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.my_location,
                                            color: Color(0xFF1E88E5),
                                            size: 20,
                                          ),
                                    onPressed: _locatingGps
                                        ? null
                                        : () => _useCurrentGps(forFrom: true),
                                  ),
                                  if (_fromCtrl.text.isNotEmpty)
                                    IconButton(
                                      icon: const Icon(Icons.clear, size: 18),
                                      onPressed: () {
                                        _fromCtrl.clear();
                                        setState(() => _fromPlace = null);
                                      },
                                    ),
                                ],
                              ),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _toCtrl,
                            focusNode: _toFocus,
                            textInputAction: TextInputAction.search,
                            onChanged: (q) => _onFieldChanged(q, isFrom: false),
                            onSubmitted: (_) => _executeRouteAB(fitOverview: false),
                            decoration: InputDecoration(
                              hintText: 'Nhập Điểm đến (B), VD: Sân bay Tân Sơn Nhất',
                              prefixIcon: const Icon(
                                Icons.location_on,
                                color: Color(0xFFE53935),
                                size: 22,
                              ),
                              suffixIcon: _toCtrl.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, size: 18),
                                      onPressed: () {
                                        _toCtrl.clear();
                                        setState(() => _toPlace = null);
                                      },
                                    )
                                  : null,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Đảo chiều A ↔ B',
                      icon: const Icon(Icons.swap_vert),
                      onPressed: _swapAB,
                    ),
                  ],
                ),
                if (_searching || _routing)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(),
                  ),
                if (_suggestions.isNotEmpty)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 170),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _suggestions.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final p = _suggestions[i];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.place_outlined, size: 20),
                          title: Text(
                            p.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => _pickSuggestion(p),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.route, size: 18),
                        label: const Text('Xem tuyến'),
                        onPressed: _routing
                            ? null
                            : () => _executeRouteAB(fitOverview: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.navigation, size: 18),
                        label: const Text('Bắt đầu đi (GPS)'),
                        onPressed: _routing
                            ? null
                            : () => _executeRouteAB(fitOverview: false),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        SegmentedButton<Vehicle>(
          style: SegmentedButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.surface,
          ),
          segments: [
            for (final v in Vehicle.values)
              ButtonSegment(value: v, label: Text(v.label)),
          ],
          selected: {c.vehicle},
          onSelectionChanged: (s) => c.setVehicle(s.first),
        ),
      ],
    );
  }

  IconData _turnIconFor(String text) {
    final t = text.toLowerCase();
    if (t.contains('đến nơi')) return Icons.flag;
    if (t.contains('quay đầu')) return Icons.u_turn_left;
    if (t.contains('vòng xuyến')) return Icons.roundabout_right;
    if (t.contains('ngoặt trái')) return Icons.turn_sharp_left;
    if (t.contains('chếch trái')) return Icons.turn_slight_left;
    if (t.contains('trái')) return Icons.turn_left;
    if (t.contains('ngoặt phải')) return Icons.turn_sharp_right;
    if (t.contains('chếch phải')) return Icons.turn_slight_right;
    if (t.contains('phải')) return Icons.turn_right;
    return Icons.straight;
  }

  /// Banner dẫn đường màu xanh ngọc đậm giống ảnh mẫu Google Maps 3D.
  Widget _buildNavBanner(NavigationController c) {
    final instr = c.currentInstruction;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0D6E5B),
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(blurRadius: 12, color: Colors.black38, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 14, 12),
            child: Row(
              children: [
                Icon(_turnIconFor(instr), color: Colors.white, size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        instr,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (c.activeWarning != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '⚠ ${c.activeWarning!}',
                            style: const TextStyle(
                              color: Color(0xFFFFF59D),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // Nút chọn nhanh loại xe ngay trên banner
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withAlpha(35),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    c.vehicle.label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Thanh gợi ý làn đường phía dưới banner (giống hình mẫu)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: const BoxDecoration(
              color: Color(0xFF095243),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(18)),
            ),
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.arrow_upward, color: Colors.white38, size: 20),
                SizedBox(width: 14),
                Icon(Icons.arrow_upward, color: Colors.white70, size: 20),
                SizedBox(width: 14),
                Icon(Icons.arrow_upward, color: Colors.white, size: 22),
                SizedBox(width: 14),
                Icon(Icons.turn_slight_right, color: Colors.white, size: 22),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Thẻ cảnh báo nổi bật khi vượt quá tốc độ hoặc sắp tới camera / biển báo.
  Widget _buildLiveAlertStrip(NavigationController c) {
    final alerts = <Widget>[];
    if (c.isOverspeed) {
      alerts.add(
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFD32F2F),
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [BoxShadow(blurRadius: 8, color: Colors.black38)],
          ),
          child: Row(
            children: [
              const Icon(Icons.gpp_maybe, color: Colors.white, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'VƯỢT TỐC ĐỘ! ${c.speed} / ${c.limit} km/h — Hãy giảm tốc',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (c.activeWarning != null) {
      alerts.add(
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: const Color(0xFFE65100),
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black26)],
          ),
          child: Row(
            children: [
              const Icon(Icons.photo_camera, color: Colors.white, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Phía trước: ${c.activeWarning!}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (alerts.isEmpty) return const SizedBox.shrink();
    return Column(mainAxisSize: MainAxisSize.min, children: alerts);
  }

  /// Cụm biển tốc độ vuông + tốc độ hiện tại (góc dưới trái giống ảnh mẫu).
  Widget _buildSpeedPill(NavigationController c) {
    final over = c.isOverspeed;
    return GestureDetector(
      onTap: _openHud,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: over
              ? Colors.red.shade700
              : (widget.isDark ? const Color(0xFF1E293B) : Colors.white),
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [BoxShadow(blurRadius: 8, color: Colors.black26)],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Biển giới hạn tốc độ viền đen/đỏ vuông bo góc
            Container(
              width: 42,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: c.limit != null ? Colors.red : Colors.black87,
                  width: 3,
                ),
              ),
              child: Text(
                c.limit?.toString() ?? '--',
                style: const TextStyle(
                  color: Colors.black,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${c.speed}',
                  style: TextStyle(
                    color: over
                        ? Colors.white
                        : (widget.isDark ? Colors.white : Colors.black87),
                    fontSize: 24,
                    height: 1.0,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  'km/h • HUD',
                  style: TextStyle(
                    color: over
                        ? Colors.white70
                        : (widget.isDark ? Colors.white60 : Colors.black54),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Thanh đáy hiển thị Thời gian còn lại (xanh lá) • Khoảng cách • ETA • Nút Thoát (giống ảnh mẫu).
  Widget _buildBottomNavBar(NavigationController c, Trip t) {
    final bg = widget.isDark ? const Color(0xFF1E293B) : Colors.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [BoxShadow(blurRadius: 10, color: Colors.black26)],
      ),
      child: Row(
        children: [
          IconButton.filledTonal(
            tooltip: 'Xem toàn tuyến A → B',
            icon: const Icon(Icons.alt_route),
            onPressed: c.showRouteOverview,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _formatRemainMinutes(t),
                  style: const TextStyle(
                    color: Color(0xFF0F9D58),
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '${_formatRemainDist(t)} • Dự kiến ${_formatEtaClock(t)}',
                  style: TextStyle(
                    color: widget.isDark ? Colors.white70 : Colors.black54,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFFDE8E8),
              foregroundColor: const Color(0xFFC81E1E),
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            ),
            onPressed: () => c.stopNavigation(),
            child: const Text(
              'Thoát',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (_, __) {
        final c = _ctrl;
        final t = c.trip;

        return Scaffold(
          body: Stack(
            children: [
              // Lớp nền: Bản đồ 3D WebGL thật (MapLibre GL + Tòa nhà 3D OpenFreeMap)
              Positioned.fill(
                child: Map3dView(
                  controller: c,
                  bridge: _mapBridge,
                  isDark: widget.isDark,
                  onCommunityTap: _openCommunityDetail,
                ),
              ),
              // Lớp điều khiển giao diện
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Stack(
                    children: [
                      // Trên cùng: Form A → B (khi chưa dẫn đường) hoặc Banner xanh ngọc + Thẻ cảnh báo vượt tốc độ/camera
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: PointerInterceptor(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              t == null
                                  ? _buildPlannerTopCard(c)
                                  : _buildNavBanner(c),
                              _buildLiveAlertStrip(c),
                            ],
                          ),
                        ),
                      ),
                      // Cột phải: Các nút tròn trắng tối giản chuẩn Google Maps 3D
                      Positioned(
                        right: 0,
                        bottom: t != null ? 92 : 12,
                        child: PointerInterceptor(
                          child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!c.followUser) ...[
                              _circleBtn(
                                icon: Icons.my_location,
                                tooltip: 'Về vị trí của tôi',
                                iconColor: const Color(0xFF1E88E5),
                                onTap: c.recenter,
                              ),
                              const SizedBox(height: 10),
                            ],
                            _circleBtn(
                              icon: c.headingUp ? Icons.explore : Icons.north,
                              iconColor: Colors.redAccent,
                              tooltip: c.headingUp
                                  ? 'Đang chạy thẳng theo đầu xe'
                                  : 'Đang khóa hướng Bắc',
                              onTap: c.toggleHeadingUp,
                            ),
                            const SizedBox(height: 10),
                            _circleBtn(
                              icon: Icons.threed_rotation,
                              textLabel: c.is3dMode ? '3D' : '2D',
                              iconColor: const Color(0xFF0D6E5B),
                              tooltip: c.is3dMode
                                  ? 'Đang xem 3D tòa nhà nổi'
                                  : 'Chuyển sang 3D',
                              onTap: c.toggle3dMode,
                            ),
                            const SizedBox(height: 10),
                            _circleBtn(
                              icon: c.useVehicleIcon
                                  ? (c.vehicle == Vehicle.truck
                                      ? Icons.local_shipping
                                      : (c.vehicle == Vehicle.car
                                          ? Icons.directions_car
                                          : Icons.two_wheeler))
                                  : Icons.navigation,
                              tooltip: c.useVehicleIcon
                                  ? 'Đang hiện biểu tượng Xe (bấm đổi Mũi tên)'
                                  : 'Đang hiện Mũi tên (bấm đổi Xe)',
                              onTap: c.toggleVehicleIcon,
                            ),
                            const SizedBox(height: 10),
                            _circleBtn(
                              icon: c.audio.enabled
                                  ? Icons.volume_up
                                  : Icons.volume_off,
                              tooltip: 'Bật / tắt giọng nói',
                              onTap: c.toggleVoice,
                            ),
                            const SizedBox(height: 10),
                            _circleBtn(
                              icon: Icons.warning_amber_rounded,
                              iconColor: const Color(0xFFD97706),
                              tooltip: 'Báo cáo cộng đồng (Camera, Kẹt xe, Tốc độ…)',
                              onTap: _openCommunityReport,
                            ),
                            const SizedBox(height: 10),
                            // Menu phụ: Tra cứu phạt nguội, Cài đặt, Ngày/Đêm, HUD, Nhật ký, Offline, Giả lập Test
                            PopupMenuButton<String>(
                              tooltip: 'Tiện ích khác',
                              onSelected: (val) {
                                if (val == 'fine') _openFineLookup();
                                if (val == 'settings') _openSettings();
                                if (val == 'theme') widget.onCycleTheme();
                                if (val == 'logs') _openTripLogs();
                                if (val == 'offline') _openOffline();
                                if (val == 'hud') _openHud();
                                if (val == 'sim') c.toggleSimulator();
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: 'fine',
                                  child: PointerInterceptor(
                                    child: const ListTile(
                                      dense: true,
                                      leading: Icon(Icons.policy_outlined),
                                      title: Text('Tra cứu phạt nguội (CSGT)'),
                                    ),
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'settings',
                                  child: PointerInterceptor(
                                    child: const ListTile(
                                      dense: true,
                                      leading: Icon(Icons.tune),
                                      title: Text('Cài đặt lái xe & tốc độ'),
                                    ),
                                  ),
                                ),
                                const PopupMenuDivider(),
                                PopupMenuItem(
                                  value: 'theme',
                                  child: PointerInterceptor(
                                    child: const ListTile(
                                      dense: true,
                                      leading: Icon(Icons.brightness_6),
                                      title: Text('Chế độ Ngày / Đêm'),
                                    ),
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'hud',
                                  child: PointerInterceptor(
                                    child: const ListTile(
                                      dense: true,
                                      leading: Icon(Icons.speed),
                                      title: Text('Chế độ HUD kính lái'),
                                    ),
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'logs',
                                  child: PointerInterceptor(
                                    child: const ListTile(
                                      dense: true,
                                      leading: Icon(Icons.history),
                                      title: Text('Nhật ký hành trình'),
                                    ),
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'offline',
                                  child: PointerInterceptor(
                                    child: const ListTile(
                                      dense: true,
                                      leading: Icon(Icons.download),
                                      title: Text('Bản đồ offline'),
                                    ),
                                  ),
                                ),
                                const PopupMenuDivider(),
                                PopupMenuItem(
                                  value: 'sim',
                                  child: PointerInterceptor(
                                    child: ListTile(
                                      dense: true,
                                      leading: Icon(
                                        c.isSimulating
                                            ? Icons.stop_circle_outlined
                                            : Icons.science_outlined,
                                      ),
                                      title: Text(
                                        c.isSimulating
                                            ? 'Dừng chạy thử giả lập'
                                            : 'Chạy thử giả lập (Test)',
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              child: IgnorePointer(
                                child: _circleBtn(
                                  icon: Icons.more_vert,
                                  tooltip: 'Tiện ích khác',
                                  onTap: () {},
                                ),
                              ),
                            ),
                          ],
                        ),
                        ),
                      ),
                      // Góc dưới trái: Biển tốc độ vuông + tốc độ hiện tại
                      Positioned(
                        left: 0,
                        bottom: t != null ? 92 : 12,
                        child: PointerInterceptor(
                          child: _buildSpeedPill(c),
                        ),
                      ),
                      // Đáy màn hình khi đang dẫn đường: Thanh Thời gian • Khoảng cách • Thoát
                      if (t != null)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 6,
                          child: PointerInterceptor(
                            child: _buildBottomNavBar(c, t),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
