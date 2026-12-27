import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/input.dart';
import 'package:denial_flutter_sdk/state.dart';

import 'thor_model.dart';
import 'thor_presentation.dart';

/// The sole publisher of native input and visibility for Thor's panel scene.
class ThorInputLayoutPublisher extends ConsumerStatefulWidget {
  const ThorInputLayoutPublisher({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<ThorInputLayoutPublisher> createState() =>
      _ThorInputLayoutPublisherState();
}

class _ThorInputLayoutPublisherState
    extends ConsumerState<ThorInputLayoutPublisher> {
  bool _scheduled = false;
  int _epoch = 0;
  InputLayoutSnapshot? _last;

  @override
  Widget build(BuildContext context) {
    ref.watch(thorPresentationProvider);
    ref.watch(shellInteractionRegistryProvider);
    if (!_scheduled) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (!mounted) return;
        final presentation = ref.read(thorPresentationProvider);
        if (presentation.panels.isNotEmpty) _publish(presentation);
      });
    }
    return widget.child;
  }

  void _publish(ThorPresentation presentation) {
    final shellRegions = <Rect>[];
    final softwareKeyboardRegions = <Rect>[];
    final edgeSwipeRegions = <InputEdgeSwipeRegion>[];
    final visibleSurfaceIds = <int>{};
    final apps = <ThorPanelPresentation>[];
    ({ThorPresentedWindow window, Rect panel})? dialog;
    List<Rect>? aboveWindowRegions;
    var anyModal = false;
    var touchedAppActive = false;

    for (final entry in presentation.panels) {
      final panel = entry.panel;
      final clip = panel.rect;
      final origin = clip.topLeft;
      if (entry.app case final app?) {
        apps.add(entry);
        visibleSurfaceIds.addAll(app.window.visibleSurfaceIds);
      }
      if (entry.keyboard case final keyboard?) {
        final rect = keyboard.shift(origin);
        shellRegions.add(rect);
        softwareKeyboardRegions.add(rect);
      }
      if (entry.dialog case final overlay?) {
        dialog = (window: overlay, panel: clip);
        visibleSurfaceIds.addAll(overlay.window.visibleSurfaceIds);
        // The native dialog owns its own hole; the dimmed panel is shell UI.
        _addShellRegionsAround(shellRegions, clip, overlay.frame.shift(origin));
        continue;
      }
      anyModal |= entry.controls.modalOpen;
      final strips = entry.backEdges;
      if (strips == null) {
        shellRegions.add(clip);
        continue;
      }
      touchedAppActive |= panel.monitorId == presentation.lastTouched;
      aboveWindowRegions ??= ref
          .read(shellInteractionRegistryProvider)
          .childRegionsAboveWindows;
      for (final region in aboveWindowRegions) {
        final bounds = region.intersect(clip);
        if (!bounds.isEmpty) shellRegions.add(bounds);
      }
      final inset = thorPanelTopInset(panel);
      if (inset > 0) {
        shellRegions.add(Rect.fromLTWH(clip.left, clip.top, clip.width, inset));
      }
      if (!strips.left.isEmpty) {
        edgeSwipeRegions.add(
          InputEdgeSwipeRegion(
            rect: strips.left.shift(origin),
            edge: InputEdge.left,
          ),
        );
      }
      if (!strips.right.isEmpty) {
        edgeSwipeRegions.add(
          InputEdgeSwipeRegion(
            rect: strips.right.shift(origin),
            edge: InputEdge.right,
          ),
        );
      }
    }

    // Keep the focused app first even if two output rectangles overlap.
    apps.sort((left, right) {
      if (left.focused != right.focused) return left.focused ? -1 : 1;
      final a = left.panel.rect;
      final b = right.panel.rect;
      final byTop = a.top.compareTo(b.top);
      return byTop == 0 ? a.left.compareTo(b.left) : byTop;
    });
    final windows = <InputWindowRegion>[
      for (final (index, entry) in apps.indexed)
        if (_windowRegion(
              entry.app!,
              entry.panel.rect,
              z: apps.length - 1 - index,
              hitTest: entry.backEdges != null,
            )
            case final region?)
          region,
    ];
    if (dialog case (window: final overlay, panel: final panel)) {
      final window = overlay.window;
      if (window.isLayerShell) {
        final size = window.geometry?.size ?? overlay.frame.size;
        windows.add(
          InputWindowRegion(
            window: window,
            rect: overlay.frame.shift(panel.topLeft),
            sourceRect: Offset.zero & size,
            z: apps.length + 1,
            geometryLocked: true,
          ),
        );
      } else if (_windowRegion(
            overlay,
            panel,
            z: apps.length + 1,
            hitTest: true,
          )
          case final region?) {
        windows.add(region);
      }
    }

    final snapshot = InputLayoutSnapshot(
      epoch: _epoch + 1,
      shellRegions: List<Rect>.unmodifiable(shellRegions),
      windows: windows,
      softwareKeyboardRegions: List<Rect>.unmodifiable(softwareKeyboardRegions),
      edgeSwipeRegions: List<InputEdgeSwipeRegion>.unmodifiable(
        edgeSwipeRegions,
      ),
      visibleSurfaceIds: visibleSurfaceIds.toList(growable: false)..sort(),
      // A modal consumes shell navigation except for Denial's native dialog,
      // which retains keyboard focus. Touching an app hands control to it.
      keyboardCapture:
          presentation.locked ||
          (dialog == null &&
              (apps.isEmpty ||
                  anyModal ||
                  (presentation.lastTouched != null && !touchedAppActive))),
      exclusiveShellMode: presentation.locked,
      observeClientPointerPresses: true,
      padOskNavigation: softwareKeyboardRegions.isNotEmpty,
      mobilePresentation: true,
    );
    if (_last?.hasSameRoutingAs(snapshot) ?? false) return;
    if (!ref.read(denialBridgeProvider).publishInputLayout(snapshot)) return;
    _epoch = snapshot.epoch;
    _last = snapshot;
  }
}

