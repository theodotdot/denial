import 'package:flutter/foundation.dart';

import 'package:denial_flutter_sdk/plugin_settings.dart';
import 'package:denial_flutter_sdk/settings.dart';

/// Pocknix's stick LED configuration, shared with Pocknix Control.
///
/// The native helper (`denial-thor-led`) owns the writes to
/// `/etc/pocknix/led.json` and `/sys/class/leds`; this file only models the
/// same JSON contract and maps it to Denial Settings' editable options.
@immutable
class ThorLedSideConfig {
  const ThorLedSideConfig({
    required this.r,
    required this.g,
    required this.b,
    required this.brightness,
  });

  final int r;
  final int g;
  final int b;
  final int brightness;

  factory ThorLedSideConfig.fromJson(Object? value) {
    final map = value is Map ? value : const <Object?, Object?>{};
    int channel(Object? raw, int fallback) {
      if (raw is num) return raw.round().clamp(0, 255).toInt();
      return fallback;
    }

    return ThorLedSideConfig(
      r: channel(map['r'], 0),
      g: channel(map['g'], 200),
      b: channel(map['b'], 255),
      brightness: channel(map['brightness'], 180),
    );
  }

  Map<String, Object> toJson() => <String, Object>{
    'r': r.clamp(0, 255),
    'g': g.clamp(0, 255),
    'b': b.clamp(0, 255),
    'brightness': brightness.clamp(0, 255),
  };

  @override
  bool operator ==(Object other) =>
      other is ThorLedSideConfig &&
      other.r == r &&
      other.g == g &&
      other.b == b &&
      other.brightness == brightness;

  @override
  int get hashCode => Object.hash(r, g, b, brightness);
}

@immutable
class ThorLedConfig {
  const ThorLedConfig({
    required this.enabled,
    required this.linked,
    required this.sides,
    required this.left,
    required this.right,
  });

  static const ThorLedConfig defaults = ThorLedConfig(
    enabled: false,
    linked: true,
    sides: true,
    left: ThorLedSideConfig(r: 0, g: 200, b: 255, brightness: 180),
    right: ThorLedSideConfig(r: 0, g: 200, b: 255, brightness: 180),
  );

  final bool enabled;
  final bool linked;
  final bool sides;
  final ThorLedSideConfig left;
  final ThorLedSideConfig right;

  factory ThorLedConfig.fromJson(Object? value) {
    final map = value is Map ? value : const <Object?, Object?>{};
    bool flag(Object? raw, bool fallback) => raw is bool ? raw : fallback;
    return ThorLedConfig(
      enabled: flag(map['enabled'], false),
      linked: flag(map['linked'], true),
      sides: flag(map['sides'], true),
      left: ThorLedSideConfig.fromJson(map['left']),
      right: ThorLedSideConfig.fromJson(map['right']),
    );
  }

  Map<String, Object> toJson() => <String, Object>{
    'enabled': enabled,
    'linked': linked,
    'sides': sides,
    'left': left.toJson(),
    'right': right.toJson(),
  };

  ThorLedConfig copyWith({
    bool? enabled,
    bool? linked,
    bool? sides,
    ThorLedSideConfig? left,
    ThorLedSideConfig? right,
  }) => ThorLedConfig(
    enabled: enabled ?? this.enabled,
    linked: linked ?? this.linked,
    sides: sides ?? this.sides,
    left: left ?? this.left,
    right: right ?? this.right,
  );

  @override
  bool operator ==(Object other) =>
      other is ThorLedConfig &&
      other.enabled == enabled &&
      other.linked == linked &&
      other.sides == sides &&
      other.left == left &&
      other.right == right;

  @override
  int get hashCode => Object.hash(enabled, linked, sides, left, right);
}

const thorLedEnabledOption = SwitchOption(
  'denial_thor.led.enabled',
  initial: false,
);
const thorLedLinkedOption = SwitchOption(
  'denial_thor.led.linked',
  initial: true,
);
const thorLedSidesOption = SwitchOption('denial_thor.led.sides', initial: true);

const thorLedLeftHueOption = SliderOption(
  'denial_thor.led.leftHue',
  initial: 193,
  min: 0,
  max: 359,
  step: 1,
  unit: '°',
);
const thorLedLeftSaturationOption = SliderOption(
  'denial_thor.led.leftSaturation',
  initial: 100,
  min: 0,
  max: 100,
  step: 1,
  unit: '%',
);
const thorLedLeftBrightnessOption = SliderOption(
  'denial_thor.led.leftBrightness',
  initial: 71,
  min: 0,
  max: 100,
  step: 1,
  unit: '%',
);
const thorLedRightHueOption = SliderOption(
  'denial_thor.led.rightHue',
  initial: 193,
  min: 0,
  max: 359,
  step: 1,
  unit: '°',
);
const thorLedRightSaturationOption = SliderOption(
  'denial_thor.led.rightSaturation',
  initial: 100,
  min: 0,
  max: 100,
  step: 1,
  unit: '%',
);
const thorLedRightBrightnessOption = SliderOption(
  'denial_thor.led.rightBrightness',
  initial: 71,
  min: 0,
  max: 100,
  step: 1,
  unit: '%',
);

