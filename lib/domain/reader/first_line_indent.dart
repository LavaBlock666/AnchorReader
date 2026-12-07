import 'package:material_ui/material_ui.dart';

/// 首行缩进内联占位在 `toPlainText()` / `TextPainter` 中占用的 UTF-16 字符数（`\uFFFC`）。
int firstLineIndentCodeUnits(double em) => em > 0 ? 1 : 0;

/// 按当前字号计算首行缩进像素宽度。
double firstLineIndentPx(double em, double fontSize) =>
    em <= 0 ? 0.0 : em * fontSize;

/// 构造用于首行缩进的零高内联占位，避免 Skia 在两端对齐下吞掉或拉伸前导空格。
InlineSpan? buildFirstLineIndentSpan(double em, double fontSize) {
  final width = firstLineIndentPx(em, fontSize);
  if (width <= 0) return null;
  return WidgetSpan(
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    child: SizedBox(width: width, height: 0),
  );
}

/// 供离屏 [TextPainter] 使用的首行缩进占位尺寸列表（需在 `layout()` 前调用 `setPlaceholderDimensions`）。
List<PlaceholderDimensions> firstLineIndentPlaceholderDimensions(
  double em,
  double fontSize,
) {
  final width = firstLineIndentPx(em, fontSize);
  if (width <= 0) return const [];
  return [
    PlaceholderDimensions(
      size: Size(width, 0),
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      baselineOffset: 0,
    ),
  ];
}
