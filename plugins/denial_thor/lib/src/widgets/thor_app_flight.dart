import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:motor/motor.dart' as motor;

import 'package:denial_flutter_sdk/motion.dart';
import 'package:denial_flutter_sdk/rendering.dart';
import 'package:denial_flutter_sdk/shell_theme.dart';
import 'package:denial_flutter_sdk/theme_engine.dart';

TickerFuture startThorAppFlight(
  AnimationController controller,
  AppMotion motion, {
  required bool opening,
}) {
  final spring = opening ? motion.opening : motion.closing;
  final duration = Duration(
    microseconds: spring.duration.inMicroseconds.clamp(
      50 * Duration.microsecondsPerMillisecond,
      2 * Duration.microsecondsPerSecond,
    ),
  );
  final simulation = motor.CupertinoMotion(
    duration: opening ? Motion.scaled(duration) : duration,
    bounce: spring.bounce.clamp(0.0, 0.5),
  ).createSimulation(start: 0, end: 1, velocity: 0);
  return controller.animateWith(simulation);
}

/// Moves only presentation: the app keeps its normal panel-sized layout and
/// is uniformly scaled and cropped into the theme's card.
class ThorAppFlight extends StatelessWidget {
  const ThorAppFlight({
    super.key,
    required this.motion,
    required this.opening,
    required this.progress,
    required this.child,
  });

  final AppMotion motion;
  final bool opening;

  final Animation<double> progress;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final screen = constraints.biggest;
      if (screen.isEmpty) return child;
      final full = Offset.zero & screen;
      // Thor does not track a shared launcher icon. Fall back to the same
      // card near the middle of this panel in either direction.
      final origin =
          motion.origin(null, screen) ??
          const Alignment(0, -0.38).inscribe(screen * 0.58, full);
      final pose = progress.drive(
        _FlightPose(
          motion,
          opening,
          full,
          origin,
          context.shellTheme.windowRadius,
        ),
      );
      return ClipRect(
        child: PosedWindow(pose: pose, child: child),
      );
    },
  );
}

class _FlightPose extends Animatable<WindowPose> {
  _FlightPose(this.motion, this.opening, this.full, this.origin, this.radius) {
    if (opening) {
      _closingStart = null;
    } else {
      final own = AppCard(full, radius: 0, opacity: 1);
      final planned = _planned(own, 1, 0);
      _closingStart = identical(planned, own) ? null : planned;
    }
  }

  final AppMotion motion;
  final bool opening;
  final Rect full;
  final Rect origin;
  final double radius;
  late final AppCard? _closingStart;

  AppCard _planned(AppCard own, double grown, double way) => motion.card(
    own,
    AppFlight(
      opening: opening,
      grown: grown,
      way: way,
      origin: origin,
      screen: full.size,
      cardRadius: radius,
    ),
  );

  @override
  WindowPose transform(double progress) {
    final travel = math.max(0.0, opening ? progress : 1 - progress);
    final grown = unit(travel);
    final way = opening ? grown : 1 - grown;
    final rect = Rect.lerp(origin, full, travel)!;
    final own = AppCard(
      rect.isEmpty ? full : rect,
      radius: radius * _ease((1 - grown) / 0.3),
      opacity: _ease(grown / 0.3),
    );
    final planned = _planned(own, grown, way);
    final start = _closingStart;
    if (identical(planned, own) && start == null) {
      return WindowPose(own.rect, own.radius, opacity: own.opacity);
    }

    // Keep a close continuous with the full-sized app and an open continuous
    // with its hand-off to that app. A close to a custom origin can still be
    // visible when it lands (for example below the panel).
    final from = start == null ? 0.0 : 1 - _ease(way);
    final to = _ease((way - 0.75) / 0.25);
    double settle(double value, double rest, [double lead = 0]) =>
        value + (rest - value) * to + lead * from;
    final startRect = start?.rect ?? full;
    final placed = Rect.fromLTRB(
      settle(planned.rect.left, own.rect.left, full.left - startRect.left),
      settle(planned.rect.top, own.rect.top, full.top - startRect.top),
      settle(planned.rect.right, own.rect.right, full.right - startRect.right),
      settle(
        planned.rect.bottom,
        own.rect.bottom,
        full.bottom - startRect.bottom,
      ),
    );
    final opacity = opening
        ? settle(planned.opacity, own.opacity)
        : planned.opacity + (1 - (start?.opacity ?? 1)) * from;
    return WindowPose(
      placed.isEmpty ? own.rect : placed,
      math.max(0, settle(planned.radius, own.radius, -(start?.radius ?? 0))),
      opacity: unit(opacity),
    );
  }
}

double _ease(double progress) {
  final x = unit(progress);
  return x * x * (3 - 2 * x);
}
