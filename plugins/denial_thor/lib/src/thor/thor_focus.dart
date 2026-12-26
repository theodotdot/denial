import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:denial_flutter_sdk/theme.dart';

import 'thor_model.dart';

/// Exposes the root shell keyboard focus node to tiles and overlays so a
/// touch can return keyboard routing to the shell.
class ThorKeyboardFocusScope extends InheritedWidget {
  const ThorKeyboardFocusScope({
    super.key,
    required this.node,
    required super.child,
  });

  final FocusNode node;

  static FocusNode? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ThorKeyboardFocusScope>()?.node;

  @override
  bool updateShouldNotify(covariant ThorKeyboardFocusScope oldWidget) =>
      oldWidget.node != node;
}

/// Registers a semantic focus target with [ThorShellController] and paints a
/// focus ring around [child] while it is focused. Touch activates directly.
class ThorFocusable extends ConsumerStatefulWidget {
  const ThorFocusable({
    super.key,
    required this.id,
    required this.monitorId,
    required this.label,
    required this.onActivate,
    required this.child,
    this.group,
    this.borderRadius = 16,
    this.focusInset = 0,
    this.revealAlignment,
  });

  final String id;
  final int monitorId;
  final String label;
  final VoidCallback onActivate;
  final Widget child;

  /// Modal focus group, or null for normal panel content.
  final String? group;
  final double borderRadius;
  final double focusInset;

  /// Explicit scroll alignment when this target gains controller focus, or
  /// null to keep the target minimally within the viewport's edges. Recents
  /// cards pass 0.5 so moving back toward an off-screen card scrolls it in
  /// from either side.
  final double? revealAlignment;

  @override
  ConsumerState<ThorFocusable> createState() => _ThorFocusableState();
}

class _ThorFocusableState extends ConsumerState<ThorFocusable> {
  final GlobalKey _targetKey = GlobalKey();
  String? _registeredId;
  ThorShellController? _controller;
  bool _wasFocused = false;
  ScrollPosition? _scrollPosition;
  bool _scrollSyncScheduled = false;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(thorShellControllerProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncTarget());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (identical(position, _scrollPosition)) return;
    _scrollPosition?.removeListener(_onScroll);
    _scrollPosition = position;
    _scrollPosition?.addListener(_onScroll);
  }

  void _onScroll() {
    if (_scrollSyncScheduled) return;
    _scrollSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollSyncScheduled = false;
      if (mounted) _syncTarget();
    });
  }

  @override
  void didUpdateWidget(covariant ThorFocusable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id ||
        oldWidget.monitorId != widget.monitorId ||
        oldWidget.label != widget.label ||
        oldWidget.group != widget.group ||
        oldWidget.onActivate != widget.onActivate) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncTarget());
    }
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_onScroll);
    _scrollPosition = null;
    final controller = _controller;
    final registeredId = _registeredId;
    _controller = null;
    _registeredId = null;
    if (controller != null && registeredId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        controller.removeFocusTarget(registeredId);
      });
    }
    super.dispose();
  }

  void _syncTarget() {
    if (!mounted) return;
    final object = _targetKey.currentContext?.findRenderObject();
    final bounds = object is RenderBox && object.hasSize
        ? object.localToGlobal(Offset.zero) & object.size
        : null;
    final controller = _controller;
    if (controller == null) return;
    if (_registeredId != null && _registeredId != widget.id) {
      controller.removeFocusTarget(_registeredId!);
      _registeredId = null;
    }
    if (_registeredId == null) {
      _registeredId = widget.id;
      controller.registerFocusTarget(
        id: widget.id,
        monitorId: widget.monitorId,
        label: widget.label,
        bounds: bounds,
        group: widget.group,
        onActivate: widget.onActivate,
      );
    } else {
      controller.updateFocusTarget(
        id: widget.id,
        monitorId: widget.monitorId,
        label: widget.label,
        bounds: bounds,
        group: widget.group,
        onActivate: widget.onActivate,
      );
    }
  }

  void _revealFocused() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final explicit = widget.revealAlignment;
      if (explicit != null) {
        Scrollable.ensureVisible(
          context,
          alignment: explicit,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
        );
        return;
      }
      final scrollable = Scrollable.maybeOf(context);
      final target = context.findRenderObject();
      final viewport = scrollable?.context.findRenderObject();
      if (scrollable == null ||
          target is! RenderBox ||
          viewport is! RenderBox ||
          !target.attached ||
          !viewport.attached ||
          !target.hasSize ||
          !viewport.hasSize) {
        return;
      }
      final targetRect = target.localToGlobal(Offset.zero) & target.size;
      final viewportRect = viewport.localToGlobal(Offset.zero) & viewport.size;
      double? alignment;
      if (axisDirectionToAxis(scrollable.position.axisDirection) ==
          Axis.horizontal) {
        if (targetRect.left < viewportRect.left) {
          alignment = 0.0;
        } else if (targetRect.right > viewportRect.right) {
          alignment = 1.0;
        }
      } else {
        if (targetRect.top < viewportRect.top) {
          alignment = 0.0;
        } else if (targetRect.bottom > viewportRect.bottom) {
          alignment = 1.0;
        }
      }
      if (alignment == null) return;
      Scrollable.ensureVisible(
        context,
        alignment: alignment,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final focused = ref.watch(
      thorShellControllerProvider.select(
        (state) =>
            state.controllerFocusVisible && state.focusedControlId == widget.id,
      ),
    );
    if (focused && !_wasFocused) {
      _revealFocused();
    }
    _wasFocused = focused;
    final theme = context.shellTheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        ThorKeyboardFocusScope.maybeOf(context)?.requestFocus();
        final controller = ref.read(thorShellControllerProvider.notifier);
        controller.focusControl(widget.id, reveal: false);
        widget.onActivate();
      },
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          KeyedSubtree(key: _targetKey, child: widget.child),
          if (focused)
            Positioned.fill(
              child: IgnorePointer(
                child: Padding(
                  padding: EdgeInsets.all(widget.focusInset),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(widget.borderRadius),
                      border: Border.all(color: theme.accent, width: 2.5),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: theme.accent.withValues(alpha: 0.38),
                          blurRadius: 14,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
