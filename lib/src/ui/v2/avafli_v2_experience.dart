// The V2 experience root: the bottom drawer presented over the host app
// (dim backdrop, gunmetal sheet flush to bottom/sides, top corners rounded 30,
// ~90% screen height, spring slide-up) plus the experience state machine.
//
// Mirrors the iOS SDK's AvafliV2ExperienceRoot (AvafliV2Screens.swift) and
// AvafliExperienceViewModel.swift:
//   loading → emailCapture | streak → howItWorks…
// Entries are granted automatically when the drawer opens (auto-claim).
// Day 1 AND Day 2+ celebrate IN PLACE (the Day-1 "You're in!" modal is
// gone): the dashboard mounts as the first-frame celebration — Day 1 stages
// the REAL grant from the awaited email-path claim, Day 2+ stages a
// PREDICTED grant from the pre-claim status response; the celebration (tile
// check + confetti + totals count-up + toast-first bar) fires on its own a
// beat after mount (Joe's Slice prototype); the pill reads GOT IT the whole
// time. Only the toast headline differs ("YOU'RE IN!" vs "YOU'RE ON A
// ROLL!"). "Already claimed" is silent (claimed dashboard) with a one-shot
// re-load to sync totals.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../domain/claim_verification.dart';
import '../../domain/daily_entry_grant.dart';
import '../../domain/giveaway.dart';
import '../../domain/sdk_config.dart';
import '../../domain/streak_engine.dart';
import '../../domain/streak_state.dart';
import '../../network/network_client.dart';
import '../../network/avafli_api.dart';
import '../../services/analytics/analytics_adapter.dart';
import '../../services/logger.dart';
import '../../storage/preferences_storage.dart';
import '../../storage/secure_storage.dart';
import '../../storage/storage.dart';
import '../../avafli.dart';
import '../../avafli_configuration.dart';
import '../../avafli_error.dart';
import 'avafli_haptics.dart';
import 'avafli_v2_claim.dart';
import 'avafli_v2_components.dart';
import 'avafli_v2_effects.dart';
import 'avafli_v2_legal.dart';
import 'avafli_v2_screens.dart';
import 'avafli_v2_strings.dart';
import 'avafli_v2_theme.dart';
import 'avafli_v2_winner.dart';

/// Experience state — mirrors iOS `AvafliExperienceViewModel.State` (the V2
/// subset; bonus/milestone states are parked for Phase 1).
enum _V2Phase {
  loading,
  noActiveGiveaway,
  emailCapture,
  codeEntry,

  /// Soft email-verification: the reused 6-digit code screen, opened from the
  /// dashboard's "Verify your email" chip. Unlike [codeEntry] (adoption) this
  /// is DISMISSIBLE — a back arrow returns to the dashboard; it gates nothing.
  emailVerify,
  streak,
  howItWorks,

  /// This person is the drawn winner and hasn't submitted their claim yet —
  /// the drawer shows the winner splash → claim form → confirmation flow
  /// instead of the dashboard. Takes precedence on open.
  winnerClaim,

  /// Geo-blocked (`AvafliError.geographyNotAllowed`) — dedicated US-only
  /// messaging instead of the generic empty state.
  geoBlocked,

  /// Token refresh AND re-registration failed — dedicated retryable state.
  sessionExpired,
  error,
}

/// Sub-screen of the winner claim flow (`_phase == winnerClaim`). 2.9: the
/// share step now comes AFTER submit — form → submit → share → confirmation.
/// 3.2.0: [verify] (the emailed six-digit code) sits between the splash and
/// the form while `prizeClaim.verification.required` is true.
enum _WinnerClaimStep { splash, verify, form, share, confirmation }

/// Tiny mount-settle delay before the Day 2+ celebration fires — just enough
/// for Flutter to render the staged "before" frame so every transition and
/// count has something to animate from. Visually imperceptible; the drawer's
/// slide-up covers it.
/// Mirrors iOS `AvafliExperienceViewModel.mountRevealDelay`.
const avafliV2MountRevealDelay = Duration(milliseconds: 150);

class AvafliV2Experience extends StatefulWidget {
  final AvafliConfiguration configuration;
  final NetworkClient networkClient;
  final SecureStorage secureStorage;
  final PreferencesStorage preferencesStorage;
  final StreakEngine streakEngine;
  final Giveaway? cachedGiveaway;
  final bool? cachedClaimedToday;
  final int? cachedStreakDay;
  final AvafliSdkConfig? sdkConfig;

  /// Adoption re-entry (2.9): true when the register response carried
  /// `adoptionPending: true` — an interrupted verification-gated adoption.
  /// Null-safe against current prod (absent → null → normal flow).
  final bool? adoptionPending;

  /// True when the SDK's latest register/status response carried a pending
  /// prize claim. The winner flow owns this open, so the drawer waits for
  /// its own status call instead of painting a cached dashboard first — a
  /// winner usually arrives with NO active giveaway (it ended before the
  /// draw), and the cache would be the ended one.
  final bool prizeClaimPending;

  const AvafliV2Experience({
    super.key,
    required this.configuration,
    required this.networkClient,
    required this.secureStorage,
    required this.preferencesStorage,
    required this.streakEngine,
    this.cachedGiveaway,
    this.cachedClaimedToday,
    this.cachedStreakDay,
    this.sdkConfig,
    this.adoptionPending,
    this.prizeClaimPending = false,
  });

  @override
  State<AvafliV2Experience> createState() => _AvafliV2ExperienceState();
}

class _AvafliV2ExperienceState extends State<AvafliV2Experience> {
  _V2Phase _phase = _V2Phase.loading;
  _V2Phase? _lastPrimaryPhase;

  Giveaway? _giveaway;
  StreakState? _streakState;
  List<int> _ladder = const [];
  int _entriesToday = 0;
  bool _claimedToday = false;

  bool? _backendClaimedToday;
  int? _backendStreakDay;
  int? _backendMonthlyCurrent;
  int? _backendWeeklyCurrent;
  int? _backendTotalEntries;

  DailyEntryGrant? _grant;

  bool _isClaiming = false;
  bool _isSubmittingEmail = false;

  /// Inline, retryable error on the capture screen for a failed email
  /// submit — the user stays on capture; the SDK never proceeds as if the
  /// submit worked ([AvafliV2Strings.emailSubmitFailed]).
  String? _emailSubmitError;

  /// Non-blocking dashboard notice (duplicate same-day entry / failed
  /// auto-claim) + its optional retry affordance and auto-clear timer.
  String? _dashboardNotice;
  VoidCallback? _dashboardNoticeRetry;
  Timer? _dashboardNoticeTimer;

  /// How long the transient "already entered today" notice stays up.
  static const _noticeAutoClear = Duration(seconds: 6);

  /// Verification-gated adoption: the email awaiting its 6-digit code, plus the
  /// consents from the ORIGINAL submit (resend must reuse them — fabricating
  /// values would overwrite the marketing choice the person actually made).
  /// In-memory only; the raw email is never persisted locally.
  String? _pendingVerificationEmail;
  bool _pendingAgeConfirmed = false;
  bool _pendingMarketingConsent = false;
  bool _isVerifyingCode = false;
  String? _codeError;

  /// Adoption re-entry (2.9): the current code screen was re-staged from an
  /// INTERRUPTED adoption (`adoptionPending: true` + `restageAdoption`).
  /// There is no locally-held email in this mode (the raw address was never
  /// persisted), so resends go through `restageAdoption` again instead of
  /// re-submitting the email.
  bool _isRestagedAdoption = false;

  /// Freshest `adoptionPending` signal from the status call (overrides the
  /// register-time value passed in via the widget).
  bool? _backendAdoptionPending;

  /// Soft email verification (distinct from the adoption gate above). The
  /// backend flags a brand-new, unconfirmed email with `emailVerified == false`
  /// on register/status and submitEmail; only an explicit false counts. While
  /// true the dashboard shows the persistent "Verify your email" chip. This
  /// NEVER blocks daily play, auto-claim, or the streak — it only affects
  /// prize-draw eligibility (enforced server-side).
  bool _unverified = false;
  bool _isVerifyingEmail = false;
  String? _emailVerifyError;

  /// 3.4.0: a soft-verification resend is in flight (locks "Send a new code").
  bool _isResendingEmailVerification = false;

  // ── V2 reveal flow (Day 2+) — mirrors iOS AvafliExperienceViewModel ──
  //
  // The dashboard's FIRST VISIBLE FRAME is the celebration (the CTO's final
  // spec): toast bar, streak flip, counting total, and tile confetti all
  // fire in one beat at mount. Because the claim round-trip lands AFTER the
  // dashboard mounts, the grant is PREDICTED client-side from the pre-claim
  // status (AvafliV2Ladder mirrors the backend's math exactly) and the real
  // response reconciles silently — identical numbers in the normal case.
  // The pill reads "GOT IT" the whole time — there is no claim tap.

  /// The grant staged for the celebration (null when nothing is pending).
  /// Predicted at load; replaced by the real grant when the claim lands.
  DailyEntryGrant? _pendingRevealGrant;

  /// Whether the in-place celebration has played.
  bool _claimRevealed = false;

  /// Total entries as of before today's claim, for the pre-reveal frame.
  int? _preClaimTotalEntries;

  void _revealClaim() {
    if (_pendingRevealGrant == null || _claimRevealed) return;
    // 3.4.0: the celebration lands in the hand too (medium → heavy).
    AvafliHaptics.perform(AvafliHapticKind.celebrate);
    setState(() => _claimRevealed = true);
  }

  /// Fires the celebration one imperceptible beat after the dashboard
  /// mounts, making the first visible frame the celebrating one. Idempotent
  /// — the guards here and in [_revealClaim] make double-fires harmless.
  void _armCelebrationReveal() {
    if (_pendingRevealGrant == null || _claimRevealed) return;
    unawaited(Future<void>.delayed(avafliV2MountRevealDelay, () {
      if (!mounted) return;
      _revealClaim();
    }));
  }

  /// One-shot guard for the "already claimed on another device" re-sync.
  bool _didResyncAfterAlreadyClaimed = false;

  // ── Winner prize claim (mirrors iOS AvafliExperienceViewModel) ──

  /// The pending prize-claim block driving the winner flow.
  PrizeClaimBlock? _prizeClaim;

  /// Which screen of the winner claim flow is showing.
  _WinnerClaimStep _winnerClaimStep = _WinnerClaimStep.splash;

  /// Spinner state for the claim form's SUBMIT pill.
  bool _isSubmittingClaim = false;

  /// Transport-level submit failure surfaced inline on the form ("Not the
  /// winner"/"Already submitted" instead fall back to the dashboard silently).
  String? _claimSubmitError;

  /// The submitted form, kept for the confirmation screen's winner card.
  AvafliPrizeClaimForm? _submittedClaimForm;

  /// Confirmation payload from the backend.
  String _claimNumber = '';
  String _claimSubmittedAt = '';

  /// Set after a "Not the winner"/"Already submitted" rejection so the next
  /// load skips the winner flow and lands on the normal dashboard.
  bool _suppressWinnerClaim = false;

  // ── Prize-claim email-ownership step (3.2.0) ──
  //
  // Everything below is in-memory screen state. The SERVER holds the step's
  // real state and hands it back in `prizeClaim.verification`, so closing
  // the drawer (or killing the app) leaves nothing to clean up and the next
  // open resumes from the fresh block.

  /// A `sendClaimVerificationCode` call is in flight / was a resend (so the
  /// failed send's "Try again" repeats the same request).
  bool _isSendingClaimCode = false;
  bool _claimCodeSendWasResend = false;

  /// Spinner state for the code screen's VERIFY pill.
  bool _isConfirmingClaimCode = false;

