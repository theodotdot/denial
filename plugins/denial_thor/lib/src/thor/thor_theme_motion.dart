import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/applications.dart';
import 'package:denial_flutter_sdk/input.dart' show ShellInputScope;
import 'package:denial_flutter_sdk/rendering.dart'
    show OutputRelativeTranslation;
import 'package:denial_flutter_sdk/theme.dart';
import 'package:denial_flutter_sdk/theme_engine.dart';
import 'package:denial_mobile_ui/home_motion.dart';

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
  late final _unlock = UnlockTimeline(
    vsync: this,
    value: 1,
    motion: widget.unlock,
  );
  late final _arrival = HomeArrival(
    vsync: this,
    onActivityChanged: () => setState(() {}),
  );

  @override
  void didUpdateWidget(covariant _PanelMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.locked || widget.reduceMotion) {
      _unlock.settle();
      _arrival.finish();
      return;
    }
    if (!widget.homeVisible) _arrival.finish();
    if (!oldWidget.locked) return;

    final unlock = widget.unlock;
    // Thor's stock unlock is a cut, not the reference shell's slide.
    if (unlock != const UnlockMotion()) {
      _unlock.configure(unlock);
      if (_unlock.duration! > Duration.zero) _unlock.forward(from: 0);
    }
    if (widget.arrival case final motion?) _arrival.start(motion);
  }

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
            arrival: _arrival.motion == null ? null : _arrival,
            panel: _panel,
            child: widget.scene,
          ),
        ),
        builder: (context, scene) {
          final time = _unlock.value;
          final leaving = time < 1 && !size.isEmpty;
          // The app underneath may already take native input. Only move home,
          // whose Flutter hit targets we can keep in sync with the drawing.
          final (:lock, :behind) = resolveUnlockPose(
            leaving ? _unlock.motion : null,
            time,
            size,
            moveBehind: widget.homeVisible,
          );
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
              if (leaving)
                Positioned.fill(child: ColoredBox(color: background)),
              KeyedSubtree(
                key: const ValueKey('thor-panel-scene'),
                child: translate(
                  behind,
                  ShellInputScope(
                    enabled: !leaving && ShellInputScope.enabledOf(context),
                    child: IgnorePointer(ignoring: leaving, child: scene),
                  ),
                ),
              ),
              if (widget.locked || leaving)
                IgnorePointer(
                  key: const ValueKey('thor-lock-stage'),
                  ignoring: !widget.locked,
                  child: ExcludeSemantics(
                    excluding: !widget.locked,
                    child: translate(
                      lock.offset,
                      Opacity(
                        opacity: lock.opacity.clamp(0.0, 1.0),
                        child: Transform(
                          transform: lock.inPlace.transformIn(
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
    required this.arrival,
    required this.panel,
    required super.child,
  });

  final HomeArrival? arrival;
  final GlobalKey panel;

  bool get active => arrival != null;
  void finish() => arrival?.finish();

  static ThorHomeArrival? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThorHomeArrival>();

  @override
  bool updateShouldNotify(ThorHomeArrival oldWidget) =>
      arrival != oldWidget.arrival;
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

  HomeArrival? get _activeArrival => _arrival?.arrival;

  @override
  bool get alwaysNeedsCompositing => _activeArrival != null;

  void update(HomeGridItem item, ThorHomeArrival? arrival) {
    final before = _activeArrival;
    final changed = _item != item;
    _item = item;
    _arrival = arrival;
    final after = _activeArrival;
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
    _activeArrival?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _activeArrival?.removeListener(markNeedsPaint);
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
    final arrival = _activeArrival;
    final motion = arrival?.motion;
    final panel = motion == null
        ? null
        : _arrival!.panel.currentContext?.findRenderObject();
    if (motion == null || panel is! RenderBox || !panel.hasSize) {
      _opacity.layer = null;
      _transform.layer = null;
      super.paint(context, offset);
      return;
    }
    final pose = homeTilePose(
      motion,
      _item,
      localToGlobal(Offset.zero, ancestor: panel) & size,
      panel.size,
      arrival!.time,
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
