import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/settings.dart';

import 'thor_led.dart';

const String _perfBinary = '/usr/bin/pocknix-perf';
const String _fanBinary = '/usr/bin/pocknix-fan-mode';
const String _ledHelper = '/usr/bin/denial-thor-led';
const String _ledConfigPath = '/etc/pocknix/led.json';
const String _fanModePath = '/var/lib/pocknix/fan-mode';
const String _ledClassPath = '/sys/class/leds';

const List<String> thorFanModes = <String>['quiet', 'moderate', 'performance'];

const Object _unset = Object();

@immutable
class ThorDeviceControlState {
  const ThorDeviceControlState({
    this.performanceProfile,
    this.performanceProfiles = const <String>[],
    this.performanceAvailable = false,
    this.performanceBusy = false,
    this.fanMode,
    this.fanAvailable = false,
    this.fanBusy = false,
    this.led = ThorLedConfig.defaults,
    this.ledAvailable = false,
    this.ledHelperAvailable = false,
    this.ledBusy = false,
  });

  final String? performanceProfile;
  final List<String> performanceProfiles;
  final bool performanceAvailable;
  final bool performanceBusy;

  final String? fanMode;
  final bool fanAvailable;
  final bool fanBusy;

  final ThorLedConfig led;
  final bool ledAvailable;
  final bool ledHelperAvailable;
  final bool ledBusy;

  bool get ledReady => ledAvailable && ledHelperAvailable;

  ThorDeviceControlState copyWith({
    Object? performanceProfile = _unset,
    List<String>? performanceProfiles,
    bool? performanceAvailable,
    bool? performanceBusy,
    Object? fanMode = _unset,
    bool? fanAvailable,
    bool? fanBusy,
    ThorLedConfig? led,
    bool? ledAvailable,
    bool? ledHelperAvailable,
    bool? ledBusy,
  }) => ThorDeviceControlState(
    performanceProfile: identical(performanceProfile, _unset)
        ? this.performanceProfile
        : performanceProfile as String?,
    performanceProfiles: performanceProfiles ?? this.performanceProfiles,
    performanceAvailable: performanceAvailable ?? this.performanceAvailable,
    performanceBusy: performanceBusy ?? this.performanceBusy,
    fanMode: identical(fanMode, _unset) ? this.fanMode : fanMode as String?,
    fanAvailable: fanAvailable ?? this.fanAvailable,
    fanBusy: fanBusy ?? this.fanBusy,
    led: led ?? this.led,
    ledAvailable: ledAvailable ?? this.ledAvailable,
    ledHelperAvailable: ledHelperAvailable ?? this.ledHelperAvailable,
    ledBusy: ledBusy ?? this.ledBusy,
  );
}

final thorDeviceControlProvider =
    NotifierProvider<ThorDeviceControlController, ThorDeviceControlState>(
      ThorDeviceControlController.new,
    );

/// Uses Pocknix's own controls: `pocknix-perf` for clock profiles,
/// `pocknix-fan-mode` for the fan curve, and Pocknix's LED config format
/// through the promptless `denial-thor-led` helper.
class ThorDeviceControlController extends Notifier<ThorDeviceControlState> {
  Timer? _ledApplyTimer;
  ThorLedConfig? _pendingLed;
  bool _syncingLedOptions = false;

  @override
  ThorDeviceControlState build() {
    ref.listen<ShellSettings>(shellSettingsProvider, (previous, next) {
      if (_syncingLedOptions || previous == null) return;
      final before = thorLedOptionValuesFromSettings(previous);
      final after = thorLedOptionValuesFromSettings(next);
      if (mapEquals(before, after)) return;
      _scheduleLedApply(thorLedConfigFromSettings(next));
    });
    ref.onDispose(() {
      _ledApplyTimer?.cancel();
      _ledApplyTimer = null;
    });
    scheduleMicrotask(() {
      if (!ref.mounted) return;
      unawaited(refresh());
    });
    return const ThorDeviceControlState();
  }

  Future<void> refresh() async {
    await Future.wait<void>(<Future<void>>[
      _refreshPerformance(),
      _refreshFan(),
      _refreshLed(),
    ]);
  }

