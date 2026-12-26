import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import 'package:denial_flutter_sdk/applications.dart';
import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/surfaces.dart';
import 'package:denial_flutter_sdk/theme.dart';

import '../state/system_level_hud.dart';
import '../widgets/notification_banner.dart' show MobileNotificationCard;
import 'thor_close_button.dart';
import 'thor_focus.dart';
import 'thor_model.dart';
import 'thor_plugins.dart';

/// Opens what a Thor notification belongs to: its default action first, then
/// the desktop entry's app through Thor's own launch/focus policy.
void _openThorNotification(WidgetRef ref, int notificationId) {
  final notifications = ref.read(desktopNotificationsProvider.notifier);
  final notification = ref
      .read(desktopNotificationsProvider)
      .active[notificationId];
  if (notification == null) return;
  ref.read(thorShellControllerProvider.notifier).closeNotifications();
  if (notification.actions.any((action) => action.key == 'default')) {
    if (notifications.invokeDefaultAction(notificationId)) return;
  }
  if (notification.desktopEntry.isNotEmpty) {
    unawaited(_launchThorNotificationApp(ref, notification));
  }
}

Future<void> _launchThorNotificationApp(
  WidgetRef ref,
  DesktopNotification notification,
) async {
  final app = await ref
      .read(desktopAppsRepositoryProvider)
      .loadApplication(notification.desktopEntry);
  if (app == null || !ref.context.mounted) return;
  final notifications = ref.read(desktopNotificationsProvider.notifier);
  final shell = ref.read(shellControllerProvider);
  final running = ref
      .read(appLauncherProvider)
      .findOpenWindow(app, shell.openAppWindows);
  if (running != null) {
    ref.read(shellControllerProvider.notifier).focusWindow(running);
  } else {
    await ref.read(thorShellControllerProvider.notifier).launchApp(app);
  }
  if (notification.resident) {
    notifications.hideBanner(notification.id);
  } else {
    notifications.dismiss(notification.id);
  }
}

/// Heads-up notification banner on the top panel, below the status strip.
class ThorNotificationHud extends ConsumerStatefulWidget {
  const ThorNotificationHud({super.key});

  @override
  ConsumerState<ThorNotificationHud> createState() =>
      _ThorNotificationHudState();
}

class _ThorNotificationHudState extends ConsumerState<ThorNotificationHud> {
  int? _shownId;
  Timer? _hideTimer;
  double _dragX = 0;
  double _dragY = 0;

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  void _syncTimer(DesktopNotification? notification) {
    if (notification?.id == _shownId) return;
    _hideTimer?.cancel();
    _hideTimer = null;
    _shownId = notification?.id;
    _dragX = 0;
    _dragY = 0;
    if (notification == null) return;
    final duration = notification.bannerDuration;
    if (duration == null) return;
    _hideTimer = Timer(duration, () {
      if (mounted) {
        ref
            .read(desktopNotificationsProvider.notifier)
            .hideBanner(notification.id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bannersEnabled = thorNotificationBannersOption.watch(ref);
    final locked = ref.watch(
      shellControllerProvider.select((state) => state.locked),
    );
    final notification = locked || !bannersEnabled
        ? null
        : ref.watch(
            desktopNotificationsProvider.select(
              (state) => state.bannerNotification,
            ),
          );
    _syncTimer(notification);
    if (notification == null) return const SizedBox.shrink();
    final controller = ref.read(desktopNotificationsProvider.notifier);
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => _dragX = 0,
          onHorizontalDragUpdate: (details) =>
              _dragX += details.primaryDelta ?? 0,
          onHorizontalDragEnd: (details) {
            if (_dragX.abs() > 64 ||
                (details.primaryVelocity ?? 0).abs() > 500) {
              controller.dismiss(notification.id);
            }
            _dragX = 0;
          },
          onVerticalDragStart: (_) => _dragY = 0,
          onVerticalDragUpdate: (details) =>
              _dragY += details.primaryDelta ?? 0,
          onVerticalDragEnd: (details) {
            if (_dragY < -24 || (details.primaryVelocity ?? 0) < -300) {
              controller.hideBanner(notification.id);
            }
            _dragY = 0;
          },
          child: KeyedSubtree(
            key: ValueKey<int>(notification.id),
            child: MobileNotificationCard(
              notification: notification,
              interactive: true,
              announce: true,
              onDefaultAction: () =>
                  _openThorNotification(ref, notification.id),
              onAction: (key) => controller.invokeAction(notification.id, key),
            ),
          ),
        ),
      ),
    );
  }
}

/// Thor notification center: history grouped by sender, clear/dismiss and a
/// do-not-disturb toggle. Every card and action is a focus target.
class ThorNotificationsOverlay extends ConsumerStatefulWidget {
  const ThorNotificationsOverlay({super.key, required this.panel});

