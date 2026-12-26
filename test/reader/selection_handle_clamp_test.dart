import 'package:anchor_reader/features/reader/selection_action_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('SelectionDragHandle.positionForAnchor clamps handles inside horizontal viewport edges', () {
    const viewportWidth = 360.0;
    final maxLeft = viewportWidth - SelectionDragHandle.hitBoxSize.width;

    // Start handle near left screen edge would otherwise go negative (-26).
    final leftPos = SelectionDragHandle.positionForAnchor(
      anchorRect: const Rect.fromLTWH(4, 100, 12, 20),
      isStart: true,
      maxViewportWidth: viewportWidth,
    );
    expect(leftPos.dx, 0.0);

    // End handle near right screen edge would otherwise exceed viewportWidth.
    final rightPos = SelectionDragHandle.positionForAnchor(
      anchorRect: const Rect.fromLTWH(344, 100, 12, 20),
      isStart: false,
      maxViewportWidth: viewportWidth,
    );
    expect(rightPos.dx, maxLeft);

    // Mid-screen handle stays unshifted.
    final midPos = SelectionDragHandle.positionForAnchor(
      anchorRect: const Rect.fromLTWH(160, 100, 12, 20),
      isStart: true,
      maxViewportWidth: viewportWidth,
    );
    expect(midPos.dx, 130.0);
  });
}
