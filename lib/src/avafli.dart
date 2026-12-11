import 'dart:async';
import 'dart:math';
import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain/giveaway.dart';
import 'domain/daily_entry_grant.dart';
import 'domain/sdk_config.dart';
import 'domain/streak_engine.dart';
import 'network/network_client.dart';
import 'network/avafli_api.dart';
import 'offline/offline_resilience.dart';
import 'services/analytics/analytics_adapter.dart';
import 'services/logger.dart';
import 'services/push_notification_manager.dart';
import 'storage/preferences_storage.dart';
import 'storage/secure_storage.dart';
import 'storage/storage.dart';
import 'ui/v2/avafli_haptics.dart';
import 'ui/v2/avafli_v2_effects.dart';
import 'ui/v2/avafli_v2_experience.dart';
import 'avafli_auto_open.dart';
import 'avafli_configuration.dart';
import 'avafli_error.dart';
import 'avafli_user.dart';

// The in-experience "Delete my data" erasure (performOptOut). A part so it
// can reach the private client/clock; hidden from the public barrel.
part 'avafli_opt_out.dart';

/// Main entry point for the Avafli Flutter SDK.
///
/// This class provides the primary interface for initializing the SDK. By
/// default the Avafli experience presents itself — the SDK auto-opens the
/// bottom drawer at most once per calendar day. Publishers who want to choose
/// the moment (e.g. after a first-run onboarding) set
/// [AvafliConfiguration.autoOpen] and call [present] themselves; device
/// registration runs on [configure] either way.
///
/// Example usage:
/// ```dart
/// Future<void> main() async {
///   WidgetsFlutterBinding.ensureInitialized();
///   runApp(const MyApp()); // MaterialApp(navigatorKey: Avafli.navigatorKey)
///   await Avafli.configure(AvafliConfiguration(
///     apiKey: 'avafli_test_…', // avafli_live_… in release builds
///     bundleId: 'com.example.myapp',
///     user: AvafliUser(id: 'user_123'),
///   ));
/// }
///
/// // Existing root key? `Avafli.navigatorKey = myRootKey;` before configure.
/// // Splash that clears the stack? holdAutoOpen() before configure,
/// // releaseAutoOpen() once the main screen is mounted.
/// // Choose the moment yourself? autoOpen: AvafliAutoOpen.never, then
/// // `await Avafli.present();`
/// ```
class Avafli {
  static AvafliConfiguration? _configuration;
  static NetworkClient? _networkClient;
  static SecureStorage? _secureStorage;
  static PreferencesStorage? _preferencesStorage;
  static StreakEngine? _streakEngine;

  // Cached data
  static Giveaway? _cachedGiveaway;
  static Map<String, dynamic>? _cachedSdkConfigRaw;
  static AvafliSdkConfig? _cachedSdkConfig;
  static bool? _cachedClaimedToday;
  static int? _cachedStreakDay;

  /// True when the latest register/status response carried a `prizeClaim`
  /// with `status == "pending"` — this person has a prize to claim. While it
  /// holds, the auto-open is not limited to once a day (a winner who closed
  /// the drawer must be able to get back to their claim); see
  /// [_autoPresentIfEligible]. Cleared by any later response without one.
  static bool _cachedPrizeClaimPending = false;

  /// A cold-start auto-open was deferred by [holdAutoOpen]; the release
  /// completes it as the cold-start attempt it was.
  static bool _coldStartAutoPresentDeferred = false;

  /// Backend truth for whether this person has confirmed email + consent
  /// (drives the unregistered impression cap for auto-present).
  static bool? _cachedEmailConsent;

  /// Adoption re-entry (2.9): true when the latest register/status response
  /// carried `adoptionPending: true` — an interrupted verification-gated
  /// adoption the experience should re-stage (fresh code + code screen)
  /// instead of showing email capture. Null-safe against current prod.
  static bool? _cachedAdoptionPending;

  /// RTD opt-out — from the backend or the local persisted flag. While true
  /// the experience is never presented.
  static bool _cachedOptedOut = false;

  /// The moment the opt-out block lifts (24 hours after the deletion). At or
  /// after it, the next [configure] / app-foreground clears the old session
  /// and registers this device as a brand-new participant.
  static DateTime? _cachedOptedOutUntil;

  /// How long "Delete my data" blocks this email and device.
  static const Duration _optOutBlock = Duration(hours: 24);

  /// The wait before asking again when the backend still reports the block
  /// after this device's clock says it has passed (clock skew, sweep lag) and
  /// gives no later moment of its own.
  static const Duration _optOutRecheck = Duration(minutes: 15);

  // Registration state
  static bool _isRegistering = false;
  static Completer<void>? _registrationCompleter;

  /// True for the session in which `registerDevice` reported a brand-new
  /// device (`isNewUser: true`); drives [AvafliAutoOpen.returningUsersOnly].
  /// A cached session (no re-registration) is by definition returning.
  static bool _isNewUserSession = false;

  /// Set when the boot-time registration / giveaway refresh died on the
  /// network (the Sept 2026 cold-open failure: dead token → refresh → retry
  /// lost on a flaky link). The next app-foreground re-runs registration
  /// before the auto-open check instead of waiting for the next cold start.
  /// Nothing is burned on the failed boot: no once-a-day mark, no impression.
  static bool _bootRetryPending = false;

  /// Set when the backend reports the publisher is suspended / its API key has
  /// been revoked (typically a billing lapse). Cached from a failed device
  /// registration so repeated auto-present attempts short-circuit without
  /// hitting the network or pushing a screen. Reset on each [configure].
  static bool _isSuspended = false;

  /// Whether the experience route is currently on screen (don't stack).
  static bool _isPresenting = false;

  static _AvafliLifecycleObserver? _lifecycleObserver;

  // Offline resilience (launch item 15): persisted same-day retry queue +
  // offline analytics buffering. Built on configure.
  static OfflineRetryCoordinator? _offlineCoordinator;
  static BufferingAnalyticsAdapter? _offlineAnalytics;

  /// @internal — A background offline-claim retry just landed; an open
  /// experience registers here to reconcile through its existing load path
  /// (no new UI). Cleared in the experience's dispose.
  static void Function()? onOfflineClaimRecovered;

  /// The ROOT navigator the drawer is pushed through. Attach it to your app's
  /// `MaterialApp(navigatorKey: Avafli.navigatorKey)` (or `GetMaterialApp`,
  /// or your `GoRouter` / auto_route router's `navigatorKey`). Without it the
  /// auto-open and [present] are skipped with a log line and the experience
  /// never appears.
  ///
  /// Apps that already have their own root navigator key hand it to the SDK
  /// instead, before [configure]: `Avafli.navigatorKey = myExistingKey;`.
  /// The push uses `rootNavigator: true`, so a nested navigator's key (a tab
  /// shell, a `ShellRoute`) is not enough.
  static GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  /// Package version and constants.
  /// Keep in sync with pubspec.yaml `version:`. Sent to the backend WITHOUT a
  /// leading `v`, matching the iOS/Android/web SDKs (the min-version parser
  /// strips a leading `v`, so the bare number is the canonical form).
  static const String sdkVersion = '3.4.3';

  /// Real platform OS for the platform_os field (spec enum: iOS / Android /
  /// Web). Derived at runtime.
  static String get platformOS =>
      Platform.isIOS ? 'iOS' : (Platform.isAndroid ? 'Android' : 'Web');

  // Auto-present persistence (per-bundle keys so app reinstalls of a different
  // publisher app on the same device don't cross-contaminate). Key names match
  // the iOS SDK.
  static String get _lastAutoPresentKey =>
      'winr_last_auto_present_${_configuration?.bundleId ?? ''}';
  static String get _unregisteredImpressionsKey =>
      'winr_unregistered_impressions_${_configuration?.bundleId ?? ''}';
  // Epoch milliseconds of the last auto-open made FOR a pending prize claim —
  // the 30-minute foreground throttle. Deliberately not the daily mark.
  static String get _lastClaimAutoPresentKey =>
      'winr_last_claim_auto_present_${_configuration?.bundleId ?? ''}';
  // Local day ("yyyy-MM-dd") the drawer view was last reported (3.4.2). Saves
  // a network call on later opens that day; the server dedupes by the
  // publisher's day regardless.
  static String get _lastDrawerSeenKey =>
      'winr_last_drawer_seen_${_configuration?.bundleId ?? ''}';

