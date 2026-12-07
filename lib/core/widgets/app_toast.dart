import 'dart:async';

import 'package:material_ui/material_ui.dart';

OverlayEntry? _activeToastEntry;
Timer? _activeToastTimer;

/// Dismisses any currently displayed global pill toast.
void dismissAppToast() {
  _activeToastTimer?.cancel();
  _activeToastTimer = null;
  _activeToastEntry?.remove();
  _activeToastEntry = null;
}

/// Shows an adaptive-width, bottom-centered pill toast via the nearest root
/// [Overlay], replacing any previous toast.
void showAppToast(
  BuildContext context,
  String message, {
  Duration duration = const Duration(milliseconds: 2000),
}) {
  final text = message.trim();
  if (text.isEmpty) return;

  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  dismissAppToast();

  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final screenWidth = MediaQuery.sizeOf(context).width;
  final maxToastWidth = (screenWidth - 48.0).clamp(120.0, 560.0);

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (overlayContext) => Positioned.fill(
      child: IgnorePointer(
        child: SafeArea(
          child: Align(
            alignment: const Alignment(0, 0.84),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Material(
                type: MaterialType.transparency,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxToastWidth),
                  child: IntrinsicWidth(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.inverseSurface.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.16),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Text(
                        text,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onInverseSurface,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  _activeToastEntry = entry;
  overlay.insert(entry);
  _activeToastTimer = Timer(duration, () {
    if (identical(_activeToastEntry, entry)) {
      dismissAppToast();
    }
  });
}
