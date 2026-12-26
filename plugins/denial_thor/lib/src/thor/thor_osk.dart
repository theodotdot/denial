import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/theme.dart';

import '../state/reference_shell_metrics.dart';
import '../widgets/osk/shell_osk_host.dart';
import '../widgets/osk/shell_osk_panel.dart';
import 'thor_model.dart';

final thorOskPanelControllerProvider = Provider<ShellOskPanelController>((ref) {
  final controller = ShellOskPanelController();
  ref.onDispose(controller.dispose);
  return controller;
});

/// Renders Denial's stock OSK as a bottom sheet inside the bottom panel.
///
/// The layer is deliberately scoped to the panel subtree so the keyboard only
/// ever paints on DSI-1; text input elsewhere is routed by the compositor to
/// the same keyboard through the shared bridge.
class ThorOskLayer extends ConsumerStatefulWidget {
  const ThorOskLayer({super.key, required this.panel});

  final ThorPanelLayout panel;

  @override
  ConsumerState<ThorOskLayer> createState() => _ThorOskLayerState();
}

class _ThorOskLayerState extends ConsumerState<ThorOskLayer> {
  double _drag = 0;

  bool get _dragging => _drag != 0;

  void _dragStart() {
    _drag = 0.001;
  }

  void _dragUpdate(double dy) {
    if (!_dragging) return;
    _drag += dy;
  }

  void _dragEnd(double velocity) {
    final distance = _drag;
    final wasDragging = _dragging;
    _drag = 0;
    if (!wasDragging) return;
    if (distance > 36 || velocity > 320) {
      ref.read(thorShellControllerProvider.notifier).dismissOsk();
    }
  }

  @override
  Widget build(BuildContext context) {
    final panelState = ref.watch(
      thorShellControllerProvider.select(
        (state) => state.panelFor(widget.panel.monitorId),
      ),
    );
    final focusVisible = ref.watch(
      thorShellControllerProvider.select(
        (state) => state.controllerFocusVisible,
      ),
    );
    if (!panelState.oskVisible) return const SizedBox.shrink();
    final size = MediaQuery.sizeOf(context);
    final height = thorOskHeight(size, shortcuts: panelState.oskShortcuts);
    final theme = context.shellTheme;
    final colors = context.shellColors;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final navController = ref.read(thorOskPanelControllerProvider);
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: double.infinity,
            height: height,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: <Widget>[
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.panelBackground.withValues(alpha: 0.97),
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(theme.panelRadius),
                    ),
                    border: Border(
                      top: BorderSide(color: colors.hairline, width: 1),
                    ),
                  ),
                ),
                // Keep OSK presses inside the focused EditableText tap group,
                // so a key does not look like an outside tap and retire the
                // editor before its command is delivered.
                TextFieldTapRegion(
                  child: Column(
                    children: <Widget>[
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragStart: (_) => _dragStart(),
                        onVerticalDragUpdate: (details) =>
                            _dragUpdate(details.delta.dy),
                        onVerticalDragEnd: (details) =>
                            _dragEnd(details.primaryVelocity ?? 0),
                        onVerticalDragCancel: () => _dragEnd(0),
                        child: SizedBox(
                          height: ReferenceShellMetrics.oskHandleHeight,
                          child: Center(
                            child: Container(
                              width: 44,
                              height: 4,
                              decoration: BoxDecoration(
                                color: colors.gesturePill.withValues(
                                  alpha: 0.6,
                                ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: RepaintBoundary(
                          child: ShellOskHost(
                            useReferenceShell: false,
                            inlineShortcuts: true,
                            controller: navController,
                            showNavigationFocus: focusVisible,
                            shortcuts: panelState.oskShortcuts,
                            onShortcutsChanged: controller.setOskShortcuts,
                            onStripDragStart: _dragStart,
                            onStripDragUpdate: _dragUpdate,
                            onStripDragEnd: _dragEnd,
                            onStripDragCancel: () => _dragEnd(0),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
