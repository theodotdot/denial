import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import 'package:denial_flutter_sdk/input.dart';
import 'package:denial_flutter_sdk/localization.dart';
import 'package:denial_flutter_sdk/rendering.dart' show ShellOutputWallpaper;
import 'package:denial_flutter_sdk/settings.dart' show shellSettingsProvider;
import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/theme.dart';
import 'package:denial_flutter_sdk/theme_engine.dart';

import 'thor_focus.dart';
import 'thor_input.dart';
import 'thor_lock_state.dart';
import 'thor_model.dart';

/// Credentials on the primary visible panel and the PIN keypad beside it.
class ThorLockControls extends ConsumerWidget {
  const ThorLockControls({
    super.key,
    required this.panel,
    required this.primary,
    required this.singlePanel,
    required this.keyboardHeight,
  });

  final ThorPanelLayout panel;
  final bool primary;
  final bool singlePanel;
  final double keyboardHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showLocalPad =
        singlePanel && ref.watch(authenticationProvider.select(thorPinMode));
    final credential = _ThorLockCredential(panel: panel, pinHere: singlePanel);
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardHeight),
      child: primary
          ? Row(
              children: [
                Expanded(child: credential),
                if (showLocalPad)
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _ThorLockBottomPinPad(panel: panel),
                    ),
                  ),
              ],
            )
          : _ThorLockBottomPinPad(panel: panel),
    );
  }
}

/// The part of the lock screen that can be drawn after credentials unmount.
class ThorLockBackdrop extends StatelessWidget {
  const ThorLockBackdrop({super.key, required this.panel});

  final ThorPanelLayout panel;

  @override
  Widget build(BuildContext context) {
    final colors = context.shellColors;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ColoredBox(color: colors.background),
        Opacity(
          opacity: 0.42,
          child: ShellOutputWallpaper(output: panel.output),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[Color(0x55000000), Color(0xA6000000)],
            ),
          ),
        ),
      ],
    );
  }
}

class _ThorLockClock extends ConsumerWidget {
  const _ThorLockClock();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final original = Text(
      localizedTime(context, now),
      style: TextStyle(
        fontSize: 54,
        height: 1.0,
        fontWeight: FontWeight.w300,
        color: context.shellColors.textPrimary,
      ),
    );
    if (!ShellPieceSlot.drawn(ref, ShellPieces.lockClock)) return original;
    final lock = ref.watch(
      shellSettingsProvider.select((settings) => settings.lockScreen),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320, maxHeight: 140),
      child: ShellPieceSlot(
        piece: ShellPieces.lockClock,
        facts: LockClockFacts(
          clock: HomeClockInfo.fromShell(
            now: now,
            locale: ref.watch(clockLocaleProvider),
            power: ref.watch(effectivePowerStatusProvider),
          ),
          parts: const {
            HomeClockPart.time,
            HomeClockPart.date,
            HomeClockPart.status,
          },
          showStatus: lock.showSystemStatus && lock.showClockBattery,
          place: LockClockPlace.tablet,
          style: lock.clockStyle,
        ),
        original: original,
      ),
    );
  }
}

class _ThorLockCredential extends ConsumerStatefulWidget {
  const _ThorLockCredential({required this.panel, required this.pinHere});

  final ThorPanelLayout panel;
  final bool pinHere;

  @override
  ConsumerState<_ThorLockCredential> createState() =>
      _ThorLockCredentialState();
}

