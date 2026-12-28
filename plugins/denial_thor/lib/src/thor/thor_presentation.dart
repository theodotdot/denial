import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/rendering.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/state.dart';

import 'thor_back_gesture.dart';
import 'thor_model.dart';
import 'thor_system_overlay.dart';

/// The same panel-local frame is used to paint a native window and to map
/// input back to its source surface. Panel origins are in scene coordinates.
typedef ThorPresentedWindow = ({DenialWindow window, Rect frame});

typedef ThorPanelPresentation = ({
  ThorPanelLayout panel,
  bool primary,
  ThorPanelState controls,
  ThorPresentedWindow? app,
  ThorPresentedWindow? dialog,
  Rect? keyboard,
  bool focused,
  bool fitWidth,
  ({Rect left, Rect right})? backEdges,
});

typedef ThorPresentation = ({
  List<ThorPanelPresentation> panels,
  bool locked,
  bool resizeApps,
  int? lastTouched,
});

/// Derives paint and routing from the same authoritative window and output
/// snapshots. Interaction regions are measured after painting, not here.
final thorPresentationProvider = Provider<ThorPresentation>((ref) {
  final panels = ref.watch(thorPanelLayoutsProvider);
  final thor = ref.watch(
    thorShellControllerProvider.select(
      (state) =>
          (panels: state.panels, lastTouched: state.lastTouchedMonitorId),
    ),
  );
  final shell = ref.watch(
    shellControllerProvider.select(
      (state) => (
        windows: state.openAppWindowsByObjectId,
        locked: state.locked,
        focused: state.foregroundObjectId,
      ),
    ),
  );
  final resizeApps = ref.watch(
    shellSettingsProvider.select((settings) => settings.osk.resizeApps),
  );
  final oskShape = ref.watch(thorOskShapeProvider);
  final dialog = shell.locked ? null : ref.watch(thorSystemOverlayProvider);
  final dialogPanel = dialog == null
      ? null
      : thorSystemOverlayPanel(dialog, panels);
  // Subscribe before a dialog opens; App size is read asynchronously.
  final dialogScale = ref.watch(thorSystemOverlayAppsScaleProvider);
  final primary = panels.firstOrNull?.monitorId;

  ThorPanelPresentation place(ThorPanelLayout panel) {
    final controls =
        thor.panels[panel.monitorId] ??
        ThorPanelState(monitorId: panel.monitorId);
    final window = shell.windows[controls.foregroundObjectId];
    final app =
        window != null &&
            window.isUserApp &&
            !window.minimized &&
            !thorSystemDialogWindow(window) &&
            window.monitorId == panel.monitorId
        ? window
        : null;
    final fitWidth = resizeApps && (app?.keyboardInset ?? false);
    final hasDialog = dialogPanel?.monitorId == panel.monitorId;
    final keyboard = panel.role == ThorPanelRole.bottom && controls.oskVisible
        ? thorOskLocalRect(
            panel.rect.size,
            shortcuts: controls.oskShortcuts,
            shape: oskShape,
          )
        : null;
    final appInteractive =
        app != null && !shell.locked && !controls.modalOpen && !hasDialog;
    return (
      panel: panel,
      primary: panel.monitorId == primary,
      controls: controls,
      app: app == null
          ? null
          : (
              window: app,
              frame: fitWindowFrame(
                windowRenderSize(app),
                panel.rect.size,
                fitWidth: fitWidth,
              ),
            ),
      dialog: dialog != null && hasDialog
          ? (
              window: dialog,
              frame: thorSystemOverlayLocalRect(
                panel,
                dialog,
                appsScale: dialogScale,
                keyboardTop: keyboard?.top,
              ),
            )
          : null,
      keyboard: keyboard,
      focused: app != null && app.objectId == shell.focused,
      fitWidth: fitWidth,
      backEdges: appInteractive
          ? thorBackGestureRects(panel, keyboard: keyboard)
          : null,
    );
  }

  return (
    panels: List.unmodifiable(panels.map(place)),
    locked: shell.locked,
    resizeApps: resizeApps,
    lastTouched: thor.lastTouched,
  );
});
