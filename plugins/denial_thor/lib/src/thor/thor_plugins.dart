import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/dashboard.dart';
import 'package:denial_flutter_sdk/plugin_settings.dart';
import 'package:denial_flutter_sdk/services.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/surface_hosting.dart';
import 'package:denial_flutter_sdk/surfaces.dart';

import '../core/shell_plugin_services.dart';
import 'thor_led.dart';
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
  List<SettingsEntry> rows(BuildContext context) {
    final helperReady = File('/usr/bin/denial-thor-led').existsSync();
    final sidesAvailable =
        File('/sys/class/leds/left-side').existsSync() ||
        File('/sys/class/leds/right-side').existsSync();
    return <SettingsEntry>[
      const SettingsRow(
        thorNotificationBannersOption,
        label: 'Notification banners',
        description: 'Show heads-up notification banners on the top screen',
      ),
      SettingsSubpage(
        'denial_thor.led',
        label: 'Stick LEDs',
        description: helperReady
            ? 'Pocknix LED settings shared with Pocknix Control and Game Mode'
            : 'Needs the Thor helper: run tools/denial-pc '
                  'install-thor-helper once on this device',
        on: thorLedEnabledOption,
        rows: <SettingsRow>[
          const SettingsRow(
            thorLedLinkedOption,
            label: 'Link left & right',
            description: 'Use the left stick colour for both sticks',
          ),
          if (sidesAvailable)
            const SettingsRow(
              thorLedSidesOption,
              label: 'Side lights',
              description: 'Match the side lighting to the sticks',
            ),
          SettingsRow(thorLedLeftHueOption, label: 'Left hue'),
          SettingsRow(thorLedLeftSaturationOption, label: 'Left saturation'),
          SettingsRow(thorLedLeftBrightnessOption, label: 'Left brightness'),
          SettingsRow(
            thorLedRightHueOption,
            label: 'Right hue',
            description: 'Used when Link left & right is off',
          ),
          SettingsRow(thorLedRightSaturationOption, label: 'Right saturation'),
          SettingsRow(thorLedRightBrightnessOption, label: 'Right brightness'),
        ],
      ),
    ];
  }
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
    required this.primary,
    required this.foreground,
    required this.locked,
  });

  final ThorPanelLayout panel;
  final ShellSurfaceLayer layer;
  final bool primary;
  final bool foreground;
  final bool locked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final registry = ThorPluginRegistry.maybeOf(context);
    final surfaces = registry?.surfaces ?? const <ShellSurface>[];
    if (surfaces.isEmpty) return const SizedBox.shrink();
    final settings = ref.watch(shellSettingsProvider);
    final rect = panel.rect;
    final topInset = thorPanelTopInset(panel).clamp(0.0, rect.height);
    final environment = ShellSurfaceEnvironment(
      output: panel.output,
      workArea: Rect.fromLTRB(
        rect.left,
        rect.top + topInset,
        rect.right,
        rect.bottom,
      ),
      isMainOutput: primary,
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
        origin: rect.topLeft,
      ),
    );
  }
}