class _ThorLockCredentialState extends ConsumerState<_ThorLockCredential> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode(debugLabel: 'thor-lock-credential');
  bool _submitted = false;
  bool _pendingSubmit = false;
  bool _wrong = false;
  bool _promptScheduled = false;
  bool _focusRequested = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_focusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = ref.read(authenticationProvider);
      _schedulePasswordFocus();
      _schedulePromptIfIdle(auth);
    });
  }

  @override
  void dispose() {
    _focusNode.removeListener(_focusChanged);
    _controller.clear();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  bool _pinMode(AuthenticationState auth) => thorPinMode(auth);

  bool _canBegin(AuthenticationState auth) =>
      auth.locked &&
      auth.synchronized &&
      auth.available &&
      !auth.busy &&
      auth.prompt == null &&
      !auth.rateLimited &&
      !_submitted &&
      !_pendingSubmit &&
      !_wrong &&
      auth.resultMessage == null &&
      // With a controller pattern configured, don't start a PAM password
      // prompt in the background. Submitting the pattern supersedes it, and
      // cancelling that PAM conversation logs a failed login (faillock) and
      // delays the pattern unlock by seconds. Passwords start a fresh prompt
      // on demand in _submit().
      auth.comboLength == 0;

  /// Keeps a PAM prompt open for the lock screen. A prompt that times out or
  /// is cancelled ends with no error; without this a later Unlock press had
  /// no prompt to answer and looked like a dead button.
  void _schedulePromptIfIdle(AuthenticationState auth) {
    if (_promptScheduled || !_canBegin(auth)) return;
    _promptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _promptScheduled = false;
      if (!mounted) return;
      final current = ref.read(authenticationProvider);
      if (!_canBegin(current)) return;
      ref
          .read(authenticationProvider.notifier)
          .begin(password: !_pinMode(current));
    });
  }

  /// Password mode is the only lock mode with a Flutter text editor; PIN
  /// mode uses the bottom numeric keypad, so it never raises the OSK or
  /// competes with a client editor.
  void _schedulePasswordFocus() {
    if (_focusRequested) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focusRequested) return;
      final auth = ref.read(authenticationProvider);
      if (_pinMode(auth) || !auth.locked || !auth.synchronized) return;
      _focusRequested = true;
      _focusNode.requestFocus();
    });
  }

  void _onChanged(String text) {
    if (_wrong && mounted) {
      setState(() => _wrong = false);
    }
  }

  void _submit() {
    if (_submitted) return;
    final auth = ref.read(authenticationProvider);
    if (!auth.locked || !auth.available || auth.rateLimited) return;
    final prompt = auth.prompt;
    final text = _controller.text;
    if (prompt != null && prompt.requiresResponse && auth.busy) {
      if (text.isEmpty) return;
      _pendingSubmit = false;
      _controller.clear();
      setState(() {
        _submitted = true;
        _wrong = false;
      });
      ref.read(authenticationProvider.notifier).respond(text);
      return;
    }
    if (text.isEmpty) {
      if (!_focusNode.hasFocus) _focusNode.requestFocus();
      return;
    }
    // No live prompt (idle, timed out, or retrying after a failure): start a
    // fresh attempt and let the typed text answer it when PAM asks.
    _pendingSubmit = true;
    if (_wrong) setState(() => _wrong = false);
    ref.read(authenticationProvider.notifier).begin(password: !_pinMode(auth));
  }

  void _onAuthChanged(AuthenticationState? previous, AuthenticationState next) {
    if (!next.locked) return;
    if (_pendingSubmit) {
      final prompt = next.prompt;
      if (next.busy &&
          prompt != null &&
          prompt.requiresResponse &&
          _controller.text.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pendingSubmit && _controller.text.isNotEmpty) {
            _submit();
          }
        });
        return;
      }
    }
    if (_submitted && (previous?.busy ?? false) && !next.busy) {
      final failed = next.resultIsError;
      if (mounted) {
        setState(() {
          _submitted = false;
          _wrong = failed;
        });
      } else {
        _submitted = false;
      }
      _pendingSubmit = false;
      if (failed && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_focusNode.hasFocus) _focusNode.requestFocus();
        });
      }
    }
    _schedulePromptIfIdle(next);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authenticationProvider);
    ref.listen<AuthenticationState>(authenticationProvider, _onAuthChanged);
    final combo = ref.watch(thorLockComboProvider);
    final colors = context.shellColors;
    final theme = context.shellTheme;
    final pin = _pinMode(auth);
    if (pin) {
      final pinState = ref.watch(thorLockPinProvider);
      final cooldownSeconds = (auth.cooldown.inMilliseconds / 1000)
          .ceil()
          .clamp(1, 30);
      final message = auth.rateLimited
          ? 'Try again in ${cooldownSeconds}s'
          : combo.wrong
          ? (auth.resultMessage ?? 'Wrong controller pattern')
          : pinState.wrong
          ? (auth.resultMessage ?? 'Wrong PIN')
          : (auth.statusMessage ?? '');
      final error = auth.rateLimited || pinState.wrong || combo.wrong;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const _ThorLockClock(),
            const SizedBox(height: 6),
            Text(
              'Locked',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: 22),
            _ThorPinDots(
              length: auth.pinLength.clamp(1, 12),
              filled: pinState.filled,
              error: error,
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 18,
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 12,
                  color: error ? const Color(0xFFFF7A7A) : colors.textSecondary,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              pinState.submitted
                  ? 'Unlocking…'
                  : widget.pinHere
                  ? 'Enter PIN'
                  : 'Enter PIN on the bottom screen',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.textSecondary,
              ),
            ),
            if (auth.comboLength > 0) ...<Widget>[
              const SizedBox(height: 8),
              _ThorComboProgress(
                length: auth.comboLength,
                symbols: combo.symbols,
                submitted: combo.submitted,
                wrong: combo.wrong,
              ),
            ],
          ],
        ),
      );
    }
    _schedulePasswordFocus();
    final cooldownSeconds = (auth.cooldown.inMilliseconds / 1000).ceil().clamp(
      1,
      30,
    );
    final message = auth.rateLimited
        ? 'Try again in ${cooldownSeconds}s'
        : combo.wrong
        ? (auth.resultMessage ?? 'Wrong controller pattern')
        : auth.resultMessage ??
              (_wrong ? 'Authentication failed. Try again.' : null) ??
              auth.statusMessage ??
              '';
    final error =
        auth.rateLimited || combo.wrong || auth.resultIsError || _wrong;
    final canType = auth.available && !auth.rateLimited && !_submitted;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[const Color(0x00000000), const Color(0x33000000)],
        ),
      ),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const _ThorLockClock(),
              const SizedBox(height: 6),
              Text(
                'Locked',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Account password',
                style: TextStyle(fontSize: 12, color: colors.textSecondary),
              ),
              const SizedBox(height: 6),
              Container(
                width: 300,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh.withValues(alpha: 0.94),
                  borderRadius: theme.borderRadius(16),
                  border: Border.all(
                    color: _focusNode.hasFocus ? theme.accent : colors.hairline,
                    width: _focusNode.hasFocus ? 1.5 : 1,
                  ),
                ),
                child: KeyboardOnTap(
                  focusNode: _focusNode,
                  child: EditableText(
                    controller: _controller,
                    focusNode: _focusNode,
                    style: TextStyle(
                      fontSize: 18,
                      letterSpacing: 2.5,
                      color: colors.textPrimary,
                    ),
                    cursorColor: theme.accent,
                    backgroundCursorColor: colors.textTertiary,
                    selectionColor: theme.accent.withValues(alpha: 0.3),
                    obscureText: true,
                    obscuringCharacter: '•',
                    autocorrect: false,
                    enableSuggestions: false,
                    enableInteractiveSelection: false,
                    keyboardType: TextInputType.visiblePassword,
                    textInputAction: TextInputAction.done,
                    inputFormatters: <TextInputFormatter>[
                      LengthLimitingTextInputFormatter(1024),
                    ],
                    onChanged: _onChanged,
                    onSubmitted: (_) => _submit(),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 18,
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 12,
                    color: error
                        ? const Color(0xFFFF7A7A)
                        : colors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: canType ? _submit : null,
                child: Container(
                  width: 138,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.accent.withValues(alpha: 0.92),
                    borderRadius: theme.borderRadius(12),
                  ),
                  child: Text(
                    _submitted ? 'Unlocking…' : 'Unlock',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: colors.background,
                    ),
                  ),
                ),
              ),
              if (auth.comboLength > 0) ...<Widget>[
                const SizedBox(height: 8),
                _ThorComboProgress(
                  length: auth.comboLength,
                  symbols: combo.symbols,
                  submitted: combo.submitted,
                  wrong: combo.wrong,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ThorLockBottomPinPad extends ConsumerWidget {
  const _ThorLockBottomPinPad({required this.panel});

  final ThorPanelLayout panel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authenticationProvider);
    if (!thorPinMode(auth)) return const SizedBox.shrink();
    final theme = context.shellTheme;
    final colors = context.shellColors;
    final pinState = ref.watch(thorLockPinProvider);
    final controller = ref.read(thorLockPinProvider.notifier);
    final group = thorLockGroup(panel.monitorId);
    final enabled =
        auth.locked &&
        auth.available &&
        !auth.rateLimited &&
        !pinState.submitted;

    Widget digitKey(int digit) {
      return _ThorPinPadKey(
        id: 'lock.pin.$digit',
        monitorId: panel.monitorId,
        group: group,
        label: 'Digit $digit',
        enabled: enabled,
        theme: theme,
        colors: colors,
        onActivate: () => controller.press(digit),
        child: Text(
          '$digit',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w500,
            color: colors.textPrimary,
          ),
        ),
      );
    }

    Widget row(List<Widget> keys) => Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var index = 0; index < keys.length; index++) ...<Widget>[
          if (index > 0) const SizedBox(width: 14),
          keys[index],
        ],
      ],
    );

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            'Enter PIN',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 14),
          row(<Widget>[digitKey(1), digitKey(2), digitKey(3)]),
          const SizedBox(height: 12),
          row(<Widget>[digitKey(4), digitKey(5), digitKey(6)]),
          const SizedBox(height: 12),
          row(<Widget>[digitKey(7), digitKey(8), digitKey(9)]),
          const SizedBox(height: 12),
          row(<Widget>[
            _ThorPinPadKey(
              id: 'lock.pin.clear',
              monitorId: panel.monitorId,
              group: group,
              label: 'Clear PIN',
              enabled: enabled && pinState.filled > 0,
              theme: theme,
              colors: colors,
              onActivate: controller.clear,
              child: Text(
                'Clear',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.textSecondary,
                ),
              ),
            ),
            digitKey(0),
            _ThorPinPadKey(
              id: 'lock.pin.back',
              monitorId: panel.monitorId,
              group: group,
              label: 'Delete digit',
              enabled: enabled && pinState.filled > 0,
              theme: theme,
              colors: colors,
              onActivate: controller.backspace,
              child: Icon(
                Icons.backspace_outlined,
                size: 22,
                color: colors.textSecondary,
              ),
            ),
          ]),
          if (auth.comboLength > 0) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              'Controller pattern (${auth.comboLength} buttons) also unlocks',
              style: TextStyle(fontSize: 10, color: colors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

class _ThorComboProgress extends StatelessWidget {
  const _ThorComboProgress({
    required this.length,
    required this.symbols,
    required this.submitted,
    required this.wrong,
  });

  final int length;
  final List<ThorPadButton> symbols;
  final bool submitted;
  final bool wrong;

  @override
  Widget build(BuildContext context) {
    final colors = context.shellColors;
    final theme = context.shellTheme;
    if (wrong) {
      return Text(
        'Wrong controller pattern',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: const Color(0xFFFF7A7A),
        ),
      );
    }
    if (symbols.isEmpty) {
      return Text(
        'Controller pattern ($length) also unlocks',
        style: TextStyle(fontSize: 10, color: colors.textSecondary),
      );
    }
    final total = length >= symbols.length ? length : symbols.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: <Widget>[
            for (var index = 0; index < total; index++)
              Builder(
                builder: (context) {
                  final filled = index < symbols.length;
                  final button = filled ? symbols[index] : null;
                  return Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: filled
                          ? theme.accent.withValues(alpha: 0.30)
                          : const Color(0x00000000),
                      border: Border.all(
                        color: filled
                            ? theme.accent
                            : colors.textTertiary.withValues(alpha: 0.65),
                        width: 1.5,
                      ),
                    ),
                    child: button == null
                        ? null
                        : Padding(
                            padding: const EdgeInsets.all(4),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                button.label,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ),
                  );
                },
              ),
          ],
        ),
        if (submitted) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            'Unlocking…',
            style: TextStyle(fontSize: 11, color: colors.textSecondary),
          ),
        ],
      ],
    );
  }
}

