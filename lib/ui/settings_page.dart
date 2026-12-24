import 'package:flutter/material.dart';
import '../controllers/navigation_controller.dart';
import '../services/community_store.dart';

/// Màn hình Cài đặt Lái Xe: dung sai vượt tốc độ, khoảng cách báo camera,
/// tốc độ giả lập Demo và cấu hình kết nối Supabase trực tiếp.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});
  final NavigationController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _keyCtrl;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    final comm = widget.controller.community;
    _urlCtrl = TextEditingController(text: comm.activeSupabaseUrl);
    _keyCtrl = TextEditingController(text: comm.activeSupabaseKey);
  }

  Future<void> _saveAndTestSupabase() async {
    setState(() => _syncing = true);
    await widget.controller.community.configureSupabase(
      _urlCtrl.text,
      _keyCtrl.text,
    );
    final ok = await widget.controller.community.syncFromServer();
    if (!mounted) return;
    setState(() => _syncing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Kết nối Supabase thành công! Đã đồng bộ dữ liệu cộng đồng.'
              : (_urlCtrl.text.trim().isEmpty
                  ? 'Đã chuyển về chế độ lưu cục bộ (Offline-first).'
                  : 'Chưa kết nối được Supabase. Kiểm tra URL, Anon Key và bảng traffic_reports.'),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cài đặt lái xe')),
      body: ListenableBuilder(
        listenable: widget.controller,
        builder: (_, __) {
          final c = widget.controller;
          final comm = c.community;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Cảnh báo tốc độ & Camera',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Dung sai cảnh báo vượt tốc độ'),
                      const SizedBox(height: 8),
                      SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 0, label: Text('+0 km/h')),
                          ButtonSegment(value: 3, label: Text('+3 km/h')),
                          ButtonSegment(value: 5, label: Text('+5 km/h')),
                        ],
                        selected: {c.overspeedTolerance},
                        onSelectionChanged: (s) =>
                            c.setOverspeedTolerance(s.first),
                      ),
                      const Divider(height: 24),
                      const Text('Khoảng cách báo trước camera / biển báo'),
                      const SizedBox(height: 8),
                      SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 300, label: Text('300 m')),
                          ButtonSegment(value: 400, label: Text('400 m')),
                          ButtonSegment(value: 600, label: Text('600 m')),
                        ],
                        selected: {c.alertDistanceMeters},
                        onSelectionChanged: (s) =>
                            c.setAlertDistanceMeters(s.first),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Giả lập kiểm thử (Demo)',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Tốc độ chạy giả lập'),
                      const SizedBox(height: 8),
                      SegmentedButton<double>(
                        segments: const [
                          ButtonSegment(value: 40, label: Text('40')),
                          ButtonSegment(value: 58, label: Text('58')),
                          ButtonSegment(value: 75, label: Text('75')),
                          ButtonSegment(value: 95, label: Text('95 km/h')),
                        ],
                        selected: {c.simSpeedKmh},
                        onSelectionChanged: (s) => c.setSimSpeed(s.first),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Kết nối Backend Cộng Đồng (Supabase PostGIS)',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            comm.isBackendConfigured
                                ? Icons.cloud_done
                                : Icons.storage,
                            color: comm.isBackendConfigured
                                ? Colors.green
                                : Colors.orange,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              comm.isSupabaseConfigured
                                  ? 'Đã cấu hình Supabase (${c.communityReports.length} báo cáo)'
                                  : (communityApiUrl.isNotEmpty
                                      ? 'Đang dùng REST API riêng'
                                      : 'Đang lưu cục bộ (chưa nhập Supabase)'),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _urlCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Supabase Project URL',
                          hintText: 'https://xxxxxxxx.supabase.co',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _keyCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Supabase Anon Key',
                          hintText: 'eyJhbGciOiJIUzI1NiIsInR5cCI6...',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          icon: _syncing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.sync),
                          label: const Text('Lưu & Kiểm tra kết nối Supabase'),
                          onPressed: _syncing ? null : _saveAndTestSupabase,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Mẹo: Chạy file backend/supabase_schema.sql trong Supabase SQL Editor trước khi kết nối.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
