import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Mức độ ưu tiên lời nhắc giọng nói khi lái xe.
enum SpeechPriority {
  normal,   // Biển báo chung
  high,     // Hướng dẫn rẽ
  critical, // Vượt tốc độ, camera phạt nguội
}

class _SpeechItem {
  _SpeechItem(this.text, this.priority, this.createdAt);
  final String text;
  final SpeechPriority priority;
  final DateTime createdAt;
}

/// Hàng đợi đọc TTS có ưu tiên, tự động bỏ tin cũ quá hạn và cấu hình
/// audio ducking (giảm nhỏ nhạc nền trên iOS/Android khi phát cảnh báo).
class AudioQueue {
  final FlutterTts _tts = FlutterTts();
  final List<_SpeechItem> _queue = [];
  bool _speaking = false;
  bool _disposed = false;
  bool enabled = true;

  Future<void> init() async {
    await _tts.setLanguage('vi-VN');
    await _tts.setSpeechRate(0.52);
    await _tts.setVolume(1.0);
    await _tts.awaitSpeakCompletion(true).catchError((_) {});

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await _tts.setSharedInstance(true).catchError((_) {});
      await _tts
          .setIosAudioCategory(
            IosTextToSpeechAudioCategory.playback,
            [
              IosTextToSpeechAudioCategoryOptions.mixWithOthers,
              IosTextToSpeechAudioCategoryOptions.duckOthers,
              IosTextToSpeechAudioCategoryOptions.interruptSpokenAudioAndMixWithOthers,
            ],
            IosTextToSpeechAudioMode.voicePrompt,
          )
          .catchError((_) {});
    }
  }

  /// Đưa một câu nhắc vào hàng đợi theo mức ưu tiên.
  void enqueue(String text, {SpeechPriority priority = SpeechPriority.normal}) {
    if (!enabled || _disposed || text.trim().isEmpty) return;

    // Tránh lặp lại chính xác câu đang chờ trong hàng đợi.
    if (_queue.any((e) => e.text == text)) return;

    final item = _SpeechItem(text, priority, DateTime.now());

    // Cảnh báo critical có thể cắt ngang lời nhắc mức thấp hơn nếu đang đọc.
    if (priority == SpeechPriority.critical && _speaking) {
      _queue.insert(0, item);
      _tts.stop();
      return;
    }

    _queue.add(item);
    // Sắp xếp ưu tiên cao lên đầu, cùng mức thì giữ thứ tự thời gian.
    _queue.sort((a, b) {
      final p = b.priority.index.compareTo(a.priority.index);
      return p != 0 ? p : a.createdAt.compareTo(b.createdAt);
    });

    // Giới hạn hàng đợi tối đa 4 câu để tránh nói trễ quá lâu.
    if (_queue.length > 4) {
      _queue.removeRange(4, _queue.length);
    }

    if (!_speaking) {
      _drain();
    }
  }

  Future<void> _drain() async {
    if (_speaking || _disposed) return;
    _speaking = true;
    try {
      while (_queue.isNotEmpty && !_disposed && enabled) {
        final next = _queue.removeAt(0);
        // Bỏ qua lời nhắc đã chờ quá 8 giây (không còn hợp thời khi đang lái xe).
        if (DateTime.now().difference(next.createdAt).inSeconds > 8) continue;
        await _tts.speak(next.text);
      }
    } catch (_) {
      // Bỏ qua lỗi TTS tạm thời để không ảnh hưởng luồng dẫn đường.
    } finally {
      _speaking = false;
    }
  }

  void clear() {
    _queue.clear();
    _tts.stop().catchError((_) {});
  }

  Future<void> dispose() async {
    _disposed = true;
    _queue.clear();
    await _tts.stop().catchError((_) {});
  }
}