  /// A pending prize claim re-opens on app-foreground at most this often.
  /// (Every cold start opens it.)
  static const Duration _claimAutoPresentThrottle = Duration(minutes: 30);
  static String get _optedOutKey =>
      'winr_opted_out_${_configuration?.bundleId ?? ''}';
  // Epoch milliseconds — see [_cachedOptedOutUntil].
  static String get _optedOutUntilKey =>
      'winr_opted_out_until_${_configuration?.bundleId ?? ''}';

  /// Configures the Avafli SDK with the provided configuration.
  ///
  /// This must be called before any other SDK methods. It initializes the
  /// networking, storage, and other core components, registers the device in
  /// the background, and then attempts the once-a-day auto-present of the V2
  /// experience (kill switch, unregistered impression cap, and RTD opt-out
  /// respected).
  ///
  /// Returns `true` if configuration was successful, `false` otherwise.
  static Future<bool> configure(AvafliConfiguration config) async {
    try {
      // Store configuration
      _configuration = config;

      // Re-check suspension on every configure — a previously suspended
      // publisher may have been reinstated since the last run.
      _isSuspended = false;

      // Initialize logger
      Logger.instance.level = config.options.logging;
      Logger.instance.info('Avafli SDK configured for ${config.environment}');

      // 3.4.0: one switch for every haptic the drawer plays.
      AvafliHaptics.enabled = config.options.hapticsEnabled;

      // Keep request metadata in sync (used by claim requests).
      AvafliRequestDefaults.platformOS = platformOS;
      AvafliRequestDefaults.sdkVersion = sdkVersion;

      // Initialize storage
      _secureStorage = secureStorageForTesting ?? SecureStorage();
      _preferencesStorage = PreferencesStorage();

      // Initialize streak engine
      _streakEngine = StreakEngine();

      // Initialize network client
      _networkClient = networkClientForTesting ??
          NetworkClientImpl(
            baseURL: _configuration!.baseURL,
            apiKey: config.apiKey,
          );

      // Set up token refresh handler
      _networkClient!.setRefreshHandler(_refreshTokenIfNeeded);

      // Offline resilience: same-day retry queue + analytics buffering. The
      // publisher's adapter is wrapped so events emitted while offline are
      // queued (bounded, persisted) and flushed with original timestamps.
      _offlineCoordinator?.shutdown();
      _offlineCoordinator = OfflineRetryCoordinator(
        storage: _preferencesStorage!,
      )..retryHandler = _performOfflineRetry;
      final publisherAdapter = config.options.analyticsAdapter;
      _offlineAnalytics = publisherAdapter == null
          ? null
          : BufferingAnalyticsAdapter(
              inner: publisherAdapter,
              storage: _preferencesStorage!,
            );
      // Next-launch flush of analytics buffered during a previous offline run.
      final offlineAnalytics = _offlineAnalytics;
      if (offlineAnalytics != null) {
        unawaited(offlineAnalytics
            .loadPersisted()
            .then((_) => offlineAnalytics.flushIfOnline()));
      }

      // Restore the persisted RTD flag so an opted-out user stays suppressed
      // even before (or without) a network round-trip.
      final prefs = await SharedPreferences.getInstance();
      _cachedOptedOut = prefs.getBool(_optedOutKey) ?? false;
      _cachedOptedOutUntil = null;
      if (_cachedOptedOut) {
        final untilMs = prefs.getInt(_optedOutUntilKey);
        if (untilMs != null) {
          _cachedOptedOutUntil = DateTime.fromMillisecondsSinceEpoch(untilMs);
        } else {
          // An opt-out cached by a pre-3.2.0 build carries no time: the 24
          // hours count from now, the first time this build sees it.
          final until = _now().add(_optOutBlock);
          _cachedOptedOutUntil = until;
          await prefs.setInt(_optedOutUntilKey, until.millisecondsSinceEpoch);
        }
        // Block over → forget the old session; the registration below then
        // runs as it does for any brand-new install.
        await _liftOptOutIfLapsed();
      }

      // Initialize push notification manager
      if (config.options.enablePushReminders) {
        AvafliPushNotificationManager.instance
            .setNetworkClient(_networkClient!);
      }

      // Track configuration event
      config.options.analyticsAdapter
          ?.track(AvafliAnalyticsEvents.sdkConfigured);

      // Identify user and submit profile
      if (!config.user.isGuest) {
        _configuration!.options.analyticsAdapter?.identify(config.user.id);
      }
      Logger.instance.debug(config.user.isGuest
          ? 'User set: guest session'
          : 'User set: ${_redactId(config.user.id)}');

      // Register device in background, then attempt the once-a-day
      // auto-present. Registration is unconditional — it is the DAU/MAU
      // heartbeat — and runs identically in every [AvafliAutoOpen] mode; the
      // mode is applied inside [_autoPresentIfEligible] only. The launch
      // trigger for the offline retry queue runs after that: a pending
      // same-day claim persisted before a kill retries now that the session
      // is (re)established.
      //
      // The profile (name, phone, the publisher's user id) goes AFTER
      // registration, never alongside it: on a first-ever install there is no
      // token until registration mints one, so a profile sent in parallel got
      // a 401 with nothing to refresh and the player's name was silently lost
      // (Dec 2026, a first-day Skape player). Returning users only ever saw
      // the refresh-and-retry path, which hid the bug.
      unawaited(_registerDeviceIfNeeded().then((_) async {
        // Fire-and-forget: it must only START after registration; the
        // drawer must not wait on it.
        unawaited(_submitUserProfileIfNeeded(config.user));
        await _autoPresentIfEligible(coldStart: true);
        _offlineCoordinator?.noteLaunch();
      }));

      // Auto-present on subsequent foregrounds too (covers the "app stayed in
      // memory overnight" case — a new day should re-open the experience).
      if (_lifecycleObserver == null) {
        _lifecycleObserver = _AvafliLifecycleObserver();
        WidgetsBinding.instance.addObserver(_lifecycleObserver!);
      }

      return true;
    } catch (e) {
      Logger.instance.error('SDK configuration failed', e);
      return false;
    }
  }

  /// Whether the Avafli experience is currently available (i.e. eligible to
  /// auto-open).
  ///
  /// Returns `false` if the SDK has not been configured, or if the publisher
  /// account is suspended / its API key has been revoked. Publishers can poll
  /// this after configuration completes to know whether the once-a-day
  /// auto-open can occur (e.g. to show their own "service unavailable"
  /// messaging elsewhere in the app).
  static bool get isAvailable => _configuration != null && !_isSuspended;

  // MARK: - Auto-present (V2 experience: open once per day on app open)

  /// True while the host has asked auto-open to wait (see [holdAutoOpen]).
  static bool _autoOpenHeld = false;

  /// Set by the experience when the user themselves closed it (X / GOT IT).
  /// If the route completes WITHOUT this flag and without a grant, something
  /// in the host removed it — e.g. a splash screen finishing with
  /// `Get.offAll` / `pushAndRemoveUntil`, which clears every route including
  /// ours.
  static bool _userDismissedExperience = false;

  /// Bounded retry budget for auto-presents killed by host navigation.
  static int _autoPresentRetries = 0;
  static const int _maxAutoPresentRetries = 2;

  /// @internal — the experience calls this from its own dismiss path.
  static void noteUserDismissedExperience() {
    _userDismissedExperience = true;
  }

  /// Pauses the once-a-day auto-open.
  ///
  /// Call this before [configure] when your app has a boot flow (splash
  /// screen, auth gate) that ends by clearing the navigation stack
  /// (`Get.offAll`, `pushAndRemoveUntil`, …) — otherwise the drawer can
  /// present over the splash and be destroyed by that navigation a moment
  /// later. Call [releaseAutoOpen] once your main screen is mounted. While
  /// held nothing is burned (no once-a-day mark, no impression), and
  /// [present] still works.
  static void holdAutoOpen() {
    _autoOpenHeld = true;
  }

