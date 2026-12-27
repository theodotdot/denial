import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:denial_flutter_sdk/applications.dart';
import 'package:denial_flutter_sdk/motion.dart';
import 'package:denial_flutter_sdk/theme_engine.dart';

Duration _scaledWithin(Duration duration, Duration limit) =>
    Motion.scaled(duration > limit ? limit : duration);

/// The visual clock for a lock leaving, separate from secure lock state.
/// A new theme applies to the next departure, never an in-flight one.
class UnlockTimeline extends MotionController {
  UnlockTimeline({
    required super.vsync,
    required super.value,
    required UnlockMotion motion,
    super.animationBehavior,
  }) : _motion = motion,
       super(duration: _durationFor(motion));

  static const longest = Duration(seconds: 2);

  UnlockMotion _motion;
  UnlockMotion get motion => _motion;

  static Duration _durationFor(UnlockMotion motion) =>
      _scaledWithin(motion.duration, longest);

  void configure(UnlockMotion motion) {
    if (identical(_motion, motion) || isAnimating) return;
    _motion = motion;
    duration = _durationFor(motion);
  }

  /// Skip departure without retaining an active transition.
  void settle() {
    stop();
    value = 1;
  }
}

/// The poses of the lock and what is behind it in the same coordinate space.
/// The host decides whether it can move the scene or keep the lock at rest.
({ShellPose lock, Offset behind}) resolveUnlockPose(
  UnlockMotion? motion,
  double time,
  Size screen, {
  required bool moveBehind,
  bool lockAtRest = false,
}) => (
  lock: motion == null || lockAtRest
      ? ShellPose.rest
      : motion.lockScreen(time, screen),
  behind: motion == null || !moveBehind
      ? Offset.zero
      : motion.behind(time, screen),
);

/// A home arrival runs independently of the lock departure. Listeners hear
/// every step and the final hand-off to the resting home.
class HomeArrival extends ChangeNotifier implements TickerProvider {
  HomeArrival({TickerProvider? vsync, VoidCallback? onActivityChanged})
    : _vsync = vsync,
      _onActivityChanged = onActivityChanged;

  static const longest = Duration(seconds: 5);
  static const _hurried = Duration(milliseconds: 160);

  final TickerProvider? _vsync;
  final VoidCallback? _onActivityChanged;
  late final _controller = MotionController(vsync: _vsync ?? this, value: 1)
    ..addListener(notifyListeners)
    ..addStatusListener(_onStatus);
  HomeArrivalMotion? _motion;

  HomeArrivalMotion? get motion => _motion;
  double get time => _controller.value;

  void start(HomeArrivalMotion motion) {
    final duration = motion.duration;
    if (duration <= Duration.zero) return finish();
    final wasActive = _motion != null;
    _motion = motion;
    _controller
      ..duration = _scaledWithin(duration, longest)
      ..forward(from: 0);
    if (!wasActive) _onActivityChanged?.call();
  }

  /// Let the remaining motion run for at most a short touch response.
  void hurry() {
    if (_motion == null) return;
    final left = _controller.duration! * (1 - _controller.value);
    if (left <= _hurried) return;
    _controller.animateTo(1, duration: _hurried);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) finish();
  }

  void finish() {
    if (_motion == null) return;
    _motion = null;
    _controller.value = 1;
    _onActivityChanged?.call();
  }

  // A session-owned arrival can tick even while home is offstage behind the
  // lock. A panel-owned arrival instead uses its host's ticker provider.
  @override
  Ticker createTicker(TickerCallback onTick) => Ticker(onTick);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

/// Resolve a tile in home coordinates, regardless of how its host paints it.
ShellPose homeTilePose(
  HomeArrivalMotion motion,
  HomeGridItem item,
  Rect restingRect,
  Size screen,
  double time,
) => motion.tile(
  HomeTile(
    kind: switch (item.type) {
      HomeGridItemType.app => HomeTileKind.app,
      HomeGridItemType.folder => HomeTileKind.folder,
      HomeGridItemType.clock => HomeTileKind.clock,
      HomeGridItemType.widget => HomeTileKind.widget,
    },
    rect: restingRect,
    screen: screen,
    seed: item.id.hashCode,
    app: item.app,
  ),
  time,
);
