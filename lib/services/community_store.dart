import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/geo_utils.dart';
import '../models/models.dart';
import 'api_service.dart';

/// URL máy chủ cộng đồng tùy chỉnh. Truyền qua --dart-define=COMMUNITY_API_URL=...
const communityApiUrl = String.fromEnvironment('COMMUNITY_API_URL');

/// Cấu hình Supabase PostgREST mặc định (có thể ghi đè qua --dart-define hoặc trong Cài đặt).
const supabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: 'https://sjanyvewarxdjqapnvhn.supabase.co',
);
const supabaseAnonKey = String.fromEnvironment(
  'SUPABASE_ANON_KEY',
  defaultValue: 'sb_publishable_Qtu18v7xGrJalXDR-JTa0w_BFx67BYm',
);

bool get hasSupabaseBackend =>
    supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
bool get hasCommunityBackend =>
    hasSupabaseBackend || communityApiUrl.isNotEmpty;

enum ReportType { camera, speedLimit, trafficJam, accident, flood }

extension ReportTypeInfo on ReportType {
  String get label => switch (this) {
        ReportType.camera => 'Camera phạt nguội',
        ReportType.speedLimit => 'Biển giới hạn tốc độ',
        ReportType.trafficJam => 'Kẹt xe / Ùn tắc',
        ReportType.accident => 'Tai nạn / Chướng ngại',
        ReportType.flood => 'Ngập nước / Đường cấm',
      };

  String voiceLabel(int? speedLimitValue) => switch (this) {
        ReportType.camera => 'camera phạt nguội cộng đồng báo',
        ReportType.speedLimit => speedLimitValue != null
            ? 'biển giới hạn $speedLimitValue cộng đồng báo'
            : 'biển giới hạn tốc độ cộng đồng báo',
        ReportType.trafficJam => 'khu vực đang kẹt xe phía trước',
        ReportType.accident => 'tai nạn giao thông phía trước, hãy giảm tốc độ',
        ReportType.flood => 'đoạn đường ngập nước hoặc cấm đi phía trước',
      };
}

class CommunityReport {
  CommunityReport({
    required this.id,
    required this.type,
    required this.pos,
    required this.createdAt,
    this.speedLimit,
    this.note = '',
    this.confirmations = 1,
    this.dismissals = 0,
  });

  final String id;
  final ReportType type;
  final LatLng pos;
  final DateTime createdAt;
  final int? speedLimit;
  final String note;
  int confirmations;
  int dismissals;

  /// Ẩn báo cáo đã bị nhiều người xác nhận "Đã hết" (>= 2 lượt và nhiều hơn lượt xác nhận).
  bool get isExpired => dismissals >= 2 && dismissals >= confirmations;

  Alert toAlert() => Alert(
        'comm_$id',
        pos,
        type.voiceLabel(speedLimit),
        type == ReportType.camera,
        isUserReport: true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.index,
        'lat': pos.latitude,
        'lon': pos.longitude,
        'at': createdAt.toIso8601String(),
        if (speedLimit != null) 'speed': speedLimit,
        'note': note,
        'up': confirmations,
        'down': dismissals,
      };

