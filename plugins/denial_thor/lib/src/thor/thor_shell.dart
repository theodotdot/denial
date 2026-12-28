import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/application.dart';
import 'package:denial_flutter_sdk/input.dart' show ShellInputClip;
import 'package:denial_flutter_sdk/localization.dart';
import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/platform.dart'
    show DenialBridge, DenialShellAction, DenialShellActionEvent;
import 'package:denial_flutter_sdk/rendering.dart';
import 'package:denial_flutter_sdk/dashboard.dart';
import 'package:denial_flutter_sdk/plugin_settings.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/shell.dart'
    show ShellOverlayHost, ShellSettingsPagesBinding;
import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/surfaces.dart';
import 'package:denial_flutter_sdk/theme.dart';
import 'package:denial_flutter_sdk/theme_engine.dart';
import 'package:denial_flutter_sdk/wallpaper.dart';

import 'thor_back_gesture.dart';
import 'thor_focus.dart';
import 'thor_home.dart';
import 'thor_input.dart';
import 'thor_input_layout.dart';
import 'thor_combo_settings.dart';
import 'thor_device_control.dart';
import 'thor_lock.dart';
import 'thor_lock_state.dart';
import 'thor_model.dart';
import 'thor_notifications.dart';
import 'thor_osk.dart';
import 'thor_plugins.dart';
import 'thor_power_menu.dart';
import 'thor_presentation.dart';
import 'thor_quick_settings.dart';
import 'thor_system_overlay.dart';
import 'thor_theme_motion.dart';
import '../widgets/desktop_window_close_animation.dart';
import '../widgets/desktop_window_reveal.dart';
import '../widgets/osk/shell_osk_panel.dart';
import '../widgets/shade/status_glyphs.dart';

/// Native shortcut target the Thor shell publishes for the AYN key.
const String thorQuickSettingsPluginAction = 'denial_thor.quickSettings';

/// Native shortcut target for the physical Home button.
const String thorHomePluginAction = 'denial_thor.home';

/// Native shortcut targets for the other physical shell buttons.
const String thorOptionsPluginAction = 'denial_thor.options';
const String thorRecentsPluginAction = 'denial_thor.recents';
const String thorDrawerPluginAction = 'denial_thor.drawer';

/// Thor's shell composition: one Flutter scene with explicit top and bottom
/// panel subtrees instead of the reference single-phone-plus-desk split.
class ThorShell implements ShellApplication {
  const ThorShell({
    this.surfaces = const <ShellSurface>[],
    this.quickTiles = const <ShellQuickTile>[],
    this.settingsPages = const <ShellSettingsPage>[],
    this.themeEngine,
  });

  final List<ShellSurface> surfaces;
  final List<ShellQuickTile> quickTiles;
  final List<ShellSettingsPage> settingsPages;
  final ShellThemeEngine? themeEngine;

  @override
  Widget createShell() => ProviderScope(
    overrides: [shellThemeEngineProvider.overrideWithValue(themeEngine)],
    child: _ThorRoot(
      surfaces: surfaces,
      quickTiles: quickTiles,
      settingsPages: settingsPages,
    ),
  );
}

class _ThorRoot extends ConsumerWidget {
  const _ThorRoot({
    this.surfaces = const <ShellSurface>[],
    this.quickTiles = const <ShellQuickTile>[],
    this.settingsPages = const <ShellSettingsPage>[],
  });

  final List<ShellSurface> surfaces;
  final List<ShellQuickTile> quickTiles;
  final List<ShellSettingsPage> settingsPages;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(shellSettingsProvider);
    final appearance = settings.appearance;
    final accent = ref.watch(
      shellAccentProvider.select((accent) => accent.color),
    );
    final light = appearance.transparencyMode == ShellTransparencyMode.glass
        ? appearance.glass.appearance == ShellGlassAppearance.light
        : appearance.colorSchemePreference.effectiveBrightness ==
              Brightness.light;
    final colors = light ? ShellColorScheme.light : ShellColorScheme.dark;
    final theme = ShellThemeData(
      colors: colors,
      accent: accent,
      fontFamily: appearance.fontFamily,
      cornerRadiusScale: appearance.interfaceCornerRadiusScale,
      windowCornerRadiusScale: appearance.windowCornerRadiusScale,
      panelOpacity: appearance.panelOpacity,
      cardOpacity: appearance.cardOpacity,
      transparencyMode: appearance.transparencyMode,
      backdropBlurLevel: appearance.backdropBlurLevel,
      backdropBlurOpacityThreshold: appearance.backdropBlurOpacityThreshold,
      glass: appearance.glass,
      focusedWindowBorderEnabled: appearance.focusedWindowBorderEnabled,
      focusedWindowOpacity: appearance.focusedWindowOpacity,
      unfocusedWindowOpacity: appearance.unfocusedWindowOpacity,
      liquidAnimations: appearance.liquidAnimations,
    );
    final locked = ref.watch(
      shellControllerProvider.select((state) => state.locked),
    );
    final lockToken = ref.watch(lockFrameRequestProvider);

