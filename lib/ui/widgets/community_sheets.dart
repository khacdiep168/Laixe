import 'package:flutter/material.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import '../../services/community_store.dart';

class NewReportInput {
  const NewReportInput({required this.type, this.speedLimit});
  final ReportType type;
  final int? speedLimit;
}

IconData reportIcon(ReportType t) => switch (t) {
      ReportType.camera => Icons.photo_camera,
      ReportType.speedLimit => Icons.speed,
      ReportType.trafficJam => Icons.traffic,
      ReportType.accident => Icons.car_crash,
      ReportType.flood => Icons.water_drop,
    };

Color reportColor(ReportType t) => switch (t) {
      ReportType.camera => Colors.redAccent,
      ReportType.speedLimit => Colors.deepOrange,
      ReportType.trafficJam => Colors.amber.shade800,
      ReportType.accident => Colors.purple,
      ReportType.flood => Colors.blue,
    };

/// Bảng gửi báo cáo cộng đồng giao thông Việt Nam (5 loại + chọn tốc độ).
Future<NewReportInput?> showCommunityReportSheet(BuildContext context) {
  return showModalBottomSheet<NewReportInput>(
    context: context,
    showDragHandle: true,
    builder: (_) => PointerInterceptor(child: const _NewReportSheetBody()),
  );
}

class _NewReportSheetBody extends StatefulWidget {
  const _NewReportSheetBody();

  @override
  State<_NewReportSheetBody> createState() => _NewReportSheetBodyState();
}

class _NewReportSheetBodyState extends State<_NewReportSheetBody> {
  ReportType _selected = ReportType.camera;
  int _speed = 50;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Báo cáo cộng đồng giao thông',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in ReportType.values)
                ChoiceChip(
                  avatar: Icon(reportIcon(t), size: 18, color: reportColor(t)),
                  label: Text(t.label),
                  selected: _selected == t,
                  onSelected: (_) => setState(() => _selected = t),
                ),
            ],
          ),
          if (_selected == ReportType.speedLimit) ...[
            const SizedBox(height: 12),
            const Text('Chọn mức giới hạn tốc độ (km/h):'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                for (final s in [40, 50, 60, 70, 80, 90])
                  ChoiceChip(
                    label: Text('$s'),
                    selected: _speed == s,
                    onSelected: (_) => setState(() => _speed = s),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              icon: const Icon(Icons.campaign),
              label: Text('Gửi báo cáo: ${_selected.label}'),
              onPressed: () => Navigator.pop(
                context,
                NewReportInput(
                  type: _selected,
                  speedLimit: _selected == ReportType.speedLimit ? _speed : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bảng chi tiết & xác nhận chéo (Vẫn còn / Đã hết / Xóa) khi chạm vào marker cộng đồng.
Future<String?> showCommunityDetailSheet(
  BuildContext context,
  CommunityReport report,
) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => PointerInterceptor(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: reportColor(report.type),
                  foregroundColor: Colors.white,
                  child: Icon(reportIcon(report.type)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        report.type == ReportType.speedLimit &&
                                report.speedLimit != null
                            ? '${report.type.label}: ${report.speedLimit} km/h'
                            : report.type.label,
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      Text(
                        'Xác nhận: ${report.confirmations} • Báo hết: ${report.dismissals}',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.thumb_up_alt_outlined),
                    label: const Text('Vẫn còn'),
                    onPressed: () => Navigator.pop(ctx, 'up'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.thumb_down_alt_outlined),
                    label: const Text('Đã hết'),
                    onPressed: () => Navigator.pop(ctx, 'down'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.outlined(
                  tooltip: 'Xóa báo cáo',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => Navigator.pop(ctx, 'delete'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
