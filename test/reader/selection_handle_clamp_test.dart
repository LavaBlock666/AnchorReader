import 'package:anchor_reader/features/reader/selection_action_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('SelectionDragHandle.layoutForAnchor flips near edges while keeping tip locked on endpoint', () {
    const viewportWidth = 360.0;
    final maxLeft = viewportWidth - SelectionDragHandle.hitBoxSize.width;

    // Start handle near left edge flips right (`leanLeft = false`) and tip stays at anchor.left (4.0).
    final leftLayout = SelectionDragHandle.layoutForAnchor(
      anchorRect: const Rect.fromLTWH(4, 100, 12, 20),
      isStart: true,
      maxViewportWidth: viewportWidth,
    );
    expect(leftLayout.leanLeft, isFalse);
    expect(leftLayout.offset.dx, 0.0);
    expect(leftLayout.offset.dx + leftLayout.tipOffsetX, closeTo(4.0, 1e-6));
    expect(
      leftLayout.offset.dx + SelectionDragHandle.hitBoxSize.width,
      lessThanOrEqualTo(viewportWidth),
    );

    // End handle near right edge flips left (`leanLeft = true`) and tip stays at anchor.right (356.0).
    final rightLayout = SelectionDragHandle.layoutForAnchor(
      anchorRect: const Rect.fromLTWH(344, 100, 12, 20),
      isStart: false,
      maxViewportWidth: viewportWidth,
    );
    expect(rightLayout.leanLeft, isTrue);
    expect(rightLayout.offset.dx, maxLeft);
    expect(rightLayout.offset.dx + rightLayout.tipOffsetX, closeTo(356.0, 1e-6));

    // Mid-screen start handle keeps default orientation (`leanLeft = true`) and offset.
    final midLayout = SelectionDragHandle.layoutForAnchor(
      anchorRect: const Rect.fromLTWH(160, 100, 12, 20),
      isStart: true,
      maxViewportWidth: viewportWidth,
    );
    expect(midLayout.leanLeft, isTrue);
    expect(midLayout.offset.dx, 130.0);
    expect(midLayout.offset.dx + midLayout.tipOffsetX, closeTo(160.0, 1e-6));

    // Mid-screen end handle keeps default orientation (`leanLeft = false`).
    final midEndLayout = SelectionDragHandle.layoutForAnchor(
      anchorRect: const Rect.fromLTWH(160, 100, 12, 20),
      isStart: false,
      maxViewportWidth: viewportWidth,
    );
    expect(midEndLayout.leanLeft, isFalse);
    expect(midEndLayout.offset.dx, 158.0);
    expect(
      midEndLayout.offset.dx + midEndLayout.tipOffsetX,
      closeTo(172.0, 1e-6),
    );
  });
}
