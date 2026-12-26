import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/widgets/smooth_scroll_behavior.dart';
import '../data/services/system/launch_theme_sync.dart';
import '../domain/theme/app_theme_config.dart';
import '../features/library/library_page.dart';
import 'palette.dart';
import 'providers.dart';
import 'theme.dart';

class AnchorReaderApp extends ConsumerWidget {
  const AnchorReaderApp({super.key, this.seedSample = true});

  final bool seedSample;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<AppThemePreset>(activeThemePresetProvider, (_, next) {
      unawaited(syncNativeLaunchTheme(AnchorColors.fromPreset(next)));
    });
    final preset = ref.watch(activeThemePresetProvider);
    final uiFontFamily = ref.watch(activeUiFontFamilyProvider);
    final uiFontScale = ref.watch(activeUiFontScaleProvider);
    final colors = AnchorColors.fromPreset(preset);
    final theme = buildAnchorTheme(colors: colors, fontFamily: uiFontFamily);
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis == Axis.vertical) {
          final service = ref.read(translationServiceProvider);
          if (notification is ScrollStartNotification ||
              notification is ScrollUpdateNotification) {
            service.setUiScrolling(true);
          } else if (notification is ScrollEndNotification) {
            service.setUiScrolling(false);
          }
        }
        return false;
      },
      child: MaterialApp(
        title: 'AnchorReader',
        debugShowCheckedModeBanner: false,
        scrollBehavior: const AnchorScrollBehavior(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('en', 'US'),
        ],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: theme,
        themeAnimationDuration: const Duration(milliseconds: 160),
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              textScaler: TextScaler.linear(uiFontScale),
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: LibraryPage(seedSample: seedSample),
      ),
    );
  }
}
