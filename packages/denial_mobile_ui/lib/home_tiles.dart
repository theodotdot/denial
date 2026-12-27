import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_clock_ui/clock_face.dart';
import 'package:denial_flutter_sdk/applications.dart';
import 'package:denial_flutter_sdk/settings.dart';

import 'home_app_tile.dart';
import 'home_tile_metrics.dart';

typedef HomeWidgetTileBuilder = Widget Function(
  HomeGridItem item, {
  required bool isThumbnail,
});

/// Any home item at its tile's size.
class HomeGridItemCard extends ConsumerWidget {
  const HomeGridItemCard({
    super.key,
    required this.item,
    required this.widgetBuilder,
    this.merging = false,
    this.iconHidden = false,
    this.allowMerge = true,
    this.isThumbnail = false,
    this.scaleIcons = true,
    this.scaleMergeMotion = true,
  });

  final HomeGridItem item;

  /// Renders external widgets according to the host shell's capabilities.
  final HomeWidgetTileBuilder widgetBuilder;
  final bool merging;
  final bool iconHidden;
  final bool allowMerge;
  final bool isThumbnail;

  /// Whether app and folder icons follow the user's home icon scale.
  final bool scaleIcons;

  /// Whether merge animations follow the shell's animation speed setting.
  final bool scaleMergeMotion;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (item.type) {
      HomeGridItemType.clock => HomeClockWidget(
        clock: ref.watch(homeClockProvider),
      ),
      HomeGridItemType.widget => widgetBuilder(item, isThumbnail: isThumbnail),
      HomeGridItemType.app || HomeGridItemType.folder => HomeAppTile(
        item: item,
        merging: merging,
        iconHidden: iconHidden,
        allowMerge: allowMerge,
        iconSize: scaleIcons
            ? ref.watch(homeIconSizeProvider)
            : HomeTileMetrics.icon,
        scaleMergeMotion: scaleMergeMotion,
        labelSize: ref.watch(
          shellSettingsProvider.select(
            (settings) => settings.appearance.homeLabelSize,
          ),
        ),
      ),
    };
  }
}
