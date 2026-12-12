import 'package:flutter/services.dart';

/// 电量与本地时间快照（用于内置通知栏）。
class SystemStatusSnapshot {
  const SystemStatusSnapshot({
    required this.timeText,
    required this.batteryLevel,
    required this.charging,
  });

  final String timeText;
  final int batteryLevel;
  final bool charging;
}

/// 读取当前设备时间与 Android 电量信息；测试或桌面环境下优雅回退。
class SystemStatusService {
  const SystemStatusService();

  static const _channel = MethodChannel('anchorreader/system_info');

  static String formatTime(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  Future<SystemStatusSnapshot> read() async {
    var level = -1;
    var charging = false;
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'getBatteryInfo',
      );
      if (result != null) {
        final rawLevel = result['level'];
        if (rawLevel is num) {
          level = rawLevel.toInt().clamp(-1, 100);
        }
        charging = result['charging'] == true;
      }
    } on MissingPluginException {
      // Desktop / widget tests.
    } catch (_) {
      // Ignore transient platform channel errors.
    }
    return SystemStatusSnapshot(
      timeText: formatTime(DateTime.now()),
      batteryLevel: level,
      charging: charging,
    );
  }
}
