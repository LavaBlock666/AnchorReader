import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/reader/typography/hyphenator.dart';
import '../../domain/reader/interaction/lookup_token_rules.dart';
import '../../domain/reader/navigation/reader_annotations.dart';
import '../../domain/reader/interaction/reader_tap_hit.dart';
import '../../domain/reader/interaction/text_selection_range.dart';

/// Compact floating action pill shown after a long-press drag selection.
///
/// Unified actions for both the reader body and the lookup popup:
/// 「复制」「扩选」(optional)「查词」(optional)「笔记」.
class SelectionActionBar extends StatelessWidget {
  const SelectionActionBar({
    super.key,
    required this.onCopy,
    this.onExpand,
    this.onLookup,
    required this.onNote,
  });

  final VoidCallback onCopy;
  final VoidCallback? onExpand;
  final VoidCallback? onLookup;
  final VoidCallback onNote;

  static Size estimateSize({
    required bool showExpand,
    bool showLookup = true,
  }) =>
      Size(
        156.0 + (showExpand ? 66.0 : 0.0) + (showLookup ? 66.0 : 0.0),
        44,
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = scheme.onSurface;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 6,
          ),
        ],
      ),
      child: Material(
        elevation: 0,
        color: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ActionButton(
                icon: Icons.copy_rounded,
                label: '复制',
                color: foreground,
                onTap: onCopy,
              ),
              if (onExpand != null) ...[
                _BarDivider(color: scheme.outlineVariant.withValues(alpha: 0.4)),
                _ActionButton(
                  icon: Icons.unfold_more_rounded,
                  label: '扩选',
                  color: foreground,
                  onTap: onExpand!,
                ),
              ],
              if (onLookup != null) ...[
                _BarDivider(color: scheme.outlineVariant.withValues(alpha: 0.4)),
                _ActionButton(
                  icon: Icons.search_rounded,
                  label: '查词',
                  color: foreground,
                  onTap: onLookup!,
                ),
              ],
              _BarDivider(color: scheme.outlineVariant.withValues(alpha: 0.4)),
              _ActionButton(
                icon: Icons.edit_note_rounded,
                label: '笔记',
                color: foreground,
                onTap: onNote,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Floating pill bar shown when long-pressing an existing persistent highlight:
/// 「复制」「编辑」「颜色」「删除」 matching [SelectionActionBar]'s visual style.
class HighlightActionBar extends StatelessWidget {
  const HighlightActionBar({
    super.key,
    required this.activeColor,
    required this.colorDropdownOpen,
    required this.onCopy,
    required this.onEdit,
    required this.onToggleColors,
    required this.onDelete,
  });

  final HighlightColor activeColor;
  final bool colorDropdownOpen;
  final VoidCallback onCopy;
  final VoidCallback onEdit;
  final VoidCallback onToggleColors;
  final VoidCallback onDelete;

  static Size estimateSize() => const Size(290, 44);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = scheme.onSurface;
    final dividerColor = scheme.outlineVariant.withValues(alpha: 0.4);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 6,
          ),
        ],
      ),
      child: Material(
        elevation: 0,
        color: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ActionButton(
                icon: Icons.copy_rounded,
                label: '复制',
                color: foreground,
                onTap: onCopy,
              ),
              _BarDivider(color: dividerColor),
              _ActionButton(
                icon: Icons.edit_outlined,
                label: '编辑',
                color: foreground,
                onTap: onEdit,
              ),
              _BarDivider(color: dividerColor),
              InkWell(
                onTap: onToggleColors,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: activeColor.swatchColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: foreground.withValues(alpha: 0.35),
                            width: 1,
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '颜色',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: foreground,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        colorDropdownOpen
                            ? Icons.arrow_drop_up_rounded
                            : Icons.arrow_drop_down_rounded,
                        size: 16,
                        color: foreground,
                      ),
                    ],
                  ),
                ),
              ),
              _BarDivider(color: dividerColor),
              _ActionButton(
                icon: Icons.delete_outline_rounded,
                label: '删除',
                color: foreground,
                onTap: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact vertical dropdown listing the 5 persistent highlight colors.
class HighlightColorDropdown extends StatelessWidget {
  const HighlightColorDropdown({
    super.key,
    required this.activeColor,
    required this.onSelect,
  });

  final HighlightColor activeColor;
  final ValueChanged<HighlightColor> onSelect;

  static const double width = 128.0;
  static const double _itemHeight = 36.0;
  static const double _verticalPadding = 6.0;

  static double estimatedHeight() =>
      HighlightColor.values.length * _itemHeight + _verticalPadding * 2;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        elevation: 0,
        color: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: _verticalPadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final color in HighlightColor.values)
                  InkWell(
                    onTap: () => onSelect(color),
                    child: Container(
                      height: _itemHeight,
                      color: color == activeColor
                          ? scheme.primaryContainer.withValues(alpha: 0.45)
                          : Colors.transparent,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: color.swatchColor,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: color == activeColor
                                    ? scheme.primary
                                    : scheme.outlineVariant,
                                width: color == activeColor ? 2.0 : 1.0,
                              ),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              color.label,
                              style: TextStyle(
                                fontSize: 13,
                                color: color == activeColor
                                    ? scheme.primary
                                    : scheme.onSurface,
                                fontWeight: color == activeColor
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Layout computed by [SelectionDragHandle.layoutForAnchor] so edge handles
/// flip direction instead of shifting away from the exact character endpoint.
@immutable
class SelectionHandleLayout {
  const SelectionHandleLayout({
    required this.offset,
    required this.leanLeft,
    required this.tipOffsetX,
  });

  /// Top-left overlay coordinate of the 44x44 handle touch box.
  final Offset offset;

  /// True when the teardrop extends left of the tip (normal start handle),
  /// false when it extends right of the tip (normal end handle).
  final bool leanLeft;

  /// X coordinate of the pointed tip inside the 44px touch box.
  final double tipOffsetX;
}

/// Draggable teardrop handle placed at the start or end of a completed text
/// selection so the user can fine-tune boundaries at word granularity.
class SelectionDragHandle extends StatelessWidget {
  const SelectionDragHandle({
    super.key,
    required this.isStart,
    required this.color,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
    this.onPanCancel,
    this.leanLeft,
    this.tipOffsetX,
  });

  final bool isStart;
  final Color color;
  final GestureDragStartCallback onPanStart;
  final GestureDragUpdateCallback onPanUpdate;
  final GestureDragEndCallback onPanEnd;
  final VoidCallback? onPanCancel;
  final bool? leanLeft;
  final double? tipOffsetX;

  static const Size hitBoxSize = Size(44, 44);
  static const double _visualExtent = 24.0;
  static const double _radius = 11.0;

  /// Computes handle orientation, exact tip offset, and touch-box top-left
  /// relative to [anchorRect]. Near viewport edges the teardrop flips left/right
  /// so the pointed tip remains aligned with the selection endpoint.
  static SelectionHandleLayout layoutForAnchor({
    required Rect anchorRect,
    required bool isStart,
    double? maxViewportWidth,
  }) {
    final tipX = isStart ? anchorRect.left : anchorRect.right;
    var effectiveLeanLeft = isStart;
    if (maxViewportWidth != null && maxViewportWidth > 0) {
      if (effectiveLeanLeft &&
          tipX - _visualExtent < 0 &&
          tipX + _visualExtent <= maxViewportWidth) {
        effectiveLeanLeft = false;
      } else if (!effectiveLeanLeft &&
          tipX + _visualExtent > maxViewportWidth &&
          tipX - _visualExtent >= 0) {
        effectiveLeanLeft = true;
      }
    }

    final defaultTipX = effectiveLeanLeft ? 30.0 : 14.0;
    final rawDx = tipX - defaultTipX;
    final double dx;
    final double resolvedTipOffsetX;
    if (maxViewportWidth != null && maxViewportWidth > 0) {
      final maxLeft = math.max(0.0, maxViewportWidth - hitBoxSize.width);
      dx = rawDx.clamp(0.0, maxLeft).toDouble();
      final minTip = effectiveLeanLeft ? (_radius * 2) : 0.0;
      final maxTip = effectiveLeanLeft
          ? hitBoxSize.width
          : (hitBoxSize.width - _radius * 2);
      resolvedTipOffsetX = (tipX - dx).clamp(minTip, maxTip).toDouble();
    } else {
      dx = rawDx;
      resolvedTipOffsetX = defaultTipX;
    }

    return SelectionHandleLayout(
      offset: Offset(dx, anchorRect.bottom - 4),
      leanLeft: effectiveLeanLeft,
      tipOffsetX: resolvedTipOffsetX,
    );
  }

  /// Computes the top-left overlay coordinate for this handle relative to an
  /// endpoint character [anchorRect].
  static Offset positionForAnchor({
    required Rect anchorRect,
    required bool isStart,
    double? maxViewportWidth,
  }) =>
      layoutForAnchor(
        anchorRect: anchorRect,
        isStart: isStart,
        maxViewportWidth: maxViewportWidth,
      ).offset;

  @override
  Widget build(BuildContext context) {
    final effectiveLeanLeft = leanLeft ?? isStart;
    final effectiveTipX = tipOffsetX ?? (effectiveLeanLeft ? 30.0 : 14.0);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onTap: () {},
      onPanStart: onPanStart,
      onPanUpdate: onPanUpdate,
      onPanEnd: onPanEnd,
      onPanCancel: onPanCancel,
      child: SizedBox(
        width: hitBoxSize.width,
        height: hitBoxSize.height,
        child: CustomPaint(
          painter: _DragHandlePainter(
            leanLeft: effectiveLeanLeft,
            tipOffsetX: effectiveTipX,
            color: color,
          ),
        ),
      ),
    );
  }
}

class _DragHandlePainter extends CustomPainter {
  _DragHandlePainter({
    required this.leanLeft,
    required this.tipOffsetX,
    required this.color,
  });

  final bool leanLeft;
  final double tipOffsetX;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = SelectionDragHandle._radius;
    const tipY = 4.0;
    final path = Path();
    if (leanLeft) {
      final center = Offset(tipOffsetX - radius, tipY + radius);
      path
        ..moveTo(tipOffsetX, tipY)
        ..lineTo(tipOffsetX, center.dy)
        ..arcTo(
          Rect.fromCircle(center: center, radius: radius),
          0.0,
          1.5 * math.pi,
          false,
        )
        ..close();
    } else {
      final center = Offset(tipOffsetX + radius, tipY + radius);
      path
        ..moveTo(tipOffsetX, tipY)
        ..lineTo(center.dx, tipY)
        ..arcTo(
          Rect.fromCircle(center: center, radius: radius),
          -math.pi / 2,
          1.5 * math.pi,
          false,
        )
        ..close();
    }

    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.45), 3.0, true);
    final fill = Paint()
      ..color = color
      ..isAntiAlias = true
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, fill);
  }

  @override
  bool shouldRepaint(_DragHandlePainter oldDelegate) =>
      oldDelegate.leanLeft != leanLeft ||
      oldDelegate.tipOffsetX != tipOffsetX ||
      oldDelegate.color != color;
}

