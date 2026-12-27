import 'package:denial_flutter_sdk/shell_theme.dart';
import 'package:flutter/widgets.dart';

/// The geometry and backdrop supplied by the surface containing mobile cards.
/// Standalone cards use shell units and their own backdrop; the shade lays
/// out in reference units and can provide a single backdrop for all cards.
final class MobileCardLayout {
  const MobileCardLayout({
    this.visualScale = 1,
    this.radius,
    this.sharedBackdrop = false,
  });

  final double visualScale;
  final BorderRadius? radius;
  final bool sharedBackdrop;

  double visual(double dimension) => dimension * visualScale;

  BorderRadius corners(BuildContext context) =>
      radius ?? BorderRadius.circular(ShellTheme.of(context).panelRadius);

  EdgeInsets visualInsets({
    double left = 0,
    double top = 0,
    double right = 0,
    double bottom = 0,
  }) => EdgeInsets.fromLTRB(
    visual(left),
    visual(top),
    visual(right),
    visual(bottom),
  );
}

/// The playing media's card in the shade and on the lock screen.
abstract final class MobileMediaMetrics {
  static const double artwork = 76;
  static const double artworkRadius = 14;
  static const double appFontSize = 15;
  static const double seekExtent = 32;
  static const double trackHeight = 4;
  static const double thumb = 14;
  static const double timeFontSize = 14;
  static const double control = 52;
  static const double controlIcon = 30;
  static const double playControl = 64;
  static const double playIcon = 36;
  static const double controlSpacing = 28;
}

abstract final class MobileNotificationMetrics {
  static const double horizontalMargin = 16;
  static const double rowSpacing = 10;

  static const double horizontalContentInset = 20;
  static const double verticalContentInset = 20;
  static const double leadingArtwork = 56;
  static const double contentArtwork = 48;
  static const double leadingGap = 14;
  static const double contentGap = 12;

  static const double groupHeaderFontSize = 15;
  static const double titleFontSize = 20;
  static const double bodyFontSize = 18;
  static const double copySpacing = 4;
  static const double sectionSpacing = 11;
  static const double progressHeight = 3;

  static const double actionHeight = 48;
  static const double actionMinimumWidth = 48;
  static const double actionHorizontalInset = 12;
  static const double actionSpacing = 7;
  static const double actionRadius = 12;
  static const double actionFontSize = 17;

  static const double detailsExtent = 48;
  static const double detailsIcon = 22;

  static const double dismissExtent = 30;
  static const double dismissIcon = 17;
  static const double dismissRadius = 11;
}
