part of '../notification_card.dart';

/// The same card presentation and expansion controls in heads-up and history.
class MobileNotificationCard extends StatefulWidget {
  const MobileNotificationCard({
    required this.notification,
    super.key,
    this.previewMode = NotificationPreviewMode.full,
    this.interactive = true,
    this.announce = false,
    this.groupedBackdrop = false,
    this.cachedBackdrop = false,
    this.layout = const MobileCardLayout(),
    this.showRingingAlarmActions = true,
    this.surfaceBuilder,
    this.group,
    this.onExpandGroup,
    this.onDefaultAction,
    this.onAction,
    this.fade,
  });

  static const horizontalMargin = MobileNotificationMetrics.horizontalMargin;

  final DesktopNotification notification;
  final NotificationPreviewMode previewMode;
  final bool interactive;
  final bool announce;
  final bool groupedBackdrop;
  final bool cachedBackdrop;
  final MobileCardLayout layout;

  /// Whether a ringing alarm shows actions before expanding its card.
  final bool showRingingAlarmActions;
  final Widget Function(BuildContext, Widget)? surfaceBuilder;

  /// A collapsed group this card stands for; a tap runs [onExpandGroup].
  final DesktopNotificationGroup? group;
  final VoidCallback? onExpandGroup;

  final VoidCallback? onDefaultAction;
  final ValueChanged<String>? onAction;

  /// The card's own fade, glass included: [NotificationCard.fade].
  final Animation<double>? fade;

  @override
  State<MobileNotificationCard> createState() => _MobileNotificationCardState();
}

class _MobileNotificationCardState extends State<MobileNotificationCard> {
  bool _expanded = false;

  void _toggleExpanded() => setState(() => _expanded = !_expanded);

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    if (group != null && group.stacked) return _buildGroup(context, group);
    final canOpen =
        widget.interactive &&
        widget.previewMode == NotificationPreviewMode.full &&
        widget.onDefaultAction != null &&
        widget.notification.opensApp;
    final card = NotificationCard(
      notification: widget.notification,
      mobile: true,
      announce: widget.announce,
      groupedBackdrop: widget.groupedBackdrop,
      cachedBackdrop: widget.cachedBackdrop,
      layout: widget.layout,
      expanded: _expanded,
      showActions:
          _expanded ||
          widget.notification.incomingCall ||
          (widget.showRingingAlarmActions && widget.notification.ringingAlarm),
      previewMode: widget.previewMode,
      fade: widget.fade,
      onDefaultAction: canOpen ? widget.onDefaultAction : null,
      onAction: widget.interactive ? widget.onAction : null,
      // A tap opens the app, so the details open from the card's corner.
      cornerControl: canOpen
          ? _MobileNotificationDetailsButton(
              label: context.l10n.quickSettingsOpenDetails(
                widget.notification.summary,
              ),
              expanded: _expanded,
              layout: widget.layout,
              onPressed: _toggleExpanded,
            )
          : null,
    );
    return Semantics(
      expanded: _expanded,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: !canOpen && widget.interactive ? _toggleExpanded : null,
        child: widget.surfaceBuilder?.call(context, card) ?? card,
      ),
    );
  }

  Widget _buildGroup(BuildContext context, DesktopNotificationGroup group) {
    final card = NotificationCard(
      notification: widget.notification,
      mobile: true,
      announce: widget.announce,
      groupedBackdrop: widget.groupedBackdrop,
      cachedBackdrop: widget.cachedBackdrop,
      layout: widget.layout,
      showActions: false,
      previewMode: widget.previewMode,
      fade: widget.fade,
      group: group,
      onExpandGroup: widget.interactive ? widget.onExpandGroup : null,
    );
    return widget.surfaceBuilder?.call(context, card) ?? card;
  }
}

class _MobileNotificationDetailsButton extends StatelessWidget {
  const _MobileNotificationDetailsButton({
    required this.label,
    required this.expanded,
    required this.layout,
    required this.onPressed,
  });

  final String label;
  final bool expanded;
  final MobileCardLayout layout;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onPressed();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: SizedBox.square(
            dimension: layout.visual(MobileNotificationMetrics.detailsExtent),
            child: Icon(
              expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              color: context.shellColors.textSecondary,
              size: layout.visual(MobileNotificationMetrics.detailsIcon),
            ),
          ),
        ),
      ),
    );
  }
}
