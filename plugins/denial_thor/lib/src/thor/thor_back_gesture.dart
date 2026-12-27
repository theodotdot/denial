import 'dart:math' as math;

import 'package:denial_flutter_sdk/input.dart' show InputEdge;
import 'package:denial_flutter_sdk/system_services.dart'
    show hapticsServiceProvider;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'thor_model.dart';

/// Width of the strip inside each panel's side edge where Android's Back
/// swipe starts.
const double thorBackGestureEdgeWidth = 32.0;

/// The left and right Back swipe strips inside [panel]'s local panel rect.
///
/// They start below the bottom panel's status strip and stop above an open
/// keyboard, as Android's Back gesture does. Empty rects mean that side has
/// no strip.
({Rect left, Rect right}) thorBackGestureRects(
  ThorPanelLayout panel, {
  required Rect? keyboard,
}) {
  final panelSize = panel.rect.size;
  final top = thorPanelTopInset(panel).clamp(0.0, panelSize.height).toDouble();
  final bottom = (keyboard?.top ?? panelSize.height)
      .clamp(0.0, panelSize.height)
      .toDouble();
  final height = bottom - top;
  final width = thorBackGestureEdgeWidth
      .clamp(0.0, panelSize.width / 2)
      .toDouble();
  if (height <= 0 || width <= 0) {
    return (left: Rect.zero, right: Rect.zero);
  }
  return (
    left: Rect.fromLTWH(0, top, width, height),
    right: Rect.fromLTWH(panelSize.width - width, top, width, height),
  );
}

/// Android's edge Back gesture over a Thor panel's app window.
///
/// A swipe inward from the left or right edge delivers the system Back
/// action through [onBack]: the compositor hands the claimed contact to
/// Flutter from where it went down, the same way the reference mobile shell
/// receives it.
class ThorBackGestureLayer extends ConsumerStatefulWidget {
  const ThorBackGestureLayer({
    super.key,
    required this.strips,
    required this.onBack,
  });

  final ({Rect left, Rect right}) strips;
  final VoidCallback onBack;

  @override
  ConsumerState<ThorBackGestureLayer> createState() =>
      _ThorBackGestureLayerState();
}

class _ThorBackGestureLayerState extends ConsumerState<ThorBackGestureLayer> {
  static const double _touchSlop = 8.0;
  static const double _triggerDistance = 44.0;
  static const double _disarmDistance = 36.0;
  static const double _flingVelocity = 600.0;
  static const double _flingTravel = 16.0;

  InputEdge? _edge;
  Offset _origin = Offset.zero;
  bool _armed = false;
  double _stretch = 0;
  double _indicatorY = 0;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final strips = widget.strips;
    final edge = _edge;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (!strips.left.isEmpty) _strip(strips.left, InputEdge.left),
        if (!strips.right.isEmpty) _strip(strips.right, InputEdge.right),
        if (edge != null)
          Positioned(
            left: edge == InputEdge.left ? 6 : null,
            right: edge == InputEdge.right ? 6 : null,
            top: (_indicatorY - 22)
                .clamp(0.0, math.max(0.0, size.height - 44))
                .toDouble(),
            child: IgnorePointer(
              child: Opacity(
                opacity: (_stretch * 4).clamp(0.0, 1.0).toDouble(),
                child: Transform.translate(
                  offset: Offset(
                    (edge == InputEdge.left ? 1 : -1) *
                        _stretch.clamp(0.0, 1.4).toDouble() *
                        18.0,
                    0,
                  ),
                  child: _BackIndicator(edge: edge, armed: _armed),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _strip(Rect rect, InputEdge edge) {
    return Positioned.fromRect(
      rect: rect,
      child: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: <Type, GestureRecognizerFactory>{
          HorizontalDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                HorizontalDragGestureRecognizer
              >(() => HorizontalDragGestureRecognizer(debugOwner: this), (
                recognizer,
              ) {
                recognizer
                  ..gestureSettings = const DeviceGestureSettings(
                    touchSlop: _touchSlop,
                  )
                  ..dragStartBehavior = DragStartBehavior.down
                  ..onStart = ((details) => _start(edge, details))
                  ..onUpdate = _update
                  ..onEnd = _end
                  ..onCancel = () => _clear();
              }),
        },
      ),
    );
  }

  void _start(InputEdge edge, DragStartDetails details) {
    setState(() {
      _edge = edge;
      _origin = details.localPosition;
      _indicatorY = details.localPosition.dy;
      _armed = false;
      _stretch = 0;
    });
  }

  void _update(DragUpdateDetails details) {
    final edge = _edge;
    if (edge == null) return;
    final travel = _inward(details.localPosition.dx - _origin.dx, edge);
    final stretch = (travel / _triggerDistance).clamp(0.0, 1.4).toDouble();
    final armed = _armed
        ? travel >= _disarmDistance
        : travel >= _triggerDistance;
    setState(() {
      _stretch = stretch;
      if (armed != _armed) {
        _armed = armed;
        if (armed) ref.read(hapticsServiceProvider).pulse();
      }
    });
  }

  void _end(DragEndDetails details) {
    final edge = _edge;
    if (edge == null) return;
    final travel = _stretch * _triggerDistance;
    final velocity = _inward(details.velocity.pixelsPerSecond.dx, edge);
    final commit =
        _armed || (velocity >= _flingVelocity && travel >= _flingTravel);
    _clear();
    if (commit) widget.onBack();
  }

  void _clear() {
    if (_edge == null) return;
    setState(() {
      _edge = null;
      _armed = false;
      _stretch = 0;
    });
  }

  double _inward(double dx, InputEdge edge) =>
      edge == InputEdge.right ? -dx : dx;
}

class _BackIndicator extends StatelessWidget {
  const _BackIndicator({required this.edge, required this.armed});

  final InputEdge edge;
  final bool armed;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: Color.fromARGB(armed ? 255 : 220, 0, 0, 0),
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: CustomPaint(
        painter: _ChevronPainter(mirrored: edge == InputEdge.right),
      ),
    );
  }
}

class _ChevronPainter extends CustomPainter {
  const _ChevronPainter({required this.mirrored});

  final bool mirrored;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final cx = size.width / 2;
    final cy = size.height / 2;
    final direction = mirrored ? 1.0 : -1.0;
    final tip = Offset(cx + direction * 4.0, cy);
    final path = Path()
      ..moveTo(cx - direction * 2.0, cy - 8.0)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(cx - direction * 2.0, cy + 8.0);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ChevronPainter oldDelegate) =>
      oldDelegate.mirrored != mirrored;
}