  /// Releases a [holdAutoOpen] and immediately attempts the once-a-day
  /// auto-open if it is due (the effective [AvafliAutoOpen] mode applies).
  /// Safe to call when the SDK is not configured, and safe to call
  /// repeatedly.
  static Future<void> releaseAutoOpen() async {
    _autoOpenHeld = false;
    final coldStart = _coldStartAutoPresentDeferred;
    _coldStartAutoPresentDeferred = false;
    await _autoPresentIfEligible(coldStart: coldStart);
  }

  /// Presents the experience automatically, at most once per calendar day,
  /// when all conditions allow. Called after registration completes and on
  /// each app foreground. All short-circuits are silent by design.
  ///
  /// A PENDING PRIZE CLAIM changes the limits, not the guards: the winner
  /// must always be able to get back to their claim, so the once-a-day mark,
  /// the unregistered impression cap and the `returningUsersOnly` mode are
  /// bypassed (and no impression is counted). The hold, the opt-out, a
  /// suspended publisher, the server kill switch and mode `never` still
  /// apply. So it is not a nag, it opens on every cold start ([coldStart])
  /// and on a foreground only when [_claimAutoPresentThrottle] has passed
  /// since the last such open.
  static Future<void> _autoPresentIfEligible({bool coldStart = false}) async {
    if (_autoOpenHeld) {
      Logger.instance
          .debug('Auto-present deferred: host is holding auto-open (boot)');
      if (coldStart) _coldStartAutoPresentDeferred = true;
      return;
    }
    final config = _configuration;
    if (config == null || _isSuspended || _cachedOptedOut) return;
    final claimPending = _cachedPrizeClaimPending;

    // Kill switch: sdkConfig.experience.autoOpenEnabled (default true).
    final experience = _cachedSdkConfig?.experience;
    if (!(experience?.autoOpenEnabled ?? true)) return;

    // Presentation mode — the more restrictive of the server's
    // `experience.autoOpenMode` and the client's `AvafliConfiguration
    // .autoOpen` (default `always` on both, so nothing changes unless set).
    final mode = AvafliAutoOpen.mostRestrictive(
      config.autoOpen,
      experience?.autoOpenMode ?? AvafliAutoOpen.always,
    );
    if (mode == AvafliAutoOpen.never) {
      Logger.instance.debug(
          'Auto-present skipped: autoOpen mode is never (present() only)');
      return;
    }
    if (!claimPending &&
        mode == AvafliAutoOpen.returningUsersOnly &&
        _isNewUserSession) {
      Logger.instance.debug(
          'Auto-present skipped: first-ever session and autoOpen mode is '
          'returningUsersOnly');
      return;
    }
    // (A pending prize claim can outlive its giveaway — the winner flow
    // still shows.)
    if (_cachedGiveaway == null && !claimPending) return;

    final today = _dayString(DateTime.now());
    final prefs = await SharedPreferences.getInstance();
    final dailyMarkBefore = prefs.getString(_lastAutoPresentKey);
    final claimMarkBefore = prefs.getInt(_lastClaimAutoPresentKey);
    if (claimPending) {
      // Every cold start; a foreground only once the throttle has passed.
      if (!coldStart && claimMarkBefore != null) {
        // A stamp from the future (the device clock was moved back) counts
        // as expired — it must never block the winner.
        final since = _now().millisecondsSinceEpoch - claimMarkBefore;
        if (since >= 0 && since < _claimAutoPresentThrottle.inMilliseconds) {
          return;
        }
      }
    } else {
      // Once per day.
      if (dailyMarkBefore == today) return;
    }

    // Unregistered users (no confirmed email) see the auto-open at most N
    // times (default 3 per the MVP decision), then the SDK goes quiet until
    // they register or the publisher opens it manually.
    var pendingImpressionCount = false;
    if (!claimPending && _cachedEmailConsent != true) {
      final cap = experience?.unregisteredImpressionCap ?? 3;
      final seen = prefs.getInt(_unregisteredImpressionsKey) ?? 0;
      if (seen >= cap) {
        Logger.instance.debug(
            'Auto-present skipped: unregistered impression cap ($cap) reached');
        return;
      }
      pendingImpressionCount = true;
    }

    // Don't stack on top of an already-presented experience, and require a
    // navigator (host must attach Avafli.navigatorKey to its MaterialApp).
    if (_isPresenting) return;
    final navigator = navigatorKey.currentState;
    final context = navigatorKey.currentContext;
    if (navigator == null || context == null) {
      Logger.instance.debug(
          'Auto-present skipped: Avafli.navigatorKey not attached to a MaterialApp');
      return;
    }

    if (pendingImpressionCount) {
      await prefs.setInt(_unregisteredImpressionsKey,
          (prefs.getInt(_unregisteredImpressionsKey) ?? 0) + 1);
    }
    // The day is spent either way (same as [present]); the claim throttle
    // has its own stamp.
    await prefs.setString(_lastAutoPresentKey, today);
    if (claimPending) {
      await prefs.setInt(
          _lastClaimAutoPresentKey, _now().millisecondsSinceEpoch);
    }
    Logger.instance.info(claimPending
        ? 'Auto-presenting Avafli experience (pending prize claim)'
        : 'Auto-presenting Avafli experience (first open of the day)');
    // Re-fetch the navigator context after the awaits above.
    final presentContext = navigatorKey.currentContext;
    if (presentContext == null || !presentContext.mounted) return;

    _userDismissedExperience = false;
    final pushedAt = DateTime.now();
    DailyEntryGrant? grant;
    try {
      grant = await _present(presentContext);
    } catch (_) {
      return; // suspended / opted out — already logged by _present.
    }

    // Route completed with no grant and no user-tapped dismiss shortly after
    // opening: host navigation (splash → Get.offAll etc.) destroyed the
    // drawer before the user could interact. Refund the once-a-day flag and
    // the impression, and retry after the boot navigation settles.
    final killedExternally = grant == null &&
        !_userDismissedExperience &&
        DateTime.now().difference(pushedAt) < const Duration(seconds: 5);
    if (killedExternally && _autoPresentRetries < _maxAutoPresentRetries) {
      _autoPresentRetries += 1;
      Logger.instance
          .info('Auto-presented experience was removed by host navigation — '
              'retrying ($_autoPresentRetries/$_maxAutoPresentRetries). '
              'If your app boots through a splash screen that clears the '
              'navigation stack, call Avafli.holdAutoOpen() during boot and '
              'Avafli.releaseAutoOpen() once your main screen is mounted.');
      if (claimPending) {
        // Put both stamps back as they were: the daily mark may be an
        // earlier, genuine open of today's, and the retry below must not
        // meet its own throttle.
        if (dailyMarkBefore == null) {
          await prefs.remove(_lastAutoPresentKey);
        } else {
          await prefs.setString(_lastAutoPresentKey, dailyMarkBefore);
        }
        if (claimMarkBefore == null) {
          await prefs.remove(_lastClaimAutoPresentKey);
        } else {
          await prefs.setInt(_lastClaimAutoPresentKey, claimMarkBefore);
        }
      } else {
        await prefs.remove(_lastAutoPresentKey);
      }
      if (pendingImpressionCount) {
        final seen = prefs.getInt(_unregisteredImpressionsKey) ?? 0;
        if (seen > 0) {
          await prefs.setInt(_unregisteredImpressionsKey, seen - 1);
        }
      }
      unawaited(Future<void>.delayed(const Duration(seconds: 2),
          () => _autoPresentIfEligible(coldStart: coldStart)));
      return;
    }
    _autoPresentRetries = 0;
  }