  static CommunityReport? fromJson(Map<String, dynamic> j) {
    try {
      final tIdx = (j['type'] as num).toInt().clamp(0, ReportType.values.length - 1);
      return CommunityReport(
        id: j['id'].toString(),
        type: ReportType.values[tIdx],
        pos: LatLng(
          (j['lat'] as num).toDouble(),
          (j['lon'] as num).toDouble(),
        ),
        createdAt: DateTime.parse(j['at'] as String),
        speedLimit: (j['speed'] as num?)?.toInt(),
        note: (j['note'] as String?) ?? '',
        confirmations: (j['up'] as num?)?.toInt() ?? 1,
        dismissals: (j['down'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Kho dữ liệu cảnh báo cộng đồng Việt Nam (offline-first + xác nhận chéo + đồng bộ Supabase/REST).
class CommunityStore {
  static const _kReports = 'community_reports_v2';
  static const _kLegacyCameras = 'cameras';
  static const _kSupabaseUrl = 'runtime_supabase_url';
  static const _kSupabaseKey = 'runtime_supabase_key';

  List<CommunityReport> reports = [];
  String _runtimeSupabaseUrl = '';
  String _runtimeSupabaseKey = '';

  String get activeSupabaseUrl =>
      _runtimeSupabaseUrl.isNotEmpty ? _runtimeSupabaseUrl : supabaseUrl;
  String get activeSupabaseKey =>
      _runtimeSupabaseKey.isNotEmpty ? _runtimeSupabaseKey : supabaseAnonKey;

  bool get isSupabaseConfigured =>
      activeSupabaseUrl.isNotEmpty && activeSupabaseKey.isNotEmpty;
  bool get isBackendConfigured =>
      isSupabaseConfigured || communityApiUrl.isNotEmpty;

  List<CommunityReport> get activeReports =>
      [for (final r in reports) if (!r.isExpired) r];

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _runtimeSupabaseUrl = (prefs.getString(_kSupabaseUrl) ?? '').trim();
    _runtimeSupabaseKey = (prefs.getString(_kSupabaseKey) ?? '').trim();

    final raw = prefs.getStringList(_kReports);
    if (raw != null) {
      reports = raw
          .map((s) => CommunityReport.fromJson(jsonDecode(s) as Map<String, dynamic>))
          .whereType<CommunityReport>()
          .toList();
    } else {
      // Di chuyển dữ liệu camera cũ (nếu có) sang cấu trúc cộng đồng mới.
      final legacy = prefs.getStringList(_kLegacyCameras) ?? const [];
      for (final s in legacy) {
        try {
          final c = jsonDecode(s) as List;
          reports.add(CommunityReport(
            id: 'legacy_${reports.length}',
            type: ReportType.camera,
            pos: LatLng((c[0] as num).toDouble(), (c[1] as num).toDouble()),
            createdAt: DateTime.now(),
            note: 'Camera đã đánh dấu trước đó',
          ));
        } catch (_) {}
      }
      if (reports.isNotEmpty) await _save();
    }

    if (isBackendConfigured) {
      await syncFromServer();
    }
  }

  /// Lưu cấu hình Supabase trực tiếp từ màn hình Cài đặt (không cần build lại app).
  Future<void> configureSupabase(String url, String anonKey) async {
    _runtimeSupabaseUrl = url.trim().replaceAll(RegExp(r'/+$'), '');
    _runtimeSupabaseKey = anonKey.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSupabaseUrl, _runtimeSupabaseUrl);
    await prefs.setString(_kSupabaseKey, _runtimeSupabaseKey);
  }

  /// Trả về false nếu đã có báo cáo cùng loại trong bán kính 35m (chống spam).
  Future<bool> addReport(CommunityReport report) async {
    final duplicate = activeReports.any(
      (r) => r.type == report.type && dist(r.pos, report.pos) < 35,
    );
    if (duplicate) return false;

    reports.insert(0, report);
    await _save();

    if (isBackendConfigured) {
      _pushToServer(report);
    }
    return true;
  }

  Future<void> vote(String id, {required bool confirm}) async {
    final idx = reports.indexWhere((r) => r.id == id);
    if (idx < 0) return;
    if (confirm) {
      reports[idx].confirmations++;
    } else {
      reports[idx].dismissals++;
    }
    await _save();

    if (isBackendConfigured) {
      _voteOnServer(id, confirm: confirm);
    }
  }

  Future<void> remove(String id) async {
    reports.removeWhere((r) => r.id == id);
    await _save();
  }

  Map<String, String> get _supabaseHeaders => {
        ...appHeaders,
        'apikey': activeSupabaseKey,
        if (activeSupabaseKey.startsWith('eyJ'))
          'Authorization': 'Bearer $activeSupabaseKey',
        'Content-Type': 'application/json',
      };

  Future<bool> syncFromServer() async {
    if (!isBackendConfigured) return false;
    try {
      final uri = isSupabaseConfigured
          ? Uri.parse('$activeSupabaseUrl/rest/v1/traffic_reports?select=*')
          : Uri.parse('$communityApiUrl/reports');
      final res = await http
          .get(uri, headers: isSupabaseConfigured ? _supabaseHeaders : appHeaders)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return false;
      final list = jsonDecode(utf8.decode(res.bodyBytes)) as List;
      final remote = list
          .map((e) => CommunityReport.fromJson(e as Map<String, dynamic>))
          .whereType<CommunityReport>();
      for (final r in remote) {
        final existingIdx = reports.indexWhere((x) => x.id == r.id);
        if (existingIdx >= 0) {
          reports[existingIdx] = r;
        } else {
          reports.add(r);
        }
      }
      await _save();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _pushToServer(CommunityReport r) async {
    try {
      final uri = isSupabaseConfigured
          ? Uri.parse('$activeSupabaseUrl/rest/v1/traffic_reports')
          : Uri.parse('$communityApiUrl/reports');
      await http
          .post(
            uri,
            headers: isSupabaseConfigured
                ? _supabaseHeaders
                : {...appHeaders, 'Content-Type': 'application/json'},
            body: jsonEncode(r.toJson()),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  Future<void> _voteOnServer(String id, {required bool confirm}) async {
    try {
      if (isSupabaseConfigured) {
        await http
            .post(
              Uri.parse('$activeSupabaseUrl/rest/v1/rpc/vote_traffic_report'),
              headers: _supabaseHeaders,
              body: jsonEncode({'report_id': id, 'is_confirm': confirm}),
            )
            .timeout(const Duration(seconds: 10));
      } else {
        await http
            .post(
              Uri.parse('$communityApiUrl/reports/$id/vote'),
              headers: {...appHeaders, 'Content-Type': 'application/json'},
              body: jsonEncode({'confirm': confirm}),
            )
            .timeout(const Duration(seconds: 10));
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _kReports,
      [for (final r in reports) jsonEncode(r.toJson())],
    );
  }
}
