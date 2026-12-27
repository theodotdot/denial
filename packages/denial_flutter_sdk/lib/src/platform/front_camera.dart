import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where a phone's front camera is in its screen. No interface of the kernel's
/// says it, so the system's builder does, in a file; docs/hardware/FRONT_CAMERA.md.
@immutable
final class FrontCamera {
  const FrontCamera({
    required this.center,
    this.underDisplay = false,
    this.radius,
  });

  /// The middle of the camera as fractions of the screen's width and height,
  /// with the phone upright.
  final Offset center;

  /// Whether it is behind the pixels, where nothing of it is seen.
  final bool underDisplay;

  /// The camera hole's radius as a fraction of the screen's width, when the
  /// system builder gives it. Null when only the centre is known.
  final double? radius;

  static const path = '/etc/denial/front-camera.json';

  /// The bar height when nothing clears a camera hole.
  static const double defaultTopInset = 48.0;

  /// Logical top inset that keeps app content clear of a top camera hole.
  double topInsetFor(Size screen) {
    if (underDisplay || radius == null || screen.isEmpty) {
      return defaultTopInset;
    }
    if (center.dy > 0.25) {
      return defaultTopInset;
    }
    final holeBottom = center.dy * screen.height + radius! * screen.width;
    return math.max(defaultTopInset, (holeBottom + 1).ceilToDouble());
  }

  /// What [text], the file's content, says; null when it says no place on the
  /// panel.
  static FrontCamera? parse(String text) {
    final Object? place;
    try {
      place = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (place
        case {
          'panel_width': final num width,
          'panel_height': final num height,
          'center_x': final num x,
          'center_y': final num y,
        }
        when x > 0 && y > 0 && x < width && y < height) {
      final radius = place['radius'];
      return FrontCamera(
        center: Offset(x / width, y / height),
        underDisplay: place['under_display'] == true,
        radius: radius is num && radius > 0 ? radius / width : null,
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is FrontCamera &&
      other.center == center &&
      other.underDisplay == underDisplay &&
      other.radius == radius;

  @override
  int get hashCode => Object.hash(center, underDisplay, radius);
}

/// The phone's front camera; null where nothing says that there is one in the
/// screen. It is read once.
final frontCameraProvider = Provider<FrontCamera?>((ref) {
  try {
    return FrontCamera.parse(File(FrontCamera.path).readAsStringSync());
  } on FileSystemException {
    return null;
  }
});

/// Extra leading inset a top overlay asks the status bar to keep clear, in
/// logical pixels from the screen's left edge. Zero when there is none.
final topOverlayLeadingClearanceProvider =
    NotifierProvider<TopOverlayLeadingClearance, double>(
      TopOverlayLeadingClearance.new,
    );

class TopOverlayLeadingClearance extends Notifier<double> {
  @override
  double build() => 0;

  void update(double value) {
    final next = value < 0 ? 0.0 : value;
    if (state != next) state = next;
  }
}
