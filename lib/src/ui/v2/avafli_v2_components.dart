// Reusable pieces of the V2 experience, matched to the Figma components:
// TOP UI header, Cash/Prize tile, STREAK STEP rail, CONFIRMATION bar, CTA.
//
// Mirrors the iOS SDK's AvafliV2Components.swift.

import 'dart:async';

import 'package:flutter/material.dart';

import 'avafli_haptics.dart';
import 'avafli_v2_effects.dart';
import 'avafli_v2_legal.dart';
import 'avafli_v2_strings.dart';
import 'avafli_v2_svg_icon.dart';
import 'avafli_v2_theme.dart';

// ---------------------------------------------------------------------------
// Drawer chrome
// ---------------------------------------------------------------------------

/// The little grab handle at the top of the drawer (Figma "TAB").
class AvafliV2TabGrabber extends StatelessWidget {
  const AvafliV2TabGrabber({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 51,
      height: 5,
      decoration: BoxDecoration(
        color: const Color(0x66FFFFFF),
        borderRadius: BorderRadius.circular(2.5),
      ),
    );
  }
}

/// TOP UI: "?" circle • publisher logo • "X" circle.
/// The logo is one of the three publisher-configurable elements.
/// When [showsBack] is true the "?" is replaced by a back ARROW.
class AvafliV2Header extends StatelessWidget {
  final String? logoUrl;
  final bool showsBack;
  final VoidCallback onBack;
  final VoidCallback onInfo;
  final VoidCallback onClose;

  const AvafliV2Header({
    super.key,
    required this.logoUrl,
    this.showsBack = false,
    this.onBack = _noop,
    required this.onInfo,
    required this.onClose,
  });

  static void _noop() {}

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          _circleButton(
            onTap: showsBack ? onBack : onInfo,
            child: showsBack
                ? const Icon(Icons.chevron_left, size: 20, color: Colors.white)
                : Text('?', style: AvafliV2Font.inter(16)),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 210, maxHeight: 60),
                child: _logo(),
              ),
            ),
          ),
          _circleButton(
            onTap: onClose,
            child: const AvafliV2BrandIcon(
              AvafliV2BrandGlyphs.close,
              width: 12,
              height: 12,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _logo() {
    final url = logoUrl;
    if (url != null && url.isNotEmpty) {
      return Image.network(
        url,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        // Cache hits (the prewarmed path) render synchronously; a cold load
        // eases in rather than popping a frame after the drawer appears.
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) return child;
          return AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            child: child,
          );
        },
      );
    }
    // Title-case wordmark, Inter Black 28 — matches iOS's fallback exactly.
    return Text('Avafli',
        style: AvafliV2Font.inter(28, weight: FontWeight.w900));
  }

  Widget _circleButton({required VoidCallback onTap, required Widget child}) {
    return GestureDetector(
      // 3.4.0: icon buttons (back / ? / close) tap-haptic on the gesture.
      onTap: AvafliHaptics.tapping(onTap),
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(
          color: AvafliV2Colors.deepCharcoal,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: child,
      ),
    );
  }
}

/// Keyboard-aware focus helper: scrolls its child into view whenever
/// [focusNode] gains focus, so a field near the bottom of a form screen is
/// never left hidden under the software keyboard.
///
/// Flutter's built-in caret-reveal only nudges the caret line visible; on
/// short drawers (the experience sheet is ~90% of a possibly-small screen,
/// shrunk further by the keyboard via `resizeToAvoidBottomInset`) that can
/// leave the field's label or error clipped. This waits one beat for the
/// keyboard animation to change the viewport, then centers the whole wrapped
/// field in the nearest enclosing [Scrollable]. No-op when there is no
/// enclosing scrollable or the focus was lost meanwhile.
class AvafliV2EnsureVisible extends StatefulWidget {
  final FocusNode focusNode;
  final Widget child;

  const AvafliV2EnsureVisible({
    super.key,
    required this.focusNode,
    required this.child,
  });

  @override
  State<AvafliV2EnsureVisible> createState() => _AvafliV2EnsureVisibleState();
}

class _AvafliV2EnsureVisibleState extends State<AvafliV2EnsureVisible> {
  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(AvafliV2EnsureVisible oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChanged);
      widget.focusNode.addListener(_onFocusChanged);
    }
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    widget.focusNode.removeListener(_onFocusChanged);
    super.dispose();
  }

  void _onFocusChanged() {
    if (!widget.focusNode.hasFocus) {
      _settleTimer?.cancel();
      _settleTimer = null;
      return;
    }
    // Let the keyboard resize the viewport first — ensureVisible against the
    // pre-keyboard geometry would scroll to a position that is immediately
    // stale. A cancelable timer so a disposed field never fires.
    _settleTimer?.cancel();
    _settleTimer = Timer(const Duration(milliseconds: 320), () {
      _settleTimer = null;
      if (!mounted || !widget.focusNode.hasFocus) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Natural keyboard dismissal for every SDK input screen, in one place:
///
/// * **Drag** — a user-initiated scroll (a [ScrollStartNotification] carrying
///   `dragDetails`) closes the keyboard, matching
///   `ScrollViewKeyboardDismissBehavior.onDrag`. Implemented via the
///   notification rather than `SingleChildScrollView.keyboardDismissBehavior`
///   because that parameter doesn't exist at this package's minimum Flutter
///   (3.24). Programmatic scrolls ([Scrollable.ensureVisible] from
///   [AvafliV2EnsureVisible], autocomplete reveals) carry no `dragDetails`
///   and never dismiss.
/// * **Tap** — a tap that nothing else claims (empty space, copy, images)
///   unfocuses. Buttons, checkboxes, links and the fields themselves win the
///   gesture arena as before, so nothing changes for real controls.
///
/// Wrap a whole input screen (not just its scrollable) so the header and any
/// pinned footer also dismiss on tap.
class AvafliV2KeyboardDismiss extends StatelessWidget {
  final Widget child;

  const AvafliV2KeyboardDismiss({super.key, required this.child});

  static void _unfocus() {
    final focus = FocusManager.instance.primaryFocus;
    // Only drop focus that is actually showing a keyboard-ish editable —
    // unfocusing scope nodes wholesale can break traversal.
    if (focus != null && focus.hasFocus && focus.context != null) {
      focus.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollStartNotification>(
      onNotification: (notification) {
        if (notification.dragDetails != null) _unfocus();
        return false; // observe only — never swallow the notification.
      },
      child: GestureDetector(
        onTap: _unfocus,
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        child: child,
      ),
    );
  }
}

/// Soft email-verification nudge: a small, persistent pill on the streak
/// dashboard shown while the person's newly-typed email is unverified. A mail
/// glyph + "Verify your email" in the publisher accent, tappable, subtle — it
/// reads as a gentle prompt, not an error, and never blocks play.
class AvafliV2VerifyEmailChip extends StatelessWidget {
  final Color accent;
  final VoidCallback onTap;

  const AvafliV2VerifyEmailChip({
    super.key,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: AvafliV2Strings.emailVerifyChip,
      child: GestureDetector(
        onTap: AvafliHaptics.tapping(onTap),
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            // A faint wash of the accent — tinted, not loud; a nudge.
            color: accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: accent.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.mail_outline, size: 16, color: accent),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  AvafliV2Strings.emailVerifyChip,
                  style: AvafliV2Font.inter(
                    13,
                    weight: FontWeight.w700,
                    color: accent,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right, size: 16, color: accent),
            ],
          ),
        ),
      ),
    );
  }
}

