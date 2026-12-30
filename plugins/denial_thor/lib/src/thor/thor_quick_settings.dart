import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import 'package:denial_flutter_sdk/dashboard.dart';
import 'package:denial_flutter_sdk/localization.dart';
import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/system_services.dart';
import 'package:denial_flutter_sdk/theme.dart';

import '../state/quick_settings.dart';
import '../widgets/shade/quick_settings_tiles.dart';
import 'thor_device_control.dart';
import 'thor_focus.dart';
import 'thor_model.dart';
import 'thor_plugins.dart';

enum _BrightnessMode { both, bottom, top }

/// Quick settings sheet pinned over the bottom panel.
///
/// It overlays the bottom app (or home) instead of hiding it, closes the OSK
/// before opening, and captures the bottom panel while visible. Controls use
/// the mobile shell's QuickTile surfaces where possible; every control is a
/// Thor focus target so the pad and touch drive the same actions.
class ThorQuickSettingsOverlay extends ConsumerStatefulWidget {
  const ThorQuickSettingsOverlay({super.key, required this.panel});

  final ThorPanelLayout panel;

  @override
  ConsumerState<ThorQuickSettingsOverlay> createState() =>
      _ThorQuickSettingsOverlayState();
}

class _ThorQuickSettingsOverlayState
    extends ConsumerState<ThorQuickSettingsOverlay> {
  static const Duration _gamemodeConfirmWindow = Duration(seconds: 4);

  bool _gamemodeArmed = false;
  Timer? _gamemodeConfirmTimer;

  @override
  void initState() {
    super.initState();
    scheduleMicrotask(() {
      if (mounted) {
        unawaited(ref.read(thorDeviceControlProvider.notifier).refresh());
      }
    });
  }

  @override
  void dispose() {
    _gamemodeConfirmTimer?.cancel();
    _gamemodeConfirmTimer = null;
    super.dispose();
  }

  void _activateGamemode() {
    if (_gamemodeArmed) {
      _gamemodeConfirmTimer?.cancel();
      _gamemodeConfirmTimer = null;
      setState(() => _gamemodeArmed = false);
      unawaited(
        Process.start(
          '/usr/bin/steamos-session-select',
          const <String>['gamescope'],
          mode: ProcessStartMode.detached,
        ).then((_) {}).catchError((Object _) {}),
      );
      return;
    }
    setState(() => _gamemodeArmed = true);
    _gamemodeConfirmTimer?.cancel();
    _gamemodeConfirmTimer = Timer(_gamemodeConfirmWindow, () {
      _gamemodeConfirmTimer = null;
      if (mounted) setState(() => _gamemodeArmed = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final panel = widget.panel;
    final theme = context.shellTheme;
    final colors = theme.colors;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final group = thorQuickSettingsGroup(panel.monitorId);
    final pluginTiles =
        ThorPluginRegistry.maybeOf(context)?.quickTiles ??
        const <ShellQuickTile>[];
    final availableHeight =
        MediaQuery.sizeOf(context).height - thorPanelTopInset(panel);
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: controller.closeQuickSettings,
            child: const ColoredBox(color: Color(0x8A050608)),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: Container(
                width: double.infinity,
                constraints: BoxConstraints(
                  maxHeight: math.max(220, availableHeight - 16),
                ),
                decoration: BoxDecoration(
                  color: colors.panelBackground.withValues(alpha: 0.98),
                  borderRadius: theme.borderRadius(24),
                  border: Border.all(color: colors.hairline),
                  boxShadow: const <BoxShadow>[
                    BoxShadow(
                      color: Color(0x77000000),
                      blurRadius: 26,
                      offset: Offset(0, 10),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _WifiTile(panel: panel, group: group),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _BluetoothTile(panel: panel, group: group),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _PerformanceTile(panel: panel, group: group),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _FanTile(panel: panel, group: group),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _LedTile(panel: panel, group: group),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _BrightnessRow(panel: panel, group: group),
                      const SizedBox(height: 8),
                      _VolumeRow(panel: panel, group: group),
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _SettingsAction(panel: panel, group: group),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _PowerAction(panel: panel, group: group),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _NotificationsAction(
                              panel: panel,
                              group: group,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _StayAwakeTile(panel: panel, group: group),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _GamemodeTile(
                              panel: panel,
                              group: group,
                              armed: _gamemodeArmed,
                              onActivate: _activateGamemode,
                            ),
                          ),
                        ],
                      ),
                      if (_gamemodeArmed) ...<Widget>[
                        const SizedBox(height: 6),
                        Text(
                          'Tap Game Mode again to confirm',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: colors.textPrimary,
                          ),
                        ),
                      ],
                      if (pluginTiles.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 8),
                        for (final tile in pluginTiles)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: _PluginQuickTile(
                              panel: panel,
                              group: group,
                              tile: tile,
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A mobile-shell QuickTile wrapped in Thor's semantic controller focus.
class _QuickFocusTile extends StatelessWidget {
  const _QuickFocusTile({
    required this.panel,
    required this.group,
    required this.suffix,
    required this.label,
    required this.icon,
    required this.title,
    required this.active,
    required this.onActivate,
    this.subtitle,
    this.enabled = true,
    this.busy = false,
    this.wide = true,
    this.height = 64,
    this.iconWidget,
  });

  final ThorPanelLayout panel;
  final String group;
  final String suffix;
  final String label;
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool active;
  final bool enabled;
  final bool busy;
  final bool wide;
  final double height;
  final Widget? iconWidget;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    final activate = enabled && !busy ? onActivate : () {};
    return ThorFocusable(
      id: 'quick.${panel.monitorId}.$suffix',
      monitorId: panel.monitorId,
      group: group,
      label: label,
      borderRadius: 18,
      onActivate: activate,
      child: Opacity(
        opacity: enabled ? 1 : 0.55,
        // QuickTile is reused for its mobile-shell surface and pour
        // animation only; ThorFocusable owns the single tap/activate path.
        child: IgnorePointer(
          child: SizedBox(
            height: height,
            child: QuickTile(
              icon: icon,
              title: title,
              subtitle: subtitle,
              active: active,
              enabled: enabled,
              busy: busy,
              wide: wide,
              onTap: activate,
              semanticLabel: label,
              iconWidget: iconWidget,
            ),
          ),
        ),
      ),
    );
  }
}

class _WifiTile extends ConsumerWidget {
  const _WifiTile({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(networkConnectivityProvider);
    final snapshot = state.snapshot;
    final enabled =
        !state.initializing &&
        snapshot.serviceAvailable &&
        snapshot.wifiDeviceAvailable &&
        snapshot.wirelessHardwareEnabled &&
        snapshot.radioPermission != NetworkPermission.denied &&
        !state.radioChanging;
    final active = snapshot.wirelessEnabled && snapshot.wifiDeviceAvailable;
    final subtitle = switch ((state.initializing, snapshot)) {
      (true, _) => 'Loading…',
      (_, final NetworkSnapshot s) when !s.serviceAvailable => 'Unavailable',
      (_, final NetworkSnapshot s) when !s.wifiDeviceAvailable => 'No adapter',
      (_, final NetworkSnapshot s) when !s.wirelessHardwareEnabled =>
        'Hardware disabled',
      (_, final NetworkSnapshot s) when !s.wirelessEnabled => 'Off',
      (_, final NetworkSnapshot s) => switch (s.status) {
        NetworkConnectivityStatus.connecting => 'Connecting…',
        NetworkConnectivityStatus.online =>
          s.connectedNetwork?.ssid ?? 'Connected',
        NetworkConnectivityStatus.captivePortal =>
          s.connectedNetwork?.ssid ?? 'Sign-in required',
        NetworkConnectivityStatus.limited =>
          s.connectedNetwork?.ssid ?? 'Limited connection',
        NetworkConnectivityStatus.local =>
          s.connectedNetwork?.ssid ?? 'Local only',
        NetworkConnectivityStatus.disconnected => 'Not connected',
        NetworkConnectivityStatus.disabled => 'Off',
        NetworkConnectivityStatus.unavailable => 'Unavailable',
      },
    };
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'wifi',
      icon: active ? Icons.wifi_rounded : Icons.wifi_off_rounded,
      title: 'Wi-Fi',
      subtitle: subtitle,
      label: 'Wi-Fi, $subtitle',
      active: active,
      enabled: enabled,
      busy: state.radioChanging,
      onActivate: () {
        unawaited(
          ref.read(networkConnectivityProvider.notifier).toggleWireless(),
        );
      },
    );
  }
}

class _BluetoothTile extends ConsumerWidget {
  const _BluetoothTile({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(bluetoothProvider);
    final enabled =
        !state.initializing &&
        state.serviceAvailable &&
        state.available &&
        !state.powerChanging;
    final active = state.powered && state.available;
    var connectedCount = 0;
    String? connectedName;
    for (final device in state.devices) {
      if (device.connected) {
        connectedCount += 1;
        connectedName ??= device.name;
      }
    }
    final subtitle = state.initializing
        ? 'Loading…'
        : !state.serviceAvailable
        ? 'Unavailable'
        : !state.available
        ? 'No adapter'
        : !state.powered
        ? 'Off'
        : connectedCount > 0
        ? (connectedCount == 1
              ? (connectedName ?? 'Connected')
              : '$connectedCount connected')
        : state.discovering
        ? 'Scanning…'
        : 'On';
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'bluetooth',
      icon: active ? Icons.bluetooth_rounded : Icons.bluetooth_disabled_rounded,
      title: 'Bluetooth',
      subtitle: subtitle,
      label: 'Bluetooth, $subtitle',
      active: active,
      enabled: enabled,
      busy: state.powerChanging,
      onActivate: () {
        unawaited(ref.read(bluetoothProvider.notifier).togglePower());
      },
    );
  }
}

class _PerformanceTile extends ConsumerWidget {
  const _PerformanceTile({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(thorDeviceControlProvider);
    final profile = state.performanceProfile;
    final label = profile ?? 'Unavailable';
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'performance',
      icon: switch (profile?.toLowerCase()) {
        'powersave' || 'power-save' => Icons.energy_savings_leaf_rounded,
        'balanced' => Icons.equalizer_rounded,
        _ => Icons.speed_rounded,
      },
      title: 'Performance',
      subtitle: label,
      label: 'Performance profile, $label',
      active: profile == 'Performance',
      enabled:
          state.performanceAvailable &&
          !state.performanceBusy &&
          state.performanceProfiles.isNotEmpty,
      busy: state.performanceBusy,
      onActivate: () {
        unawaited(
          ref
              .read(thorDeviceControlProvider.notifier)
              .cyclePerformanceProfile(),
        );
      },
    );
  }
}

class _FanTile extends ConsumerWidget {
  const _FanTile({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  static String _label(String? mode) => switch (mode) {
    'quiet' => 'Quiet',
    'moderate' => 'Moderate',
    'performance' => 'Performance',
    _ => 'Unavailable',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(thorDeviceControlProvider);
    final mode = state.fanMode;
    final label = _label(mode);
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'fan',
      icon: Icons.ac_unit_rounded,
      title: 'Fan',
      subtitle: label,
      label: 'Fan profile, $label',
      active: mode != null && mode != 'quiet',
      enabled: state.fanAvailable && !state.fanBusy && mode != null,
      busy: state.fanBusy,
      onActivate: () {
        unawaited(ref.read(thorDeviceControlProvider.notifier).cycleFanMode());
      },
    );
  }
}

class _LedTile extends ConsumerWidget {
  const _LedTile({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(thorDeviceControlProvider);
    final subtitle = !state.ledAvailable
        ? 'Unavailable'
        : !state.ledHelperAvailable
        ? 'Setup needed'
        : state.led.enabled
        ? 'On'
        : 'Off';
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'led',
      icon: state.led.enabled
          ? Icons.lightbulb_rounded
          : Icons.lightbulb_outline_rounded,
      title: 'LEDs',
      subtitle: subtitle,
      label: 'Stick LEDs, $subtitle',
      active: state.led.enabled,
      enabled: state.ledReady && !state.ledBusy,
      busy: state.ledBusy,
      onActivate: () {
        unawaited(ref.read(thorDeviceControlProvider.notifier).toggleLed());
      },
    );
  }
}

class _SettingsAction extends ConsumerWidget {
  const _SettingsAction({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'settings',
      icon: Icons.settings_rounded,
      title: 'Settings',
      label: 'Settings',
      active: false,
      wide: false,
      height: 54,
      onActivate: () {
        // The gear opens Thor's own shell settings (launch defaults,
        // controller unlock, top screen home and a shortcut into Denial
        // Settings) instead of jumping straight into the Settings app.
        ref.read(thorShellControllerProvider.notifier).toggleSettings();
      },
    );
  }
}

class _PowerAction extends ConsumerWidget {
  const _PowerAction({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'power',
      icon: Icons.power_settings_new_rounded,
      title: 'Power',
      label: 'Power options',
      active: false,
      wide: false,
      height: 54,
      onActivate: () {
        ref.read(thorShellControllerProvider.notifier).openPowerMenu();
      },
    );
  }
}

class _NotificationsAction extends ConsumerWidget {
  const _NotificationsAction({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(desktopNotificationsProvider);
    final unread = state.unreadCount;
    final label = state.doNotDisturb
        ? 'Notifications, do not disturb on'
        : unread > 0
        ? 'Notifications, $unread unread'
        : 'Notifications';
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'notifications',
      icon: unread > 0 || state.doNotDisturb
          ? Icons.notifications_active_rounded
          : Icons.notifications_none_rounded,
      title: 'Notifications',
      label: label,
      active: unread > 0,
      wide: false,
      height: 54,
      onActivate: () {
        ref.read(thorShellControllerProvider.notifier).openNotifications();
      },
    );
  }
}

class _StayAwakeTile extends ConsumerWidget {
  const _StayAwakeTile({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final awake = ref.watch(stayAwakeProvider);
    final locked = ref.watch(
      shellControllerProvider.select((state) => state.locked),
    );
    final l10n = context.l10n;
    final off = awake ? l10n.quickSettingsStayAwakeOn : l10n.commonOff;
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'stay_awake',
      icon: awake ? Icons.coffee_rounded : Icons.coffee_outlined,
      title: l10n.quickSettingsStayAwake,
      label: '${l10n.quickSettingsStayAwake}, $off',
      active: awake,
      enabled: !locked,
      wide: false,
      height: 54,
      onActivate: () => ref.read(stayAwakeProvider.notifier).toggle(),
    );
  }
}

/// Monochrome Steam mark (from Steam's controller button knockout asset) so
/// the tile matches the other inset glyph icons.
const String _steamGlyphSvg = '''
<svg width="32" height="32" viewBox="0 0 32 32" fill="none" xmlns="http://www.w3.org/2000/svg">
<path d="M15.9762 1.5C8.35937 1.5 2.12224 7.3976 1.52777 14.8949L9.29716 18.1231C9.95521 17.6697 10.75 17.4079 11.6083 17.4079C11.6846 17.4079 11.7609 17.4111 11.8372 17.4143L15.2927 12.3788C15.2927 12.3564 15.2927 12.3309 15.2927 12.3085C15.2927 9.28151 17.7469 6.81646 20.7605 6.81646C23.7742 6.81646 26.2283 9.28151 26.2283 12.3085C26.2283 15.3356 23.7742 17.8006 20.7605 17.8006C20.7192 17.8006 20.6779 17.8006 20.6365 17.7974L15.706 21.3322C15.7091 21.396 15.7091 21.4631 15.7091 21.5269C15.7091 23.8004 13.8685 25.6492 11.6051 25.6492C9.61824 25.6492 7.95882 24.2251 7.58052 22.338L2.02687 20.0294C3.74669 26.1409 9.33849 30.624 15.9762 30.624C23.984 30.624 30.4723 24.1037 30.4723 16.0636C30.4723 8.02025 23.9808 1.5 15.9762 1.5Z" fill="white"/>
<path d="M10.6133 23.5963L8.8331 22.8587C9.14782 23.5197 9.6946 24.0721 10.4194 24.3754C11.9866 25.03 13.7923 24.2828 14.4472 22.7086C14.7619 21.9455 14.7651 21.1057 14.4503 20.3426C14.1388 19.5794 13.5475 18.9823 12.7877 18.6662C12.0343 18.3501 11.2269 18.3629 10.518 18.6311L12.3586 19.3942C13.5157 19.8796 14.0625 21.2111 13.5793 22.3734C13.0961 23.5293 11.7705 24.0785 10.6133 23.5963Z" fill="white"/>
<path d="M24.4034 12.3087C24.4034 10.2907 22.7695 8.64941 20.7603 8.64941C18.7512 8.64941 17.1172 10.2907 17.1172 12.3087C17.1172 14.3267 18.7512 15.9679 20.7603 15.9679C22.7695 15.9679 24.4034 14.3267 24.4034 12.3087ZM18.0296 12.3023C18.0296 10.7856 19.2567 9.55305 20.7667 9.55305C22.2799 9.55305 23.5038 10.7824 23.5038 12.3023C23.5038 13.8222 22.2799 15.0515 20.7667 15.0515C19.2535 15.0515 18.0296 13.8222 18.0296 12.3023Z" fill="white"/>
</svg>
''';

class _GamemodeTile extends StatelessWidget {
  const _GamemodeTile({
    required this.panel,
    required this.group,
    required this.armed,
    required this.onActivate,
  });

  final ThorPanelLayout panel;
  final String group;
  final bool armed;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'gamemode',
      icon: Icons.sports_esports_rounded,
      iconWidget: SvgPicture.string(
        _steamGlyphSvg,
        width: 30,
        height: 30,
        colorFilter: ColorFilter.mode(
          armed ? theme.accentPalette.onPrimary : context.shellColors.panelText,
          BlendMode.srcIn,
        ),
      ),
      title: 'Game Mode',
      label: armed
          ? 'Game Mode, tap again to confirm switch to Steam Game Mode'
          : 'Switch to Steam Game Mode',
      active: armed,
      wide: false,
      height: 54,
      onActivate: onActivate,
    );
  }
}

class _PluginQuickTile extends ConsumerWidget {
  const _PluginQuickTile({
    required this.panel,
    required this.group,
    required this.tile,
  });

  final ThorPanelLayout panel;
  final String group;
  final ShellQuickTile tile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = tile.watch(context, ref);
    if (state == null) return const SizedBox.shrink();
    return _QuickFocusTile(
      panel: panel,
      group: group,
      suffix: 'plugin.${tile.id}',
      icon: state.icon,
      title: state.title,
      subtitle: state.subtitle ?? 'Plugin',
      label: state.subtitle == null
          ? state.title
          : '${state.title}, ${state.subtitle}',
      active: state.active,
      enabled: state.enabled,
      busy: state.busy,
      height: 48,
      onActivate: () => tile.activate(ref),
    );
  }
}

class _BrightnessRow extends ConsumerStatefulWidget {
  const _BrightnessRow({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  ConsumerState<_BrightnessRow> createState() => _BrightnessRowState();
}

class _BrightnessRowState extends ConsumerState<_BrightnessRow> {
  // Reset to Both every time the overlay is mounted/opened.
  _BrightnessMode _mode = _BrightnessMode.both;

  void _cycle() {
    setState(() {
      _mode = switch (_mode) {
        _BrightnessMode.both => _BrightnessMode.bottom,
        _BrightnessMode.bottom => _BrightnessMode.top,
        _BrightnessMode.top => _BrightnessMode.both,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final panels = ref.watch(thorPanelLayoutsProvider);
    final bottom =
        panels
            .where((panel) => panel.role == ThorPanelRole.bottom)
            .firstOrNull ??
        widget.panel;
    final top = panels
        .where((panel) => panel.role == ThorPanelRole.top)
        .firstOrNull;
    final levels = ref.watch(
      displayBrightnessProvider.select((state) => state.levels),
    );
    final bottomLevel = levels[bottom.monitorId];
    final topLevel = top == null ? null : levels[top.monitorId];
    final value = switch (_mode) {
      _BrightnessMode.both => bottomLevel ?? topLevel,
      _BrightnessMode.bottom => bottomLevel,
      _BrightnessMode.top => topLevel,
    };
    final targets = switch (_mode) {
      _BrightnessMode.both => <DisplayOutput>[
        bottom.output,
        if (top != null) top.output,
      ],
      _BrightnessMode.bottom => <DisplayOutput>[bottom.output],
      _BrightnessMode.top => <DisplayOutput>[top?.output ?? bottom.output],
    };
    final controller = ref.read(displayBrightnessProvider.notifier);

    void apply(double next, {required bool commit}) {
      final clamped = next.clamp(0.0, 1.0).toDouble();
      for (final output in targets) {
        if (commit) {
          controller.commitLevel(output, clamped);
        } else {
          controller.setLevel(output, clamped);
        }
      }
    }

    final theme = context.shellTheme;
    final colors = theme.colors;
    final (modeIcon, modeLabel) = switch (_mode) {
      _BrightnessMode.both => (Icons.link_rounded, 'Both'),
      _BrightnessMode.bottom => (Icons.south_rounded, 'Bottom'),
      _BrightnessMode.top => (Icons.north_rounded, 'Top'),
    };
    final modeButton = ThorFocusable(
      id: 'quick.${widget.panel.monitorId}.brightness.mode',
      monitorId: widget.panel.monitorId,
      group: widget.group,
      label: 'Brightness screen target, $modeLabel',
      borderRadius: 14,
      onActivate: _cycle,
      child: Container(
        width: 62,
        height: 48,
        decoration: BoxDecoration(
          color: _mode == _BrightnessMode.both
              ? theme.accent.withValues(alpha: 0.24)
              : colors.surfaceContainerHigh.withValues(alpha: 0.9),
          borderRadius: theme.borderRadius(14),
          border: Border.all(
            color: _mode == _BrightnessMode.both
                ? theme.accent.withValues(alpha: 0.72)
                : colors.hairline,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(
              modeIcon,
              size: 18,
              color: _mode == _BrightnessMode.both
                  ? theme.accent
                  : colors.textPrimary,
            ),
            const SizedBox(height: 2),
            Text(
              modeLabel,
              maxLines: 1,
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );

    return _LevelRow(
      panel: widget.panel,
      group: widget.group,
      suffix: 'brightness',
      label: 'Brightness',
      value: value,
      leading: modeButton,
      showLabel: false,
      height: 64,
      sliderHeight: 48,
      trackHeight: 14,
      thumbSize: 22,
      onChanged: (next) => apply(next, commit: false),
      onCommit: (next) => apply(next, commit: true),
    );
  }
}

class _VolumeRow extends ConsumerWidget {
  const _VolumeRow({required this.panel, required this.group});

  final ThorPanelLayout panel;
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final volume = ref.watch(
      quickSettingsProvider.select((state) => state.volume),
    );
    final controller = ref.read(quickSettingsProvider.notifier);
    return _LevelRow(
      panel: panel,
      group: group,
      suffix: 'volume',
      label: 'Volume',
      icon: volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      value: volume,
      height: 50,
      sliderHeight: 36,
      trackHeight: 11,
      thumbSize: 18,
      onChangeStart: controller.beginVolumeInteraction,
      onChanged: controller.setDashboardVolume,
      onCommit: controller.commitDashboardVolume,
    );
  }
}

class _LevelRow extends StatelessWidget {
  const _LevelRow({
    required this.panel,
    required this.group,
    required this.suffix,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.onCommit,
    this.onChangeStart,
    this.icon,
    this.leading,
    this.showLabel = true,
    this.height = 48,
    this.sliderHeight = 36,
    this.trackHeight = 10,
    this.thumbSize = 18,
  });

  final ThorPanelLayout panel;
  final String group;
  final String suffix;
  final String label;
  final IconData? icon;
  final Widget? leading;
  final bool showLabel;
  final double height;
  final double sliderHeight;
  final double trackHeight;
  final double thumbSize;
  final double? value;
  final VoidCallback? onChangeStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onCommit;

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    final enabled = value != null;
    final current = value ?? 0;

    void apply(double next) {
      if (!enabled) return;
      final clamped = next.clamp(0.0, 1.0).toDouble();
      onChangeStart?.call();
      onChanged(clamped);
      onCommit(clamped);
    }

    Widget step({
      required String action,
      required String glyph,
      required double delta,
    }) {
      if (!enabled) return const SizedBox(width: 28, height: 28);
      return ThorFocusable(
        id: 'quick.${panel.monitorId}.$suffix.$action',
        monitorId: panel.monitorId,
        group: group,
        label: action == 'down' ? 'Decrease $label' : 'Increase $label',
        borderRadius: 9,
        onActivate: () => apply(current + delta),
        child: Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh.withValues(alpha: 0.92),
            borderRadius: theme.borderRadius(9),
            border: Border.all(color: colors.hairline),
          ),
          child: Text(
            glyph,
            style: TextStyle(
              fontSize: 15,
              height: 1,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
        ),
      );
    }

    return Container(
      height: height,
      padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
      decoration: BoxDecoration(
        color: theme.cardColor(colors.tileOff),
        borderRadius: theme.borderRadius(18),
        border: Border.all(color: colors.hairlineSoft),
      ),
      child: Row(
        children: <Widget>[
          if (leading != null) ...<Widget>[leading!, const SizedBox(width: 8)],
          if (icon != null) ...<Widget>[
            Icon(
              icon,
              size: 18,
              color: enabled ? colors.textPrimary : colors.textTertiary,
            ),
            const SizedBox(width: 6),
          ],
          if (showLabel)
            SizedBox(
              width: 62,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: enabled ? colors.textPrimary : colors.textTertiary,
                ),
              ),
            ),
          step(action: 'down', glyph: '−', delta: -0.05),
          const SizedBox(width: 6),
          Expanded(
            child: _LevelBar(
              value: value,
              height: sliderHeight,
              trackHeight: trackHeight,
              thumbSize: thumbSize,
              onStart: onChangeStart,
              onChanged: onChanged,
              onCommit: onCommit,
            ),
          ),
          const SizedBox(width: 6),
          step(action: 'up', glyph: '+', delta: 0.05),
          const SizedBox(width: 8),
          SizedBox(
            width: 36,
            child: Text(
              enabled ? '${(current * 100).round()}%' : '—',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: enabled ? colors.textSecondary : colors.textTertiary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelBar extends StatefulWidget {
  const _LevelBar({
    required this.value,
    required this.height,
    required this.trackHeight,
    required this.thumbSize,
    required this.onStart,
    required this.onChanged,
    required this.onCommit,
  });

  final double? value;
  final double height;
  final double trackHeight;
  final double thumbSize;
  final VoidCallback? onStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onCommit;

  @override
  State<_LevelBar> createState() => _LevelBarState();
}

class _LevelBarState extends State<_LevelBar> {
  double _dragValue = 0;

  double _at(Offset localPosition, double width) =>
      (localPosition.dx / math.max(1.0, width)).clamp(0.0, 1.0).toDouble();

  void _begin(double value) {
    _dragValue = value;
    widget.onStart?.call();
    widget.onChanged(value);
  }

  void _update(double value) {
    _dragValue = value;
    widget.onChanged(value);
  }

  void _end() {
    if (widget.value == null) return;
    widget.onCommit(_dragValue);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    final enabled = widget.value != null;
    final value = (widget.value ?? 0).clamp(0.0, 1.0).toDouble();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: enabled
              ? (details) {
                  final next = _at(details.localPosition, width);
                  _begin(next);
                  _end();
                }
              : null,
          onHorizontalDragStart: enabled
              ? (details) {
                  _begin(_at(details.localPosition, width));
                }
              : null,
          onHorizontalDragUpdate: enabled
              ? (details) {
                  _update(_at(details.localPosition, width));
                }
              : null,
          onHorizontalDragEnd: enabled ? (_) => _end() : null,
          onHorizontalDragCancel: enabled ? _end : null,
          child: SizedBox(
            width: width,
            height: widget.height,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: <Widget>[
                Container(
                  width: width,
                  height: widget.trackHeight,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(widget.trackHeight / 2),
                  ),
                ),
                Container(
                  width: width * value,
                  height: widget.trackHeight,
                  decoration: BoxDecoration(
                    color: enabled ? theme.accent : colors.textTertiary,
                    borderRadius: BorderRadius.circular(widget.trackHeight / 2),
                  ),
                ),
                if (enabled)
                  Positioned(
                    left: ((width - widget.thumbSize) * value).clamp(
                      0.0,
                      math.max(0.0, width - widget.thumbSize),
                    ),
                    child: Container(
                      width: widget.thumbSize,
                      height: widget.thumbSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.textPrimary,
                        border: Border.all(color: theme.accent, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
