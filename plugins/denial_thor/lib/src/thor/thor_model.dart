import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:denial_flutter_sdk/applications.dart';
import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/platform.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/state.dart';

import '../state/reference_shell_metrics.dart';
import 'thor_input.dart';
import 'thor_lock_state.dart';

/// Height of the Thor bottom status strip.
const double thorStatusBarHeight = 34.0;

/// AYN single press opens quick settings; a second press inside this window
/// toggles the on-screen keyboard instead.
const Duration thorAynDoublePressWindow = Duration(milliseconds: 320);

/// Top inset reserved by the bottom status strip; the top panel is full
/// content with no shell bar.
double thorPanelTopInset(ThorPanelLayout panel) =>
    panel.role == ThorPanelRole.bottom ? thorStatusBarHeight : 0.0;

/// Shell plugin option holding newline-separated desktop ids that launch on
/// the bottom screen.
const String thorBottomDefaultAppsOption = 'denial_thor.bottomDefaultApps';

/// Desktop application ids configured to open on the bottom screen by
/// default. Apps are never pinned: Move still sends any live window away.
final thorBottomDefaultAppsProvider = Provider<Set<String>>((ref) {
  final raw = ref.watch(
    shellSettingsProvider.select(
      (settings) => settings.plugins.values[thorBottomDefaultAppsOption],
    ),
  );
  if (raw is! String || raw.isEmpty) return const <String>{};
  return Set<String>.unmodifiable(
    raw.split('\n').map((id) => id.trim()).where((id) => id.isNotEmpty),
  );
});

void toggleThorBottomDefaultApp(WidgetRef ref, String appId) {
  final next = Set<String>.of(ref.read(thorBottomDefaultAppsProvider));
  if (!next.add(appId)) next.remove(appId);
  ref
      .read(shellSettingsProvider.notifier)
      .setPluginOption(
        thorBottomDefaultAppsOption,
        (next.toList()..sort()).join('\n'),
      );
}

/// Shell plugin option holding whether Caffeine is keeping the idle policy
/// from blanking, sleeping or locking the session.
const String thorCaffeineOption = 'denial_thor.caffeine';

/// Whether the Caffeine quick-settings tile is on.
final thorCaffeineEnabledProvider = Provider<bool>((ref) {
  final raw = ref.watch(
    shellSettingsProvider.select(
      (settings) => settings.plugins.values[thorCaffeineOption],
    ),
  );
  return raw == true;
});

void toggleThorCaffeine(WidgetRef ref) {
  final next = !ref.read(thorCaffeineEnabledProvider);
  ref
      .read(shellSettingsProvider.notifier)
      .setPluginOption(thorCaffeineOption, next);
}

/// One-time migration flag that removed historical gaps from the shared
/// home layout's first top-screen pages.
const String thorTopHomeCompactedOption = 'denial_thor.topHomeCompacted';

String thorWindowMenuGroup(int monitorId) => 'window-menu:$monitorId';
String thorRecentsGroup(int monitorId) => 'recents:$monitorId';
String thorSettingsGroup(int monitorId) => 'settings:$monitorId';
String thorQuickSettingsGroup(int monitorId) => 'quick-settings:$monitorId';
String thorNotificationsGroup(int monitorId) => 'notifications:$monitorId';
String thorPowerMenuGroup(int monitorId) => 'power-menu:$monitorId';
String thorComboSettingsGroup(int monitorId) => 'combo-settings:$monitorId';
String thorDrawerGroup(int monitorId) => 'drawer:$monitorId';

/// Denial's own dialog window (Polkit, Access, AppChooser), rendered as the
/// shell's system overlay instead of as a regular app on a panel.
bool thorSystemDialogWindow(DenialWindow window) =>
    window.isUserApp && window.pinned && window.appId.startsWith('dev.denial.');

/// One built-in panel's role in the Thor composition.
enum ThorPanelRole { top, bottom }

/// An output selected for the Thor composition, in scene coordinates.
@immutable
class ThorPanelLayout {
  const ThorPanelLayout({required this.output, required this.role});

  final DisplayOutput output;
  final ThorPanelRole role;

  int get monitorId => output.monitorId;
  String get outputName => output.name;
  Rect get rect => output.logicalRect;

  @override
  bool operator ==(Object other) =>
      other is ThorPanelLayout &&
      other.role == role &&
      other.output.monitorId == output.monitorId &&
      other.output.name == output.name &&
      other.output.logicalRect == output.logicalRect &&
      other.output.pixelSize == output.pixelSize &&
      other.output.scale == output.scale &&
      other.output.refreshRate == output.refreshRate &&
      other.output.activeWorkspace == output.activeWorkspace;

  @override
  int get hashCode => Object.hash(
    role,
    output.monitorId,
    output.name,
    output.logicalRect,
    output.pixelSize,
    output.scale,
    output.refreshRate,
    output.activeWorkspace,
  );
}

bool _isInternalPanel(String name) =>
    name.startsWith('DSI-') ||
    name.startsWith('eDP-') ||
    name.startsWith('LVDS-');

/// The built-in panels Thor draws, ordered top then bottom.
///
/// Internal connector identity keeps each panel's role across repositioning
/// and disconnects. Other hardware retains a geometric fallback for development.
final thorPanelLayoutsProvider = Provider<List<ThorPanelLayout>>((ref) {
  final layout = ref.watch(displayLayoutProvider);
  return resolveThorPanels(layout?.outputs ?? const <DisplayOutput>[]);
});

List<ThorPanelLayout> resolveThorPanels(Iterable<DisplayOutput> available) {
  final outputs = <DisplayOutput>[
    for (final output in available)
      if (!output.inputOnly) output,
  ];
  final top = outputs.where((output) => output.name == 'DSI-2').firstOrNull;
  final bottom = outputs.where((output) => output.name == 'DSI-1').firstOrNull;
  if (top != null || bottom != null) {
    return List<ThorPanelLayout>.unmodifiable([
      if (top != null) ThorPanelLayout(output: top, role: ThorPanelRole.top),
      if (bottom != null)
        ThorPanelLayout(output: bottom, role: ThorPanelRole.bottom),
    ]);
  }
  final internal = <DisplayOutput>[
    for (final output in outputs)
      if (_isInternalPanel(output.name)) output,
  ];
  final selected = (internal.isEmpty ? outputs : internal).toList()
    ..sort((left, right) {
      final byTop = left.logicalRect.top.compareTo(right.logicalRect.top);
      if (byTop != 0) return byTop;
      return left.logicalRect.left.compareTo(right.logicalRect.left);
    });
  return List<ThorPanelLayout>.unmodifiable(<ThorPanelLayout>[
    for (var index = 0; index < selected.length && index < 2; index++)
      ThorPanelLayout(
        output: selected[index],
        role: index == 0 ? ThorPanelRole.top : ThorPanelRole.bottom,
      ),
  ]);
}

/// The stock mobile OSK shape (`osk.split`, `osk.height`) shared by the
/// bottom-panel keyboard and the native keyboard region report.
final thorOskShapeProvider = Provider<OskShape>((ref) {
  final (split, height) = ref.watch(
    shellSettingsProvider.select(
      (settings) => (settings.osk.split, settings.osk.height),
    ),
  );
  return (split: split, height: height);
});

/// Height of the Thor OSK sheet inside [panelSize], using the stock mobile
/// keyboard geometry adapted to the panel's logical size.
double thorOskHeight(
  Size panelSize, {
  required bool shortcuts,
  OskShape shape = (split: true, height: 1.0),
}) => ReferenceShellMetrics.edgePanelHeight(
  panelSize,
  shortcuts: shortcuts,
  shape: shape,
);

/// The OSK sheet's local rect inside its bottom panel.
Rect thorOskLocalRect(
  Size panelSize, {
  required bool shortcuts,
  OskShape shape = (split: true, height: 1.0),
}) {
  final height = thorOskHeight(panelSize, shortcuts: shortcuts, shape: shape);
  return Rect.fromLTWH(0, panelSize.height - height, panelSize.width, height);
}