// NOTE (2.9.3): `AvafliV2TopGlow` — the radial primary-color glow that bled
// from the top of the drawer into gunmetal — was DELETED. 2.9.0 already
// dropped it from the capture screen; Ryan's direction is that NO screen
// carries it: every screen sits on the flat gunmetal drawer surface. (The
// gold-sparkle prize art on the winner-flow screens is unrelated and stays.)

// ---------------------------------------------------------------------------
// Prize presentation
// ---------------------------------------------------------------------------

/// Whether the prize renders the cash lockup (mirrors iOS `isCashPrize`).
bool avafliV2IsCashPrize(String description) =>
    description.isEmpty || description.toLowerCase().contains('cash');

/// Leading-character article rule (mirrors iOS): keyed off the LEADING token —
/// "$500 Amazon..." reads "a five-hundred...", so any non-letter start takes
/// "a"; only a leading vowel takes "an". No article ('') when the description
/// is a COUNT ("5,000 Gems" → "Win 5,000 Gems") or already carries one.
String avafliV2Article(String description) {
  final trimmed = description.trim();
  if (trimmed.isEmpty) return 'a';
  final firstWord = trimmed.split(RegExp(r'\s+')).first;
  if (const {'a', 'an', 'the'}.contains(firstWord.toLowerCase())) return '';
  if (RegExp(r'^[0-9][0-9,.]*\+?$').hasMatch(firstWord)) return '';
  final first = trimmed[0];
  if (!RegExp(r'[a-zA-Z]').hasMatch(first)) return 'a';
  return 'AEIOU'.contains(first.toUpperCase()) ? 'an' : 'a';
}

/// The prize name as it should read on its own: the trimmed description with
/// a leading "Win " (any case, followed by whitespace) removed, so a
/// description typed as "Win a trip to Italy" never builds "Win Win …" or
/// "You've won: Win …" (3.4.1).
String avafliV2PrizeName(String description) {
  final trimmed = description.trim();
  final m = RegExp(r'^win\s+', caseSensitive: false).firstMatch(trimmed);
  return m == null ? trimmed : trimmed.substring(m.end).trimLeft();
}

/// "Win a PlayStation 5" / "Win an iPhone" / "Win 5,000 Gems".
String avafliV2WinText(String description) {
  final name = avafliV2PrizeName(description);
  final a = avafliV2Article(name);
  return a.isEmpty ? 'Win $name' : 'Win $a $name';
}

/// The cash lockup headline: "$1,000.00 CASH PRIZE".
String _avafliV2CashHeadline(int value) =>
    '\$${avafliV2FormatInt(value)}.00 CASH PRIZE';

/// The winner-splash headline under "You've won:" (3.4.1). Cash → the
/// "$1,000.00 CASH PRIZE" lockup; otherwise the prize NAME with a capitalised
/// article — "A Trip to Italy", "An iPhone 16", "A $500 Amazon Gift Card",
/// "15,000 GEMS" (no article added for a count or when the name already
/// carries one — that article is capitalised, the rest keeps its casing).
/// Never the capture strip's "Win a …" form — "You've won: Win a trip" reads
/// wrong.
String avafliV2WonHeadline(String description, int value) {
  if (avafliV2IsCashPrize(description)) return _avafliV2CashHeadline(value);
  final name = avafliV2PrizeName(description);
  final a = avafliV2Article(name);
  if (a.isNotEmpty) return '${a[0].toUpperCase()}${a.substring(1)} $name';
  // A count ("15,000 GEMS") is left alone; a name that already carries an
  // article ("a trip to Italy") gets that article capitalised — it opens the
  // headline — and keeps the rest of its own casing.
  final words = name.split(RegExp(r'\s+'));
  if (const {'a', 'an', 'the'}.contains(words.first.toLowerCase())) {
    words[0] = '${words.first[0].toUpperCase()}${words.first.substring(1)}';
    return words.join(' ');
  }
  return name;
}

/// The prize as it reads mid-sentence in "I just won {this} in {app}!"
/// (3.4.1). Cash → "$1,000.00 in cash"; otherwise a lowercase article plus the
/// prize name — "a $500 Amazon Gift Card", "an iPhone 16", "15,000 GEMS". A
/// name that already starts with A/An/The gets that first word lowercased
/// ("a Trip to Italy").
String avafliV2WonShareText(String description, int value) {
  if (avafliV2IsCashPrize(description)) {
    return '\$${avafliV2FormatInt(value)}.00 in cash';
  }
  final name = avafliV2PrizeName(description);
  final a = avafliV2Article(name);
  if (a.isNotEmpty) return '$a $name';
  final words = name.split(RegExp(r'\s+'));
  if (const {'a', 'an', 'the'}.contains(words.first.toLowerCase())) {
    words[0] = words.first.toLowerCase();
    return words.join(' ');
  }
  return name;
}

