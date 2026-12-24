"""Sinh thư mục android/ và ios/, rồi thêm đầy đủ quyền cho Android 13+ và iOS.
Chạy: python setup.py (tùy chọn biến môi trường APP_ORG=vn.tencongty)
"""
import os
import pathlib
import plistlib
import shutil
import subprocess

flutter = shutil.which('flutter') or exit('Chưa cài Flutter SDK')
org = os.environ.get('APP_ORG', 'vn.laixeantoan')

subprocess.run(
    [flutter, 'create', '--platforms=android,ios', '--org', org, '.'],
    check=True,
)

# Xóa widget_test.dart mặc định nếu Flutter tạo ra, giữ nguyên test/navigation_test.dart.
default_test = pathlib.Path('test/widget_test.dart')
if default_test.exists():
    default_test.unlink()

manifest = pathlib.Path('android/app/src/main/AndroidManifest.xml')
xml = manifest.read_text(encoding='utf-8')
if 'ACCESS_FINE_LOCATION' not in xml:
    names = [
        'INTERNET',
        'ACCESS_FINE_LOCATION',
        'ACCESS_COARSE_LOCATION',
        'ACCESS_BACKGROUND_LOCATION',
        'FOREGROUND_SERVICE',
        'FOREGROUND_SERVICE_LOCATION',
        'POST_NOTIFICATIONS',
        'WAKE_LOCK',
    ]
    extra = ''.join(
        f'<uses-permission android:name="android.permission.{n}"/>\n    '
        for n in names
    )
    extra += (
        '<queries><intent><action android:name="android.intent.action.TTS_SERVICE"/>'
        '</intent></queries>\n    '
    )
    manifest.write_text(
        xml.replace('<application', extra + '<application', 1),
        encoding='utf-8',
    )

plist_path = pathlib.Path('ios/Runner/Info.plist')
info = plistlib.loads(plist_path.read_bytes())
info['NSLocationWhenInUseUsageDescription'] = (
    'Dùng vị trí để dẫn đường và cảnh báo tốc độ, camera phạt nguội.'
)
info['NSLocationAlwaysAndWhenInUseUsageDescription'] = (
    'Dùng vị trí khi chạy nền để tiếp tục cảnh báo tốc độ và camera khi tắt màn hình.'
)
info['UIBackgroundModes'] = ['location', 'audio']
plist_path.write_bytes(plistlib.dumps(info))

subprocess.run([flutter, 'pub', 'get'], check=True)
print('Xong. Chạy kiểm thử: flutter test  |  Chạy app: flutter run')
