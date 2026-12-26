import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import 'package:denial_flutter_sdk/theme.dart';

import 'thor_close_button.dart';
import 'thor_focus.dart';
import 'thor_input.dart';
import 'thor_model.dart';

enum ThorComboOutcome { saved, cleared, invalid, unavailable }

/// Talks to `deniald --lock-combo` as the session user. Patterns travel over
/// stdin and are stored by deniald only as an Argon2id hash.
class ThorComboService {
  const ThorComboService();

  static const Duration _timeout = Duration(seconds: 30);

  Future<int?> length() async {
    final reply = await _run(const <String>['status']);
    if (reply?['event'] != 'status') return null;
    return (reply!['length'] as num?)?.toInt() ?? 0;
  }

  Future<ThorComboOutcome> save(List<ThorPadButton> sequence) async {
    final reply = await _run(<String>[
      'set',
      sequence.map((button) => button.token).join(),
    ]);
    return _outcome(reply);
  }

  Future<ThorComboOutcome> clear() async {
    final reply = await _run(const <String>['clear']);
    return _outcome(reply);
  }

  static ThorComboOutcome _outcome(Map<String, Object?>? reply) =>
      switch (reply?['event']) {
        'saved' => ThorComboOutcome.saved,
        'cleared' => ThorComboOutcome.cleared,
        'invalid-combo' => ThorComboOutcome.invalid,
        _ => ThorComboOutcome.unavailable,
      };

  Future<Map<String, Object?>?> _run(List<String> lines) async {
    final configured = Platform.environment['DENIAL_COMPOSITOR_BINARY']?.trim();
    final executable = configured?.isNotEmpty == true
        ? configured!
        : Platform.resolvedExecutable;
    final Process process;
    try {
      process = await Process.start(
        executable,
        const <String>['--lock-combo'],
        environment: const <String, String>{'LC_ALL': 'C'},
      );
    } on Object {
      return null;
    }
    final stdout = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
    unawaited(process.stderr.drain<void>());
    try {
      for (final line in lines) {
        process.stdin.writeln(line);
      }
      await process.stdin.close();
      final output = await stdout.timeout(_timeout);
      await process.exitCode.timeout(_timeout);
      return output.isEmpty
          ? null
          : (jsonDecode(output.last) as Map).cast<String, Object?>();
    } on Object {
      process.kill();
      return null;
    }
  }
}

final thorComboServiceProvider = Provider<ThorComboService>(
  (_) => const ThorComboService(),
);

@immutable
class ThorComboRecorderState {
  const ThorComboRecorderState({
    this.configuredLength,
    this.recording = false,
    this.draft = const <ThorPadButton>[],
    this.busy = false,
    this.message,
  });

  /// Null until read from deniald; then 0 when no pattern is configured.
  final int? configuredLength;
  final bool recording;
  final List<ThorPadButton> draft;
  final bool busy;
  final String? message;

  ThorComboRecorderState copyWith({
    int? configuredLength,
    bool? recording,
    List<ThorPadButton>? draft,
    bool? busy,
    String? message,
    bool clearMessage = false,
  }) {
    return ThorComboRecorderState(
      configuredLength: configuredLength ?? this.configuredLength,
      recording: recording ?? this.recording,
      draft: draft ?? this.draft,
      busy: busy ?? this.busy,
      message: clearMessage ? null : (message ?? this.message),
    );
  }
}

final thorComboRecorderProvider =
    NotifierProvider<ThorComboRecorderController, ThorComboRecorderState>(
      ThorComboRecorderController.new,
    );

class ThorComboRecorderController extends Notifier<ThorComboRecorderState> {
  static const int minButtons = 4;
  static const int maxButtons = 12;

  @override
  ThorComboRecorderState build() => const ThorComboRecorderState();

  Future<void> refresh() async {
    final length = await ref.read(thorComboServiceProvider).length();
    if (!ref.mounted || length == null) return;
    state = state.copyWith(configuredLength: length);
  }

  void startRecording() {
    if (state.busy) return;
    state = state.copyWith(
      recording: true,
      draft: const <ThorPadButton>[],
      clearMessage: true,
    );
  }

