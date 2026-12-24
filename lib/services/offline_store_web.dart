import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import 'api_service.dart';

const offlineTileUrl = String.fromEnvironment('TILE_URL');
const tileUrl = offlineTileUrl == ''
    ? 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'
    : offlineTileUrl;

class DownloadProgress {
  const DownloadProgress(this.message, {this.fraction});
  final String message;
  final double? fraction;
}

/// Phiên bản Web của OfflineStore (dùng SharedPreferences lưu tuyến gần nhất,
/// không dùng dart:io).
class OfflineStore {
  static const _kSavedTrip = 'web_saved_trip';
  List<Pack> packs = [];
  final ValueNotifier<DownloadProgress?> progress = ValueNotifier(null);

  Future<void> init() async {}

  Future<void> saveTripJson(String raw) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSavedTrip, raw);
  }

  Future<String?> loadTripJson() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kSavedTrip);
  }

  Future<bool> hasNetwork() async {
    final net = await Connectivity().checkConnectivity();
    return net.any((r) => r != ConnectivityResult.none);
  }

  Future<Area?> areaAt(LatLng p) async => null;

  void cancelDownload() {}

  static int estimateTileCount(LatLng center, int km) => 0;

  Future<String> download(Pack pack) async =>
      'Tải vùng offline chỉ hỗ trợ trên bản cài đặt Android / iOS / Windows';

  Future<void> remove(Pack p) async {}

  Future<void> autoUpdate() async {}

  void dispose() {
    progress.dispose();
  }
}

class OfflineTiles extends TileProvider {
  OfflineTiles(this.store);
  final OfflineStore store;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      NetworkImage(getTileUrl(coordinates, options), headers: appHeaders);
}