const List<PluginOption<Object>> thorLedOptions = <PluginOption<Object>>[
  thorLedEnabledOption,
  thorLedLinkedOption,
  thorLedSidesOption,
  thorLedLeftHueOption,
  thorLedLeftSaturationOption,
  thorLedLeftBrightnessOption,
  thorLedRightHueOption,
  thorLedRightSaturationOption,
  thorLedRightBrightnessOption,
];

({int r, int g, int b}) thorHsvToRgb(double hue, double saturation) {
  final h = ((hue % 360) + 360) % 360;
  final s = (saturation / 100).clamp(0.0, 1.0);
  final c = s;
  final x = c * (1 - ((h / 60) % 2 - 1).abs());
  final m = 1 - c;
  double r = 0, g = 0, b = 0;
  if (h < 60) {
    r = c;
    g = x;
  } else if (h < 120) {
    r = x;
    g = c;
  } else if (h < 180) {
    g = c;
    b = x;
  } else if (h < 240) {
    g = x;
    b = c;
  } else if (h < 300) {
    r = x;
    b = c;
  } else {
    r = c;
    b = x;
  }
  return (
    r: ((r + m) * 255).round().clamp(0, 255),
    g: ((g + m) * 255).round().clamp(0, 255),
    b: ((b + m) * 255).round().clamp(0, 255),
  );
}

({double hue, double saturation}) thorRgbToHueSat(ThorLedSideConfig side) {
  final r = side.r / 255;
  final g = side.g / 255;
  final b = side.b / 255;
  final maxValue = [r, g, b].reduce((a, b) => a > b ? a : b);
  final minValue = [r, g, b].reduce((a, b) => a < b ? a : b);
  final delta = maxValue - minValue;
  var hue = 0.0;
  var saturation = 0.0;
  if (delta != 0) {
    saturation = delta / maxValue;
    if (maxValue == r) {
      hue = ((g - b) / delta + (g < b ? 6 : 0)) / 6;
    } else if (maxValue == g) {
      hue = ((b - r) / delta + 2) / 6;
    } else {
      hue = ((r - g) / delta + 4) / 6;
    }
  }
  return (hue: hue * 360, saturation: saturation * 100);
}

ThorLedConfig thorLedConfigFromSettings(ShellSettings settings) {
  ThorLedSideConfig side({
    required double hue,
    required double saturation,
    required double brightness,
  }) {
    final rgb = thorHsvToRgb(hue, saturation);
    return ThorLedSideConfig(
      r: rgb.r,
      g: rgb.g,
      b: rgb.b,
      brightness: (brightness.clamp(0.0, 100.0) / 100 * 255).round(),
    );
  }

  final left = side(
    hue: thorLedLeftHueOption.read(settings),
    saturation: thorLedLeftSaturationOption.read(settings),
    brightness: thorLedLeftBrightnessOption.read(settings),
  );
  final right = side(
    hue: thorLedRightHueOption.read(settings),
    saturation: thorLedRightSaturationOption.read(settings),
    brightness: thorLedRightBrightnessOption.read(settings),
  );
  return ThorLedConfig(
    enabled: thorLedEnabledOption.read(settings),
    linked: thorLedLinkedOption.read(settings),
    sides: thorLedSidesOption.read(settings),
    left: left,
    right: right,
  );
}

Map<String, Object> thorLedOptionValues(ThorLedConfig config) {
  final left = thorRgbToHueSat(config.left);
  final right = thorRgbToHueSat(config.right);
  double brightnessPercent(int value) =>
      (value.clamp(0, 255) / 255 * 100).roundToDouble();
  return <String, Object>{
    thorLedEnabledOption.id: config.enabled,
    thorLedLinkedOption.id: config.linked,
    thorLedSidesOption.id: config.sides,
    thorLedLeftHueOption.id: left.hue.roundToDouble(),
    thorLedLeftSaturationOption.id: left.saturation.roundToDouble(),
    thorLedLeftBrightnessOption.id: brightnessPercent(config.left.brightness),
    thorLedRightHueOption.id: right.hue.roundToDouble(),
    thorLedRightSaturationOption.id: right.saturation.roundToDouble(),
    thorLedRightBrightnessOption.id: brightnessPercent(config.right.brightness),
  };
}

Map<String, Object> thorLedOptionValuesFromSettings(ShellSettings settings) =>
    <String, Object>{
      for (final option in thorLedOptions) option.id: option.read(settings),
    };
