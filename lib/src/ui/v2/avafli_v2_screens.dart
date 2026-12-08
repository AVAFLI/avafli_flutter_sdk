// The V2 experience screens, matched to the Figma flows: new-user capture,
// return-user dashboard, celebration modal, and how-it-works. Publisher can
// customize ONLY: logo, prize image, primary color. Everything else is
// hardcoded to the design or derived from the prize.
//
// Mirrors the iOS SDK's AvafliV2Screens.swift.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../domain/giveaway.dart';
import 'avafli_haptics.dart';
import 'avafli_v2_components.dart';
import 'avafli_v2_legal.dart';
import 'avafli_v2_strings.dart';
import 'avafli_v2_svg_icon.dart';
import 'avafli_v2_theme.dart';
import 'avafli_v2_winner.dart';

/// Email shape check shared by the capture CTA gate and the inline error, so
/// the two can never disagree (an enabled CTA under a visible error, or vice
/// versa). Deliberately a SHAPE check only — the server revalidates.
bool avafliV2IsValidEmail(String raw) {
  final e = raw.trim();
  return e.length <= 254 && RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(e);
}

// ---------------------------------------------------------------------------
// Loading + empty states
// ---------------------------------------------------------------------------

/// Cold start (no cached giveaway/streak to paint from): a SKELETON of the
/// dashboard rather than a centered spinner.
///
/// The drawer auto-opens before its sequential network calls resolve
/// (registerDevice → getActiveGiveaway → claim). A bare spinner made that wait
/// read as "nothing is here yet"; blocking out the real layout — header, prize
/// card, streak tiles, come-back bar, pill — in the drawer's own gunmetal
/// reads as the content arriving, at identical latency. The warm path never
/// gets here at all: a cached giveaway + streak paints the real dashboard
/// immediately (see `_hydrateFromCache`).
class AvafliV2LoadingView extends StatefulWidget {
  const AvafliV2LoadingView({super.key});

  @override
  State<AvafliV2LoadingView> createState() => _AvafliV2LoadingViewState();
}

class _AvafliV2LoadingViewState extends State<AvafliV2LoadingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AvafliV2Colors.gunmetal,
      child: FadeTransition(
        // A single shared pulse keeps every block in phase, so it reads as one
        // surface breathing rather than a field of blinking rectangles.
        opacity: Tween<double>(begin: 0.45, end: 0.85).animate(
          CurvedAnimation(parent: _pulse, curve: Curves.easeInOut),
        ),
        // Never scrolls — the wrapper just lets the blocked-out layout run off
        // a short drawer instead of overflowing it.
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          child: Column(
            children: [
              const SizedBox(height: 15),
              const AvafliV2TabGrabber(),
              const SizedBox(height: 15),
              // Header: "?" circle • logo • "X" circle.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    _block(36, 36, radius: 18),
                    const Spacer(),
                    _block(140, 34),
                    const Spacer(),
                    _block(36, 36, radius: 18),
                  ],
                ),
              ),
              const SizedBox(height: 30),
              // Prize card.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: _block(double.infinity, 200, radius: 10),
              ),
              const SizedBox(height: 15),
              // Streak rail: three tiles.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _block(106, 134, radius: 10),
                    _block(106, 134, radius: 10),
                    _block(106, 134, radius: 10),
                  ],
                ),
              ),
              const SizedBox(height: 15),
              // Come-back bar.
              _block(double.infinity, 71, radius: 0),
              const SizedBox(height: 15),
              // CTA pill.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 30),
                child: _block(double.infinity, 54, radius: 27),
              ),
              // 3.3.11: the skeleton is content-sized like every screen now
              // (the scroll view shrink-wraps its column under the drawer's
              // cap), so it ends with the dashboard's own bottom spacing
              // instead of running off a fixed-height sheet.
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _block(double width, double height, {double radius = 6}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// 3.3.11: the centred status screens (nothing to show / region / session)
/// have little content. In a content-sized drawer they would collapse to a
/// strip, so they sit on a 300pt floor (web: `.wv2-center-state`
/// `min-height: 300px`) and centre within it; more content grows the drawer,
/// still under its cap. `heightFactor: 1` makes the Center shrink-wrap
/// vertically instead of filling the cap.
class AvafliV2CenterState extends StatelessWidget {
  /// The drawer floor for a status screen, in logical pixels.
  static const double minHeight = 300;

  final Widget child;

  const AvafliV2CenterState({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: minHeight),
      child: Center(
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 30),
          child: child,
        ),
      ),
    );
  }
}

/// Nothing to pitch (or opted out / errored) — quiet empty state.
class AvafliV2EmptyStateView extends StatelessWidget {
  final Color accent;
  final VoidCallback onClose;

  const AvafliV2EmptyStateView({
    super.key,
    required this.accent,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return AvafliV2CenterState(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Nothing to see here yet',
            style: AvafliV2Font.inter(20, weight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Text(
            'Check back soon for your next chance to win!',
            style: AvafliV2Font.inter(14, color: AvafliV2Colors.textTertiary),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: 220,
            child: AvafliV2PillButton(
              accent: accent,
              title: 'CLOSE',
              onTap: onClose,
            ),
          ),
        ],
      ),
    );
  }
}

/// Geo-blocked (`AvafliError.geographyNotAllowed`) — a DEDICATED state, not the
/// generic empty state: the person needs to know WHY there's nothing here
/// (US-only sweepstakes) and that it isn't an outage on our side.
class AvafliV2GeoBlockedView extends StatelessWidget {
  final Color accent;
  final VoidCallback onClose;