  /// The code screen's inline slots: error (+ whether it offers "Try
  /// again"), information that is not an error, and the small send status.
  String? _claimCodeError;
  bool _claimCodeErrorRetryable = false;
  String? _claimCodeInfo;
  String? _claimCodeStatus;

  /// When "Send a new code" unlocks, on this device's clock.
  DateTime? _claimResendAvailableAt;

  /// Bumped to clear the code field (wrong or replaced code).
  int _claimCodeClearSignal = 0;

  /// The claim form as the person left it when SUBMIT was answered with
  /// `claim_verification_required` — handed back to the form after the code.
  AvafliPrizeClaimForm? _preservedClaimForm;

  /// Holds the "Email verified ✓" confirmation before the form opens.
  Timer? _claimVerifiedTimer;
  static const _claimVerifiedHold = Duration(milliseconds: 900);

  bool _showWinnerModal = false;

  /// The delete-my-data confirmation (2.9.5): presented over the drawer
  /// AFTER the privacy webview pops on avafli://delete (iOS/web parity).
  bool _showsOptOutFlow = false;
  bool _drawerAppeared = false;
  bool _isDismissing = false;

  // -------------------------------------------------------------------------
  // Derived display values (mirror iOS view-model accessors)
  // -------------------------------------------------------------------------

  Color get _accent =>
      AvafliV2Accent(widget.sdkConfig?.branding?.primaryColor).color;

  String? get _logoUrl => widget.sdkConfig?.branding?.logoUrl;

  String? get _rulesUrl => _giveaway?.rulesUrl ?? widget.sdkConfig?.rulesUrl;

  bool get _visitMode => _giveaway?.isVisitMode ?? false;

  int get _displayStreakDay =>
      _backendStreakDay ?? _streakState?.currentDay ?? 1;

  /// The effective reward ladder (giveaway config, else engine defaults).
  List<int> get _displayLadder {
    final ladder = _giveaway?.streakLadder;
    if (ladder != null && ladder.isNotEmpty) return ladder;
    return List.generate(7, (i) => widget.streakEngine.baseEntries(i + 1));
  }

  /// Publisher analytics, routed through the SDK's offline buffering wrapper
  /// (events emitted while offline queue and flush with original timestamps).
  /// Falls back to the raw adapter when the facade isn't configured (e.g.
  /// widget tests that mount the experience directly).
  AnalyticsAdapter? get _analytics => Avafli.offlineWrapAnalytics(
      widget.configuration.options.analyticsAdapter);