void _addShellRegionsAround(List<Rect> regions, Rect area, Rect hole) {
  final inner = area.intersect(hole);
  if (inner.isEmpty) {
    regions.add(area);
    return;
  }
  if (inner.top > area.top) {
    regions.add(Rect.fromLTRB(area.left, area.top, area.right, inner.top));
  }
  if (inner.bottom < area.bottom) {
    regions.add(
      Rect.fromLTRB(area.left, inner.bottom, area.right, area.bottom),
    );
  }
  if (inner.left > area.left) {
    regions.add(Rect.fromLTRB(area.left, inner.top, inner.left, inner.bottom));
  }
  if (inner.right < area.right) {
    regions.add(
      Rect.fromLTRB(inner.right, inner.top, area.right, inner.bottom),
    );
  }
}

/// Invert the transform the painter uses, after clipping it to this output.
/// The same mapping works for a full-panel app and for a scaled native dialog.
InputWindowRegion? _windowRegion(
  ThorPresentedWindow presentation,
  Rect panel, {
  required int z,
  required bool hitTest,
}) {
  final window = presentation.window;
  final sourceFrame = window.presentationCoordinateRect;
  final content = window.contentCoordinateRect;
  final frame = presentation.frame;
  if (sourceFrame.isEmpty || content.isEmpty || frame.isEmpty) return null;
  final sx = frame.width / sourceFrame.width;
  final sy = frame.height / sourceFrame.height;
  final client = Rect.fromLTWH(
    frame.left + (content.left - sourceFrame.left) * sx,
    frame.top + (content.top - sourceFrame.top) * sy,
    content.width * sx,
    content.height * sy,
  );
  final visible = client.intersect(Offset.zero & panel.size);
  if (visible.isEmpty) return null;
  return InputWindowRegion(
    window: window,
    surfaceId: window.objectId,
    rect: visible.shift(panel.topLeft),
    sourceRect: Rect.fromLTWH(
      content.left + (visible.left - client.left) / sx,
      content.top + (visible.top - client.top) / sy,
      visible.width / sx,
      visible.height / sy,
    ),
    z: z,
    hitTest: hitTest,
    geometryLocked: true,
  );
}
