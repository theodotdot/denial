import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/applications.dart';
import 'package:denial_flutter_sdk/input.dart' show ShellInputScope;
import 'package:denial_flutter_sdk/rendering.dart'
    show OutputRelativeTranslation;
import 'package:denial_flutter_sdk/theme.dart';
import 'package:denial_flutter_sdk/theme_engine.dart';

/// Visual transitions for a single panel. The authentication subtree exists
/// only while locked; departure uses an inert replacement, never the prompt.
class ThorThemeMotion extends ConsumerWidget {
  const ThorThemeMotion({
    super.key,
    required this.locked,
    required this.homeVisible,
    required this.scene,
    required this.lock,
    required this.departingLock,
  });

  final bool locked;
  final bool homeVisible;
  final Widget scene;

  /// Interactive lock controls, mounted only while the session is locked.
  final Widget lock;

  /// The passive backdrop, shared by the locked and departing presentations.
  final Widget departingLock;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _PanelMotion(
    locked: locked,
    homeVisible: homeVisible,
    reduceMotion: MediaQuery.disableAnimationsOf(context),
    unlock: ref.watch(unlockMotionProvider),
    arrival: homeVisible ? ref.watch(homeArrivalMotionProvider) : null,
    scene: scene,
    lock: lock,
    departingLock: departingLock,
  );
}

class _PanelMotion extends StatefulWidget {
  const _PanelMotion({
    required this.locked,
    required this.homeVisible,
    required this.reduceMotion,
    required this.unlock,
    required this.arrival,
    required this.scene,
    required this.lock,
    required this.departingLock,
  });

  final bool locked;
  final bool homeVisible;
  final bool reduceMotion;
  final UnlockMotion unlock;
  final HomeArrivalMotion? arrival;
  final Widget scene;
  final Widget lock;
  final Widget departingLock;

  @override
  State<_PanelMotion> createState() => _PanelMotionState();
}

