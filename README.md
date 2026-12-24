# Lái Xe An Toàn (iOS + Android) — v0.2.0

Ứng dụng dẫn đường kèm cảnh báo giới hạn tốc độ (phân biệt Xe máy >50cc, 50cc/điện, Ô tô theo Thông tư 38/2024/TT-BGTVT), camera phạt nguội và biển báo bằng giọng nói tiếng Việt.

## Tính năng nổi bật (v0.2.0)
- **Dẫn đường thông minh:** Tìm kiếm địa điểm gợi ý (Autocomplete), xem trước tuyến đường (Route Preview), tự động theo dõi tiến độ trên polyline, hiển thị **quãng đường & thời gian còn lại (ETA)**, tự tìm lại đường khi lệch tuyến (chỉ khi có mạng).
- **Trải nghiệm lái xe an toàn:**
  - Kéo/zoom bản đồ tự do + nút **Về vị trí của tôi (Recenter)**.
  - Xoay bản đồ theo hướng xe (**Heading-up**) và zoom tự động theo tốc độ.
  - Chế độ **Ngày / Đêm / Tự động (18h–6h)** kèm bộ lọc tối cho bản đồ ban đêm.
  - Hàng đợi giọng nói tiếng Việt có mức ưu tiên (Vượt tốc độ / Camera > Sắp rẽ > Biển báo) và tự giảm âm nhạc nền trên iOS.
- **Hiệu năng & Ngoại tuyến:** Parse dữ liệu Overpass trên Isolate riêng, chỉ mục không gian `SpatialGrid` O(1), LRU cache, tải bản đồ offline có nút **Hủy** và tự dọn tile mồ côi khi xóa vùng.
- **Chế độ Giả lập Demo:** Bấm nút Play trên màn hình chính để chạy thử lộ trình giả lập (58 km/h) kiểm thử cảnh báo tốc độ, camera và rẽ ngay trên máy ảo.

## Chạy thử
1. Cài Flutter SDK (`>=3.24` / Dart `>=3.5`). Android cần Android Studio; iOS cần máy Mac có Xcode.
2. Trong thư mục dự án: `python setup.py` (Mac: `python3 setup.py`, có thể đặt `APP_ORG=vn.tencongty`).
3. Chạy kiểm thử đơn vị: `flutter test`
4. Chạy ứng dụng: `flutter run`

## Cấu hình máy chủ riêng (Production)
Có thể truyền URL máy chủ riêng qua `--dart-define`:
```bash
flutter run \
  --dart-define=TILE_URL=https://tiles.domain.vn/{z}/{x}/{y}.png \
  --dart-define=VALHALLA_URL=https://route.domain.vn/route \
  --dart-define=NOMINATIM_URL=https://geo.domain.vn/search \
  --dart-define=OVERPASS_URL=https://overpass.domain.vn/api/interpreter
```

## Lưu ý pháp lý & dữ liệu
- Dữ liệu tốc độ, camera, biển báo mặc định lấy từ OpenStreetMap (tại Việt Nam vẫn còn thiếu ở nhiều tuyến). Hiện `--` nghĩa là chưa có dữ liệu — **luôn tuân thủ biển báo thực tế trên đường**.
- Máy chủ công cộng mặc định chỉ dùng cho mục đích phát triển/thử nghiệm.
