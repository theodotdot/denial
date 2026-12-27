import 'package:flutter/widgets.dart';

import '../models/denial_window.dart';
import 'window_geometry.dart';

/// The unscaled frame used by the window renderer, including native chrome.
Size windowRenderSize(DenialWindow window) {
  if (window.isLocalFlutter) {
    final width = window.geometryWidth > 0
        ? window.geometryWidth
        : window.width.toDouble();
    final height = window.geometryHeight > 0
        ? window.geometryHeight
        : window.height.toDouble();
    return Size(width.clamp(64.0, 16384.0), height.clamp(64.0, 16384.0));
  }
  return window.surfaceWidth > 0 && window.surfaceHeight > 0
      ? Size(window.surfaceWidth, window.surfaceHeight)
      : Size(window.width.toDouble(), window.height.toDouble());
}

/// Fits a window at the viewport's top centre. The frame can extend outside
/// the viewport: use the same frame and viewport clip when routing input.
Rect fitWindowFrame(
  Size frame,
  Size viewport, {
  bool fitWidth = false,
  double? heightPerWidth,
}) {
  if (frame.isEmpty || viewport.isEmpty || !viewport.isFinite) return Rect.zero;
  final widthScale = viewport.width / frame.width;
  final size = fitWidth
      ? heightPerWidth != null
            ? Size(viewport.width, viewport.width * heightPerWidth)
            : frame * widthScale
      : windowCoverSize(frame, viewport);
  return Rect.fromLTWH(
    (viewport.width - size.width) / 2,
    0,
    size.width,
    size.height,
  );
}