class _PanelMotionState extends State<_PanelMotion>
    with TickerProviderStateMixin {
  final _panel = GlobalKey();
  late final _unlock = MotionController(vsync: this, value: 1);
  late final _arrival = MotionController(vsync: this, value: 1)
    ..addStatusListener(_arrivalStatus);
  UnlockMotion? _leaving;
  HomeArrivalMotion? _arriving;

  @override
  void didUpdateWidget(covariant _PanelMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.locked || widget.reduceMotion) {
      _leaving = null;
      _unlock.value = 1;
      _stopArrival();
      return;
    }
    if (!widget.homeVisible) _stopArrival();
    if (!oldWidget.locked) return;

    final unlock = widget.unlock;
    final leaveFor = _duration(unlock.duration, const Duration(seconds: 2));
    // Thor's stock unlock is a cut, not the reference shell's slide.
    if (unlock != const UnlockMotion() && leaveFor > Duration.zero) {
      _leaving = unlock;
      _unlock
        ..duration = leaveFor
        ..forward(from: 0);
    }
    final arrival = widget.arrival;
    if (arrival != null) {
      final arriveFor = _duration(arrival.duration, const Duration(seconds: 5));
      if (arriveFor > Duration.zero) {
        _arriving = arrival;
        _arrival
          ..duration = arriveFor
          ..forward(from: 0);
      }
    }
  }

  Duration _duration(Duration duration, Duration limit) =>
      Motion.scaled(duration > limit ? limit : duration);

  void _arrivalStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _arriving != null) {
      setState(() => _arriving = null);
    }
  }

  void _stopArrival() {
    if (_arriving == null) return;
    _arriving = null;
    _arrival.value = 1;
  }

  void _touchHome() => setState(_stopArrival);

  @override
  void dispose() {
    _unlock.dispose();
    _arrival.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final background = context.shellColors.background;
      return AnimatedBuilder(
        animation: _unlock,
        child: SizedBox.expand(
          key: _panel,
          child: ThorHomeArrival._(
            motion: _arriving,
            time: _arrival,
            panel: _panel,
            finish: _touchHome,
            child: widget.scene,
          ),
        ),
        builder: (context, scene) {
          final time = _unlock.value;
          final leaving = time < 1 && !size.isEmpty ? _leaving : null;
          // The app underneath may already take native input. Only move home,
          // whose Flutter hit targets we can keep in sync with the drawing.
          final behind = widget.homeVisible
              ? leaving?.behind(time, size) ?? Offset.zero
              : Offset.zero;
          final pose = leaving?.lockScreen(time, size) ?? ShellPose.rest;
          Widget translate(Offset offset, Widget child) => size.isEmpty
              ? child
              : OutputRelativeTranslation(
                  offsetFactor: offset.scale(1 / size.width, 1 / size.height),
                  fallbackSize: size,
                  child: child,
                );
          return Stack(
            fit: StackFit.expand,
            children: [
              if (leaving != null)
                Positioned.fill(child: ColoredBox(color: background)),
              KeyedSubtree(
                key: const ValueKey('thor-panel-scene'),
                child: translate(
                  behind,
                  ShellInputScope(
                    enabled:
                        leaving == null && ShellInputScope.enabledOf(context),
                    child: IgnorePointer(
                      ignoring: leaving != null,
                      child: scene,
                    ),
                  ),
                ),
              ),
              if (widget.locked || leaving != null)
                IgnorePointer(
                  key: const ValueKey('thor-lock-stage'),
                  ignoring: !widget.locked,
                  child: ExcludeSemantics(
                    excluding: !widget.locked,
                    child: translate(
                      pose.offset,
                      Opacity(
                        opacity: pose.opacity.clamp(0.0, 1.0),
                        child: Transform(
                          transform: pose.inPlace.transformIn(
                            Offset.zero & size,
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              widget.departingLock,
                              if (widget.locked) widget.lock,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );
    },
  );
}

/// The top panel's active arrival, with its own coordinate space independent
/// of desktop offsets and of the translation applied to the departing scene.
class ThorHomeArrival extends InheritedWidget {
  const ThorHomeArrival._({
    required this.motion,
    required this.time,
    required this.panel,
    required this.finish,
    required super.child,
  });

  final HomeArrivalMotion? motion;
  final Animation<double> time;
  final GlobalKey panel;
  final VoidCallback finish;

  static ThorHomeArrival? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThorHomeArrival>();

  @override
  bool updateShouldNotify(ThorHomeArrival oldWidget) =>
      motion != oldWidget.motion;
}

/// Paints a grid tile in its arrival pose without rebuilding the tile (or
/// relaying out its widget surface) on each tick.
class ThorArrivingTile extends SingleChildRenderObjectWidget {
  const ThorArrivingTile({super.key, required this.item, required super.child});

  final HomeGridItem item;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderArrivingTile(item, ThorHomeArrival.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderArrivingTile renderObject,
  ) {
    renderObject.update(item, ThorHomeArrival.of(context));
  }
}

class _RenderArrivingTile extends RenderProxyBox {
  _RenderArrivingTile(this._item, this._arrival);

  HomeGridItem _item;
  ThorHomeArrival? _arrival;
  final _opacity = LayerHandle<OpacityLayer>();
  final _transform = LayerHandle<TransformLayer>();

  Animation<double>? get _activeTime =>
      _arrival?.motion == null ? null : _arrival!.time;

  @override
  bool get alwaysNeedsCompositing => _activeTime != null;

  void update(HomeGridItem item, ThorHomeArrival? arrival) {
    final before = _activeTime;
    final changed = _item != item || _arrival?.motion != arrival?.motion;
    _item = item;
    _arrival = arrival;
    final after = _activeTime;
    if (before != after) {
      if (attached) {
        before?.removeListener(markNeedsPaint);
        after?.addListener(markNeedsPaint);
      }
      markNeedsCompositingBitsUpdate();
    }
    if (changed || before != after) markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _activeTime?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _activeTime?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _opacity.layer = null;
    _transform.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final arrival = _arrival;
    final motion = arrival?.motion;
    final panel = motion == null
        ? null
        : arrival!.panel.currentContext?.findRenderObject();
    if (motion == null || panel is! RenderBox || !panel.hasSize) {
      _opacity.layer = null;
      _transform.layer = null;
      super.paint(context, offset);
      return;
    }
    final pose = motion.tile(
      HomeTile(
        kind: switch (_item.type) {
          HomeGridItemType.app => HomeTileKind.app,
          HomeGridItemType.folder => HomeTileKind.folder,
          HomeGridItemType.clock => HomeTileKind.clock,
          HomeGridItemType.widget => HomeTileKind.widget,
        },
        rect: localToGlobal(Offset.zero, ancestor: panel) & size,
        screen: panel.size,
        seed: _item.id.hashCode,
        app: _item.app,
      ),
      arrival!.time.value,
    );
    final alpha = (pose.opacity.clamp(0.0, 1.0) * 255).round();
    if (alpha == 0) {
      _opacity.layer = null;
      _transform.layer = null;
      return;
    }
    void paintTile(PaintingContext context, Offset offset) {
      if (pose.upright && pose.offset == Offset.zero) {
        _transform.layer = null;
        super.paint(context, offset);
        return;
      }
      _transform.layer = context.pushTransform(
        needsCompositing,
        offset,
        pose.transformIn(Offset.zero & size),
        super.paint,
        oldLayer: _transform.layer,
      );
    }

    if (alpha == 255) {
      _opacity.layer = null;
      paintTile(context, offset);
    } else {
      _opacity.layer = context.pushOpacity(
        offset,
        alpha,
        paintTile,
        oldLayer: _opacity.layer,
      );
    }
  }
}
