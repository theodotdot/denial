import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icon, Icons;

import 'package:denial_flutter_sdk/theme.dart';

import 'thor_focus.dart';

/// Compact cross button that closes a shell overlay.
class ThorCloseButton extends StatelessWidget {
  const ThorCloseButton({
    super.key,
    required this.id,
    required this.monitorId,
    this.group,
    this.label = 'Close',
    this.focusable = true,
    required this.onPressed,
  });

  final String id;
  final int monitorId;
  final String? group;
  final String label;

  /// Whether controller navigation can focus and activate this button.
  final bool focusable;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    final visual = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh.withValues(alpha: 0.92),
        borderRadius: theme.borderRadius(10),
        border: Border.all(color: colors.hairline),
      ),
      child: Icon(Icons.close_rounded, size: 17, color: colors.textPrimary),
    );
    if (!focusable) {
      return Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: visual,
        ),
      );
    }
    return ThorFocusable(
      id: id,
      monitorId: monitorId,
      group: group,
      label: label,
      borderRadius: 10,
      onActivate: onPressed,
      child: visual,
    );
  }
}
