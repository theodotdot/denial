import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:motor/motor.dart' as motor;

import 'package:denial_flutter_sdk/motion.dart';
import 'package:denial_flutter_sdk/rendering.dart' show WindowPose;
import 'package:denial_flutter_sdk/theme_engine.dart';

/// The spring shared by direct flights and flights that can redirect from a
/// gesture. A close uses its tuned duration; only an open follows user speed.
motor.CupertinoMotion appFlightSpring(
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
  return motor.CupertinoMotion(
    duration: opening ? Motion.scaled(duration) : duration,
    bounce: spring.bounce.clamp(0.0, 0.5),
  );
}

/// Runs a flight from rest when the surface has no gesture to supply velocity.
TickerFuture startAppFlight(
  AnimationController controller,
  AppMotion motion, {
  required bool opening,
}) => controller.animateWith(
  appFlightSpring(
    motion,
    opening: opening,
  ).createSimulation(start: 0, end: 1, velocity: 0),
);

AppCard plannedAppCard(
  AppMotion motion,
  AppCard own, {
  required bool opening,
  required double grown,
  required double way,
  required Rect origin,
  required Size screen,
  required double cardRadius,
}) => motion.card(
  own,
  AppFlight(
    opening: opening,
    grown: grown,
    way: way,
    origin: origin,
    screen: screen,
    cardRadius: cardRadius,
  ),
);

double appFlightEase(double progress) {
  final x = unit(progress);
  return x * x * (3 - 2 * x);
}

double plainFlightRadius(double grown, double radius) =>
    radius * appFlightEase((1 - grown) / 0.3);

double plainFlightOpacity(double grown) => appFlightEase(grown / 0.3);

/// The difference between the card already on screen and the theme's plan
/// for the start of a flight (including one that turned around in mid-flight).
typedef AppCardLead = ({
  double left,
  double top,
  double right,
  double bottom,
  double radius,
  double opacity,
});

AppCardLead appCardLead(
  AppCard shown,
  AppCard planned, {
  bool keepOpacity = true,
}) => (
  left: shown.rect.left - planned.rect.left,
  top: shown.rect.top - planned.rect.top,
  right: shown.rect.right - planned.rect.right,
  bottom: shown.rect.bottom - planned.rect.bottom,
  radius: shown.radius - planned.radius,
  opacity: keepOpacity ? shown.opacity - planned.opacity : 0,
);

/// Hand off smoothly from the previously drawn card to the theme's card and
/// back to the destination. A custom closing origin can stay visible there.
AppCard settleAppCard(
  AppCard own,
  AppCard planned,
  AppCardLead? lead,
  double way, {
  required bool settleOpacity,
}) {
  if (lead == null && identical(planned, own)) return own;
  final from = lead == null ? 0.0 : 1 - appFlightEase(way);
  final to = appFlightEase((way - 0.75) / 0.25);
  double led(double planned, double own, double? lead) =>
      planned + (own - planned) * to + (lead ?? 0) * from;
  final rect = Rect.fromLTRB(
    led(planned.rect.left, own.rect.left, lead?.left),
    led(planned.rect.top, own.rect.top, lead?.top),
    led(planned.rect.right, own.rect.right, lead?.right),
    led(planned.rect.bottom, own.rect.bottom, lead?.bottom),
  );
  return AppCard(
    rect.isEmpty ? own.rect : rect,
    radius: math.max(0, led(planned.radius, own.radius, lead?.radius)),
    opacity: unit(
      settleOpacity
          ? led(planned.opacity, own.opacity, lead?.opacity)
          : planned.opacity + (lead?.opacity ?? 0) * from,
    ),
  );
}

/// Map a spring's progress to the pose of a flight with fixed endpoints.
/// Gesture-driven flights use the same card planning and hand-off, but
/// supply an independently moving rectangle and the lead at each retarget.
class DirectAppFlightPose extends Animatable<WindowPose> {
  DirectAppFlightPose({
    required this.motion,
    required this.opening,
    required this.full,
    required this.origin,
    required this.radius,
  }) {
    if (opening) {
      _lead = null;
    } else {
      final own = AppCard(full, radius: 0, opacity: 1);
      final planned = _planned(own, 1, 0);
      _lead = identical(planned, own) ? null : appCardLead(own, planned);
    }
  }

  final AppMotion motion;
  final bool opening;
  final Rect full;
  final Rect origin;
  final double radius;
  late final AppCardLead? _lead;

  AppCard _planned(AppCard own, double grown, double way) => plannedAppCard(
    motion,
    own,
    opening: opening,
    grown: grown,
    way: way,
    origin: origin,
    screen: full.size,
    cardRadius: radius,
  );

  @override
  WindowPose transform(double progress) {
    final travel = math.max(0.0, opening ? progress : 1 - progress);
    final grown = unit(travel);
    final way = opening ? grown : 1 - grown;
    final rect = Rect.lerp(origin, full, travel)!;
    final own = AppCard(
      rect.isEmpty ? full : rect,
      radius: plainFlightRadius(grown, radius),
      opacity: plainFlightOpacity(grown),
    );
    final card = settleAppCard(
      own,
      _planned(own, grown, way),
      _lead,
      way,
      settleOpacity: opening,
    );
    return WindowPose(card.rect, card.radius, opacity: card.opacity);
  }
}