/// The value subtitle is redundant when the prize name already states the
/// amount ("$500 Amazon Gift Card") — mirrors iOS.
bool avafliV2ShowsValueLine(String description, int value) =>
    value > 0 &&
    !description.contains('\$${avafliV2FormatInt(value)}') &&
    !description.contains('\$$value');

/// The white-strip headline on the Day-1 capture screen:
/// cash → "$1,000.00 CASH PRIZE"; other → "Win a $500 Amazon Gift Card".
/// The winner splash uses [avafliV2WonHeadline] (3.4.1).
/// Mirrors iOS `AvafliV2PrizeText.stripHeadline`.
String avafliV2StripHeadline(String description, int value) =>
    avafliV2IsCashPrize(description)
        ? _avafliV2CashHeadline(value)
        : avafliV2WinText(description);

/// Sponsor-of-record line for a NETWORK giveaway ("Sponsored by Avafli LLC"),
/// rendered as one small muted line directly beneath the prize wherever the
/// prize is presented (3.3.0). Legally required for shared giveaways. A
/// null/blank [text] builds [SizedBox.shrink] — an exclusive giveaway's layout
/// is byte-for-byte what it was before.
///
/// [onLight] picks the ink: false (default) is the secondary white used on the
/// dark prize card, true is the muted gunmetal used on the white prize strips
/// (Day-1 capture, winner splash). 11pt Inter medium — the smallest size the
/// SDK ships, still legible — with a top gap of [gap].
class AvafliV2SponsorDisclosure extends StatelessWidget {
  final String? text;
  final bool onLight;
  final double gap;
  final TextAlign textAlign;

  const AvafliV2SponsorDisclosure(
    this.text, {
    super.key,
    this.onLight = false,
    this.gap = 4,
    this.textAlign = TextAlign.center,
  });

  @override
  Widget build(BuildContext context) {
    final t = text?.trim();
    if (t == null || t.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: gap),
      child: Text(
        t,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: textAlign,
        style: AvafliV2Font.inter(
          11,
          weight: FontWeight.w500,
          color: onLight
              ? AvafliV2Colors.gunmetal.withValues(alpha: 0.7)
              : AvafliV2Colors.textSecondary,
          letterSpacing: 0.1,
          height: 1.2,
        ),
      ),
    );
  }
}

/// Day 2+ prize card (Joe's Aug-2026 dark full-bleed revision): the prize art
/// fills the WHOLE card, a solid black stats strip (streak + total entries)
/// sits inside the top edge, and the prize-derived headline rides the bottom
/// over a black→transparent scrim. The image is publisher-configurable
/// (prizeImageUrl); default is the bundled cash pile.
class AvafliV2PrizeCard extends StatelessWidget {
  final Color accent;
  final int streakDay;
  final int totalEntries;
  final String? prizeImageUrl;
  final int prizeValue;
  final String prizeDescription;
  final bool visitMode;

  /// Shared giveaway sponsor line, rendered under the headline lockup.
  /// Null → nothing, layout unchanged (3.3.0).
  final String? sponsorDisclosure;

  /// 3.3.9: with publisher art, drop the headline band — the card is the
  /// stats strip plus the whole 3:1 art. The caller must leave this false
  /// whenever a [sponsorDisclosure] has to show (the line rides in the
  /// headline band). Ignored for the bundled default art, which always keeps
  /// its overlay headline.
  final bool hideHeadline;

  const AvafliV2PrizeCard({
    super.key,
    required this.accent,
    required this.streakDay,
    required this.totalEntries,
    required this.prizeImageUrl,
    required this.prizeValue,
    required this.prizeDescription,
    this.visitMode = false,
    this.sponsorDisclosure,
    this.hideHeadline = false,
  });

  /// Cash prizes render Joe's right-aligned "WIN $1,000 / CASH PRIZE" lockup;
  /// other prizes render "Win a {Prize}" + "$X.00 VALUE!".
  bool get _isCashPrize => avafliV2IsCashPrize(prizeDescription);

  /// Publisher art is shown WHOLE: stats strip above it, headline in a solid
  /// band below it, nothing drawn over it (a 3:1 banner fits exactly; other
  /// shapes are cropped to the centre). The bundled default art keeps the
  /// full-bleed overlay design. (Mirrors web SDK 3.3.3.)
  bool get _hasPublisherArt => (prizeImageUrl ?? '').isNotEmpty;

