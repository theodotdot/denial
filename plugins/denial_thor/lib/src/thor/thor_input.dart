import 'package:flutter/services.dart';

/// Semantic actions the Thor shell accepts from the pad or a keyboard.
///
/// The physical source is deliberately outside this layer: InputPlumber maps
/// the controller to ordinary keys, so the shell widgets only see actions.
enum ThorInputAction {
  up,
  down,
  left,
  right,
  activate,
  back,
  toggleOsk,
  options,
  quickSettings,
  home,
  recents,
  drawer,
}

/// Physical controller buttons as distinct tokens for shell features that
/// need the pad itself, such as controller unlock patterns.
enum ThorPadButton {
  a('A', 'A'),
  b('B', 'B'),
  x('X', 'X'),
  y('Y', 'Y'),
  up('U', '↑'),
  down('D', '↓'),
  left('L', '←'),
  right('R', '→'),
  start('S', 'Start'),
  select('E', 'Select'),
  home('H', 'Home'),
  quickAccess('Q', 'Quick'),
  ayn('N', 'AYN'),
  leftBumper('P', 'LB'),
  rightBumper('O', 'RB');

  const ThorPadButton(this.token, this.label);

  /// Single-character token sent to the compositor combo record.
  final String token;
  final String label;
}

/// Maps hardware keys to semantic shell actions.
///
/// Arrow keys and activation/back are the baseline that works with a plain
/// keyboard and the InputPlumber keyboard translation. No pointer motion is
/// synthesized here.
class ThorInputController {
  const ThorInputController();

  /// The physical pad button a plain (modifier-free) key stands for.
  ///
  /// The Denial InputPlumber profile uses dedicated function keys for the
  /// face buttons, Start/Select and AYN so no shell action holds a modifier.
  ThorPadButton? padButtonFor(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      return ThorPadButton.a;
    }
    if (key == LogicalKeyboardKey.escape) return ThorPadButton.b;
    if (key == LogicalKeyboardKey.f16) return ThorPadButton.x;
    if (key == LogicalKeyboardKey.f13) return ThorPadButton.y;
    if (key == LogicalKeyboardKey.arrowUp) return ThorPadButton.up;
    if (key == LogicalKeyboardKey.arrowDown) return ThorPadButton.down;
    if (key == LogicalKeyboardKey.arrowLeft) return ThorPadButton.left;
    if (key == LogicalKeyboardKey.arrowRight) return ThorPadButton.right;
    if (key == LogicalKeyboardKey.f17) return ThorPadButton.start;
    if (key == LogicalKeyboardKey.f18) return ThorPadButton.select;
    if (key == LogicalKeyboardKey.tab || key == LogicalKeyboardKey.f21) {
      return ThorPadButton.home;
    }
    if (key == LogicalKeyboardKey.f14 ||
        key == LogicalKeyboardKey.contextMenu) {
      return ThorPadButton.quickAccess;
    }
    if (key == LogicalKeyboardKey.f15) return ThorPadButton.ayn;
    if (key == LogicalKeyboardKey.f19) return ThorPadButton.leftBumper;
    if (key == LogicalKeyboardKey.f20) return ThorPadButton.rightBumper;
    return null;
  }

  ThorInputAction? actionFor(
    LogicalKeyboardKey key, {
    bool metaPressed = false,
  }) {
    if (metaPressed) {
      // InputPlumber's niri profile sends Super+Q for QuickAccess,
      // Super+Space for Select, Super+N for Start, Super+A for AYN.
      if (key == LogicalKeyboardKey.keyQ) return ThorInputAction.options;
      if (key == LogicalKeyboardKey.keyA) return ThorInputAction.quickSettings;
      if (key == LogicalKeyboardKey.keyN) return ThorInputAction.recents;
      if (key == LogicalKeyboardKey.space) return ThorInputAction.drawer;
    }
    // Denial's InputPlumber profile maps the AYN key to F15, so quick
    // settings needs no Super chord (and no modifier state to get stuck).
    if (key == LogicalKeyboardKey.f15) return ThorInputAction.quickSettings;
    if (key == LogicalKeyboardKey.f17) return ThorInputAction.recents;
    if (key == LogicalKeyboardKey.f18) return ThorInputAction.drawer;
    if (key == LogicalKeyboardKey.arrowUp) return ThorInputAction.up;
    if (key == LogicalKeyboardKey.arrowDown) return ThorInputAction.down;
    if (key == LogicalKeyboardKey.arrowLeft) return ThorInputAction.left;
    if (key == LogicalKeyboardKey.arrowRight) return ThorInputAction.right;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      return ThorInputAction.activate;
    }
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.backspace) {
      return ThorInputAction.back;
    }
    // Physical Y arrives as F13 through the Denial InputPlumber profile and
    // toggles the OSK; plain Y and QuickAccess open the window menu.
    if (key == LogicalKeyboardKey.f13) return ThorInputAction.toggleOsk;
    if (key == LogicalKeyboardKey.keyY ||
        key == LogicalKeyboardKey.f14 ||
        key == LogicalKeyboardKey.contextMenu) {
      return ThorInputAction.options;
    }
    if (key == LogicalKeyboardKey.tab) return ThorInputAction.home;
    return null;
  }
}
