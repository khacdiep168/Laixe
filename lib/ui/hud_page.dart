import 'package:flutter/material.dart';
import '../controllers/navigation_controller.dart';

/// Chế độ HUD (Head-Up Display) nền đen OLED tuyệt đối, chữ cực lớn.
/// Hỗ trợ lật gương ngang (Mirror Mode) để đặt điện thoại lên taplo phản chiếu kính lái ban đêm.
class HudPage extends StatefulWidget {
  const HudPage({super.key, required this.controller});
  final NavigationController controller;

  @override
  State<HudPage> createState() => _HudPageState();
}

class _HudPageState extends State<HudPage> {
  bool _mirrored = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (_, __) {
            final c = widget.controller;
            final over = c.isOverspeed;
            final speedColor = over ? Colors.redAccent : const Color(0xFF00E676);

            final hudContent = Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Hướng dẫn rẽ & quãng đường còn lại
                  if (c.trip != null)
                    Column(
                      children: [
                        Text(
                          c.currentInstruction,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.cyanAccent,
                            fontSize: 30,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          c.formatRemaining(),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 20,
                          ),
                        ),
                      ],
                    )
                  else
                    const Text(
                      'CHẾ ĐỘ HUD LÁI XE',
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: 18,
                        letterSpacing: 2,
                      ),
                    ),

                  // Trung tâm: Tốc độ cực lớn + Biển giới hạn tốc độ
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${c.speed}',
                            style: TextStyle(
                              color: speedColor,
                              fontSize: 120,
                              height: 1.0,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            over ? 'VƯỢT TỐC ĐỘ!' : 'km/h',
                            style: TextStyle(
                              color: over ? Colors.redAccent : Colors.white60,
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 36),
                      Container(
                        width: 110,
                        height: 110,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black,
                          border: Border.all(color: Colors.redAccent, width: 10),
                        ),
                        child: Text(
                          c.limit?.toString() ?? '--',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 42,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Cảnh báo camera / biển báo phía trước
                  SizedBox(
                    height: 52,
                    child: c.activeWarning != null
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade900,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  color: Colors.white,
                                  size: 28,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  c.activeWarning!,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            );

            return Stack(
              children: [
                Center(
                  child: _mirrored
                      ? Transform.flip(flipX: true, child: hudContent)
                      : hudContent,
                ),
                // Thanh công cụ HUD góc trên phải (không bị lật để dễ bấm)
                Positioned(
                  top: 8,
                  right: 12,
                  child: Row(
                    children: [
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor:
                              _mirrored ? Colors.cyanAccent : Colors.white70,
                          side: BorderSide(
                            color:
                                _mirrored ? Colors.cyanAccent : Colors.white38,
                          ),
                        ),
                        icon: const Icon(Icons.flip),
                        label: Text(_mirrored ? 'Đang lật gương' : 'Lật kính lái'),
                        onPressed: () => setState(() => _mirrored = !_mirrored),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'Thoát chế độ HUD',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