  @override
  void initState() {
    super.initState();
    // A background offline-claim retry landed while the drawer is open —
    // reconcile through the existing _load() refresh path (no new UI).
    Avafli.onOfflineClaimRecovered = () {
      if (mounted && _phase == _V2Phase.streak) {
        unawaited(_load());
      }
    };
    _giveaway = widget.cachedGiveaway;
    _backendClaimedToday = widget.cachedClaimedToday;
    _backendStreakDay = widget.cachedStreakDay;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _drawerAppeared = true);
    });
    // Decode the confetti-burst GIF NOW so mounting it at the reveal beat
    // (dashboard mount) plays instantly from frame 0.
    AvafliV2GifAsset.prewarm(AvafliV2Assets.confettiBurst);
    // Same idea for the publisher's remote prize art: normally already warm
    // (the SDK warms it at registration/refresh), but a drawer opened before
    // that landed gets one more chance to have it decoded before the prize
    // card paints.
    AvafliV2ImageWarmer.prewarm(_giveaway?.prizeImageUrl);
    AvafliV2ImageWarmer.prewarm(widget.sdkConfig?.branding?.logoUrl);
    // Paint the dashboard from cache on the first frames — before any network
    // call resolves — then let [_load] reconcile silently.
    unawaited(_hydrateFromCache());
    _load();
  }

  @override
  void dispose() {
    Avafli.onOfflineClaimRecovered = null;
    _dashboardNoticeTimer?.cancel();
    _claimVerifiedTimer?.cancel();
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Dashboard notices (non-blocking)
  // -------------------------------------------------------------------------

  /// Shows a notice above the prize card. [autoClear] makes it transient;
  /// [onRetry] adds a TRY AGAIN affordance (mutually sensible, not both).
  void _showDashboardNotice(
    String message, {
    VoidCallback? onRetry,
    Duration? autoClear,
  }) {
    _dashboardNoticeTimer?.cancel();
    _dashboardNoticeTimer = null;
    if (!mounted) return;
    setState(() {
      _dashboardNotice = message;
      _dashboardNoticeRetry = onRetry;
    });
    if (autoClear != null) {
      _dashboardNoticeTimer = Timer(autoClear, () {
        _dashboardNoticeTimer = null;
        if (!mounted) return;
        setState(() {
          _dashboardNotice = null;
          _dashboardNoticeRetry = null;
        });
      });
    }
  }

  void _clearDashboardNotice() {
    _dashboardNoticeTimer?.cancel();
    _dashboardNoticeTimer = null;
    if (!mounted ||
        (_dashboardNotice == null && _dashboardNoticeRetry == null)) {
      _dashboardNotice = null;
      _dashboardNoticeRetry = null;
      return;
    }
    setState(() {
      _dashboardNotice = null;
      _dashboardNoticeRetry = null;
    });
  }

  /// TRY AGAIN on the failed-auto-claim notice.
  void _retryDailyClaim() {
    _clearDashboardNotice();
    unawaited(_claimDailyEntries());
  }

  // -------------------------------------------------------------------------
  // Cache-first render
  // -------------------------------------------------------------------------

  /// True once the dashboard has been painted from cached values, so the
  /// network reconcile knows it is updating a live dashboard rather than
  /// replacing a loading screen.
  bool _hydratedFromCache = false;

  /// Renders the dashboard IMMEDIATELY from cached state (giveaway config +
  /// persisted streak), skipping the loading phase entirely.
  ///
  /// The drawer used to sit on a spinner for as long as the sequential
  /// registerDevice → getActiveGiveaway → claim round-trips took (5s+ on a
  /// slow network) even when every value it needed was already on the device.
  /// Everything here is a LOCAL read, so this lands within a frame or two of
  /// mount; [_load] then reconciles the same way the celebration staging
  /// already does — silently, with no re-animation (the reveal flags are
  /// untouched, so a staged celebration still fires exactly once).
  ///
  /// Bails out (leaving the skeleton up) when anything is missing or when a
  /// fresh response has already resolved the phase — a first-ever open, an
  /// un-consented user who must see email capture first, or a cold cache all
  /// take the genuine loading path.
  Future<void> _hydrateFromCache() async {
    if (_phase != _V2Phase.loading) return;

    // A pending prize claim OWNS this open (it is routed first in [_load]):
    // the skeleton stays up until the status call lands on the winner splash.
    if (widget.prizeClaimPending) return;

    final storage = widget.preferencesStorage;
    final giveaway = widget.cachedGiveaway ?? await storage.getCachedGiveaway();

    // A parked cross-device link OWNS this open: the code screen is the FIRST
    // frame — never a cached dashboard that sits there for the network
    // round-trips and reads as "day 1" to a person who then closes the sheet
    // having seen no code prompt (while the code e-mail is already on its
    // way). _load() re-affirms the screen and handles the cooled-down resend.
    if ((_backendAdoptionPending ?? widget.adoptionPending) == true) {
      if (!mounted || _phase != _V2Phase.loading) return;
      setState(() {
        if (giveaway != null) _giveaway = giveaway;
        _isRestagedAdoption = true;
        _pendingVerificationEmail = null;
        _codeError = null;
        _phase = _V2Phase.codeEntry;
      });
      return;
    }
    if (giveaway == null) return;

    // Day 1 / unconsented users must land on email capture, never a dashboard.
    if (!await _hasEmailConsent) return;

    final stored = await storage.getStreakState();
    final day = widget.cachedStreakDay ?? stored?.currentDay;
    if (stored == null || day == null) return;

    // A network response beat us here — never stomp fresher truth.
    if (!mounted || _phase != _V2Phase.loading) return;

    final ladder = (giveaway.streakLadder.isNotEmpty)
        ? giveaway.streakLadder
        : List.generate(7, (i) => widget.streakEngine.baseEntries(i + 1));
    final dayIndex = (day - 1).clamp(0, ladder.length - 1);

    setState(() {
      _giveaway = giveaway;
      _streakState = stored.copyWith(currentDay: day);
      _ladder = ladder;
      _entriesToday = ladder[dayIndex];
      _claimedToday = widget.cachedClaimedToday ?? false;
      _hydratedFromCache = true;
      _phase = _V2Phase.streak;
    });
  }

  // -------------------------------------------------------------------------
  // State machine (port of AvafliExperienceViewModel)
  // -------------------------------------------------------------------------

  /// Whether the registration handshake produced a user_uid.
  Future<bool> get _hasRegistered async =>
      (await widget.secureStorage.getUserUuid()) != null;

  /// Whether the user has completed email capture (required before claiming).
  /// Gated on the non-PII "email submitted" flag — raw email is never stored.
  Future<bool> get _hasEmailConsent async {
    final submitted =
        await widget.preferencesStorage.getBool(StorageKeys.emailConfirmed) ??
            false;
    return submitted && await _hasRegistered;
  }

  Future<void> _load({bool claimBeforeDashboard = false}) async {
    final storage = widget.preferencesStorage;

    // Always fetch fresh claim status from the backend. The giveaway config
    // may already be cached, but claimedToday can change between opens.
    var backendClaimedToday = _backendClaimedToday;
    var backendStreakDay = _backendStreakDay;
    PrizeClaimBlock? pendingPrizeClaim;

    try {
      final response =
          await widget.networkClient.send(GetActiveGiveawayRequest());

      // RTD: an opted-out person never sees the experience content.
      if (response.optedOut == true) {
        Avafli.markOptedOut(until: response.optedOutUntil);
        _setPhase(_V2Phase.noActiveGiveaway);
        return;
      }

      // Winner prize claim: a PENDING block takes precedence over the
      // dashboard on open (routed below, once the caches are synced).
      // A "submitted" block is ignored — the normal dashboard shows.
      final claim = response.prizeClaim;
      if (claim != null && claim.isPending && !_suppressWinnerClaim) {
        pendingPrizeClaim = claim;
      }
      // Keeps the facade's "a claim is pending" flag (which lets a winner
      // re-open the drawer the same day) in step with the freshest answer.
      Avafli.syncPrizeClaimPending(pendingPrizeClaim != null);

      // Check if backend returned no active giveaway. (A pending prize claim
      // can outlive its giveaway — the winner flow still shows.)
      if (response.giveaway == null && pendingPrizeClaim == null) {
        _giveaway = null;
        await storage.remove(StorageKeys.cachedGiveaway);
        _setPhase(_V2Phase.noActiveGiveaway);
        return;
      }

      if (response.giveaway != null) {
        _giveaway = response.giveaway;
        await storage.cacheGiveaway(response.giveaway!);
        // Keep the prize art warm across prize changes mid-session.
        AvafliV2ImageWarmer.prewarm(response.giveaway!.prizeImageUrl);
      } else {
        // A winner with no active giveaway (it ended before the draw): the
        // winner flow runs on the prizeClaim block alone, and leaving it
        // closes the drawer — there is no dashboard to fall back to.
        _giveaway = null;
        await storage.remove(StorageKeys.cachedGiveaway);
      }
      backendClaimedToday = response.claimedToday;
      backendStreakDay = response.streakDay;
      _backendMonthlyCurrent = response.monthlyCurrent;
      _backendWeeklyCurrent = response.weeklyCurrent;
      _backendTotalEntries = response.totalEntries;

      // Soft email verification: ONLY an explicit false is "unverified".
      // Absent/null (verified, partner-passed, adoption-verified, no email)
      // clears the nudge.
      _unverified = response.emailVerified == false;

      // Adoption re-entry (2.9): remember the freshest pending-adoption
      // signal; the email gate below routes to the re-staged code screen.
      _backendAdoptionPending = response.adoptionPending;

      // Backend is the source of truth for email consent. If it confirms an
      // email on file, seed the local "submitted" flag so a user whose local
      // flag was lost (e.g. reinstall) isn't re-prompted for email.
      // ...unless a cross-device link is parked: the backend echoes the shell
      // user's consent, and seeding the flag from it let the next open bypass
      // the code screen into a cached dashboard (Sept 2026 field report).
      if (response.emailConsentStatus && response.adoptionPending != true) {
        await storage.setBool(StorageKeys.emailConfirmed, true);
      }
    } catch (e) {
      // Session expired: the network client already tried the refresh-token
      // path and it failed — a dedicated retryable state, because every
      // subsequent call (claim included) would bounce the same way.
      if (e is AvafliException && e.error == AvafliError.authenticationFailed) {
        Logger.instance.error('Session expired during load', e);
        _setPhase(_V2Phase.sessionExpired);
        return;
      }
      // Geo-blocked: the person needs to know WHY (US-only), not a generic
      // "check back soon".
      if (e is AvafliException && e.error == AvafliError.geographyNotAllowed) {
        Logger.instance.info('Load blocked by geography');
        _setPhase(_V2Phase.geoBlocked);
        return;
      }
      // Everything else — offline fallback: use cached giveaway. NOTE: the
      // backend's raw text (serverMessage) is for logs only, never the UI.
      _giveaway ??= await storage.getCachedGiveaway();
      Logger.instance.debug('Using cached giveaway (offline): $e');
    }

    _backendClaimedToday = backendClaimedToday;
    _backendStreakDay = backendStreakDay;

    // Winner prize claim takes precedence over auto-claim/dashboard on open —
    // but the daily auto-claim still fires silently in the background so the
    // winner's entries keep accruing. Routed BEFORE the email gate.
    if (pendingPrizeClaim != null) {
      final hasConsent = await _hasEmailConsent;
      if (!mounted) return;
      setState(() {
        _prizeClaim = pendingPrizeClaim;
        _winnerClaimStep = _WinnerClaimStep.splash;
        _claimSubmitError = null;
        _phase = _V2Phase.winnerClaim;
      });
      _analytics?.track(
        'avafli_winner_claim_shown',
        {'giveaway_id': pendingPrizeClaim.giveawayId},
      );
      if (backendClaimedToday != true && hasConsent && _giveaway != null) {
        _silentDailyClaim();
      }
      return;
    }

    if (_giveaway == null) {
      _setPhase(_V2Phase.noActiveGiveaway);
      return;
    }

    // Adoption re-entry (2.9, hardened Sept 2026): the person typed an
    // existing email last time but never entered the 6-digit code. Runs
    // BEFORE the email gate — an earlier open may have seeded the local
    // consent flag from the backend's echo for the shell user, and a parked
    // link must never be bypassed into a cached dashboard or a claim.
    if ((_backendAdoptionPending ?? widget.adoptionPending) == true) {
      await _restageAdoption();
      return;
    }

    // Email-capture gate: shown until the user completes the consent flow.
    if (!await _hasEmailConsent) {
      _setPhase(_V2Phase.emailCapture);
      return;
    }

    // Email path (Day 1): claim FIRST, while the capture view's spinner is
    // still up. On success the celebration is staged from the REAL response
    // (synchronous with the transition — no prediction needed) and the
    // caches already reflect the claim, so the predicted staging below is
    // naturally skipped. On failure this is a no-op and the normal predict →
    // auto-claim → reconcile path takes over.
    if (claimBeforeDashboard && backendClaimedToday == false) {
      await _claimAndStageBeforeDashboard();
      backendClaimedToday = _backendClaimedToday;
      backendStreakDay = _backendStreakDay;
    }

    // Auto-claim staging (Day 1 AND Day 2+): stage the PREDICTED grant
    // BEFORE the dashboard state is set, so the celebration is the
    // dashboard's first visible frame — the claim round-trip lands later and
    // reconciles silently. Day 1 celebrates in place exactly like Day 2+
    // (the "You're in!" modal is gone); only the toast headline differs.
    // Day 1 normally never reaches this — the email path claims first — but
    // an interrupted Day-1 open (killed between email submit and claim)
    // falls through here and still celebrates in place.
    if (backendClaimedToday == false &&
        backendStreakDay != null &&
        backendStreakDay >= 1 &&
        _backendTotalEntries != null) {
      final predicted = AvafliV2Ladder.entries(
        day: backendStreakDay,
        ladder: _displayLadder,
        milestones: _giveaway?.milestones,
      );
      _pendingRevealGrant = DailyEntryGrant(baseEntries: predicted);
      _claimRevealed = false;
      _preClaimTotalEntries = _backendTotalEntries;
    }

    await _computeStreakAndMoveToDashboard(
      backendClaimedToday: backendClaimedToday,
      backendStreakDay: backendStreakDay,
    );

    // Day 2+: the celebration IS the first visible frame — the reveal flips
    // one imperceptible beat after the dashboard mounts so every transition
    // has a "before" frame to animate from. (No-op without a staged grant.)
    _armCelebrationReveal();

    // V2 experience: entries are granted automatically when the drawer
    // opens — no tap required. Registered + consented + not-yet-claimed →
    // claim now, in the background of the already-playing celebration.
    // Failures are silent (the dashboard settles to the unclaimed state).
    if (_phase == _V2Phase.streak && !_claimedToday) {
      await _claimDailyEntries(auto: true);
    }
  }

  Future<void> _computeStreakAndMoveToDashboard({
    bool? backendClaimedToday,
    int? backendStreakDay,
  }) async {
    final storage = widget.preferencesStorage;
    final stored = await storage.getStreakState();
    final today = DateTime.now();
    final ladder = _displayLadder;
    final wasOnDashboard = _phase == _V2Phase.streak;

    // ── Backend is source of truth for claim status ──
    if (backendClaimedToday != null) {
      final day = backendStreakDay ?? stored?.currentDay ?? 1;
      final dayIndex = (day - 1).clamp(0, ladder.length - 1);
      final entriesToday = ladder[dayIndex];

      var displayState = stored ??
          StreakState(
            currentDay: day,
            lastClaimedDate: backendClaimedToday ? today : null,
            totalEntriesEarned: 0,
            weeklyCurrent: 1,
            monthlyCurrent: 1,
          );

      // Always sync with the backend — it is the source of truth. Seed the
      // running total from the backend so the Total-entries readout reflects
      // entries claimed on OTHER devices.
      displayState = displayState.copyWith(
        currentDay: day,
        monthlyCurrent: _backendMonthlyCurrent,
        weeklyCurrent: _backendWeeklyCurrent,
        totalEntriesEarned: _backendTotalEntries,
        lastClaimedDate:
            (backendClaimedToday && stored?.lastClaimedDate == null)
                ? today
                : null,
      );
      await storage.saveStreakState(displayState);

      if (!mounted) return;
      setState(() {
        _streakState = displayState;
        _ladder = ladder;
        _entriesToday = entriesToday;
        _claimedToday = backendClaimedToday;
        _phase = _V2Phase.streak;
      });
      _hapticDashboardReveal(wasOnDashboard);
      return;
    }

    // ── Offline fallback: use local StreakEngine ──
    final result = widget.streakEngine.nextState(stored, today);
    if (!mounted) return;
    if (result.isError) {
      if (result.error == AvafliError.ineligibleToday && stored != null) {
        final dayIndex = (stored.currentDay - 1).clamp(0, ladder.length - 1);
        setState(() {
          _streakState = stored;
          _ladder = ladder;
          _entriesToday = ladder[dayIndex];
          _claimedToday = true;
          _phase = _V2Phase.streak;
        });
        _hapticDashboardReveal(wasOnDashboard);
      } else if (!_hydratedFromCache) {
        _setPhase(_V2Phase.error);
      }
      // Already showing a cache-rendered dashboard: a local streak-engine
      // hiccup is not worth replacing it with an error screen.
      return;
    }
    final newState = result.value;
    final dayIndex = (newState.currentDay - 1).clamp(0, ladder.length - 1);
    setState(() {
      _streakState = newState;
      _ladder = ladder;
      _entriesToday = ladder[dayIndex];
      _claimedToday = false;
      _phase = _V2Phase.streak;
    });
    _hapticDashboardReveal(wasOnDashboard);
  }

  /// 3.4.0: a light tap as the streak dashboard first shows — unless a
  /// celebration is staged, which marks the moment itself in [_revealClaim].
  void _hapticDashboardReveal(bool wasOnDashboard) {
    if (wasOnDashboard || _pendingRevealGrant != null) return;
    AvafliHaptics.perform(AvafliHapticKind.tap);
  }

  // -------------------------------------------------------------------------
  // Email capture
  // -------------------------------------------------------------------------

  Future<void> _submitEmail(
    String email, {
    required bool ageConfirmed,
    required bool marketingConsent,
  }) async {
    if (email.isEmpty || _isSubmittingEmail) return;

    setState(() {
      _isSubmittingEmail = true;
      _emailSubmitError = null;
    });
    try {
      final response = await widget.networkClient.send(SubmitEmailRequest(
        email: email,
        ageConfirmed: ageConfirmed,
        marketingConsent: marketingConsent,
        publisherUserId: widget.configuration.user.id,
      ));
      // 3.4.0: the address was accepted (a code may still follow).
      AvafliHaptics.perform(AvafliHapticKind.success);

      // Cross-device streak unification: if this email already belonged to an
      // existing user under this publisher (another device/SDK), the backend
      // hands back that canonical user's credentials. Switch to them so the
      // person keeps ONE streak per publisher across devices.
      if (response.verificationRequired) {
        // The typed address matches an EXISTING account: the merge is parked
        // until the person proves the inbox is theirs.
        if (mounted) {
          setState(() {
            _pendingVerificationEmail = email;
            _pendingAgeConfirmed = ageConfirmed;
            _pendingMarketingConsent = marketingConsent;
            _isRestagedAdoption = false;
            _codeError = null;
            _isSubmittingEmail = false;
            _phase = _V2Phase.codeEntry;
          });
        }
        unawaited(_markAdoptionCodeSent());
        return;
      }

      if (response.adopted && response.token != null && response.uuid != null) {
        await widget.secureStorage.saveAuthToken(response.token!);
        if (response.refreshToken != null) {
          await widget.secureStorage.saveRefreshToken(response.refreshToken!);
        }
        await widget.secureStorage.saveUserUuid(response.uuid!);
        widget.networkClient.setAuthToken(response.token!);
        Logger.instance
            .info('Adopted existing account — streak unified across devices');
      }
      // NOTE: we deliberately do NOT persist the raw email locally
      // (PII-High) — the backend stores it encrypted. The non-PII "email
      // submitted" flag is persisted ONLY NOW, after the backend accepted
      // the submit. Persisting it up-front left a failed submit looking
      // complete forever: the capture gate never showed again while every
      // claim bounced off the backend consent gate.
      await widget.preferencesStorage.setBool(StorageKeys.emailConfirmed, true);

      // A user who just typed a BRAND-NEW email comes back unverified — flip
      // the nudge on now so the chip is there the instant the dashboard mounts
      // (the subsequent reload's status response will confirm it). Only an
      // explicit false counts; absent/null (e.g. a partner-passed address)
      // leaves the person verified.
      _unverified = response.emailVerified == false;

      // The backend now holds a confirmed email + consent for this user, but
      // Avafli's cached copy of that flag is only ever refreshed by
      // getActiveGiveaway. Mark it here too so nothing downstream (notably
      // the unregistered auto-open impression cap) keeps treating a
      // just-registered user as unregistered until the next refresh lands.
      Avafli.markEmailConsentGranted();
      Logger.instance.debug('Email submitted to backend');
    } catch (e) {
      Logger.instance.error('Email submit to backend failed', e);
      if (!mounted) return;
      if (e is AvafliException && e.error == AvafliError.geographyNotAllowed) {
        setState(() {
          _isSubmittingEmail = false;
          _phase = _V2Phase.geoBlocked;
        });
        return;
      }
      // Stay ON the capture screen with an inline, retryable error — never
      // proceed as if the submit worked, and never surface the backend's
      // raw text.
      AvafliHaptics.perform(AvafliHapticKind.error);
      setState(() {
        _isSubmittingEmail = false;
        _emailSubmitError = AvafliV2Strings.emailSubmitFailed;
      });
      return;
    } finally {
      if (mounted) setState(() => _isSubmittingEmail = false);
    }

    // Re-load so the (possibly switched) canonical user's authoritative
    // streak + claim status drive the UI. The Day-1 claim is awaited INSIDE
    // the load (capture spinner stays up) so the dashboard mounts already
    // celebrating — never an uncelebrated streak page.
    if (mounted) {
      _setPhase(_V2Phase.loading);
      await _load(claimBeforeDashboard: true);
    }
  }

  /// Email path (Day 1): awaited claim BEFORE the dashboard ever mounts. On
  /// success the celebration is staged from the REAL response, so the first
  /// dashboard frame counts 0 → N under the "YOU'RE IN!" toast. On failure
  /// this is a no-op — [_load] falls through to the predicted staging and
  /// the silent auto-claim retry, the same as any other open.
  Future<void> _claimAndStageBeforeDashboard() async {
    try {
      final response =
          await widget.networkClient.send(ClaimDailyEntriesRequest());

      var streakBonusEntries = 0;
      streakBonusEntries += response.weeklyBonusEntries ?? 0;
      streakBonusEntries += response.monthlyBonusEntries ?? 0;
      streakBonusEntries += response.milestone?.bonusEntries ?? 0;
      streakBonusEntries += response.monthlyMilestone?.bonusEntries ?? 0;
      final grant = DailyEntryGrant(
        baseEntries: response.entries,
        bonusEntries: streakBonusEntries,
      );

      _backendTotalEntries = response.totalEntries;
      _backendStreakDay = response.streakDay;
      _backendClaimedToday = true;
      _backendMonthlyCurrent = response.monthlyCurrent;
      _backendWeeklyCurrent = response.weeklyCurrent;

      _grant = grant;
      _pendingRevealGrant = grant;
      _preClaimTotalEntries = response.totalEntries - grant.total;
      _claimRevealed = false;

      Avafli.syncClaimedToday(true);
      await Avafli.persistClaimedToday(widget.preferencesStorage);

      _analytics?.track(
        'avafli_daily_entry_claimed',
        {'day': response.streakDay, 'entries': response.entries},
      );
      Avafli.clearOfflineClaimRetry();
    } catch (e) {
      Logger.instance.info(
          'Day-1 claim after email submit failed (dashboard will retry): $e');
      Avafli.enqueueOfflineClaimRetry(e);
    }
  }

  // -------------------------------------------------------------------------
  // Daily entries (auto-claim)
  // -------------------------------------------------------------------------

  Future<void> _claimDailyEntries({bool auto = false}) async {
    if (_phase != _V2Phase.streak || _isClaiming) return;
    final streak = _streakState;
    if (streak == null) return;
    _isClaiming = true;

    try {
      final response =
          await widget.networkClient.send(ClaimDailyEntriesRequest());

      // Bonus entries from all sources (milestones, weekly/monthly bonuses)
      // go into bonusEntries so the UI can show a proper breakdown.
      var streakBonusEntries = 0;
      streakBonusEntries += response.weeklyBonusEntries ?? 0;
      streakBonusEntries += response.monthlyBonusEntries ?? 0;
      streakBonusEntries += response.milestone?.bonusEntries ?? 0;
      streakBonusEntries += response.monthlyMilestone?.bonusEntries ?? 0;

      final grant = DailyEntryGrant(
        baseEntries: response.entries,
        bonusEntries: streakBonusEntries,
      );

      // Keep the display caches in sync so the post-celebration dashboard
      // shows the fresh totals (not the pre-claim snapshot).
      _backendTotalEntries = response.totalEntries;
      _backendStreakDay = response.streakDay;
      _backendClaimedToday = true;

      var updatedStreak = streak.copyWith(
        currentDay: response.streakDay,
        lastClaimedDate: DateTime.now(),
        totalEntriesEarned: response.totalEntries,
        monthlyCurrent: response.monthlyCurrent,
        weeklyCurrent: response.weeklyCurrent,
      );
      await widget.preferencesStorage.saveStreakState(updatedStreak);
      Avafli.syncClaimedToday(true);
      await Avafli.persistClaimedToday(widget.preferencesStorage);
      Avafli.clearOfflineClaimRetry();

      _analytics?.track(
        'avafli_daily_entry_claimed',
        {
          'day': response.streakDay,
          'entries': response.entries,
          if (response.weeklyBonusEntries != null)
            'weekly_bonus': response.weeklyBonusEntries,
          if (response.monthlyBonusEntries != null)
            'monthly_bonus': response.monthlyBonusEntries,
          if (response.milestone != null)
            'milestone_day': response.milestone!.day,
          if (response.milestone != null)
            'milestone_bonus': response.milestone!.bonusEntries,
        },
      );

      if (!mounted) return;
      // V2 auto-claim routing (Day 1 AND Day 2+, unified — the Day-1
      // celebration modal is gone): the celebration already played (or is
      // playing) at mount off the staged grant — reconcile the staged
      // numbers with the real response. In the normal case they're
      // identical, so nothing visibly changes; a mismatch silently corrects
      // the readouts. `_claimRevealed` is NOT reset — the celebration never
      // replays. Day 1 only differs in the toast headline ("YOU'RE IN!"
      // instead of "YOU'RE ON A ROLL!").
      _dashboardNoticeTimer?.cancel();
      _dashboardNoticeTimer = null;
      setState(() {
        _streakState = updatedStreak;
        _claimedToday = true;
        _grant = grant;
        _entriesToday = grant.baseEntries;
        _pendingRevealGrant = grant;
        _preClaimTotalEntries = response.totalEntries - grant.total;
        _phase = _V2Phase.streak;
        _isClaiming = false;
        // A retried claim just landed — retire any failure notice.
        _dashboardNotice = null;
        _dashboardNoticeRetry = null;
      });
      // Safety net: if no prediction was staged pre-mount (e.g. the status
      // fetch was offline), the mount found nothing pending — fire the
      // reveal now. No-op when the reveal already played.
      _armCelebrationReveal();
    } catch (e) {
      _isClaiming = false;

      // Session expired mid-claim (refresh already failed inside the network
      // client) — the dedicated retryable state, same as during load.
      if (e is AvafliException && e.error == AvafliError.authenticationFailed) {
        Logger.instance.error('Session expired during claim', e);
        _setPhase(_V2Phase.sessionExpired);
        return;
      }
      // Geo-blocked mid-claim — dedicated US-only messaging.
      if (e is AvafliException && e.error == AvafliError.geographyNotAllowed) {
        Logger.instance.info('Claim blocked by geography');
        _setPhase(_V2Phase.geoBlocked);
        return;
      }
      // 3.2.2: the backend has no email on file for this account — the local
      // "email submitted" flag was stale (the account was reset server-side).
      // Settling to an unclaimed Day-1 dashboard here left the person stuck
      // forever (every open: auto-claim → refused → Day 1). Drop the flag and
      // go to email capture; its Day-1 path claims right after the submit.
      if (e is AvafliException && e.error == AvafliError.emailRequired) {
        Logger.instance
            .info('Claim refused: no email on file — routing to email capture');
        await Avafli.markEmailConsentRevoked(widget.preferencesStorage);
        if (!mounted) return;
        setState(() {
          _pendingRevealGrant = null;
          _preClaimTotalEntries = null;
          _claimRevealed = false;
          _claimedToday = false;
          _phase = _V2Phase.emailCapture;
        });
        return;
      }

      final isAlreadyClaimed =
          (e is AvafliException && e.error == AvafliError.ineligibleToday) ||
              e.toString().contains('Already claimed');

      // "Already claimed" means the user already got their entries today —
      // another device beat us between the status fetch and the claim. For an
      // auto-claim this isn't news worth celebrating: show the dashboard in
      // its claimed state and re-load ONCE to pull the authoritative totals.
      // Local state DIDN'T know (we only claim when we believe today is
      // open), so tell the person why nothing new was granted — a transient
      // notice, not a modal.
      if (isAlreadyClaimed) {
        Logger.instance.info('Already claimed today — updating local state');
        // The entry exists server-side — a queued offline retry is moot.
        Avafli.clearOfflineClaimRetry();
        final updatedStreak = streak.copyWith(lastClaimedDate: DateTime.now());
        await widget.preferencesStorage.saveStreakState(updatedStreak);
        Avafli.syncClaimedToday(true);
        await Avafli.persistClaimedToday(widget.preferencesStorage);
        if (!mounted) return;
        setState(() {
          // Roll back the predicted celebration NUMBERS — the prediction was
          // built on a stale total. The reveal state itself stays (no
          // animation replay); the re-load silently corrects the total.
          _pendingRevealGrant = null;
          _preClaimTotalEntries = null;
          _streakState = updatedStreak;
          _claimedToday = true;
          _phase = _V2Phase.streak;
        });
        _showDashboardNotice(
          AvafliV2Strings.alreadyEnteredToday,
          autoClear: _noticeAutoClear,
        );
        // One-shot: never loop if status + claim keep disagreeing.
        if (!_didResyncAfterAlreadyClaimed) {
          _didResyncAfterAlreadyClaimed = true;
          unawaited(_load());
        }
        return;
      }

      // Transport-level auto-claim failure: the dashboard shows the HONEST
      // unclaimed state — never a fabricated local success — plus a
      // non-blocking notice with a retry affordance so the person isn't left
      // believing today's entry landed.
      //
      // Offline resilience: also queue a same-day automatic retry (app
      // resume / capped backoff) so a transient drop can't cost the streak
      // if the person closes the drawer without tapping TRY AGAIN. No-op
      // for backend rejections (classifier-guarded).
      Avafli.enqueueOfflineClaimRetry(e);
      Logger.instance.info('Auto-claim declined: $e');
      if (!mounted) return;
      setState(() {
        // Roll back the predicted celebration — nothing was granted. The
        // dashboard settles to the calm unclaimed state and the total
        // readout reverts silently (no animation replay).
        _pendingRevealGrant = null;
        _preClaimTotalEntries = null;
        _claimRevealed = false;
        _claimedToday = false;
        _phase = _V2Phase.streak;
      });
      // "Check your connection" + TRY AGAIN is only true for failures a retry
      // can fix: genuine transport drops and 5xx outages. A backend 4xx
      // rejection (giveaway ended/paused mid-session, upgrade-required,
      // opt-out) can never succeed on retry — settle silently and re-load
      // once so the drawer renders the truthful state. Matches iOS.
      final retryCanFix = e is! AvafliException ||
          e.transport ||
          e.error == AvafliError.networkError ||
          e.error == AvafliError.serverError;
      if (retryCanFix) {
        _showDashboardNotice(
          AvafliV2Strings.entryNotRecorded,
          onRetry: _retryDailyClaim,
        );
      } else if (!_didResyncAfterAlreadyClaimed) {
        _didResyncAfterAlreadyClaimed = true;
        unawaited(_load());
      }
    }
  }

  // -------------------------------------------------------------------------
  // Winner prize claim
  // -------------------------------------------------------------------------

  /// Prefill for the claim form (host-app-provided identity) — mirrors iOS
  /// `claimFormPrefill`.
  AvafliPrizeClaimForm get _claimFormPrefill => AvafliPrizeClaimForm(
        firstName: widget.configuration.user.firstName,
        lastName: widget.configuration.user.lastName,
        phone: widget.configuration.user.phone ?? '',
      );

  /// Fire-and-forget daily claim while the winner flow is on screen — the
  /// winner still accrues their streak entries, but nothing is revealed.
  void _silentDailyClaim() {
    unawaited(() async {
      try {
        final response =
            await widget.networkClient.send(ClaimDailyEntriesRequest());
        _backendClaimedToday = true;
        _backendStreakDay = response.streakDay;
        _backendTotalEntries = response.totalEntries;
        _claimedToday = true;
        Avafli.syncClaimedToday(true);
        await Avafli.persistClaimedToday(widget.preferencesStorage);
        Avafli.clearOfflineClaimRetry();
        Logger.instance.debug(
            'Silent daily claim during winner flow: +${response.entries}');
      } catch (e) {
        Logger.instance
            .debug('Silent daily claim declined during winner flow: $e');
        Avafli.enqueueOfflineClaimRetry(e);
      }
    }());
  }

  /// Splash CONTINUE → the claim form, by way of the emailed code while the
  /// inbox on file is unproven (`verification.required`). No block (older
  /// backend / flag off) or `required: false` → straight to the form.
  void _winnerClaimContinue() {
    if (_phase != _V2Phase.winnerClaim) return;
    if (_prizeClaim?.requiresVerification == true) {
      _openClaimCodeScreen();
      return;
    }
    _showClaimForm();
  }

  void _showClaimForm() {
    _claimVerifiedTimer?.cancel();
    _claimVerifiedTimer = null;
    setState(() {
      _claimCodeError = null;
      _claimCodeErrorRetryable = false;
      _claimCodeInfo = null;
      _claimCodeStatus = null;
      _winnerClaimStep = _WinnerClaimStep.form;
    });
  }

  // -------------------------------------------------------------------------
  // Prize-claim email-ownership step (code before the claim form)
  // -------------------------------------------------------------------------

  bool get _onClaimCodeScreen =>
      _phase == _V2Phase.winnerClaim &&
      _winnerClaimStep == _WinnerClaimStep.verify;

  /// The resend unlock moment for [verification], on this device's clock.
  DateTime? _claimResendDeadline(ClaimVerification? verification) {
    final now = DateTime.now();
    final wait = verification?.resendWait(now) ?? Duration.zero;
    return wait > Duration.zero ? now.add(wait) : null;
  }

  /// Screen FIRST — title, masked address, field and actions paint at once —
  /// then the idempotent send: the backend mails a code only when there is
  /// no live one, so this runs on every open.
  void _openClaimCodeScreen() {
    final claim = _prizeClaim;
    if (claim == null) return;
    setState(() {
      _claimCodeError = null;
      _claimCodeErrorRetryable = false;
      _claimCodeInfo = null;
      _claimCodeStatus = null;
      _claimSubmitError = null;
      _claimResendAvailableAt = _claimResendDeadline(claim.verification);
      _winnerClaimStep = _WinnerClaimStep.verify;
    });
    unawaited(_sendClaimCode());
  }

  /// Back arrow on the code screen → the splash. Sends nothing and
  /// invalidates nothing; the live code stays good.
  void _claimCodeBack() {
    if (!_onClaimCodeScreen) return;
    _claimVerifiedTimer?.cancel();
    _claimVerifiedTimer = null;
    setState(() => _winnerClaimStep = _WinnerClaimStep.splash);
  }

  /// `resend: false` is the on-open call; `resend: true` is "Send a new
  /// code". A failure is inline and the field stays usable — a code from an
  /// earlier send may still be in the person's inbox.
  Future<void> _sendClaimCode({bool resend = false}) async {
    final claim = _prizeClaim;
    if (claim == null || !mounted) return;
    setState(() {
      _claimCodeStatus = AvafliV2Strings.claimCodeSending;
      _claimCodeError = null;
      _claimCodeErrorRetryable = false;
      _claimCodeInfo = null;
    });
    if (_isSendingClaimCode) return;
    _isSendingClaimCode = true;
    _claimCodeSendWasResend = resend;
    try {
      final response = await widget.networkClient.send(
        SendClaimVerificationCodeRequest(
          giveawayId: claim.giveawayId,
          resend: resend,
        ),
      );
      _isSendingClaimCode = false;
      final verification = response.verification;
      if (verification != null) {
        _prizeClaim = _prizeClaim?.withVerification(verification);
      }
      if (!mounted) return;
      if (verification != null && !verification.required) {
        // The inbox was proven in the meantime — nothing left to enter.
        if (_onClaimCodeScreen) {
          _showClaimForm();
        } else {
          setState(() => _claimCodeStatus = null);
        }
        return;
      }
      setState(() {
        // A re-used live code (`sent: false`) shows nothing extra.
        _claimCodeStatus = response.sent ? AvafliV2Strings.claimCodeSent : null;
        _claimResendAvailableAt = _claimResendDeadline(verification);
      });
    } catch (e) {
      _isSendingClaimCode = false;
      await _handleClaimCodeFailure(e, duringSend: true);
    }
  }

  /// VERIFY / the sixth digit. Success → brief confirmation → the form.
  Future<void> _confirmClaimCode(String code) async {
    final claim = _prizeClaim;
    if (!_onClaimCodeScreen ||
        claim == null ||
        _isConfirmingClaimCode ||
        _claimVerifiedTimer != null) {
      return;
    }
    setState(() {
      _isConfirmingClaimCode = true;
      _claimCodeError = null;
      _claimCodeErrorRetryable = false;
      _claimCodeInfo = null;
      _claimCodeStatus = null;
    });
    try {
      final response = await widget.networkClient.send(
        ConfirmClaimVerificationCodeRequest(
          giveawayId: claim.giveawayId,
          code: code,
        ),
      );
      _isConfirmingClaimCode = false;
      if (!response.verified) {
        // A non-throwing, unverified response (defensive) — a mismatch.
        if (!mounted) return;
        setState(() {
          _claimCodeError = AvafliV2Strings.codeIncorrect;
          _claimCodeClearSignal++;
        });
        return;
      }
      // Proven: the rest of the session must not ask again.
      _prizeClaim = _prizeClaim
          ?.withVerification(const ClaimVerification(required: false));
      Logger.instance.info('Prize claim: email ownership verified');
      AvafliHaptics.perform(AvafliHapticKind.success); // 3.4.0
      if (!mounted) return;
      setState(() => _claimCodeStatus = AvafliV2Strings.claimCodeVerified);
      _claimVerifiedTimer = Timer(_claimVerifiedHold, () {
        _claimVerifiedTimer = null;
        if (mounted && _onClaimCodeScreen) _showClaimForm();
      });
    } catch (e) {
      _isConfirmingClaimCode = false;
      await _handleClaimCodeFailure(e, duringSend: false);
    }
  }

  /// Every failure of the two claim-code calls lands here, and every branch
  /// leaves a next action on screen. Rejections that carry a machine-readable
  /// `reason` also carry a message written for the person (claimverify.ts).
  Future<void> _handleClaimCodeFailure(
    Object e, {
    required bool duringSend,
  }) async {
    Logger.instance
        .info('Claim code ${duringSend ? 'send' : 'check'} failed: $e');
    if (!mounted) return;
    final error = e is AvafliException ? e : null;
    final details = error?.details;
    final serverMessage = error?.serverMessage?.trim();
    String say(String fallback) =>
        (serverMessage == null || serverMessage.isEmpty)
            ? fallback
            : serverMessage;

    final reason = error?.reason;
    if (reason != null) {
      switch (reason) {
        case 'code_mismatch':
          final left = details?['attemptsRemaining'];
          setState(() {
            _claimCodeStatus = null;
            _claimCodeInfo = null;
            _claimCodeErrorRetryable = false;
            _claimCodeError = left is num
                ? AvafliV2Strings.claimCodeMismatch(left.toInt())
                : AvafliV2Strings.codeIncorrect;
            _claimCodeClearSignal++;
          });
        case 'fresh_code_sent':
          // The code was dead and its replacement is ALREADY on its way:
          // adopt the new block and restart the resend countdown.
          final raw = details?['verification'];
          final verification = raw is Map<String, dynamic>
              ? ClaimVerification.fromJson(raw)
              : null;
          if (verification != null) {
            _prizeClaim = _prizeClaim?.withVerification(verification);
          }
          setState(() {
            _claimCodeStatus = null;
            _claimCodeError = null;
            _claimCodeErrorRetryable = false;
            _claimCodeInfo = say(AvafliV2Strings.claimCodeFreshSent);
            _claimResendAvailableAt = _claimResendDeadline(verification);
            _claimCodeClearSignal++;
          });
        case 'resend_cooldown':
        case 'send_limit':
          final retryAfter = details?['retryAfterSeconds'];
          setState(() {
            _claimCodeStatus = null;
            _claimCodeInfo = null;
            _claimCodeErrorRetryable = false;
            _claimCodeError = say(reason == 'send_limit'
                ? AvafliV2Strings.claimCodeSendLimit
                : AvafliV2Strings.claimCodeResendCooldown);
            if (retryAfter is num && retryAfter > 0) {
              _claimResendAvailableAt =
                  DateTime.now().add(Duration(seconds: retryAfter.ceil()));
            }
          });
        case 'no_email_on_file':
          // Nothing a retry can fix — the message names the contact address.
          setState(() {
            _claimCodeStatus = null;
            _claimCodeInfo = null;
            _claimCodeErrorRetryable = false;
            _claimCodeError = say(AvafliV2Strings.claimCodeNoEmailOnFile);
          });
        default:
          // send_failed, and any reason a newer backend adds.
          setState(() {
            _claimCodeStatus = null;
            _claimCodeInfo = null;
            _claimCodeErrorRetryable = duringSend;
            _claimCodeError = say(AvafliV2Strings.claimCodeSendFailed);
          });
      }
      return;
    }

    // Session expired (refresh already failed inside the network client) —
    // the dedicated retryable state, same as during load.
    if (error != null && error.error == AvafliError.authenticationFailed) {
      _setPhase(_V2Phase.sessionExpired);
      return;
    }

    final retryCanFix = error == null ||
        error.transport ||
        error.error == AvafliError.networkError ||
        error.error == AvafliError.serverError;
    if (!retryCanFix) {
      // A reason-less backend rejection is about the claim itself: the claim
      // window expired, the claim is no longer available or not open yet, or
      // this is not the winner. Leave the code screen for the same fallback
      // a rejected SUBMIT takes.
      await _leaveUnavailableClaim();
      return;
    }
    setState(() {
      _claimCodeStatus = null;
      _claimCodeInfo = null;
      // The field keeps what the person typed; VERIFY re-submits it.
      _claimCodeErrorRetryable = duringSend;
      _claimCodeError = AvafliV2Strings.claimCodeNetworkError;
    });
  }

  /// The claim can no longer be made from here — never trap the person in
  /// the claim flow. Fall back to the normal dashboard; with no active
  /// giveaway there is none, so the drawer closes instead (never a dashboard
  /// or an empty state behind the winner flow).
  Future<void> _leaveUnavailableClaim() async {
    _claimVerifiedTimer?.cancel();
    _claimVerifiedTimer = null;
    _suppressWinnerClaim = true;
    // Not pending any more, whatever a stale boot-time response said — the
    // auto-open goes back to its once-a-day rule.
    Avafli.syncPrizeClaimPending(false);
    if (_giveaway == null) {
      await _requestDismiss();
      return;
    }
    _setPhase(_V2Phase.loading);
    await _load();
  }

  /// A SUBMIT rejected because the claim itself is gone: the backend's
  /// claim-state failures (prizeclaim.ts / claimverify.ts) — window expired,
  /// no longer available, not open yet.
  static bool _isClaimGoneRejection(Object e) {
    if (e is! AvafliException || e.transport || e.reason != null) return false;
    final message = e.serverMessage?.toLowerCase() ?? '';
    return message.contains('claim window') ||
        message.contains('has expired') ||
        message.contains('no longer available') ||
        message.contains('not open yet');
  }

  /// Share step CONTINUE (2.9, post-submit) → the confirmation screen.
  void _winnerShareDone() {
    if (_phase != _V2Phase.winnerClaim) return;
    setState(() => _winnerClaimStep = _WinnerClaimStep.confirmation);
  }

  /// Attaches the story typed on the post-submit share screen to the
  /// already-submitted claim via `attachClaimStory`. Fire-and-forget with
  /// ONE retry: the claim is already banked, so a failure must never block
  /// the flow or surface an error — logged only.
  void _attachClaimStory(String story) {
    final trimmed = story.trim();
    if (trimmed.isEmpty) return;
    unawaited(() async {
      for (var attempt = 1; attempt <= 2; attempt++) {
        try {
          final response = await widget.networkClient
              .send(AttachClaimStoryRequest(story: trimmed));
          Logger.instance
              .debug('Claim story attached (saved: ${response.saved})');
          return;
        } catch (e) {
          Logger.instance.info('attachClaimStory attempt $attempt failed: $e');
          if (attempt == 1) {
            await Future<void>.delayed(const Duration(seconds: 2));
          }
        }
      }
    }());
  }

  /// SUBMIT on the claim form. Success → the share/celebrate step (2.9 —
  /// the claim is banked first, so closing share loses nothing). A backend
  /// "Not the winner"/"Already submitted" rejection falls back to the normal
  /// dashboard silently (logged); transport failures surface inline.
  Future<void> _submitPrizeClaim(AvafliPrizeClaimForm form) async {
    final claim = _prizeClaim;
    if (_phase != _V2Phase.winnerClaim || claim == null || _isSubmittingClaim) {
      return;
    }
    if (!form.isValid) return;
    setState(() {
      _claimSubmitError = null;
      _isSubmittingClaim = true;
    });

    try {
      final response = await widget.networkClient.send(SubmitPrizeClaimRequest(
        giveawayId: claim.giveawayId,
        firstName: form.firstName.trim(),
        lastName: form.lastName.trim(),
        phone: form.phone.trim().isEmpty ? null : form.phone.trim(),
        street: form.street.trim(),
        apt: form.apt.trim().isEmpty ? null : form.apt.trim(),
        city: form.city.trim(),
        state: form.state.trim(),
        zip: form.zip.trim(),
        country: form.country,
        photoBase64: form.photoBase64,
        // 2.9: the story is typed on the POST-submit share screen and rides
        // the dedicated attachClaimStory callable, never this payload.
        promoConsentGranted: form.promoConsentGranted,
      ));
      if (!mounted) return;
      AvafliHaptics.perform(AvafliHapticKind.success); // 3.4.0
      setState(() {
        _isSubmittingClaim = false;
        _submittedClaimForm = form;
        _claimNumber = response.claimNumber;
        _claimSubmittedAt = response.submittedAt;
        // 2.9: celebrate/share AFTER the claim is banked.
        _winnerClaimStep = _WinnerClaimStep.share;
      });
      // Submitted — the normal once-a-day auto-open rules apply again.
      Avafli.syncPrizeClaimPending(false);
      _analytics?.track(
        'avafli_prize_claim_submitted',
        {
          'giveaway_id': claim.giveawayId,
          'claim_number': response.claimNumber,
        },
      );
    } catch (e) {
      _isSubmittingClaim = false;
      if (e is AvafliException && e.reason == 'claim_verification_required') {
        // The state changed underneath us: the inbox must be proven before
        // this claim is accepted. Keep every field the person typed (in
        // memory only), take them through the code, then hand the form back.
        Logger.instance
            .info('Prize claim needs the email-ownership step first');
        if (!mounted) return;
        _preservedClaimForm = form;
        _prizeClaim =
            claim.withVerification(const ClaimVerification(required: true));
        _openClaimCodeScreen();
        return;
      }
      final message =
          e is AvafliException ? (e.serverMessage ?? e.toString()) : '$e';
      if (message.contains('Not the winner') ||
          message.contains('Already submitted') ||
          _isClaimGoneRejection(e)) {
        // Stale/duplicate/expired winner state — never trap the user in the
        // claim flow. Fall back to the normal dashboard silently.
        Logger.instance.info(
            'Prize claim rejected ($message) — falling back to dashboard');
        await _leaveUnavailableClaim();
        return;
      }
      Logger.instance.error('Prize claim submit failed', e);
      if (!mounted) return;
      setState(() {
        _claimSubmitError =
            'Something went wrong. Please check your connection and try again.';
      });
    }
  }

  // -------------------------------------------------------------------------
  // Navigation helpers
  // -------------------------------------------------------------------------

  void _setPhase(_V2Phase phase) {
    if (!mounted) return;
    setState(() => _phase = phase);
  }

  /// RETRY on the session-expired state: clear the stale credentials,
  /// re-run the registration handshake, and reload. If the session is still
  /// broken the load lands right back on sessionExpired.
  Future<void> _retrySessionExpired() async {
    _setPhase(_V2Phase.loading);
    try {
      await Avafli.recoverExpiredSession();
    } catch (e) {
      Logger.instance.error('Session recovery failed', e);
    }
    await _load();
  }

  void _showHowItWorks() {
    setState(() {
      _lastPrimaryPhase = _phase;
      _phase = _V2Phase.howItWorks;
    });
  }

  void _hideHowItWorks() {
    setState(() {
      final previous = _lastPrimaryPhase;
      _lastPrimaryPhase = null;
      if (previous != null) {
        _phase = previous;
      } else {
        _phase = _V2Phase.loading;
        unawaited(_load());
      }
    });
  }

  /// avafli://delete landed and the webview has popped — raise the
  /// destructive confirmation over whatever SDK screen is behind it.
  void _presentOptOutFlow() {
    if (!mounted || _showsOptOutFlow) return;
    setState(() => _showsOptOutFlow = true);
  }

  /// Close the whole experience (X buttons / GOT IT on the dashboard):
  /// slide the drawer down + fade the dim, then pop with the grant (if any).
  Future<void> _requestDismiss() async {
    if (_isDismissing) return;
    _isDismissing = true;
    // Distinguishes a user-tapped close from the route being destroyed by
    // host navigation (which must NOT consume the once-a-day auto-open).
    Avafli.noteUserDismissedExperience();
    setState(() => _drawerAppeared = false);
    // Must outlast the AnimatedSlide's spring below — the route has no exit
    // transition of its own, so popping early freezes the sheet mid-slide.
    await Future.delayed(
      avafliV2DrawerSpring.duration + const Duration(milliseconds: 20),
    );
    if (!mounted) return;
    Navigator.of(context).pop(_grant);
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  /// 3.3.11: the only screen that keeps the fixed 90% drawer. Every other
  /// phase is content-sized under the same cap (see the drawer comment in
  /// [build]). The winner-claim flow needs a definite height: its steps
  /// cross-fade in an AnimatedSwitcher, the splash and confirmation layer
  /// confetti over a Positioned.fill Stack, and the claim form slides pages.
  /// The in-app legal webview is pushed as its own full-screen route and the
  /// delete-my-data confirmation covers the whole screen, so neither needs
  /// the drawer behind it to change size.
  bool get _drawerIsFixedHeight => _phase == _V2Phase.winnerClaim;

  @override
  Widget build(BuildContext context) {
    final latestWinner = _giveaway?.latestWinner;
    // THEME ISOLATION: the drawer renders inside the HOST app's MaterialApp, so
    // the host's InputDecorationTheme bleeds into every SDK TextField — a host
    // with filled/rounded inputs (Skape does this) painted a second white pill
    // inside our code-entry box. The SDK styles all of its inputs explicitly,
    // so reset input theming to the framework default at the experience root.
    // AvafliV2ExperienceScope: the in-app legal webview (avafli_v2_legal.dart)
    // is pushed as a route OUTSIDE this subtree, so its openers capture the
    // delete-confirmation presenter from the tapped link's context here.
    // 2.9.5 (iOS/web parity): on avafli://delete the webview pops FIRST, then
    // this presents AvafliV2OptOutFlow over the drawer — cancel returns the
    // user to the SDK screen they came from, not the privacy page.
    return AvafliV2ExperienceScope(
      presentDeleteConfirmation: _presentOptOutFlow,
      accent: _accent,
      child: Theme(
        data: Theme.of(context).copyWith(
          inputDecorationTheme: const InputDecorationTheme(),
        ),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: true,
          body: LayoutBuilder(
            builder: (context, constraints) {
              return Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  // Dimmed host app behind the drawer.
                  AnimatedOpacity(
                    opacity: _drawerAppeared ? 1 : 0,
                    duration: const Duration(milliseconds: 300),
                    child: const SizedBox.expand(
                      child: ColoredBox(color: Color(0x73000000)),
                    ),
                  ),
                  // The drawer: gunmetal sheet flush to bottom/sides, top corners
                  // rounded 30, ~90% screen height, spring slide-up.
                  AnimatedSlide(
                    offset: _drawerAppeared ? Offset.zero : const Offset(0, 1),
                    // iOS parity: .spring(response: 0.45, dampingFraction:
                    // 0.9) drives the slide BOTH directions (SwiftUI's
                    // .animation(_, value:) is symmetric).
                    duration: avafliV2DrawerSpring.duration,
                    curve: avafliV2DrawerSpring,
                    // 3.3.11: ONE sizing rule for every screen — the drawer
                    // is exactly as tall as its content, capped at 90% of
                    // the screen, and the body scrolls under the cap. The
                    // dashboard (3.3.5), How it works (3.3.9) and the email
                    // form got there one at a time; the loading skeleton,
                    // the code screen and the centred status screens now
                    // follow (each measures itself: Column mainAxisSize.min,
                    // Flexible, no Spacer; the status screens carry a 300pt
                    // floor so they read as a drawer, not a strip). The one
                    // EXCEPTION keeps the fixed 90% it is designed around:
                    // the winner-claim flow, whose steps cross-fade in an
                    // AnimatedSwitcher and whose splash / confirmation
                    // layer art in a Stack and whose form slides pages, all
                    // of which need a definite height. With the keyboard up,
                    // the resizing Scaffold shrinks `constraints`, so the
                    // cap (90% of what is left) bounds the drawer while a
                    // field is focused; it settles back to content height
                    // when the keyboard closes. Height changes between
                    // screens glide (AnimatedSize below) instead of
                    // snapping. Mirrors web SDK 3.3.11.
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: _drawerIsFixedHeight
                            ? constraints.maxHeight * 0.90
                            : 0,
                        maxHeight: constraints.maxHeight * 0.90,
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: ClipRRect(
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(30)),
                          child: ColoredBox(
                            color: AvafliV2Colors.gunmetal,
                            // Glides between the heights two screens want
                            // (web: 0.32s ease-out). Anchored at the bottom
                            // so the drawer grows and shrinks from its top
                            // edge, the way a bottom sheet should; inside
                            // the ClipRRect so the corners stay rounded
                            // mid-animation. The first layout sizes directly;
                            // under a reduced-motion setting the sheet is
                            // not wrapped at all (AnimatedSize cannot take a
                            // zero duration), so it snaps.
                            child: MediaQuery.disableAnimationsOf(context)
                                ? _drawerContent()
                                : AnimatedSize(
                                    duration: avafliV2DrawerResizeDuration,
                                    curve: avafliV2DrawerResizeCurve,
                                    alignment: Alignment.bottomCenter,
                                    child: _drawerContent(),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_showWinnerModal && latestWinner != null)
                    AvafliV2WinnerModal(
                      accent: _accent,
                      winner: latestWinner,
                      onDismiss: () => setState(() => _showWinnerModal = false),
                    ),
                  // The delete-my-data confirmation (2.9.5): presents over
                  // the whole drawer once the privacy webview has closed.
                  // performOptOut (internal; the only deletion path) throws
                  // on failure, so the confirmation can show an honest error
                  // instead of pretending success; on success it holds the
                  // deleted copy, then the entire experience dismisses.
                  if (_showsOptOutFlow)
                    Positioned.fill(
                      child: AvafliV2OptOutFlow(
                        optOutAction: performOptOut,
                        onCancel: () =>
                            setState(() => _showsOptOutFlow = false),
                        onDeleted: () {
                          setState(() => _showsOptOutFlow = false);
                          unawaited(_requestDismiss());
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Check the 6-digit adoption code; approved → adopt the canonical user's
  /// credentials and reload into the dashboard (same as a direct adoption).
  Future<void> _submitVerificationCode(String code) async {
    if (_isVerifyingCode) return;
    setState(() {
      _isVerifyingCode = true;
      _codeError = null;
    });
    try {
      final response = await widget.networkClient
          .send(VerifyAdoptionCodeRequest(code: code));
      AvafliHaptics.perform(AvafliHapticKind.success); // 3.4.0
      if (response.adopted && response.token != null && response.uuid != null) {
        await widget.secureStorage.saveAuthToken(response.token!);
        if (response.refreshToken != null) {
          await widget.secureStorage.saveRefreshToken(response.refreshToken!);
        }
        await widget.secureStorage.saveUserUuid(response.uuid!);
        widget.networkClient.setAuthToken(response.token!);
        Logger.instance
            .info('Adoption verified — streak unified across devices');
      }
      // The email flow is only now truly complete — persist the non-PII
      // "email submitted" flag here, not at submit time (see _submitEmail).
      await widget.preferencesStorage.setBool(StorageKeys.emailConfirmed, true);
      Avafli.markEmailConsentGranted();
      // The pending adoption (if this code screen was a 2.9 re-stage) is now
      // resolved — clear every cached copy so future opens don't re-stage.
      _backendAdoptionPending = false;
      Avafli.clearAdoptionPending();
      await widget.preferencesStorage.remove(_adoptionCodeSentAtKey);
      if (mounted) {
        setState(() {
          _pendingVerificationEmail = null;
          _isRestagedAdoption = false;
          _isVerifyingCode = false;
          _phase = _V2Phase.loading;
        });
        await _load(claimBeforeDashboard: true);
      }
    } catch (e) {
      Logger.instance.error('Adoption code check failed', e);
      if (mounted) {
        setState(() {
          _isVerifyingCode = false;
          _codeError = _codeErrorFor(e);
        });
      }
    }
  }

  /// Map an adoption-code failure to fixed UI copy (never raw backend text).
  /// The backend surfaces a distinguishable reason in the exception's server
  /// message (verifyAdoptionCode returns invalid-argument/permission-denied
  /// whose text mentions "expired" or "attempts"); a three-way taxonomy —
  /// expired / too-many-attempts / incorrect — mirrors the web SDK exactly.
  String _codeErrorFor(Object e) {
    final message =
        e is AvafliException ? (e.serverMessage ?? e.toString()) : e.toString();
    final lower = message.toLowerCase();
    if (lower.contains('expired')) return AvafliV2Strings.codeExpired;
    if (lower.contains('attempts')) return AvafliV2Strings.codeTooManyAttempts;
    return AvafliV2Strings.codeIncorrect;
  }

  /// Adoption re-entry (2.9): re-stages an INTERRUPTED verification-gated
  /// adoption. Asks the backend to send a fresh 6-digit code to the email on
  /// the pending adoption (the SDK never persisted the raw address), then
  /// shows the code screen with the "pick up where you left off" copy. Any
  /// failure — or a backend that says nothing is pending after all — falls
  /// back to the normal email-capture screen.
  /// Cooldown between automatic code re-sends for a parked link: every open
  /// lands on the code screen, but the e-mail goes out at most once per
  /// window (the code itself lives 10 minutes). "Send a new code" always sends.
  static const Duration _adoptionCodeCooldown = Duration(minutes: 10);

  String get _adoptionCodeSentAtKey =>
      '${StorageKeys.adoptionCodeSentAt}_${widget.configuration.bundleId}';

  Future<bool> _adoptionCodeIsStale() async {
    final last =
        await widget.preferencesStorage.getInt(_adoptionCodeSentAtKey) ?? 0;
    return DateTime.now().millisecondsSinceEpoch - last >=
        _adoptionCodeCooldown.inMilliseconds;
  }

  Future<void> _markAdoptionCodeSent() => widget.preferencesStorage
      .setInt(_adoptionCodeSentAtKey, DateTime.now().millisecondsSinceEpoch);

  Future<void> _restageAdoption() async {
    // Screen FIRST — the person is looking at the code prompt before any
    // e-mail goes out, never at a cached dashboard while the send races.
    if (mounted && _phase != _V2Phase.codeEntry) {
      setState(() {
        _isRestagedAdoption = true;
        _pendingVerificationEmail = null;
        _codeError = null;
        _phase = _V2Phase.codeEntry;
      });
    }
    if (!await _adoptionCodeIsStale()) {
      Logger.instance.debug(
          'Adoption re-entry: a code went out inside the cooldown — not re-sending');
      return;
    }
    try {
      final response =
          await widget.networkClient.send(RestageAdoptionRequest());
      if (!mounted) return;
      if (response.sent) {
        await _markAdoptionCodeSent();
        Logger.instance.info('Adoption re-staged — fresh code sent');
        return;
      }
      // Backend reports nothing pending after all — clear the stale flag and
      // take the normal capture path.
      _backendAdoptionPending = false;
      Avafli.clearAdoptionPending();
      _setPhase(_V2Phase.emailCapture);
    } catch (e) {
      // Stay on the code screen — "Send a new code" re-attempts the send.
      Logger.instance.info('restageAdoption failed — code screen kept: $e');
    }
  }

  /// Request a fresh code by re-submitting the ORIGINAL email + consents. The
  /// CODE-entry screen STAYS UP throughout: a failed resend surfaces in the
  /// code-error slot instead of dumping the user back on email capture with
  /// no explanation (mirrors the web SDK's resendVerificationCode).
  ///
  /// In the 2.9 re-staged mode there is no locally-held email, so the resend
  /// goes through `restageAdoption` again instead.
  Future<void> _resendVerificationCode() async {
    if (_phase != _V2Phase.codeEntry ||
        _isVerifyingCode ||
        _isSubmittingEmail) {
      return;
    }
    if (_isRestagedAdoption) {
      setState(() {
        _isSubmittingEmail = true;
        _codeError = null;
      });
      try {
        await widget.networkClient.send(RestageAdoptionRequest());
        await _markAdoptionCodeSent();
        if (mounted) setState(() => _isSubmittingEmail = false);
      } catch (e) {
        Logger.instance.error('Adoption re-stage resend failed', e);
        if (mounted) {
          setState(() {
            _isSubmittingEmail = false;
            _codeError = AvafliV2Strings.codeResendFailed;
          });
        }
      }
      return;
    }
    final email = _pendingVerificationEmail;
    if (email == null) return;
    setState(() {
      _isSubmittingEmail = true;
      _codeError = null;
    });
    try {
      // Re-submitting the ORIGINAL consent values is idempotent (same person,
      // same choices) and re-triggers the code send. Fabricating values here
      // would overwrite the marketing choice the person actually made.
      final response = await widget.networkClient.send(SubmitEmailRequest(
        email: email,
        ageConfirmed: _pendingAgeConfirmed,
        marketingConsent: _pendingMarketingConsent,
        publisherUserId: widget.configuration.user.id,
      ));
      if (!mounted) return;
      if (response.verificationRequired) {
        // Fresh code sent — stay on the code screen, ready for input.
        setState(() => _isSubmittingEmail = false);
        return;
      }
      // Verification is no longer required (e.g. the merge already
      // completed) — proceed exactly like a plain successful submit.
      if (response.adopted && response.token != null && response.uuid != null) {
        await widget.secureStorage.saveAuthToken(response.token!);
        if (response.refreshToken != null) {
          await widget.secureStorage.saveRefreshToken(response.refreshToken!);
        }
        await widget.secureStorage.saveUserUuid(response.uuid!);
        widget.networkClient.setAuthToken(response.token!);
      }
      await widget.preferencesStorage.setBool(StorageKeys.emailConfirmed, true);
      Avafli.markEmailConsentGranted();
      if (mounted) {
        setState(() {
          _pendingVerificationEmail = null;
          _isSubmittingEmail = false;
          _phase = _V2Phase.loading;
        });
        await _load(claimBeforeDashboard: true);
      }
    } catch (e) {
      Logger.instance.error('Resend verification code failed', e);
      if (mounted) {
        // Stay on the code screen; surface the failure in the code-error slot.
        setState(() {
          _isSubmittingEmail = false;
          _codeError = AvafliV2Strings.codeResendFailed;
        });
      }
    }
  }

  // -------------------------------------------------------------------------
  // Soft email verification (dashboard chip → dismissible code screen)
  // -------------------------------------------------------------------------

  /// Open the dismissible verification screen from the dashboard chip.
  void _openEmailVerify() {
    if (_phase != _V2Phase.streak) return;
    setState(() {
      _emailVerifyError = null;
      _phase = _V2Phase.emailVerify;
    });
  }

  /// Back arrow / cancel — this flow gates nothing, so we simply return to the
  /// dashboard with the chip still there.
  void _cancelEmailVerify() {
    if (_phase != _V2Phase.emailVerify) return;
    setState(() {
      _emailVerifyError = null;
      _phase = _V2Phase.streak;
    });
  }

  /// Confirm the soft email-verification code. On success the chip disappears
  /// and a brief "Email verified ✓" notice shows on the dashboard. On failure
  /// the code screen STAYS UP with the same three-way error copy the adoption
  /// flow uses — nothing about play is affected either way.
  Future<void> _confirmEmailVerification(String code) async {
    if (_isVerifyingEmail) return;
    setState(() {
      _isVerifyingEmail = true;
      _emailVerifyError = null;
    });
    try {
      final response = await widget.networkClient
          .send(ConfirmEmailVerificationRequest(code: code));
      if (!mounted) return;
      if (response.verified) {
        Logger.instance.info('Email verified');
        AvafliHaptics.perform(AvafliHapticKind.success); // 3.4.0
        _analytics?.track('avafli_email_verified', const {});
        setState(() {
          _unverified = false;
          _isVerifyingEmail = false;
          _emailVerifyError = null;
          _phase = _V2Phase.streak;
        });
        _showDashboardNotice(
          AvafliV2Strings.emailVerifiedNotice,
          autoClear: _noticeAutoClear,
        );
        return;
      }
      // A non-throwing, unverified response (defensive) — treat as a mismatch.
      setState(() {
        _isVerifyingEmail = false;
        _emailVerifyError = AvafliV2Strings.codeIncorrect;
      });
    } catch (e) {
      Logger.instance.error('Email verification code check failed', e);
      if (!mounted) return;
      setState(() {
        _isVerifyingEmail = false;
        _emailVerifyError = _codeErrorFor(e);
      });
    }
  }

  /// Request a fresh verification code. The code screen STAYS UP throughout: a
  /// failed resend surfaces inline (same as the adoption resend fix), never
  /// stranding the user.
  Future<void> _resendEmailVerification() async {
    if (_phase != _V2Phase.emailVerify ||
        _isVerifyingEmail ||
        _isResendingEmailVerification) {
      return;
    }
    setState(() {
      _emailVerifyError = null;
      _isResendingEmailVerification = true;
    });
    try {
      await widget.networkClient.send(ResendEmailVerificationRequest());
      // Success (or a benign already-sent) — stay on the code screen, ready
      // for input. Nothing else to do.
      if (mounted) setState(() => _isResendingEmailVerification = false);
    } catch (e) {
      Logger.instance.error('Resend email verification code failed', e);
      if (!mounted) return;
      setState(() {
        _isResendingEmailVerification = false;
        _emailVerifyError = AvafliV2Strings.codeResendFailed;
      });
    }
  }

  Widget _drawerContent() {
    switch (_phase) {
      case _V2Phase.loading:
        return const AvafliV2LoadingView();

      case _V2Phase.noActiveGiveaway:
      case _V2Phase.error:
        // Nothing to pitch (or opted out / errored) — quiet empty state.
        // Raw backend text (AvafliException.serverMessage / displayMessage)
        // is never rendered; unknown errors always land here.
        return AvafliV2EmptyStateView(
            accent: _accent, onClose: _requestDismiss);

      case _V2Phase.geoBlocked:
        return AvafliV2GeoBlockedView(
            accent: _accent, onClose: _requestDismiss);

      case _V2Phase.sessionExpired:
        return AvafliV2SessionExpiredView(
          accent: _accent,
          onRetry: () => unawaited(_retrySessionExpired()),
          onClose: _requestDismiss,
        );

      case _V2Phase.codeEntry:
        return AvafliV2CodeEntryView(
          accent: _accent,
          logoUrl: _logoUrl,
          rulesUrl: _rulesUrl,
          email: _pendingVerificationEmail ?? '',
          isVerifying: _isVerifyingCode,
          isResendingCode: _isSubmittingEmail,
          errorText: _codeError,
          // Re-staged adoption (2.9): no locally-held email to interpolate —
          // the "pick up where you left off" copy replaces the default.
          subtitle: _isRestagedAdoption
              ? AvafliV2Strings.adoptionRestagedSubtitle
              : null,
          onSubmit: (code) => unawaited(_submitVerificationCode(code)),
          onResend: () => unawaited(_resendVerificationCode()),
          onInfo: _showHowItWorks,
          onClose: _requestDismiss,
        );

      case _V2Phase.emailVerify:
        // Reuses the SAME 6-digit code widget as adoption — only the copy, the
        // callables, and the (dismissible) back arrow differ.
        return AvafliV2CodeEntryView(
          accent: _accent,
          logoUrl: _logoUrl,
          rulesUrl: _rulesUrl,
          email: '',
          isVerifying: _isVerifyingEmail,
          isResendingCode: _isResendingEmailVerification,
          errorText: _emailVerifyError,
          title: AvafliV2Strings.emailVerifyTitle,
          subtitle: AvafliV2Strings.emailVerifySubtitle,
          showsBack: true,
          onBack: _cancelEmailVerify,
          onSubmit: (code) => unawaited(_confirmEmailVerification(code)),
          onResend: () => unawaited(_resendEmailVerification()),
          onInfo: _showHowItWorks,
          onClose: _requestDismiss,
        );

      case _V2Phase.emailCapture:
        return AvafliV2CaptureView(
          accent: _accent,
          logoUrl: _logoUrl,
          rulesUrl: _rulesUrl,
          giveaway: _giveaway,
          isSubmitting: _isSubmittingEmail,
          submitError: _emailSubmitError,
          marketingConsentText:
              widget.sdkConfig?.copy?.resolvedEmailConsentText,
          ageGateText: widget.sdkConfig?.resolvedAgeGateText,
          prefilledEmail: widget.configuration.user.email,
          onSubmit: (email,
                  {required ageConfirmed, required marketingConsent}) =>
              unawaited(_submitEmail(
            email,
            ageConfirmed: ageConfirmed,
            marketingConsent: marketingConsent,
          )),
          onInfo: _showHowItWorks,
          onClose: _requestDismiss,
        );

      case _V2Phase.streak:
        // Staged "before" frame: while the reveal hasn't played, show
        // yesterday's numbers (on a celebration open this frame lasts one
        // imperceptible beat — avafliV2MountRevealDelay). Without the
        // claimedToday clause there's a flash of the raw post-claim server
        // state during the network round-trip, and elements flip at
        // different times.
        final preReveal =
            !_claimRevealed && (_pendingRevealGrant != null || !_claimedToday);
        // A staged celebration counts up to the PREDICTED post-claim total —
        // the real claim response reconciles this silently (normally a
        // no-op, since AvafliV2Ladder mirrors the backend's math).
        final grant = _pendingRevealGrant;
        final postClaimTotal = (grant != null && _preClaimTotalEntries != null)
            ? _preClaimTotalEntries! + grant.total
            : _streakState?.totalEntriesEarned ?? _backendTotalEntries ?? 0;
        return AvafliV2DashboardView(
          accent: _accent,
          logoUrl: _logoUrl,
          rulesUrl: _rulesUrl,
          giveaway: _giveaway,
          streakDay: _streakState?.currentDay ?? _displayStreakDay,
          totalEntries: preReveal
              ? (_preClaimTotalEntries ?? postClaimTotal)
              : postClaimTotal,
          entriesToday: _entriesToday,
          ladder: _ladder.isNotEmpty ? _ladder : _displayLadder,
          claimedToday: _claimedToday,
          onInfo: _showHowItWorks,
          onClose: _requestDismiss,
          onWinnerTap: () => setState(() => _showWinnerModal = true),
          // Default hidden: only an explicit server `true` shows the winner
          // banner (and with it the winner-feed modal, whose only entry
          // point is the banner).
          showWinnerBanner:
              widget.sdkConfig?.experience?.winnerBannerEnabled == true,
          pendingClaimEntries: _pendingRevealGrant?.total,
          revealed: _claimRevealed,
          notice: _dashboardNotice,
          onNoticeRetry: _dashboardNoticeRetry,
          unverified: _unverified,
          onVerifyTap: _openEmailVerify,
        );

      case _V2Phase.winnerClaim:
        return _winnerClaimContent();

      case _V2Phase.howItWorks:
        return AvafliV2HowItWorksView(
          accent: _accent,
          logoUrl: _logoUrl,
          day1Entries: _displayLadder.isNotEmpty ? _displayLadder.first : 10,
          visitMode: _visitMode,
          onDone: _hideHowItWorks,
          onClose: _requestDismiss,
        );
    }
  }

  /// Winner splash → claim form → confirmation, cross-faded between steps
  /// (mirrors iOS's easeInOut step animation on `AvafliV2WinnerClaimFlow`).
  Widget _winnerClaimContent() {
    final claim = _prizeClaim;
    if (claim == null) return const AvafliV2LoadingView();

    final Widget step;
    switch (_winnerClaimStep) {
      case _WinnerClaimStep.splash:
        step = AvafliV2WinnerSplashView(
          key: const ValueKey('winner-splash'),
          accent: _accent,
          logoUrl: _logoUrl,
          prizeHeadline: avafliV2StripHeadline(
            claim.prizeDescription,
            claim.prizeValue.toInt(),
          ),
          // The claim block carries the sponsor line itself (3.3.0): the
          // draw clears the network pointer, so by the time the winner opens
          // the app there is usually no served giveaway to borrow it from.
          // The served giveaway's line is only a fallback for an older
          // backend whose block has none, and only when it is the giveaway
          // the prize belongs to.
          sponsorDisclosure: claim.sponsorDisclosure ??
              (_giveaway?.id == claim.giveawayId
                  ? _giveaway?.sponsorDisclosure
                  : null),
          onContinue: _winnerClaimContinue,
          onClose: _requestDismiss,
        );
      case _WinnerClaimStep.verify:
        // Reuses the SAME 6-digit code widget as adoption and the soft
        // verification — the copy, the callables and the claim-only extras
        // (send status, resend countdown, contact line) differ.
        step = AvafliV2CodeEntryView(
          key: const ValueKey('winner-verify'),
          accent: _accent,
          logoUrl: _logoUrl,
          rulesUrl: _rulesUrl,
          email: '',
          isVerifying: _isConfirmingClaimCode,
          isResendingCode: _isSendingClaimCode,
          errorText: _claimCodeError,
          onErrorRetry: _claimCodeErrorRetryable
              ? () => unawaited(_sendClaimCode(resend: _claimCodeSendWasResend))
              : null,
          infoText: _claimCodeInfo,
          statusText: _claimCodeStatus,
          // The backend-masked address — the SDK never holds the raw one.
          subtitle: AvafliV2Strings.claimCodeSubtitle(claim.maskedEmail),
          resendAvailableAt: _claimResendAvailableAt,
          showsContactHelp: true,
          clearSignal: _claimCodeClearSignal,
          showsBack: true,
          onBack: _claimCodeBack,
          onSubmit: (code) => unawaited(_confirmClaimCode(code)),
          onResend: () => unawaited(_sendClaimCode(resend: true)),
          onInfo: _showHowItWorks,
          onClose: _requestDismiss,
        );
      case _WinnerClaimStep.form:
        final preserved = _preservedClaimForm;
        step = AvafliV2ClaimStepsFlow(
          key: const ValueKey('winner-form'),
          accent: _accent,
          logoUrl: _logoUrl,
          // Names the publisher in the likeness consent (same source as the
          // share line).
          appName: widget.sdkConfig?.appName,
          maskedEmail: claim.maskedEmail,
          // Back from the email-ownership step → the review screen they
          // left, with everything they typed.
          initialForm: preserved ?? _claimFormPrefill,
          initialStep:
              preserved == null ? 1 : AvafliV2ClaimStepsFlow.reviewStep,
          // Present → the street field offers Google Places address
          // autocomplete; absent → plain typing (current prod behavior).
          placesApiKey: widget.sdkConfig?.placesApiKey,
          isSubmitting: _isSubmittingClaim,
          submitError: _claimSubmitError,
          onSubmit: (form) => unawaited(_submitPrizeClaim(form)),
          onClose: _requestDismiss,
        );
      case _WinnerClaimStep.share:
        step = AvafliV2ClaimShareView(
          key: const ValueKey('winner-share'),
          accent: _accent,
          logoUrl: _logoUrl,
          prizeHeadline: avafliV2StripHeadline(
            claim.prizeDescription,
            claim.prizeValue.toInt(),
          ),
          appName: widget.sdkConfig?.appName,
          shareUrl: widget.sdkConfig?.shareUrl,
          // A typed story is delivered exactly once (DONE or close) and
          // forwarded fire-and-forget — never lost, never blocking.
          onStory: _attachClaimStory,
          onDone: _winnerShareDone,
          onClose: _requestDismiss,
        );
      case _WinnerClaimStep.confirmation:
        step = AvafliV2ClaimConfirmationView(
          key: const ValueKey('winner-confirmation'),
          accent: _accent,
          logoUrl: _logoUrl,
          form: _submittedClaimForm,
          claimNumber: _claimNumber,
          submittedAt: _claimSubmittedAt,
          onDone: _requestDismiss,
        );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      switchInCurve: Curves.easeInOut,
      switchOutCurve: Curves.easeInOut,
      child: step,
    );
  }
}