/// Per-panel presentation state, keyed by monitor id.
@immutable
class ThorPanelState {
  const ThorPanelState({
    required this.monitorId,
    this.foregroundObjectId,
    this.drawerOpen = false,
    this.recentsOpen = false,
    this.quickSettingsOpen = false,
    this.notificationsOpen = false,
    this.powerMenuOpen = false,
    this.comboSettingsOpen = false,
    this.oskVisible = false,
    this.oskShortcuts = false,
    this.windowMenuOpen = false,
    this.settingsOpen = false,
    this.selectedTiles = const <String>{},
    this.touchCount = 0,
  });

  final int monitorId;
  final int? foregroundObjectId;
  final bool drawerOpen;
  final bool recentsOpen;
  final bool quickSettingsOpen;
  final bool notificationsOpen;
  final bool powerMenuOpen;
  final bool comboSettingsOpen;
  final bool oskVisible;
  final bool oskShortcuts;
  final bool windowMenuOpen;
  final bool settingsOpen;
  final Set<String> selectedTiles;
  final int touchCount;

  /// True while a shell modal owns this panel over its app or home content.
  bool get modalOpen =>
      windowMenuOpen ||
      settingsOpen ||
      recentsOpen ||
      quickSettingsOpen ||
      notificationsOpen ||
      powerMenuOpen ||
      comboSettingsOpen ||
      (drawerOpen && foregroundObjectId != null);

