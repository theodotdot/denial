import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'package:denial_flutter_sdk/shell_theme.dart';

import 'shade_expansion_motion.dart';

import 'package:denial_flutter_sdk/glass_configuration.dart';

/// One screen-coordinate blur input for the shade. Glass keeps its per-surface
/// geometry; ordinary blur does not need moving, individually filtered layers.
class ShadeBackdropScene extends SingleChildRenderObjectWidget {
  const ShadeBackdropScene({
    required this.progress,
    required super.child,
    this.dimProgress,
    this.cached = false,
    this.shareBlur = true,
    this.followMotion = false,
    super.key,
  });

  /// The material's strength.
  final Animation<double> progress;

  /// How far the scene beneath is dimmed, when it differs from [progress]:
  /// a sheet shade's glass is whole while the sheet slides.
  final Animation<double>? dimProgress;

  /// The shade shows a backdrop frosted once instead of live material. It
  /// dims the scene with [dim] itself, so this neither dims nor filters.
  final bool cached;

  /// Whether one shared backdrop filter covers the shade. Off when a native
  /// window lies beneath it: the filter samples only Flutter's backdrop.
  final bool shareBlur;

  /// The shade's regions move with [dimProgress] between paints (the sheet
  /// translates as a composited layer), so the shared filter's coverage path
  /// must follow them every tick.
  final bool followMotion;

  /// Dims the scene beneath an open shade, scaled by its blur fraction.
  static const Color dim = Color.fromRGBO(0, 0, 0, 0.2);

  static bool sharesBlur(BuildContext context) {
    final scene = context
        .findAncestorRenderObjectOfType<RenderShadeBackdropScene>();
    return scene != null &&
        scene._shareBlur &&
        ShellTheme.of(context).transparencyMode == ShellTransparencyMode.blur;
  }

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderShadeBackdropScene(
        progress,
        dimProgress ?? progress,
        ShellTheme.of(context),
        cached,
        shareBlur,
        followMotion,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderShadeBackdropScene renderObject,
  ) {
    renderObject.update(
      progress,
      dimProgress ?? progress,
      ShellTheme.of(context),
      cached,
      shareBlur,
      followMotion,
    );
  }
}

class RenderShadeBackdropScene extends RenderProxyBox {
  RenderShadeBackdropScene(
    this._progress,
    this._dim,
    this._theme,
    this._cached,
    this._shareBlur,
    this._followMotion,
  );
  Animation<double> _progress;
  Animation<double> _dim;
  ShellThemeData _theme;
  bool _cached;
  bool _shareBlur;
  bool _followMotion;
  final _regions = <_RenderShadeBackdropRegion>{};
  final _clip = LayerHandle<ClipPathLayer>();
  final _filter = LayerHandle<BackdropFilterLayer>();
  bool? _lastShown;
  double? _lastBlur;
  double? _lastDim;
  double? _lastDimValue;

  void _onAnimationTick() {
    final shown = _progress.value > 0;
    final blur = shown ? ColorOsShadeMotion.blurFraction(_progress.value) : 0.0;
    final dimValue = _dim.value;
    final dim = shown ? ColorOsShadeMotion.blurFraction(dimValue) : 0.0;
    // The sheet's translation is driven by dimProgress; blurFraction
    // saturates at 33%, but the coverage path must follow every step.
    final moved = shown && _followMotion && dimValue != _lastDimValue;
    _lastDimValue = dimValue;
    if (!moved && shown == _lastShown && blur == _lastBlur &&
        dim == _lastDim) {
      return;
    }
    markNeedsPaint();
  }

