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

/// 设备热状态级别（对应 Android PowerManager.THERMAL_STATUS_*）。
enum ThermalLevel {
  none(0, '正常'),
  light(1, '微温'),
  moderate(2, '轻度发热'),
  severe(3, '严重过热'),
  critical(4, '极度过热'),
  emergency(5, '紧急过热'),
  shutdown(6, '关机保护');

  const ThermalLevel(this.androidCode, this.label);

  final int androidCode;
  final String label;

  static ThermalLevel fromAndroidCode(int code) {
    if (code <= 0) return ThermalLevel.none;
    if (code >= ThermalLevel.shutdown.androidCode) return ThermalLevel.shutdown;
    return ThermalLevel.values.firstWhere(
      (e) => e.androidCode == code,
      orElse: () => ThermalLevel.none,
    );
  }
}

/// 设备当前热状态与电池温度快照。
class ThermalSnapshot {
  const ThermalSnapshot({
    this.level = ThermalLevel.none,
    this.batteryTempC,
  });

  final ThermalLevel level;
  final double? batteryTempC;

  String get displayLabel {
    final temp = batteryTempC;
    if (temp == null || temp <= 0) return level.label;
    return '${level.label} · ${temp.toStringAsFixed(1)}°C';
  }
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

  Future<ThermalSnapshot> readThermalStatus() async {
    var code = 0;
    double? tempC;
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'getThermalStatus',
      );
      if (result != null) {
        final rawStatus = result['status'];
        if (rawStatus is num) {
          code = rawStatus.toInt();
        }
        final rawTemp = result['batteryTempC'];
        if (rawTemp is num && rawTemp > 0) {
          tempC = rawTemp.toDouble();
        }
      }
    } on MissingPluginException {
      // Desktop / widget tests.
    } catch (_) {
      // Ignore transient platform channel errors.
    }
    return ThermalSnapshot(
      level: ThermalLevel.fromAndroidCode(code),
      batteryTempC: tempC,
    );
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
