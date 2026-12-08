// 3.3.11: inside the real experience the drawer (a) is content-sized on the
// status screens — the 300pt floor, not 90% of the screen — and (b) glides
// between the heights two screens want (AnimatedSize, 320ms ease-out,
// anchored at the bottom) instead of snapping; (c) the glide is off under
// MediaQuery.disableAnimations.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:avafli_sdk/src/network/api_request.dart';
import 'package:avafli_sdk/src/network/network_client.dart';
import 'package:avafli_sdk/src/network/avafli_api.dart';
import 'package:avafli_sdk/src/storage/preferences_storage.dart';
import 'package:avafli_sdk/src/storage/secure_storage.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_components.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_effects.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_experience.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_screens.dart';
import 'package:avafli_sdk/avafli_sdk.dart';

/// The status call hangs until the test completes it, so the loading
/// skeleton is on screen for as long as the test needs.
class _HeldNetworkClient implements NetworkClient {
  final Completer<GetActiveGiveawayResponse> status = Completer();

  @override
  Future<T> send<T>(ApiRequest<T> request) async {
    if (request is GetActiveGiveawayRequest) {
      return await status.future as T;
    }
    throw const AvafliException(AvafliError.networkError);
  }

  @override
  void setAuthToken(String? token) {}

  @override
  void setRefreshHandler(Future<String?> Function() handler) {}
}

class _RegisteredSecureStorage extends SecureStorage {
  @override
  Future<String?> getUserUuid() async => 'uuid-cached';
}

const double _screenHeight = 800;

Widget _experience(NetworkClient client, PreferencesStorage prefs,
    {bool disableAnimations = false, ValueNotifier<double>? keyboard}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    home: ValueListenableBuilder<double>(
      valueListenable: keyboard ?? ValueNotifier(0),
      builder: (context, inset, _) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
          viewInsets: EdgeInsets.only(bottom: inset),
        ),
        child: AvafliV2Experience(
          configuration: const AvafliConfiguration(
            apiKey: 'winr_test_key',
            bundleId: 'com.example.test',
            user: AvafliUser(id: 'user-1'),
          ),
          networkClient: client,
          secureStorage: _RegisteredSecureStorage(),
          preferencesStorage: prefs,
          streakEngine: StreakEngine(),
        ),
      ),
    ),
  );
}

Future<void> _loadRealFonts() async {
  final inter = FontLoader('packages/avafli_sdk/Inter');
  for (final file in [
    'inter-v20-latin-regular.ttf',
    'inter-v20-latin-700.ttf',
    'inter-v20-latin-900.ttf',
  ]) {
    inter.addFont(rootBundle.load('assets/fonts/$file'));
  }
  await inter.load();
}

/// The drawer's visible box: the AnimatedSize on the sheet.
Rect _drawerRect(WidgetTester tester) =>
    tester.getRect(find.byType(AnimatedSize));

