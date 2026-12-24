import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import '../core/geo_utils.dart';
import '../models/models.dart';
import 'api_service.dart';

// Máy chủ OSM cấm tải hàng loạt. Chỉ tải ảnh bản đồ khi bạn có nguồn cho phép:
// flutter run --dart-define=TILE_URL=https://may-chu-cua-ban/{z}/{x}/{y}.png
const offlineTileUrl = String.fromEnvironment('TILE_URL');
const tileUrl = offlineTileUrl == ''
    ? 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'
    : offlineTileUrl;

class DownloadProgress {
  const DownloadProgress(this.message, {this.fraction});
  final String message;

  /// null = indeterminate, 0.0..1.0 = tiến trình cụ thể.
  final double? fraction;
}

class OfflineStore {
  static const _maxCachedAreas = 2;

  late Directory dir;
  List<Pack> packs = [];

  /// LRU cache giới hạn tối đa [_maxCachedAreas] vùng trong RAM để tránh phình bộ nhớ.
  final LinkedHashMap<String, Area> _areas = LinkedHashMap<String, Area>();

  /// Chỉ mục bộ nhớ các tile đã tải (`z/x/y`) giúp `OfflineTiles.getImage` O(1),
  /// tuyệt đối không gọi `existsSync()` trên UI thread.
  final Set<String> _cachedTiles = {};

  final ValueNotifier<DownloadProgress?> progress = ValueNotifier(null);
  bool _cancelRequested = false;

  File file(String name) => File('${dir.path}/$name');

  Future<void> init() async {
    dir = await getApplicationSupportDirectory();
    final f = file('packs.json');
    if (await f.exists()) {
      final list = jsonDecode(await f.readAsString()) as List;
      packs = [for (final j in list) Pack.fromJson(j as Map<String, dynamic>)];
    }
    await _indexExistingTiles();
  }

  Future<void> _indexExistingTiles() async {
    _cachedTiles.clear();
    final tilesDir = Directory('${dir.path}/tiles');
    if (!await tilesDir.exists()) return;
    await for (final entity in tilesDir.list(recursive: true, followLinks: false)) {
      if (entity is File && entity.path.endsWith('.png')) {
        final rel = entity.path
            .substring(tilesDir.path.length + 1)
            .replaceAll('\\', '/');
        if (rel.endsWith('.png')) {
          _cachedTiles.add(rel.substring(0, rel.length - 4));
        }
      }
    }
  }

  bool hasCachedTile(int z, int x, int y) => _cachedTiles.contains('$z/$x/$y');

  Future<bool> hasNetwork() async {
    final net = await Connectivity().checkConnectivity();
    return net.any((r) => r != ConnectivityResult.none);
  }

  Future<void> _save() => file('packs.json')
      .writeAsString(jsonEncode([for (final p in packs) p.toJson()]));

  /// Dữ liệu cảnh báo đã tải cho vị trí [p], null nếu ngoài mọi vùng.
  /// Parse trên Isolate riêng và quản lý bằng LRU cache.
  Future<Area?> areaAt(LatLng p) async {
    for (final x in packs) {
      if (dist(p, x.center) < x.km * 1000 - 500) {
        final cached = _areas.remove(x.id);
        if (cached != null) {
          _areas[x.id] = cached; // đẩy lên mới nhất
          return cached;
        }
        final f = file('${x.id}.json');
        if (!await f.exists()) continue;
        final raw = await f.readAsString();
        final parsed = await parseAreaInIsolate(raw);
        _areas[x.id] = parsed;
        if (_areas.length > _maxCachedAreas) {
          _areas.remove(_areas.keys.first);
        }
        return parsed;
      }
    }
    return null;
  }

  void cancelDownload() {
    if (progress.value != null) {
      _cancelRequested = true;
      progress.value = const DownloadProgress('Đang hủy tải…');
    }
  }

  /// Ước lượng số lượng ô bản đồ (zoom 11..15) cho bán kính [km].
  static int estimateTileCount(LatLng center, int km) =>
      _tileCoordsFor(center, km).length;

  static List<List<int>> _tileCoordsFor(LatLng center, int km) {
    final dLat = km / 111.0;
    final dLon = dLat / cos(center.latitude * pi / 180);
    final list = <List<int>>[];
    // Zoom 11..15 đủ rõ cho dẫn đường và giảm 75% dung lượng so với tải tới zoom 16.
    for (var z = 11; z <= 15; z++) {
      final n = 1 << z;
      int x(double lon) => ((lon + 180) / 360 * n).floor();
      int y(double lat) {
        final r = lat * pi / 180;
        return ((1 - log(tan(r) + 1 / cos(r)) / pi) / 2 * n).floor();
      }

      for (var i = x(center.longitude - dLon);
          i <= x(center.longitude + dLon);
          i++) {
        for (var j = y(center.latitude + dLat);
            j <= y(center.latitude - dLat);
            j++) {
          list.add([z, i, j]);
        }
      }
    }
    return list;
  }