  Future<void> _refreshPerformance() async {
    if (!File(_perfBinary).existsSync()) {
      if (!ref.mounted) return;
      state = state.copyWith(
        performanceAvailable: false,
        performanceProfile: null,
        performanceProfiles: const <String>[],
      );
      return;
    }
    final snapshot = await _readPerformance();
    if (!ref.mounted) return;
    if (snapshot == null) {
      state = state.copyWith(
        performanceAvailable: false,
        performanceProfile: null,
        performanceProfiles: const <String>[],
      );
      return;
    }
    state = state.copyWith(
      performanceAvailable: true,
      performanceProfile: snapshot.active,
      performanceProfiles: snapshot.order,
    );
  }

  Future<({String active, List<String> order})?> _readPerformance() async {
    try {
      final status = await Process.run(_perfBinary, const <String>['status']);
      if (status.exitCode != 0) return null;
      final statusJson = jsonDecode('${status.stdout}');
      if (statusJson is! Map || statusJson['profile'] is! String) return null;
      final active = statusJson['profile'] as String;
      var order = <String>[active];
      try {
        final profiles = await Process.run(_perfBinary, const <String>[
          'profiles',
        ]);
        if (profiles.exitCode == 0) {
          final profilesJson = jsonDecode('${profiles.stdout}');
          if (profilesJson is Map && profilesJson['order'] is List) {
            final parsed = <String>[
              for (final entry in profilesJson['order'] as List)
                if (entry is String && entry.isNotEmpty) entry,
            ];
            if (parsed.isNotEmpty) order = parsed;
          }
        }
      } on Object {
        // Keep the active profile; a read-only status is still useful.
      }
      if (!order.contains(active)) order = <String>[active, ...order];
      return (active: active, order: List<String>.unmodifiable(order));
    } on Object {
      return null;
    }
  }

  Future<void> cyclePerformanceProfile() async {
    if (state.performanceBusy) return;
    final current = state.performanceProfile;
    final profiles = state.performanceProfiles;
    if (!state.performanceAvailable || current == null || profiles.isEmpty) {
      return;
    }
    final index = profiles.indexOf(current);
    final next = profiles[(index < 0 ? 0 : index + 1) % profiles.length];
    state = state.copyWith(performanceBusy: true);
    try {
      final result = await Process.run(_perfBinary, <String>['profile', next]);
      if (result.exitCode != 0) {
        throw ProcessException(_perfBinary, <String>['profile', next]);
      }
      final snapshot = await _readPerformance();
      if (!ref.mounted) return;
      state = snapshot == null
          ? state.copyWith(performanceBusy: false)
          : state.copyWith(
              performanceBusy: false,
              performanceAvailable: true,
              performanceProfile: snapshot.active,
              performanceProfiles: snapshot.order,
            );
    } on Object {
      if (!ref.mounted) return;
      final snapshot = await _readPerformance();
      if (!ref.mounted) return;
      state = state.copyWith(
        performanceBusy: false,
        performanceProfile: snapshot?.active,
        performanceProfiles: snapshot?.order,
      );
    }
  }

  Future<void> _refreshFan() async {
    final available =
        File(_fanBinary).existsSync() &&
        (File('/usr/bin/pkexec').existsSync() || _which('pkexec') != null);
    if (!available) {
      if (!ref.mounted) return;
      state = state.copyWith(fanAvailable: false, fanMode: null);
      return;
    }
    final mode = await _readFanMode();
    if (!ref.mounted) return;
    state = state.copyWith(fanAvailable: true, fanMode: mode);
  }

  Future<String> _readFanMode() async {
    try {
      final raw = await File(_fanModePath).readAsString();
      final mode = raw.trim();
      if (thorFanModes.contains(mode)) return mode;
    } on Object {
      // Pocknix treats an absent or malformed file as quiet.
    }
    return 'quiet';
  }

  Future<void> cycleFanMode() async {
    if (state.fanBusy) return;
    final current = state.fanMode;
    if (!state.fanAvailable || current == null) return;
    final index = thorFanModes.indexOf(current);
    final next =
        thorFanModes[(index < 0 ? 0 : index + 1) % thorFanModes.length];
    state = state.copyWith(fanBusy: true);
    final pkexec = File('/usr/bin/pkexec').existsSync()
        ? '/usr/bin/pkexec'
        : 'pkexec';
    try {
      final result = await Process.run(pkexec, <String>[_fanBinary, next]);
      if (result.exitCode != 0) {
        throw ProcessException(pkexec, <String>[_fanBinary, next]);
      }
      final actual = await _readFanMode();
      if (!ref.mounted) return;
      state = state.copyWith(
        fanBusy: false,
        fanAvailable: true,
        fanMode: actual,
      );
    } on Object {
      if (!ref.mounted) return;
      final actual = await _readFanMode();
      if (!ref.mounted) return;
      state = state.copyWith(fanBusy: false, fanMode: actual);
    }
  }

