import 'package:flutter/widgets.dart';

/// A swipe up hides the banner; a swipe to either side dismisses it. A caller
/// with a paused expiry can hold it on drag start and rearm it afterward.
class MobileNotificationBannerSwipe extends StatefulWidget {
  const MobileNotificationBannerSwipe({
    super.key,
    required this.child,
    this.onHide,
    this.onDismiss,
    this.onDragStart,
    this.onDragEnd,
  });

  final Widget child;
  final VoidCallback? onHide;
  final VoidCallback? onDismiss;
  final VoidCallback? onDragStart;
  final VoidCallback? onDragEnd;

  @override
  State<MobileNotificationBannerSwipe> createState() =>
      _MobileNotificationBannerSwipeState();
}

class _MobileNotificationBannerSwipeState
    extends State<MobileNotificationBannerSwipe> {
  double _verticalDrag = 0;
  double _horizontalDrag = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: widget.onHide == null
          ? null
          : (_) {
              _verticalDrag = 0;
              widget.onDragStart?.call();
            },
      onVerticalDragUpdate: widget.onHide == null
          ? null
          : (event) => _verticalDrag += event.primaryDelta ?? 0,
      onVerticalDragEnd: widget.onHide == null
          ? null
          : (event) {
              if (_verticalDrag < -24 || (event.primaryVelocity ?? 0) < -300) {
                widget.onHide!();
              } else {
                widget.onDragEnd?.call();
              }
            },
      onVerticalDragCancel: widget.onHide == null ? null : widget.onDragEnd,
      onHorizontalDragStart: widget.onDismiss == null
          ? null
          : (_) {
              _horizontalDrag = 0;
              widget.onDragStart?.call();
            },
      onHorizontalDragUpdate: widget.onDismiss == null
          ? null
          : (event) => _horizontalDrag += event.primaryDelta ?? 0,
      onHorizontalDragEnd: widget.onDismiss == null
          ? null
          : (event) {
              if (_horizontalDrag.abs() > 64 ||
                  (event.primaryVelocity ?? 0).abs() > 500) {
                widget.onDismiss!();
              }
              widget.onDragEnd?.call();
            },
      onHorizontalDragCancel: widget.onDismiss == null
          ? null
          : widget.onDragEnd,
      child: widget.child,
    );
  }
}
