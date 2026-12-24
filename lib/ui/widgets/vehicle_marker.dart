import 'dart:math';
import 'package:flutter/material.dart';
import '../../models/models.dart';

/// Biểu tượng vị trí xe nhìn từ trên xuống, đầu xe luôn hướng thẳng lên (12 giờ).
/// Tự động đổi hình dáng thành Xe mô tô / Xe 50cc / Ô tô (hoặc Mũi tên dẫn đường tùy chọn).
class VehicleMarker extends StatelessWidget {
  const VehicleMarker({
    super.key,
    required this.vehicle,
    required this.useVehicleIcon,
    required this.is3dMode,
    this.rotationRad = 0,
  });

  final Vehicle vehicle;
  final bool useVehicleIcon;
  final bool is3dMode;
  final double rotationRad;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: rotationRad,
      child: CustomPaint(
        size: Size.square(is3dMode ? 64 : 54),
        painter: _VehiclePainter(
          vehicle: vehicle,
          useVehicleIcon: useVehicleIcon,
        ),
      ),
    );
  }
}

class _VehiclePainter extends CustomPainter {
  _VehiclePainter({required this.vehicle, required this.useVehicleIcon});

  final Vehicle vehicle;
  final bool useVehicleIcon;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;

    // 1. Nón ánh sáng hướng chạy phía trước (12 giờ)
    final conePath = Path()
      ..moveTo(cx, cy - 4)
      ..lineTo(cx - size.width * 0.34, 2)
      ..arcToPoint(
        Offset(cx + size.width * 0.34, 2),
        radius: Radius.circular(size.width * 0.42),
      )
      ..close();
    final conePaint = Paint()
      ..shader = RadialGradient(
        center: Alignment.bottomCenter,
        radius: 1.0,
        colors: [
          const Color(0xFF42A5F5).withAlpha(140),
          const Color(0xFF42A5F5).withAlpha(0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, cy));
    canvas.drawPath(conePath, conePaint);

    // 2. Bóng đổ tạo chiều sâu 3D
    canvas.drawCircle(
      Offset(cx, cy + 3),
      size.width * 0.25,
      Paint()
        ..color = Colors.black.withAlpha(80)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );

    if (!useVehicleIcon) {
      _drawNavigationArrow(canvas, size, cx, cy);
      return;
    }

    switch (vehicle) {
      case Vehicle.car:
      case Vehicle.truck:
        _drawTopDownCar(canvas, size, cx, cy);
      case Vehicle.moto:
        _drawTopDownMoto(canvas, size, cx, cy, const Color(0xFFE53935));
      case Vehicle.moped:
        _drawTopDownMoto(canvas, size, cx, cy, const Color(0xFF00ACC1));
    }
  }

  void _drawNavigationArrow(Canvas canvas, Size size, double cx, double cy) {
    final r = size.width * 0.28;
    final path = Path()
      ..moveTo(cx, cy - r * 1.25)
      ..lineTo(cx + r * 0.9, cy + r)
      ..lineTo(cx, cy + r * 0.45)
      ..lineTo(cx - r * 0.9, cy + r)
      ..close();

    canvas.drawPath(path, Paint()..color = const Color(0xFF1565C0));
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _drawTopDownCar(Canvas canvas, Size size, double cx, double cy) {
    final w = size.width * 0.34;
    final h = size.height * 0.56;
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, cy + 2), width: w, height: h),
      Radius.circular(w * 0.38),
    );

    // Thân ô tô
    canvas.drawRRect(bodyRect, Paint()..color = const Color(0xFF1E88E5));
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Kính chắn gió trước & nóc xe
    final windshield = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, cy - h * 0.14),
        width: w * 0.76,
        height: h * 0.22,
      ),
      const Radius.circular(4),
    );
    canvas.drawRRect(windshield, Paint()..color = const Color(0xFF0D2137));

    final roof = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, cy + h * 0.08),
        width: w * 0.68,
        height: h * 0.28,
      ),
      const Radius.circular(4),
    );
    canvas.drawRRect(roof, Paint()..color = const Color(0xFF64B5F6));

    // Hai đèn pha trước
    final lampPaint = Paint()..color = const Color(0xFFFFF59D);
    canvas.drawCircle(Offset(cx - w * 0.28, cy - h * 0.40), 2.5, lampPaint);
    canvas.drawCircle(Offset(cx + w * 0.28, cy - h * 0.40), 2.5, lampPaint);
  }

  void _drawTopDownMoto(
    Canvas canvas,
    Size size,
    double cx,
    double cy,
    Color bodyColor,
  ) {
    final h = size.height * 0.54;
    final w = size.width * 0.20;

    // Bánh trước & bánh sau
    final wheelPaint = Paint()..color = const Color(0xFF212121);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy - h * 0.34), width: 5, height: 10),
        const Radius.circular(2),
      ),
      wheelPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy + h * 0.36), width: 6, height: 11),
        const Radius.circular(2),
      ),
      wheelPaint,
    );

    // Ghi-đông (tay lái ngang)
    canvas.drawLine(
      Offset(cx - w * 1.15, cy - h * 0.16),
      Offset(cx + w * 1.15, cy - h * 0.16),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );

    // Thân xe máy
    final body = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, cy + 2), width: w, height: h * 0.62),
      Radius.circular(w * 0.5),
    );
    canvas.drawRRect(body, Paint()..color = bodyColor);
    canvas.drawRRect(
      body,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );

    // Mũ bảo hiểm người lái
    canvas.drawCircle(
      Offset(cx, cy + 2),
      w * 0.52,
      Paint()..color = const Color(0xFF263238),
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset(cx, cy + 2), radius: w * 0.46),
      -pi * 0.85,
      pi * 0.7,
      false,
      Paint()
        ..color = Colors.white70
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // Đèn pha trước
    canvas.drawCircle(
      Offset(cx, cy - h * 0.30),
      2.6,
      Paint()..color = const Color(0xFFFFF59D),
    );
  }

  @override
  bool shouldRepaint(covariant _VehiclePainter old) =>
      old.vehicle != vehicle || old.useVehicleIcon != useVehicleIcon;
}