class _BarDivider extends StatelessWidget {
  const _BarDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return VerticalDivider(
      width: 1,
      thickness: 1,
      indent: 10,
      endIndent: 10,
      color: color,
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: color,
                height: 1.1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Single-line title text that fades smoothly toward its right edge and shows
/// a subtle low-contrast `...` at the bottom-right when truncated.
class FadingBottomEllipsisText extends StatelessWidget {
  const FadingBottomEllipsisText({
    super.key,
    required this.text,
    this.style,
  });

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    final baseColor =
        effectiveStyle.color ?? Theme.of(context).colorScheme.onSurface;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (!maxWidth.isFinite || maxWidth <= 0) {
          return Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: effectiveStyle,
          );
        }

        final painter = TextPainter(
          text: TextSpan(text: text, style: effectiveStyle),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        );
        final bool exceeded;
        try {
          painter.layout(maxWidth: maxWidth);
          exceeded = painter.didExceedMaxLines;
        } finally {
          painter.dispose();
        }

        if (!exceeded) {
          return Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: effectiveStyle,
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [0.0, 0.72, 1.0],
                ).createShader(bounds),
                child: ClipRect(
                  child: Text(
                    text,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                    style: effectiveStyle,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 1, bottom: 2),
              child: Text(
                '...',
                style: effectiveStyle.copyWith(
                  color: baseColor.withValues(alpha: 0.42),
                  height: 1.0,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Computes the top-left position for [SelectionActionBar] within a container
/// of [containerSize] so it stays unobstructed above [highlightRects], or when
/// above lacks room keeps the below-line height and places horizontally to the
/// left/right of [startHandleAnchorRect] / [endHandleAnchorRect].
Offset computeFloatingBarPosition({
  required List<Rect> highlightRects,
  required Size containerSize,
  Size barSize = const Size(232, 44),
  EdgeInsets safePadding = EdgeInsets.zero,
  Rect? startHandleAnchorRect,
  Rect? endHandleAnchorRect,
}) {
  const edgeMargin = 8.0;
  final minAllowedY = safePadding.top + edgeMargin;
  final maxAllowedY = math.max(
    minAllowedY,
    containerSize.height - safePadding.bottom - barSize.height - edgeMargin,
  );
  final maxX =
      math.max(edgeMargin, containerSize.width - barSize.width - edgeMargin);

  if (highlightRects.isEmpty) {
    return Offset(
      math.max(edgeMargin, (containerSize.width - barSize.width) / 2),
      minAllowedY,
    );
  }

  var minLeft = highlightRects.first.left;
  var maxRight = highlightRects.first.right;
  var minTop = highlightRects.first.top;
  var maxBottom = highlightRects.first.bottom;
  for (final rect in highlightRects.skip(1)) {
    minLeft = math.min(minLeft, rect.left);
    maxRight = math.max(maxRight, rect.right);
    minTop = math.min(minTop, rect.top);
    maxBottom = math.max(maxBottom, rect.bottom);
  }

  const gap = 8.0;
  final centerX = (minLeft + maxRight) / 2;
  final centeredLeft = (centerX - barSize.width / 2).clamp(edgeMargin, maxX);

  final aboveY = minTop - barSize.height - gap;
  if (aboveY >= minAllowedY) {
    return Offset(centeredLeft, aboveY.clamp(minAllowedY, maxAllowedY));
  }

  final belowY = maxBottom + gap;
  if (belowY <= maxAllowedY) {
    final blocked = <(double start, double end)>[];
    void addBlockedHandle(Rect? anchor, {required bool isStart}) {
      if (anchor == null) return;
      final handleTop = anchor.bottom - 4.0;
      final handleBottom = anchor.bottom + 38.0;
      if (belowY + barSize.height <= handleTop || belowY >= handleBottom) {
        return;
      }
      final left = (isStart ? anchor.left - 34.0 : anchor.right - 18.0)
          .clamp(0.0, containerSize.width);
      final right = (isStart ? anchor.left + 18.0 : anchor.right + 34.0)
          .clamp(0.0, containerSize.width);
      if (right > left) blocked.add((left, right));
    }

    addBlockedHandle(startHandleAnchorRect, isStart: true);
    addBlockedHandle(endHandleAnchorRect, isStart: false);

    if (blocked.isEmpty) {
      return Offset(centeredLeft, belowY);
    }

    blocked.sort((a, b) => a.$1.compareTo(b.$1));
    final merged = <(double start, double end)>[];
    for (final b in blocked) {
      if (merged.isEmpty || b.$1 > merged.last.$2) {
        merged.add(b);
      } else {
        merged[merged.length - 1] =
            (merged.last.$1, math.max(merged.last.$2, b.$2));
      }
    }

    final freeIntervals = <(double start, double end)>[];
    var cursor = edgeMargin;
    final limitRight = math.max(edgeMargin, containerSize.width - edgeMargin);
    for (final b in merged) {
      if (b.$1 > cursor) {
        freeIntervals.add((cursor, math.min(b.$1, limitRight)));
      }
      cursor = math.max(cursor, b.$2);
    }
    if (cursor < limitRight) {
      freeIntervals.add((cursor, limitRight));
    }

    double? bestLeft;
    var bestDist = double.infinity;
    for (final seg in freeIntervals) {
      if (seg.$2 - seg.$1 < barSize.width) continue;
      final candidateLeft =
          (centerX - barSize.width / 2).clamp(seg.$1, seg.$2 - barSize.width);
      final dist = (candidateLeft + barSize.width / 2 - centerX).abs();
      if (dist < bestDist) {
        bestDist = dist;
        bestLeft = candidateLeft;
      }
    }
    if (bestLeft != null) {
      return Offset(bestLeft, belowY);
    }

    final belowHandlesY = maxBottom + 44.0;
    if (belowHandlesY <= maxAllowedY) {
      return Offset(centeredLeft, belowHandlesY);
    }
  }

  final insideMidY = ((minTop + maxBottom - barSize.height) / 2)
      .clamp(minAllowedY, maxAllowedY);
  return Offset(centeredLeft, insideMidY);
}

/// Positions [_WordPopup]'s external selection action bar immediately above or
/// below [popupRect] (whichever is closer to vertical screen center), aligned to
/// [popupRect.left].
Offset computePopupExternalBarPosition({
  required Rect popupRect,
  required Size screenSize,
  required Size barSize,
  EdgeInsets safePadding = EdgeInsets.zero,
}) {
  const edgeMargin = 8.0;
  const gap = 8.0;
  final maxX =
      math.max(edgeMargin, screenSize.width - barSize.width - edgeMargin);
  final left = popupRect.left.clamp(edgeMargin, maxX);

  final minY = safePadding.top + edgeMargin;
  final maxY = math.max(
    minY,
    screenSize.height - safePadding.bottom - barSize.height - edgeMargin,
  );
  final midScreenY = screenSize.height / 2;

  final aboveY = popupRect.top - barSize.height - gap;
  final belowY = popupRect.bottom + gap;
  final aboveValid = aboveY >= minY && aboveY <= maxY;
  final belowValid = belowY >= minY && belowY <= maxY;

  final double top;
  if (aboveValid && belowValid) {
    final aboveCenterDist = (aboveY + barSize.height / 2 - midScreenY).abs();
    final belowCenterDist = (belowY + barSize.height / 2 - midScreenY).abs();
    top = aboveCenterDist <= belowCenterDist ? aboveY : belowY;
  } else if (aboveValid) {
    top = aboveY;
  } else if (belowValid) {
    top = belowY;
  } else {
    top = (popupRect.top - barSize.height - gap).clamp(minY, maxY);
  }

  return Offset(left, top);
}

class _RegisteredSelectableRegion {
  _RegisteredSelectableRegion({
    required this.ref,
    required this.context,
    required this.ownerToken,
  });

  SelectableBlockRef ref;
  final BuildContext context;
  final Object ownerToken;
}

/// Coordinates hit-testing, bar-positioning geometry, and text-locked
/// highlights across mounted [SelectableTextRegion] widgets.
class SelectableRegionRegistry {
  final Map<Object, _RegisteredSelectableRegion> _entries =
      <Object, _RegisteredSelectableRegion>{};

  /// Active selection rendered directly inside mounted [SelectableTextRegion]s
  /// so highlights move and clip synchronously with text during scrolling/paging.
  final ValueNotifier<ReaderTextSelection?> highlightNotifier =
      ValueNotifier<ReaderTextSelection?>(null);

  /// Persisted note highlights painted continuously behind text.
  final ValueNotifier<List<PersistentHighlightSpan>> persistentHighlightsNotifier =
      ValueNotifier<List<PersistentHighlightSpan>>(
    const <PersistentHighlightSpan>[],
  );

  void setHighlight(ReaderTextSelection? selection) {
    if (highlightNotifier.value == selection) return;
    highlightNotifier.value = selection;
  }

  void setPersistentHighlights(List<PersistentHighlightSpan> spans) {
    if (listEquals(persistentHighlightsNotifier.value, spans)) return;
    persistentHighlightsNotifier.value = List<PersistentHighlightSpan>.unmodifiable(
      spans,
    );
  }

  void dispose() {
    highlightNotifier.dispose();
    persistentHighlightsNotifier.dispose();
  }

  void register(
    SelectableBlockRef ref,
    BuildContext context,
    Object ownerToken,
  ) {
    _entries[ownerToken] = _RegisteredSelectableRegion(
      ref: ref,
      context: context,
      ownerToken: ownerToken,
    );
  }

  void unregister(Object ownerToken) {
    _entries.remove(ownerToken);
  }

  List<SelectableBlockRef> get orderedBlocks {
    final list = _entries.values.map((e) => e.ref).toList()
      ..sort((a, b) {
        final cmp = a.order.compareTo(b.order);
        if (cmp != 0) return cmp;
        return a.sliceStart.compareTo(b.sliceStart);
      });
    return list;
  }

  /// Resolves [globalPoint] into a word-snapped [ReaderSelectionEndpoint].
  ///
  /// When [allowNearest] is `false` (initial long-press start), the point must
  /// fall directly on visible rendered text glyphs. When `true` (active drag),
  /// points over inter-line or inter-paragraph gaps snap to the nearest visible
  /// mounted block within [globalClipRect] (if supplied).
  ReaderSelectionEndpoint? hitEndpointAt(
    Offset globalPoint,
    LookupTokenRules rules, {
    required bool allowNearest,
    Rect? globalClipRect,
  }) {
    if (_entries.isEmpty) return null;

    final candidates = <_CandidateRegion>[];
    for (final entry in _entries.values) {
      if (!entry.context.mounted) continue;
      final paragraph = findRenderParagraph(entry.context.findRenderObject());
      if (paragraph == null || !paragraph.attached || !paragraph.hasSize) {
        continue;
      }
      final size = paragraph.size;
      if (size.width <= 0 || size.height <= 0) continue;

      if (globalClipRect != null) {
        final topLeft = paragraph.localToGlobal(Offset.zero);
        final bottomRight = paragraph.localToGlobal(
          Offset(size.width, size.height),
        );
        final globalBounds = Rect.fromPoints(topLeft, bottomRight);
        if (!globalBounds.overlaps(globalClipRect)) {
          continue;
        }
      }

      final local = paragraph.globalToLocal(globalPoint);
      final dx = local.dx < 0
          ? -local.dx
          : (local.dx > size.width ? local.dx - size.width : 0.0);
      final dy = local.dy < 0
          ? -local.dy
          : (local.dy > size.height ? local.dy - size.height : 0.0);
      final distanceSq = dx * dx + dy * dy;

      if (!allowNearest && (dx > 4.0 || dy > 4.0)) {
        continue;
      }

      candidates.add(
        _CandidateRegion(
          ref: entry.ref,
          paragraph: paragraph,
          localPoint: local,
          distanceSq: distanceSq,
        ),
      );
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => a.distanceSq.compareTo(b.distanceSq));

    for (final candidate in candidates) {
      final renderedPlain = candidate.paragraph.text.toPlainText();
      final safeIndent =
          candidate.ref.leadingIndentChars.clamp(0, renderedPlain.length);
      final displayWithoutIndent = renderedPlain.substring(safeIndent);
      if (displayWithoutIndent.isEmpty) continue;
      if (trimmedBlockBounds(candidate.ref.sourceText) == null) continue;

      if (!allowNearest) {
        final maxExclusive = math.min(
          candidate.ref.sliceEnd,
          candidate.ref.sourceText.length,
        );
        final segments = computeTrimmedHighlightLineRanges(
          candidate.ref.sourceText,
          candidate.ref.sliceStart,
          maxExclusive,
        );
        final boxes = <TextBox>[];
        for (final seg in segments) {
          final localOrigS = seg.start - candidate.ref.sliceStart;
          final localOrigE = seg.end - candidate.ref.sliceStart;
          final dS = originalOffsetToDisplay(
                displayWithoutIndent,
                localOrigS,
                preferAfterSoftHyphen: true,
              ) +
              safeIndent;
          final dE = originalOffsetToDisplay(
                displayWithoutIndent,
                localOrigE,
                preferAfterSoftHyphen: false,
              ) +
              safeIndent;
          if (dE <= dS || dE > renderedPlain.length) continue;
          boxes.addAll(
            candidate.paragraph.getBoxesForSelection(
              TextSelection(baseOffset: dS, extentOffset: dE),
            ),
          );
        }
        if (boxes.isEmpty ||
            !pointHitsTextBoxes(
              candidate.localPoint,
              boxes,
              horizontalSlop: 3.0,
              verticalSlop: 4.0,
            )) {
          continue;
        }
      }

      final size = candidate.paragraph.size;
      final clampedLocal = Offset(
        candidate.localPoint.dx.clamp(0.0, size.width),
        candidate.localPoint.dy.clamp(0.0, size.height),
      );
      final pos = candidate.paragraph.getPositionForOffset(clampedLocal);
      final localDisplayOffset = (pos.offset - safeIndent)
          .clamp(0, math.max(0, displayWithoutIndent.length - 1))
          .toInt();
      final localOrigOffset =
          displayOffsetToOriginal(displayWithoutIndent, localDisplayOffset);
      final maxExclusive = math.min(
        candidate.ref.sliceEnd,
        candidate.ref.sourceText.length,
      );
      if (maxExclusive <= candidate.ref.sliceStart) continue;

      final sourceOffset = (candidate.ref.sliceStart + localOrigOffset).clamp(
        candidate.ref.sliceStart,
        maxExclusive - 1,
      );
      final snapped = snapUnitRangeAtOffset(
        candidate.ref.sourceText,
        sourceOffset,
        rules,
        allowWhitespaceFallback: allowNearest,
      );
      if (snapped == null) continue;

      final s = snapped.start.clamp(candidate.ref.sliceStart, maxExclusive);
      final e = snapped.end.clamp(s, maxExclusive);
      if (e <= s) continue;

      return ReaderSelectionEndpoint(
        blockId: candidate.ref.id,
        order: candidate.ref.order,
        start: s,
        end: e,
      );
    }

    return null;
  }

  /// Computes visible highlight rectangles in [overlayContext]'s coordinate
  /// space for positioning [SelectionActionBar], clipped to [clipRect] if
  /// supplied so off-screen / margin-clipped highlights are excluded.
  List<Rect> computeSelectionOverlayRects(
    ReaderTextSelection selection,
    BuildContext? overlayContext, {
    Rect? clipRect,
  }) {
    if (overlayContext == null || !overlayContext.mounted) {
      return const <Rect>[];
    }
    final overlayBox = overlayContext.findRenderObject() as RenderBox?;
    if (overlayBox == null || !overlayBox.attached || !overlayBox.hasSize) {
      return const <Rect>[];
    }

    final sortedEntries = _entries.values.toList()
      ..sort((a, b) {
        final cmp = a.ref.order.compareTo(b.ref.order);
        return cmp != 0 ? cmp : a.ref.sliceStart.compareTo(b.ref.sliceStart);
      });

    final rects = <Rect>[];
    for (final entry in sortedEntries) {
      if (!entry.context.mounted) continue;
      final paragraph = findRenderParagraph(entry.context.findRenderObject());
      if (paragraph == null || !paragraph.attached || !paragraph.hasSize) {
        continue;
      }

      final boxes = highlightBoxesForRegion(
        ref: entry.ref,
        selection: selection,
        paragraph: paragraph,
      );
      if (boxes.isEmpty) continue;

      final transform = paragraph.getTransformTo(overlayBox);
      for (final box in boxes) {
        var mapped = MatrixUtils.transformRect(transform, box);
        if (clipRect != null) {
          mapped = mapped.intersect(clipRect);
        }
        if (mapped.width > 0.5 && mapped.height > 0.5) {
          rects.add(mapped);
        }
      }
    }
    return rects;
  }

  /// Computes the bounding [Rect] (in [overlayContext] coordinates) covering
  /// original character span `[start, end)` of [blockId], or `null` if the
  /// corresponding sentence/block region is not currently laid out.
  Rect? computeBlockSpanRect(
    String blockId,
    int start,
    int end,
    BuildContext? overlayContext,
  ) {
    if (overlayContext == null || !overlayContext.mounted || end <= start) {
      return null;
    }
    final overlayBox = overlayContext.findRenderObject() as RenderBox?;
    if (overlayBox == null || !overlayBox.attached || !overlayBox.hasSize) {
      return null;
    }

    Rect? union;
    for (final entry in _entries.values) {
      if (entry.ref.id != blockId || !entry.context.mounted) continue;
      final paragraph = findRenderParagraph(entry.context.findRenderObject());
      if (paragraph == null || !paragraph.attached || !paragraph.hasSize) {
        continue;
      }
      final maxExclusive =
          math.min(entry.ref.sliceEnd, entry.ref.sourceText.length);
      final s = math.max(start, entry.ref.sliceStart);
      final e = math.min(end, maxExclusive);
      if (e <= s) continue;

      final renderedPlain = paragraph.text.toPlainText();
      final safeIndent =
          entry.ref.leadingIndentChars.clamp(0, renderedPlain.length);
      final displayWithoutIndent = renderedPlain.substring(safeIndent);
      if (displayWithoutIndent.isEmpty) continue;

      final dStart = originalOffsetToDisplay(
            displayWithoutIndent,
            s - entry.ref.sliceStart,
            preferAfterSoftHyphen: true,
          ) +
          safeIndent;
      final dEnd = originalOffsetToDisplay(
            displayWithoutIndent,
            e - entry.ref.sliceStart,
            preferAfterSoftHyphen: false,
          ) +
          safeIndent;
      if (dEnd <= dStart || dEnd > renderedPlain.length) continue;

      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: dStart, extentOffset: dEnd),
      );
      if (boxes.isEmpty) continue;
      final transform = paragraph.getTransformTo(overlayBox);
      for (final box in boxes) {
        final rect = box.toRect();
        if (rect.width <= 0.5 && rect.height <= 0.5) continue;
        final mapped = MatrixUtils.transformRect(transform, rect);
        union = union == null ? mapped : union.expandToInclude(mapped);
      }
    }
    return union;
  }

  /// Computes visible anchor rects for the start and end drag handles of
  /// [selection] in [overlayContext]'s coordinate space, clipped against
  /// [clipRect]. An endpoint scrolled off-screen or on another page returns `null`.
  ({Rect? startRect, Rect? endRect}) computeSelectionHandleAnchorRects(
    ReaderTextSelection selection,
    BuildContext? overlayContext, {
    Rect? clipRect,
  }) {
    if (overlayContext == null || !overlayContext.mounted) {
      return (startRect: null, endRect: null);
    }
    final overlayBox = overlayContext.findRenderObject() as RenderBox?;
    if (overlayBox == null || !overlayBox.attached || !overlayBox.hasSize) {
      return (startRect: null, endRect: null);
    }

    final lo = selection.first;
    final hi = selection.last;
    Rect? startRect;
    Rect? endRect;
    Rect? fallbackStartRect;
    Rect? fallbackEndRect;

    final sortedEntries = _entries.values.toList()
      ..sort((a, b) {
        final cmp = a.ref.order.compareTo(b.ref.order);
        return cmp != 0 ? cmp : a.ref.sliceStart.compareTo(b.ref.sliceStart);
      });

    for (final entry in sortedEntries) {
      if (!entry.context.mounted) continue;
      final paragraph = findRenderParagraph(entry.context.findRenderObject());
      if (paragraph == null || !paragraph.attached || !paragraph.hasSize) {
        continue;
      }
      final range = selection.rangeForBlock(entry.ref);
      if (range == null) continue;

      final boxes = highlightBoxesForRegion(
        ref: entry.ref,
        selection: selection,
        paragraph: paragraph,
      );
      if (boxes.isEmpty) continue;

      final transform = paragraph.getTransformTo(overlayBox);
      bool isHandleVisibleInClip(Rect unclippedAnchor, {required bool isStart}) {
        if (clipRect == null) return true;
        final handlePos = SelectionDragHandle.positionForAnchor(
          anchorRect: unclippedAnchor,
          isStart: isStart,
        );
        final handleBox = Rect.fromLTWH(
          handlePos.dx,
          handlePos.dy,
          SelectionDragHandle.hitBoxSize.width,
          SelectionDragHandle.hitBoxSize.height,
        );
        final expandedClip = Rect.fromLTRB(
          clipRect.left - SelectionDragHandle.hitBoxSize.width,
          clipRect.top,
          clipRect.right + SelectionDragHandle.hitBoxSize.width,
          clipRect.bottom,
        );
        return unclippedAnchor.overlaps(expandedClip) ||
            handleBox.overlaps(expandedClip);
      }

      if (entry.ref.id == lo.blockId) {
        final mappedStart = MatrixUtils.transformRect(transform, boxes.first);
        if (isHandleVisibleInClip(mappedStart, isStart: true)) {
          fallbackStartRect ??= mappedStart;
          if (startRect == null &&
              lo.start >= entry.ref.sliceStart &&
              lo.start < entry.ref.sliceEnd) {
            startRect = mappedStart;
          }
        }
      }

      if (entry.ref.id == hi.blockId) {
        final mappedEnd = MatrixUtils.transformRect(transform, boxes.last);
        if (isHandleVisibleInClip(mappedEnd, isStart: false)) {
          fallbackEndRect = mappedEnd;
          if (endRect == null &&
              hi.end > entry.ref.sliceStart &&
              hi.end <= math.min(entry.ref.sliceEnd, entry.ref.sourceText.length)) {
            endRect = mappedEnd;
          }
        }
      }
    }

    return (
      startRect: startRect ?? fallbackStartRect,
      endRect: endRect ?? fallbackEndRect,
    );
  }

  /// Computes local text-selection highlight rectangles inside [paragraph]
  /// for [selection] on [ref], trimming out standalone whitespace lines/blanks.
  static List<Rect> highlightBoxesForRegion({
    required SelectableBlockRef ref,
    required ReaderTextSelection selection,
    required RenderParagraph paragraph,
  }) {
    final range = selection.rangeForBlock(ref);
    if (range == null) return const <Rect>[];

    final renderedPlain = paragraph.text.toPlainText();
    final safeIndent = ref.leadingIndentChars.clamp(0, renderedPlain.length);
    final displayWithoutIndent = renderedPlain.substring(safeIndent);
    if (displayWithoutIndent.isEmpty) return const <Rect>[];

    final maxExclusive = math.min(ref.sliceEnd, ref.sourceText.length);
    final segments = computeTrimmedHighlightLineRanges(
      ref.sourceText,
      range.start,
      range.end,
    );
    if (segments.isEmpty) return const <Rect>[];

    final out = <Rect>[];
    for (final seg in segments) {
      final s = math.max(seg.start, ref.sliceStart);
      final e = math.min(seg.end, maxExclusive);
      if (e <= s) continue;

      final localOrigStart = s - ref.sliceStart;
      final localOrigEnd = e - ref.sliceStart;
      final dStart = originalOffsetToDisplay(
            displayWithoutIndent,
            localOrigStart,
            preferAfterSoftHyphen: true,
          ) +
          safeIndent;
      final dEnd = originalOffsetToDisplay(
            displayWithoutIndent,
            localOrigEnd,
            preferAfterSoftHyphen: false,
          ) +
          safeIndent;
      if (dEnd <= dStart || dEnd > renderedPlain.length) continue;

      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: dStart, extentOffset: dEnd),
      );
      for (final box in boxes) {
        final rect = box.toRect();
        if (rect.width > 0.5 && rect.height > 0.5) {
          out.add(rect);
        }
      }
    }
    return out;
  }

  /// Returns the ID of a persisted highlight whose rendered boxes contain
  /// [globalPoint], or `null` if none was hit.
  String? hitPersistentHighlightAt(
    Offset globalPoint, {
    Rect? globalClipRect,
  }) {
    final spans = persistentHighlightsNotifier.value;
    if (spans.isEmpty || _entries.isEmpty) return null;

    for (final entry in _entries.values) {
      if (!entry.context.mounted) continue;
      final paragraph = findRenderParagraph(entry.context.findRenderObject());
      if (paragraph == null || !paragraph.attached || !paragraph.hasSize) {
        continue;
      }
      final size = paragraph.size;
      if (size.width <= 0 || size.height <= 0) continue;

      if (globalClipRect != null) {
        final topLeft = paragraph.localToGlobal(Offset.zero);
        final bottomRight = paragraph.localToGlobal(
          Offset(size.width, size.height),
        );
        final globalBounds = Rect.fromPoints(topLeft, bottomRight);
        if (!globalBounds.overlaps(globalClipRect)) continue;
      }

      final local = paragraph.globalToLocal(globalPoint);
      if (local.dx < -4.0 ||
          local.dx > size.width + 4.0 ||
          local.dy < -4.0 ||
          local.dy > size.height + 4.0) {
        continue;
      }

      for (final span in spans.reversed) {
        final boxes = highlightBoxesForRegion(
          ref: entry.ref,
          selection: span.selection,
          paragraph: paragraph,
        );
        for (final box in boxes) {
          if (box.inflate(3.0).contains(local)) {
            return span.id;
          }
        }
      }
    }
    return null;
  }

  static RenderParagraph? findRenderParagraph(RenderObject? root) {
    if (root == null) return null;
    if (root is RenderParagraph) return root;
    RenderParagraph? found;
    root.visitChildren((child) {
      if (found != null) return;
      found = findRenderParagraph(child);
    });
    return found;
  }
}

class _CandidateRegion {
  _CandidateRegion({
    required this.ref,
    required this.paragraph,
    required this.localPoint,
    required this.distanceSq,
  });

