/// 用 Unicode 空格近似首行缩进宽度，保证测量与渲染使用同一字符串。
String firstLineIndentText(double em) {
  if (em <= 0) return '';
  final whole = em.floor();
  final fraction = em - whole;
  final buffer = StringBuffer(' ' * whole);
  if (fraction >= 0.75) {
    buffer.write(' ');
  } else if (fraction >= 0.5) {
    buffer.write(' ');
  } else if (fraction >= 0.25) {
    buffer.write(' ');
  }
  return buffer.toString();
}