  void cancelRecording() {
    if (!state.recording) return;
    state = state.copyWith(
      recording: false,
      draft: const <ThorPadButton>[],
      clearMessage: true,
    );
  }

  bool handlePadButton(ThorPadButton button) {
    if (!state.recording) return false;
    if (button == ThorPadButton.ayn) {
      unawaited(save());
      return true;
    }
    if (button == ThorPadButton.quickAccess) {
      cancelRecording();
      return true;
    }
    if (state.busy) return true;
    if (state.draft.length >= maxButtons) {
      state = state.copyWith(
        message: 'Maximum $maxButtons buttons · AYN saves · Quick cancels',
      );
      return true;
    }
    final next = List<ThorPadButton>.of(state.draft)..add(button);
    state = state.copyWith(
      draft: List<ThorPadButton>.unmodifiable(next),
      message: next.length < minButtons
          ? '${next.length} of $minButtons minimum'
          : 'AYN saves · Quick cancels',
    );
    return true;
  }

  Future<void> save() async {
    if (state.busy) return;
    final sequence = List<ThorPadButton>.of(state.draft);
    if (sequence.length < minButtons) {
      state = state.copyWith(
        message: 'Use at least $minButtons buttons · Quick cancels',
      );
      return;
    }
    state = state.copyWith(busy: true, message: 'Saving pattern…');
    final outcome = await ref.read(thorComboServiceProvider).save(sequence);
    if (!ref.mounted) return;
    if (outcome == ThorComboOutcome.saved) {
      state = ThorComboRecorderState(
        configuredLength: sequence.length,
        message: 'Saved ${sequence.length}-button pattern',
      );
    } else {
      state = state.copyWith(busy: false, message: 'Could not save pattern');
    }
  }

  Future<void> clear() async {
    if (state.busy) return;
    state = state.copyWith(busy: true, message: 'Clearing pattern…');
    final outcome = await ref.read(thorComboServiceProvider).clear();
    if (!ref.mounted) return;
    state = state.copyWith(
      busy: false,
      configuredLength: outcome == ThorComboOutcome.cleared
          ? 0
          : state.configuredLength,
      message: outcome == ThorComboOutcome.cleared
          ? 'Controller pattern cleared'
          : 'Could not clear pattern',
    );
  }
}

/// Bottom-panel modal for recording/clearing a controller unlock pattern.
class ThorComboSettingsOverlay extends ConsumerStatefulWidget {
  const ThorComboSettingsOverlay({super.key, required this.panel});

  final ThorPanelLayout panel;

  @override
  ConsumerState<ThorComboSettingsOverlay> createState() =>
      _ThorComboSettingsOverlayState();
}

class _ThorComboSettingsOverlayState
    extends ConsumerState<ThorComboSettingsOverlay> {
  ProviderContainer? _container;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container = ProviderScope.containerOf(context, listen: false);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(thorComboRecorderProvider.notifier).refresh());
      }
    });
  }

  @override
  void dispose() {
    _container?.read(thorComboRecorderProvider.notifier).cancelRecording();
    _container = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shellColors;
    final controller = ref.read(thorShellControllerProvider.notifier);
    final group = thorComboSettingsGroup(widget.panel.monitorId);
    final recorder = ref.watch(thorComboRecorderProvider);
    final configured = recorder.configuredLength ?? 0;
    return ColoredBox(
      color: colors.background.withValues(alpha: 0.98),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            height: 48,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, right: 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Controller unlock',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  ThorCloseButton(
                    id: 'bottom.combo.close',
                    monitorId: widget.panel.monitorId,
                    group: group,
                    label: 'Close controller unlock',
                    onPressed: controller.closeComboSettings,
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
              child: recorder.recording
                  ? _RecordingView(recorder: recorder)
                  : _SetupView(
                      panel: widget.panel,
                      group: group,
                      configured: configured,
                      recorder: recorder,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordingView extends StatelessWidget {
  const _RecordingView({required this.recorder});

  final ThorComboRecorderState recorder;

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    final colors = context.shellColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Record a controller pattern',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Press the buttons you want to use. AYN saves; QuickAccess cancels. '
          'B can be part of the pattern.',
          style: TextStyle(fontSize: 11, color: colors.textSecondary),
        ),
        const SizedBox(height: 14),
        Container(
          constraints: const BoxConstraints(minHeight: 112),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainer.withValues(alpha: 0.86),
            borderRadius: theme.borderRadius(16),
            border: Border.all(color: colors.hairline),
          ),
          child: recorder.draft.isEmpty
              ? Center(
                  child: Text(
                    'Waiting for buttons…',
                    style: TextStyle(fontSize: 13, color: colors.textSecondary),
                  ),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final button in recorder.draft)
                      Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: theme.accent.withValues(alpha: 0.22),
                          borderRadius: theme.borderRadius(12),
                          border: Border.all(
                            color: theme.accent.withValues(alpha: 0.7),
                          ),
                        ),
                        child: Text(
                          button.label,
                          style: TextStyle(
                            fontSize: button.label.length > 2 ? 10 : 18,
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 10),
        Text(
          recorder.message ?? '',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: colors.textSecondary,
          ),
        ),
        const Spacer(),
        Text(
          'Recorded pattern is sent to deniald when you press AYN.',
          style: TextStyle(fontSize: 10, color: colors.textTertiary),
        ),
      ],
    );
  }
}

