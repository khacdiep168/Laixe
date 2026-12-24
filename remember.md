# REMEMBER.MD — Hồ Sơ Kỹ Thuật & Lộ Trình Phát Triển Dự Án **Lái Xe An Toàn**

> **Mục đích file này:** Lưu trữ toàn bộ kiến trúc, nội dung mã nguồn, lịch sử nâng cấp và lộ trình tiếp theo của dự án `lai_xe_an_toan`. Trong các phiên phát triển sau, chỉ cần đọc file này để nắm toàn bộ ngữ cảnh và triển khai tiếp.
>
> **Ngày cập nhật:** 24/12/2026  
> **Thư mục dự án:** `e:\Vibe Coding\laixe`  
> **Nền tảng:** Flutter (Android + iOS + Windows Desktop + Web/PWA GitHub Pages tại `https://khacdiep168.github.io/Laixe/`) — Flutter `3.50.4` (`C:\src\flutter`), `nuget.exe` (`C:\src\tools`)  
> **Phiên bản hiện tại:** `0.7.0+7` (Bản đồ **3D WebGL MapLibre GL + Tòa nhà 3D** đồng bộ trên **cả 4 nền tảng iOS, Android, Windows, Web/PWA**; dẫn đường GPS thực tế + tính tốc độ/hướng thực trên Safari Web; giới hạn tốc độ chuẩn Thông tư 38/2024 cho mọi đường VN; tự đọc khi đổi giới hạn tốc độ; thẻ cảnh báo vượt tốc độ/camera nổi bật; **28 điểm camera/biển tốc độ toàn quốc** + RPC không gian PostGIS trên Supabase `https://sjanyvewarxdjqapnvhn.supabase.co`; GitHub Actions xuất Web + Android APK 3D + iOS IPA 3D tại `https://github.com/khacdiep168/Laixe`; `flutter analyze`: 0 lỗi; `flutter test`: 13/13 pass).

---

## 1. Cấu Trúc Thư Mục Hiện Tại (v0.4.0)

```text
e:\Vibe Coding\laixe\
├── pubspec.yaml                           # Dependencies + flutter_test + flutter_lints (v0.4.0+4)
├── README.md                              # Hướng dẫn cài đặt, --dart-define và tính năng
├── setup.py                               # Script sinh android/ & ios/, đủ quyền Android 13+/iOS
├── remember.md                            # File hồ sơ kỹ thuật này
├── android/  ios/  windows/               # Đã khởi tạo đầy đủ 3 nền tảng
├── test\
│   └── navigation_test.dart               # 9 Unit Tests (GeoUtils, OSM Parser, TripRecord, NavigationController, CommunityReport)
└── lib\
    ├── main.dart                          # Entry point + quản lý Day/Night/Auto ThemeMode
    ├── controllers\
    │   └── navigation_controller.dart     # ChangeNotifier trung tâm (GPS, A→B, 3D, look-ahead, cộng đồng, giả lập, nhật ký)
    ├── core\
    │   ├── geo_utils.dart                 # segmentDistance, angleDiff, offsetPoint, projectOnPolyline, SpatialGrid (O(1))
    │   ├── audio_queue.dart               # Hàng đợi TTS tiếng Việt có ưu tiên + iOS audio ducking
    │   └── theme.dart                     # AppThemes (Light / OLED Dark / Auto 18h-6h) + darkMapFilter
    ├── models\
    │   └── models.dart                    # Vehicle, Alert, Road (fwd/bwd/oneway), Area (SpatialGrid), NavStep, Trip, PlaceResult, Pack
    ├── services\
    │   ├── api_service.dart               # Overpass/Nominatim/Valhalla (--dart-define), Isolate.run, parseMaxSpeed, Autocomplete
    │   ├── community_store.dart           # Báo cáo cộng đồng VN (5 loại + xác nhận chéo + đồng bộ COMMUNITY_API_URL)
    │   ├── offline_store.dart             # LRU cache, index tile O(1) không chặn UI, hủy tải, dọn tile mồ côi
    │   ├── places_store.dart              # Lưu Nhà / Công ty và lịch sử 10 địa điểm tìm gần nhất
    │   ├── trip_log_store.dart            # Lưu Nhật ký hành trình (tối đa 50 chuyến) & Điểm lái xe an toàn (0–100)
    │   └── route_simulator.dart           # Bộ giả lập GPS dọc tuyến bất kỳ + tuyến Demo TP.HCM (58 km/h)
    └── ui\
        ├── drive_page.dart                # Màn hình lái xe chính (Chế độ 3D/2D, A→B, VehicleMarker, Cộng đồng, Dark Mode)
        ├── hud_page.dart                  # Chế độ HUD nền đen OLED cực lớn + Lật gương ngang phản chiếu kính lái ô tô
        ├── trip_log_page.dart             # Màn hình Nhật ký hành trình & thống kê tổng quãng đường / điểm an toàn
        ├── offline_page.dart              # Quản lý tải vùng offline (ước lượng tile, thanh tiến trình, nút Hủy)
        └── widgets\
            ├── vehicle_marker.dart        # Tự vẽ biểu tượng Xe mô tô / Xe 50cc / Ô tô / Mũi tên hướng thẳng 12 giờ có đèn pha
            ├── route_planner_sheet.dart   # Bảng tìm đường A → B (Autocomplete, đảo chiều A ↔ B, xem tuyến / chạy giả lập)
            └── community_sheets.dart      # Bảng gửi báo cáo cộng đồng 5 loại & bảng xác nhận chéo (Vẫn còn / Đã hết)
```

