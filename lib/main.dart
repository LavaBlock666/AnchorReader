import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/palette.dart';
import 'app/providers.dart';
import 'app/theme.dart';
import 'core/db/app_database.dart';
import 'data/repositories/book_repository.dart';
import 'data/services/system/custom_font_service.dart';
import 'data/services/system/launch_theme_sync.dart';
import 'domain/theme/app_theme_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GestureBinding.instance.resamplingEnabled = true;
  await SystemChrome.setPreferredOrientations(
    const [DeviceOrientation.portraitUp],
  );
  final db = AppDatabase();
  await CustomFontService(db).loadAllRegisteredFonts();
  final initialPrefs = await BookRepository(db).getReaderPreferences();
  final initialPreset = resolveActiveThemePreset(
    initialPrefs.themeId,
    initialPrefs.customTheme,
  );
  final initialColors = AnchorColors.fromPreset(initialPreset);
  SystemChrome.setSystemUIOverlayStyle(
    systemOverlayStyleForSurface(initialColors.topBar, initialColors.paper),
  );
  unawaited(syncNativeLaunchTheme(initialColors));
  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        initialReaderPreferencesProvider.overrideWithValue(initialPrefs),
      ],
      child: const AnchorReaderApp(),
    ),
  );
}