  final SelectableBlockRef ref;
  final RenderParagraph paragraph;
  final Offset localPoint;
  final double distanceSq;
}

/// Registers a wrapped text widget into a [SelectableRegionRegistry] and paints
/// text-locked highlights directly behind its child text so highlights scroll,
/// page, and clip cleanly inside page margins.
class SelectableTextRegion extends StatefulWidget {
  const SelectableTextRegion({
    super.key,
    required this.registry,
    required this.blockRef,
    required this.child,
  });

  final SelectableRegionRegistry registry;
  final SelectableBlockRef blockRef;
  final Widget child;

  @override
  State<SelectableTextRegion> createState() => _SelectableTextRegionState();
}

class _SelectableTextRegionState extends State<SelectableTextRegion> {
  final Object _ownerToken = Object();

  @override
  void initState() {
    super.initState();
    widget.registry.register(widget.blockRef, context, _ownerToken);
  }

  @override
  void didUpdateWidget(SelectableTextRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry) {
      oldWidget.registry.unregister(_ownerToken);
    }
    widget.registry.register(widget.blockRef, context, _ownerToken);
  }

  @override
  void dispose() {
    widget.registry.unregister(_ownerToken);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final highlightColor = theme.textSelectionTheme.selectionColor ??
        theme.colorScheme.primary.withValues(alpha: 0.25);
    return _SelectableHighlightBox(
      blockRef: widget.blockRef,
      highlightListenable: widget.registry.highlightNotifier,
      persistentListenable: widget.registry.persistentHighlightsNotifier,
      highlightColor: highlightColor,
      child: widget.child,
    );
  }
}

