import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/dashboard.dart';
import 'package:denial_flutter_sdk/plugin_settings.dart';
import 'package:denial_flutter_sdk/services.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/surface_hosting.dart';
import 'package:denial_flutter_sdk/surfaces.dart';

import '../core/shell_plugin_services.dart';
import 'thor_model.dart';

void _noop() {}

/// Plugin option shown in Denial Settings' Thor shell page.
const thorNotificationBannersOption = SwitchOption(
  'denial_thor.notificationBanners',
  initial: true,
);

/// Denial Settings page contributed by the Thor shell plugin.
class ThorShellSettingsPage implements ShellSettingsPage {
  const ThorShellSettingsPage();

  @override
  String get id => 'denial_thor.settings';

  @override
  String title(BuildContext context) => 'Thor shell';

  @override
  List<SettingsRow> rows(BuildContext context) => const <SettingsRow>[
    SettingsRow(
      thorNotificationBannersOption,
      label: 'Notification banners',
      description: 'Show heads-up notification banners on the top screen',
    ),
  ];
}

/// Compile-time plugin contributions available to the Thor composition.
///
/// Mirrors the SDK extension points without requiring a ProviderScope wrapper:
/// the shell root installs one registry and every panel surface reads it.
@immutable
final class ThorPluginRegistry extends InheritedWidget {
  const ThorPluginRegistry({
    super.key,
    this.surfaces = const <ShellSurface>[],
    this.quickTiles = const <ShellQuickTile>[],
    this.settingsPages = const <ShellSettingsPage>[],
    required super.child,
  });

  final List<ShellSurface> surfaces;
  final List<ShellQuickTile> quickTiles;
  final List<ShellSettingsPage> settingsPages;

  static ThorPluginRegistry? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThorPluginRegistry>();

  @override
  bool updateShouldNotify(covariant ThorPluginRegistry oldWidget) =>
      oldWidget.surfaces != surfaces ||
      oldWidget.quickTiles != quickTiles ||
      oldWidget.settingsPages != settingsPages;
}

/// Mounts plugin [ShellSurface] contributions inside one Thor panel's local
/// coordinate space, honoring the SDK layer split.
class ThorPanelSurfaceLayer extends ConsumerWidget {
  const ThorPanelSurfaceLayer({
    super.key,
    required this.panel,
    required this.layer,
  });

  final ThorPanelLayout panel;
  final ShellSurfaceLayer layer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final registry = ThorPluginRegistry.maybeOf(context);
    final surfaces = registry?.surfaces ?? const <ShellSurface>[];
    if (surfaces.isEmpty) return const SizedBox.shrink();
    final settings = ref.watch(shellSettingsProvider);
    final locked = ref.watch(
      shellControllerProvider.select((state) => state.locked),
    );
    final foreground = ref.watch(
      thorShellControllerProvider.select(
        (state) => state.panelFor(panel.monitorId).foregroundObjectId != null,
      ),
    );
    final width = panel.rect.width;
    final height = panel.rect.height;
    final output = DisplayOutput(
      monitorId: panel.output.monitorId,
      name: panel.output.name,
      logicalRect: Rect.fromLTWH(0, 0, width, height),
      pixelSize: panel.output.pixelSize,
      scale: panel.output.scale,
      refreshRate: panel.output.refreshRate,
      activeWorkspace: panel.output.activeWorkspace,
      inputOnly: panel.output.inputOnly,
    );
    final topInset = thorPanelTopInset(panel);
    final workArea = Rect.fromLTWH(
      0,
      topInset,
      width,
      (height - topInset).clamp(0.0, height),
    );
    final environment = ShellSurfaceEnvironment(
      output: output,
      workArea: workArea,
      isMainOutput: panel.role == ThorPanelRole.top,
      workspaceId: panel.output.activeWorkspace,
      fullscreen: foreground,
      overview: false,
      desktopVisible: !foreground,
      wallpaperSelectorVisible: false,
      locked: locked,
      settings: settings,
      defaultOutputSelected: true,
    );
    final entries = resolveShellSurfaces(surfaces, <ShellSurfaceEnvironment>[
      environment,
    ]);
    if (!entries.any((entry) => entry.surface.layer == layer)) {
      return const SizedBox.shrink();
    }
    final services = DesktopShellServices(
      ref: ref,
      onOpenPowerSettings: _noop,
      onToggleLauncher: _noop,
      onOpenDashboard: _noop,
      onToggleDashboard: _noop,
    );
    return ShellServicesScope(
      services: services,
      child: ShellSurfacePlane(
        entries: entries,
        layer: layer,
        services: services,
      ),
    );
  }
}