class _ThorPinPadKey extends StatelessWidget {
  const _ThorPinPadKey({
    required this.id,
    required this.monitorId,
    required this.group,
    required this.label,
    required this.enabled,
    required this.theme,
    required this.colors,
    required this.onActivate,
    required this.child,
  });

  final String id;
  final int monitorId;
  final String group;
  final String label;
  final bool enabled;
  final ShellThemeData theme;
  final ShellColorScheme colors;
  final VoidCallback onActivate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ThorFocusable(
      id: id,
      monitorId: monitorId,
      group: group,
      label: label,
      borderRadius: 18,
      onActivate: enabled ? onActivate : () {},
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: Container(
          width: 96,
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh.withValues(alpha: 0.86),
            borderRadius: theme.borderRadius(18),
            border: Border.all(color: colors.hairline),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _ThorPinDots extends StatelessWidget {
  const _ThorPinDots({
    required this.length,
    required this.filled,
    required this.error,
  });

  final int length;
  final int filled;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final colors = context.shellColors;
    final active = error ? const Color(0xFFFF7A7A) : colors.textPrimary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var index = 0; index < length; index++) ...<Widget>[
          if (index > 0) const SizedBox(width: 10),
          Container(
            width: 11,
            height: 11,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: index < filled ? active : const Color(0x00000000),
              border: Border.all(
                color: index < filled ? active : colors.textTertiary,
                width: 1.5,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