  final ThorPanelLayout panel;

  @override
  ConsumerState<ThorNotificationsOverlay> createState() =>
      _ThorNotificationsOverlayState();
}

class _ThorNotificationsOverlayState
    extends ConsumerState<ThorNotificationsOverlay> {
  final Set<String> _expanded = <String>{};

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = theme.colors;
    final panel = widget.panel;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final notifications = ref.read(desktopNotificationsProvider.notifier);
    final state = ref.watch(desktopNotificationsProvider);
    final group = thorNotificationsGroup(panel.monitorId);
    final groups = state.groups;

    Widget action({
      required String suffix,
      required String label,
      required bool active,
      required VoidCallback onActivate,
      required IconData icon,
      bool enabled = true,
    }) {
      return ThorFocusable(
        id: 'notifications.${panel.monitorId}.$suffix',
        monitorId: panel.monitorId,
        group: group,
        label: label,
        borderRadius: 12,
        onActivate: enabled ? onActivate : () {},
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: active
                  ? theme.accent.withValues(alpha: 0.24)
                  : colors.surfaceContainerHigh.withValues(alpha: 0.9),
              borderRadius: theme.borderRadius(12),
              border: Border.all(
                color: active
                    ? theme.accent.withValues(alpha: 0.7)
                    : colors.hairline,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  icon,
                  size: 16,
                  color: active ? theme.accent : colors.textPrimary,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final children = <Widget>[];
    for (final groupEntry in groups) {
      final expanded = _expanded.contains(groupEntry.key);
      final showStacked = groupEntry.stacked && !expanded;
      final records = showStacked
          ? <DesktopNotificationRecord>[groupEntry.newest]
          : groupEntry.members;
      for (final record in records) {
        final notification = record.notification;
        final rowKey = '${groupEntry.key}:${notification.id}';
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: ThorFocusable(
                    id: 'notifications.${panel.monitorId}.card.$rowKey',
                    monitorId: panel.monitorId,
                    group: group,
                    label: notification.summary.isEmpty
                        ? notification.appName
                        : notification.summary,
                    borderRadius: 16,
                    onActivate: () =>
                        _openThorNotification(ref, notification.id),
                    child: MobileNotificationCard(
                      notification: notification,
                      group: showStacked ? groupEntry : null,
                      interactive: true,
                      previewMode: state.lockPreview,
                      onExpandGroup: showStacked
                          ? () => setState(() => _expanded.add(groupEntry.key))
                          : null,
                      onDefaultAction: () =>
                          _openThorNotification(ref, notification.id),
                      onAction: (key) =>
                          notifications.invokeAction(notification.id, key),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ThorFocusable(
                  id: 'notifications.${panel.monitorId}.dismiss.$rowKey',
                  monitorId: panel.monitorId,
                  group: group,
                  label: 'Dismiss notification',
                  borderRadius: 10,
                  onActivate: () =>
                      notifications.dismissGroupFromHistory(groupEntry.key),
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh.withValues(alpha: 0.9),
                      borderRadius: theme.borderRadius(10),
                      border: Border.all(color: colors.hairline),
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 17,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    return ColoredBox(
      color: colors.background.withValues(alpha: 0.98),
      child: Column(
        children: <Widget>[
          SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, right: 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Notifications',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        Text(
                          state.history.isEmpty
                              ? 'All quiet'
                              : '${state.history.length} in history',
                          style: TextStyle(
                            fontSize: 10,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ThorCloseButton(
                    id: 'notifications.${panel.monitorId}.close',
                    monitorId: panel.monitorId,
                    group: group,
                    label: 'Close notifications',
                    onPressed: controller.closeNotifications,
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: <Widget>[
                action(
                  suffix: 'dnd',
                  label: state.doNotDisturb
                      ? 'Do not disturb: On'
                      : 'Do not disturb: Off',
                  active: state.doNotDisturb,
                  icon: state.doNotDisturb
                      ? Icons.do_not_disturb_on_rounded
                      : Icons.do_not_disturb_alt_rounded,
                  onActivate: notifications.toggleDoNotDisturb,
                ),
                const SizedBox(width: 8),
                action(
                  suffix: 'clear',
                  label: 'Clear all',
                  active: false,
                  icon: Icons.clear_all_rounded,
                  enabled: state.history.isNotEmpty,
                  onActivate: () {
                    notifications.clearAll();
                    _expanded.clear();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: children.isEmpty
                ? Center(
                    child: Text(
                      'No notifications',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: colors.textSecondary,
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    scrollCacheExtent: const ScrollCacheExtent.pixels(2000),
                    children: children,
                  ),
          ),
        ],
      ),
    );
  }
}

/// Plugin surface hosting the heads-up notification banner below the top
/// panel's status strip.
class ThorNotificationSurface implements ShellSurface {
  const ThorNotificationSurface();

  @override
  String get id => 'denial_thor.notifications';

  @override
  ShellSurfaceLayer get layer => ShellSurfaceLayer.aboveWindows;

  @override
  ShellSurfacePlacement? place(ShellSurfaceEnvironment environment) {
    if (!environment.isMainOutput) return null;
    final output = environment.output.logicalRect;
    final top = output.top;
    final height = (output.bottom - top).clamp(0.0, output.height).toDouble();
    if (height <= 0) return null;
    return ShellSurfacePlacement(
      bounds: Rect.fromLTWH(output.left, top, output.width, height),
      visible: !environment.locked,
      occupiesDesktop: true,
    );
  }

  @override
  Widget build(BuildContext context, {required ShellSurfaceContext surface}) =>
      const ThorNotificationHud();
}

/// Volume/brightness/call-level HUD for native media and brightness keys.
class ThorLevelHud extends ConsumerWidget {
  const ThorLevelHud({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hud = ref.watch(systemLevelHudProvider);
    if (hud == null) return const SizedBox.shrink();
    final theme = context.shellTheme;
    final colors = theme.colors;
    final visible = hud.visible;
    final brightness = hud.kind == SystemLevelHudKind.brightness;
    final call = hud.callVolumeMax != null;
    final title = brightness
        ? 'Brightness'
        : call
        ? 'Call volume'
        : 'Volume';
    final icon = brightness
        ? Icons.brightness_6_rounded
        : call
        ? Icons.call_rounded
        : hud.muted || hud.level <= 0.01
        ? Icons.volume_off_rounded
        : hud.level < 0.5
        ? Icons.volume_down_rounded
        : Icons.volume_up_rounded;
    final level = hud.level.clamp(0.0, 1.0).toDouble();
    final percent = (level * 100).round();
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            onEnd: () {
              if (!visible) {
                ref
                    .read(systemLevelHudProvider.notifier)
                    .completeDismissal(hud.revision);
              }
            },
            child: Container(
              width: 320,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              decoration: BoxDecoration(
                color: colors.panelBackground.withValues(alpha: 0.96),
                borderRadius: theme.borderRadius(18),
                border: Border.all(color: colors.hairline),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 22,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(icon, size: 20, color: theme.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '$percent%',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Container(
                    height: 6,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: level,
                      heightFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: theme.accent,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
