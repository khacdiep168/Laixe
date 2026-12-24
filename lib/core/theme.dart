import 'package:flutter/material.dart';

/// Chế độ giao diện lái xe: Tự động theo giờ (18h–6h tối), Ban ngày, Ban đêm.
enum DriveThemeMode { auto, day, night }

class AppThemes {
  static const _seed = Color(0xFF0B5FA5);

  static ThemeData light() => ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        colorSchemeSeed: _seed,
      );

  /// Giao diện ban đêm tương phản cao, nền tối OLED giảm chói mắt tài xế.
  static ThemeData dark() => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: _seed,
        scaffoldBackgroundColor: const Color(0xFF0E141B),
      );

  static bool isNightNow(DriveThemeMode mode) {
    if (mode == DriveThemeMode.day) return false;
    if (mode == DriveThemeMode.night) return true;
    final h = DateTime.now().hour;
    return h < 6 || h >= 18;
  }

  /// Bộ lọc ma trận màu đảo sáng dịu cho bản đồ raster OSM vào ban đêm.
  static const ColorFilter darkMapFilter = ColorFilter.matrix(<double>[
    -0.85, 0, 0, 0, 235,
    0, -0.85, 0, 0, 235,
    0, 0, -0.80, 0, 240,
    0, 0, 0, 1, 0,
  ]);
}
