import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/theme.dart';

import 'thor_focus.dart';
import 'thor_model.dart';

/// Handheld power menu pinned over the bottom panel. Opened by the power
/// button long press; every action is a focus target so the pad can drive it.
class ThorPowerMenuOverlay extends ConsumerWidget {
  const ThorPowerMenuOverlay({super.key, required this.panel});

  final ThorPanelLayout panel;

  static const List<SessionPowerAction> _actions = <SessionPowerAction>[
    SessionPowerAction.lock,
    SessionPowerAction.restartDenial,
    SessionPowerAction.reboot,
    SessionPowerAction.powerOff,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = context.shellTheme;
    final colors = context.shellColors;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final group = thorPowerMenuGroup(panel.monitorId);
    final state = ref.watch(sessionPowerProvider);
    final power = ref.read(sessionPowerProvider.notifier);
    final locked = ref.watch(
      shellControllerProvider.select((shell) => shell.locked),
    );
    final actions =
        (locked
                ? _actions.where(
                    (action) => action != SessionPowerAction.restartDenial,
                  )
                : _actions)
            .toList(growable: false);

    void press(SessionPowerAction action) {
      if (state.busy) return;
      final availability = state.availabilityFor(action);
      if (!availability.enabled) return;
      if (state.confirmationAction == action) {
        unawaited(power.confirm());
        return;
      }
      power.cancelConfirmation();
      unawaited(power.request(action));
      if (action == SessionPowerAction.lock) controller.closePowerMenu();
    }

    final armed = state.confirmationAction;
    final note = switch (armed) {
      SessionPowerAction.restartDenial => 'Tap Restart Denial again to confirm',
      SessionPowerAction.reboot => 'Tap Restart again to confirm',
      SessionPowerAction.powerOff => 'Tap Power off again to confirm',
      _ when state.error != null => state.error!,
      _ when !state.initialized => 'Loading session controls…',
      _ => null,
    };

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: controller.closePowerMenu,
            child: const ColoredBox(color: Color(0x8A050608)),
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: Container(
                width: 436,
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                decoration: BoxDecoration(
                  color: colors.panelBackground.withValues(alpha: 0.98),
                  borderRadius: theme.borderRadius(24),
                  border: Border.all(color: colors.hairline),
                  boxShadow: const <BoxShadow>[
                    BoxShadow(
                      color: Color(0x77000000),
                      blurRadius: 28,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Power',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (var index = 0; index < actions.length; index += 2)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: <Widget>[
                            for (var column = 0; column < 2; column++) ...[
                              if (column > 0) const SizedBox(width: 10),
                              if (index + column < actions.length)
                                Expanded(
                                  child: _PowerActionButton(
                                    panel: panel,
                                    group: group,
                                    action: actions[index + column],
                                    armed: armed == actions[index + column],
                                    busy:
                                        state.busyAction ==
                                        actions[index + column],
                                    enabled:
                                        !state.busy &&
                                        state
                                            .availabilityFor(
                                              actions[index + column],
                                            )
                                            .enabled,
                                    onActivate: () =>
                                        press(actions[index + column]),
                                  ),
                                )
                              else
                                const Spacer(),
                            ],
                          ],
                        ),
                      ),
                    if (note != null)
                      Text(
                        note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: state.error != null
                              ? colors.performanceBad
                              : colors.textPrimary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PowerActionButton extends StatelessWidget {
  const _PowerActionButton({
    required this.panel,
    required this.group,
    required this.action,
    required this.armed,
    required this.busy,
    required this.enabled,
    required this.onActivate,
  });

  final ThorPanelLayout panel;
  final String group;
  final SessionPowerAction action;
  final bool armed;
  final bool busy;
  final bool enabled;
  final VoidCallback onActivate;

  String get _label => switch (action) {
    SessionPowerAction.lock => 'Lock',
    SessionPowerAction.restartDenial => 'Restart Denial',
    SessionPowerAction.reboot => 'Restart',
    SessionPowerAction.powerOff => 'Power off',
    _ => action.name,
  };

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = context.shellColors;
    final danger = action == SessionPowerAction.powerOff;
    final primary = action == SessionPowerAction.lock;
    final fill = armed
        ? (danger ? colors.performanceBad : theme.accent)
        : primary
        ? theme.accent.withValues(alpha: 0.24)
        : colors.surfaceContainerHigh.withValues(alpha: 0.9);
    final foreground = armed
        ? (danger ? const Color(0xFFFFFFFF) : theme.accentPalette.onPrimary)
        : colors.textPrimary;
    return ThorFocusable(
      id: 'power.${panel.monitorId}.${action.name}',
      monitorId: panel.monitorId,
      group: group,
      label: _label,
      borderRadius: 16,
      onActivate: enabled ? onActivate : () {},
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: Container(
          height: 62,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: theme.borderRadius(16),
            border: Border.all(
              color: armed
                  ? const Color(0x00000000)
                  : primary
                  ? theme.accent.withValues(alpha: 0.6)
                  : colors.hairline,
            ),
          ),
          child: Text(
            busy ? 'Working…' : _label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}
