import 'package:material_ui/material_ui.dart';

/// 冻结进入时的屏幕参数，避免键盘等系统 inset 变化触发页面重排。
class FixedViewport extends StatefulWidget {
  const FixedViewport({super.key, required this.child});

  final Widget child;

  @override
  State<FixedViewport> createState() => _FixedViewportState();
}

class _FixedViewportState extends State<FixedViewport> {
  MediaQueryData? _data;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _data ??= MediaQuery.of(context).copyWith(viewInsets: EdgeInsets.zero);
  }

  @override
  Widget build(BuildContext context) {
    return MediaQuery(
      data: _data ?? MediaQuery.of(context),
      child: widget.child,
    );
  }
}