/// 持久化笔记高亮的渲染描述符。
@immutable
class PersistentHighlightSpan {
  const PersistentHighlightSpan({
    required this.id,
    required this.selection,
    required this.color,
  });

  final String id;
  final ReaderTextSelection selection;
  final Color color;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PersistentHighlightSpan &&
        other.id == id &&
        other.selection == selection &&
        other.color == color;
  }

  @override
  int get hashCode => Object.hash(id, selection, color);
}

class _SelectableHighlightBox extends SingleChildRenderObjectWidget {
  const _SelectableHighlightBox({
    required this.blockRef,
    required this.highlightListenable,
    required this.persistentListenable,
    required this.highlightColor,
    required super.child,
  });

  final SelectableBlockRef blockRef;
  final ValueListenable<ReaderTextSelection?> highlightListenable;
  final ValueListenable<List<PersistentHighlightSpan>> persistentListenable;
  final Color highlightColor;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderSelectableHighlightBox(
      blockRef,
      highlightListenable,
      persistentListenable,
      highlightColor,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSelectableHighlightBox renderObject,
  ) {
    renderObject
      ..blockRef = blockRef
      ..highlightListenable = highlightListenable
      ..persistentListenable = persistentListenable
      ..highlightColor = highlightColor;
  }
}

class _RenderSelectableHighlightBox extends RenderProxyBox {
  _RenderSelectableHighlightBox(
    this._blockRef,
    this._highlightListenable,
    this._persistentListenable,
    this._highlightColor,
  );