  /// Opens the Avafli experience (the V2 bottom drawer) on demand — from a
  /// button, a screen of your own, or once onboarding finishes. Pair it with
  /// [AvafliConfiguration.autoOpen] set to [AvafliAutoOpen.never] or
  /// [AvafliAutoOpen.returningUsersOnly].
  ///
  /// Same guards as the auto-open: the SDK must be configured, the person
  /// not opted out (RTD), the publisher not suspended, an active giveaway
  /// must exist, and the drawer must not already be on screen — each of
  /// those resolves `false` (logged at info) rather than throwing. If device
  /// registration is still in flight the call waits for it first. Being an
  /// explicit request, it ignores the once-a-day mark, the unregistered
  /// impression cap and [holdAutoOpen], and never counts an impression — but
  /// on close it writes the once-a-day mark so an auto-open later the same
  /// day doesn't double-pop. Requires [navigatorKey] on your `MaterialApp`.
  ///
  /// Resolves `true` once the drawer has been presented and closed again.
  static Future<bool> present() async {
    if (_configuration == null) {
      Logger.instance.info('Avafli.present() ignored: SDK not configured');
      return false;
    }
    // Never race registerDevice — it may still be establishing the session
    // (or about to flip _isSuspended / the RTD flag).
    await _ensureRegistrationComplete();
    if (_isSuspended || _cachedOptedOut) {
      Logger.instance.info(_isSuspended
          ? 'Avafli.present() ignored: publisher suspended'
          : 'Avafli.present() ignored: user opted out (RTD)');
      return false;
    }
    if (_isPresenting) return false;
    // (A pending prize claim can outlive its giveaway — the winner flow
    // still shows.)
    if (_cachedGiveaway == null && !_cachedPrizeClaimPending) {
      Logger.instance
          .info('Avafli.present() ignored: no active giveaway (or registration '
              'has not completed successfully yet)');
      return false;
    }
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) {
      Logger.instance.info(
          'Avafli.present() ignored: Avafli.navigatorKey not attached to a MaterialApp');
      return false;
    }