  const AvafliV2GeoBlockedView({
    super.key,
    required this.accent,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return AvafliV2CenterState(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AvafliV2Strings.geoBlockedHeadline,
              textAlign: TextAlign.center,
              style: AvafliV2Font.inter(20, weight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            Text(
              AvafliV2Strings.geoBlockedBody,
              textAlign: TextAlign.center,
              style: AvafliV2Font.inter(
                14,
                color: AvafliV2Colors.textTertiary,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: 220,
              child: AvafliV2PillButton(
                accent: accent,
                title: 'CLOSE',
                onTap: onClose,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Session expired — token refresh AND re-registration both failed. Unlike
/// every other error (which keeps the quiet empty state), this one is
/// actionable: RETRY re-registers the device and reloads.
class AvafliV2SessionExpiredView extends StatelessWidget {
  final Color accent;
  final VoidCallback onRetry;
  final VoidCallback onClose;

  const AvafliV2SessionExpiredView({
    super.key,
    required this.accent,
    required this.onRetry,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return AvafliV2CenterState(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AvafliV2Strings.sessionExpired,
              textAlign: TextAlign.center,
              style:
                  AvafliV2Font.inter(16, weight: FontWeight.w600, height: 1.3),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: 220,
              child: AvafliV2PillButton(
                accent: accent,
                title: AvafliV2Strings.retry,
                onTap: onRetry,
              ),
            ),
            const SizedBox(height: 14),
            GestureDetector(
              onTap: AvafliHaptics.tapping(onClose),
              behavior: HitTestBehavior.opaque,
              child: Text(
                'CLOSE',
                style: AvafliV2Font.inter(
                  14,
                  weight: FontWeight.w700,
                  color: AvafliV2Colors.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Non-blocking dashboard notice (duplicate same-day entry, failed
/// auto-claim). Sits above the prize card in the info-card styling; an
/// optional TRY AGAIN affordance re-attempts the claim.
class AvafliV2DashboardNotice extends StatelessWidget {
  final Color accent;
  final String notice;
  final VoidCallback? onRetry;

  const AvafliV2DashboardNotice({
    super.key,
    required this.accent,
    required this.notice,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF), // white 8%
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(notice, style: AvafliV2Font.inter(13, height: 1.35)),
          if (onRetry != null) ...[
            const SizedBox(height: 8),
            Semantics(
              button: true,
              child: GestureDetector(
                onTap: onRetry,
                behavior: HitTestBehavior.opaque,
                child: Text(
                  AvafliV2Strings.tryAgain,
                  style: AvafliV2Font.inter(
                    13,
                    weight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// New-user capture ("VISIT. EARN. WIN.")
// ---------------------------------------------------------------------------

/// Capture-screen submit: the typed email plus BOTH checkbox states, which
/// the experience forwards verbatim to `submitEmail`.
typedef AvafliV2CaptureSubmit = void Function(
  String email, {
  required bool ageConfirmed,
  required bool marketingConsent,
});

/// SDK default for the marketing-consent line, used only when the server
/// sends no `copy.emailCapture.emailConsentText` (or flat
/// `copy.emailConsentText`).
///
/// In practice the server wins: it populates that field with a
/// publisher-named string ("I agree to receive marketing emails from
/// {PublisherName}"). This generic literal is the offline/no-config
/// fallback — the SDK never interpolates a publisher name itself.
const String avafliV2DefaultMarketingConsentText =
    'I agree to receive marketing emails from this app';

/// SDK default for the AGE-GATE line, used only when the server sends no
/// `ageGateText` AND no configured minimum age reaches this widget. The
/// canonical fallback is BUILT from the publisher's minimum age
/// ([AvafliSdkConfig.resolvedAgeGateText]); this literal is the last-resort
/// offline default (minimum age 18).
const String avafliV2DefaultAgeGateText =
    'I confirm I am 18 years of age or older';

class AvafliV2CaptureView extends StatefulWidget {
  final Color accent;
  final String? logoUrl;
  final String? rulesUrl;
  final Giveaway? giveaway;
  final bool isSubmitting;
  final AvafliV2CaptureSubmit onSubmit;
  final VoidCallback onInfo;
  final VoidCallback onClose;

  /// Server-supplied consent copy; null → [avafliV2DefaultMarketingConsentText].
  final String? marketingConsentText;

  /// Fully-resolved AGE-GATE label (server text, else a sentence built from
  /// the publisher's minimum age); null → [avafliV2DefaultAgeGateText]. Passed
  /// pre-resolved so this widget never hardcodes a minimum age.
  final String? ageGateText;

  /// Inline, retryable submit failure from the experience (e.g. the email
  /// POST died in transit). Rendered under the email field in the same error
  /// styling as validation; the user stays here and can try again.
  final String? submitError;

  const AvafliV2CaptureView({
    super.key,
    required this.accent,
    required this.logoUrl,
    required this.rulesUrl,
    required this.giveaway,
    required this.isSubmitting,
    required this.onSubmit,
    required this.onInfo,
    required this.onClose,
    this.marketingConsentText,
    this.ageGateText,
    this.prefilledEmail,
    this.submitError,
  });

  /// Partner-authenticated email (AvafliUser.email). Well-formed → rendered
  /// pre-filled and READ-ONLY; malformed or null → the editable field.
  final String? prefilledEmail;

  @override
  State<AvafliV2CaptureView> createState() => _AvafliV2CaptureViewState();
}

class _AvafliV2CaptureViewState extends State<AvafliV2CaptureView> {
  /// 3.3.10: points between the CLAIM MY N ENTRIES pill and the legal
  /// sentence. Matches the web SDK's capture stack (18px gap + 6px).
  static const double _legalGapAboveCta = 24;

  final TextEditingController _email = TextEditingController();
  final FocusNode _emailFocus = FocusNode();

  /// Errors appear only once the field has been "touched" — focus lost (or a
  /// submit attempted) while holding an invalid non-empty value. Typing a
  /// first, still-incomplete address never flashes red mid-keystroke.
  bool _emailTouched = false;

  /// Age gate requires an affirmative action — starts UNCHECKED and gates the
  /// CTA.
  bool _isAdult = false;

  /// Marketing consent — permission to send promotional email, and NOTHING
  /// else. Unchecked by default (consent must be an affirmative act; pre-ticked
  /// boxes are invalid under GDPR), and deliberately absent from [_canSubmit]:
  /// leaving it unticked must still let the user enter, and never affects
  /// winner contact.
  bool _marketingConsent = false;

  /// Tap recognizers for the Official Rules / Privacy Policy spans inside the
  /// legal sentence — the sentence IS the legal entry point here (the separate
  /// links row was removed from this screen; other screens keep theirs).
  /// Rules opens [AvafliV2CaptureView.rulesUrl]; the policy span opens the real
  /// policy at [avafliV2PrivacyPolicyUrl] — both in the in-app legal webview
  /// (2.9.4), no longer the external browser.
  late final TapGestureRecognizer _rulesTap;
  late final TapGestureRecognizer _privacyTap;

  /// Shape check only — the server revalidates. Its job is to pick pre-fill
  /// vs editable, so a partner bug degrades to the normal typed flow instead
  /// of locking a garbage value into a read-only field.
  String? get _lockedEmail {
    final e = widget.prefilledEmail?.trim().toLowerCase();
    if (e == null) return null;
    final ok =
        e.contains('@') && e.contains('.') && e.length >= 6 && e.length <= 254;
    return ok ? e : null;
  }

  int get _day1Entries {
    final ladder = widget.giveaway?.streakLadder;
    return (ladder != null && ladder.isNotEmpty) ? ladder.first : 10;
  }

  bool get _canSubmit =>
      _isAdult && (_lockedEmail != null || avafliV2IsValidEmail(_email.text));

  /// Validation error visible? Only for the editable field, only once
  /// touched, and only for a non-empty invalid value (an empty field dims
  /// the CTA but never scolds).
  bool get _showsEmailError =>
      _lockedEmail == null &&
      _emailTouched &&
      _email.text.trim().isNotEmpty &&
      !avafliV2IsValidEmail(_email.text);

  @override
  void initState() {
    super.initState();
    _rulesTap = TapGestureRecognizer()..onTap = _openRules;
    _privacyTap = TapGestureRecognizer()
      ..onTap = () => avafliV2OpenPrivacyPolicy(context);
    _email.addListener(() => setState(() {}));
    _emailFocus.addListener(() {
      if (!_emailFocus.hasFocus &&
          _email.text.trim().isNotEmpty &&
          !avafliV2IsValidEmail(_email.text)) {
        setState(() => _emailTouched = true);
      }
    });
  }

  @override
  void dispose() {
    _rulesTap.dispose();
    _privacyTap.dispose();
    _email.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  /// Opens the publisher's rules URL in the in-app legal webview, exactly as
  /// the AvafliV2LegalLinks rows on the other screens do.
  void _openRules() => avafliV2OpenOfficialRules(context, widget.rulesUrl);

  @override
  Widget build(BuildContext context) {
    // Natural dismissal (shared helper): tap on empty space or a drag on the
    // scrollable closes the keyboard; controls keep winning their taps.
    // 2.9: the accent-blue radial glow is gone — the capture screen sits on
    // the SAME flat dark surface as the streak dashboard drawer
    // (AvafliV2Colors.gunmetal), so Day 1 and Day 2+ read as one product.
    // 3.3.10: content-sized like the dashboard and How it works — Flexible
    // (not Expanded) + mainAxisSize.min, so the drawer is exactly header +
    // titles + prize strip + form + CTA + legal block on a tall phone, and
    // scrolls under the 90% cap on a short one. The legal block sits a fixed
    // gap under the CTA instead of being pushed to the bottom of a
    // fixed-height sheet (the old LayoutBuilder + IntrinsicHeight + Spacer
    // left a void between the two). Mirrors web SDK 3.3.10.
    return AvafliV2KeyboardDismiss(
        child: ColoredBox(
      color: AvafliV2Colors.gunmetal,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              // Keyboard-aware: inside the experience's resizing Scaffold this
              // resolves to 0 (the Scaffold already shrank the drawer's cap by
              // the keyboard, and AvafliV2EnsureVisible scrolls the focused
              // field clear); it guards hosts/tests without that chrome so the
              // email field and CTA always scroll clear of the keyboard.
              padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: Column(
                children: [
                  const SizedBox(height: 18),
                  AvafliV2Header(
                    logoUrl: widget.logoUrl,
                    onInfo: widget.onInfo,
                    onClose: widget.onClose,
                  ),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: Column(
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          // "EARN." carries the publisher's PRIMARY brand
                          // color (the same branding primary the CTAs
                          // use); VISIT. / WIN. stay white.
                          child: Text.rich(
                            TextSpan(
                              children: [
                                const TextSpan(text: 'VISIT. '),
                                TextSpan(
                                  text: 'EARN.',
                                  style: TextStyle(color: widget.accent),
                                ),
                                const TextSpan(text: ' WIN.'),
                              ],
                            ),
                            maxLines: 1,
                            style: AvafliV2Font.inter(
                              40,
                              weight: FontWeight.w900,
                              letterSpacing: -1.2,
                              height: 1.05,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'VISIT DAILY.  EARN ENTRIES.  WIN BIG!',
                          style:
                              AvafliV2Font.inter(15, weight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  _prizeStrip(),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: Column(
                      children: [
                        // Focusing the email field scrolls it (and the CTA
                        // below) clear of the software keyboard.
                        AvafliV2EnsureVisible(
                          focusNode: _emailFocus,
                          child: _emailField(),
                        ),
                        if (_showsEmailError || widget.submitError != null) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: Text(
                                // Validation wins: a malformed address must be
                                // fixed before a transport retry means anything.
                                _showsEmailError
                                    ? AvafliV2Strings.invalidEmail
                                    : widget.submitError!,
                                style: AvafliV2Font.inter(
                                  13,
                                  color: AvafliV2Colors.errorRed,
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        _ageCheckbox(),
                        const SizedBox(height: 10),
                        _marketingConsentCheckbox(),
                        const SizedBox(height: 14),
                        AvafliV2PillButton(
                          accent: widget.accent,
                          title: 'CLAIM MY $_day1Entries ENTRIES',
                          isLoading: widget.isSubmitting,
                          enabled: _canSubmit,
                          onTap: () => widget.onSubmit(
                            _lockedEmail ?? _email.text.trim(),
                            ageConfirmed: _isAdult,
                            marketingConsent: _marketingConsent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 3.3.10: a fixed gap under the CTA (the web stack's 18px
                  // gap + 6px), no Spacer — the drawer ends where the legal
                  // block does.
                  const SizedBox(height: _legalGapAboveCta),
                  // The single legal instance on this screen: the sentence itself
                  // carries the tappable, underlined Official Rules / Privacy
                  // Policy spans (the separate links row lives on other screens
                  // only).
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 30),
                    child: Text.rich(
                      TextSpan(
                        style: AvafliV2Font.inter(
                          12,
                          color: AvafliV2Colors.textTertiary,
                        ),
                        children: [
                          const TextSpan(
                            text: 'Your email lets us contact you if you win. '
                                'By entering you agree to the ',
                          ),
                          TextSpan(
                            text: 'Official Rules',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              decoration: TextDecoration.underline,
                              decorationColor: AvafliV2Colors.textTertiary,
                            ),
                            recognizer: _rulesTap,
                          ),
                          const TextSpan(text: ' & '),
                          TextSpan(
                            text: 'Privacy Policy',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              decoration: TextDecoration.underline,
                              decorationColor: AvafliV2Colors.textTertiary,
                            ),
                            recognizer: _privacyTap,
                          ),
                        ],
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    AvafliV2Strings.poweredBy,
                    style: AvafliV2Font.inter(12,
                        color: AvafliV2Colors.textTertiary),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    ));
  }

  /// PRIZE-derived white strip (Day-1 examples):
  /// cash → "$1,000.00 CASH PRIZE"; other → "Win a $500 Amazon Gift Card"
  /// + value line only when the description lacks the $amount.
  Widget _prizeStrip() {
    final description = widget.giveaway?.prizeDescription ?? '';
    final value = (widget.giveaway?.prizeValue ?? 0).toInt();
    final isCash = avafliV2IsCashPrize(description);

    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isCash)
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '\$${avafliV2FormatInt(value)}.00 CASH PRIZE',
                maxLines: 1,
                style: AvafliV2Font.inter(
                  24,
                  weight: FontWeight.w900,
                  color: AvafliV2Colors.gunmetal,
                  letterSpacing: -0.7,
                  height: 1.1,
                ),
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  avafliV2WinText(description),
                  maxLines: 1,
                  style: AvafliV2Font.inter(
                    23,
                    weight: FontWeight.w900,
                    color: AvafliV2Colors.gunmetal,
                    letterSpacing: -0.7,
                    height: 1.1,
                  ),
                ),
              ),
            ),
            if (avafliV2ShowsValueLine(description, value))
              Text(
                '\$${avafliV2FormatInt(value)}.00 Value!',
                style: AvafliV2Font.inter(16, color: AvafliV2Colors.gunmetal),
              ),
          ],
          // Shared giveaway only — the sponsor-of-record line (3.3.0).
          if (widget.giveaway?.sponsorDisclosure != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: AvafliV2SponsorDisclosure(
                widget.giveaway!.sponsorDisclosure,
                onLight: true,
                gap: 3,
              ),
            ),
        ],
      ),
    );
  }

  Widget _emailField() {
    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xBFFFFFFF), width: 2),
      ),
      child: Row(
        children: [
          AvafliV2BrandIcon(
            AvafliV2BrandGlyphs.mail,
            width: 22,
            height: 18,
            color: AvafliV2Colors.gunmetal.withValues(alpha: 0.6),
          ),
          const SizedBox(width: 10),
          if (_lockedEmail != null) ...[
            // Read-only but VISIBLE: the user must see exactly which address
            // they are consenting for. Text, not a disabled field, so no
            // keyboard affordance appears.
            Expanded(
              child: Text(
                _lockedEmail!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AvafliV2Font.inter(16, color: AvafliV2Colors.gunmetal),
              ),
            ),
            Semantics(
              label: 'Email provided by this app',
              child: Icon(
                Icons.lock,
                size: 13,
                color: AvafliV2Colors.gunmetal.withValues(alpha: 0.45),
              ),
            ),
          ] else
            Expanded(
              child: TextField(
                controller: _email,
                focusNode: _emailFocus,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                enableSuggestions: false,
                // A keyboard "done" is a submit attempt — the error may show
                // even though the dimmed CTA swallowed the tap.
                onSubmitted: (_) => setState(() => _emailTouched = true),
                style: AvafliV2Font.inter(16, color: AvafliV2Colors.gunmetal),
                cursorColor: AvafliV2Colors.gunmetal,
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: 'Enter your email address',
                  hintStyle: AvafliV2Font.inter(
                    16,
                    color: AvafliV2Colors.gunmetal.withValues(alpha: 0.5),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _ageCheckbox() => _checkbox(
        checked: _isAdult,
        label: widget.ageGateText?.isNotEmpty == true
            ? widget.ageGateText!
            : avafliV2DefaultAgeGateText,
        onTap: () => setState(() => _isAdult = !_isAdult),
      );

  /// MARKETING consent (unchecked by default), sitting directly under the age
  /// gate and styled identically to it (see [_checkbox]).
  Widget _marketingConsentCheckbox() => _checkbox(
        checked: _marketingConsent,
        label: widget.marketingConsentText?.isNotEmpty == true
            ? widget.marketingConsentText!
            : avafliV2DefaultMarketingConsentText,
        onTap: () => setState(() => _marketingConsent = !_marketingConsent),
      );

  /// One checkbox row — box size, glyph treatment, spacing, color, text style
  /// and tap target are defined ONCE here so both rows are pixel-identical.
  ///
  /// 2.9.3: both boxes are tinted the publisher's PRIMARY brand color —
  /// checked is a primary fill with a contrasting check (white on dark
  /// brands, gunmetal on light ones), unchecked is a primary-tinted border.
  Widget _checkbox({
    required bool checked,
    required String label,
    required VoidCallback onTap,
  }) {
    final accent = widget.accent;
    // iOS parity (AvafliV2Accent.contrastingMark): relative-luminance cut at
    // 0.6 — white check on dark brands, gunmetal on light ones.
    final checkColor = accent.computeLuminance() > 0.6
        ? AvafliV2Colors.gunmetal
        : Colors.white;
    return GestureDetector(
      // 3.4.0: a selection click as the box flips.
      onTap: AvafliHaptics.tapping(onTap, AvafliHapticKind.select),
      behavior: HitTestBehavior.opaque,
      // Full-width, start-aligned rows (iOS/Android/web parity): a shrink-
      // wrapped centered row put the short age-gate line in the middle of the
      // screen while the wrapping marketing line hugged the left edge, so the
      // two boxes never lined up.
      child: Row(
        mainAxisAlignment: MainAxisAlignment.start,
        mainAxisSize: MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // iOS metrics: 20×20 box, r4, 1.5 stroke (accent 80% unchecked),
          // 12pt bold check.
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: checked ? accent : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: checked ? accent : accent.withValues(alpha: 0.8),
                width: 1.5,
              ),
            ),
            child:
                checked ? Icon(Icons.check, size: 12, color: checkColor) : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(label, style: AvafliV2Font.inter(14)),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Return-user dashboard (Day 2+ drawer)
// ---------------------------------------------------------------------------

class AvafliV2DashboardView extends StatelessWidget {
  final Color accent;
  final String? logoUrl;
  final String? rulesUrl;
  final Giveaway? giveaway;
  final int streakDay;
  final int totalEntries;
  final int entriesToday;
  final List<int> ladder;
  final bool claimedToday;
  final VoidCallback onInfo;
  final VoidCallback onClose;
  final VoidCallback? onWinnerTap;

  /// Server flag (`sdkConfig.experience.winnerBannerEnabled`): the winner
  /// banner + its winner-feed modal render ONLY when this is true. Defaults
  /// to false — hidden unless the server explicitly enables it (Aug 31 GTM
  /// decision; keeps GOT IT above the fold on small screens).
  final bool showWinnerBanner;

  /// Reveal flow (Day 2+): the celebration is the dashboard's FIRST VISIBLE
  /// FRAME. The experience stages a PREDICTED grant before this view mounts,
  /// the UI renders one imperceptible pinned "before" frame, and the reveal
  /// (tile flip + confetti burst + count-up; the bar opens ON the toast)
  /// fires ~0.15s after mount — no claim tap, no modal.
  final int? pendingClaimEntries;
  final bool revealed;

  /// Non-blocking notice above the prize card (duplicate same-day entry,
  /// failed auto-claim); [onNoticeRetry] adds a TRY AGAIN affordance.
  final String? notice;
  final VoidCallback? onNoticeRetry;

  /// Soft email-verification: while true (and [onVerifyTap] is wired) a small,
  /// persistent "Verify your email" chip sits near the top of the dashboard.
  /// It NEVER blocks play — tapping it opens the dismissible code screen.
  final bool unverified;
  final VoidCallback? onVerifyTap;

  const AvafliV2DashboardView({
    super.key,
    required this.accent,
    required this.logoUrl,
    required this.rulesUrl,
    required this.giveaway,
    required this.streakDay,
    required this.totalEntries,
    required this.entriesToday,
    required this.ladder,
    required this.claimedToday,
    required this.onInfo,
    required this.onClose,
    this.onWinnerTap,
    this.showWinnerBanner = false,
    this.pendingClaimEntries,
    this.revealed = true,
    this.notice,
    this.onNoticeRetry,
    this.unverified = false,
    this.onVerifyTap,
  });

  bool get _visitMode => giveaway?.isVisitMode ?? false;

  // Pinned while today is unclaimed OR the reveal hasn't played — matching
  // the experience controller. Without the claimedToday clause the current
  // tile animates at claim-response time, ~1s BEFORE the count-up/toast beat.
  bool get _preReveal =>
      !revealed && (pendingClaimEntries != null || !claimedToday);

  int _ladderValue(int day) => AvafliV2Ladder.entries(
        day: day,
        ladder: ladder,
        milestones: giveaway?.milestones,
      );

  int get _nextEntries => _ladderValue(streakDay + 1);

  List<AvafliV2RailEntry> get _railEntries {
    final entries = <AvafliV2RailEntry>[];
    final maxDay = streakDay + 2 > 31 ? streakDay + 2 : 31;
    final milestoneDays = <int, int>{
      for (final m in giveaway?.milestones ?? const <MilestoneConfig>[])
        m.day: m.bonusEntries,
    };
    for (var day = 1; day <= maxDay; day++) {
      final state = day < streakDay
          ? AvafliV2TileState.completed
          : (day == streakDay
              ? (_preReveal
                  ? AvafliV2TileState.ready
                  : AvafliV2TileState.active)
              : AvafliV2TileState.locked);
      entries.add(AvafliV2RailEntry.day(
        id: 'day-$day',
        day: day,
        entries: _ladderValue(day),
        state: state,
      ));
      final bonus = milestoneDays[day];
      if (bonus != null) {
        final String label;
        switch (day) {
          case 7:
            label = '1 WEEK';
          case 14:
            label = '2 WEEK';
          case 21:
            label = '3 WEEK';
          case 29 || 30:
            label = '1 MONTH';
          default:
            label = 'DAY $day';
        }
        final footnote = day == streakDay
            ? 'STARTING TOMORROW'
            : 'STARTING AT ${_visitMode ? 'VISIT' : 'DAY'} ${day + 1}';
        entries.add(AvafliV2RailEntry.powerUp(
          id: 'power-$day',
          label: label,
          bonus: bonus,
          footnote: footnote,
        ));
      }
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AvafliV2Colors.gunmetal,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 15),
          const AvafliV2TabGrabber(),
          const SizedBox(height: 15),
          AvafliV2Header(logoUrl: logoUrl, onInfo: onInfo, onClose: onClose),
          const SizedBox(height: 15),
          // 3.3.5: Flexible (not Expanded) + mainAxisSize.min on the column:
          // the scroll region takes only what its content needs, so the
          // drawer is content-sized, and shrinks (scrolls) when the screen is
          // too short. The GOT IT footer below it is pinned, never scrolled.
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  // Soft email-verification nudge — a gentle pill directly
                  // under the header, above the streak content. Persistent
                  // while unverified; never covers or gates the dashboard.
                  if (unverified && onVerifyTap != null)
                    Padding(
                      padding: const EdgeInsets.only(
                          left: 22, right: 22, bottom: 15),
                      child: AvafliV2VerifyEmailChip(
                        accent: accent,
                        onTap: onVerifyTap!,
                      ),
                    ),
                  // Server-flag-gated (sdkConfig.experience.winnerBannerEnabled,
                  // default hidden): even with a latestWinner present the
                  // banner — and the winner-feed modal it opens — only shows
                  // when [showWinnerBanner] is true.
                  if (showWinnerBanner &&
                      giveaway?.latestWinner != null &&
                      onWinnerTap != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 15),
                      child: AvafliV2WinnerBanner(onTap: onWinnerTap!),
                    ),
                  if (notice != null)
                    Padding(
                      padding: const EdgeInsets.only(
                          left: 22, right: 22, bottom: 15),
                      child: AvafliV2DashboardNotice(
                        accent: accent,
                        notice: notice!,
                        onRetry: onNoticeRetry,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: AvafliV2PrizeCard(
                      accent: accent,
                      // Pre-reveal the streak label still reads yesterday's
                      // day; the auto-reveal advances it to today.
                      streakDay: _preReveal
                          ? (streakDay - 1 > 1 ? streakDay - 1 : 1)
                          : streakDay,
                      totalEntries: totalEntries,
                      prizeImageUrl: giveaway?.prizeImageUrl,
                      prizeValue: (giveaway?.prizeValue ?? 0).toInt(),
                      prizeDescription: giveaway?.prizeDescription ?? '',
                      visitMode: _visitMode,
                      sponsorDisclosure: giveaway?.sponsorDisclosure,
                      // 3.3.9: art flagged as carrying its own prize text
                      // drops the headline band — never when the sponsor-of-
                      // record line has to show (it rides in that band).
                      hideHeadline: (giveaway?.hidePrizeHeadline ?? false) &&
                          (giveaway?.prizeImageUrl ?? '').isNotEmpty &&
                          giveaway?.sponsorDisclosure == null,
                    ),
                  ),
                  const SizedBox(height: 15),
                  AvafliV2StreakRail(
                    accent: accent,
                    entries: _railEntries,
                    activeID: 'day-$streakDay',
                    visitMode: _visitMode,
                  ),
                  const SizedBox(height: 15),
                  AvafliV2ComeBackBar(
                    accent: accent,
                    nextEntries: _nextEntries,
                    visitMode: _visitMode,
                    // Celebration open: the bar's FIRST visible frame is
                    // the toast — "YOU'RE IN!" on Day 1, "YOU'RE ON A
                    // ROLL!" on Day 2+ — which holds a beat and slides once
                    // to the resting pitch. Non-celebration opens rest on
                    // the pitch with no toast.
                    celebrating: pendingClaimEntries != null,
                    firstDay: streakDay <= 1,
                    claimedEntries: pendingClaimEntries ?? entriesToday,
                  ),
                ],
              ),
            ),
          ),
          // Pinned footer (3.3.5): outside the scroll region.
          const SizedBox(height: 15),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 30),
            // Always GOT IT (Slice prototype) — the celebration plays on its
            // own; the pill only ever closes.
            child: AvafliV2PillButton(
              accent: accent,
              title: 'GOT IT',
              onTap: onClose,
            ),
          ),
          const SizedBox(height: 6),
          AvafliV2LegalLinks(rulesUrl: rulesUrl),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// How it works
// ---------------------------------------------------------------------------

class AvafliV2HowItWorksView extends StatelessWidget {
  final Color accent;
  final String? logoUrl;
  final int day1Entries;
  final bool visitMode;
  final VoidCallback onDone;
  final VoidCallback onClose;

  const AvafliV2HowItWorksView({
    super.key,
    required this.accent,
    required this.logoUrl,
    required this.day1Entries,
    this.visitMode = false,
    required this.onDone,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    // 3.3.9: gunmetal like every other screen (panel is the near-black for
    // inner cards), and content-sized like the dashboard — Flexible (not
    // Expanded) + mainAxisSize.min, so the drawer is exactly header + strip +
    // items + tagline + CTA + bottom spacing on a tall phone and scrolls
    // under the 90% cap on a short one.
    return ColoredBox(
      color: AvafliV2Colors.gunmetal,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 18),
          // The back ARROW replaces the "?" in the header.
          AvafliV2Header(
            logoUrl: logoUrl,
            showsBack: true,
            onBack: onDone,
            onInfo: _noop,
            onClose: onClose,
          ),
          const SizedBox(height: 12),
          Container(
            height: 39,
            width: double.infinity,
            color: const Color(0x80FFFFFF),
            alignment: Alignment.center,
            child: Text(
              'HOW IT WORKS',
              style: AvafliV2Font.inter(
                26,
                weight: FontWeight.w900,
                color: AvafliV2Colors.gunmetal,
                letterSpacing: -0.78,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 26),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _item(
                          '1',
                          'ENTER ONCE',
                          visitMode
                              ? 'Submit your email to receive $day1Entries '
                                  'entries instantly. Every visit after that '
                                  'earns you more.'
                              : 'Submit your email to receive $day1Entries '
                                  'entries instantly and start your streak.',
                        ),
                        const SizedBox(height: 14),
                        _item(
                          '2',
                          visitMode ? 'KEEP VISITING' : 'VISIT EVERY DAY',
                          visitMode
                              ? 'Simply open the app whenever you like. Your '
                                  'entries are added automatically—no forms or '
                                  'extra steps.'
                              : 'Simply open the app each day. Your entries '
                                  'are added automatically—no forms or extra '
                                  'steps.',
                        ),
                        const SizedBox(height: 14),
                        _item(
                          '3',
                          visitMode
                              ? 'KEEP COMING BACK'
                              : 'KEEP YOUR STREAK GROWING',
                          visitMode
                              ? 'Earn more entries with every visit. The more '
                                  'you come back, the bigger your rewards!'
                              : 'Earn more entries with every consecutive '
                                  'visit. The longer your streak, the bigger '
                                  'your daily rewards!',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 40),
                    child: Text(
                      visitMode
                          ? 'Every visit counts - your streak never resets.'
                          : 'Don’t miss a day - your streak resets if you do.',
                      textAlign: TextAlign.center,
                      style: AvafliV2Font.inter(
                        20,
                        weight: FontWeight.w700,
                        letterSpacing: -0.6,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: AvafliV2PillButton(
                      accent: accent,
                      title: visitMode
                          ? 'GOT IT - START EARNING'
                          : 'GOT IT - START MY STREAK',
                      onTap: onDone,
                    ),
                  ),
                  // 2.9.5: the muted "Privacy choices" entry is gone —
                  // the legal-links rows and the capture screen's inline
                  // Privacy Policy links keep the delete path findable
                  // (the delete section lives inside the privacy page,
                  // behind avafli://delete).
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static void _noop() {}

  Widget _item(String number, String title, String body) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$number.',
            style: AvafliV2Font.inter(18, weight: FontWeight.w900)),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: AvafliV2Font.inter(18, weight: FontWeight.w900)),
              const SizedBox(height: 2),
              Text(body, style: AvafliV2Font.inter(16, height: 1.25)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Verification code entry — shown when the typed email matches an EXISTING
/// account and the OTP gate is on. One numeric field, auto-submits at 6 digits.
///
/// 3.2.0: also the prize-claim email-ownership step, which adds the optional
/// pieces below (inline status/info, a retry beside a failed send, the resend
/// countdown, the contact line). Every one of them defaults to off, so the
/// adoption and soft-verification screens are unchanged.
class AvafliV2CodeEntryView extends StatefulWidget {
  const AvafliV2CodeEntryView({
    super.key,
    required this.accent,
    required this.logoUrl,
    required this.rulesUrl,
    required this.email,
    required this.isVerifying,
    required this.errorText,
    required this.onSubmit,
    required this.onResend,
    required this.onInfo,
    required this.onClose,
    this.title,
    this.subtitle,
    this.showsBack = false,
    this.onBack,
    this.onErrorRetry,
    this.infoText,
    this.statusText,
    this.resendAvailableAt,
    this.showsContactHelp = false,
    this.clearSignal = 0,
    this.isResendingCode = false,
  });

  final Color accent;
  final String? logoUrl;
  final String? rulesUrl;
  final String email;
  final bool isVerifying;
  final String? errorText;
  final void Function(String code) onSubmit;
  final VoidCallback onResend;
  final VoidCallback onInfo;
  final VoidCallback onClose;

  /// Header copy override. Null → the cross-device adoption default
  /// ('CHECK YOUR EMAIL'); the soft email-verification flow passes its own.
  final String? title;

  /// Subtitle override. Null → the adoption default (interpolates [email]);
  /// the soft email-verification flow passes address-free copy.
  final String? subtitle;

  /// When true the header shows a back arrow (in place of the "?") that returns
  /// to the dashboard — the soft-verification flow is dismissible and gates
  /// nothing. The adoption flow leaves this false (that flow is a gate).
  final bool showsBack;
  final VoidCallback? onBack;

  /// Non-null → a "Try again" action sits under [errorText] (a failed code
  /// send). The field stays usable either way.
  final VoidCallback? onErrorRetry;

  /// Inline information in the error slot's place, NOT styled as an error
  /// (e.g. "that code expired, so we sent you a new one").
  final String? infoText;

  /// Small inline status ("Sending your code…", "Code sent").
  final String? statusText;

  /// When "Send a new code" unlocks, on this device's clock. While it is in
  /// the future the action is disabled and shows a live countdown. Null →
  /// always enabled (the adoption / soft-verification behaviour).
  final DateTime? resendAvailableAt;

  /// Shows the "Can't get to this email? Contact info@avafli.com" line.
  final bool showsContactHelp;

  /// Bump to clear the field and keep it focused (a wrong or replaced code).
  final int clearSignal;

  /// 3.4.0: a resend is in flight — "Send a new code" is dimmed and
  /// disabled until it lands (it is also locked while [isVerifying]).
  final bool isResendingCode;

  @override
  State<AvafliV2CodeEntryView> createState() => _AvafliV2CodeEntryViewState();
}

/// 3.4.0: how long the "No code on the clipboard" note stays on the code
/// screen after a paste found nothing.
const Duration avafliV2CodeClipboardNoteHold = Duration(milliseconds: 2500);

/// The 6-digit code in a clipboard string, or null when there is none.
///
/// Pass 1: the first run of exactly six digits that is not part of a longer
/// number ("Your code is 123456." → 123456; a 10-digit phone number → null).
/// Pass 2: digit groups split by spaces or dashes are joined first, so the
/// "123 456" / "123-456" most mail clients copy lands as one code.
String? avafliExtractVerificationCode(String? text) {
  if (text == null || text.isEmpty) return null;
  final six = RegExp(r'(?<!\d)\d{6}(?!\d)');
  final direct = six.firstMatch(text);
  if (direct != null) return direct.group(0);
  final joined = text.replaceAll(RegExp(r'(?<=\d)[ \-]+(?=\d)'), '');
  return six.firstMatch(joined)?.group(0);
}

class _AvafliV2CodeEntryViewState extends State<AvafliV2CodeEntryView>
    with WidgetsBindingObserver {
  final TextEditingController _code = TextEditingController();
  final FocusNode _codeFocus = FocusNode();

  /// Time left before "Send a new code" unlocks; zero = unlocked.
  Duration _resendRemaining = Duration.zero;
  Timer? _resendTicker;

  /// 3.4.0: whether the clipboard holds text, so "Paste code" is offered.
  bool _clipboardHasText = false;

  /// 3.4.0: the "No code on the clipboard" note is showing.
  bool _clipboardNoteShowing = false;
  Timer? _clipboardNoteTimer;


  /// The last code auto-submitted from the field, so the sixth digit
  /// submits once and a re-render does not submit it again.
  String? _lastAutoSubmitted;

  static const Color _linkBlue = Color(0xFF7FB0FF);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startResendCountdown();
    unawaited(_refreshClipboardOffer());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the mail app with the code copied → offer the paste.
    if (state == AppLifecycleState.resumed) unawaited(_refreshClipboardOffer());
  }

  @override
  void didUpdateWidget(AvafliV2CodeEntryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resendAvailableAt != oldWidget.resendAvailableAt) {
      _startResendCountdown();
    }
    if (widget.clearSignal != oldWidget.clearSignal) {
      _clearField();
    }
    // 3.4.0: a check that ended in an error — wrong, expired, too many
    // tries — buzzes and clears the digits so the next attempt starts
    // fresh; the error copy stays until the next check.
    if (oldWidget.isVerifying &&
        !widget.isVerifying &&
        widget.errorText != null) {
      AvafliHaptics.perform(AvafliHapticKind.error);
      _clearField();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resendTicker?.cancel();
    _clipboardNoteTimer?.cancel();
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  void _clearField() {
    _code.clear();
    _lastAutoSubmitted = null;
    _codeFocus.requestFocus();
  }

  void _startResendCountdown() {
    _resendTicker?.cancel();
    _resendTicker = null;
    final remaining = widget.resendAvailableAt?.difference(DateTime.now());
    _resendRemaining =
        (remaining == null || remaining.isNegative) ? Duration.zero : remaining;
    if (_resendRemaining > Duration.zero) {
      _resendTicker =
          Timer.periodic(const Duration(seconds: 1), (_) => _tickResend());
    }
  }

  void _tickResend() {
    // One second off the last reading, or what the wall clock says is left —
    // whichever is shorter (the ticker does not run while the app is
    // suspended, so the clock catches the countdown up on return).
    var next = _resendRemaining - const Duration(seconds: 1);
    final wall = widget.resendAvailableAt?.difference(DateTime.now());
    if (wall != null && wall < next) next = wall;
    if (next <= Duration.zero) {
      next = Duration.zero;
      _resendTicker?.cancel();
      _resendTicker = null;
    }
    if (mounted) setState(() => _resendRemaining = next);
  }

  void _openContactEmail() {
    unawaited(() async {
      try {
        await launchUrl(
            Uri(scheme: 'mailto', path: AvafliV2Strings.supportEmail));
      } catch (_) {
        // No mail app — the address is on screen to copy by hand.
      }
    }());
  }

  // ── Submitting ──────────────────────────────────────────────────────────

  /// Hand a complete code to the controller, once per code.
  void _submit(String digits) {
    if (widget.isVerifying || digits.length != 6) return;
    _lastAutoSubmitted = digits;
    widget.onSubmit(digits);
  }

  void _onFieldChanged(String value) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 6) {
      // Typing again after a complete code (or a clear) re-arms the
      // auto-submit for the next complete one.
      _lastAutoSubmitted = null;
      return;
    }
    // Auto-submit on the sixth digit — once. A pasted "123 456" arrives
    // here as 123456 (digits-only formatter runs before the length limit).
    if (digits != _lastAutoSubmitted) _submit(digits);
  }

  void _onVerifyTap() {
    final digits = _code.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 6) _submit(digits);
  }

  // ── Clipboard (3.4.0) ───────────────────────────────────────────────────

  Future<void> _refreshClipboardOffer() async {
    bool has;
    try {
      has = await Clipboard.hasStrings();
    } catch (_) {
      has = false; // No clipboard here (or no permission) — no offer.
    }
    if (mounted && has != _clipboardHasText) {
      setState(() => _clipboardHasText = has);
    }
  }

  /// "Paste code": read the clipboard (user-initiated, so no iOS prompt
  /// beyond the system banner), pull the 6-digit code out of whatever is
  /// there and submit it. Nothing usable → a short inline note.
  Future<void> _pasteCode() async {
    if (widget.isVerifying) return;
    AvafliHaptics.perform(AvafliHapticKind.tap);
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      text = null;
    }
    if (!mounted) return;
    final code = avafliExtractVerificationCode(text);
    if (code == null) {
      _showClipboardNote();
      return;
    }
    _code.value = TextEditingValue(
      text: code,
      selection: TextSelection.collapsed(offset: code.length),
    );
    _codeFocus.requestFocus();
    _submit(code);
  }

  void _showClipboardNote() {
    _clipboardNoteTimer?.cancel();
    setState(() => _clipboardNoteShowing = true);
    _clipboardNoteTimer = Timer(avafliV2CodeClipboardNoteHold, () {
      _clipboardNoteTimer = null;
      if (mounted) setState(() => _clipboardNoteShowing = false);
    });
  }

  // ── Build ───────────────────────────────────────────────────────────────

  TextStyle get _linkStyle =>
      AvafliV2Font.inter(13, weight: FontWeight.w700, color: _linkBlue)
          .copyWith(
              decoration: TextDecoration.underline, decorationColor: _linkBlue);

  @override
  Widget build(BuildContext context) {
    final busy = widget.isVerifying;
    // "Send a new code" is locked by the cooldown, while a code is being
    // checked, and while a resend is already in flight.
    final resendLocked =
        _resendRemaining > Duration.zero || busy || widget.isResendingCode;
    // Natural dismissal (shared helper): tap-anywhere / drag-to-scroll close
    // the keyboard, so the code screen never traps it over VERIFY.
    return AvafliV2KeyboardDismiss(
        child: Container(
      // 2.9.3 (Ryan): the code-entry screen sits on the SAME flat gunmetal
      // drawer surface as capture and the dashboard — no glow, no
      // off-drawer charcoal — so adoption/verify reads as the same product.
      color: AvafliV2Colors.gunmetal,
      // 3.3.11: content-sized like every other screen — Flexible (not
      // Expanded) + mainAxisSize.min, so the drawer is exactly header + copy
      // + code box + VERIFY + "Send a new code" + legal block on a tall
      // phone and scrolls under the 90% cap on a short one. The legal block
      // sits a fixed gap under the last line instead of at the bottom of a
      // fixed-height sheet with a void above it. With the keyboard up the
      // resizing Scaffold shrinks the cap, the body scrolls and
      // AvafliV2EnsureVisible brings the code box clear. Mirrors web SDK
      // 3.3.11.
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AvafliV2Header(
              logoUrl: widget.logoUrl,
              showsBack: widget.showsBack,
              onBack: widget.onBack ?? widget.onInfo,
              onInfo: widget.onInfo,
              onClose: widget.onClose,
            ),
            Flexible(
              child: SingleChildScrollView(
                // Keyboard-aware bottom padding (0 inside the resizing
                // experience Scaffold; guards bare hosts/tests).
                padding: EdgeInsets.only(
                  left: 22,
                  right: 22,
                  top: 18,
                  bottom: 18 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Column(
                  children: [
                    Text(
                      widget.title ?? 'CHECK YOUR EMAIL',
                      textAlign: TextAlign.center,
                      style: AvafliV2Font.inter(28,
                          weight: FontWeight.w900, color: Colors.white),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      widget.subtitle ??
                          'This email is already part of an Avafli streak. Enter '
                              'the 6-digit code we sent to ${widget.email} to '
                              'pick it up on this device.',
                      textAlign: TextAlign.center,
                      style: AvafliV2Font.inter(14,
                          color: Colors.white.withValues(alpha: 0.75)),
                    ),
                    const SizedBox(height: 22),
                    AvafliV2EnsureVisible(
                      focusNode: _codeFocus,
                      child: Container(
                        height: 54,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        // 3.4.0: AutofillGroup + oneTimeCode + autofocus, so
                        // the keyboard — and its "From Mail: 123456" offer —
                        // is up the moment the screen is.
                        child: AutofillGroup(
                          child: TextField(
                            controller: _code,
                            focusNode: _codeFocus,
                            autofocus: true,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.done,
                            maxLength: 6,
                            inputFormatters: [
                              // Digits only, applied BEFORE the length limit,
                              // so a pasted "123 456" lands as the full code.
                              FilteringTextInputFormatter.digitsOnly,
                              // 3.4.0: while a code is being checked the
                              // field keeps focus and the keyboard but takes
                              // no edits (readOnly would drop the keyboard).
                              TextInputFormatter.withFunction(
                                  (old, next) => busy ? old : next),
                            ],
                            autofillHints: const [AutofillHints.oneTimeCode],
                            textAlign: TextAlign.center,
                            style: AvafliV2Font.inter(22,
                                weight: FontWeight.w700,
                                color: AvafliV2Colors.gunmetal),
                            decoration: InputDecoration(
                              isCollapsed: true,
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              counterText: '',
                              hintText: '••••••',
                              hintStyle: AvafliV2Font.inter(22,
                                  color: AvafliV2Colors.gunmetal
                                      .withValues(alpha: 0.4)),
                            ),
                            onChanged: _onFieldChanged,
                            onSubmitted: (_) => _onVerifyTap(),
                          ),
                        ),
                      ),
                    ),
                    // 3.4.0: the paste shortcut (clipboard has text) or,
                    // for a moment after a paste found nothing, the note.
                    if (_clipboardNoteShowing) ...[
                      const SizedBox(height: 10),
                      Text(
                        AvafliV2Strings.codeClipboardEmpty,
                        key: const ValueKey('code-clipboard-note'),
                        textAlign: TextAlign.center,
                        style: AvafliV2Font.inter(13,
                            color: Colors.white.withValues(alpha: 0.65)),
                      ),
                    ] else if (_clipboardHasText) ...[
                      const SizedBox(height: 10),
                      Opacity(
                        opacity: busy ? 0.45 : 1,
                        child: GestureDetector(
                          key: const ValueKey('code-paste'),
                          onTap: busy ? null : () => unawaited(_pasteCode()),
                          behavior: HitTestBehavior.opaque,
                          child: Text(AvafliV2Strings.codePaste,
                              style: _linkStyle),
                        ),
                      ),
                    ],
                    if (widget.errorText != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        widget.errorText!,
                        textAlign: TextAlign.center,
                        style: AvafliV2Font.inter(13,
                            color: AvafliV2Colors.errorRed),
                      ),
                      if (widget.onErrorRetry != null) ...[
                        const SizedBox(height: 6),
                        GestureDetector(
                          key: const ValueKey('code-error-retry'),
                          onTap: AvafliHaptics.tapping(widget.onErrorRetry),
                          behavior: HitTestBehavior.opaque,
                          child: Text(AvafliV2Strings.claimCodeRetry,
                              style: _linkStyle),
                        ),
                      ],
                    ],
                    if (widget.infoText != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        widget.infoText!,
                        textAlign: TextAlign.center,
                        style: AvafliV2Font.inter(13,
                            color: Colors.white.withValues(alpha: 0.75)),
                      ),
                    ],
                    if (widget.statusText != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        widget.statusText!,
                        textAlign: TextAlign.center,
                        style: AvafliV2Font.inter(13,
                            color: Colors.white.withValues(alpha: 0.65)),
                      ),
                    ],
                    const SizedBox(height: 16),
                    // 3.4.0: while checking the pill dims, shows a spinner
                    // beside "CHECKING…" and ignores taps.
                    AvafliV2PillButton(
                      accent: widget.accent,
                      title: 'VERIFY',
                      loadingTitle: AvafliV2Strings.codeChecking,
                      isLoading: busy,
                      enabled: !busy,
                      onTap: _onVerifyTap,
                    ),
                    const SizedBox(height: 12),
                    GestureDetector(
                      key: const ValueKey('code-resend'),
                      onTap: resendLocked
                          ? null
                          : AvafliHaptics.tapping(widget.onResend),
                      // Two-tone: the question reads as copy, the underlined
                      // action reads as a control.
                      child: Text.rich(TextSpan(children: [
                        TextSpan(
                          text: "Didn't get it? ",
                          style: AvafliV2Font.inter(14,
                              color: Colors.white.withValues(alpha: 0.65)),
                        ),
                        if (_resendRemaining > Duration.zero)
                          TextSpan(
                            text: AvafliV2Strings.claimCodeResendIn(Duration(
                                seconds:
                                    (_resendRemaining.inMilliseconds / 1000)
                                        .ceil())),
                            style: AvafliV2Font.inter(14,
                                weight: FontWeight.w700,
                                color: Colors.white.withValues(alpha: 0.45)),
                          )
                        else
                          TextSpan(
                            text: 'Send a new code',
                            // Dimmed while a check or a resend is in flight.
                            style: AvafliV2Font.inter(14,
                                    weight: FontWeight.w700,
                                    color: resendLocked
                                        ? _linkBlue.withValues(alpha: 0.45)
                                        : _linkBlue)
                                .copyWith(
                                    decoration: TextDecoration.underline,
                                    decorationColor: resendLocked
                                        ? _linkBlue.withValues(alpha: 0.45)
                                        : _linkBlue),
                          ),
                      ])),
                    ),
                    if (widget.showsContactHelp) ...[
                      const SizedBox(height: 12),
                      GestureDetector(
                        key: const ValueKey('code-contact-help'),
                        onTap: AvafliHaptics.tapping(_openContactEmail),
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(
                              text: AvafliV2Strings.claimCodeHelp,
                              style: AvafliV2Font.inter(14,
                                  color: Colors.white.withValues(alpha: 0.65)),
                            ),
                            TextSpan(
                              text: AvafliV2Strings.claimCodeHelpLink,
                              style: AvafliV2Font.inter(14,
                                      weight: FontWeight.w700, color: _linkBlue)
                                  .copyWith(
                                      decoration: TextDecoration.underline,
                                      decorationColor: _linkBlue),
                            ),
                          ]),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            // Same legal footer as the capture screen — one consent flow, one
            // footer. 3.3.11: it sits 18 (scroll padding) + 6 under the last
            // line, the same 24 the capture screen leaves under its CTA.
            const SizedBox(height: 6),
            AvafliV2LegalLinks(rulesUrl: widget.rulesUrl, showPoweredBy: true),
            const SizedBox(height: 24),
          ],
        ),
      ),
    ));
  }
}