  /// Tải mới hoặc cập nhật một vùng. Lỗi hoặc bị hủy thì giữ nguyên dữ liệu cũ.
  Future<String> download(Pack pack) async {
    if (progress.value != null) return 'Đang tải vùng khác';
    _cancelRequested = false;
    try {
      progress.value =
          const DownloadProgress('Đang tải tốc độ, camera, biển báo…');
      final body = await fetchAreaRaw(pack.center, pack.km * 1000);
      if (_cancelRequested) return 'Đã hủy tải vùng';

      // Kiểm tra dữ liệu hợp lệ trên Isolate trước khi ghi đè.
      await parseAreaInIsolate(body);
      final tmp = await file('${pack.id}.tmp').writeAsString(body);
      await tmp.rename('${dir.path}/${pack.id}.json');
      _areas.remove(pack.id);

      final failed = offlineTileUrl == '' ? 0 : await _downloadTiles(pack);
      if (_cancelRequested) return 'Đã hủy tải ảnh bản đồ (dữ liệu cảnh báo đã lưu)';

      pack.updated = DateTime.now();
      if (!packs.any((p) => p.id == pack.id)) packs.add(pack);
      await _save();

      if (failed > 0) {
        return 'Đã tải, còn thiếu $failed ô bản đồ. Bấm cập nhật để tải lại';
      }
      return offlineTileUrl == ''
          ? 'Đã tải cảnh báo (chưa cấu hình TILE_URL ảnh bản đồ)'
          : 'Đã tải xong vùng ${pack.km} km';
    } catch (_) {
      return 'Tải không thành công. Kiểm tra mạng rồi thử lại';
    } finally {
      _cancelRequested = false;
      progress.value = null;
    }
  }

  Future<int> _downloadTiles(Pack p) async {
    final list = _tileCoordsFor(p.center, p.km);
    var done = 0;
    var failed = 0;
    final client = http.Client();

    Future<void> one(List<int> t) async {
      if (_cancelRequested) return;
      final key = '${t[0]}/${t[1]}/${t[2]}';
      try {
        final url = offlineTileUrl
            .replaceAll('{z}', '${t[0]}')
            .replaceAll('{x}', '${t[1]}')
            .replaceAll('{y}', '${t[2]}');
        final res = await client
            .get(Uri.parse(url), headers: appHeaders)
            .timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) throw Exception();
        final f = file('tiles/$key.png');
        await f.parent.create(recursive: true);
        await f.writeAsBytes(res.bodyBytes);
        _cachedTiles.add(key);
      } catch (_) {
        failed++;
      }
      done++;
      progress.value = DownloadProgress(
        'Đang tải bản đồ $done/${list.length}',
        fraction: list.isEmpty ? 1 : done / list.length,
      );
    }

    try {
      for (var i = 0; i < list.length && !_cancelRequested; i += 6) {
        await Future.wait(list.skip(i).take(6).map(one));
      }
    } finally {
      client.close();
    }
    return failed;
  }

  /// Xóa vùng và tự động dọn dẹp các ô bản đồ mồ côi không thuộc vùng nào còn lại.
  Future<void> remove(Pack p) async {
    packs.removeWhere((x) => x.id == p.id);
    _areas.remove(p.id);
    await _save();

    final f = file('${p.id}.json');
    if (await f.exists()) await f.delete();

    final tilesDir = Directory('${dir.path}/tiles');
    if (!await tilesDir.exists()) return;

    if (packs.isEmpty) {
      await tilesDir.delete(recursive: true);
      _cachedTiles.clear();
      return;
    }

    // Giữ lại các tile thuộc ít nhất 1 vùng còn lại, xóa toàn bộ tile mồ côi.
    final needed = <String>{};
    for (final remain in packs) {
      for (final c in _tileCoordsFor(remain.center, remain.km)) {
        needed.add('${c[0]}/${c[1]}/${c[2]}');
      }
    }
    final orphans = _cachedTiles.difference(needed).toList();
    for (final key in orphans) {
      final tf = file('tiles/$key.png');
      if (await tf.exists()) await tf.delete();
      _cachedTiles.remove(key);
    }
  }

  /// Tự cập nhật các vùng cũ hơn 7 ngày, chỉ khi có Wi-Fi.
  Future<void> autoUpdate() async {
    final net = await Connectivity().checkConnectivity();
    if (!net.contains(ConnectivityResult.wifi)) return;
    for (final p in [...packs]) {
      if (DateTime.now().difference(p.updated).inDays >= 7) {
        await download(p);
      }
    }
  }

  void dispose() {
    progress.dispose();
  }
}

/// Dùng ô bản đồ đã tải trước (tra cứu O(1) trong RAM, không chặn UI thread).
class OfflineTiles extends TileProvider {
  OfflineTiles(this.store);
  final OfflineStore store;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    if (offlineTileUrl != '' &&
        store.hasCachedTile(coordinates.z, coordinates.x, coordinates.y)) {
      return FileImage(
        store.file('tiles/${coordinates.z}/${coordinates.x}/${coordinates.y}.png'),
      );
    }
    return NetworkImage(getTileUrl(coordinates, options), headers: appHeaders);
  }
}
