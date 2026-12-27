import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/platform.dart' show DenialSettingsDocument;
import 'package:denial_flutter_sdk/rendering.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/theme.dart';

import 'thor_model.dart';

/// Denial's own dialog: a mobile layer-shell overlay named `dev.denial.*`,
/// or the pinned dialog window the desktop layout produces.
DenialWindow? thorSystemOverlayIn(
  Iterable<DenialWindow> layerSurfaces,
  Iterable<DenialWindow> appWindows,
) {
  for (final surface in layerSurfaces.toList().reversed) {
    if (surface.contentKind == DenialWindowContentKind.layerShellOverlay &&
        surface.appId.startsWith('dev.denial.') &&
        surface.geometry != null &&
        surface.surfaceLayers.isNotEmpty) {
      return surface;
    }
  }
  for (final window in appWindows.toList().reversed) {
    if (thorSystemDialogWindow(window) &&
        window.geometry != null &&
        window.surfaceLayers.isNotEmpty) {
      return window;
    }
  }
  return null;
}

final thorSystemOverlayProvider = Provider<DenialWindow?>((ref) {
  final overlay = ref.watch(
    shellControllerProvider.select(
      (state) => (layers: state.layerSurfaces, windows: state.openAppWindows),
    ),
  );
  return thorSystemOverlayIn(overlay.layers, overlay.windows);
});

/// The user's native App size (`apps.scale`). Pinned desktop dialogs follow
/// it like other desktop windows; the Thor popup deliberately presents them
/// at the shell's 520-wide dialog size instead, dividing by this scale.
typedef ThorAppsScale = ({double value, bool loaded});

final thorAppsScaleProvider =
    NotifierProvider<ThorAppsScaleController, ThorAppsScale>(
      ThorAppsScaleController.new,
    );

class ThorAppsScaleController extends Notifier<ThorAppsScale> {
  static const double _minimum = 1.0;
  static const double _maximum = 3.0;

  int _revision = 0;
  int _generation = 0;

  @override
  ThorAppsScale build() {
    final transport = DenialSettingsDocumentTransport(
      ref.watch(denialBridgeProvider),
    );
    final generation = ++_generation;
    _revision = 0;
    final subscription = transport.settingsDocumentUpdates.listen(
      (document) => _accept(document, generation),
      onError: (Object _) {},
    );
    ref.onDispose(subscription.cancel);
    scheduleMicrotask(() async {
      try {
        _accept(await transport.read(), generation);
      } on Object {
        // Keep the default until a document arrives. Native validates the
        // document, so an absent or unusable scale simply means 1.0.
      }
    });
    return (value: 1.0, loaded: false);
  }

  void _accept(DenialSettingsDocument document, int generation) {
    if (!ref.mounted ||
        generation != _generation ||
        document.revision < _revision) {
      return;
    }
    _revision = document.revision;
    try {
      final decoded = jsonDecode(document.json);
      final apps = decoded is Map<String, Object?> ? decoded['apps'] : null;
      final scale = apps is Map<String, Object?> ? apps['scale'] : null;
      state = (
        value:
            scale is num &&
                scale.isFinite &&
                scale >= _minimum &&
                scale <= _maximum
            ? scale.toDouble()
            : 1.0,
        loaded: true,
      );
    } on Object {
      state = (value: 1.0, loaded: true);
    }
  }
}

/// The effective scale of the current dialog, captured when it opens. Native
/// sets a Wayland client's scale at connect time; changing `apps.scale` later
/// must not shrink or stretch an already-open dialog.
final thorSystemOverlayAppsScaleProvider =
    NotifierProvider<ThorSystemOverlayAppsScaleController, double>(
      ThorSystemOverlayAppsScaleController.new,
    );

class ThorSystemOverlayAppsScaleController extends Notifier<double> {
  int? _objectId;
  double? _frozen;

