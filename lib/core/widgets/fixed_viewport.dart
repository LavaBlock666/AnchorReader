import 'package:material_ui/material_ui.dart';

/// 冻结视图的 `viewInsets` 为零，避免输入法弹出等系统 inset 动画
/// 触发阅读器或术语库页面的 `MediaQuery` 逐帧重建。
class FixedViewport extends StatefulWidget {
  const FixedViewport({super.key, required this.child});

  final Widget child;

  @override
  State<FixedViewport> createState() => _FixedViewportState();
}

class _FixedViewportState extends State<FixedViewport> {
  MediaQueryData? _baseData;

  @override
  Widget build(BuildContext context) {
    // 仅订阅非 viewInsets 维度，绝不依赖 MediaQuery.of(context)（避免键盘动画触发重建）。
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final textScaler = MediaQuery.textScalerOf(context);

    _baseData ??=
        context.getInheritedWidgetOfExactType<MediaQuery>()?.data ??
        MediaQueryData(
          size: size,
          padding: padding,
          viewPadding: viewPadding,
          devicePixelRatio: dpr,
          textScaler: textScaler,
        );

    final frozen = _baseData!.copyWith(
      size: size,
      padding: padding,
      viewPadding: viewPadding,
      devicePixelRatio: dpr,
      textScaler: textScaler,
      viewInsets: EdgeInsets.zero,
    );

    return MediaQuery(
      data: frozen,
      child: widget.child,
    );
  }
}