  void update(
    Animation<double> progress,
    Animation<double> dim,
    ShellThemeData theme,
    bool cached,
    bool shareBlur,
    bool followMotion,
  ) {
    final progressChanged = !identical(_progress, progress);
    final dimChanged = !identical(_dim, dim);
    final themeChanged = _theme != theme;
    final cachedChanged = _cached != cached;
    final shareChanged = _shareBlur != shareBlur;
    final followChanged = _followMotion != followMotion;
    if (!progressChanged &&
        !dimChanged &&
        !themeChanged &&
        !cachedChanged &&
        !shareChanged &&
        !followChanged) {
      return;
    }
    if (attached && (progressChanged || dimChanged)) {
      _progress.removeListener(_onAnimationTick);
      if (!identical(_dim, _progress)) {
        _dim.removeListener(_onAnimationTick);
      }
    }
    _progress = progress;
    _dim = dim;
    _theme = theme;
    _cached = cached;
    _shareBlur = shareBlur;
    _followMotion = followMotion;
    _lastShown = null;
    _lastBlur = null;
    _lastDim = null;
    _lastDimValue = null;
    if (attached && (progressChanged || dimChanged)) {
      _progress.addListener(_onAnimationTick);
      if (!identical(_dim, _progress)) {
        _dim.addListener(_onAnimationTick);
      }
    }
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  Iterable<Path> occludersFor(RenderObject target) sync* {
    for (final region in _regions) {
      if (region.occludesNotifications && region.hasSize) {
        yield region.shapeIn(target);
      }
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress.addListener(_onAnimationTick);
    if (!identical(_dim, _progress)) _dim.addListener(_onAnimationTick);
  }

  @override
  void detach() {
    _progress.removeListener(_onAnimationTick);
    if (!identical(_dim, _progress)) _dim.removeListener(_onAnimationTick);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final shown = _progress.value > 0;
    _lastShown = shown;
    _lastDimValue = _dim.value;
    if (!shown) {
      _lastBlur = 0.0;
      _lastDim = 0.0;
      return;
    }
    final blurFraction = ColorOsShadeMotion.blurFraction(_progress.value);
    final dimFraction = ColorOsShadeMotion.blurFraction(_dim.value);
    _lastBlur = blurFraction;
    _lastDim = dimFraction;
    if (_cached) {
      super.paint(context, offset);
      return;
    }
    // Dim the scene before taking its shared backdrop sample. The panel and
    // cards stay bright, and the shade follows interactive motion directly.
    context.canvas.drawRect(
      offset & size,
      Paint()
        ..color = ShadeBackdropScene.dim.withValues(
          alpha: ShadeBackdropScene.dim.a * dimFraction,
        ),
    );
    final shared = _shareBlur &&
        _theme.transparencyMode == ShellTransparencyMode.blur &&
        _theme.backdropBlurSigma > 0 &&
        _theme.effectivePanelOpacity < 1;
    if (shared) {
      final coverage = Path();
      for (final region in _regions) {
        if (region.participates && region.hasSize && !region.size.isEmpty) {
          // Same winding gives a union without per-frame boolean path ops.
          coverage.addPath(region.shapeIn(this), Offset.zero);
        }
      }
      if (!coverage.getBounds().isEmpty) {
        final filter = _filter.layer ??= BackdropFilterLayer();
        filter
          ..filter = _theme
              .backdropFilterConfigAt(blurFraction)
              .resolve(ImageFilterContext(bounds: offset & size))
          ..blendMode = BlendMode.src;
        _clip.layer = context.pushClipPath(
          true,
          offset,
          Offset.zero & size,
          coverage,
          (context, offset) => context.pushLayer(filter, (_, _) {}, offset),
          oldLayer: _clip.layer,
        );
      }
    } else {
      _clip.layer = null;
      _filter.layer = null;
    }
    super.paint(context, offset);
  }

  @override
  void dispose() {
    _clip.layer = null;
    _filter.layer = null;
    super.dispose();
  }
}

class ShadeBackdropRegion extends SingleChildRenderObjectWidget {
  const ShadeBackdropRegion({
    required this.borderRadius,
    required super.child,
    this.occludesNotifications = false,
    super.key,
  });
  final BorderRadius borderRadius;
  final bool occludesNotifications;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderShadeBackdropRegion(borderRadius, occludesNotifications);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) {
    (renderObject as _RenderShadeBackdropRegion).update(
      borderRadius,
      occludesNotifications,
    );
  }
}

class _RenderShadeBackdropRegion extends RenderProxyBox {
  _RenderShadeBackdropRegion(this.radius, this.occludesNotifications);
  BorderRadius radius;
  bool occludesNotifications;
  RenderShadeBackdropScene? _scene;
  Path? _shape;
  Size? _lastSize;
  RenderSliverMultiBoxAdaptor? _sliver;
  RenderBox? _row;
  bool get participates =>
      _sliver == null || (_row != null && _sliver!.paintsChild(_row!));

  Path shapeIn(RenderObject target) =>
      (_shape ??= Path()..addRRect(radius.toRRect(Offset.zero & size)))
          .transform(getTransformTo(target).storage);

  void update(BorderRadius value, bool occludes) {
    if (radius == value && occludesNotifications == occludes) {
      return;
    }
    final radiusChanged = radius != value;
    radius = value;
    occludesNotifications = occludes;
    if (radiusChanged) {
      _shape = null;
    }
    _scene?.markNeedsPaint();
  }

  @override
  void performLayout() {
    super.performLayout();
    if (_lastSize == size) {
      return;
    }
    _lastSize = size;
    _shape = null;
    _scene?.markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    RenderObject? ancestor = parent;
    RenderObject below = this;
    while (ancestor != null && ancestor is! RenderShadeBackdropScene) {
      if (ancestor is RenderSliverMultiBoxAdaptor && below is RenderBox) {
        _sliver = ancestor;
        _row = below;
      }
      below = ancestor;
      ancestor = ancestor.parent;
    }
    _scene = ancestor as RenderShadeBackdropScene?;
    _scene?._regions.add(this);
    _scene?.markNeedsPaint();
  }

  @override
  void detach() {
    final scene = _scene;
    scene?._regions.remove(this);
    if (scene?.attached ?? false) scene!.markNeedsPaint();
    _scene = null;
    super.detach();
  }
}