    _userDismissedExperience = false;
    try {
      await _present(context);
    } catch (_) {
      return false; // suspended / opted out — already logged by _present.
    }
    // Same mark the auto-open writes, so the day is spent either way.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastAutoPresentKey, _dayString(DateTime.now()));
    return true;
  }

  /// Whether today's drawer view still has to be reported (nothing stored,
  /// or the stored mark is another day). Pure, for tests.
  static bool drawerViewReportDue(String? lastReportedDay, String today) =>
      lastReportedDay != today;

  /// The drawer is on screen: tell the server once per local day (3.4.2).
  /// Nothing the player sees waits on it; a failure leaves the mark unset so
  /// the next open tries again. Skipped before registration (no session).
  static Future<void> _reportDrawerShown() async {
    final client = _networkClient;
    final storage = _secureStorage;
    if (client == null || storage == null) return;
    try {
      final today = _dayString(DateTime.now());
      final prefs = await SharedPreferences.getInstance();
      if (!drawerViewReportDue(prefs.getString(_lastDrawerSeenKey), today)) {
        return;
      }
      if (await storage.getAuthToken() == null) return;
      await client.send(RecordDrawerViewRequest());
      await prefs.setString(_lastDrawerSeenKey, today);
    } catch (e) {
      Logger.instance.debug('Drawer view not reported: $e');
    }
  }

  static String _dayString(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  // MARK: - Push reminders

  /// Register the host app's Firebase Cloud Messaging token so the Avafli
  /// backend can send streak-reminder pushes through the publisher's own
  /// Firebase project (configured in the publisher dashboard).
  ///
  /// Call whenever FirebaseMessaging hands you a token:
  /// ```dart
  /// FirebaseMessaging.instance.onTokenRefresh.listen(Avafli.registerPushToken);
  /// ```
  /// No-ops silently if the SDK isn't configured yet.
  static Future<void> registerPushToken(String fcmToken) async {
    final networkClient = _networkClient;
    if (networkClient == null || fcmToken.isEmpty) return;
    try {
      await networkClient.send(RegisterPushTokenRequest(
        pushToken: fcmToken,
        platform: Platform.isIOS ? 'ios' : 'android',
      ));
    } catch (e) {
      Logger.instance.info('registerPushToken failed: $e');
    }
  }

  // MARK: - RTD Opt-out
  //
  // There is deliberately NO public opt-out / delete call (3.3.3). The only
  // way a person's Avafli data is erased is their own "Delete my data and
  // stop participating" action on the Privacy Policy screen inside the
  // experience, which runs [performOptOut] (avafli_opt_out.dart, hidden from
  // the public barrel). A host app must not be able to erase someone's data.

  /// @internal — Records the RTD flag (from the backend or [performOptOut]) and the
  /// moment it lifts, so the suppression holds on future launches even
  /// offline. [until] is the opt-out call's moment + 24 hours, or the
  /// backend's `optedOutUntil`.
  static void markOptedOut({DateTime? until}) {
    final now = _now();
    final known = _cachedOptedOutUntil;
    final DateTime resolved;
    if (until != null && until.isAfter(now)) {
      resolved = until;
    } else if (known != null && known.isAfter(now)) {
      // Nothing newer to adopt — the time already on record stands.
      resolved = known;
    } else if (until != null) {
      // The backend still reports the block although, by this device's
      // clock, its own time has passed (clock skew, sweep lag). Ask again
      // later — once, on a later launch/foreground; never in a loop.
      resolved = now.add(_optOutRecheck);
    } else {
      // No time known at all: 24 hours from this first sighting.
      resolved = now.add(_optOutBlock);
    }
    _cachedOptedOut = true;
    _cachedOptedOutUntil = resolved;
    final optedOutKey = _optedOutKey;
    final untilKey = _optedOutUntilKey;
    unawaited(SharedPreferences.getInstance().then((prefs) async {
      await prefs.setBool(optedOutKey, true);
      await prefs.setInt(untilKey, resolved.millisecondsSinceEpoch);
    }));
  }

  /// The 24-hour rejoin: once the opt-out block has passed, clears the local
  /// opt-out AND every piece of the old session, so the registration that
  /// follows mints a brand-new participant who sees the normal email-capture
  /// flow. The device identity is kept. Returns whether anything was lifted;
  /// before the moment this is a no-op.
  static Future<bool> _liftOptOutIfLapsed() async {
    final until = _cachedOptedOutUntil;
    if (!_cachedOptedOut || until == null || _now().isBefore(until)) {
      return false;
    }
    final bundleId = _configuration?.bundleId ?? '';
    Logger.instance.info(
        'Opt-out block has passed — clearing the old session to rejoin as a '
        'new participant');

    // Session credentials + user id.
    _networkClient?.setAuthToken(null);
    await _secureStorage?.deleteAuthData();

    final prefs = await SharedPreferences.getInstance();
    for (final key in [
      _optedOutKey,
      _optedOutUntilKey,
      StorageKeys.emailConfirmed,
      StorageKeys.cachedGiveaway,
      StorageKeys.streakState,
      StorageKeys.lastClaimedDate,
      StorageKeys.claimedTodayDate,
      _lastAutoPresentKey,
      _lastClaimAutoPresentKey,
      _unregisteredImpressionsKey,
      _lastDrawerSeenKey,
      '${StorageKeys.adoptionCodeSentAt}_$bundleId',
    ]) {
      await prefs.remove(key);
    }
    // Retries queued for the erased account must not replay as the new one.
    await _offlineCoordinator?.clear(PendingIntentKind.registration);
    await _offlineCoordinator?.clear(PendingIntentKind.claim);

    _cachedOptedOut = false;
    _cachedOptedOutUntil = null;
    _cachedGiveaway = null;
    _cachedClaimedToday = null;
    _cachedStreakDay = null;
    _cachedEmailConsent = null;
    _cachedAdoptionPending = null;
    _cachedPrizeClaimPending = false;
    _isNewUserSession = false;
    return true;
  }

  /// Wall clock for the opt-out block (test seam: [clockForTesting]).
  static DateTime _now() => clockForTesting?.call() ?? DateTime.now();

  /// @internal — Records that the person just completed email capture.
  ///
  /// [_cachedEmailConsent] is otherwise only ever refreshed by
  /// getActiveGiveaway, so between a successful submit and the next refresh
  /// the SDK still believed the user was unregistered and would have counted
  /// their next auto-open against the unregistered impression cap. In
  /// practice the once-a-day mark is checked FIRST, so today the stale flag
  /// is never reached — this makes the correctness explicit instead of
  /// leaving it dependent on the order of two unrelated guards.
  static void markEmailConsentGranted() {
    _cachedEmailConsent = true;
  }

  /// @internal — The backend refused a claim because this account has no
  /// email on file (`AvafliError.emailRequired`): the local "email
  /// submitted" flag was stale. Drops it so the next open — and the drawer
  /// right now — lands on email capture instead of a claim the server will
  /// keep refusing. Also discards any queued claim retry for the same reason.
  static Future<void> markEmailConsentRevoked(PreferencesStorage storage) async {
    _cachedEmailConsent = false;
    await storage.remove(StorageKeys.emailConfirmed);
    clearOfflineClaimRetry();
  }

  /// Reconciles identity-scoped local state with what the server just said
  /// about THIS account (3.2.2).
  ///
  /// Why: the "email submitted" flag, the streak snapshot and the
  /// claimed-today stamp are all cached locally and were only ever written,
  /// never re-checked. When the account they describe is deleted or reset
  /// server-side (data erasure, a database reset, a device re-registering
  /// after its record went away) the next `registerDevice` mints a FRESH
  /// user — and the SDK kept believing the old flags: it skipped email
  /// capture, auto-claimed, the backend refused with "email required", and
  /// the person was stuck on a Day-1 dashboard that never advanced (Skape,
  /// Oct 2026). Mirrors web 3.1.10 / 3.1.11.
  ///
  /// Rules — every one of them from a CURRENT backend only; older backends
  /// omit these fields and local state is left alone:
  ///  * `isNewUser == true` → the server has no history for this device:
  ///    drop the email flag, the streak snapshot, the claim stamps, the
  ///    adoption-code stamp and any queued claim retry. A genuine first
  ///    install has nothing to drop, so this is a no-op there.
  ///  * `emailConsentStatus == false` and no parked adoption → no email on
  ///    file for this account: drop the email flag only (streak history is
  ///    the server's and is reconciled by the status call as usual). A
  ///    parked adoption also reports `false`, but that state is routed to
  ///    the code screen by the experience and must keep its stamp.
  ///  * An opted-out account is left alone: the 24-hour rejoin clears the
  ///    whole session itself once the block lifts, and until then the local
  ///    state is deliberately frozen (see [_rejoinIfOptOutLifted]).
  static Future<void> _reconcileLocalIdentity(
    PreferencesStorage storage, {
    required bool? isNewUser,
    required bool? emailConsentStatus,
    required bool? adoptionPending,
    required bool? optedOut,
  }) async {
    if (optedOut == true) return;
    if (isNewUser == true) {
      final bundleId = _configuration?.bundleId ?? '';
      for (final key in [
        StorageKeys.emailConfirmed,
        StorageKeys.streakState,
        StorageKeys.lastClaimedDate,
        StorageKeys.claimedTodayDate,
        '${StorageKeys.adoptionCodeSentAt}_$bundleId',
      ]) {
        await storage.remove(key);
      }
      await _offlineCoordinator?.clear(PendingIntentKind.claim);
      _cachedEmailConsent = emailConsentStatus ?? false;
      _cachedClaimedToday = false;
      Logger.instance.info(
          'Fresh account from the server — stale local identity state dropped');
      return;
    }
    if (emailConsentStatus == false && adoptionPending != true) {
      if (await storage.getBool(StorageKeys.emailConfirmed) == true) {
        Logger.instance.info(
            'Server reports no email on file — stale local email flag dropped');
      }
      await storage.remove(StorageKeys.emailConfirmed);
      _cachedEmailConsent = false;
    }
  }

  /// @internal — The experience's own status call (or a submitted / rejected
  /// claim) knows better than the boot-time response whether a prize claim
  /// is still pending.
  static void syncPrizeClaimPending(bool pending) {
    _cachedPrizeClaimPending = pending;
  }

  /// @internal — Clears the cached pending-adoption flag once the person
  /// completes (or the backend disowns) the re-staged adoption, so later
  /// drawer opens don't re-stage a resolved flow.
  static void clearAdoptionPending() {
    _cachedAdoptionPending = null;
  }

  /// Presents the Avafli experience (the V2 bottom drawer) over the host app.
  ///
  /// Internal: shared by the once-a-day auto-present flow
  /// ([_autoPresentIfEligible]) and the publisher-initiated [present]. Returns
  /// the [DailyEntryGrant] when entries were claimed during this
  /// presentation, or `null` if the user dismissed without a (new) claim.
  ///
  /// If the publisher account is suspended / its API key has been revoked,
  /// this does NOT push any screen and instead throws a [AvafliException]
  /// wrapping [AvafliError.serviceUnavailable]. If the person opted out (RTD),
  /// throws [AvafliError.optedOut].
  static Future<DailyEntryGrant?> _present(BuildContext context) async {
    final config = _configuration;
    if (config == null) {
      throw const AvafliException(AvafliError.notConfigured);
    }

    // Ensure registration is complete — registration may flip _isSuspended.
    await _ensureRegistrationComplete();

    // If the publisher is suspended, do not present anything.
    if (_isSuspended) {
      Logger.instance.info('Avafli present suppressed: publisher suspended');
      throw const AvafliException(AvafliError.serviceUnavailable);
    }

    // RTD: an opted-out person never sees the experience while the block
    // holds.
    if (_cachedOptedOut) {
      Logger.instance.info('Avafli present suppressed: user opted out (RTD)');
      throw const AvafliException(AvafliError.optedOut);
    }

    if (_isPresenting) return null;

    // Track presentation
    config.options.analyticsAdapter
        ?.track(AvafliAnalyticsEvents.experiencePresented);

    if (!context.mounted) return null;

    _isPresenting = true;
    // The route below has no transition, so the drawer is on screen on the
    // next frame: report the view (once per local day, fire and forget).
    unawaited(_reportDrawerShown());
    try {
      // The V2 drawer renders its own chrome (host app dimmed behind, sheet
      // flush to the screen's bottom + sides, rounded TOP corners only), so
      // it's pushed as a transparent overlay route.
      final result = await Navigator.of(context, rootNavigator: true)
          .push<DailyEntryGrant>(
        PageRouteBuilder<DailyEntryGrant>(
          opaque: false,
          barrierDismissible: false,
          // No route-level transition: the experience widget animates its own
          // scrim fade and sheet slide, and finishes them BEFORE popping. A
          // route fade on top double-exposes the still-visible sheet over the
          // host app during dismissal.
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (context, animation, secondary) => AvafliV2Experience(
            configuration: config,
            networkClient: _networkClient!,
            secureStorage: _secureStorage!,
            preferencesStorage: _preferencesStorage!,
            streakEngine: _streakEngine!,
            cachedGiveaway: _cachedGiveaway,
            cachedClaimedToday: _cachedClaimedToday,
            cachedStreakDay: _cachedStreakDay,
            sdkConfig: _cachedSdkConfig,
            adoptionPending: _cachedAdoptionPending,
            prizeClaimPending: _cachedPrizeClaimPending,
          ),
        ),
      );

      if (result != null) {
        _cachedClaimedToday = true;
        return result;
      }
      // User dismissed without claiming — NOT an error.
      config.options.analyticsAdapter
          ?.track(AvafliAnalyticsEvents.experienceDismissed);
      return null;
    } finally {
      _isPresenting = false;
    }
  }

  /// Source-compatibility shim — does nothing beyond a debug log.
  ///
  /// The SDK never requests push permission or talks to Firebase itself; the
  /// host app obtains the FCM token and forwards it with [registerPushToken]
  /// (or `AvafliPushNotificationManager.instance.didReceiveRegistrationToken`).
  /// You do not need to call this. Throws [AvafliError.notConfigured] before
  /// [configure]; returns silently when
  /// [AvafliOptions.enablePushReminders] is false.
  static Future<void> registerForPushNotifications() async {
    final config = _configuration;
    if (config == null) {
      throw const AvafliException(AvafliError.notConfigured);
    }

    if (!config.options.enablePushReminders) {
      Logger.instance.debug('Push notifications disabled in configuration');
      return;
    }

    Logger.instance.debug(
        'Push reminders enabled — call AvafliPushNotificationManager.instance.didReceiveRegistrationToken(token) with your FCM token');
  }

  /// Right-to-be-Forgotten (GDPR/CCPA)
  ///
  /// `deleteUserData()` was REMOVED. It called a backend hard-delete that wiped the
  /// user's entries, leaving no tombstone — so delete -> re-register -> claim again
  /// the same day farmed unlimited entries. It also destroyed the records proving the
  /// drawing was fair, and left prize-claim PII orphaned.
  ///
  /// The in-experience "Delete my data" action ([performOptOut]) is the one
  /// erasure: identity-wide, PII scrubbed everywhere including prize claims,
  /// tombstoned so it survives a reinstall, and the experience stays silenced
  /// on the device for the 24-hour block. 3.3.3 removed the public `optOut()`
  /// as well: a host app cannot erase a person's data on their behalf.

  // MARK: - Private Methods

  /// Ensures device registration is complete before proceeding.
  static Future<void> _ensureRegistrationComplete() async {
    if (_isRegistering && _registrationCompleter != null) {
      await _registrationCompleter!.future;
    }
  }

  /// Registers the device with the backend if needed.
  static Future<void> _registerDeviceIfNeeded() async {
    if (_isRegistering) return;

    _isRegistering = true;
    _registrationCompleter = Completer<void>();
    // A fresh attempt — only a failure below re-arms the foreground retry.
    _bootRetryPending = false;

    try {
      final config = _configuration!;
      final secureStorage = _secureStorage!;
      final preferencesStorage = _preferencesStorage!;

      // Check if we already have valid auth data
      final existingToken = await secureStorage.getAuthToken();
      final existingUuid = await secureStorage.getUserUuid();

      if (existingToken != null && existingUuid != null) {
        // Restore auth token on the network client before making requests
        _networkClient!.setAuthToken(existingToken);
        // A cached session is a returning device by definition.
        _isNewUserSession = false;
        try {
          // Try to refresh giveaway data with the cached token
          await _refreshGiveawayData();
          return;
        } on AvafliException catch (e) {
          // If auth failed, the cached token is stale — clear it and
          // re-register
          if (e.error == AvafliError.authenticationFailed) {
            Logger.instance.info('Cached token expired, re-registering device');
            _networkClient!.setAuthToken(null);
            await secureStorage.deleteAuthData();
            // Fall through to fresh registration below
          } else {
            rethrow;
          }
        }
      }

      // Generate device fingerprint
      final deviceFingerprint = await _generateDeviceFingerprint();

      // Register with backend
      // TODO(avafli): user_timezone should be a proper IANA TZ DB identifier
      // (e.g. "America/New_York"), per spec field 16. `DateTime.now()
      // .timeZoneName` returns a locale abbreviation (e.g. "EST"), NOT IANA.
      // dart:core has no IANA source; add the `flutter_timezone` plugin
      // (FlutterTimezone.getLocalTimezone()) to send a real IANA id. Until
      // then we send the abbreviation as a last resort — the backend maps
      // common abbreviations, so this is lower risk.
      final request = RegisterDeviceRequest(
        apiKey: config.apiKey,
        deviceFingerprint: deviceFingerprint,
        bundleId: config.bundleId,
        timezone: DateTime.now().timeZoneName,
        platformOS: platformOS,
        sdkVersion: sdkVersion,
        publisherUserId: config.user.publisherUserId,
      );

      final response = await _networkClient!.send(request);

      // Store auth data
      await secureStorage.saveAuthToken(response.token);
      await secureStorage.saveRefreshToken(response.refreshToken);
      await secureStorage.saveUserUuid(response.uuid);

      // Set auth token on network client
      _networkClient!.setAuthToken(response.token);

      // Cache response data
      _cachedGiveaway = response.giveaway;
      _cachedClaimedToday = response.claimedToday;
      _cachedStreakDay = response.streakDay;
      _cachedSdkConfigRaw = response.sdkConfig;
      _cachedSdkConfig = AvafliSdkConfig.tryParse(response.sdkConfig);
      _cachedAdoptionPending = response.adoptionPending;
      _cachedPrizeClaimPending = response.prizeClaim?.isPending == true;
      // Older backends omit isNewUser → treated as returning (auto-open).
      _isNewUserSession = response.isNewUser == true;
      if (response.optedOut == true) {
        markOptedOut(until: response.optedOutUntil);
      }
      // 3.2.2: the server's identity answer outranks anything cached here —
      // see [_reconcileLocalIdentity]. Runs BEFORE the "trust local
      // claimed-today" fallback below so a dead account's claim stamp can't
      // leak into the fresh one.
      await _reconcileLocalIdentity(
        preferencesStorage,
        isNewUser: response.isNewUser,
        emailConsentStatus: response.emailConsentStatus,
        adoptionPending: response.adoptionPending,
        optedOut: response.optedOut,
      );

      // Cache streak state
      if (response.giveaway != null) {
        await preferencesStorage.cacheGiveaway(response.giveaway!);
      }
      _prewarmPublisherArt();

      // If backend says not claimed but local storage says claimed today,
      // trust local
      if (!(_cachedClaimedToday ?? false)) {
        final localClaimed = await checkLocalClaimedToday(preferencesStorage);
        if (localClaimed) {
          _cachedClaimedToday = true;
        }
      }

      Logger.instance
          .info('Device registered successfully: ${_redactId(response.uuid)}');
      // Registration is definitively on the backend — drop any queued retry.
      OfflineState.isOnline = true;
      unawaited(_offlineCoordinator?.clear(PendingIntentKind.registration));
    } catch (e) {
      Logger.instance.error('Device registration failed', e);
      // Cache the suspended state so repeat launches short-circuit cleanly.
      _handleSuspensionIfNeeded(e);
      // NETWORK-class (transport) failure: queue a same-day retry on app
      // resume / launch / capped backoff. Backend rejections are NOT queued —
      // they'd only be rejected again.
      if (OfflineErrorClassifier.isRetriable(e)) {
        OfflineState.isOnline = false;
        unawaited(_offlineCoordinator?.enqueue(PendingIntentKind.registration));
      }
      // Any network-class failure (transport OR a mapped 429/5xx, which the
      // offline queue deliberately ignores) gets one more go on foreground.
      if (_isBootNetworkFailure(e)) _bootRetryPending = true;
    } finally {
      _isRegistering = false;
      _registrationCompleter?.complete();
      _registrationCompleter = null;
    }
  }

  /// Decodes the publisher's remote art (prize hero + logo) into the image
  /// cache as soon as the SDK learns the giveaway config — registration and
  /// every giveaway refresh — so the drawer paints the prize card complete on
  /// its first frame instead of the art popping in after everything else.
  /// Fire-and-forget; failures just fall back to loading at display time.
  static void _prewarmPublisherArt() {
    AvafliV2ImageWarmer.prewarm(_cachedGiveaway?.prizeImageUrl);
    AvafliV2ImageWarmer.prewarm(_cachedSdkConfig?.branding?.logoUrl);
  }

  /// Whether a boot-time failure is the kind a fresh network round-trip can
  /// fix: a transport drop / timeout ([AvafliError.networkError]) or a 5xx /
  /// exhausted infrastructure refusal ([AvafliError.serverError]). Backend
  /// rejections are not — they'd only be rejected again.
  static bool _isBootNetworkFailure(Object error) {
    return error is AvafliException &&
        (error.error == AvafliError.networkError ||
            error.error == AvafliError.serverError);
  }

  /// If [error] indicates the publisher is suspended / API key revoked, caches
  /// that state so subsequent [present] calls short-circuit cleanly.
  static void _handleSuspensionIfNeeded(Object error) {
    if (error is AvafliException &&
        error.error == AvafliError.serviceUnavailable) {
      _isSuspended = true;
      Logger.instance.info('Publisher suspended — Avafli experience disabled');
    }
  }

  /// Refreshes giveaway data from the backend.
  ///
  /// Auth errors are rethrown so callers can handle stale token recovery.
  /// Other errors are logged and swallowed (offline fallback).
  static Future<void> _refreshGiveawayData() async {
    try {
      final response = await _networkClient!.send(GetActiveGiveawayRequest());

      _cachedGiveaway = response.giveaway;
      _cachedClaimedToday = response.claimedToday;
      _cachedStreakDay = response.streakDay;
      _cachedSdkConfigRaw = response.sdkConfig;
      _cachedSdkConfig = AvafliSdkConfig.tryParse(response.sdkConfig);
      _cachedEmailConsent = response.emailConsentStatus;
      _cachedAdoptionPending = response.adoptionPending;
      _cachedPrizeClaimPending = response.prizeClaim?.isPending == true;
      if (response.optedOut == true) {
        markOptedOut(until: response.optedOutUntil);
      }
      // 3.2.2: a cached session whose account no longer has an email on
      // file (server-side reset) drops the stale local flag — see
      // [_reconcileLocalIdentity]. The status call never mints a user, so
      // `isNewUser` is not a question here.
      await _reconcileLocalIdentity(
        _preferencesStorage!,
        isNewUser: null,
        emailConsentStatus: response.emailConsentStatusReported,
        adoptionPending: response.adoptionPending,
        optedOut: response.optedOut,
      );

      // Update cached data
      if (response.giveaway != null) {
        await _preferencesStorage!.cacheGiveaway(response.giveaway!);
      }
      _prewarmPublisherArt();

      // If backend says not claimed but local storage says claimed today,
      // trust local
      if (!(_cachedClaimedToday ?? false)) {
        final localClaimed = await checkLocalClaimedToday(_preferencesStorage!);
        if (localClaimed) {
          _cachedClaimedToday = true;
        }
      }

      Logger.instance.debug('Giveaway data refreshed');
    } on AvafliException catch (e) {
      // Rethrow auth errors so callers can handle stale token recovery
      if (e.error == AvafliError.authenticationFailed) {
        Logger.instance.error('Auth failed during giveaway refresh', e);
        rethrow;
      }
      // Rethrow suspension so the caller can cache it and short-circuit.
      if (e.error == AvafliError.serviceUnavailable) {
        Logger.instance.error('Publisher suspended during giveaway refresh', e);
        rethrow;
      }
      Logger.instance.error('Failed to refresh giveaway data', e);
      // Swallowed here so a warm launch degrades to the cache, but with no
      // giveaway in memory the auto-open can't run — retry on foreground.
      if (_isBootNetworkFailure(e)) _bootRetryPending = true;
    } catch (e) {
      Logger.instance.error('Failed to refresh giveaway data', e);
    }
  }

  /// @internal — Session-expired recovery for the experience's RETRY button.
  ///
  /// Mirrors the automatic stale-token path in [_registerDeviceIfNeeded]:
  /// clears the dead credentials and re-runs the device-registration
  /// handshake so the shared network client holds a fresh token before the
  /// experience reloads. Safe no-op when the SDK facade isn't configured
  /// (e.g. widget tests that mount the experience directly).
  static Future<void> recoverExpiredSession() async {
    final secureStorage = _secureStorage;
    if (secureStorage == null || _configuration == null) return;
    _networkClient?.setAuthToken(null);
    await secureStorage.deleteAuthData();
    await _registerDeviceIfNeeded();
  }

  /// Refreshes the authentication token if needed.
  static Future<String?> _refreshTokenIfNeeded() async {
    final secureStorage = _secureStorage;
    if (secureStorage == null) return null;

    final refreshToken = await secureStorage.getRefreshToken();
    if (refreshToken == null) return null;

    try {
      // Clear the stale auth token before calling refreshToken endpoint.
      // Firebase onCall validates Bearer tokens at the transport layer —
      // if a stale token is present, it returns 401 before the function runs.
      _networkClient!.setAuthToken(null);

      final request = RefreshTokenRequest(refreshToken: refreshToken);
      final response = await _networkClient!.send(request);

      await secureStorage.saveAuthToken(response.token);
      await secureStorage.saveRefreshToken(response.refreshToken);

      // Set the fresh token on the network client
      _networkClient!.setAuthToken(response.token);

      Logger.instance.debug('Token refreshed successfully');
      return response.token;
    } catch (e) {
      Logger.instance.error('Token refresh failed', e);

      // Clear invalid tokens
      await secureStorage.deleteAuthData();
      return null;
    }
  }

  /// Submits user profile data if available.
  ///
  /// Optional name/phone fields are validated/normalized before submit (spec
  /// fields 4–6). Invalid values are dropped (sent as null) rather than
  /// rejecting the whole profile, since these are optional.
  static Future<void> _submitUserProfileIfNeeded(AvafliUser user) async {
    try {
      // Guests get the SDK-minted stable id (persisted, so attribution doesn't
      // churn per session); a later configure with the signed-in user
      // overwrites it in place.
      final effectiveId = user.isGuest ? await _loadOrCreateGuestId() : user.id;
      final request = SubmitUserProfileRequest(
        firstName: _validName(user.firstName),
        lastName: _validName(user.lastName),
        phone: _validPhone(user.phone),
        publisherUserId: effectiveId,
      );

      await _networkClient!.send(request);
      Logger.instance.debug('User profile submitted');
    } catch (e) {
      Logger.instance.error('Failed to submit user profile', e);
    }
  }

  /// Validates a name against `^[a-zA-Z '-]{1,50}$`; returns the trimmed value
  /// or null if blank/invalid (names are optional).
  static String? _validName(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return RegExp(r"^[a-zA-Z '-]{1,50}$").hasMatch(trimmed) ? trimmed : null;
  }

  /// Strips non-digits and validates a US mobile number against
  /// `^\+?1?\d{10}$`; returns the digit-normalized value or null if invalid
  /// (phone is optional).
  static String? _validPhone(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    return RegExp(r'^\+?1?\d{10}$').hasMatch(trimmed) && digits.length >= 10
        ? digits
        : null;
  }

  /// Stable per-install guest identity, minted on first use.
  ///
  /// 3.0: NEW mints carry the `avafli_guest_` prefix; an id persisted by a
  /// 2.x install (`winr_guest_…`) is returned verbatim — stored identities
  /// are never rewritten. The storage key itself is deliberately unchanged.
  static Future<String> _loadOrCreateGuestId() async {
    const key = 'winr_guest_id';
    final existing = await _preferencesStorage?.getString(key);
    if (existing != null && existing.isNotEmpty) return existing;
    // 128 bits from the platform CSPRNG — collision-safe without a uuid dep.
    final rng = Random.secure();
    final hex = List.generate(
        16, (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final fresh = 'avafli_guest_$hex';
    await _preferencesStorage?.setString(key, fresh);
    return fresh;
  }

  /// Redacts a user id / uuid for logging — keeps only the last 4 chars so
  /// logs remain useful for correlation without leaking the full identifier.
  static String _redactId(String id) {
    if (id.length <= 4) return '****';
    return '****${id.substring(id.length - 4)}';
  }

  /// Generates a unique device fingerprint.
  static Future<String> _generateDeviceFingerprint() async {
    final deviceInfo = DeviceInfoPlugin();

    try {
      if (Platform.isAndroid) {
        final androidInfo = await deviceInfo.androidInfo;
        // Use a combination of device identifiers
        return '${androidInfo.model}_${androidInfo.id}_${androidInfo.fingerprint}'
            .hashCode
            .toString();
      } else if (Platform.isIOS) {
        final iosInfo = await deviceInfo.iosInfo;
        // Use identifierForVendor on iOS
        return iosInfo.identifierForVendor ?? 'unknown_ios_device';
      } else {
        // Web or other platforms
        return 'unknown_platform_${DateTime.now().millisecondsSinceEpoch}';
      }
    } catch (e) {
      Logger.instance.error('Failed to generate device fingerprint', e);
      return 'fallback_${DateTime.now().millisecondsSinceEpoch}';
    }
  }

  // MARK: - Internal State Sync
  // These methods are used by the experience within the SDK package.
  // They are not part of the public API and should not be called by
  // publishers.

  /// @internal — Syncs the static cached claimed-today state after a claim.
  static void syncClaimedToday(bool claimed) {
    _cachedClaimedToday = claimed;
  }

  /// @internal — Persists claimed-today date to local storage so the state
  /// survives app restarts within the same calendar day.
  static Future<void> persistClaimedToday(PreferencesStorage storage) async {
    final today = _dayString(DateTime.now());
    await storage.setString(StorageKeys.claimedTodayDate, today);
  }

  /// @internal — Checks local storage for a same-day claim record.
  /// Returns true if the user already claimed today (locally persisted).
  static Future<bool> checkLocalClaimedToday(PreferencesStorage storage) async {
    final stored = await storage.getString(StorageKeys.claimedTodayDate);
    if (stored == null) return false;
    return stored == _dayString(DateTime.now());
  }

  /// @internal — Foreground hook from the lifecycle observer.
  static Future<void> handleAppResumed() async {
    await _ensureRegistrationComplete();
    var completesColdStart = false;
    // 24-hour rejoin: the opt-out block passed while the app sat in memory —
    // clear the old session and register as a brand-new participant.
    if (_configuration != null &&
        !_isRegistering &&
        await _liftOptOutIfLapsed()) {
      await _registerDeviceIfNeeded();
    }
    // Boot resilience: a registration / giveaway refresh lost to the network
    // at launch is re-run now, so the day's auto-open isn't forfeited until
    // the next cold start.
    else if (_bootRetryPending && _configuration != null && !_isRegistering) {
      Logger.instance.info(
          'Boot-time registration failed on the network — retrying on foreground');
      await _registerDeviceIfNeeded();
      // This IS the cold start's auto-open, arriving late.
      completesColdStart = true;
    }
    await _autoPresentIfEligible(coldStart: completesColdStart);
    // Foreground trigger for the offline retry queue + buffered-analytics
    // flush (Flutter has no connectivity listener without a new dependency,
    // so resume + capped backoff stand in for connectivity regain).
    _offlineCoordinator?.noteForeground();
    _offlineAnalytics?.flushIfOnline();
  }

  // MARK: - Offline retry execution

  /// @internal — Wraps an analytics adapter in the SDK's offline buffering
  /// wrapper when it is the configured publisher adapter; otherwise returns
  /// it unchanged (e.g. widget tests that mount the experience directly).
  static AnalyticsAdapter? offlineWrapAnalytics(AnalyticsAdapter? inner) {
    if (inner == null) return null;
    final wrapper = _offlineAnalytics;
    if (wrapper != null && identical(wrapper.inner, inner)) return wrapper;
    return inner;
  }

  /// @internal — A claim transport failure in the experience. Queues a
  /// same-day automatic retry when (and only when) it was a NETWORK-class
  /// (transport) failure; backend rejections never queue.
  static void enqueueOfflineClaimRetry(Object error) {
    if (!OfflineErrorClassifier.isRetriable(error)) return;
    OfflineState.isOnline = false;
    unawaited(_offlineCoordinator?.enqueue(PendingIntentKind.claim));
  }

  /// @internal — Today's claim is definitively recorded on the backend; drop
  /// any queued claim retry.
  static void clearOfflineClaimRetry() {
    OfflineState.isOnline = true;
    unawaited(_offlineCoordinator?.clear(PendingIntentKind.claim));
  }

  /// Executes one queued offline retry.
  ///
  /// Duplicate-claim safety (verified in the backend claim transaction):
  /// `claimDailyEntries` dedups server-side by the canonical user's local-day
  /// entry window and `daily_last_claimed === today`, throwing an
  /// `already-exists` callable error (surfaced here as
  /// [AvafliError.ineligibleToday]) — so a duplicate retry can never
  /// double-grant, and an already-claimed rejection is treated as SUCCESS.
  static Future<RetryOutcome> _performOfflineRetry(
      PendingIntentKind kind) async {
    if (_configuration == null) return RetryOutcome.retriableFailure;
    switch (kind) {
      case PendingIntentKind.registration:
        await _registerDeviceIfNeeded();
        final token = await _secureStorage?.getAuthToken();
        return token != null
            ? RetryOutcome.success
            : RetryOutcome.retriableFailure;

      case PendingIntentKind.claim:
        final networkClient = _networkClient;
        final preferencesStorage = _preferencesStorage;
        if (networkClient == null || preferencesStorage == null) {
          return RetryOutcome.retriableFailure;
        }
        final token = await _secureStorage?.getAuthToken();
        if (token == null) {
          // Registration has to land first — its own retry restores the
          // session; keep the claim queued for the next trigger.
          return RetryOutcome.retriableFailure;
        }
        try {
          // Freshly-constructed request: its timezone/platform defaults are
          // frozen at construction, so a replay must re-mint them.
          final response = await networkClient.send(ClaimDailyEntriesRequest());
          OfflineState.isOnline = true;
          syncClaimedToday(true);
          await persistClaimedToday(preferencesStorage);
          _cachedStreakDay = response.streakDay;
          // Publisher-facing analytics for the recovered claim (through the
          // buffering wrapper, like every other emission).
          (_offlineAnalytics ?? _configuration?.options.analyticsAdapter)
              ?.track('avafli_daily_entry_claimed', {
            'day': response.streakDay,
            'entries': response.entries,
            'recovered_offline': true,
          });
          Logger.instance.info(
              'Offline claim retry recorded today\'s entry (+${response.entries})');
          // An open experience reconciles via its existing load path.
          onOfflineClaimRecovered?.call();
          return RetryOutcome.success;
        } catch (e) {
          if (isAlreadyClaimedRejection(e)) {
            // Server-side daily dedup already holds today's entry — the
            // original attempt (or another device) landed.
            OfflineState.isOnline = true;
            syncClaimedToday(true);
            await persistClaimedToday(preferencesStorage);
            Logger.instance.info(
                'Offline claim retry: already claimed — treating as success');
            return RetryOutcome.success;
          }
          return OfflineErrorClassifier.isRetriable(e)
              ? RetryOutcome.retriableFailure
              : RetryOutcome.permanentFailure;
        }
    }
  }

  /// The backend's `already-exists` dedup, surfaced by the network client as
  /// [AvafliError.ineligibleToday] (HTTP 409 / 403 "already claimed" /
  /// "already entered" messages).
  static bool isAlreadyClaimedRejection(Object e) {
    if (e is AvafliException && e.error == AvafliError.ineligibleToday) {
      return true;
    }
    final text = e.toString().toLowerCase();
    return text.contains('already claimed') ||
        text.contains('already entered today');
  }

  // MARK: - Testing Support

  /// Gets the current configuration (for testing).
  @visibleForTesting
  static AvafliConfiguration? get configurationForTesting => _configuration;

  /// Gets the current user (for testing).
  @visibleForTesting
  static AvafliUser? get userForTesting => _configuration?.user;

  /// Gets the raw server sdkConfig (for testing).
  @visibleForTesting
  static Map<String, dynamic>? get sdkConfigForTesting => _cachedSdkConfigRaw;

  /// Test seam: when set before [configure], used in place of the real
  /// [NetworkClientImpl] (unit tests have no TLS host to pin against).
  @visibleForTesting
  static NetworkClient? networkClientForTesting;

  /// Test seam: when set before [configure], used in place of the real
  /// keychain-backed [SecureStorage] (no plugin host in unit tests).
  @visibleForTesting
  static SecureStorage? secureStorageForTesting;

  /// Test seam: the wall clock the 24-hour opt-out block is measured on.
  @visibleForTesting
  static DateTime Function()? clockForTesting;

  /// Whether the current session registered as a brand-new device (for
  /// testing the `returningUsersOnly` gate).
  @visibleForTesting
  static bool get isNewUserSessionForTesting => _isNewUserSession;

  /// Resets the SDK state (for testing).
  @visibleForTesting
  static void resetForTesting() {
    _configuration = null;
    _networkClient = null;
    _secureStorage = null;
    _preferencesStorage = null;
    _streakEngine = null;
    _cachedGiveaway = null;
    _cachedSdkConfigRaw = null;
    _cachedSdkConfig = null;
    _cachedClaimedToday = null;
    _cachedStreakDay = null;
    _cachedEmailConsent = null;
    _cachedAdoptionPending = null;
    _cachedPrizeClaimPending = false;
    _coldStartAutoPresentDeferred = false;
    _cachedOptedOut = false;
    _cachedOptedOutUntil = null;
    clockForTesting = null;
    _isRegistering = false;
    _registrationCompleter = null;
    _isNewUserSession = false;
    _bootRetryPending = false;
    _isSuspended = false;
    _isPresenting = false;
    _autoOpenHeld = false;
    networkClientForTesting = null;
    secureStorageForTesting = null;
    _userDismissedExperience = false;
    _autoPresentRetries = 0;
    _offlineCoordinator?.shutdown();
    _offlineCoordinator = null;
    _offlineAnalytics = null;
    onOfflineClaimRecovered = null;
    OfflineState.isOnline = true;
    if (_lifecycleObserver != null) {
      WidgetsBinding.instance.removeObserver(_lifecycleObserver!);
      _lifecycleObserver = null;
    }
  }
}

/// Observes app lifecycle to re-attempt the once-a-day auto-present when the
/// app returns to the foreground (mirrors iOS `didBecomeActiveNotification`).
class _AvafliLifecycleObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(Avafli.handleAppResumed());
    }
  }
}
