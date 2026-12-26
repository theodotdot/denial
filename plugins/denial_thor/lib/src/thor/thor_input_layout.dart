import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:denial_flutter_sdk/input.dart';
import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/state.dart';

import 'thor_model.dart';
import 'thor_system_overlay.dart';

/// Publishes one scene-wide input layout for all Thor panels.
///
/// The reference shell has one publisher per scene; Thor has one root that owns
/// every panel, so this widget is the only writer. That keeps the compositor
/// from seeing competing snapshots while the panel scenes are drawn side by
/// side in the logical union.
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
    final panels = ref.watch(thorPanelLayoutsProvider);
    ref.watch(shellInteractionRegistryProvider);
    ref.watch(thorShellControllerProvider.select((state) => state.panels));
    ref.watch(
      shellControllerProvider.select(
        (state) => (
          state.windowSnapshotSequence,
          state.foregroundObjectId,
          state.locked,
          state.layerSurfaces,
          state.openAppWindows,
        ),
      ),
    );
    ref.watch(thorAppsScaleProvider);
    _schedulePublish(panels);
    return widget.child;
  }

  void _schedulePublish(List<ThorPanelLayout> panels) {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || panels.isEmpty) return;
      _publish(panels);
    });
  }

  void _publish(List<ThorPanelLayout> panels) {
    final thor = ref.read(thorShellControllerProvider);
    final shell = ref.read(shellControllerProvider);
    final appsScale = ref.read(thorAppsScaleProvider);
    final locked = shell.locked;
    List<Rect>? aboveWindowRegions;
    final shellRegions = <Rect>[];
    final softwareKeyboardRegions = <Rect>[];
    final bottom = panels
        .where((panel) => panel.role == ThorPanelRole.bottom)
        .lastOrNull;
    final bottomState = bottom == null ? null : thor.panelFor(bottom.monitorId);
    final oskRect =
        bottom != null && bottomState != null && bottomState.oskVisible
        ? thorOskRect(bottom, shortcuts: bottomState.oskShortcuts)
        : null;
    final entries =
        <
          ({
            ThorPanelLayout panel,
            ThorPanelState panelState,
            DenialWindow window,
            bool hitTest,
          })
        >[];
    var anyModal = false;
    final systemOverlay = locked
        ? null
        : thorSystemOverlayIn(shell.layerSurfaces, shell.openAppWindows);
    final systemOverlayPanel = systemOverlay == null
        ? null
        : thorSystemOverlayPanel(systemOverlay, panels);

    for (final panel in panels) {
      final panelState = thor.panelFor(panel.monitorId);
      final id = panelState.foregroundObjectId;
      final window = id == null ? null : shell.windowByObjectId(id);
      final visible =
          window != null &&
              window.isUserApp &&
              !window.minimized &&
              window.monitorId == panel.monitorId
          ? window
          : null;
      final panelOverlay =
          systemOverlay != null &&
              systemOverlayPanel?.monitorId == panel.monitorId
          ? systemOverlay
          : null;
      if (panelOverlay != null) {
        // Denial's own overlay is modal on its panel. The app or home stays
        // visible in Flutter underneath the dim, but takes no touches; the
        // sheet itself is a native layer-shell window.
        if (visible != null) {
          entries.add((
            panel: panel,
            panelState: panelState,
            window: visible,
            hitTest: false,
          ));
        }
        final hole = thorSystemOverlaySceneRect(
          panel,
          panelOverlay,
          appsScale: appsScale,
        );
        _addShellRegionsAround(shellRegions, panel.rect, hole);
        continue;
      }
      if (panelState.modalOpen) anyModal = true;
      if (visible == null) {
        shellRegions.add(panel.rect);
      } else if (panelState.modalOpen || locked) {
        // A shell modal owns the whole panel; the app stays visible but takes
        // no touches or keyboard.
        anyModal = true;
        shellRegions.add(panel.rect);
        entries.add((
          panel: panel,
          panelState: panelState,
          window: visible,
          hitTest: false,
        ));
      } else {
        // Keep the bottom status strip and interactive overlay bounds in the
        // shell. Outside those bounds, each app owns its panel.
        aboveWindowRegions ??= ref
            .read(shellInteractionRegistryProvider)
            .childRegionsAboveWindows;
        for (final region in aboveWindowRegions) {
          final bounds = region.intersect(panel.rect);
          if (!bounds.isEmpty) shellRegions.add(bounds);
        }
        final topInset = thorPanelTopInset(panel);
        if (topInset > 0) {
          shellRegions.add(
            Rect.fromLTWH(
              panel.rect.left,
              panel.rect.top,
              panel.rect.width,
              topInset,
            ),
          );
        }
        entries.add((
          panel: panel,
          panelState: panelState,
          window: visible,
          hitTest: true,
        ));
      }
    }

    final focusedId = shell.foregroundObjectId;
    entries.sort((left, right) {
      final leftFocused = left.window.objectId == focusedId ? 0 : 1;
      final rightFocused = right.window.objectId == focusedId ? 0 : 1;
      if (leftFocused != rightFocused) {
        return leftFocused.compareTo(rightFocused);
      }
      final byTop = left.panel.rect.top.compareTo(right.panel.rect.top);
      if (byTop != 0) return byTop;
      return left.panel.rect.left.compareTo(right.panel.rect.left);
    });

    final windowRegions = <InputWindowRegion>[];
    final visibleSurfaceIds = <int>{};
    for (var index = 0; index < entries.length; index++) {
      final entry = entries[index];
      windowRegions.addAll(
        _regionsForWindow(
          entry.window,
          entry.panel.rect,
          z: entries.length - 1 - index,
          hitTest: entry.hitTest,
        ),
      );
      visibleSurfaceIds.addAll(entry.window.visibleSurfaceIds);
    }
    if (systemOverlay != null && systemOverlayPanel != null) {
      final rect = thorSystemOverlaySceneRect(
        systemOverlayPanel,
        systemOverlay,
        appsScale: appsScale,
      );
      if (systemOverlay.isLayerShell) {
        final sourceSize = systemOverlay.geometry?.size ?? rect.size;
        windowRegions.add(
          InputWindowRegion(
            window: systemOverlay,
            rect: rect,
            sourceRect: Offset.zero & sourceSize,
            z: entries.length + 1,
            geometryLocked: true,
          ),
        );
      } else {
        windowRegions.addAll(
          _regionsForOverlayWindow(systemOverlay, rect, z: entries.length + 1),
        );
      }
      visibleSurfaceIds.addAll(systemOverlay.visibleSurfaceIds);
    }

    if (oskRect != null) {
      shellRegions.add(oskRect);
      softwareKeyboardRegions.add(oskRect);
    }
    final lastTouched = thor.lastTouchedMonitorId;
    final touchedAppActive = entries.any(
      (entry) =>
          entry.panel.monitorId == lastTouched &&
          entry.hitTest &&
          !entry.panelState.modalOpen,
    );
    final snapshot = InputLayoutSnapshot(
      epoch: _epoch + 1,
      shellRegions: List<Rect>.unmodifiable(shellRegions),
      windows: windowRegions,
      softwareKeyboardRegions: List<Rect>.unmodifiable(softwareKeyboardRegions),
      visibleSurfaceIds: visibleSurfaceIds.toList(growable: false)..sort(),
      // The shell owns keyboard navigation at home, in modals, and when the
      // last touched panel is shell-owned (home or modal). Touching an app's
      // panel hands keyboard focus back to that app. A system overlay keeps
      // the keyboard with itself, as in the reference phone shell.
      keyboardCapture:
          locked ||
          (systemOverlay == null &&
              (entries.isEmpty ||
                  anyModal ||
                  (lastTouched != null && !touchedAppActive))),
      exclusiveShellMode: locked,
      mobilePresentation: true,
    );
    if (_last?.hasSameRoutingAs(snapshot) ?? false) return;
    if (!ref.read(denialBridgeProvider).publishInputLayout(snapshot)) return;
    _epoch = snapshot.epoch;
    _last = snapshot;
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
      regions.add(
        Rect.fromLTRB(area.left, inner.top, inner.left, inner.bottom),
      );
    }
    if (inner.right < area.right) {
      regions.add(
        Rect.fromLTRB(inner.right, inner.top, area.right, inner.bottom),
      );
    }
  }

  /// System dialogs are drawn into [popupRect] by mapping the window's whole
  /// presentation frame onto it. Map input with the same per-axis scale so a
  /// touch lands on the control it appears over.
  List<InputWindowRegion> _regionsForOverlayWindow(
    DenialWindow window,
    Rect popupRect, {
    required int z,
  }) {
    final frame = window.presentationCoordinateRect;
    final content = window.contentCoordinateRect;
    if (frame.isEmpty ||
        content.isEmpty ||
        popupRect.width <= 0 ||
        popupRect.height <= 0) {
      return const <InputWindowRegion>[];
    }
    final scaleX = popupRect.width / frame.width;
    final scaleY = popupRect.height / frame.height;
    final contentRect = Rect.fromLTRB(
      popupRect.left + (content.left - frame.left) * scaleX,
      popupRect.top + (content.top - frame.top) * scaleY,
      popupRect.left + (content.right - frame.left) * scaleX,
      popupRect.top + (content.bottom - frame.top) * scaleY,
    );
    final visible = contentRect.intersect(popupRect);
    if (visible.isEmpty) return const <InputWindowRegion>[];
    final sourceRect = Rect.fromLTRB(
      content.left + (visible.left - contentRect.left) / scaleX,
      content.top + (visible.top - contentRect.top) / scaleY,
      content.left + (visible.right - contentRect.left) / scaleX,
      content.top + (visible.bottom - contentRect.top) / scaleY,
    );
    return <InputWindowRegion>[
      InputWindowRegion(
        window: window,
        surfaceId: window.objectId,
        rect: visible,
        sourceRect: sourceRect,
        z: z,
        hitTest: true,
        geometryLocked: true,
      ),
    ];
  }

  List<InputWindowRegion> _regionsForWindow(
    DenialWindow window,
    Rect panelRect, {
    required int z,
    required bool hitTest,
  }) {
    final frame = window.presentationCoordinateRect;
    final content = window.contentCoordinateRect;
    if (frame.isEmpty || content.isEmpty) return const <InputWindowRegion>[];
    final widthScale = panelRect.width / frame.width;
    final heightScale = panelRect.height / frame.height;
    final scale = widthScale > heightScale ? widthScale : heightScale;
    final frameLeft = (panelRect.width - frame.width * scale) / 2.0;
    const frameTop = 0.0;
    final clientRect = Rect.fromLTWH(
      frameLeft + (content.left - frame.left) * scale,
      frameTop + (content.top - frame.top) * scale,
      content.width * scale,
      content.height * scale,
    );
    final localRect = clientRect.intersect(Offset.zero & panelRect.size);
    if (localRect.isEmpty) return const <InputWindowRegion>[];
    final sourceRect = Rect.fromLTWH(
      content.left + (localRect.left - clientRect.left) / scale,
      content.top + (localRect.top - clientRect.top) / scale,
      localRect.width / scale,
      localRect.height / scale,
    );
    return <InputWindowRegion>[
      InputWindowRegion(
        window: window,
        surfaceId: window.objectId,
        rect: localRect.shift(panelRect.topLeft),
        sourceRect: sourceRect,
        z: z,
        hitTest: hitTest,
        geometryLocked: true,
      ),
    ];
  }
}