/// Lets the slide-in spring finish.
Future<void> _slideIn(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(_loadRealFonts);

  late PreferencesStorage prefs;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = PreferencesStorage();
    // A cold open: no cached giveaway, so the loading skeleton shows first.
  });

  void sizeScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(393, _screenHeight);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  testWidgets(
      'the sheet carries a bottom-anchored AnimatedSize at the web timing',
      (tester) async {
    sizeScreen(tester);
    final client = _HeldNetworkClient();
    await tester.pumpWidget(_experience(client, prefs));
    await tester.pump();

    final sheet = tester.widget<AnimatedSize>(find.byType(AnimatedSize));
    expect(sheet.duration, const Duration(milliseconds: 320));
    expect(sheet.duration, avafliV2DrawerResizeDuration);
    expect(sheet.curve, Curves.easeOutCubic);
    expect(sheet.alignment, Alignment.bottomCenter);
    // The sheet is inside the rounded clip, so corners stay rounded mid-glide.
    expect(
        find.ancestor(
            of: find.byType(AnimatedSize), matching: find.byType(ClipRRect)),
        findsOneWidget);

    client.status
        .completeError(const AvafliException(AvafliError.geographyNotAllowed));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
      'loading skeleton → status screen: the drawer glides from the '
      'skeleton height to the 300pt floor, never 90% of the screen',
      (tester) async {
    sizeScreen(tester);
    final client = _HeldNetworkClient();
    await tester.pumpWidget(_experience(client, prefs));
    await tester.pump();
    await _slideIn(tester);

    expect(find.byType(AvafliV2LoadingView), findsOneWidget);
    final skeleton = _drawerRect(tester).height;
    expect(skeleton, lessThan(_screenHeight * 0.90 - 1),
        reason: 'the skeleton is content-sized, not the cap');
    expect(skeleton, greaterThan(AvafliV2CenterState.minHeight + 50));

    // The backend answers: this region is not eligible.
    client.status
        .completeError(const AvafliException(AvafliError.geographyNotAllowed));
    await tester.pump(); // phase → geoBlocked; AnimatedSize starts
    await tester.pump(); // first animated frame
    expect(find.byType(AvafliV2GeoBlockedView), findsOneWidget);
    final atStart = _drawerRect(tester).height;
    expect(atStart, closeTo(skeleton, 1),
        reason: 'the glide starts from the previous height');

    await tester.pump(const Duration(milliseconds: 160));
    final midway = _drawerRect(tester).height;
    expect(midway, lessThan(skeleton - 1));
    expect(midway, greaterThan(AvafliV2CenterState.minHeight + 1),
        reason: 'halfway through the drawer is between the two heights');

    await tester.pump(const Duration(milliseconds: 400));
    final settled = _drawerRect(tester);
    expect(settled.height, closeTo(AvafliV2CenterState.minHeight, 0.5),
        reason: 'the status screen sits on its floor, not the 90% cap');
    expect(settled.bottom, closeTo(_screenHeight, 0.5),
        reason: 'anchored to the bottom of the screen');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('MediaQuery.disableAnimations turns the glide off',
      (tester) async {
    sizeScreen(tester);
    final client = _HeldNetworkClient();
    await tester
        .pumpWidget(_experience(client, prefs, disableAnimations: true));
    await tester.pump();
    await _slideIn(tester);

    // No AnimatedSize on the sheet at all (it cannot take a zero duration);
    // the sheet is the rounded clip's direct content.
    expect(find.byType(AnimatedSize), findsNothing);
    expect(find.byType(AvafliV2LoadingView), findsOneWidget);

    client.status
        .completeError(const AvafliException(AvafliError.geographyNotAllowed));
    await tester.pump();
    await tester.pump();
    final sheet = tester.getRect(find.byType(ClipRRect).first);
    expect(sheet.height, closeTo(AvafliV2CenterState.minHeight, 0.5),
        reason: 'snaps straight to the new height');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
      'email form: the keyboard shrinks the cap and the field, checkboxes '
      'and CTA stay clear of it; closing it returns the drawer to content '
      'height', (tester) async {
    sizeScreen(tester);
    final client = _HeldNetworkClient();
    final keyboard = ValueNotifier<double>(0);
    addTearDown(keyboard.dispose);
    await tester.pumpWidget(_experience(client, prefs, keyboard: keyboard));
    await tester.pump();
    // A fresh device with no email on file → the capture form.
    client.status.complete(const GetActiveGiveawayResponse(
      giveaway: Giveaway(
        id: 'g1',
        title: 'Test Giveaway',
        period: GiveawayPeriod.monthly,
        maxDailyBaseEntries: 300,
        doublingEnabled: false,
        streakConfig: StreakConfig(),
        streakLadder: [10, 30, 60, 130, 240, 300, 500],
        prizeDescription: '',
        prizeValue: 1000,
        rulesUrl: 'https://example.com/rules',
      ),
      claimedToday: false,
      streakDay: 1,
      totalEntries: 0,
      weeklyCurrent: 1,
      monthlyCurrent: 1,
      emailConsentStatus: false,
    ));
    await _slideIn(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AvafliV2CaptureView), findsOneWidget);

    final atRest = _drawerRect(tester).height;
    expect(atRest, lessThan(_screenHeight * 0.90 - 1),
        reason: 'content-sized at rest');
    expect(atRest, greaterThan(400));

    // The keyboard opens (300pt). The resizing Scaffold leaves 500pt; the
    // cap is 90% of that and the whole drawer sits above the keyboard.
    const inset = 300.0;
    keyboard.value = inset;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final withKeyboard = _drawerRect(tester);
    expect(withKeyboard.height, closeTo((_screenHeight - inset) * 0.90, 0.5),
        reason: 'grows to the (shrunken) cap while the form needs the room');
    expect(withKeyboard.bottom, lessThanOrEqualTo(_screenHeight - inset + 0.5));

    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(TextField)).bottom,
        lessThanOrEqualTo(_screenHeight - inset + 0.5),
        reason: 'the focused field is clear of the keyboard');
    for (final f in [
      find.byType(AvafliV2PillButton),
      find.text(avafliV2DefaultAgeGateText),
      find.text(avafliV2DefaultMarketingConsentText),
    ]) {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      expect(tester.getRect(f).bottom,
          lessThanOrEqualTo(_screenHeight - inset + 0.5));
    }

    // The keyboard closes: back to content height.
    keyboard.value = 0;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_drawerRect(tester).height, closeTo(atRest, 1));
    await tester.pump(const Duration(seconds: 1));
  });
}
