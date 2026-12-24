import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/trip_log_store.dart';

/// Màn hình Nhật ký hành trình & Thống kê điểm lái xe an toàn.
class TripLogPage extends StatefulWidget {
  const TripLogPage({super.key, required this.store});
  final TripLogStore store;

  @override
  State<TripLogPage> createState() => _TripLogPageState();
}

class _TripLogPageState extends State<TripLogPage> {
  Color _scoreColor(int score) {
    if (score >= 85) return Colors.green;
    if (score >= 65) return Colors.orange;
    return Colors.red;
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    if (m == 0) return '${s}s';
    return '${m}p ${s}s';
  }

  @override
  Widget build(BuildContext context) {
    final records = widget.store.records;
    final totalKm =
        records.fold<double>(0, (sum, r) => sum + r.distanceKm);
    final avgScore = records.isEmpty
        ? 100
        : (records.fold<int>(0, (sum, r) => sum + r.safetyScore) /
                records.length)
            .round();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nhật ký hành trình'),
        actions: [
          if (records.isNotEmpty)
            IconButton(
              tooltip: 'Xóa toàn bộ nhật ký',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Xóa toàn bộ nhật ký?'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Hủy'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Xóa'),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  await widget.store.clear();
                  if (mounted) setState(() {});
                }
              },
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Thẻ tổng quan
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _StatBox(label: 'Số chuyến', value: '${records.length}'),
                  _StatBox(
                    label: 'Tổng quãng đường',
                    value: '${totalKm.toStringAsFixed(1)} km',
                  ),
                  _StatBox(
                    label: 'Điểm an toàn',
                    value: '$avgScore/100',
                    valueColor: _scoreColor(avgScore),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (records.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Text(
                  'Chưa có chuyến đi nào được ghi lại.\nHãy bắt đầu dẫn đường hoặc chạy thử Demo!',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          for (var i = 0; i < records.length; i++)
            _buildRecordTile(records[i], i),
        ],
      ),
    );
  }

  Widget _buildRecordTile(TripRecord r, int index) {
    final scoreColor = _scoreColor(r.safetyScore);
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: scoreColor,
          foregroundColor: Colors.white,
          child: Text(
            '${r.safetyScore}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        title: Text(
          r.destination,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${r.vehicle.label} • ${r.distanceKm.toStringAsFixed(2)} km • '
          '${_formatDuration(r.duration)} • Max ${r.maxSpeedKmh} km/h\n'
          'Vượt tốc độ: ${r.overspeedCount} lần • '
          '${r.startedAt.day}/${r.startedAt.month} '
          '${r.startedAt.hour.toString().padLeft(2, '0')}:${r.startedAt.minute.toString().padLeft(2, '0')}',
        ),
        isThreeLine: true,
        trailing: IconButton(
          tooltip: 'Xóa chuyến này',
          icon: const Icon(Icons.close),
          onPressed: () async {
            await widget.store.removeAt(index);
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox({
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
                color: valueColor,
              ),
        ),
        const SizedBox(height: 4),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}