  SelectableBlockRef _blockRef;
  set blockRef(SelectableBlockRef value) {
    if (_blockRef == value) return;
    _blockRef = value;
    markNeedsPaint();
  }

  ValueListenable<ReaderTextSelection?> _highlightListenable;
  set highlightListenable(ValueListenable<ReaderTextSelection?> value) {
    if (identical(_highlightListenable, value)) return;
    if (attached) {
      _highlightListenable.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _highlightListenable = value;
    markNeedsPaint();
  }

  ValueListenable<List<PersistentHighlightSpan>> _persistentListenable;
  set persistentListenable(
    ValueListenable<List<PersistentHighlightSpan>> value,
  ) {
    if (identical(_persistentListenable, value)) return;
    if (attached) {
      _persistentListenable.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _persistentListenable = value;
    markNeedsPaint();
  }

  Color _highlightColor;
  set highlightColor(Color value) {
    if (_highlightColor == value) return;
    _highlightColor = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _highlightListenable.addListener(markNeedsPaint);
    _persistentListenable.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _highlightListenable.removeListener(markNeedsPaint);
    _persistentListenable.removeListener(markNeedsPaint);
    super.detach();
  }

  void _paintSelectionBoxes(
    PaintingContext context,
    Offset offset,
    RenderParagraph paragraph,
    Matrix4 transform,
    ReaderTextSelection selection,
    Color color,
  ) {
    final boxes = SelectableRegionRegistry.highlightBoxesForRegion(
      ref: _blockRef,
      selection: selection,
      paragraph: paragraph,
    );
    if (boxes.isEmpty) return;
    final paint = Paint()..color = color;
    for (final box in boxes) {
      final localRect = MatrixUtils.transformRect(transform, box);
      context.canvas.drawRRect(
        RRect.fromRectAndRadius(
          localRect.shift(offset),
          const Radius.circular(3),
        ),
        paint,
      );
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final persisted = _persistentListenable.value;
    final selection = _highlightListenable.value;
    if ((persisted.isNotEmpty || selection != null) && child != null) {
      final paragraph = SelectableRegionRegistry.findRenderParagraph(child);
      if (paragraph != null && paragraph.hasSize) {
        final transform = paragraph.getTransformTo(this);
        for (final span in persisted) {
          _paintSelectionBoxes(
            context,
            offset,
            paragraph,
            transform,
            span.selection,
            span.color,
          );
        }
        if (selection != null) {
          _paintSelectionBoxes(
            context,
            offset,
            paragraph,
            transform,
            selection,
            _highlightColor,
          );
        }
      }
    }
    super.paint(context, offset);
  }
}
