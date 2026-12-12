/// Filters capacitive touchscreen micro-jitter during slow vertical scrolling
/// while keeping scroll steps aligned to exact physical pixels across all
/// screen densities (integer and fractional DPR such as 2.0, 2.625, 3.0, 3.5).
///
/// Key properties:
/// - **Physical-pixel resolution adaptation**: thresholds are defined in
///   physical pixels and converted using the live `devicePixelRatio`.
/// - **Exact 1-physical-pixel minimum step**: slow drag deltas accumulate in
///   physical pixels (`offset * dpr`); once `>= 1.0 px`, integer physical pixel
///   steps are emitted (`steps / dpr`) while preserving the fractional
///   remainder for the next frame. This eliminates both >1px jump bursts and
///   sub-pixel glyph-snapping judder without losing total scroll distance.
/// - **Opposite-direction jitter suppression**: tiny reverse oscillations
///   within [reversalPhysicalPixels] are absorbed until an intentional
///   direction change exceeds the threshold.
/// - **Zero-latency fast scroll**: movements `>= passthroughPhysicalPixels`
///   bypass filtering immediately.
class ScrollJitterFilter {
  ScrollJitterFilter({
    this.reversalPhysicalPixels = 6.0,
    this.passthroughPhysicalPixels = 16.0,
  });

  final double reversalPhysicalPixels;
  final double passthroughPhysicalPixels;

  int _direction = 0; // -1, 0, +1
  double _reversalPx = 0.0;
  double _pixelRemainder = 0.0;

  void reset() {
    _direction = 0;
    _reversalPx = 0.0;
    _pixelRemainder = 0.0;
  }

  double filter(double offset, {double devicePixelRatio = 1.0}) {
    if (offset == 0.0 || !offset.isFinite) return 0.0;
    final dpr =
        (devicePixelRatio.isFinite && devicePixelRatio > 0.0)
            ? devicePixelRatio
            : 1.0;
    final deltaPx = offset * dpr;
    final sign = deltaPx > 0 ? 1 : -1;
    final absPx = deltaPx.abs();

    // Fast movement always passes through immediately with zero latency.
    if (absPx >= passthroughPhysicalPixels) {
      _direction = sign;
      _reversalPx = 0.0;
      _pixelRemainder = 0.0;
      return offset;
    }

    if (_direction == 0) {
      return _emitQuantized(deltaPx, dpr, updateDirection: true);
    }

    if (sign == _direction) {
      // Continuing in the active direction cancels any pending reversal noise.
      _reversalPx = 0.0;
      return _emitQuantized(deltaPx, dpr, updateDirection: false);
    }

    // Opposite direction: absorb small jitter until reversalPhysicalPixels is crossed.
    _reversalPx += deltaPx;
    if (_reversalPx.abs() < reversalPhysicalPixels) {
      return 0.0;
    }

    // Intentional reversal: flip direction and emit only the excess beyond threshold.
    final excessPx = _reversalPx - (sign * reversalPhysicalPixels);
    _direction = sign;
    _reversalPx = 0.0;
    _pixelRemainder = 0.0;
    return _emitQuantized(excessPx, dpr, updateDirection: false);
  }

  double _emitQuantized(
    double deltaPx,
    double dpr, {
    required bool updateDirection,
  }) {
    _pixelRemainder += deltaPx;
    final steps =
        (_pixelRemainder + (_pixelRemainder >= 0 ? 1e-9 : -1e-9)).truncate();
    if (steps == 0) return 0.0;
    _pixelRemainder -= steps;
    if (updateDirection) {
      _direction = steps > 0 ? 1 : -1;
    }
    return steps / dpr;
  }
}