  @override
  Widget build(BuildContext context) {
    if (_hasPublisherArt) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: ColoredBox(
          color: Colors.black,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _statsStrip(),
              AspectRatio(aspectRatio: 3, child: _hero()),
              if (!hideHeadline) _headline(),
            ],
          ),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: 200,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _hero(),
            Align(alignment: Alignment.topCenter, child: _statsStrip()),
            Align(alignment: Alignment.bottomCenter, child: _headline()),
          ],
        ),
      ),
    );
  }

  /// The prize art fills the whole card (publisher image, else the bundled
  /// cash pile).
  Widget _hero() {
    final url = prizeImageUrl;
    if (url != null && url.isNotEmpty) {
      // Normally already decoded by [AvafliV2ImageWarmer] (warmed the moment the
      // SDK learned the giveaway config), so it paints with the rest of the
      // card. A cold URL fades in over the card's dark background instead of
      // popping, and a broken one falls back to the bundled cash hero.
      return AvafliV2RemoteImage(
        url: url,
        fit: BoxFit.cover,
        placeholderColor: AvafliV2Colors.deepCharcoal,
        fallbackBuilder: (_) => _bundledHero(),
      );
    }
    return _bundledHero();
  }

  Widget _bundledHero() => Image.asset(
        AvafliV2Assets.cashHero,
        package: AvafliV2Assets.package,
        fit: BoxFit.cover,
      );

  /// Solid black strip inside the top of the card: accent title + white sub.
  Widget _statsStrip() {
    return Container(
      height: 46,
      color: Colors.black,
      child: Row(
        children: [
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AvafliV2BrandIcon(
                  AvafliV2BrandGlyphs.flame,
                  width: 18,
                  height: 22,
                  color: accent,
                ),
                const SizedBox(width: 7),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$streakDay ${visitMode ? 'VISIT' : 'DAY'} STREAK',
                      style: AvafliV2Font.inter(
                        15,
                        weight: FontWeight.w900,
                        color: accent,
                        letterSpacing: -0.3,
                        height: 1.1,
                      ),
                    ),
                    Text(
                      'Keep it going!',
                      style: AvafliV2Font.inter(
                        12,
                        weight: FontWeight.w500,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Transform.rotate(
                  angle: -25 * 3.1415926535 / 180,
                  child: AvafliV2BrandIcon(
                    AvafliV2BrandGlyphs.ticket,
                    width: 22,
                    height: 15,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Counts up when the total changes (the Day 2+ reveal
                    // counts up from the pre-claim total) and pops Joe's
                    // one-shot confetti-burst GIF as it lands.
                    AvafliV2CountUpText(value: totalEntries, accent: accent),
                    Text(
                      'Total Entries',
                      style: AvafliV2Font.inter(
                        12,
                        weight: FontWeight.w500,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Prize headline over the bottom scrim.
  Widget _headline() {
    if (_hasPublisherArt) {
      // Solid band under the art instead of a scrim over it.
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.only(left: 14, right: 14, top: 8, bottom: 10),
        color: Colors.black,
        child: _isCashPrize ? _cashLockup() : _prizeLockup(),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(left: 14, right: 14, top: 34, bottom: 10),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0, 0.45, 1],
          colors: [
            Color(0x00000000),
            Color(0x8C000000), // black 55%
            Color(0xE6000000), // black 90%
          ],
        ),
      ),
      child: _isCashPrize ? _cashLockup() : _prizeLockup(),
    );
  }

  Widget _cashLockup() {
    // "WIN $1,000" (Black 44) over "CASH PRIZE" (Black 19), right-aligned.
    //
    // LEADING IS LOAD-BEARING. iOS gets away with `VStack(spacing: -5)`
    // because SwiftUI line boxes carry natural leading (~1.2) that absorbs the
    // negative spacing. A Flutter `height: 1.0` line box is exactly the font
    // size with NO leading, so Inter Black's overshoot plus the comma's
    // descender spilled out of the box and physically collided with the line
    // below it. Both lines now carry real leading (>= 1.15 == 0.23em of
    // descent space, far more than the ~0.11em the comma/"$" actually use)
    // and there is NO negative offset — the lines can never touch.
    //
    // The two lines share ONE FittedBox so a narrow screen scales the whole
    // lockup uniformly (iOS scales the VStack, not just its first line);
    // scaling a single line while the other stayed fixed is what turned a
    // tight lockup into an overlapping one on smaller devices.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                'WIN \$${avafliV2FormatInt(prizeValue)}',
                maxLines: 1,
                style: AvafliV2Font.inter(
                  44,
                  weight: FontWeight.w900,
                  letterSpacing: -2.2,
                  height: avafliV2HeadlineLineHeight,
                ),
              ),
              Text(
                'CASH PRIZE',
                maxLines: 1,
                style: AvafliV2Font.inter(
                  19,
                  weight: FontWeight.w900,
                  letterSpacing: -0.57,
                  height: avafliV2HeadlineLineHeight,
                ),
              ),
            ],
          ),
        ),
        // Shared giveaway only — follows the lockup's right alignment.
        AvafliV2SponsorDisclosure(sponsorDisclosure,
            textAlign: TextAlign.right),
      ],
    );
  }

  Widget _prizeLockup() {
    // Centered "Win a {Prize}" + accent "$X.00 VALUE!". Same leading rule as
    // the cash lockup — this one wraps to TWO lines ("Win a $500 Amazon Gift
    // Card"), so a 1.0 line box collided line-against-line on descenders.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // iOS parity (.minimumScaleFactor(0.55)): a long physical-prize name
        // SHRINKS to fit two lines instead of being cut off with an ellipsis.
        AvafliV2ShrinkToFitText(
          avafliV2WinText(prizeDescription),
          maxLines: 2,
          minScale: 0.55,
          textAlign: TextAlign.center,
          style: AvafliV2Font.inter(
            28,
            weight: FontWeight.w900,
            letterSpacing: -1.0,
            height: avafliV2HeadlineLineHeight,
          ),
        ),
        if (avafliV2ShowsValueLine(prizeDescription, prizeValue))
          Text(
            '\$${avafliV2FormatInt(prizeValue)}.00 VALUE!',
            style: AvafliV2Font.inter(
              15,
              weight: FontWeight.w900,
              color: accent,
            ),
          ),
        // Shared giveaway only.
        AvafliV2SponsorDisclosure(sponsorDisclosure),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Streak rail (STREAK STEP + MILESTONE tiles)
// ---------------------------------------------------------------------------

/// [ready] = today's tile before the user taps CLAIM (claim already granted
/// server-side, reveal withheld): glows like [active] but shows no checkmark.
enum AvafliV2TileState { completed, active, ready, locked }

/// One entry in the horizontally-scrolling streak rail — either a day tile or
/// a milestone "power-up" accelerator tile.
class AvafliV2RailEntry {
  final String id;
  final int? day;
  final int? entries;
  final AvafliV2TileState? state;
  final String? powerUpLabel;
  final int? powerUpBonus;
  final String? powerUpFootnote;

  const AvafliV2RailEntry.day({
    required this.id,
    required int this.day,
    required int this.entries,
    required AvafliV2TileState this.state,
  })  : powerUpLabel = null,
        powerUpBonus = null,
        powerUpFootnote = null;

  const AvafliV2RailEntry.powerUp({
    required this.id,
    required String label,
    required int bonus,
    required String footnote,
  })  : day = null,
        entries = null,
        state = null,
        powerUpLabel = label,
        powerUpBonus = bonus,
        powerUpFootnote = footnote;

  bool get isPowerUp => powerUpLabel != null;
}

/// Horizontally-scrolling rail of streak tiles with the "DAILY PROGRESS ▾"
/// pointer riding above the CURRENT tile. Auto-centers the active tile after
/// ~350ms (mirrors iOS `AvafliV2StreakRail`).
class AvafliV2StreakRail extends StatefulWidget {
  final Color accent;
  final List<AvafliV2RailEntry> entries;
  final String? activeID;
  final bool visitMode;

  const AvafliV2StreakRail({
    super.key,
    required this.accent,
    required this.entries,
    required this.activeID,
    this.visitMode = false,
  });

  @override
  State<AvafliV2StreakRail> createState() => _AvafliV2StreakRailState();
}

class _AvafliV2StreakRailState extends State<AvafliV2StreakRail> {
  final ScrollController _controller = ScrollController();

  static const double _tileWidth = 106;
  static const double _spacing = 12;
  static const double _hPadding = 24;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 350), _centerActive);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _centerActive() {
    if (!mounted || !_controller.hasClients) return;
    final index = widget.entries.indexWhere((e) => e.id == widget.activeID);
    if (index < 0) return;
    final tileCenter =
        _hPadding + index * (_tileWidth + _spacing) + _tileWidth / 2;
    final viewport = _controller.position.viewportDimension;
    final target = (tileCenter - viewport / 2)
        .clamp(0.0, _controller.position.maxScrollExtent);
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding:
          const EdgeInsets.only(left: _hPadding, right: _hPadding, bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < widget.entries.length; i++) ...[
            if (i > 0) const SizedBox(width: _spacing),
            // The "DAILY PROGRESS ▾" pointer rides ABOVE the current tile
            // and scrolls with it.
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _pointer(visible: widget.entries[i].id == widget.activeID),
                _tile(widget.entries[i]),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _pointer({required bool visible}) {
    return Opacity(
      opacity: visible ? 1 : 0,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.visitMode ? 'PROGRESS' : 'DAILY PROGRESS',
              style: AvafliV2Font.oswald(12),
              softWrap: false,
              overflow: TextOverflow.visible,
            ),
            const SizedBox(height: 2),
            const AvafliV2BrandIcon(
              AvafliV2BrandGlyphs.arrowDown,
              width: 10,
              height: 6,
              color: Colors.white,
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(AvafliV2RailEntry entry) {
    if (entry.isPowerUp) {
      return AvafliV2PowerUpTile(
        accent: widget.accent,
        label: entry.powerUpLabel!,
        bonus: entry.powerUpBonus!,
        footnote: entry.powerUpFootnote!,
      );
    }
    return AvafliV2StreakTile(
      accent: widget.accent,
      day: entry.day!,
      entries: entry.entries!,
      state: entry.state!,
      visitMode: widget.visitMode,
    );
  }
}

/// A single 106x134 streak day tile (completed / active / locked states).
class AvafliV2StreakTile extends StatefulWidget {
  final Color accent;
  final int day;
  final int entries;
  final AvafliV2TileState state;
  final bool visitMode;

  const AvafliV2StreakTile({
    super.key,
    required this.accent,
    required this.day,
    required this.entries,
    required this.state,
    this.visitMode = false,
  });

  @override
  State<AvafliV2StreakTile> createState() => _AvafliV2StreakTileState();
}

class _AvafliV2StreakTileState extends State<AvafliV2StreakTile> {
  /// One-shot: the confetti-burst GIF plays over the tile when it flips
  /// ready → active at the reveal beat, then removes itself. A tile that
  /// MOUNTS as active (already-claimed reopen) never bursts.
  bool _bursting = false;

  Color get accent => widget.accent;
  int get day => widget.day;
  int get entries => widget.entries;
  AvafliV2TileState get state => widget.state;

  String get _noun => widget.visitMode ? 'VISIT' : 'DAY';

  bool get _hasAccentBackground =>
      state == AvafliV2TileState.active || state == AvafliV2TileState.ready;

  @override
  void didUpdateWidget(AvafliV2StreakTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state == AvafliV2TileState.active &&
        oldWidget.state != AvafliV2TileState.active) {
      _bursting = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    switch (state) {
      case AvafliV2TileState.active:
        // Joe's settled active tile: breathing glow, drifting confetti
        // field, and the small check drawing into the icon slot. At the
        // reveal beat the confetti-burst GIF explodes once on top at ~150%
        // of the tile — overflowing the bounds like an explosion — then is
        // removed via the GIF's onFinished (see [_bursting]).
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            const Positioned(
              width: 152,
              height: 176,
              child: AvafliV2Confetti(count: 12, speed: 0.7),
            ),
            AvafliV2PulseGlow(accent: accent, child: _card()),
            if (_bursting)
              Positioned(
                width: 200,
                height: 200,
                child: IgnorePointer(
                  child: AvafliV2GifView(
                    AvafliV2Assets.confettiBurst,
                    onFinished: () {
                      if (mounted) setState(() => _bursting = false);
                    },
                  ),
                ),
              ),
          ],
        );
      case AvafliV2TileState.ready:
        // Pre-reveal the tile is CALM — a static glow only. Every moving
        // element (pulse, confetti, check draw) is saved for the single
        // celebration moment so nothing animates early.
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.75),
                blurRadius: 10,
              ),
            ],
          ),
          child: _card(),
        );
      case AvafliV2TileState.completed:
      case AvafliV2TileState.locked:
        return _card();
    }
  }

  Color get _numberColor {
    switch (state) {
      case AvafliV2TileState.completed:
        return accent;
      case AvafliV2TileState.active:
      case AvafliV2TileState.ready:
        return Colors.white;
      case AvafliV2TileState.locked:
        return AvafliV2Colors.foregroundSecondary;
    }
  }

  Color get _labelColor => state == AvafliV2TileState.locked
      ? AvafliV2Colors.foregroundSecondary
      : Colors.white;

  Widget _card() {
    return Container(
      width: 106,
      height: 134,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 3),
      decoration: BoxDecoration(
        color: _hasAccentBackground ? null : AvafliV2Colors.gunmetal,
        gradient: _hasAccentBackground
            ? RadialGradient(
                center: Alignment.topCenter,
                radius: 1.15,
                stops: const [0, 0.45, 1],
                colors: [
                  accent,
                  accent.withValues(alpha: 0.45),
                  AvafliV2Colors.gunmetal,
                ],
              )
            : null,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent, width: 2),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              day >= 31 ? '$_noun 31 +' : '$_noun $day',
              softWrap: false,
              overflow: TextOverflow.visible,
              style: AvafliV2Font.inter(12, weight: FontWeight.w700, height: 1),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  avafliV2FormatInt(entries),
                  maxLines: 1,
                  style: AvafliV2Font.inter(
                    30,
                    weight: FontWeight.w900,
                    color: _numberColor,
                    letterSpacing: -1.5,
                    height: 1.0,
                  ),
                ),
              ),
              Transform.translate(
                offset: const Offset(0, -2),
                child: Text(
                  'ENTRIES',
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: AvafliV2Font.inter(
                    15,
                    weight: FontWeight.w700,
                    color: _labelColor,
                    height: 1.1,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(width: 24, height: 24, child: Center(child: _icon())),
        ],
      ),
    );
  }

  Widget _icon() {
    switch (state) {
      case AvafliV2TileState.completed:
        return const SizedBox(
          width: 20,
          height: 20,
          child: AvafliV2AnimatedCheckmark(lineWidth: 2.5, animated: false),
        );
      case AvafliV2TileState.active:
        return const SizedBox(
          width: 20,
          height: 20,
          child: AvafliV2AnimatedCheckmark(lineWidth: 2.5),
        );
      case AvafliV2TileState.ready:
        // Joe's frames: the current tile pre-check shows ONLY the glowing
        // number — no icon. The enclosing 24x24 slot keeps its size so the
        // check can draw into place without the card resizing.
        return const SizedBox(width: 20, height: 20);
      case AvafliV2TileState.locked:
        return AvafliV2BrandIcon(
          AvafliV2BrandGlyphs.lock,
          width: 16,
          height: 20,
          color: _labelColor,
        );
    }
  }
}