  Future<void> _refreshLed() async {
    final directory = Directory(_ledClassPath);
    var available = false;
    try {
      if (directory.existsSync()) {
        for (final entity in directory.listSync()) {
          final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
          if (RegExp(r'^rgb:[lr][0-9]+$').hasMatch(name) ||
              name == 'left-joystick' ||
              name == 'right-joystick') {
            available = true;
          }
        }
      }
    } on Object {
      // Leave the tile unavailable when sysfs cannot be inspected.
    }
    final helperAvailable = File(_ledHelper).existsSync();
    final config = await _readLedConfig();
    if (!ref.mounted) return;
    state = state.copyWith(
      led: config,
      ledAvailable: available,
      ledHelperAvailable: helperAvailable,
    );
    if (_ledApplyTimer == null && !state.ledBusy) {
      _writeOptionsIfChanged(thorLedOptionValues(config));
    }
  }

  Future<ThorLedConfig> _readLedConfig() async {
    try {
      final decoded = jsonDecode(await File(_ledConfigPath).readAsString());
      return ThorLedConfig.fromJson(decoded);
    } on Object {
      return ThorLedConfig.defaults;
    }
  }

  void _scheduleLedApply(ThorLedConfig config) {
    _pendingLed = config;
    _ledApplyTimer?.cancel();
    _ledApplyTimer = Timer(const Duration(milliseconds: 300), () {
      _ledApplyTimer = null;
      final pending = _pendingLed;
      _pendingLed = null;
      if (pending != null) {
        unawaited(_applyLed(pending, resyncOptionsOnFailure: true));
      }
    });
  }

  Future<void> toggleLed() async {
    if (state.ledBusy || !state.ledReady) return;
    _ledApplyTimer?.cancel();
    _ledApplyTimer = null;
    _pendingLed = null;
    final next = state.led.copyWith(enabled: !state.led.enabled);
    await _applyLed(next, resyncOptionsOnFailure: true);
  }

  Future<void> _applyLed(
    ThorLedConfig config, {
    required bool resyncOptionsOnFailure,
  }) async {
    final helperAvailable = File(_ledHelper).existsSync();
    if (!state.ledAvailable || !helperAvailable) {
      if (resyncOptionsOnFailure) {
        _writeOptionsIfChanged(thorLedOptionValues(state.led));
      }
      return;
    }
    if (!state.ledHelperAvailable) {
      state = state.copyWith(ledHelperAvailable: true);
    }
    state = state.copyWith(ledBusy: true);
    final pkexec = File('/usr/bin/pkexec').existsSync()
        ? '/usr/bin/pkexec'
        : 'pkexec';
    try {
      final result = await Process.run(pkexec, <String>[
        _ledHelper,
        'apply',
        jsonEncode(config.toJson()),
      ]);
      if (result.exitCode != 0) {
        throw ProcessException(pkexec, <String>[_ledHelper, 'apply']);
      }
      final output = '${result.stdout}'.trim();
      final applied = output.isEmpty
          ? config
          : ThorLedConfig.fromJson(jsonDecode(output));
      if (!ref.mounted) return;
      state = state.copyWith(
        led: applied,
        ledBusy: false,
        ledAvailable: true,
        ledHelperAvailable: true,
      );
      _writeOptionsIfChanged(thorLedOptionValues(applied));
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(ledBusy: false);
      if (resyncOptionsOnFailure) {
        _writeOptionsIfChanged(thorLedOptionValues(state.led));
      }
    }
  }

  void _writeOptionsIfChanged(Map<String, Object> values) {
    final current = ref.read(shellSettingsProvider).plugins.values;
    final changed = <String, Object>{
      for (final entry in values.entries)
        if (current[entry.key] != entry.value) entry.key: entry.value,
    };
    if (changed.isEmpty) return;
    _syncingLedOptions = true;
    try {
      ref.read(shellSettingsProvider.notifier).setPluginOptions(changed);
    } finally {
      _syncingLedOptions = false;
    }
  }

  static String? _which(String command) {
    final path = Platform.environment['PATH'];
    if (path == null) return null;
    for (final dir in path.split(':')) {
      if (dir.isEmpty) continue;
      final candidate = File('$dir/$command');
      if (candidate.existsSync()) return candidate.path;
    }
    return null;
  }
}
