import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_flutter_sdk/state.dart';

import 'thor_input.dart';

String thorLockGroup(int monitorId) => 'lock:$monitorId';

/// The lock asks for the numeric PIN rather than the account password.
bool thorPinMode(AuthenticationState auth) =>
    auth.pinConfigured && (auth.prompt?.isPin ?? true);

@immutable
class ThorLockPinState {
  const ThorLockPinState({
    this.filled = 0,
    this.submitted = false,
    this.wrong = false,
  });

  /// Digits entered into the current attempt; never the digits themselves.
  final int filled;
  final bool submitted;
  final bool wrong;

  @override
  bool operator ==(Object other) =>
      other is ThorLockPinState &&
      other.filled == filled &&
      other.submitted == submitted &&
      other.wrong == wrong;

  @override
  int get hashCode => Object.hash(filled, submitted, wrong);
}

final thorLockPinProvider =
    NotifierProvider<ThorLockPinController, ThorLockPinState>(
      ThorLockPinController.new,
    );

/// Owns the lock PIN entry independently of the two panel subtrees.
///
/// Digits stay in this controller until the attempt is complete, then reach
/// deniald as one response. The top panel reads only the filled count, and
/// the bottom panel's numeric keypad is the only editor while locked, so a
/// client editor can never receive lock input.
class ThorLockPinController extends Notifier<ThorLockPinState> {
  final List<int> _digits = <int>[];
  bool _pendingSubmit = false;

  @override
  ThorLockPinState build() {
    ref.listen<AuthenticationState>(authenticationProvider, _onAuthChanged);
    ref.onDispose(_scrub);
    return const ThorLockPinState();
  }

  void _scrub() {
    _digits.fillRange(0, _digits.length, 0);
    _digits.clear();
  }

  void reset() {
    _scrub();
    _pendingSubmit = false;
    state = const ThorLockPinState();
  }

  bool _acceptsInput(AuthenticationState auth) =>
      auth.locked &&
      auth.available &&
      !auth.rateLimited &&
      !state.submitted &&
      thorPinMode(auth);

  void press(int digit) {
    final auth = ref.read(authenticationProvider);
    if (!_acceptsInput(auth)) return;
    final length = auth.pinLength;
    if (length <= 0 || _digits.length >= length) return;
    _digits.add(0x30 + digit);
    state = ThorLockPinState(
      filled: _digits.length,
      submitted: state.submitted,
      wrong: false,
    );
    // A failed attempt ends deniald's prompt; the next digit opens another.
    if (!auth.busy) {
      ref.read(authenticationProvider.notifier).begin(password: false);
    }
    if (_digits.length == length) _submit();
  }

  void backspace() {
    if (state.submitted || _digits.isEmpty) return;
    _digits.removeLast();
    state = ThorLockPinState(filled: _digits.length, wrong: state.wrong);
  }

  void clear() {
    if (state.submitted || _digits.isEmpty) return;
    _scrub();
    state = ThorLockPinState(filled: 0, wrong: state.wrong);
  }

  void _submit() {
    final auth = ref.read(authenticationProvider);
    final prompt = auth.prompt;
    if (!auth.busy || prompt == null || !prompt.isPin) {
      // The prompt is still on its way; submit as soon as it lands.
      _pendingSubmit = true;
      return;
    }
    _pendingSubmit = false;
    final pin = String.fromCharCodes(_digits);
    _scrub();
    state = const ThorLockPinState(submitted: true);
    ref.read(authenticationProvider.notifier).respond(pin);
  }

  void _onAuthChanged(AuthenticationState? previous, AuthenticationState next) {
    if (!next.locked) {
      if (state != const ThorLockPinState()) reset();
      return;
    }
    if (_pendingSubmit && next.busy && (next.prompt?.isPin ?? false)) {
      _submit();
      return;
    }
    if (!state.submitted || !(previous?.busy ?? false) || next.busy) return;
    final failed = next.resultIsError;
    _scrub();
    _pendingSubmit = false;
    state = ThorLockPinState(wrong: failed && next.locked);
  }
}

@immutable
class ThorLockComboState {
  const ThorLockComboState({
    this.symbols = const <ThorPadButton>[],
    this.submitted = false,
    this.wrong = false,
  });

  final List<ThorPadButton> symbols;
  final bool submitted;
  final bool wrong;

  int get filled => symbols.length;

  @override
  bool operator ==(Object other) =>
      other is ThorLockComboState &&
      listEquals(other.symbols, symbols) &&
      other.submitted == submitted &&
      other.wrong == wrong;

  @override
  int get hashCode => Object.hash(Object.hashAll(symbols), submitted, wrong);
}

final thorLockComboProvider =
    NotifierProvider<ThorLockComboController, ThorLockComboState>(
      ThorLockComboController.new,
    );

/// Collects physical pad buttons while locked and submits a complete
/// controller unlock pattern as one authentication attempt.
class ThorLockComboController extends Notifier<ThorLockComboState> {
  Timer? _resetTimer;

  @override
  ThorLockComboState build() {
    ref.listen<AuthenticationState>(authenticationProvider, _onAuthChanged);
    ref.onDispose(() => _resetTimer?.cancel());
    return const ThorLockComboState();
  }

  void reset() {
    _resetTimer?.cancel();
    _resetTimer = null;
    state = const ThorLockComboState();
  }

  bool _acceptsInput(AuthenticationState auth) =>
      auth.locked &&
      auth.available &&
      !auth.rateLimited &&
      !state.submitted &&
      auth.comboLength > 0;

  void press(ThorPadButton button) {
    final auth = ref.read(authenticationProvider);
    if (!_acceptsInput(auth)) return;
    final length = auth.comboLength;
    if (length <= 0 || state.symbols.length >= length) return;
    final next = List<ThorPadButton>.of(state.symbols)..add(button);
    state = ThorLockComboState(
      symbols: List<ThorPadButton>.unmodifiable(next),
      wrong: false,
    );
    _armTimeout();
    if (next.length == length) _submit();
  }

  void _armTimeout() {
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 3), () {
      _resetTimer = null;
      if (!ref.mounted || state.submitted || state.symbols.isEmpty) return;
      state = const ThorLockComboState();
    });
  }

  void _submit() {
    final auth = ref.read(authenticationProvider);
    if (!auth.locked || !auth.available || auth.rateLimited) return;
    _resetTimer?.cancel();
    _resetTimer = null;
    final sequence = state.symbols.map((button) => button.token).join();
    state = ThorLockComboState(symbols: state.symbols, submitted: true);
    ref.read(authenticationProvider.notifier).submitCombo(sequence);
  }

  void _onAuthChanged(AuthenticationState? previous, AuthenticationState next) {
    if (!next.locked) {
      if (state != const ThorLockComboState()) reset();
      return;
    }
    if (!state.submitted) return;
    if (!next.busy && next.resultIsError) {
      _resetTimer?.cancel();
      _resetTimer = null;
      state = const ThorLockComboState(wrong: true);
    }
  }
}
