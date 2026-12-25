import 'package:material_ui/material_ui.dart';

import '../../domain/reader/navigation/scroll_jitter_filter.dart';

/// Shared clamping scroll physics enhanced with [ScrollJitterFilter] to remove
/// touchscreen micro-jitter and sub-pixel snapping judder across vertical lists.
class SmoothScrollPhysics extends ClampingScrollPhysics {
  const SmoothScrollPhysics({
    super.parent,
    this.jitterFilter,
    this.devicePixelRatio = 1.0,
  });

  final ScrollJitterFilter? jitterFilter;
  final double devicePixelRatio;

  @override
  SmoothScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return SmoothScrollPhysics(
      parent: buildParent(ancestor),
      jitterFilter: jitterFilter,
      devicePixelRatio: devicePixelRatio,
    );
  }

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    final filtered = jitterFilter?.filter(
          offset,
          devicePixelRatio: devicePixelRatio,
        ) ??
        offset;
    if (filtered == 0.0) return 0.0;
    return super.applyPhysicsToUserOffset(position, filtered);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    const maxVelocity = 3600.0;
    final clamped = velocity.clamp(-maxVelocity, maxVelocity);
    return super.createBallisticSimulation(position, clamped);
  }
}

/// App-wide [ScrollBehavior] that applies [SmoothScrollPhysics] to every
/// vertical scrollable (settings, notes, shelf, glossary, debug logs, drawers).
class AnchorScrollBehavior extends MaterialScrollBehavior {
  const AnchorScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return SmoothScrollPhysics(
      jitterFilter: ScrollJitterFilter(),
      devicePixelRatio: dpr,
      parent: const ClampingScrollPhysics(),
    );
  }
}
