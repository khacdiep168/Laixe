import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../models/models.dart';
import '../services/offline_store.dart';

class OfflinePage extends StatefulWidget {
  const OfflinePage(this.store, {super.key, this.here, this.goal});
  final OfflineStore store;
  final LatLng? here;
  final LatLng? goal;

  @override
  State<OfflinePage> createState() => _OfflinePageState();
}

class _OfflinePageState extends State<OfflinePage> {
  int _km = 5;

  Future<void> _run(Pack p) async {
    final msg = await widget.store.download(p);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _downloadBtn(String label, LatLng? c, bool busy) {
    final est = (c != null && offlineTileUrl != '')
        ? ' (~${OfflineStore.estimateTileCount(c, _km)} ô bản đồ)'
        : '';
    return FilledButton.icon(
      icon: const Icon(Icons.download),
      onPressed: c == null || busy
          ? null
          : () => _run(Pack(
                '${DateTime.now().millisecondsSinceEpoch}',
                c,
                _km,
                DateTime.now(),
              )),
      label: Text('$label$est'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    return Scaffold(
      appBar: AppBar(title: const Text('Bản đồ & Cảnh báo Offline')),
      body: ValueListenableBuilder<DownloadProgress?>(
        valueListenable: s.progress,
        builder: (_, prog, __) {
          final busy = prog != null;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Bán kính vùng cần tải',
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: [
                  for (final k in [5, 10, 20])
                    ButtonSegment(value: k, label: Text('$k km')),
                ],
                selected: {_km},
                onSelectionChanged:
                    busy ? null : (v) => setState(() => _km = v.first),
              ),
              const SizedBox(height: 12),
              _downloadBtn('Tải quanh vị trí của tôi', widget.here, busy),
              const SizedBox(height: 8),
              _downloadBtn('Tải quanh điểm đến', widget.goal, busy),
              if (prog != null) ...[
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(value: prog.fraction),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(child: Text(prog.message)),
                            TextButton(
                              onPressed: s.cancelDownload,
                              child: const Text('Hủy'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.route),
                onPressed: () => Navigator.pop(context, true),
                label: const Text('Mở tuyến đường gần nhất đã lưu'),
              ),
              const Divider(height: 28),
              Text('Các vùng đã tải (${s.packs.length})',
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              if (s.packs.isEmpty)
                const ListTile(
                  leading: Icon(Icons.cloud_off),
                  title: Text('Chưa có vùng nào'),
                  subtitle: Text('Hãy tải sẵn khi đang kết nối Wi-Fi'),
                ),
              for (final p in s.packs)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.map),
                    title: Text(
                      p.name.isNotEmpty
                          ? '${p.name} (${p.km} km)'
                          : 'Vùng ${p.km} km tại ${p.center.latitude.toStringAsFixed(3)}, ${p.center.longitude.toStringAsFixed(3)}',
                    ),
                    subtitle: Text(
                      'Cập nhật: ${p.updated.day}/${p.updated.month}/${p.updated.year}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Cập nhật lại',
                          icon: const Icon(Icons.refresh),
                          onPressed: busy ? null : () => _run(p),
                        ),
                        IconButton(
                          tooltip: 'Xóa vùng',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: busy
                              ? null
                              : () async {
                                  await s.remove(p);
                                  if (mounted) setState(() {});
                                },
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
