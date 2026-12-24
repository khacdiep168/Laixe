import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_windows/webview_windows.dart';

const _csgtLookupUrl = 'https://www.csgt.vn/tra-cuu-phuong-tien-vi-pham.html';

/// Màn hình Tra cứu Phạt Nguội từ cổng chính thức Cục CSGT (csgt.vn).
/// Lưu danh sách biển số xe của người dùng và hỗ trợ sao chép nhanh để tra cứu hợp pháp.
class FineLookupPage extends StatefulWidget {
  const FineLookupPage({super.key});

  @override
  State<FineLookupPage> createState() => _FineLookupPageState();
}

class _FineLookupPageState extends State<FineLookupPage> {
  static const _kPlates = 'saved_license_plates';
  final _plateCtrl = TextEditingController();
  final _wv = WebviewController();

  List<String> _plates = [];
  bool _showPortal = false;
  bool _wvReady = false;

  bool get _supportsEmbeddedWebView =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    _loadPlates();
  }

  Future<void> _loadPlates() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _plates = prefs.getStringList(_kPlates) ?? []);
  }

  Future<void> _savePlates() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kPlates, _plates);
  }

  Future<void> _addPlate() async {
    final clean = _plateCtrl.text.trim().toUpperCase();
    if (clean.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nhập biển số hợp lệ (VD: 51G-123.45)')),
      );
      return;
    }
    if (!_plates.contains(clean)) {
      setState(() => _plates.insert(0, clean));
      await _savePlates();
    }
    _plateCtrl.clear();
  }

  Future<void> _openCsgtPortal(String plate) async {
    // Chuẩn hóa chỉ lấy chữ và số để dán trực tiếp vào ô biển số trên csgt.vn
    final stripped = plate.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    await Clipboard.setData(ClipboardData(text: stripped));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Đã sao chép "$stripped". Dán vào cổng CSGT và nhập mã bảo mật để tra cứu.',
        ),
      ),
    );

    if (!_supportsEmbeddedWebView) return;
    setState(() => _showPortal = true);
    if (!_wvReady) {
      await _wv.initialize();
      await _wv.loadUrl(_csgtLookupUrl);
      if (mounted) setState(() => _wvReady = true);
    } else {
      await _wv.loadUrl(_csgtLookupUrl);
    }
  }

  @override
  void dispose() {
    _plateCtrl.dispose();
    if (_wvReady) _wv.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tra cứu phạt nguội (CSGT)'),
        actions: [
          if (_showPortal)
            TextButton(
              onPressed: () => setState(() => _showPortal = false),
              child: const Text('Danh sách biển số'),
            ),
        ],
      ),
      body: _showPortal && _supportsEmbeddedWebView
          ? (_wvReady
              ? Webview(_wv)
              : const Center(child: CircularProgressIndicator()))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Lưu biển số xe của bạn để tra cứu nhanh trên cổng chính thức Cục CSGT (csgt.vn):',
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _plateCtrl,
                                textCapitalization:
                                    TextCapitalization.characters,
                                onSubmitted: (_) => _addPlate(),
                                decoration: const InputDecoration(
                                  hintText: 'VD: 51G-123.45 hoặc 59A1-678.90',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              icon: const Icon(Icons.add),
                              label: const Text('Lưu'),
                              onPressed: _addPlate,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (_plates.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Text(
                        'Chưa lưu biển số nào.\nThêm biển số ở trên rồi bấm "Tra cứu" để mở cổng CSGT.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                for (var i = 0; i < _plates.length; i++)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.directions_car_outlined),
                      title: Text(
                        _plates[i],
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                        ),
                      ),
                      subtitle: const Text('Nguồn chính thức: csgt.vn'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FilledButton.tonal(
                            onPressed: () => _openCsgtPortal(_plates[i]),
                            child: const Text('Tra cứu'),
                          ),
                          IconButton(
                            tooltip: 'Xóa biển số',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              setState(() => _plates.removeAt(i));
                              await _savePlates();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