/// The "STREAK BONUS!" accelerator tile (Figma MILESTONE TILE right half) —
/// "+25 EVERY DAY!".
class AvafliV2PowerUpTile extends StatelessWidget {
  final Color accent;
  final String label; // e.g. "1 WEEK"
  final int bonus; // e.g. 25
  final String footnote; // e.g. "STARTING TOMORROW"

  const AvafliV2PowerUpTile({
    super.key,
    required this.accent,
    required this.label,
    required this.bonus,
    required this.footnote,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 106,
      height: 134,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 3),
      decoration: BoxDecoration(
        color: accent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          const AvafliV2BrandIcon(
            AvafliV2BrandGlyphs.flame,
            width: 18,
            height: 24,
            color: Colors.white,
          ),
          const Spacer(),
          Text(
            '$label\nSTREAK BONUS!',
            textAlign: TextAlign.center,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: AvafliV2Font.inter(9, weight: FontWeight.w700, height: 1.1),
          ),
          const SizedBox(height: 7),
          Text(
            '+$bonus',
            softWrap: false,
            overflow: TextOverflow.visible,
            style: AvafliV2Font.inter(
              26,
              weight: FontWeight.w900,
              letterSpacing: -0.8,
              height: 1.0,
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -2),
            child: Text(
              'EVERY DAY!',
              softWrap: false,
              overflow: TextOverflow.visible,
              style:
                  AvafliV2Font.inter(14, weight: FontWeight.w900, height: 1.1),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            footnote,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: AvafliV2Font.oswald(8, bold: true),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Confirmation ("come back tomorrow") bar
// ---------------------------------------------------------------------------

class AvafliV2ComeBackBar extends StatefulWidget {
  final Color accent;
  final int nextEntries;
  final bool visitMode;

  /// Celebration open (auto-claim, Day 1 AND Day 2+): the bar's FIRST
  /// visible frame is the toast — "YOU'RE IN!" on Day 1 ([firstDay]),
  /// "YOU'RE ON A ROLL!" on Day 2+. It holds ~2.5s, then slides ONCE
  /// (carousel: out left, in from right) to the resting pitch — the pitch is
  /// NEVER visible before the toast on a celebration open. Non-celebration
  /// opens (already-claimed reopen, no grant) rest on the pitch, no toast.
  final bool celebrating;
  final int claimedEntries;

  /// Day 1 celebrates in place exactly like Day 2+ (the "You're in!" modal
  /// is gone) — only the toast headline differs.
  final bool firstDay;

  const AvafliV2ComeBackBar({
    super.key,
    required this.accent,
    required this.nextEntries,
    this.visitMode = false,
    this.celebrating = false,
    this.claimedEntries = 0,
    this.firstDay = false,
  });

  @override
  State<AvafliV2ComeBackBar> createState() => _AvafliV2ComeBackBarState();
}

class _AvafliV2ComeBackBarState extends State<AvafliV2ComeBackBar> {
  /// Whether the toast is on screen (the hold window). Seeded from
  /// [AvafliV2ComeBackBar.celebrating] so the toast is the bar's FIRST frame —
  /// no pitch flash, no slide-in. Only the toast → pitch handoff animates.
  late bool _showToast;
  Timer? _holdTimer;

  /// One-shot guard: the toast plays exactly once per bar, whether it was
  /// seeded at mount or arrived late.
  bool _toastPlayed = false;

  @override
  void initState() {
    super.initState();
    _showToast = widget.celebrating;
    if (_showToast) _startHold();
  }

  @override
  void didUpdateWidget(AvafliV2ComeBackBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Cache-first render: the dashboard now paints from cached values while
    // the network resolves, so the bar can MOUNT before the claim has been
    // staged. When the celebration arrives a moment later the toast slides in
    // from the right (the carousel's normal forward direction) instead of
    // being missed entirely — and, via [_toastPlayed], never twice.
    if (widget.celebrating && !oldWidget.celebrating && !_toastPlayed) {
      setState(() => _showToast = true);
      _startHold();
    }
  }

  /// Hold the toast a beat, then slide once to the resting pitch.
  void _startHold() {
    _toastPlayed = true;
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted) return;
      setState(() => _showToast = false);
    });
  }

  @override
  void dispose() {
    // Teardown-safe: never fire the hold timer after the bar is gone.
    _holdTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 71,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          // Carousel: every state slides IN from the right and OUT to the
          // left — one continuous forward direction, never a rewind. The
          // outgoing child's animation runs 1→0, so an off-screen-LEFT
          // `begin` drives it out the leading edge.
          ClipRect(
            child: AnimatedSwitcher(
              // iOS parity: .spring(response: 0.5, dampingFraction: 0.85) —
              // real spring physics for both the incoming and outgoing slide.
              //
              // The OUTGOING child's animation runs 1→0 (AnimatedSwitcher
              // reverses it), and a spring curve is asymmetric in time: fast
              // start, long settled tail. Played backwards, the old text sat
              // at full opacity, centered, for most of the handoff while the
              // new text had already arrived — both banners painted on top of
              // each other. `.flipped` mirrors the curve so the reverse
              // traversal experiences the spring in FORWARD time, which is
              // exactly what SwiftUI does for an asymmetric removal.
              duration: avafliV2CarouselSpring.duration,
              switchInCurve: avafliV2CarouselSpring,
              switchOutCurve: avafliV2CarouselSpring.flipped,
              transitionBuilder: (child, animation) {
                final incoming =
                    child.key == ValueKey(_showToast ? 'toast' : 'come-back');
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: Offset(incoming ? 1 : -1, 0),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                );
              },
              child: _showToast
                  ? _toastContent(key: const ValueKey('toast'))
                  : _comeBackContent(key: const ValueKey('come-back')),
            ),
          ),
          // Celebratory sprinkles drifting over the reward line.
          const ClipRect(
            child: AvafliV2Confetti(count: 10, speed: 0.55),
          ),
        ],
      ),
    );
  }

  Color get accent => widget.accent;

  Widget _comeBackContent({required Key key}) {
    return Row(
      key: key,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        AvafliV2BrandIcon(
          AvafliV2BrandGlyphs.calendar,
          width: 26,
          height: 28,
          color: accent,
        ),
        const SizedBox(width: 14),
        // Flexible (like the toast's column) so large accessibility text
        // sizes wrap inside the bar instead of overflowing the Row.
        Flexible(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // "Come back tomorrow"/"Come back again" is BOLD, the rest
              // regular — per Joe's banner lockup.
              Text.rich(
                TextSpan(
                  children: widget.visitMode
                      ? [
                          TextSpan(
                            text: 'Come back again',
                            style: AvafliV2Font.inter(12,
                                weight: FontWeight.w700, height: 1.2),
                          ),
                          const TextSpan(text: ' to receive:'),
                        ]
                      : [
                          TextSpan(
                            text: 'Come back tomorrow',
                            style: AvafliV2Font.inter(12,
                                weight: FontWeight.w700, height: 1.2),
                          ),
                          const TextSpan(
                              text: ' to\nkeep your streak alive and receive:'),
                        ],
                ),
                textAlign: TextAlign.center,
                style: AvafliV2Font.inter(12, height: 1.2),
              ),
              const SizedBox(height: 1),
              Text(
                '${avafliV2FormatInt(widget.nextEntries)} ENTRIES',
                style: AvafliV2Font.inter(
                  16,
                  weight: FontWeight.w900,
                  color: accent,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _toastContent({required Key key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 38,
            height: 38,
            child: AvafliV2AnimatedCheckmark(lineWidth: 3.5),
          ),
          const SizedBox(width: 16),
          Flexible(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    widget.firstDay ? 'YOU’RE IN!' : 'YOU’RE ON A ROLL!',
                    maxLines: 1,
                    style: AvafliV2Font.inter(
                      20,
                      weight: FontWeight.w900,
                      color: accent,
                      letterSpacing: -0.6,
                      height: 1.1,
                    ),
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Your ${avafliV2FormatInt(widget.claimedEntries)} entries '
                    'have been added automatically.',
                    maxLines: 1,
                    style: AvafliV2Font.inter(
                      13,
                      weight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// CTA + legal
// ---------------------------------------------------------------------------

class AvafliV2PillButton extends StatelessWidget {
  final Color accent;
  final String title;
  final bool isLoading;
  final bool enabled;
  final VoidCallback onTap;

  /// 3.4.0: copy shown beside the spinner while [isLoading] ("CHECKING…").
  /// Null keeps the spinner-only busy state every pill had before.
  final String? loadingTitle;

  const AvafliV2PillButton({
    super.key,
    required this.accent,
    required this.title,
    this.isLoading = false,
    this.enabled = true,
    required this.onTap,
    this.loadingTitle,
  });

  /// True while the pill ignores taps — disabled or busy.
  bool get isInert => !enabled || isLoading;

  static TextStyle get _titleStyle => AvafliV2Font.inter(
        24,
        weight: FontWeight.w800,
        letterSpacing: -0.72,
      );

  @override
  Widget build(BuildContext context) {
    final style = _titleStyle;
    final busyTitle = loadingTitle;
    return Opacity(
      // 3.4.0: a busy pill is dimmed like a disabled one, so it reads as
      // "not tappable" and nobody taps VERIFY twice.
      opacity: isInert ? 0.5 : 1,
      child: GestureDetector(
        // 3.4.0: every pill taps with a light haptic, on the gesture.
        onTap: isInert ? null : AvafliHaptics.tapping(onTap),
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 60,
          width: double.infinity,
          decoration: BoxDecoration(
            color: accent,
            borderRadius: BorderRadius.circular(30),
          ),
          alignment: Alignment.center,
          child: isLoading
              ? (busyTitle == null
                  ? SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        color: style.color,
                        strokeWidth: 2.5,
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                color: style.color,
                                strokeWidth: 2.5,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(busyTitle, maxLines: 1, style: style),
                          ],
                        ),
                      ),
                    ))
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      title,
                      maxLines: 1,
                      style: style,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class AvafliV2LegalLinks extends StatelessWidget {
  final String? rulesUrl;
  final bool showPoweredBy;

  const AvafliV2LegalLinks({
    super.key,
    required this.rulesUrl,
    this.showPoweredBy = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 2.9.4: both links open the in-app legal webview
            // (avafli_v2_legal.dart) instead of launching externally.
            _link(
              'OFFICIAL RULES',
              () => avafliV2OpenOfficialRules(context, rulesUrl),
            ),
            const SizedBox(width: 8),
            Container(
              width: 4,
              height: 4,
              decoration: const BoxDecoration(
                color: AvafliV2Colors.textSecondary,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            // The real policy, not rulesUrl — see [avafliV2PrivacyPolicyUrl].
            _link('PRIVACY POLICY', () => avafliV2OpenPrivacyPolicy(context)),
          ],
        ),
        if (showPoweredBy) ...[
          const SizedBox(height: 3),
          Text(
            AvafliV2Strings.poweredBy,
            style: AvafliV2Font.inter(12, color: AvafliV2Colors.textTertiary),
          ),
        ],
      ],
    );
  }

  Widget _link(String title, VoidCallback onTap) {
    return GestureDetector(
      onTap: AvafliHaptics.tapping(onTap),
      behavior: HitTestBehavior.opaque,
      child: Text(
        title,
        style: AvafliV2Font.inter(12, color: AvafliV2Colors.textSecondary),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Counting total readout
// ---------------------------------------------------------------------------

/// The stats-strip total, ported from iOS `AvafliV2CountUpText`: counts up
/// smoothly (~0.7s ease-out) when the value changes and pops Joe's one-shot
/// confetti-burst GIF as it lands on the new total.
class AvafliV2CountUpText extends StatefulWidget {
  final int value;
  final Color accent;

  const AvafliV2CountUpText({
    super.key,
    required this.value,
    required this.accent,
  });

  @override
  State<AvafliV2CountUpText> createState() => _AvafliV2CountUpTextState();
}

class _AvafliV2CountUpTextState extends State<AvafliV2CountUpText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late int _from;
  bool _burst = false;

  @override
  void initState() {
    super.initState();
    _from = widget.value;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
      value: 1,
    )..addStatusListener((status) {
        if (status != AnimationStatus.completed) return;
        // The GIF's onFinished removes the burst overlay.
        setState(() => _burst = true);
      });
  }

  @override
  void didUpdateWidget(AvafliV2CountUpText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value == oldWidget.value) return;
    // Restart the ramp from whatever number is currently displayed.
    final eased = Curves.easeOutCubic.transform(_controller.value);
    _from = (_from + (oldWidget.value - _from) * eased).round();
    _burst = false;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final eased = Curves.easeOutCubic.transform(_controller.value);
            final shown = (_from + (widget.value - _from) * eased).round();
            return Text(
              avafliV2FormatInt(shown),
              style: AvafliV2Font.inter(
                15,
                weight: FontWeight.w900,
                color: widget.accent,
                letterSpacing: -0.3,
                height: 1.1,
              ),
            );
          },
        ),
        if (_burst)
          Positioned(
            width: 54,
            height: 44,
            child: IgnorePointer(
              child: AvafliV2GifView(
                AvafliV2Assets.confettiBurst,
                onFinished: () {
                  if (mounted) setState(() => _burst = false);
                },
              ),
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Shrink-to-fit text (iOS minimumScaleFactor parity)
// ---------------------------------------------------------------------------

/// Renders [text] at [style]'s font size, shrinking it (down to
/// [minScale] × the size) until it fits within [maxLines] at the available
/// width — SwiftUI's `.lineLimit(n).minimumScaleFactor(f)`. Only if even the
/// minimum scale overflows does it fall back to an ellipsis.
class AvafliV2ShrinkToFitText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final int maxLines;
  final double minScale;
  final TextAlign textAlign;

  const AvafliV2ShrinkToFitText(
    this.text, {
    super.key,
    required this.style,
    this.maxLines = 2,
    this.minScale = 0.55,
    this.textAlign = TextAlign.center,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final maxWidth = constraints.maxWidth.isFinite
          ? constraints.maxWidth
          : MediaQuery.of(context).size.width;
      final base = style.fontSize ?? 14;
      final textDirection = Directionality.of(context);
      final scaler = MediaQuery.textScalerOf(context);
      double size = base;
      final floor = base * minScale;
      // Step down in ~4% increments until the block fits its line budget.
      while (size > floor) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style.copyWith(fontSize: size)),
          maxLines: maxLines,
          textAlign: textAlign,
          textDirection: textDirection,
          textScaler: scaler,
        )..layout(maxWidth: maxWidth);
        if (!painter.didExceedMaxLines) break;
        size = (size * 0.96).clamp(floor, base);
        if (size == floor) break;
      }
      return Text(
        text,
        maxLines: maxLines,
        textAlign: textAlign,
        overflow: TextOverflow.ellipsis,
        style: style.copyWith(fontSize: size),
      );
    });
  }
}