    return AnimatedShellTheme(
      data: theme,
      duration: Duration(
        milliseconds: (200 * settings.animations.durationScale).round(),
      ),
      child: DenialLocalizationScope(
        locale: settings.localization.localeOverride,
        twentyFourHourClock: settings.localization.twentyFourHourClock,
        child: ShellSettingsPagesBinding(
          pages: settingsPages,
          child: ThorPluginRegistry(
            surfaces: surfaces,
            quickTiles: quickTiles,
            settingsPages: settingsPages,
            child: _ThorEnvironment(
              child: _ThorRuntimeBindings(
                child: _ThorLockFrameAck(
                  locked: locked,
                  token: lockToken,
                  child: _ThorKeyboardScope(
                    child: _ThorPluginActions(
                      child: ShellOverlayHost(
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[const _ThorPanelSurface()],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThorEnvironment extends StatelessWidget {
  const _ThorEnvironment({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = context.shellTheme;
    return MediaQuery(
      data: MediaQueryData.fromView(View.of(context))
          .copyWith(platformBrightness: theme.brightness),
      child: ScrollConfiguration(
        behavior: const _ThorScrollBehavior(),
        child: MobileTextInputPolicy(
          child: TapRegionSurface(child: ShellDefaultTextStyle(child: child)),
        ),
      ),
    );
  }
}

/// Publishes Thor's action catalog and consumes native shortcut invocations.
///
/// The compositor intercepts mapped keys (F15 for AYN) before focused clients,
/// so quick settings still opens from a running app. The Flutter key handler
/// remains as the fallback before this catalog has been published.
class _ThorPluginActions extends ConsumerStatefulWidget {
  const _ThorPluginActions({required this.child});

  final Widget child;

  @override
  ConsumerState<_ThorPluginActions> createState() => _ThorPluginActionsState();
}

class _ThorPluginActionsState extends ConsumerState<_ThorPluginActions> {
  static int _nextGeneration = DateTime.now().microsecondsSinceEpoch;
  static int _activeOwner = 0;

  late final DenialBridge _bridge;
  StreamSubscription<({int generation, String id, int? monitorId})>?
  _subscription;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _bridge = ref.read(denialBridgeProvider);
    _subscription = _bridge.pluginActions.listen((event) {
      if (!mounted || event.generation != _generation) return;
      if (event.id == thorQuickSettingsPluginAction) {
        final recorder = ref.read(thorComboRecorderProvider);
        if (recorder.recording) {
          ref
              .read(thorComboRecorderProvider.notifier)
              .handlePadButton(ThorPadButton.ayn);
        } else {
          ref.read(thorShellControllerProvider.notifier).handleAynButton();
        }
      } else if (event.id == thorHomePluginAction) {
        if (!ref.read(shellControllerProvider).locked) {
          ref
              .read(thorShellControllerProvider.notifier)
              .handleAction(ThorInputAction.home);
        }
      } else if (event.id == thorOptionsPluginAction) {
        ref
            .read(thorShellControllerProvider.notifier)
            .handleAction(ThorInputAction.options);
      } else if (event.id == thorRecentsPluginAction) {
        ref
            .read(thorShellControllerProvider.notifier)
            .handleAction(ThorInputAction.recents);
      } else if (event.id == thorDrawerPluginAction) {
        ref
            .read(thorShellControllerProvider.notifier)
            .handleAction(ThorInputAction.drawer);
      }
    });
    _publish();
  }

  void _publish() {
    _generation = ++_nextGeneration;
    _activeOwner = _generation;
    _bridge.publishPluginActions(_generation, const <Map<String, Object>>[
      <String, Object>{
        'id': thorQuickSettingsPluginAction,
        'label': 'Quick settings',
        'description': 'Open or close the Thor quick settings sheet',
        'provider': 'Denial Thor shell',
      },
      <String, Object>{
        'id': thorHomePluginAction,
        'label': 'Home',
        'description': 'Return the active panel to home',
        'provider': 'Denial Thor shell',
      },
      <String, Object>{
        'id': thorOptionsPluginAction,
        'label': 'Window options',
        'description': 'Open window options for the active app',
        'provider': 'Denial Thor shell',
      },
      <String, Object>{
        'id': thorRecentsPluginAction,
        'label': 'Recents',
        'description': 'Open or close recents',
        'provider': 'Denial Thor shell',
      },
      <String, Object>{
        'id': thorDrawerPluginAction,
        'label': 'Apps',
        'description': 'Open or close the bottom app drawer',
        'provider': 'Denial Thor shell',
      },
    ]);
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    if (_generation != 0 && _activeOwner == _generation) {
      _activeOwner = 0;
      _bridge.publishPluginActions(
        ++_nextGeneration,
        const <Map<String, Object>>[],
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ThorScrollBehavior extends ScrollBehavior {
  const _ThorScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.mouse,
    PointerDeviceKind.unknown,
  };
}

class _ThorRuntimeBindings extends ConsumerStatefulWidget {
  const _ThorRuntimeBindings({required this.child});

  final Widget child;

  @override
  ConsumerState<_ThorRuntimeBindings> createState() =>
      _ThorRuntimeBindingsState();
}

class _ThorRuntimeBindingsState extends ConsumerState<_ThorRuntimeBindings> {
  StreamSubscription<void>? _powerMenuRequests;
  StreamSubscription<DenialShellActionEvent>? _shellActions;
  bool? _markerOwns;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      thorDeviceControlProvider,
      (_, _) {},
      fireImmediately: true,
    );
    ref.listenManual(
      shellSettingsProvider.select(
        (settings) => (settings.layout, settings.appearance.shellScales),
      ),
      (_, _) => _scheduleSync(),
      fireImmediately: true,
    );
    ref.listenManual(thorPanelLayoutsProvider, (_, _) => _scheduleSync());
    ref.listenManual(
      shellSettingsProvider.select((settings) => settings.power),
      (_, power) => _syncPower(power),
      fireImmediately: true,
    );
    // Thor is the handheld's mobile shell: screen-off locks immediately and
    // the other idle timeouts follow the user's power settings. Unplugging
    // switches to the battery timeouts at once.
    ref.listenManual(
      powerSourceProvider,
      (_, _) => _syncPower(ref.read(shellSettingsProvider).power),
    );
    ref.listenManual(
      thorCaffeineEnabledProvider,
      (_, _) => _syncPower(ref.read(shellSettingsProvider).power),
    );
    _powerMenuRequests = ref
        .read(denialBridgeProvider)
        .powerMenuRequests
        .listen((_) {
          if (mounted) {
            ref.read(thorShellControllerProvider.notifier).openPowerMenu();
          }
        });
    _shellActions = ref.read(denialBridgeProvider).shellActions.listen((event) {
      if (!mounted || event.action != DenialShellAction.clientPointerPressed) {
        return;
      }
      final monitorId = event.monitorId;
      if (monitorId != null) {
        ref
            .read(thorShellControllerProvider.notifier)
            .notePanelTouch(monitorId);
      }
    });
    ref.listenManual(thorShellControllerProvider, (_, _) => _syncInputMarker());
    ref.listenManual(
      shellControllerProvider.select(
        (state) => (state.locked, state.foregroundObjectId),
      ),
      (_, _) => _syncInputMarker(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncInputMarker();
    });
  }

  @override
  void dispose() {
    unawaited(_powerMenuRequests?.cancel());
    _powerMenuRequests = null;
    unawaited(_shellActions?.cancel());
    _shellActions = null;
    try {
      final file = File(_inputMarkerPath);
      if (file.existsSync()) file.deleteSync();
    } on Object {
      // The marker is best-effort; a stale file only keeps navigation keys.
    }
    super.dispose();
  }

  String get _inputMarkerPath {
    final runtime = Platform.environment['XDG_RUNTIME_DIR'];
    final directory = runtime == null || runtime.isEmpty
        ? '/run/user/${Platform.environment['UID'] ?? '1001'}'
        : runtime;
    return '$directory/denial-thor-shell-input';
  }

  /// Tell the InputPlumber watcher when shell surfaces own the controller,
  /// so a locked screen, OSK, quick settings or modal uses navigation keys
  /// even over a game or Android window.
  void _syncInputMarker() {
    final thor = ref.read(thorShellControllerProvider);
    final session = ref.read(shellControllerProvider);
    final foreground = session.windowByObjectId(session.foregroundObjectId);
    final owns =
        session.locked ||
        session.foregroundObjectId == null ||
        (foreground != null && thorSystemDialogWindow(foreground)) ||
        thor.focusGroup != null ||
        thor.panels.values.any((panel) => panel.modalOpen || panel.oskVisible);
    if (owns == _markerOwns) return;
    _markerOwns = owns;
    try {
      final file = File(_inputMarkerPath);
      if (owns) {
        // Synchronous on the runtime tmpfs: the watcher must see ownership
        // before the next controller button is pressed.
        file.writeAsStringSync('nav\n', flush: true);
      } else if (file.existsSync()) {
        file.deleteSync();
      }
    } on Object {
      // Best-effort; the watcher falls back to focused-window detection.
    }
  }

  void _syncPower(ShellPowerSettings power) {
    scheduleMicrotask(() {
      if (!mounted) return;
      final source = ref.read(powerSourceProvider);
      final idle = power.idleTimeouts(
        onBattery: source.hasBattery && source.onBattery,
      );
      // Caffeine keeps the session awake: no idle DPMS/suspend and no
      // screen-off lock. The power button still works manually.
      final caffeine = ref.read(thorCaffeineEnabledProvider);
      ref
          .read(denialBridgeProvider)
          .setIdlePolicy(
            powerButtonAction: power.powerButtonAction,
            powerButtonLongPressAction: power.powerButtonLongPressAction,
            // On the handheld, lock is tied to the screen going dark (the
            // power button or the idle DPMS timeout), not a timed unlock.
            lockEnabled: false,
            lockTimeout: Duration(seconds: idle.lockTimeoutSeconds),
            dpmsEnabled: caffeine ? false : idle.dpmsEnabled,
            dpmsTimeout: Duration(seconds: idle.dpmsTimeoutSeconds),
            suspendEnabled: caffeine ? false : idle.suspendEnabled,
            suspendTimeout: Duration(seconds: idle.suspendTimeoutSeconds),
            suspendMode: power.suspendMode,
            idleSleep: power.idleSleep,
            lockAfterScreenOff: !caffeine && power.idleLockEnabled
                ? Duration(seconds: power.screenOffLockDelaySeconds)
                : null,
          );
    });
  }

  void _scheduleSync() {
    scheduleMicrotask(() {
      if (!mounted) return;
      final settings = ref.read(shellSettingsProvider);
      // Thor manages one app per panel with the stacking layout. Guard the
      // desktop-only window layout setting so changing it in Denial Settings
      // cannot switch the compositor to dwindle/scrolling under Thor.
      if (settings.layout.windowLayout != DesktopWindowLayout.stacking) {
        ref
            .read(shellSettingsProvider.notifier)
            .setDesktopWindowLayout(DesktopWindowLayout.stacking);
      }
      final bottom = ref
          .read(thorPanelLayoutsProvider)
          .where((layout) => layout.role == ThorPanelRole.bottom)
          .lastOrNull;
      ref
          .read(displayLayoutProvider.notifier)
          .applyShellConfiguration(
            side: SystemBarSide.hidden,
            outputNames: const <String>[],
            systemBarThickness: 0,
            maximizePadding: 0,
            shellScales: settings.appearance.shellScales,
            desktopPanels: false,
            reservations: <ShellEdgeReservation>[
              if (bottom != null)
                (
                  side: SystemBarSide.top,
                  thickness: thorStatusBarHeight,
                  outputNames: <String>[bottom.outputName],
                ),
            ],
          );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ThorLockFrameAck extends ConsumerStatefulWidget {
  const _ThorLockFrameAck({
    required this.locked,
    required this.token,
    required this.child,
  });

  final bool locked;
  final int token;
  final Widget child;

  @override
  ConsumerState<_ThorLockFrameAck> createState() => _ThorLockFrameAckState();
}

class _ThorLockFrameAckState extends ConsumerState<_ThorLockFrameAck> {
  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant _ThorLockFrameAck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.locked != widget.locked || oldWidget.token != widget.token) {
      _schedule();
    }
  }

  void _schedule() {
    final token = widget.token;
    if (!widget.locked || token == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.locked || widget.token != token) return;
      ref.read(lockFrameRequestProvider.notifier).laidOut(token);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ThorKeyboardScope extends ConsumerStatefulWidget {
  const _ThorKeyboardScope({required this.child});

  final Widget child;

  @override
  ConsumerState<_ThorKeyboardScope> createState() => _ThorKeyboardScopeState();
}

class _ThorKeyboardScopeState extends ConsumerState<_ThorKeyboardScope> {
  static const ThorInputController _input = ThorInputController();
  late final FocusNode _focus;

  @override
  void initState() {
    super.initState();
    _focus = FocusNode(
      debugLabel: 'thor-shell-keyboard',
      onKeyEvent: _handleKey,
    );
    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      ref.read(thorShellControllerProvider.notifier).ensureInitialFocus();
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    _focus.dispose();
    super.dispose();
  }

  /// HardwareKeyboard handlers see every key before focus dispatch, so lock
  /// combo capture and pattern recording work even while an EditableText
  /// owns focus.
  bool _handleGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final padButton = _input.padButtonFor(event.logicalKey);
    if (padButton == null) return false;
    final recorder = ref.read(thorComboRecorderProvider);
    if (recorder.recording) {
      ref.read(thorComboRecorderProvider.notifier).handlePadButton(padButton);
      return true;
    }
    final oskVisible = ref
        .read(thorShellControllerProvider)
        .panels
        .values
        .any((panel) => panel.oskVisible);
    // While the OSK is up the pad operates the keyboard (Steam schema);
    // lock-screen controller-pattern recording would otherwise steal A/X/etc.
    if (oskVisible) return false;
    final auth = ref.read(authenticationProvider);
    if (auth.locked && auth.comboLength > 0 && !auth.rateLimited) {
      ref.read(thorLockComboProvider.notifier).press(padButton);
      return ref.read(thorLockComboProvider).submitted;
    }
    return false;
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final padButton = _input.padButtonFor(event.logicalKey);
    final isDown = event is KeyDownEvent;
    final isDownOrRepeat = isDown || event is KeyRepeatEvent;
    if (ref.read(thorComboRecorderProvider).recording) {
      return KeyEventResult.handled;
    }
    if (isDown && ref.read(thorLockComboProvider).submitted) {
      return KeyEventResult.handled;
    }
    if (isDown) {
      final key = event.logicalKey;
      final menuButton =
          padButton == ThorPadButton.y || key == LogicalKeyboardKey.keyY
          ? ThorPadButton.y
          : padButton == ThorPadButton.x || key == LogicalKeyboardKey.keyX
          ? ThorPadButton.x
          : null;
      if (menuButton != null &&
          ref
              .read(thorShellControllerProvider.notifier)
              .handleWindowMenuPadButton(menuButton)) {
        return KeyEventResult.handled;
      }
    }
    final oskVisible = ref
        .read(thorShellControllerProvider)
        .panels
        .values
        .any((panel) => panel.oskVisible);
    if (oskVisible) {
      // Steam-style OSK pad keys: X Backspace, Y Space, LB Shift,
      // RB Enter, L3 Caps. B (Escape) closes the keyboard below.
      final oskDirect = switch (event.logicalKey) {
        LogicalKeyboardKey.f13 => ShellOskNav.space,
        LogicalKeyboardKey.f16 => ShellOskNav.backspace,
        LogicalKeyboardKey.f19 => ShellOskNav.shift,
        LogicalKeyboardKey.f20 => ShellOskNav.enter,
        LogicalKeyboardKey.f23 => ShellOskNav.caps,
        _ => null,
      };
      if (oskDirect != null) {
        final repeats = oskDirect == ShellOskNav.backspace;
        if (isDown || (repeats && event is KeyRepeatEvent)) {
          ref.read(thorOskPanelControllerProvider).handle(oskDirect);
        }
        return KeyEventResult.handled;
      }
    }
    final action = _input.actionFor(
      event.logicalKey,
      metaPressed: HardwareKeyboard.instance.isMetaPressed,
    );
    if (action == null) {
      return ref.read(authenticationProvider).locked && padButton != null
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    final isAyn = event.logicalKey == LogicalKeyboardKey.f15;
    // Pad arrows and A drive the focused OSK key while the keyboard is up,
    // even when a client or lock field owns text focus.
    final oskAction =
        oskVisible &&
        (action == ThorInputAction.up ||
            action == ThorInputAction.down ||
            action == ThorInputAction.left ||
            action == ThorInputAction.right ||
            action == ThorInputAction.activate);
    final oskBack =
        oskVisible &&
        action == ThorInputAction.back &&
        event.logicalKey == LogicalKeyboardKey.escape;
    // A focused EditableText owns arrows, Enter, Backspace and printable
    // keys. Only the OSK toggle, AYN and pad-driven OSK keys stay with the
    // shell while typing.
    if (!isAyn &&
        !oskAction &&
        !oskBack &&
        action != ThorInputAction.toggleOsk &&
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorStateOfType<EditableTextState>() !=
            null) {
      return KeyEventResult.ignored;
    }
    if (isDownOrRepeat) {
      if (isAyn) {
        if (isDown) {
          ref.read(thorShellControllerProvider.notifier).handleAynButton();
        }
        return KeyEventResult.handled;
      }
      if (action == ThorInputAction.back &&
          !oskBack &&
          !ref.read(shellControllerProvider).locked) {
        final overlay = ref.read(thorSystemOverlayProvider);
        if (overlay != null) {
          ref.read(denialBridgeProvider).navigateBack(overlay);
          return KeyEventResult.handled;
        }
      }
      if (oskAction) {
        final nav = switch (action) {
          ThorInputAction.up => ShellOskNav.up,
          ThorInputAction.down => ShellOskNav.down,
          ThorInputAction.left => ShellOskNav.left,
          ThorInputAction.right => ShellOskNav.right,
          ThorInputAction.activate => ShellOskNav.activate,
          _ => null,
        };
        if (nav != null) {
          final shell = ref.read(thorShellControllerProvider.notifier);
          final visible = ref
              .read(thorShellControllerProvider)
              .controllerFocusVisible;
          if (nav == ShellOskNav.activate && !visible) {
            shell.revealControllerFocus();
            return KeyEventResult.handled;
          }
          if (!visible) shell.revealControllerFocus();
          if (ref.read(thorOskPanelControllerProvider).handle(nav)) {
            return KeyEventResult.handled;
          }
        }
      } else if (oskBack) {
        ref.read(thorShellControllerProvider.notifier).dismissOsk();
        return KeyEventResult.handled;
      }
      ref.read(thorShellControllerProvider.notifier).handleAction(action);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      child: ThorKeyboardFocusScope(node: _focus, child: widget.child),
    );
  }
}

class _ThorPanelSurface extends ConsumerStatefulWidget {
  const _ThorPanelSurface();

  @override
  ConsumerState<_ThorPanelSurface> createState() => _ThorPanelSurfaceState();
}

class _ThorPanelSurfaceState extends ConsumerState<_ThorPanelSurface> {
  final DesktopWindowRevealMountRegistry _revealRegistry =
      DesktopWindowRevealMountRegistry();
  final Map<int, _ThorClosingWindow> _closingWindows =
      <int, _ThorClosingWindow>{};
  final List<int> _pendingReleases = <int>[];
  Map<int, DenialWindow> _previousWindows = const <int, DenialWindow>{};
  int _nextCloseId = 1;
  bool _syncScheduled = false;
  late final DenialBridge _bridge;

  @override
  void initState() {
    super.initState();
    _bridge = ref.read(denialBridgeProvider);
    ref.listenManual(
      thorPanelLayoutsProvider,
      (_, _) => _scheduleSync(),
      fireImmediately: true,
    );
    ref.listenManual(
      shellControllerProvider.select(
        (state) => (state.windowSnapshotSequence, state.foregroundObjectId),
      ),
      (_, _) => _scheduleSync(),
    );
  }

  @override
  void dispose() {
    for (final closing in _closingWindows.values) {
      _bridge.completeWindowClose(closing.window.windowId);
    }
    _closingWindows.clear();
    for (final windowId in _pendingReleases) {
      _bridge.completeWindowClose(windowId);
    }
    _pendingReleases.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final panels = ref.watch(thorPanelLayoutsProvider);
    final windows = ref.watch(
      shellControllerProvider.select((state) => state.openAppWindowsByObjectId),
    );
    ref.watch(
      shellControllerProvider.select(
        (state) => (state.windowSnapshotSequence, state.foregroundObjectId),
      ),
    );
    _detectClosedWindows(panels: panels, windows: windows);
    final presentation = ref.watch(thorPresentationProvider);
    return ThorInputLayoutPublisher(
      child: ColoredBox(
        color: context.shellColors.background,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (panels.isEmpty) const _ThorWaitingForOutputs(),
            for (final entry in presentation.panels)
              Positioned.fromRect(
                key: ValueKey<int>(entry.panel.monitorId),
                rect: entry.panel.rect,
                child: ClipRect(
                  child: ShellInputClip(
                    bounds: entry.panel.rect,
                    child: MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(size: entry.panel.rect.size),
                      child: _ThorPanelScene(
                        presentation: entry,
                        locked: presentation.locked,
                        singlePanel: presentation.panels.length == 1,
                        resizeApps: presentation.resizeApps,
                        revealRegistry: _revealRegistry,
                        closingWindows: <_ThorClosingWindow>[
                          for (final closing in _closingWindows.values)
                            if (closing.monitorId == entry.panel.monitorId)
                              closing,
                        ],
                        onCloseCompleted: _completeClosingWindow,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _detectClosedWindows({
    required List<ThorPanelLayout> panels,
    required Map<int, DenialWindow> windows,
  }) {
    final activeMonitors = <int>{for (final panel in panels) panel.monitorId};
    for (final closing in _closingWindows.values.toList()) {
      if (!activeMonitors.contains(closing.monitorId)) {
        _closingWindows.remove(closing.id);
        _pendingReleases.add(closing.window.windowId);
      }
    }
    final effect = ref.read(shellSettingsProvider).animations.windowCloseEffect;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final thor = ref.read(thorShellControllerProvider);
    for (final previous in _previousWindows.values) {
      if (windows.containsKey(previous.objectId)) continue;
      final monitorId = panels
          .where(
            (panel) =>
                thor.panelFor(panel.monitorId).foregroundObjectId ==
                previous.objectId,
          )
          .map((panel) => panel.monitorId)
          .firstOrNull;
      if (monitorId != null &&
          previous.isUserApp &&
          !previous.suppressAnimations &&
          effect != DesktopWindowCloseEffect.none &&
          !disableAnimations) {
        final id = _nextCloseId++;
        _closingWindows[id] = _ThorClosingWindow(
          id: id,
          monitorId: monitorId,
          window: previous,
          effect: effect,
        );
      } else {
        _pendingReleases.add(previous.windowId);
      }
    }
    _previousWindows = Map<int, DenialWindow>.of(windows);
  }

  void _completeClosingWindow(int closingId) {
    final closing = _closingWindows.remove(closingId);
    if (closing == null) return;
    _bridge.completeWindowClose(closing.window.windowId);
    if (mounted) setState(() {});
  }

  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      final layouts = ref.read(thorPanelLayoutsProvider);
      final shell = ref.read(shellControllerProvider);
      final controller = ref.read(thorShellControllerProvider.notifier);
      controller.syncPanels(layouts);
      controller.syncWindows(
        layouts: layouts,
        windows: shell.openAppWindows,
        foregroundObjectId: shell.foregroundObjectId,
      );
      _revealRegistry.retainOnly(<int>{
        for (final window in shell.openAppWindows) window.objectId,
      });
      for (final windowId in _pendingReleases) {
        _bridge.completeWindowClose(windowId);
      }
      _pendingReleases.clear();
    });
  }
}

class _ThorWaitingForOutputs extends StatelessWidget {
  const _ThorWaitingForOutputs();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        'Waiting for displays',
        style: TextStyle(
          fontSize: 14,
          color: context.shellColors.textSecondary,
        ),
      ),
    );
  }
}

class _ThorClosingWindow {
  const _ThorClosingWindow({
    required this.id,
    required this.monitorId,
    required this.window,
    required this.effect,
  });

  final int id;
  final int monitorId;
  final DenialWindow window;
  final DesktopWindowCloseEffect effect;
}

class _ThorPanelScene extends ConsumerStatefulWidget {
  const _ThorPanelScene({
    required this.presentation,
    required this.locked,
    required this.singlePanel,
    required this.resizeApps,
    required this.revealRegistry,
    required this.closingWindows,
    required this.onCloseCompleted,
  });

  final ThorPanelPresentation presentation;
  final bool locked;
  final bool singlePanel;
  final bool resizeApps;
  ThorPanelLayout get panel => presentation.panel;
  final DesktopWindowRevealMountRegistry revealRegistry;
  final List<_ThorClosingWindow> closingWindows;
  final ValueChanged<int> onCloseCompleted;

  @override
  ConsumerState<_ThorPanelScene> createState() => _ThorPanelSceneState();
}

class _ThorPanelSceneState extends ConsumerState<_ThorPanelScene> {
  late final GlobalKey _frameKey;
  late final FrostedBackdropCapture _backdrop;

  @override
  void initState() {
    super.initState();
    _frameKey = GlobalKey(
      debugLabel: 'thor-panel-frame-${widget.panel.outputName}',
    );
    _backdrop = FrostedBackdropCapture(frame: _frameKey);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _backdrop.configure(
      theme: context.shellTheme,
      pixelRatio: math.min(MediaQuery.devicePixelRatioOf(context), 1.0),
    );
  }

  @override
  void dispose() {
    _backdrop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final panel = widget.panel;
    final realGlass = ref.watch(
      shellSettingsProvider.select(
        (settings) => settings.appearance.appsRealGlass,
      ),
    );
    final presentation = widget.presentation;
    final panelState = presentation.controls;
    final locked = widget.locked;
    final systemOverlay = presentation.dialog;
    final app = presentation.app;
    final foreground = app?.window;
    final keyboard = presentation.keyboard;
    final topInset = thorPanelTopInset(panel);
    final appMotion =
        ref.watch(
          shellLookProvider.select(
            (look) => look.of(ShellMotions.apps) != null,
          ),
        )
        ? ref.watch(appMotionProvider)
        : null;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        final controller = ref.read(thorShellControllerProvider.notifier);
        if (keyboard != null) {
          if (keyboard.contains(event.localPosition)) {
            // The OSK owns this contact; do not move last-touched focus,
            // which would steal keyboard focus from the editor it types to.
            // Touch input also hides the controller focus ring.
            controller.hideControllerFocus();
            return;
          }
          controller.dismissOsk();
        }
        controller.notePanelTouch(panel.monitorId);
      },
      child: ValueListenableBuilder<FrostedBackdrop?>(
        valueListenable: _backdrop,
        builder: (context, backdrop, child) => WindowBackdropCache(
          backdrop: realGlass ? null : backdrop,
          motion: const AlwaysStoppedAnimation<double>(0),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ThorThemeMotion(
                locked: locked,
                homeVisible:
                    panel.role == ThorPanelRole.top && foreground == null,
                lock: ThorLockControls(
                  panel: panel,
                  primary: presentation.primary,
                  singlePanel: widget.singlePanel,
                  keyboardHeight: keyboard?.height ?? 0,
                ),
                departingLock: ThorLockBackdrop(panel: panel),
                scene: child!,
              ),
              if (keyboard != null)
                Positioned.fromRect(
                  rect: keyboard,
                  child: ThorOskLayer(shortcuts: panelState.oskShortcuts),
                ),
            ],
          ),
        ),
        child: Stack(
          key: _frameKey,
          fit: StackFit.expand,
          children: <Widget>[
            Positioned.fill(
              child: _ThorWallpaper(
                output: panel.output,
                onPainted: _backdrop.painted,
              ),
            ),
            if (foreground == null)
              Positioned.fill(child: _ThorPanelScrim(role: panel.role)),
            Positioned.fill(
              child: ThorPanelSurfaceLayer(
                panel: panel,
                primary: presentation.primary,
                foreground: foreground != null,
                locked: locked,
                layer: ShellSurfaceLayer.desktop,
              ),
            ),
            Positioned.fill(
              child: ThorPanelSurfaceLayer(
                panel: panel,
                primary: presentation.primary,
                foreground: foreground != null,
                locked: locked,
                layer: ShellSurfaceLayer.desktopControls,
              ),
            ),
            if (foreground != null)
              Positioned.fill(
                child: TrackedDesktopWindowReveal(
                  key: ValueKey<int>(foreground.objectId),
                  registry: widget.revealRegistry,
                  objectId: foreground.objectId,
                  enabled: foreground.shouldAnimateEntrance,
                  motion: appMotion,
                  child: WindowContentRect(
                    window: foreground,
                    active: presentation.focused,
                    applyBackdrop: true,
                    fitWidth: presentation.fitWidth,
                    fittedSize: app!.frame.size,
                  ),
                ),
              )
            else
              Positioned(
                left: 0,
                right: 0,
                top: topInset,
                bottom: 0,
                child: panel.role == ThorPanelRole.top
                    ? ThorTopHome(panel: panel)
                    : ThorAppGrid(panel: panel),
              ),
            for (final closing in widget.closingWindows)
              Positioned.fill(
                key: ValueKey<String>('thor-closing-${closing.id}'),
                child: DesktopWindowCloseAnimation(
                  effect: closing.effect,
                  seed: Object.hash(closing.window.objectId, closing.id),
                  motion: appMotion,
                  onCompleted: () => widget.onCloseCompleted(closing.id),
                  child: WindowContentRect(
                    window: closing.window,
                    active: false,
                    applyBackdrop: true,
                    fitWidth: widget.resizeApps && closing.window.keyboardInset,
                  ),
                ),
              ),
            if (presentation.backEdges case final strips?)
              Positioned.fill(
                child: ThorBackGestureLayer(
                  strips: strips,
                  onBack: () => ref
                      .read(thorShellControllerProvider.notifier)
                      .navigateBack(panel.monitorId),
                ),
              ),
            if (panel.role == ThorPanelRole.bottom)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: thorStatusBarHeight,
                child: _ThorStatusStrip(panel: panel),
              ),
            if (foreground != null && panelState.windowMenuOpen)
              Positioned(
                left: 0,
                right: 0,
                top: topInset,
                bottom: 0,
                child: ThorWindowMenuOverlay(
                  panel: panel,
                  foreground: foreground,
                ),
              ),
            if (panel.role == ThorPanelRole.bottom && panelState.recentsOpen)
              Positioned(
                left: 0,
                right: 0,
                top: topInset,
                bottom: 0,
                child: ThorRecentsOverlay(panel: panel),
              )
            else if (panel.role == ThorPanelRole.bottom &&
                panelState.drawerOpen &&
                foreground != null)
              Positioned(
                left: 0,
                right: 0,
                top: topInset,
                bottom: 0,
                child: ThorAppDrawerOverlay(panel: panel),
              ),
            if (panel.role == ThorPanelRole.bottom && panelState.settingsOpen)
              Positioned(
                left: 0,
                right: 0,
                top: topInset,
                bottom: 0,
                child: ThorSettingsOverlay(panel: panel),
              ),
            if (panel.role == ThorPanelRole.bottom &&
                panelState.notificationsOpen)
              Positioned(
                left: 0,
                right: 0,
                top: topInset,
                bottom: 0,
                child: ThorNotificationsOverlay(panel: panel),
              ),
            if (panel.role == ThorPanelRole.bottom &&
                panelState.quickSettingsOpen)
              Positioned(
                left: 0,
                right: 0,
                top: topInset,
                bottom: 0,
                child: ThorQuickSettingsOverlay(panel: panel),
              ),
            if (panel.role == ThorPanelRole.bottom &&
                panelState.comboSettingsOpen)
              Positioned(
                left: 0,
                right: 0,
                top: topInset,
                bottom: 0,
                child: ThorComboSettingsOverlay(panel: panel),
              ),
            if (panel.role == ThorPanelRole.bottom && panelState.powerMenuOpen)
              Positioned(
                left: 0,
                right: 0,
                top: topInset,
                bottom: 0,
                child: ThorPowerMenuOverlay(panel: panel),
              ),
            Positioned.fill(
              child: ThorPanelSurfaceLayer(
                panel: panel,
                primary: presentation.primary,
                foreground: foreground != null,
                locked: locked,
                layer: ShellSurfaceLayer.aboveWindows,
              ),
            ),
            if (presentation.primary)
              const Positioned.fill(child: ThorLevelHud()),
            if (systemOverlay != null)
              Positioned.fill(
                child: ThorSystemOverlayLayer(
                  panel: panel,
                  overlay: systemOverlay.window,
                  frame: systemOverlay.frame,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ThorWallpaper extends StatelessWidget {
  const _ThorWallpaper({required this.output, required this.onPainted});

  final DisplayOutput output;
  final ValueChanged<RenderRepaintBoundary> onPainted;

  @override
  Widget build(BuildContext context) {
    return _ThorWallpaperBoundary(
      onPainted: onPainted,
      child: ShellOutputWallpaper(output: output),
    );
  }
}

class _ThorWallpaperBoundary extends SingleChildRenderObjectWidget {
  const _ThorWallpaperBoundary({required this.onPainted, super.child});

  final ValueChanged<RenderRepaintBoundary>? onPainted;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderThorWallpaperBoundary()..onPainted = onPainted;

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) {
    (renderObject as _RenderThorWallpaperBoundary).onPainted = onPainted;
  }
}

class _RenderThorWallpaperBoundary extends RenderRepaintBoundary {
  ValueChanged<RenderRepaintBoundary>? onPainted;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onPainted?.call(this);
  }
}

class _ThorPanelScrim extends StatelessWidget {
  const _ThorPanelScrim({required this.role});

  final ThorPanelRole role;

  @override
  Widget build(BuildContext context) {
    final colors = context.shellColors;
    if (role == ThorPanelRole.top) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              colors.background.withValues(alpha: 0.16),
              colors.background.withValues(alpha: 0.58),
            ],
          ),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow.withValues(alpha: 0.32),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            colors.surfaceContainerLow.withValues(alpha: 0.58),
            colors.background.withValues(alpha: 0.76),
          ],
        ),
      ),
    );
  }
}

class _ThorStatusStrip extends ConsumerWidget {
  const _ThorStatusStrip({required this.panel});

  final ThorPanelLayout panel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final battery = ref.watch(batteryProvider);
    final colors = context.shellColors;
    return Container(
      height: thorStatusBarHeight,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: colors.panelBackground.withValues(alpha: 0.78),
        border: Border(bottom: BorderSide(color: colors.hairlineSoft)),
      ),
      child: Row(
        children: <Widget>[
          Text(
            localizedTime(context, now),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.panelText,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              localizedShortDate(context, now),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w500,
                color: colors.textSecondary,
              ),
            ),
          ),
          StatusCluster(battery: battery, color: colors.panelText, scale: 0.9),
        ],
      ),
    );
  }
}