---

## 2. Lịch Sử Nâng Cấp Đã Hoàn Thành

### Bản `0.2.0+2` (P0 + Nền tảng P1)
- [x] Tách kiến trúc module, sửa lỗi khóa camera (`_followUser`, Recenter, Heading-up, zoom theo tốc độ).
- [x] Sửa lỗi kẹt bước rẽ bằng `projectOnPolyline` + ETA còn lại; `Isolate.run` + `SpatialGrid` O(1) + LRU cache + index tile O(1).
- [x] Cải tiến OSM parser (`50 km/h`, `VN:urban`, `maxspeed:forward/backward`, `oneway=-1`, `direction` camera).
- [x] Autocomplete + Route Preview + Dark Mode ban đêm + AudioQueue ưu tiên + RouteSimulator Demo.

### Bản `0.3.0+3` (P1 Tiếp theo)
- [x] Tách `NavigationController`, thêm Địa điểm yêu thích (**Nhà/Công ty**) + Lịch sử tìm kiếm (`PlacesStore`).
- [x] **Chế độ HUD phản chiếu kính lái ô tô** (`HudPage` nền đen OLED + lật gương ngang).
- [x] **Nhật ký hành trình & Điểm lái xe an toàn** (`TripLogStore` + `TripLogPage`).

### Bản `0.4.0+4` (P2 Nền tảng + UX Dẫn Đường 3D & A → B)
- [x] **Tìm đường từ điểm A → điểm B (`RoutePlannerSheet`):** Chọn tự do điểm đi A và điểm đến B bằng Autocomplete, đảo chiều A ↔ B, tự zoom bao trọn toàn tuyến và cho phép **Chạy giả lập ngay dọc tuyến A → B vừa tìm**.
- [x] **Biểu tượng Xe tùy biến & Chạy thẳng theo hướng đầu xe (`VehicleMarker`):** Tự vẽ từ trên xuống hình **Xe mô tô (đỏ)**, **Xe 50cc/điện (xanh ngọc)**, **Xe ô tô (xanh dương)** có nón đèn pha phía trước (hoặc bấm nút đổi sang Mũi tên dẫn đường); camera dịch nhìn trước đầu xe (`offsetPoint`) và xoay bản đồ theo hướng chạy (`Heading-up`).
- [x] **Chế độ xem 3D (`is3dMode` + nút `2D/3D`):** Phối cảnh nghiêng 3D mượt mà (`TweenAnimationBuilder` + `Matrix4` perspective + dải chân trời phía trên), hoạt động trên cả **Windows Desktop, Android và iOS**.
- [x] **Cộng đồng giao thông Việt Nam (`CommunityStore` + `community_sheets.dart`):** Báo cáo 5 loại (*Camera phạt nguội, Biển tốc độ 40–90 km/h, Kẹt xe, Tai nạn, Ngập nước*), xác nhận chéo (*Vẫn còn / Đã hết*, tự ẩn khi hết hiệu lực), áp dụng giới hạn tốc độ cộng đồng khi OSM thiếu và sẵn sàng đồng bộ backend qua `--dart-define=COMMUNITY_API_URL`.

### Bản `0.5.0+5` (Bản đồ 3D WebGL thật + A → B trực tiếp + UI Google Maps 3D)
- [x] **Động cơ bản đồ 3D WebGL (`assets/map3d.html` + `lib/ui/widgets/map3d_view.dart`):** Nhúng **MapLibre GL JS + OpenFreeMap Liberty/Dark 3D** qua `webview_windows` (Edge WebView2) với **tòa nhà 3D nổi khối (`fill-extrusion`)**, góc nghiêng camera `62°`, đường vector sắc nét, tuyến xanh lam có viền trắng, và biểu tượng **Ô tô trắng / Xe mô tô / Xe 50cc** nằm phẳng theo mặt đường 3D (`pitchAlignment: 'map'`). Fallback an toàn sang `flutter_map` trên Mobile.
- [x] **Nhập trực tiếp Điểm đi (A) & Điểm đến (B) ngay trên màn hình chính:** Có nút đảo chiều `A ↔ B`, Autocomplete cho cả 2 ô, và tự động tìm tọa độ khi bấm **Tìm đường A→B** hoặc **Chạy 3D giả lập** kể cả khi chỉ gõ chữ mà chưa bấm chọn gợi ý.
- [x] **Giao diện dẫn đường chuẩn ảnh mẫu Google Maps 3D:** Banner xanh ngọc đậm (`#0D6E5B`) kèm thanh gợi ý làn đường ở trên, cột nút tròn trắng tối giản bên phải, biển giới hạn tốc độ vuông + km/h ở góc dưới trái, và thanh đáy hiển thị thời gian còn lại (xanh lá) • khoảng cách • ETA • nút **Thoát**.