  @override
  double build() {
    final overlay = ref.watch(thorSystemOverlayProvider);
    final apps = ref.watch(thorAppsScaleProvider);
    if (overlay == null) {
      _objectId = null;
      _frozen = null;
      return 1.0;
    }
    if (_objectId != overlay.objectId) {
      _objectId = overlay.objectId;
      _frozen = null;
    }
    if (overlay.isLayerShell) return 1.0;
    if (_frozen == null && apps.loaded) {
      _frozen = apps.value;
    }
    return _frozen ?? apps.value;
  }
}

/// The panel that shows [overlay]. A pinned desktop dialog always shows on
/// the top panel so the bottom panel's OSK can never cover it. A layer
/// surface keeps its output's monitor id; when that output is no longer
/// among the panels, the top panel shows it.
ThorPanelLayout? thorSystemOverlayPanel(
  DenialWindow overlay,
  List<ThorPanelLayout> panels,
) {
  if (!overlay.isLayerShell) {
    for (final panel in panels) {
      if (panel.role == ThorPanelRole.top) return panel;
    }
  }
  for (final panel in panels) {
    if (panel.monitorId == overlay.monitorId) return panel;
  }
  for (final panel in panels) {
    if (panel.role == ThorPanelRole.top) return panel;
  }
  return panels.firstOrNull;
}

/// The overlay's popup rect in its panel's local coordinates.
///
/// It uses the window menu's 14-pixel margin and never scales a desktop
/// dialog up; the layer-surface fallback keeps its aspect when scaled down.
/// A pinned desktop dialog follows the user's App size natively, so its
/// geometry is divided by [appsScale] to restore the 520-wide dialog size.
Rect thorSystemOverlayLocalRect(
  ThorPanelLayout panel,
  DenialWindow overlay, {
  required double appsScale,
  double? keyboardTop,
}) {
  const margin = 14.0;
  final panelSize = panel.rect.size;
  final topInset = thorPanelTopInset(panel);
  final bottom = keyboardTop ?? panelSize.height;
  final geometry = overlay.geometry?.size ?? panelSize;
  final appsScaleFactor =
      !overlay.isLayerShell &&
          appsScale.isFinite &&
          appsScale >= 1.0 &&
          appsScale <= 3.0
      ? appsScale
      : 1.0;
  final surface = geometry / appsScaleFactor;
  final maxWidth = math.max(0.0, panelSize.width - margin * 2);
  final maxHeight = math.max(0.0, bottom - topInset - margin * 2);
  final widthScale = surface.width.isFinite && surface.width > 0
      ? maxWidth / surface.width
      : 1.0;
  final heightScale = surface.height.isFinite && surface.height > 0
      ? maxHeight / surface.height
      : 1.0;
  final scale = math.min(1.0, math.min(widthScale, heightScale));
  final width = surface.width.isFinite && surface.width > 0
      ? surface.width * scale
      : maxWidth;
  final height = surface.height.isFinite && surface.height > 0
      ? surface.height * scale
      : maxHeight;
  return Rect.fromLTWH(
    math.max(margin, panelSize.width - margin - width),
    math.max(topInset + margin, bottom - margin - height),
    width,
    height,
  );
}

