import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// Fullscreen interactive preview for images inside the EPUB reader.
class ImagePreviewPage extends StatefulWidget {
  const ImagePreviewPage({
    super.key,
    required this.bytes,
    this.imageWidth = 0,
    this.imageHeight = 0,
  });

  final Uint8List bytes;
  final int imageWidth;
  final int imageHeight;

  @override
  State<ImagePreviewPage> createState() => _ImagePreviewPageState();
}

class _ImagePreviewPageState extends State<ImagePreviewPage>
    with SingleTickerProviderStateMixin {
  final TransformationController _transformController =
      TransformationController();
  late final AnimationController _animController;
  Animation<Matrix4>? _matrixAnimation;
  Offset? _doubleTapPosition;
  bool _showChrome = true;
  bool _trackingVerticalDismiss = false;
  double _dragStartY = 0;
  double _dragOffsetY = 0;

  late int _resolvedWidth = widget.imageWidth;
  late int _resolvedHeight = widget.imageHeight;
  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        final anim = _matrixAnimation;
        if (anim != null) {
          _transformController.value = anim.value;
          if (mounted) setState(() {});
        }
      });
    _resolveIntrinsicSizeIfNeeded();
  }

  void _resolveIntrinsicSizeIfNeeded() {
    if (_resolvedWidth > 0 && _resolvedHeight > 0) return;
    final stream = MemoryImage(widget.bytes).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, _) {
      if (!mounted) return;
      final w = info.image.width;
      final h = info.image.height;
      if (w > 0 && h > 0 && (_resolvedWidth <= 0 || _resolvedHeight <= 0)) {
        setState(() {
          _resolvedWidth = w;
          _resolvedHeight = h;
        });
      }
    });
    _imageStream = stream;
    _imageStreamListener = listener;
    stream.addListener(listener);
  }

  @override
  void dispose() {
    if (_imageStream != null && _imageStreamListener != null) {
      _imageStream!.removeListener(_imageStreamListener!);
    }
    _animController.dispose();
    _transformController.dispose();
    super.dispose();
  }

  double get _currentScale => _transformController.value.getMaxScaleOnAxis();

  Rect _renderedImageRect(Size viewport) {
    if (viewport.isEmpty) return Rect.zero;
    final imgW =
        _resolvedWidth > 0 ? _resolvedWidth.toDouble() : viewport.width;
    final imgH =
        _resolvedHeight > 0 ? _resolvedHeight.toDouble() : viewport.height;
    final fitted =
        applyBoxFit(BoxFit.contain, Size(imgW, imgH), viewport).destination;
    final baseRect = Alignment.center.inscribe(fitted, Offset.zero & viewport);
    return MatrixUtils.transformRect(_transformController.value, baseRect);
  }

  void _animateToMatrix(Matrix4 target) {
    _matrixAnimation = Matrix4Tween(
      begin: _transformController.value.clone(),
      end: target,
    ).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic),
    );
    _animController.forward(from: 0);
  }

  void _handleSingleTap(Offset localPosition, Size viewport) {
    if (!_renderedImageRect(viewport).contains(localPosition)) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _showChrome = !_showChrome);
  }

  void _handleDoubleTap(Size viewport) {
    if (_currentScale > 1.05) {
      _animateToMatrix(Matrix4.identity());
      setState(() {});
      return;
    }
    final focal = _doubleTapPosition ??
        Offset(viewport.width / 2, viewport.height / 2);
    const scale = 2.5;
    final tx = (-focal.dx * (scale - 1))
        .clamp(viewport.width * (1 - scale), 0.0);
    final ty = (-focal.dy * (scale - 1))
        .clamp(viewport.height * (1 - scale), 0.0);
    final matrix = Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
    _animateToMatrix(matrix);
    setState(() {});
  }

  void _handleInteractionStart(ScaleStartDetails details) {
    if (details.pointerCount == 1 && _currentScale <= 1.01) {
      _trackingVerticalDismiss = true;
      _dragStartY = details.focalPoint.dy;
    } else {
      _trackingVerticalDismiss = false;
      if (_dragOffsetY != 0) {
        setState(() => _dragOffsetY = 0);
      }
    }
  }

  void _handleInteractionUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount > 1 || details.scale != 1.0 || _currentScale > 1.01) {
      _trackingVerticalDismiss = false;
      _dragOffsetY = 0;
    } else if (_trackingVerticalDismiss) {
      _dragOffsetY = (details.focalPoint.dy - _dragStartY).clamp(-80.0, 320.0);
    }
    if (mounted) setState(() {});
  }

  void _handleInteractionEnd(ScaleEndDetails details) {
    final shouldPop = _trackingVerticalDismiss &&
        _currentScale <= 1.01 &&
        (_dragOffsetY > 90 ||
            (_dragOffsetY > 24 && details.velocity.pixelsPerSecond.dy > 700));
    _trackingVerticalDismiss = false;
    if (shouldPop) {
      Navigator.of(context).pop();
      return;
    }
    if (_dragOffsetY != 0) {
      _dragOffsetY = 0;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final dimText = _resolvedWidth > 0 && _resolvedHeight > 0
        ? '$_resolvedWidth × $_resolvedHeight'
        : null;
    final scalePct = (_currentScale * 100).round();

    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = constraints.biggest;
          return Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) =>
                    _handleSingleTap(details.localPosition, viewport),
                onDoubleTapDown: (details) =>
                    _doubleTapPosition = details.localPosition,
                onDoubleTap: () => _handleDoubleTap(viewport),
                child: Transform.translate(
                  offset: Offset(0, _dragOffsetY),
                  child: InteractiveViewer(
                    transformationController: _transformController,
                    minScale: 1.0,
                    maxScale: 5.0,
                    onInteractionStart: _handleInteractionStart,
                    onInteractionUpdate: _handleInteractionUpdate,
                    onInteractionEnd: _handleInteractionEnd,
                    child: SizedBox.expand(
                      child: Center(
                        child: Image.memory(
                          widget.bytes,
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stack) => const Icon(
                            Icons.broken_image_outlined,
                            color: Colors.white54,
                            size: 48,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_showChrome)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          _ChromeCircleButton(
                            icon: Icons.close,
                            tooltip: '关闭预览',
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          const Spacer(),
                          if (_currentScale > 1.05)
                            _ChromeCircleButton(
                              icon: Icons.fit_screen_outlined,
                              tooltip: '还原缩放',
                              onPressed: () {
                                _animateToMatrix(Matrix4.identity());
                                setState(() {});
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_showChrome)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            dimText == null
                                ? '$scalePct%'
                                : '$dimText · $scalePct%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ChromeCircleButton extends StatelessWidget {
  const _ChromeCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.54),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        icon: Icon(icon, color: Colors.white),
        onPressed: onPressed,
      ),
    );
  }
}
