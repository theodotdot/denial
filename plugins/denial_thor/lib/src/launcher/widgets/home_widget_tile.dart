import 'package:flutter/widgets.dart';

import 'package:denial_flutter_sdk/applications.dart';

/// Thor does not render external widgets. Keep their cells identifiable and
/// draggable/removable instead of reserving an invisible gesture target.
Widget buildHomeWidgetTile(HomeGridItem item, {required bool isThumbnail}) =>
    _UnsupportedWidgetTile(item: item);

class _UnsupportedWidgetTile extends StatelessWidget {
  const _UnsupportedWidgetTile({required this.item});

  final HomeGridItem item;

  @override
  Widget build(BuildContext context) {
    final label = <String>[
      if (item.widgetProviderId case final provider? when provider.isNotEmpty)
        provider,
      if (item.widgetKind case final kind? when kind.isNotEmpty) kind,
    ].join(' · ');
    return Semantics(
      button: true,
      label: label.isEmpty ? 'Unsupported home widget' : 'Widget $label',
      child: SizedBox.expand(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0x33000000),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0x55FFFFFF)),
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text(
                    'Widget',
                    style: TextStyle(
                      color: Color(0xFFF2F1EF),
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (label.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xCCF2F1EF),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