({Color color, double alpha}) _gpuiDialogFill({
  required ShellAppearanceSettings appearance,
  required bool light,
  required bool layer,
}) {
  final glass = appearance.glass;
  final windowAlpha = switch (appearance.transparencyMode) {
    ShellTransparencyMode.off => 1.0,
    ShellTransparencyMode.glass || ShellTransparencyMode.blur =>
      glass.windowOpacity.clamp(3 / 255, 1.0).toDouble(),
  };
  final panelAlpha = switch (appearance.transparencyMode) {
    ShellTransparencyMode.off => 1.0,
    ShellTransparencyMode.glass =>
      glass.appPanelOpacity.clamp(0.0, 1.0).toDouble(),
    ShellTransparencyMode.blur =>
      appearance.panelOpacity.clamp(0.05, 1.0).toDouble(),
  };
  // The dialogue's Look palette in denial-apps.
  const darkForeground = Color(0xFFF2F1EF);
  const darkRaised = Color(0xFF2C2B29);
  const darkCanvas = Color(0xFF22211F);
  const lightRaised = Color(0xFFFFFFFF);
  const lightCanvas = Color(0xFFF7F6F3);
  if (layer) {
    if (windowAlpha >= 1.0) {
      return (color: light ? lightRaised : darkRaised, alpha: 1.0);
    }
    if (!light) return (color: darkForeground, alpha: 0.06);
    final floor = 1.0 - (1.0 - 0.86) / (1.0 - windowAlpha);
    return (
      color: lightRaised,
      alpha: math.max(panelAlpha, floor).clamp(0.0, 1.0).toDouble(),
    );
  }
  if (windowAlpha >= 1.0) {
    return (color: light ? lightCanvas : darkCanvas, alpha: 1.0);
  }
  final floor = light ? 0.0 : 0.77;
  return (
    color: light ? lightRaised : const Color(0xFF000000),
    alpha: math.max(windowAlpha, floor).clamp(0.0, 1.0).toDouble(),
  );
}

/// Chooses the shell backing colour so the client's translucent fill lands
/// on the window menu's panel background colour.
Color _shellBackingFor(Color target, Color overlay, double alpha) {
  if (!alpha.isFinite || alpha <= 0.0 || alpha >= 1.0) return target;
  int channel(double t, double o) =>
      ((t * 255.0 - o * 255.0 * alpha) / (1.0 - alpha)).round().clamp(0, 255);

  return Color.fromARGB(
    255,
    channel(target.r, overlay.r),
    channel(target.g, overlay.g),
    channel(target.b, overlay.b),
  );
}

/// Draws one panel's modal system overlay: a dimmed barrier owned by Flutter
/// and the dialog itself, whose touches and keyboard go through the native
/// input layout.
class ThorSystemOverlayLayer extends ConsumerStatefulWidget {
  const ThorSystemOverlayLayer({
    super.key,
    required this.panel,
    required this.overlay,
    required this.frame,
  });

  final ThorPanelLayout panel;
  final DenialWindow overlay;
  final Rect frame;

  @override
  ConsumerState<ThorSystemOverlayLayer> createState() =>
      _ThorSystemOverlayLayerState();
}

class _ThorSystemOverlayLayerState
    extends ConsumerState<ThorSystemOverlayLayer> {
  static const Color _dim = Color(0x66000000);

  @override
  Widget build(BuildContext context) {
    final panel = widget.panel;
    final overlay = widget.overlay;
    final theme = context.shellTheme;
    final colors = theme.colors;
    final settings = ref.watch(shellSettingsProvider);
    final appearance = settings.appearance;
    final light = appearance.transparencyMode == ShellTransparencyMode.glass
        ? appearance.glass.appearance == ShellGlassAppearance.light
        : appearance.colorSchemePreference.effectiveBrightness ==
              Brightness.light;
    final fill = _gpuiDialogFill(
      appearance: appearance,
      light: light,
      layer: overlay.isLayerShell,
    );
    final backing = _shellBackingFor(
      colors.panelBackground,
      fill.color,
      fill.alpha,
    );
    final radius = theme.borderRadius(18);
    final barrier = ColoredBox(color: _dim);
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // A stray tap must not throw away a half-typed password.
            onTap: overlay.appId == 'dev.denial.Polkit'
                ? null
                : () => ref.read(denialBridgeProvider).navigateBack(overlay),
            child: barrier,
          ),
        ),
        Positioned.fromRect(
          rect: widget.frame,
          child: Container(
            decoration: BoxDecoration(
              color: backing,
              borderRadius: radius,
              boxShadow: const <BoxShadow>[
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: colors.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: WindowSurfaceTree(
                  window: overlay,
                  includePopups: true,
                  presentationScale: panel.output.scale,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