class _SetupView extends ConsumerWidget {
  const _SetupView({
    required this.panel,
    required this.group,
    required this.configured,
    required this.recorder,
  });

  final ThorPanelLayout panel;
  final String group;
  final int configured;
  final ThorComboRecorderState recorder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = context.shellTheme;
    final colors = context.shellColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.surfaceContainer.withValues(alpha: 0.86),
            borderRadius: theme.borderRadius(16),
            border: Border.all(color: colors.hairline),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                configured > 0
                    ? Icons.check_circle_rounded
                    : Icons.sports_esports_rounded,
                size: 28,
                color: configured > 0 ? theme.accent : colors.textSecondary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      configured > 0
                          ? '$configured-button controller pattern'
                          : 'No controller pattern',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      configured > 0
                          ? 'Press the pattern on the lock screen to unlock'
                          : 'Record a sequence of buttons as an unlock option',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: _ComboButton(
                id: 'bottom.combo.record',
                monitorId: panel.monitorId,
                group: group,
                label: configured > 0 ? 'Replace pattern' : 'Record pattern',
                theme: theme,
                colors: colors,
                primary: true,
                enabled: !recorder.busy,
                onActivate: () => ref
                    .read(thorComboRecorderProvider.notifier)
                    .startRecording(),
              ),
            ),
            if (configured > 0) ...<Widget>[
              const SizedBox(width: 8),
              Expanded(
                child: _ComboButton(
                  id: 'bottom.combo.clear',
                  monitorId: panel.monitorId,
                  group: group,
                  label: 'Clear',
                  theme: theme,
                  colors: colors,
                  enabled: !recorder.busy,
                  onActivate: () {
                    unawaited(
                      ref.read(thorComboRecorderProvider.notifier).clear(),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Example: A A ↑ X ←. Patterns use 4–12 buttons. AYN can still open '
          'quick settings while locked; your pattern is stored as a hash.',
          style: TextStyle(fontSize: 10, color: colors.textSecondary),
        ),
        const SizedBox(height: 6),
        Text(
          recorder.message ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: theme.accent,
          ),
        ),
      ],
    );
  }
}

class _ComboButton extends StatelessWidget {
  const _ComboButton({
    required this.id,
    required this.monitorId,
    required this.group,
    required this.label,
    required this.theme,
    required this.colors,
    required this.enabled,
    required this.onActivate,
    this.primary = false,
  });

  final String id;
  final int monitorId;
  final String group;
  final String label;
  final ShellThemeData theme;
  final ShellColorScheme colors;
  final bool enabled;
  final VoidCallback onActivate;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return ThorFocusable(
      id: id,
      monitorId: monitorId,
      group: group,
      label: label,
      borderRadius: 12,
      onActivate: enabled ? onActivate : () {},
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Container(
          height: 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: primary
                ? theme.accent.withValues(alpha: 0.26)
                : colors.surfaceContainerHigh.withValues(alpha: 0.9),
            borderRadius: theme.borderRadius(12),
            border: Border.all(
              color: primary
                  ? theme.accent.withValues(alpha: 0.65)
                  : colors.hairline,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
