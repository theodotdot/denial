import 'dart:ui' show Size;

import 'package:denial_flutter_sdk/environment.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a camera is a place on the panel', () {
    expect(
      FrontCamera.parse(
        '{"panel_width": 1264, "panel_height": 2780, '
        '"center_x": 632, "center_y": 79}',
      ),
      const FrontCamera(center: Offset(0.5, 79 / 2780)),
    );
    expect(
      FrontCamera.parse(
        '{"panel_width": 1000, "panel_height": 2000, "center_x": 500, '
        '"center_y": 80.5, "under_display": true, "later": 1}',
      ),
      const FrontCamera(center: Offset(0.5, 0.04025), underDisplay: true),
    );
    expect(
      FrontCamera.parse(
        '{"panel_width": 1000, "panel_height": 2000, "center_x": 100, '
        '"center_y": 80, "radius": 40}',
      ),
      const FrontCamera(center: Offset(0.1, 0.04), radius: 0.04),
    );
  });

  test('a top camera hole sets the top inset', () {
    final redfin = FrontCamera.parse(
      '{"panel_width": 1080, "panel_height": 2340, "center_x": 81, '
      '"center_y": 77, "radius": 40}',
    );
    expect(redfin!.topInsetFor(const Size(540, 1170)), 60);
    expect(
      const FrontCamera(center: Offset(0.5, 0.04))
          .topInsetFor(const Size(540, 1170)),
      FrontCamera.defaultTopInset,
    );
    expect(
      const FrontCamera(
        center: Offset(0.5, 0.04),
        underDisplay: true,
        radius: 0.04,
      ).topInsetFor(const Size(540, 1170)),
      FrontCamera.defaultTopInset,
    );
    expect(
      const FrontCamera(
        center: Offset(0.5, 0.6),
        radius: 0.04,
      ).topInsetFor(const Size(540, 1170)),
      FrontCamera.defaultTopInset,
    );
  });

  test('anything else is no camera', () {
    for (final text in [
      '',
      '[]',
      '{}',
      '{"panel_width": 1000, "panel_height": 2000, "center_x": 500}',
      '{"panel_width": 0, "panel_height": 0, "center_x": 0, "center_y": 0}',
      '{"panel_width": 1000, "panel_height": 2000, "center_x": 500, '
          '"center_y": 2000}',
      '{"panel_width": "1000", "panel_height": 2000, "center_x": 500, '
          '"center_y": 80}',
    ]) {
      expect(FrontCamera.parse(text), isNull, reason: text);
    }
  });
}
