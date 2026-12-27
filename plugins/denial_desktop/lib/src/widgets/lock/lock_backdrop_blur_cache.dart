import 'dart:async';
import 'dart:ui' as ui;

import 'package:denial_flutter_sdk/wallpaper.dart'
    show WallpaperResource, wallpaperImageProvider, wallpaperSourceRect;
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Identity of one already-blurred lock wallpaper image.
///
/// The key includes the resolved wallpaper, output, rendered pixel size,
/// placement and blur, so a new wallpaper, output size, theme color,
/// alignment/zoom or blur radius never reuses a stale blurred still.
@immutable
class LockBackdropBlurKey {
  const LockBackdropBlurKey({
    required this.wallpaper,
    required this.own,
    required this.output,
    required this.width,
    required this.height,
    required this.pixelRatio,
    required this.alignment,
    required this.zoom,
    required this.blurRadius,
    required this.darkness,
    required this.background,
    required this.canvasSize,
    required this.wallpaperRect,
    required this.wallpaperPixelSize,
  });

  /// Persisted resource path of the wallpaper shown on this backdrop.
  final String wallpaper;

  /// Whether the lock screen has its own picture instead of following home.
  final bool own;

  /// Output name/identity, or the scene's target output name.
  final String output;

  /// Physical dimensions of the cached blurred image.
  final int width;
  final int height;

  /// Physical pixels per logical pixel when the image was baked.
  final double pixelRatio;
  final Alignment alignment;
  final double zoom;
  final double blurRadius;

  /// Wallpaper darkness built into the wallpaper widget before the backdrop dim.
  final double darkness;

  /// Background/launch color blended behind the wallpaper before blur.
  final int background;

  /// Logical size and placement of the wallpaper inside the backdrop.
  final ui.Size canvasSize;
  final ui.Rect wallpaperRect;

  /// The screen size used for wallpaper cover/alignment/zoom placement.
  final ui.Size wallpaperPixelSize;

  @override
  bool operator ==(Object other) =>
      other is LockBackdropBlurKey &&
      other.wallpaper == wallpaper &&
      other.own == own &&
      other.output == output &&
      other.width == width &&
      other.height == height &&
      other.pixelRatio == pixelRatio &&
      other.alignment == alignment &&
      other.zoom == zoom &&
      other.blurRadius == blurRadius &&
      other.darkness == darkness &&
      other.background == background &&
      other.canvasSize == canvasSize &&
      other.wallpaperRect == wallpaperRect &&
      other.wallpaperPixelSize == wallpaperPixelSize;

  @override
  int get hashCode => Object.hash(
    wallpaper,
    own,
    output,
    width,
    height,
    pixelRatio,
    alignment,
    zoom,
    blurRadius,
    darkness,
    background,
    canvasSize,
    wallpaperRect,
    wallpaperPixelSize,
  );
}

/// Inputs needed to bake one blurred lock wallpaper still.
@immutable
class LockBackdropBlurRequest {
  const LockBackdropBlurRequest({
    required this.key,
    required this.resource,
    required this.configuration,
    required this.darknessColor,
  });

  final LockBackdropBlurKey key;
  final WallpaperResource resource;
  final ImageConfiguration configuration;
  final ui.Color darknessColor;
}

/// Shared blurred lock wallpaper stills, kept warm across lock/unlock and
/// refreshed when their [LockBackdropBlurKey] changes.
///
/// The standalone phone unmounts its lock layer while unlocked; keeping the
/// still here means a power press or fingerprint wake can paint one uploaded
/// image instead of rasterizing a full-screen blur in the first wake frame.
class LockBackdropBlurCache {
  static const int _maxEntries = 4;

  static final Map<LockBackdropBlurKey, ui.Image> _images =
      <LockBackdropBlurKey, ui.Image>{};
  static final Map<LockBackdropBlurKey, Future<bool>> _inFlight =
      <LockBackdropBlurKey, Future<bool>>{};
  static final Set<VoidCallback> _listeners = <VoidCallback>{};

  static void addListener(VoidCallback listener) => _listeners.add(listener);

  static void removeListener(VoidCallback listener) =>
      _listeners.remove(listener);

  static void _notify() {
    for (final listener in List<VoidCallback>.of(_listeners)) {
      listener();
    }
  }

