import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'palette.dart';

/// 根据顶部表面色与底部导航背景色生成匹配的状态栏/导航栏图标样式。
SystemUiOverlayStyle systemOverlayStyleForSurface(
  Color topSurface,
  Color navSurface,
) {
  final topDark =
      ThemeData.estimateBrightnessForColor(topSurface) == Brightness.dark;
  final navDark =
      ThemeData.estimateBrightnessForColor(navSurface) == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: topDark ? Brightness.light : Brightness.dark,
    statusBarBrightness: topDark ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: navSurface,
    systemNavigationBarIconBrightness:
        navDark ? Brightness.light : Brightness.dark,
  );
}

ThemeData buildAnchorTheme({
  AnchorColors colors = AnchorColors.light,
  String? fontFamily,
}) {
  final ink = colors.ink;
  final paper = colors.paper;
  final accent = colors.brand;
  final isDark = colors.isDark;
  final brightness = isDark ? Brightness.dark : Brightness.light;
  final cardRadius = colors.cardRadius;
  final controlRadius = (cardRadius * 0.7).clamp(4.0, 18.0);
  final smallRadius = (cardRadius * 0.55).clamp(4.0, 14.0);

  final Color containerLowest;
  final Color containerLow;
  final Color container;
  final Color containerHigh;
  final Color containerHighest;

  if (isDark) {
    containerLowest = Color.alphaBlend(
      Colors.black.withValues(alpha: 0.25),
      paper,
    );
    containerLow = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.04),
      paper,
    );
    container = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.07),
      paper,
    );
    containerHigh = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.11),
      paper,
    );
    containerHighest = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.15),
      paper,
    );
  } else if (paper.computeLuminance() > 0.96) {
    containerLowest = paper;
    containerLow = Color.alphaBlend(ink.withValues(alpha: 0.025), paper);
    container = Color.alphaBlend(ink.withValues(alpha: 0.045), paper);
    containerHigh = Color.alphaBlend(ink.withValues(alpha: 0.07), paper);
    containerHighest = Color.alphaBlend(ink.withValues(alpha: 0.095), paper);
  } else {
    containerLowest = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.85),
      paper,
    );
    containerLow = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.55),
      paper,
    );
    container = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.35),
      paper,
    );
    containerHigh = Color.alphaBlend(ink.withValues(alpha: 0.05), paper);
    containerHighest = Color.alphaBlend(ink.withValues(alpha: 0.08), paper);
  }

  final onSurfaceVariant = ink.withValues(alpha: isDark ? 0.72 : 0.66);
  final outline = ink.withValues(alpha: isDark ? 0.28 : 0.24);
  final outlineVariant = ink.withValues(alpha: isDark ? 0.16 : 0.13);

  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: brightness,
    surface: paper,
  ).copyWith(
    primary: accent,
    onPrimary: colors.onBrand,
    primaryContainer: Color.alphaBlend(
      accent.withValues(alpha: isDark ? 0.28 : 0.18),
      paper,
    ),
    onPrimaryContainer: ink,
    secondary: colors.translation,
    onSecondary: colors.onBrand,
    secondaryContainer: containerHigh,
    onSecondaryContainer: ink,
    surface: paper,
    onSurface: ink,
    onSurfaceVariant: onSurfaceVariant,
    outline: outline,
    outlineVariant: outlineVariant,
    surfaceContainerLowest: containerLowest,
    surfaceContainerLow: containerLow,
    surfaceContainer: container,
    surfaceContainerHigh: containerHigh,
    surfaceContainerHighest: containerHighest,
    inverseSurface: ink,
    onInverseSurface: paper,
  );

  final dividerColor = outlineVariant;

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: fontFamily,
    extensions: <ThemeExtension<dynamic>>[colors],
    colorScheme: scheme,
    scaffoldBackgroundColor: paper,
    canvasColor: colors.surfaceElevated,
    dividerColor: dividerColor,
    textTheme: TextTheme(
      headlineMedium: TextStyle(
        color: ink,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      titleLarge: TextStyle(color: ink, fontWeight: FontWeight.w700),
      titleMedium: TextStyle(color: ink, fontWeight: FontWeight.w600),
      titleSmall: TextStyle(color: ink, fontWeight: FontWeight.w600),
      bodyLarge: TextStyle(color: ink, height: 1.55),
      bodyMedium: TextStyle(color: ink, height: 1.45),
      bodySmall: TextStyle(color: onSurfaceVariant),
      labelLarge: TextStyle(color: ink),
      labelMedium: TextStyle(color: onSurfaceVariant),
      labelSmall: TextStyle(color: onSurfaceVariant),
    ),
    iconTheme: IconThemeData(color: ink),
    appBarTheme: AppBarTheme(
      backgroundColor: paper,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      systemOverlayStyle: systemOverlayStyleForSurface(paper, paper),
    ),
    cardTheme: CardThemeData(
      color: colors.surfaceCard,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(color: outlineVariant),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(color: outlineVariant),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(cardRadius.clamp(12.0, 28.0)),
        ),
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: colors.surfaceElevated,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: colors.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        side: BorderSide(color: outlineVariant),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: onSurfaceVariant,
      textColor: ink,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: containerLow,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(smallRadius),
        borderSide: BorderSide(color: outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(smallRadius),
        borderSide: BorderSide(color: outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(smallRadius),
        borderSide: BorderSide(color: accent, width: 1.6),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: container,
      selectedColor: accent.withValues(alpha: isDark ? 0.28 : 0.16),
      side: BorderSide(color: outlineVariant),
      labelStyle: TextStyle(color: ink),
      secondaryLabelStyle: TextStyle(color: ink, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(smallRadius),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return accent.withValues(alpha: isDark ? 0.30 : 0.16);
          }
          return Colors.transparent;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return ink;
          }
          return onSurfaceVariant;
        }),
        side: WidgetStatePropertyAll(BorderSide(color: outlineVariant)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(controlRadius),
          ),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: colors.onBrand,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(controlRadius),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: outline),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(controlRadius),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(smallRadius),
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return colors.onBrand;
        }
        return onSurfaceVariant;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return accent;
        }
        return containerHighest;
      }),
      trackOutlineColor: WidgetStatePropertyAll(outlineVariant),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: accent,
      inactiveTrackColor: containerHighest,
      thumbColor: accent,
      overlayColor: accent.withValues(alpha: 0.16),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return accent;
        }
        return Colors.transparent;
      }),
      checkColor: WidgetStatePropertyAll(colors.onBrand),
      side: BorderSide(color: outline, width: 1.5),
    ),
    dividerTheme: DividerThemeData(color: dividerColor, thickness: 1),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: accent,
      foregroundColor: colors.onBrand,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(controlRadius),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: accent,
      linearTrackColor: containerHighest,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      contentTextStyle: TextStyle(color: paper),
    ),
  );
}
