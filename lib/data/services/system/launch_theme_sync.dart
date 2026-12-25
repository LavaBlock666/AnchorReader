import 'package:flutter/services.dart';

import '../../../app/palette.dart';

/// Syncs the active theme's background and brightness to Android `SharedPreferences`
/// so the next cold start uses the exact saved theme from frame 0.
Future<void> syncNativeLaunchTheme(AnchorColors colors) async {
  try {
    await const MethodChannel('anchorreader/system_info').invokeMethod<void>(
      'setLaunchTheme',
      <String, Object>{
        'paperArgb': colors.paper.toARGB32(),
        'topBarArgb': colors.topBar.toARGB32(),
        'isDark': colors.isDark,
      },
    );
  } on MissingPluginException {
    // Non-Android / widget tests.
  } catch (_) {
    // Best-effort cache sync; never block app startup or theme switching.
  }
}