  ThorPanelState copyWith({
    int? foregroundObjectId,
    bool clearForegroundObjectId = false,
    bool? drawerOpen,
    bool? recentsOpen,
    bool? quickSettingsOpen,
    bool? notificationsOpen,
    bool? powerMenuOpen,
    bool? comboSettingsOpen,
    bool? oskVisible,
    bool? oskShortcuts,
    bool? windowMenuOpen,
    bool? settingsOpen,
    Set<String>? selectedTiles,
    int? touchCount,
  }) {
    return ThorPanelState(
      monitorId: monitorId,
      foregroundObjectId: clearForegroundObjectId
          ? null
          : foregroundObjectId ?? this.foregroundObjectId,
      drawerOpen: drawerOpen ?? this.drawerOpen,
      recentsOpen: recentsOpen ?? this.recentsOpen,
      quickSettingsOpen: quickSettingsOpen ?? this.quickSettingsOpen,
      notificationsOpen: notificationsOpen ?? this.notificationsOpen,
      powerMenuOpen: powerMenuOpen ?? this.powerMenuOpen,
      comboSettingsOpen: comboSettingsOpen ?? this.comboSettingsOpen,
      oskVisible: oskVisible ?? this.oskVisible,
      oskShortcuts: oskShortcuts ?? this.oskShortcuts,
      windowMenuOpen: windowMenuOpen ?? this.windowMenuOpen,
      settingsOpen: settingsOpen ?? this.settingsOpen,
      selectedTiles: selectedTiles ?? this.selectedTiles,
      touchCount: touchCount ?? this.touchCount,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ThorPanelState &&
      other.monitorId == monitorId &&
      other.foregroundObjectId == foregroundObjectId &&
      other.drawerOpen == drawerOpen &&
      other.recentsOpen == recentsOpen &&
      other.quickSettingsOpen == quickSettingsOpen &&
      other.notificationsOpen == notificationsOpen &&
      other.powerMenuOpen == powerMenuOpen &&
      other.comboSettingsOpen == comboSettingsOpen &&
      other.oskVisible == oskVisible &&
      other.oskShortcuts == oskShortcuts &&
      other.windowMenuOpen == windowMenuOpen &&
      other.settingsOpen == settingsOpen &&
      setEquals(other.selectedTiles, selectedTiles) &&
      other.touchCount == touchCount;

  @override
  int get hashCode => Object.hash(
    monitorId,
    foregroundObjectId,
    Object.hash(
      drawerOpen,
      recentsOpen,
      quickSettingsOpen,
      notificationsOpen,
      powerMenuOpen,
      comboSettingsOpen,
      oskVisible,
      oskShortcuts,
      windowMenuOpen,
      settingsOpen,
      touchCount,
    ),
    Object.hashAllUnordered(selectedTiles),
  );
}

/// Whole-session Thor shell state: per-panel state plus the focused semantic
/// control and the last touched panel.
@immutable
class ThorShellState {
  const ThorShellState({
    this.panels = const <int, ThorPanelState>{},
    this.focusedControlId,
    this.controllerFocusVisible = false,
    this.focusGroup,
    this.lastTouchedMonitorId,
  });

  final Map<int, ThorPanelState> panels;
  final String? focusedControlId;

  /// Whether the controller focus ring is shown. Hidden until the controller
  /// navigates or activates, and hidden again on touch input.
  final bool controllerFocusVisible;

  /// When non-null, focus traversal is limited to targets in this modal group.
  final String? focusGroup;
  final int? lastTouchedMonitorId;

  ThorPanelState panelFor(int monitorId) =>
      panels[monitorId] ?? ThorPanelState(monitorId: monitorId);

  ThorShellState copyWith({
    Map<int, ThorPanelState>? panels,
    String? focusedControlId,
    bool clearFocusedControlId = false,
    bool? controllerFocusVisible,
    String? focusGroup,
    bool clearFocusGroup = false,
    int? lastTouchedMonitorId,
  }) {
    return ThorShellState(
      panels: panels ?? this.panels,
      focusedControlId: clearFocusedControlId
          ? null
          : focusedControlId ?? this.focusedControlId,
      controllerFocusVisible:
          controllerFocusVisible ?? this.controllerFocusVisible,
      focusGroup: clearFocusGroup ? null : focusGroup ?? this.focusGroup,
      lastTouchedMonitorId: lastTouchedMonitorId ?? this.lastTouchedMonitorId,
    );
  }
}

final thorShellControllerProvider =
    NotifierProvider<ThorShellController, ThorShellState>(
      ThorShellController.new,
    );

/// Focus/input state and per-panel state for the Thor composition.
///
/// The controller is intentionally independent from the reference phone/desk
/// controller: panel state is keyed by the compositor's monitor id, and focus
/// is a semantic target list rather than a widget-order assumption.
class ThorShellController extends Notifier<ThorShellState> {
  final Map<String, ThorFocusTarget> _focusTargets =
      <String, ThorFocusTarget>{};
  final List<ThorPanelLayout> _layouts = <ThorPanelLayout>[];
  final Set<int> _dismissedObjectIds = <int>{};
  bool _focusCheckScheduled = false;
  bool _focusUserChosen = false;
  StreamSubscription<DenialTextInputState>? _textInputSubscription;
  Timer? _oskAutoCloseTimer;
  Timer? _aynPressTimer;
  DenialTextInputState? _lastTextInput;
  bool _oskAutoOpened = false;
  int? _reportedOskHeight;
  ({int? monitorId})? _lockFocus;
  final Set<String> _legacyTextInputAppIds = <String>{};

  @override
  ThorShellState build() {
    final bridge = ref.watch(denialBridgeProvider);
    ref.listen<OskShape>(thorOskShapeProvider, (_, _) => _syncOskMotion());
    _lockFocus = null;
    _textInputSubscription?.cancel();
    _lastTextInput = bridge.currentTextInputState;
    _textInputSubscription = bridge.textInputStates.listen(
      _handleTextInputState,
    );
    ref.listen<bool>(shellControllerProvider.select((state) => state.locked), (
      previous,
      locked,
    ) {
      if (previous == locked) return;
      if (locked) {
        _enterLock();
      } else {
        _leaveLock();
      }
    });
    ref.onDispose(() {
      _oskAutoCloseTimer?.cancel();
      _oskAutoCloseTimer = null;
      _aynPressTimer?.cancel();
      _aynPressTimer = null;
      unawaited(_textInputSubscription?.cancel());
      _textInputSubscription = null;
    });
    return const ThorShellState();
  }

  void _handleTextInputState(DenialTextInputState input) {
    final previous = _lastTextInput;
    _lastTextInput = input;
    if (previous != null &&
        previous.active == input.active &&
        previous.inputPanelVisible == input.inputPanelVisible &&
        previous.legacy == input.legacy &&
        previous.activationSerial == input.activationSerial) {
      return;
    }
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    // Xwayland and other protocol-less clients report every touch as a
    // legacy text-input request. Only terminals use the compatibility
    // keyboard; other clients leave the OSK closed unless explicitly opened.
    if (input.legacy && !_usesLegacyTextInput()) {
      _oskAutoCloseTimer?.cancel();
      _oskAutoCloseTimer = null;
      _hideOsk(notify: false);
      return;
    }
    final activationChanged =
        previous == null || previous.activationSerial != input.activationSerial;
    final locked = ref.read(shellControllerProvider).locked;
    // Prefer the compositor's panel flag; also recover when a new editor
    // activation arrives with a stale panel flag (the intermittent "OSK never
    // comes back" case). Never auto-open the lock screen keyboard this way:
    // locked controller patterns need the pad to stay with the lock.
    final wantsKeyboard =
        input.active &&
        (input.inputPanelVisible || (activationChanged && !locked));
    if (wantsKeyboard) {
      _oskAutoCloseTimer?.cancel();
      _oskAutoCloseTimer = null;
      _oskAutoOpened = true;
      if (!state.panelFor(bottom).oskVisible) {
        _setOskVisible(true, closeOverlays: true);
      }
      return;
    }
    if (!_oskAutoOpened) return;
    _oskAutoCloseTimer?.cancel();
    _oskAutoCloseTimer = Timer(const Duration(milliseconds: 160), () {
      _oskAutoCloseTimer = null;
      if (!ref.mounted) return;
      if (!_oskAutoOpened) return;
      if (!state.panelFor(bottom).oskVisible) return;
      _oskAutoOpened = false;
      _setOskVisible(false);
    });
  }

  bool _usesLegacyTextInput() {
    final shell = ref.read(shellControllerProvider);
    final objectId = shell.foregroundObjectId;
    final window = objectId == null ? null : shell.windowByObjectId(objectId);
    if (window == null || !window.isUserApp || window.minimized) return false;
    final appId = AppLaunchRequest.normalizeAppId(window.appId);
    if (appId.isEmpty) return false;
    if (_legacyTextInputAppIds.contains(appId)) return true;
    final grid = ref.read(homeGridControllerProvider).value;
    final launcher = ref.read(appLauncherProvider);
    for (final item in grid?.apps ?? const <HomeGridItem>[]) {
      final app = item.app;
      if (app == null || !launcher.usesLegacyTextInput(app)) continue;
      if (launcher
          .expectedWindowAppIds(app)
          .any((id) => AppLaunchRequest.normalizeAppId(id) == appId)) {
        return true;
      }
    }
    return false;
  }

  void _registerLegacyTextInputApp(DesktopApp app) {
    final launcher = ref.read(appLauncherProvider);
    if (!launcher.usesLegacyTextInput(app)) return;
    _legacyTextInputAppIds.addAll(
      launcher
          .expectedWindowAppIds(app)
          .map(AppLaunchRequest.normalizeAppId)
          .where((identity) => identity.isNotEmpty),
    );
  }

  void _syncOskMotion() {
    final bottom = _bottomPanelMonitorId();
    final panel = bottom == null ? null : state.panelFor(bottom);
    final layout = bottom == null
        ? null
        : _layouts.where((layout) => layout.monitorId == bottom).firstOrNull;
    final visible = panel?.oskVisible ?? false;
    final height = visible && layout != null
        ? thorOskHeight(
            layout.rect.size,
            shortcuts: panel?.oskShortcuts ?? false,
            shape: ref.read(thorOskShapeProvider),
          ).round()
        : 0;
    if (height == _reportedOskHeight) return;
    _reportedOskHeight = height;
    ref
        .read(denialBridgeProvider)
        .reportKeyboardPanelMotion(height, Duration.zero);
  }

  void _setOskVisible(bool visible, {bool closeOverlays = false}) {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    final panel = state.panelFor(bottom);
    updatePanel(
      bottom,
      (current) => current.copyWith(
        oskVisible: visible,
        quickSettingsOpen: visible ? false : current.quickSettingsOpen,
        notificationsOpen: visible ? false : current.notificationsOpen,
        settingsOpen: visible ? false : current.settingsOpen,
        recentsOpen: visible && closeOverlays ? false : current.recentsOpen,
        drawerOpen: visible && closeOverlays ? false : current.drawerOpen,
        powerMenuOpen: visible ? false : current.powerMenuOpen,
        comboSettingsOpen: visible ? false : current.comboSettingsOpen,
        windowMenuOpen: visible && closeOverlays
            ? false
            : current.windowMenuOpen,
      ),
    );
    if (visible && closeOverlays) {
      final group = state.focusGroup;
      if (group != null &&
          (group.startsWith('recents:$bottom') ||
              group.startsWith('drawer:$bottom') ||
              group.startsWith('window-menu:$bottom') ||
              group.startsWith('quick-settings:$bottom') ||
              group.startsWith('notifications:$bottom') ||
              group.startsWith('settings:$bottom') ||
              group.startsWith('power-menu:$bottom') ||
              group.startsWith('combo-settings:$bottom') ||
              group.startsWith('folder:$bottom'))) {
        state = state.copyWith(
          clearFocusGroup: true,
          clearFocusedControlId: true,
        );
        _scheduleFocusCheck();
      }
    }
    if (panel.oskVisible != visible ||
        panel.oskShortcuts != state.panelFor(bottom).oskShortcuts) {
      _syncOskMotion();
    }
  }

  void _hideOsk({required bool notify}) {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    final panel = state.panelFor(bottom);
    if (!panel.oskVisible) {
      _oskAutoOpened = false;
      return;
    }
    if (notify) {
      final input = _lastTextInput;
      if (input != null && input.active) {
        ref
            .read(denialBridgeProvider)
            .dismissKeyboardPanel(input.activationSerial);
        final focus = FocusManager.instance.primaryFocus;
        if (focus?.context?.findAncestorStateOfType<EditableTextState>() !=
            null) {
          focus!.unfocus(
            disposition: UnfocusDisposition.previouslyFocusedChild,
          );
        }
      }
    }
    _oskAutoOpened = false;
    _oskAutoCloseTimer?.cancel();
    _oskAutoCloseTimer = null;
    _setOskVisible(false);
  }

  void dismissOsk() => _hideOsk(notify: true);

  /// System Back for the app on [monitorId]. With the keyboard up, Back
  /// dismisses it as dragging the keyboard panel closed does; otherwise it
  /// goes to the panel's app window, as Android's Back gesture does.
  bool navigateBack(int monitorId) {
    if (ref.read(shellControllerProvider).locked) return false;
    final panel = state.panelFor(monitorId);
    if (panel.oskVisible) {
      dismissOsk();
      return true;
    }
    final window = _foregroundWindow(monitorId);
    if (window == null) return false;
    ref.read(denialBridgeProvider).navigateBack(window);
    return true;
  }

  /// AYN single press toggles quick settings; two presses within
  /// [thorAynDoublePressWindow] toggle the OSK. The single press waits out
  /// the double-press window so a double-press never flashes quick settings.
  void handleAynButton() {
    final pending = _aynPressTimer;
    if (pending != null) {
      pending.cancel();
      _aynPressTimer = null;
      handleAction(ThorInputAction.toggleOsk);
      return;
    }
    _aynPressTimer = Timer(thorAynDoublePressWindow, () {
      _aynPressTimer = null;
      if (!ref.mounted) return;
      toggleQuickSettings();
    });
  }

  void toggleOsk() {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    if (state.panelFor(bottom).oskVisible) {
      dismissOsk();
    } else {
      _oskAutoOpened = false;
      _setOskVisible(true, closeOverlays: true);
    }
  }

  void setOskShortcuts(bool shown) {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    final panel = state.panelFor(bottom);
    if (panel.oskShortcuts == shown) return;
    updatePanel(bottom, (current) => current.copyWith(oskShortcuts: shown));
    _syncOskMotion();
  }

  void syncPanels(List<ThorPanelLayout> layouts) {
    _layouts
      ..clear()
      ..addAll(layouts);
    final current = state.panels;
    final next = <int, ThorPanelState>{
      for (final layout in layouts)
        layout.monitorId:
            current[layout.monitorId] ??
            ThorPanelState(monitorId: layout.monitorId),
    };
    if (!_samePanels(current, next)) {
      state = state.copyWith(
        panels: Map<int, ThorPanelState>.unmodifiable(next),
      );
    }
    if (ref.read(shellControllerProvider).locked) {
      final focus = _lockFocus;
      if (focus == null) {
        _enterLock();
        return;
      }
      final monitorId = _bottomPanelMonitorId() ?? _topPanelMonitorId();
      if (focus.monitorId != monitorId) {
        _lockFocus = (monitorId: monitorId);
        state = state.copyWith(
          focusGroup: monitorId == null ? null : thorLockGroup(monitorId),
          clearFocusGroup: monitorId == null,
          clearFocusedControlId: true,
        );
      }
    }
    _syncOskMotion();
    _scheduleFocusCheck();
  }

  /// Reconciles each panel's foreground from the compositor's authoritative
  /// window snapshot and focus. A panel shows at most one app; another app
  /// focused on the same panel replaces it, while the other panel keeps its
  /// own foreground untouched.
  void syncWindows({
    required List<ThorPanelLayout> layouts,
    required List<DenialWindow> windows,
    required int? foregroundObjectId,
  }) {
    if (layouts.isEmpty) return;
    final byId = <int, DenialWindow>{
      for (final window in windows) window.objectId: window,
    };
    _dismissedObjectIds.removeWhere((id) => !byId.containsKey(id));
    final focused = foregroundObjectId == null
        ? null
        : byId[foregroundObjectId];
    final focusedUsable =
        focused != null &&
        focused.isUserApp &&
        !focused.minimized &&
        !thorSystemDialogWindow(focused);
    final next = Map<int, ThorPanelState>.of(state.panels);
    var changed = false;
    final bridge = ref.read(denialBridgeProvider);
    for (final layout in layouts) {
      final monitorId = layout.monitorId;
      final panel = next[monitorId] ?? ThorPanelState(monitorId: monitorId);
      final currentId = panel.foregroundObjectId;
      final current = currentId == null ? null : byId[currentId];
      final currentVisible =
          current != null &&
          current.isUserApp &&
          !current.minimized &&
          current.monitorId == monitorId &&
          !thorSystemDialogWindow(current);
      int? targetId;
      final focusedHere =
          focusedUsable &&
          focused.monitorId == monitorId &&
          !_dismissedObjectIds.contains(focused.objectId);
      if (focusedHere) {
        _dismissedObjectIds.remove(focused.objectId);
        targetId = focused.objectId;
        if (currentVisible && current.objectId != focused.objectId) {
          // Single-window-per-panel: the app being replaced minimizes on this
          // panel only.
          bridge.minimizeWindow(current);
        }
      } else if (currentVisible) {
        targetId = current.objectId;
      } else {
        final candidates = windows
            .where(
              (window) =>
                  window.isUserApp &&
                  !window.minimized &&
                  window.monitorId == monitorId &&
                  !thorSystemDialogWindow(window) &&
                  !_dismissedObjectIds.contains(window.objectId),
            )
            .toList(growable: false);
        if (candidates.isNotEmpty) {
          targetId = candidates.last.objectId;
        }
      }
      var nextPanel = panel;
      if (panel.foregroundObjectId != targetId) {
        nextPanel = nextPanel.copyWith(
          foregroundObjectId: targetId,
          clearForegroundObjectId: targetId == null,
        );
      }
      if (targetId == null && panel.windowMenuOpen) {
        nextPanel = nextPanel.copyWith(windowMenuOpen: false);
      }
      if (!identical(nextPanel, panel)) {
        next[monitorId] = nextPanel;
        changed = true;
        if (targetId == null &&
            state.focusGroup == thorWindowMenuGroup(monitorId)) {
          state = state.copyWith(
            clearFocusGroup: true,
            clearFocusedControlId: true,
          );
        }
      }
    }
    if (changed) {
      state = state.copyWith(
        panels: Map<int, ThorPanelState>.unmodifiable(next),
      );
      _scheduleFocusCheck();
    }
  }

  DenialWindow? _foregroundWindow(int monitorId) {
    final id = state.panelFor(monitorId).foregroundObjectId;
    if (id == null) return null;
    final window = ref.read(shellControllerProvider).windowByObjectId(id);
    if (window == null ||
        !window.isUserApp ||
        window.minimized ||
        thorSystemDialogWindow(window) ||
        window.monitorId != monitorId) {
      return null;
    }
    return window;
  }

  int? _topPanelMonitorId() {
    return _layouts
            .where((layout) => layout.role == ThorPanelRole.top)
            .firstOrNull
            ?.monitorId ??
        _layouts.firstOrNull?.monitorId;
  }

  int? _bottomPanelMonitorId() {
    return _layouts
        .where((layout) => layout.role == ThorPanelRole.bottom)
        .lastOrNull
        ?.monitorId;
  }

  int? _launchTargetFor(String appId, int? monitorId) {
    if (monitorId != null) return monitorId;
    if (ref.read(thorBottomDefaultAppsProvider).contains(appId)) {
      final bottom = _bottomPanelMonitorId();
      if (bottom != null) return bottom;
    }
    return _topPanelMonitorId();
  }

  /// Opens Denial Settings through the normal top-panel launch policy.
  Future<void> launchSettingsApp() async {
    closeQuickSettings();
    closeSettings();
    closeNotifications();
    final grid = ref.read(homeGridControllerProvider).value;
    final app = grid?.apps
        .map((item) => item.app)
        .whereType<DesktopApp>()
        .where((app) {
          final id = app.id.toLowerCase();
          final wmClass = app.startupWmClass?.toLowerCase();
          return id.startsWith('org.denialwm.settings') ||
              wmClass == 'org.denialwm.settings';
        })
        .firstOrNull;
    if (app != null) {
      await launchApp(app, monitorId: _topPanelMonitorId());
      return;
    }
    ref.read(denialBridgeProvider).launchApplication(const <String>[
      'denial-settings',
    ], monitorId: _topPanelMonitorId());
  }

  /// Launches [app] on [monitorId], on the bottom when its launch-default
  /// setting says so, else on the top. A running instance is focused/restored
  /// where it currently lives.
  Future<bool> launchApp(DesktopApp app, {int? monitorId}) async {
    final launcher = ref.read(appLauncherProvider);
    final shell = ref.read(shellControllerProvider);
    _registerLegacyTextInputApp(app);
    ref
        .read(applicationRecentsProvider.notifier)
        .record(desktopApplicationRecentId(app.id));
    final running = launcher.findOpenWindow(app, shell.openAppWindows);
    if (running != null) {
      _dismissedObjectIds.remove(running.objectId);
      ref.read(shellControllerProvider.notifier).focusWindow(running);
      return true;
    }
    final target = _launchTargetFor(app.id, monitorId);
    if (target == null) return false;
    state = state.copyWith(lastTouchedMonitorId: target);
    return launcher.launch(app, monitorId: target);
  }

  /// Launches a home-grid item (desktop or built-in Flutter application).
  Future<bool> launchHomeItem(HomeGridItem item, {int? monitorId}) async {
    final app = item.app;
    if (app != null) return launchApp(app, monitorId: monitorId);
    final local = item.localApp;
    if (local == null) return false;
    ref
        .read(applicationRecentsProvider.notifier)
        .record(localApplicationRecentId(local.id));
    final shell = ref.read(shellControllerProvider);
    for (final window in shell.openAppWindows) {
      if (window.isLocalFlutter && window.appId == local.id) {
        _dismissedObjectIds.remove(window.objectId);
        ref.read(shellControllerProvider.notifier).focusWindow(window);
        return true;
      }
    }
    final target = _launchTargetFor(local.id, monitorId);
    final layout = target == null
        ? null
        : _layouts.where((layout) => layout.monitorId == target).firstOrNull;
    if (layout == null) return false;
    state = state.copyWith(lastTouchedMonitorId: target);
    return ref
        .read(localFlutterApplicationLauncherProvider)
        .launch(local.id, availableBounds: Offset.zero & layout.rect.size);
  }

  void _enterGroup(String group) {
    state = state.copyWith(
      focusGroup: group,
      clearFocusedControlId: true,
      controllerFocusVisible: false,
    );
    _scheduleFocusCheck();
  }

  void _leaveGroupIf(String group) {
    if (state.focusGroup != group) return;
    state = state.copyWith(
      clearFocusGroup: true,
      clearFocusedControlId: true,
      controllerFocusVisible: false,
    );
    _scheduleFocusCheck();
  }

  void _leaveGroupsForMonitor(int monitorId) {
    final group = state.focusGroup;
    if (group == null || !group.endsWith(':$monitorId')) return;
    state = state.copyWith(
      clearFocusGroup: true,
      clearFocusedControlId: true,
      controllerFocusVisible: false,
    );
    _scheduleFocusCheck();
  }

  /// Opens or closes the window-management menu for [monitorId]'s app.
  void toggleWindowMenu(int monitorId) {
    if (ref.read(shellControllerProvider).locked) return;
    final panel = state.panelFor(monitorId);
    if (panel.windowMenuOpen) {
      closeWindowMenu(monitorId);
      return;
    }
    final foreground = panel.foregroundObjectId;
    if (foreground == null || _foregroundWindow(monitorId) == null) return;
    _dismissedObjectIds.remove(foreground);
    updatePanel(
      monitorId,
      (current) => current.copyWith(
        windowMenuOpen: true,
        drawerOpen: false,
        recentsOpen: false,
        settingsOpen: false,
        quickSettingsOpen: false,
        notificationsOpen: false,
        comboSettingsOpen: false,
        oskVisible: false,
      ),
    );
    _enterGroup(thorWindowMenuGroup(monitorId));
  }

  void closeWindowMenu(int monitorId) {
    updatePanel(monitorId, (panel) => panel.copyWith(windowMenuOpen: false));
    _leaveGroupIf(thorWindowMenuGroup(monitorId));
  }

  /// Handles the face-button shortcuts while the window menu is open:
  /// Y sends the app to the other panel, X closes it.
  bool handleWindowMenuPadButton(ThorPadButton button) {
    final group = state.focusGroup;
    if (group == null) return false;
    final split = group.lastIndexOf(':');
    if (split <= 0 || group.substring(0, split) != 'window-menu') {
      return false;
    }
    final monitorId = int.tryParse(group.substring(split + 1));
    if (monitorId == null) return false;
    switch (button) {
      case ThorPadButton.y:
        sendPanelAppToOtherPanel(monitorId);
        return true;
      case ThorPadButton.x:
        closePanelApp(monitorId);
        return true;
      default:
        return false;
    }
  }

  /// Sends the app on [monitorId] to [targetMonitorId] from the window menu.
  void movePanelAppTo(int monitorId, int targetMonitorId) {
    final window = _foregroundWindow(monitorId);
    if (window == null || monitorId == targetMonitorId) return;
    closeWindowMenu(monitorId);
    _dismissedObjectIds.remove(window.objectId);
    state = state.copyWith(lastTouchedMonitorId: targetMonitorId);
    ref
        .read(denialBridgeProvider)
        .moveWindowToOutput(window, monitorId: targetMonitorId);
  }

  /// Sends the app shown on [monitorId] to the other built-in panel.
  void sendPanelAppToOtherPanel(int monitorId) {
    final target = _layouts
        .where((layout) => layout.monitorId != monitorId)
        .firstOrNull;
    if (target == null) return;
    movePanelAppTo(monitorId, target.monitorId);
  }

  /// Opens or closes Thor's launch-default settings on the bottom panel.
  void toggleSettings() {
    if (ref.read(shellControllerProvider).locked) return;
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    final panel = state.panelFor(bottom);
    if (panel.settingsOpen) {
      closeSettings();
      return;
    }
    updatePanel(
      bottom,
      (current) => current.copyWith(
        settingsOpen: true,
        recentsOpen: false,
        drawerOpen: false,
        windowMenuOpen: false,
        quickSettingsOpen: false,
        notificationsOpen: false,
        powerMenuOpen: false,
        comboSettingsOpen: false,
        oskVisible: false,
      ),
    );
    _enterGroup(thorSettingsGroup(bottom));
  }

  void closeSettings() {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    updatePanel(bottom, (panel) => panel.copyWith(settingsOpen: false));
    _leaveGroupIf(thorSettingsGroup(bottom));
  }

  /// Opens or closes the bottom-pinned quick settings sheet.
  void toggleQuickSettings() {
    if (ref.read(shellControllerProvider).locked) return;
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    if (state.panelFor(bottom).quickSettingsOpen) {
      closeQuickSettings();
      return;
    }
    if (state.panelFor(bottom).oskVisible) {
      dismissOsk();
    }
    updatePanel(
      bottom,
      (current) => current.copyWith(
        quickSettingsOpen: true,
        oskVisible: false,
        recentsOpen: false,
        drawerOpen: false,
        settingsOpen: false,
        notificationsOpen: false,
        windowMenuOpen: false,
        comboSettingsOpen: false,
      ),
    );
    _enterGroup(thorQuickSettingsGroup(bottom));
  }

  void closeQuickSettings() {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    if (!state.panelFor(bottom).quickSettingsOpen) return;
    final power = ref.read(sessionPowerProvider.notifier);
    power.cancelConfirmation();
    power.clearError();
    updatePanel(bottom, (panel) => panel.copyWith(quickSettingsOpen: false));
    _leaveGroupIf(thorQuickSettingsGroup(bottom));
  }

  /// Opens the notification center on the bottom panel and acknowledges the
  /// history after showing it.
  void openNotifications() {
    if (ref.read(shellControllerProvider).locked) return;
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    if (state.panelFor(bottom).notificationsOpen) return;
    if (state.panelFor(bottom).oskVisible) dismissOsk();
    final notifications = ref.read(desktopNotificationsProvider);
    final controller = ref.read(desktopNotificationsProvider.notifier);
    for (final id in notifications.bannerQueue) {
      controller.hideBanner(id);
    }
    controller.markAllRead();
    updatePanel(
      bottom,
      (current) => current.copyWith(
        notificationsOpen: true,
        quickSettingsOpen: false,
        recentsOpen: false,
        drawerOpen: false,
        settingsOpen: false,
        windowMenuOpen: false,
        powerMenuOpen: false,
        comboSettingsOpen: false,
        oskVisible: false,
      ),
    );
    _enterGroup(thorNotificationsGroup(bottom));
  }

  void closeNotifications() {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    if (!state.panelFor(bottom).notificationsOpen) return;
    updatePanel(bottom, (panel) => panel.copyWith(notificationsOpen: false));
    _leaveGroupIf(thorNotificationsGroup(bottom));
  }

  void toggleNotifications() {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    if (state.panelFor(bottom).notificationsOpen) {
      closeNotifications();
    } else {
      openNotifications();
    }
  }

  /// Opens the handheld power menu on the bottom panel after a power-button
  /// long press. It is a modal sheet with its own focus group.
  void openPowerMenu() {
    if (ref.read(shellControllerProvider).locked) return;
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    if (state.panelFor(bottom).powerMenuOpen) return;
    if (state.panelFor(bottom).oskVisible) dismissOsk();
    final power = ref.read(sessionPowerProvider.notifier);
    power.cancelConfirmation();
    power.clearError();
    unawaited(power.refresh());
    updatePanel(
      bottom,
      (current) => current.copyWith(
        powerMenuOpen: true,
        quickSettingsOpen: false,
        notificationsOpen: false,
        recentsOpen: false,
        drawerOpen: false,
        settingsOpen: false,
        windowMenuOpen: false,
        comboSettingsOpen: false,
        oskVisible: false,
      ),
    );
    _enterGroup(thorPowerMenuGroup(bottom));
  }

  void closePowerMenu() {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    if (!state.panelFor(bottom).powerMenuOpen) return;
    final power = ref.read(sessionPowerProvider.notifier);
    power.cancelConfirmation();
    power.clearError();
    updatePanel(bottom, (panel) => panel.copyWith(powerMenuOpen: false));
    _leaveGroupIf(thorPowerMenuGroup(bottom));
  }

  void openComboSettings() {
    if (ref.read(shellControllerProvider).locked) return;
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    if (state.panelFor(bottom).comboSettingsOpen) return;
    if (state.panelFor(bottom).oskVisible) dismissOsk();
    updatePanel(
      bottom,
      (current) => current.copyWith(
        comboSettingsOpen: true,
        quickSettingsOpen: false,
        notificationsOpen: false,
        recentsOpen: false,
        drawerOpen: false,
        settingsOpen: false,
        windowMenuOpen: false,
        powerMenuOpen: false,
        oskVisible: false,
      ),
    );
    _enterGroup(thorComboSettingsGroup(bottom));
  }

  void closeComboSettings() {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    updatePanel(bottom, (panel) => panel.copyWith(comboSettingsOpen: false));
    _leaveGroupIf(thorComboSettingsGroup(bottom));
  }

  void _enterLock() {
    _oskAutoOpened = false;
    _hideOsk(notify: false);
    final monitorId = _bottomPanelMonitorId() ?? _topPanelMonitorId();
    _lockFocus = (monitorId: monitorId);
    final panels = Map<int, ThorPanelState>.of(state.panels);
    for (final entry in state.panels.entries) {
      panels[entry.key] = entry.value.copyWith(
        quickSettingsOpen: false,
        notificationsOpen: false,
        powerMenuOpen: false,
        comboSettingsOpen: false,
        recentsOpen: false,
        drawerOpen: false,
        settingsOpen: false,
        windowMenuOpen: false,
        oskVisible: false,
      );
    }
    final group = monitorId == null ? null : thorLockGroup(monitorId);
    state = state.copyWith(
      panels: Map<int, ThorPanelState>.unmodifiable(panels),
      focusGroup: group,
      clearFocusGroup: group == null,
      clearFocusedControlId: true,
    );
    ref.read(thorLockPinProvider.notifier).reset();
    _scheduleFocusCheck();
  }

  void _leaveLock() {
    _lockFocus = null;
    ref.read(thorLockPinProvider.notifier).reset();
    state = state.copyWith(clearFocusGroup: true, clearFocusedControlId: true);
    _scheduleFocusCheck();
  }

  /// Opens or closes the stock recents layer on the bottom panel.
  void toggleRecents() {
    if (ref.read(shellControllerProvider).locked) return;
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    final panel = state.panelFor(bottom);
    if (panel.recentsOpen) {
      closeRecents();
      return;
    }
    updatePanel(
      bottom,
      (current) => current.copyWith(
        recentsOpen: true,
        drawerOpen: false,
        settingsOpen: false,
        windowMenuOpen: false,
        quickSettingsOpen: false,
        notificationsOpen: false,
        powerMenuOpen: false,
        comboSettingsOpen: false,
        oskVisible: false,
      ),
    );
    _enterGroup(thorRecentsGroup(bottom));
  }

  void closeRecents() {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    updatePanel(bottom, (panel) => panel.copyWith(recentsOpen: false));
    _leaveGroupIf(thorRecentsGroup(bottom));
  }

  /// Opens or closes the app drawer over an app on the bottom panel.
  void toggleDrawer() {
    if (ref.read(shellControllerProvider).locked) return;
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    final panel = state.panelFor(bottom);
    if (panel.foregroundObjectId == null) {
      // On bottom home the drawer is already the shell layer; focus its first
      // app for keyboard navigation.
      _closeTransient();
      _focusFirstOnMonitor(bottom);
      return;
    }
    if (panel.drawerOpen) {
      closeDrawer();
      return;
    }
    updatePanel(
      bottom,
      (current) => current.copyWith(
        drawerOpen: true,
        recentsOpen: false,
        settingsOpen: false,
        windowMenuOpen: false,
        quickSettingsOpen: false,
        notificationsOpen: false,
        powerMenuOpen: false,
        comboSettingsOpen: false,
        oskVisible: false,
      ),
    );
    _enterGroup(thorDrawerGroup(bottom));
  }

  void closeDrawer() {
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    updatePanel(bottom, (panel) => panel.copyWith(drawerOpen: false));
    _leaveGroupIf(thorDrawerGroup(bottom));
  }

  /// Focuses/restores a window chosen in recents where it currently lives.
  void openFromRecents(DenialWindow window) {
    final bottom = _bottomPanelMonitorId();
    if (bottom != null) {
      updatePanel(
        bottom,
        (panel) => panel.copyWith(recentsOpen: false, drawerOpen: false),
      );
      _leaveGroupIf(thorRecentsGroup(bottom));
    }
    _dismissedObjectIds.remove(window.objectId);
    state = state.copyWith(lastTouchedMonitorId: window.monitorId);
    ref.read(shellControllerProvider.notifier).focusWindow(window);
  }

  /// Marks a card swiped out of recents so the snapshot cannot resurrect it
  /// while its close is in flight.
  void leaveRecentsWindow(DenialWindow window) {
    _dismissedObjectIds.add(window.objectId);
  }

  /// Closes a window dismissed from recents; the card itself unmounts once the
  /// compositor drops the window.
  void closeRecentsWindow(DenialWindow window) {
    _dismissedObjectIds.add(window.objectId);
    final shell = ref.read(shellControllerProvider);
    final remaining = shell.openAppWindows
        .where(
          (candidate) =>
              candidate.objectId != window.objectId &&
              !_dismissedObjectIds.contains(candidate.objectId),
        )
        .length;
    final shellController = ref.read(shellControllerProvider.notifier);
    shellController.releaseWindowFocus(window);
    shellController.closeWindow(window);
    if (remaining == 0) {
      final bottom = _bottomPanelMonitorId();
      if (bottom != null) {
        updatePanel(bottom, (panel) => panel.copyWith(recentsOpen: false));
        _leaveGroupIf(thorRecentsGroup(bottom));
      }
    }
  }

  /// Leaves the app on [monitorId] running in the background and shows this
  /// panel's home. Other panels are untouched.
  void goHome(int monitorId) {
    final bottom = _bottomPanelMonitorId();
    if (bottom != null && state.panelFor(bottom).oskVisible) {
      dismissOsk();
    }
    final window = _foregroundWindow(monitorId);
    updatePanel(
      monitorId,
      (panel) => panel.copyWith(
        clearForegroundObjectId: true,
        windowMenuOpen: false,
        recentsOpen: false,
        settingsOpen: false,
        drawerOpen: false,
        quickSettingsOpen: false,
        notificationsOpen: false,
        comboSettingsOpen: false,
        oskVisible: false,
      ),
    );
    _leaveGroupsForMonitor(monitorId);
    if (window == null) return;
    _dismissedObjectIds.add(window.objectId);
    ref.read(shellControllerProvider.notifier).releaseWindowFocus(window);
    if (!window.minimized) {
      ref.read(denialBridgeProvider).minimizeWindow(window);
    }
  }

  /// Closes the app shown on [monitorId] only.
  void closePanelApp(int monitorId) {
    final bottom = _bottomPanelMonitorId();
    if (bottom != null && state.panelFor(bottom).oskVisible) {
      dismissOsk();
    }
    final window = _foregroundWindow(monitorId);
    updatePanel(
      monitorId,
      (panel) => panel.copyWith(
        windowMenuOpen: false,
        recentsOpen: false,
        settingsOpen: false,
        drawerOpen: false,
        quickSettingsOpen: false,
        notificationsOpen: false,
        comboSettingsOpen: false,
      ),
    );
    _leaveGroupsForMonitor(monitorId);
    if (window == null) return;
    _dismissedObjectIds.add(window.objectId);
    final shell = ref.read(shellControllerProvider.notifier);
    shell.releaseWindowFocus(window);
    shell.closeWindow(window);
  }

  bool _layoutContains(int monitorId) =>
      _layouts.isEmpty ||
      _layouts.any((layout) => layout.monitorId == monitorId);

  void registerFocusTarget({
    required String id,
    required int monitorId,
    required String label,
    required VoidCallback onActivate,
    Rect? bounds,
    String? group,
  }) {
    _focusTargets[id] = ThorFocusTarget(
      id: id,
      monitorId: monitorId,
      label: label,
      onActivate: onActivate,
      bounds: bounds,
      group: group,
    );
    _scheduleFocusCheck();
  }

  void updateFocusTarget({
    required String id,
    required int monitorId,
    required String label,
    required VoidCallback onActivate,
    Rect? bounds,
    String? group,
  }) {
    final target = _focusTargets[id];
    if (target == null) {
      registerFocusTarget(
        id: id,
        monitorId: monitorId,
        label: label,
        onActivate: onActivate,
        bounds: bounds,
        group: group,
      );
      return;
    }
    target
      ..monitorId = monitorId
      ..label = label
      ..onActivate = onActivate
      ..group = group;
    if (bounds != null) target.bounds = bounds;
    _scheduleFocusCheck();
  }

  void removeFocusTarget(String id) {
    if (_focusTargets.remove(id) == null) return;
    if (state.focusedControlId == id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!ref.mounted) return;
        if (state.focusedControlId == id) {
          state = state.copyWith(clearFocusedControlId: true);
        }
        _ensureFocus();
      });
    } else {
      _scheduleFocusCheck();
    }
  }

  void ensureInitialFocus() => _ensureFocus();

  void focusControl(String id, {bool reveal = false}) {
    final target = _focusTargets[id];
    if (target == null || !_isTargetAvailable(target)) return;
    _focusUserChosen = true;
    final visible = reveal || state.controllerFocusVisible;
    if (state.focusedControlId == id &&
        state.controllerFocusVisible == visible) {
      return;
    }
    state = state.copyWith(
      focusedControlId: id,
      controllerFocusVisible: visible,
    );
  }

  /// Reveals the controller focus ring after a controller navigation event.
  void revealControllerFocus() {
    if (state.controllerFocusVisible) return;
    state = state.copyWith(controllerFocusVisible: true);
  }

  /// Hides the controller focus ring after touch input without changing which
  /// control owns focus.
  void hideControllerFocus() {
    if (!state.controllerFocusVisible) return;
    state = state.copyWith(controllerFocusVisible: false);
  }

  void notePanelTouch(int monitorId) {
    final panel = state.panelFor(monitorId);
    final panels = Map<int, ThorPanelState>.of(state.panels)
      ..[monitorId] = panel.copyWith(touchCount: panel.touchCount + 1);
    state = state.copyWith(
      panels: Map<int, ThorPanelState>.unmodifiable(panels),
      lastTouchedMonitorId: monitorId,
      controllerFocusVisible: false,
    );
  }

  void updatePanel(
    int monitorId,
    ThorPanelState Function(ThorPanelState current) update,
  ) {
    final panels = Map<int, ThorPanelState>.of(state.panels);
    panels[monitorId] = update(
      panels[monitorId] ?? ThorPanelState(monitorId: monitorId),
    );
    state = state.copyWith(
      panels: Map<int, ThorPanelState>.unmodifiable(panels),
    );
  }

  void toggleTile(int monitorId, String tileId) {
    updatePanel(monitorId, (panel) {
      final selected = Set<String>.of(panel.selectedTiles);
      if (!selected.add(tileId)) selected.remove(tileId);
      return panel.copyWith(selectedTiles: selected);
    });
  }

  void activateFocused() {
    final id = state.focusedControlId;
    if (!state.controllerFocusVisible) {
      revealControllerFocus();
      return;
    }
    if (id == null) return;
    final target = _focusTargets[id];
    if (target == null || !_isTargetAvailable(target)) return;
    target.onActivate();
  }

  void moveFocus(ThorFocusDirection direction) {
    _focusUserChosen = true;
    final reveal = !state.controllerFocusVisible;
    final currentId = state.focusedControlId;
    final current = currentId == null ? null : _focusTargets[currentId];
    if (current == null || !_isTargetAvailable(current)) {
      _ensureFocus();
      if (reveal) state = state.copyWith(controllerFocusVisible: true);
      return;
    }
    final currentBounds = current.bounds;
    if (currentBounds == null) {
      _moveByOrder(direction, current.id);
      if (reveal) state = state.copyWith(controllerFocusVisible: true);
      return;
    }
    final origin = currentBounds.center;
    ThorFocusTarget? bestOverlap;
    var bestOverlapScore = double.infinity;
    ThorFocusTarget? bestOther;
    var bestOtherScore = double.infinity;
    for (final target in _focusTargets.values) {
      if (target.id == current.id || !_isTargetAvailable(target)) {
        continue;
      }
      final bounds = target.bounds;
      if (bounds == null) continue;
      final targetCenter = bounds.center;
      final dx = targetCenter.dx - origin.dx;
      final dy = targetCenter.dy - origin.dy;
      final horizontal =
          direction == ThorFocusDirection.left ||
          direction == ThorFocusDirection.right;
      final primary = horizontal ? dx : dy;
      final cross = (horizontal ? dy : dx).abs();
      final inDirection = switch (direction) {
        ThorFocusDirection.left => primary < -1,
        ThorFocusDirection.right => primary > 1,
        ThorFocusDirection.up => primary < -1,
        ThorFocusDirection.down => primary > 1,
      };
      if (!inDirection) continue;
      final candidateRange = horizontal
          ? (bounds.top, bounds.bottom)
          : (bounds.left, bounds.right);
      final currentRange = horizontal
          ? (currentBounds.top, currentBounds.bottom)
          : (currentBounds.left, currentBounds.right);
      final overlaps =
          candidateRange.$1 < currentRange.$2 &&
          currentRange.$1 < candidateRange.$2;
      final primaryDistance = primary.abs();
      if (overlaps) {
        final score = primaryDistance + cross * 0.25;
        if (score < bestOverlapScore) {
          bestOverlapScore = score;
          bestOverlap = target;
        }
      } else {
        final score = primaryDistance + cross * 2.5;
        if (score < bestOtherScore) {
          bestOtherScore = score;
          bestOther = target;
        }
      }
    }
    final best = bestOverlap ?? bestOther;
    if (best != null) {
      state = state.copyWith(
        focusedControlId: best.id,
        controllerFocusVisible: true,
      );
    } else {
      _moveByOrder(direction, current.id);
      if (reveal) state = state.copyWith(controllerFocusVisible: true);
    }
  }

  void handleAction(ThorInputAction action) {
    _focusUserChosen = true;
    if (ref.read(shellControllerProvider).locked) {
      switch (action) {
        case ThorInputAction.up:
          moveFocus(ThorFocusDirection.up);
        case ThorInputAction.down:
          moveFocus(ThorFocusDirection.down);
        case ThorInputAction.left:
          moveFocus(ThorFocusDirection.left);
        case ThorInputAction.right:
          moveFocus(ThorFocusDirection.right);
        case ThorInputAction.activate:
          activateFocused();
        case ThorInputAction.back:
          final bottom = _bottomPanelMonitorId();
          if (bottom != null && state.panelFor(bottom).oskVisible) {
            dismissOsk();
          } else {
            ref.read(thorLockPinProvider.notifier).backspace();
          }
        case ThorInputAction.toggleOsk:
          final bottom = _bottomPanelMonitorId();
          if (bottom != null && state.panelFor(bottom).oskVisible) {
            dismissOsk();
          }
        case ThorInputAction.quickSettings ||
            ThorInputAction.options ||
            ThorInputAction.home ||
            ThorInputAction.recents ||
            ThorInputAction.drawer:
          break;
      }
      return;
    }
    switch (action) {
      case ThorInputAction.up:
        moveFocus(ThorFocusDirection.up);
      case ThorInputAction.down:
        moveFocus(ThorFocusDirection.down);
      case ThorInputAction.left:
        moveFocus(ThorFocusDirection.left);
      case ThorInputAction.right:
        moveFocus(ThorFocusDirection.right);
      case ThorInputAction.activate:
        activateFocused();
      case ThorInputAction.back:
        final bottom = _bottomPanelMonitorId();
        if (bottom != null && state.panelFor(bottom).oskVisible) {
          dismissOsk();
        } else if (!_closeActiveOverlay()) {
          _closeTransient();
        }
      case ThorInputAction.toggleOsk:
        toggleOsk();
      case ThorInputAction.quickSettings:
        toggleQuickSettings();
      case ThorInputAction.options:
        _openWindowMenuForActiveApp();
      case ThorInputAction.home:
        _goHomeFromButton();
      case ThorInputAction.recents:
        toggleRecents();
      case ThorInputAction.drawer:
        toggleDrawer();
    }
  }

  bool _isTargetAvailable(ThorFocusTarget target) {
    if (!_layoutContains(target.monitorId)) return false;
    if (target.group != state.focusGroup) return false;
    if (state.focusGroup == null) {
      final bottom = _bottomPanelMonitorId();
      if (bottom != null && target.monitorId != bottom) return false;
    }
    return true;
  }

  /// Physical Home: dismiss shell overlays, return the top panel's app to its
  /// home surface, then the bottom panel's on the next press, and focus the
  /// bottom app surface.
  void _goHomeFromButton() {
    _closeTransient();
    final bottom = _bottomPanelMonitorId();
    if (bottom == null) return;
    final top = _topPanelMonitorId();
    int? target;
    if (top != null && _foregroundWindow(top) != null) {
      target = top;
    } else if (_foregroundWindow(bottom) != null) {
      target = bottom;
    } else {
      target = _layouts
          .where((layout) => _foregroundWindow(layout.monitorId) != null)
          .firstOrNull
          ?.monitorId;
    }
    if (target != null) goHome(target);
    _focusFirstOnMonitor(bottom);
  }

  void _openWindowMenuForActiveApp() {
    int? monitorId;
    // The compositor's foreground app decides which panel's window the menu
    // manages. Shell focus rings and last-touched state can lag behind an
    // app focused from another panel, such as an Android app on the bottom.
    final shell = ref.read(shellControllerProvider);
    if (shell.openAppWindows.any(thorSystemDialogWindow)) return;
    final focusedWindow = shell.windowByObjectId(shell.foregroundObjectId);
    if (focusedWindow != null &&
        focusedWindow.isUserApp &&
        !focusedWindow.minimized &&
        _foregroundWindow(focusedWindow.monitorId) != null) {
      monitorId = focusedWindow.monitorId;
    }
    if (monitorId == null) {
      final focusedId = state.focusedControlId;
      final focused = focusedId == null ? null : _focusTargets[focusedId];
      if (focused != null && _foregroundWindow(focused.monitorId) != null) {
        monitorId = focused.monitorId;
      }
    }
    if (monitorId == null) {
      final touched = state.lastTouchedMonitorId;
      if (touched != null && _foregroundWindow(touched) != null) {
        monitorId = touched;
      }
    }
    monitorId ??= _layouts
        .where((layout) => _foregroundWindow(layout.monitorId) != null)
        .firstOrNull
        ?.monitorId;
    if (monitorId == null) return;
    toggleWindowMenu(monitorId);
  }

  bool _closeActiveOverlay() {
    final group = state.focusGroup;
    if (group == null) return false;
    final split = group.lastIndexOf(':');
    if (split <= 0) return false;
    final prefix = group.substring(0, split);
    final monitorId = int.tryParse(group.substring(split + 1));
    if (monitorId == null) return false;
    switch (prefix) {
      case 'window-menu':
        closeWindowMenu(monitorId);
      case 'recents':
        closeRecents();
      case 'settings':
        closeSettings();
      case 'quick-settings':
        closeQuickSettings();
      case 'notifications':
        closeNotifications();
      case 'power-menu':
        closePowerMenu();
      case 'combo-settings':
        closeComboSettings();
      case 'drawer':
        closeDrawer();
      default:
        return false;
    }
    return true;
  }

  void _ensureFocus() {
    if (!ref.mounted) return;
    final currentId = state.focusedControlId;
    final current = currentId == null ? null : _focusTargets[currentId];
    final candidates =
        _focusTargets.values.where(_isTargetAvailable).toList(growable: false)
          ..sort(_compareReadingOrder);
    if (!_focusUserChosen) {
      final preferred = candidates
          .where((target) => target.id.contains('.drawer.'))
          .toList(growable: false);
      if (preferred.isNotEmpty) {
        if (state.focusedControlId != preferred.first.id) {
          state = state.copyWith(focusedControlId: preferred.first.id);
        }
        return;
      }
    }
    if (current != null && _isTargetAvailable(current)) return;
    if (candidates.isEmpty) {
      if (currentId != null) {
        state = state.copyWith(clearFocusedControlId: true);
      }
      return;
    }
    state = state.copyWith(focusedControlId: candidates.first.id);
  }

  void _scheduleFocusCheck() {
    if (_focusCheckScheduled) return;
    _focusCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusCheckScheduled = false;
      if (!ref.mounted) return;
      _ensureFocus();
    });
    // Registering targets can happen in a post-frame callback after the
    // frame already ended; make sure the queued check gets a frame to run.
    WidgetsBinding.instance.scheduleFrame();
  }

  void _moveByOrder(ThorFocusDirection direction, String currentId) {
    final ordered =
        _focusTargets.values.where(_isTargetAvailable).toList(growable: false)
          ..sort(_compareReadingOrder);
    if (ordered.isEmpty) return;
    final index = ordered.indexWhere((target) => target.id == currentId);
    final delta = switch (direction) {
      ThorFocusDirection.left || ThorFocusDirection.up => -1,
      ThorFocusDirection.right || ThorFocusDirection.down => 1,
    };
    final nextIndex = (index < 0 ? 0 : index + delta).clamp(
      0,
      ordered.length - 1,
    );
    state = state.copyWith(focusedControlId: ordered[nextIndex].id);
  }

  int _panelOrder(int monitorId) {
    final index = _layouts.indexWhere(
      (layout) => layout.monitorId == monitorId,
    );
    return index < 0 ? _layouts.length : index;
  }

  int _compareReadingOrder(ThorFocusTarget left, ThorFocusTarget right) {
    final panel = _panelOrder(left.monitorId)
        .compareTo(_panelOrder(right.monitorId));
    if (panel != 0) return panel;
    final lb = left.bounds;
    final rb = right.bounds;
    if (lb != null && rb != null) {
      final top = lb.top.compareTo(rb.top);
      if (top != 0) return top;
      final leftEdge = lb.left.compareTo(rb.left);
      if (leftEdge != 0) return leftEdge;
    }
    return left.id.compareTo(right.id);
  }

  void _closeTransient() {
    final bottom = _bottomPanelMonitorId();
    if (bottom != null && state.panelFor(bottom).oskVisible) {
      dismissOsk();
    }
    final panels = <int, ThorPanelState>{};
    for (final entry in state.panels.entries) {
      panels[entry.key] = entry.value.copyWith(
        drawerOpen: false,
        recentsOpen: false,
        quickSettingsOpen: false,
        notificationsOpen: false,
        powerMenuOpen: false,
        comboSettingsOpen: false,
        oskVisible: false,
        windowMenuOpen: false,
        settingsOpen: false,
      );
    }
    state = state.copyWith(
      panels: Map<int, ThorPanelState>.unmodifiable(panels),
      clearFocusGroup: true,
      clearFocusedControlId: true,
      controllerFocusVisible: false,
    );
    _scheduleFocusCheck();
  }

  void _focusFirstOnMonitor(int monitorId) {
    final targets =
        _focusTargets.values
            .where(
              (target) =>
                  _isTargetAvailable(target) && target.monitorId == monitorId,
            )
            .toList(growable: false)
          ..sort(_compareReadingOrder);
    if (targets.isNotEmpty) {
      state = state.copyWith(focusedControlId: targets.first.id);
    }
  }

  static bool _samePanels(
    Map<int, ThorPanelState> left,
    Map<int, ThorPanelState> right,
  ) {
    if (left.length != right.length) return false;
    for (final entry in left.entries) {
      if (right[entry.key] != entry.value) return false;
    }
    return true;
  }
}

class ThorFocusTarget {
  ThorFocusTarget({
    required this.id,
    required this.monitorId,
    required this.label,
    required this.onActivate,
    this.bounds,
    this.group,
  });

  final String id;
  int monitorId;
  String label;
  VoidCallback onActivate;
  Rect? bounds;
  String? group;
}

enum ThorFocusDirection { up, down, left, right }
