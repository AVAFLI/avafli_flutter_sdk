// Haptic feedback for the V2 experience (3.4.0).
//
// One entry point — [AvafliHaptics.perform] — so every button, link, toggle
// and outcome in the drawer taps the same small vocabulary, and the host
// app has one switch (`AvafliOptions.hapticsEnabled`) to turn it all off.
//
// Design rules:
//   * Fire on the gesture, before any async work, so the feedback lands
//     with the finger — never after a network round-trip.
//   * Outcomes (a verified code, a wrong code, the daily celebration) fire
//     where the outcome is decided, once.
//   * The platform channel is only touched on iOS and Android. Anywhere
//     else — the web, desktop, and the `flutter test` VM on a Mac — the
//     call is a no-op, so widget tests never reach an unmocked channel.
//   * Tests set [AvafliHaptics.sink] to capture what fired instead.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// What kind of moment is being marked. The kinds map to the platform's
/// standard feedback so the drawer feels like the host app, not louder.
enum AvafliHapticKind {
  /// A button, link or icon was tapped (light impact).
  tap,

  /// A checkbox or option flipped (selection click).
  select,

  /// Something completed — email accepted, code verified, claim sent
  /// (medium impact).
  success,

  /// A soft problem (heavy impact).
  warning,

  /// A wrong code or failed submit (vibrate).
  error,

  /// The daily claim celebration: a short medium → heavy sequence.
  celebrate,
}

/// Receives every haptic the SDK would have played. Set by tests.
typedef AvafliHapticSink = void Function(AvafliHapticKind kind);

class AvafliHaptics {
  AvafliHaptics._();

  /// Master switch, mirrored from `AvafliOptions.hapticsEnabled` by
  /// `Avafli.configure`. Default on.
  static bool enabled = true;

  /// When non-null every call is routed here and the platform is not
  /// touched. Tests set this to assert which kind fired for which event;
  /// `enabled == false` still short-circuits before the sink.
  static AvafliHapticSink? sink;

  /// Gap inside the [AvafliHapticKind.celebrate] sequence.
  static const Duration celebrateGap = Duration(milliseconds: 60);

  /// Play [kind] (or hand it to [sink]). Never throws; never awaits.
  static void perform(AvafliHapticKind kind) {
    if (!enabled) return;
    final s = sink;
    if (s != null) {
      s(kind);
      return;
    }
    if (!_platformHasHaptics) return;
    unawaited(_play(kind));
  }

  /// Wrap a tap handler so the haptic fires first, then the handler. A null
  /// handler stays null so the gesture stays disabled.
  static VoidCallback? tapping(VoidCallback? onTap,
      [AvafliHapticKind kind = AvafliHapticKind.tap]) {
    if (onTap == null) return null;
    return () {
      perform(kind);
      onTap();
    };
  }

  static bool get _platformHasHaptics {
    if (kIsWeb) return false;
    try {
      return Platform.isIOS || Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _play(AvafliHapticKind kind) async {
    try {
      switch (kind) {
        case AvafliHapticKind.tap:
          await HapticFeedback.lightImpact();
        case AvafliHapticKind.select:
          await HapticFeedback.selectionClick();
        case AvafliHapticKind.success:
          await HapticFeedback.mediumImpact();
        case AvafliHapticKind.warning:
          await HapticFeedback.heavyImpact();
        case AvafliHapticKind.error:
          await HapticFeedback.vibrate();
        case AvafliHapticKind.celebrate:
          await HapticFeedback.mediumImpact();
          await Future<void>.delayed(celebrateGap);
          await HapticFeedback.heavyImpact();
      }
    } catch (_) {
      // Haptics are decoration — a missing engine is never an error.
    }
  }
}
