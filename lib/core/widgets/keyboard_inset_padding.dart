import 'package:material_ui/material_ui.dart';

/// 仅在底部内边距处监听 `MediaQuery.viewInsetsOf`，避免输入法弹出动画期间
/// 逐帧重建整个弹窗或表单子树 [child]。
class KeyboardInsetPadding extends StatelessWidget {
  const KeyboardInsetPadding({
    super.key,
    required this.child,
    this.extraBottom = 0.0,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final double extraBottom;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (insetContext) {
        final bottom = MediaQuery.viewInsetsOf(insetContext).bottom;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            padding.left,
            padding.top,
            padding.right,
            padding.bottom + extraBottom + bottom,
          ),
          child: child,
        );
      },
    );
  }
}
