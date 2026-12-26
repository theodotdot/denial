import '../../denial_clock_ui/clock_face.dart';
export '../../denial_clock_ui/clock_face.dart';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/applications.dart';
import 'package:denial_flutter_sdk/settings.dart';

import 'home_app_tile.dart';

/// Any home item at its tile's size.
class HomeGridItemCard extends ConsumerWidget {
  const HomeGridItemCard({
    super.key,
    required this.item,
    this.merging = false,
    this.iconHidden = false,
    this.allowMerge = true,
  });

  final HomeGridItem item;
  final bool merging;
  final bool iconHidden;
  final bool allowMerge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (item.type) {
      HomeGridItemType.clock => HomeClockWidget(
        clock: ref.watch(homeClockProvider),
      ),
      // Home-screen external widgets are not part of the Thor shell yet.
      HomeGridItemType.widget => const SizedBox.shrink(),
      HomeGridItemType.app || HomeGridItemType.folder => HomeAppTile(
        item: item,
        merging: merging,
        iconHidden: iconHidden,
        allowMerge: allowMerge,
        labelSize: ref.watch(
          shellSettingsProvider.select(
            (settings) => settings.appearance.homeLabelSize,
          ),
        ),
      ),
    };
  }
}
