import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/settings.dart';

/// Fixed sizes of an app or folder tile: its icon above its label.
abstract final class HomeTileMetrics {
  static const double iconBox = 92;

  /// An icon at full size; [homeIconSizeProvider] applies the user's scale.
  static const double icon = 85;
  static const double labelGap = 9;

  /// Two lines of a name at its usual size.
  static const double label = 28;

  /// Width over height of a cell on a phone.
  static const double cellAspectRatio = 0.78;

  /// How much of that height a cell keeps at least when it gets shorter for
  /// one more row.
  static const double tightestCell = 0.9;

  /// Corner radius of a folder plate, and of the window that grows from or
  /// shrinks into an icon, relative to the icon's size.
  static const double iconRadiusFraction = 0.24;

  /// Where a tile anchored in [cell] draws an icon of [iconSize].
  static Rect iconRectIn(Rect cell, [double iconSize = icon]) =>
      Rect.fromCenter(
        center: Offset(cell.center.dx, cell.top + iconBox / 2),
        width: iconSize,
        height: iconSize,
      );
}

/// The size home and its drawer draw an app's or folder's icon at: the
/// chosen one, or its cell's width when many icons share a row.
final homeIconSizeProvider = Provider<double>(
  (ref) => math.min(
    HomeTileMetrics.icon *
        ref.watch(
          shellSettingsProvider.select(
            (settings) => settings.appearance.homeIconScale,
          ),
        ),
    ref.watch(homeTileWidthProvider),
  ),
);

/// The width of the shown home grid's cells; infinite before home shows.
final homeTileWidthProvider = NotifierProvider<HomeTileWidth, double>(
  HomeTileWidth.new,
);

class HomeTileWidth extends Notifier<double> {
  @override
  double build() => double.infinity;

  void show(double width) => state = width;
}
