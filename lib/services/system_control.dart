import 'dart:io';
import 'package:flutter/services.dart';

class SystemControl {
  static const _systemChannel = MethodChannel('max_alsaqaf/system_control');
  static const _intentChannel = MethodChannel('max_alsaqaf/intent');

  /// الدخول في وضع Picture-in-Picture
  static Future<bool> enterPip({int width = 16, int height = 9, bool isPlaying = true}) async {
    if (!Platform.isAndroid) return false;
    try {
      final bool? success = await _systemChannel.invokeMethod('enterPip', {
        'width': width,
        'height': height,
        'isPlaying': isPlaying,
      });
      return success ?? false;
    } catch (_) {
      return false;
    }
  }

  /// تحديث حالة أزرار نافذة PiP
  static Future<void> updatePipActions({required bool isPlaying}) async {
    if (!Platform.isAndroid) return;
    try {
      await _systemChannel.invokeMethod('updatePipActions', {
        'isPlaying': isPlaying,
      });
    } catch (_) {}
  }

  /// فحص هل يدعم الجهاز PiP
  static Future<bool> isPipSupported() async {
    if (!Platform.isAndroid) return false;
    try {
      final bool? supported = await _systemChannel.invokeMethod('isPipSupported');
      return supported ?? false;
    } catch (_) {
      return false;
    }
  }

  /// ضبط سطوع الشاشة (من 0.0 إلى 1.0)
  static Future<void> setBrightness(double brightness) async {
    if (!Platform.isAndroid) return;
    try {
      await _systemChannel.invokeMethod('setBrightness', {
        'brightness': brightness.clamp(0.01, 1.0),
      });
    } catch (_) {}
  }

  /// إعادة ضبط سطوع الشاشة إلى الوضع الافتراضي لعدم قفل اللوحة السريعة
  static Future<void> resetBrightness() async {
    if (!Platform.isAndroid) return;
    try {
      await _systemChannel.invokeMethod('resetBrightness');
    } catch (_) {}
  }

  /// قراءة سطوع الشاشة
  static Future<double> getBrightness() async {
    if (!Platform.isAndroid) return 0.5;
    try {
      final double? b = await _systemChannel.invokeMethod('getBrightness');
      if (b != null && b >= 0) return b;
    } catch (_) {}
    return 0.5;
  }

  /// ضبط مستوى صوت الوسائط (من 0.0 إلى 1.0)
  static Future<void> setVolume(double volume) async {
    if (!Platform.isAndroid) return;
    try {
      await _systemChannel.invokeMethod('setVolume', {
        'volume': volume.clamp(0.0, 1.0),
      });
    } catch (_) {}
  }

  /// قراءة مستوى صوت الوسائط
  static Future<double> getVolume() async {
    if (!Platform.isAndroid) return 0.5;
    try {
      final double? v = await _systemChannel.invokeMethod('getVolume');
      if (v != null) return v;
    } catch (_) {}
    return 0.5;
  }

  /// تثبيت قفل النشاط لمنع سكون المعالج واستمرار تشغيل الصوت والشاشة مقفلة
  static Future<void> acquireWakeLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _systemChannel.invokeMethod('acquireWakeLock');
    } catch (_) {}
  }

  /// إفلات قفل النشاط
  static Future<void> releaseWakeLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _systemChannel.invokeMethod('releaseWakeLock');
    } catch (_) {}
  }

  /// الحصول على مسار الفيديو المطلوب تشغيله من الخارج
  static Future<String?> getIntentVideo() async {
    if (!Platform.isAndroid) return null;
    try {
      final String? path = await _intentChannel.invokeMethod('getIntentVideo');
      return path;
    } catch (_) {
      return null;
    }
  }

  /// الاستماع للأحداث الخارجية
  static void setIntentHandler(Function(String) onNewVideo) {
    if (!Platform.isAndroid) return;
    _intentChannel.setMethodCallHandler((call) async {
      if (call.method == 'onNewVideo') {
        final path = call.arguments as String?;
        if (path != null && path.isNotEmpty) {
          onNewVideo(path);
        }
      }
    });
  }

  static void setPipHandler({
    required Function(bool) onPipChanged,
    required Function(String) onPipAction,
  }) {
    if (!Platform.isAndroid) return;
    _systemChannel.setMethodCallHandler((call) async {
      if (call.method == 'onPipChanged') {
        final inPip = call.arguments as bool? ?? false;
        onPipChanged(inPip);
      } else if (call.method == 'onPipAction') {
        final action = call.arguments as String? ?? '';
        onPipAction(action);
      }
    });
  }
}
