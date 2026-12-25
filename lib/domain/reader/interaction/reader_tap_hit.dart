import 'package:material_ui/material_ui.dart';

/// 判断局部坐标 [localPoint] 是否落在任意文本字形框内（允许轻度触控容差）。
bool pointHitsTextBoxes(
  Offset localPoint,
  List<TextBox> boxes, {
  double horizontalSlop = 2.0,
  double verticalSlop = 3.0,
}) {
  for (final box in boxes) {
    final left = box.left <= box.right ? box.left : box.right;
    final right = box.left <= box.right ? box.right : box.left;
    final top = box.top <= box.bottom ? box.top : box.bottom;
    final bottom = box.top <= box.bottom ? box.bottom : box.top;
    if (right - left <= 0.01 && bottom - top <= 0.01) continue;
    final rect = Rect.fromLTRB(
      left - horizontalSlop,
      top - verticalSlop,
      right + horizontalSlop,
      bottom + verticalSlop,
    );
    if (rect.contains(localPoint)) return true;
  }
  return false;
}

/// 判断点击是否落在已渲染的正文行框内（排除行尾右侧留白、首行缩进占位、居中空白与段间距）。
bool pointHitsRenderedText({
  required Offset localPoint,
  required List<TextBox> lineBoxes,
  double horizontalSlop = 2.0,
  double verticalSlop = 3.0,
}) {
  return pointHitsTextBoxes(
    localPoint,
    lineBoxes,
    horizontalSlop: horizontalSlop,
    verticalSlop: verticalSlop,
  );
}
