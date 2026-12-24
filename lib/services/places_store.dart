import 'dart:convert';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';

/// Lưu trữ Địa điểm yêu thích (Nhà, Công ty) và Lịch sử tìm kiếm gần nhất.
class PlacesStore {
  static const _kHome = 'saved_home';
  static const _kWork = 'saved_work';
  static const _kHistory = 'search_history';
  static const _maxHistory = 10;

  PlaceResult? home;
  PlaceResult? work;
  List<PlaceResult> history = [];

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    home = _decodePlace(prefs.getString(_kHome));
    work = _decodePlace(prefs.getString(_kWork));
    final rawList = prefs.getStringList(_kHistory) ?? const [];
    history = rawList.map(_decodePlace).whereType<PlaceResult>().toList();
  }

  Future<void> setHome(PlaceResult place) async {
    home = place;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kHome, _encodePlace(place));
  }

  Future<void> setWork(PlaceResult place) async {
    work = place;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kWork, _encodePlace(place));
  }

  Future<void> addHistory(PlaceResult place) async {
    history.removeWhere((p) => p.name == place.name);
    history.insert(0, place);
    if (history.length > _maxHistory) {
      history = history.sublist(0, _maxHistory);
    }
    await _saveHistory();
  }

  Future<void> removeHistoryAt(int index) async {
    if (index < 0 || index >= history.length) return;
    history.removeAt(index);
    await _saveHistory();
  }

  Future<void> clearHistory() async {
    history.clear();
    await _saveHistory();
  }

  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _kHistory,
      [for (final p in history) _encodePlace(p)],
    );
  }

  static String _encodePlace(PlaceResult p) => jsonEncode({
        'name': p.name,
        'lat': p.pos.latitude,
        'lon': p.pos.longitude,
      });

  static PlaceResult? _decodePlace(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return PlaceResult(
        name: j['name'] as String,
        pos: LatLng(
          (j['lat'] as num).toDouble(),
          (j['lon'] as num).toDouble(),
        ),
      );
    } catch (_) {
      return null;
    }
  }
}