### Bản `0.6.0+6` (P2 Hoàn Thiện + P3: Xe tải, Supabase PostGIS, Phạt nguội CSGT, Cài đặt, CI/CD)
- [x] **Hồ sơ Xe tải (`Vehicle.truck`):** Valhalla `costing: 'truck'`, trần 70 km/h theo Thông tư 38/2024 và biểu tượng **Xe tải 3D** riêng trên bản đồ WebGL.
- [x] **Backend Supabase + PostGIS (`backend/supabase_schema.sql` + `CommunityStore`):** Sẵn sàng đồng bộ cộng đồng đa người dùng bằng `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...` (có PostGIS GIST index, RLS và hàm RPC `vote_traffic_report`).
- [x] **Tra cứu phạt nguội CSGT (`lib/ui/fine_lookup_page.dart`):** Lưu danh sách biển số xe cá nhân, sao chép nhanh biển số chuẩn hóa và mở trực tiếp cổng chính thức `csgt.vn` ngay trong app.
- [x] **Cài đặt lái xe (`lib/ui/settings_page.dart`):** Tùy chỉnh dung sai vượt tốc độ (`+0/+3/+5 km/h`), khoảng cách báo trước camera (`300/400/600m`), tốc độ giả lập Demo (`40/58/75/95 km/h`) và nút đồng bộ backend cộng đồng.
- [x] **CI/CD GitHub Actions (`.github/workflows/flutter_ci.yml`):** Tự động chạy `flutter analyze`, `flutter test` và build file **Android Release APK** trên đám mây.

### Bản `0.7.0+7` (Đồng bộ 3D WebGL trên cả 4 nền tảng + Cảnh báo tốc độ VN + Mở rộng Camera toàn quốc)
- [x] **Bản đồ 3D WebGL cho iOS `.ipa` & Android `.apk` (`webview_flutter`):** `map3d_view_io.dart` tải trực tiếp `assets/map3d.html` trên cả iOS, Android và Windows; `map3d_view_web.dart` tải qua iframe + `PointerInterceptor` trên Web/Safari.
- [x] **Dẫn đường GPS thật & Cảnh báo chuyên nghiệp:** Tách nút chính **Bắt đầu đi (GPS)** và **Xem tuyến** (giả lập chuyển vào menu ⋮); tự tính tốc độ & hướng thật khi Safari Web trả `pos.speed = 0`; tự áp dụng giới hạn tốc độ chuẩn Thông tư 38/2024 khi OSM thiếu `maxspeed`; tự đọc giọng nói khi đổi giới hạn tốc độ; thẻ cảnh báo đỏ/cam nổi bật khi vượt tốc độ hoặc gặp camera.
- [x] **Kho dữ liệu Supabase PostGIS mở rộng:** Nạp **28 điểm camera & biển tốc độ** trên các trục QL.22, TP.HCM, QL.51, Cao tốc Long Thành – Dầu Giây, Trung Lương, Hà Nội, Đà Nẵng kèm hàm RPC `get_nearby_reports`.

---

## 3. Lộ Trình Nâng Cấp Tiếp Theo (P2 Hoàn Thiện → P3)

1. **Triển khai Backend thật (Supabase / PostGIS):** Kết nối `COMMUNITY_API_URL` với database PostGIS thật để chia sẻ báo cáo cộng đồng thời gian thực giữa nhiều người dùng và đóng gói gói dữ liệu tốc độ/camera theo tỉnh/thành phố.
2. **SQLite + R-Tree (`drift` / `sqflite`):** Thay file JSON phẳng cho dữ liệu cảnh báo quy mô lớn.
3. **Bản đồ Vector Tiles (`maplibre_gl` + PMTiles/MBTiles) trên Mobile** khi build Android/iOS thực tế.
4. **P3 (Thương mại hóa):** Android Auto / Apple CarPlay, tra cứu phạt nguội theo biển số, hồ sơ xe tải, bong bóng tốc độ nổi (Android Overlay), CI/CD & build APK/AAB trên máy có Android Studio.
