import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/theme.dart';
import 'ui/drive_page.dart';

void main() => runApp(const LaiXeAnToanApp());

class LaiXeAnToanApp extends StatefulWidget {
  const LaiXeAnToanApp({super.key});

  @override
  State<LaiXeAnToanApp> createState() => _LaiXeAnToanAppState();
}

class _LaiXeAnToanAppState extends State<LaiXeAnToanApp> {
  DriveThemeMode _mode = DriveThemeMode.auto;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final idx = (prefs.getInt('theme_mode') ?? 0)
        .clamp(0, DriveThemeMode.values.length - 1);
    if (mounted) setState(() => _mode = DriveThemeMode.values[idx]);
  }

  Future<void> _cycleTheme() async {
    final next = DriveThemeMode.values[(_mode.index + 1) % DriveThemeMode.values.length];
    setState(() => _mode = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('theme_mode', next.index);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppThemes.isNightNow(_mode);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Lái Xe An Toàn',
      theme: AppThemes.light(),
      darkTheme: AppThemes.dark(),
      themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
      home: DrivePage(
        themeMode: _mode,
        isDark: isDark,
        onCycleTheme: _cycleTheme,
      ),
    );
  }
}
