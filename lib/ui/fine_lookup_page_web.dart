import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;

const _csgtLookupUrl = 'https://www.csgt.vn/tra-cuu-phuong-tien-vi-pham.html';

class FineLookupPage extends StatefulWidget {
  const FineLookupPage({super.key});

  @override
  State<FineLookupPage> createState() => _FineLookupPageState();
}

class _FineLookupPageState extends State<FineLookupPage> {
  static const _kPlates = 'saved_license_plates';
  final _plateCtrl = TextEditingController();
  List<String> _plates = [];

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
    final stripped = plate.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    await Clipboard.setData(ClipboardData(text: stripped));
    web.window.open(_csgtLookupUrl, '_blank');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Đã sao chép "$stripped" và mở cổng CSGT trong tab mới.',
        ),
      ),
    );
  }

  @override
  void dispose() {
    _plateCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tra cứu phạt nguội (CSGT)')),
      body: ListView(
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
                          textCapitalization: TextCapitalization.characters,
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