  static void _disposeLater(Iterable<ui.Image> images) {
    final stale = images.toList(growable: false);
    if (stale.isEmpty) {
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      for (final image in stale) {
        image.dispose();
      }
    });
  }

  /// Returns the cached still for [key], marking it recently used, or null.
  static ui.Image? imageFor(LockBackdropBlurKey key) {
    final image = _images.remove(key);
    if (image == null) {
      return null;
    }
    _images[key] = image;
    return image;
  }

  /// Stores [image] as the still for [key], dropping old images after the next
  /// frame once the dependent widgets have rebuilt with the new cache state.
  static void put(LockBackdropBlurKey key, ui.Image image) {
    final previous = _images.remove(key);
    if (previous != null) {
      // Another backdrop already baked this key while we were working; keep
      // its still and discard the duplicate.
      _images[key] = previous;
      image.dispose();
      return;
    }

    _images[key] = image;
    final stale = <ui.Image>[];
    while (_images.length > _maxEntries) {
      final oldestKey = _images.keys.first;
      final oldest = _images.remove(oldestKey);
      if (oldest != null) {
        stale.add(oldest);
      }
    }
    if (stale.isNotEmpty) {
      _disposeLater(stale);
    }
    _notify();
  }

  /// Warms one blurred still for [request], sharing one bake between callers
  /// that need the same key at the same time. Returns whether the key is in
  /// the cache when the work settles.
  static Future<bool> warm(LockBackdropBlurRequest request) {
    final key = request.key;
    if (_images.containsKey(key)) {
      return Future<bool>.value(true);
    }
    final existing = _inFlight[key];
    if (existing != null) {
      return existing;
    }
    final future = _warmOnce(request);
    _inFlight[key] = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_inFlight[key], future)) {
          _inFlight.remove(key);
        }
      }),
    );
    return future;
  }

  static Future<bool> _warmOnce(LockBackdropBlurRequest request) async {
    final key = request.key;
    ui.Image? image;
    try {
      image = await _bake(request);
    } on Object {
      return false;
    }
    if (image == null) {
      return false;
    }
    try {
      put(key, image);
    } on Object {
      image.dispose();
      return false;
    }
    return true;
  }

  /// Decodes the wallpaper and bakes one blurred still at the key's resolution.
  static Future<ui.Image?> _bake(LockBackdropBlurRequest request) async {
    final key = request.key;
    final decodeZoom = (key.zoom * 2).ceil() / 2;
    final provider = wallpaperImageProvider(
      request.resource,
      targetPixelSize: key.wallpaperPixelSize * decodeZoom,
    );
    final stream = provider.resolve(request.configuration);
    final completer = Completer<ImageInfo>();
    late final ImageStreamListener listener;
    var subscribed = true;

    void removeListener() {
      if (!subscribed) {
        return;
      }
      subscribed = false;
      stream.removeListener(listener);
    }

    listener = ImageStreamListener(
      (info, _) {
        if (completer.isCompleted) {
          info.dispose();
          return;
        }
        completer.complete(info);
      },
      onError: (error, stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
    );
    stream.addListener(listener);

    ui.Image source;
    try {
      final info = await completer.future;
      try {
        source = info.image.clone();
      } finally {
        info.dispose();
      }
    } on Object {
      return null;
    } finally {
      removeListener();
    }

    try {
      final physicalWidth = key.width.toDouble();
      final physicalHeight = key.height.toDouble();
      final full = ui.Rect.fromLTWH(0, 0, physicalWidth, physicalHeight);
      final targetRect = ui.Rect.fromLTRB(
        key.wallpaperRect.left * key.pixelRatio,
        key.wallpaperRect.top * key.pixelRatio,
        key.wallpaperRect.right * key.pixelRatio,
        key.wallpaperRect.bottom * key.pixelRatio,
      );
      final sourceRect = wallpaperSourceRect(
        imageSize: ui.Size(source.width.toDouble(), source.height.toDouble()),
        screenSize: key.wallpaperPixelSize,
        alignment: key.alignment,
        zoom: key.zoom,
      );
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final blur = ui.Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: key.blurRadius * key.pixelRatio,
          sigmaY: key.blurRadius * key.pixelRatio,
          tileMode: ui.TileMode.clamp,
        );
      canvas.saveLayer(full, blur);
      canvas.drawRect(full, ui.Paint()..color = ui.Color(key.background));
      canvas.drawImageRect(
        source,
        sourceRect,
        targetRect,
        ui.Paint()..filterQuality = ui.FilterQuality.low,
      );
      if (key.darkness > 0.0) {
        canvas.drawRect(
          targetRect,
          ui.Paint()
            ..color = request.darknessColor.withValues(alpha: key.darkness),
        );
      }
      canvas.restore();
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(key.width, key.height);
      } finally {
        picture.dispose();
      }
    } on Object {
      return null;
    } finally {
      source.dispose();
    }
  }
}
