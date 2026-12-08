// 3.3.11: ONE drawer sizing rule for every screen — the drawer is exactly
// as tall as its content, capped at 90% of the screen (the cap is the host
// constraint here), and the body scrolls under the cap. Covers the screens
// that moved over in 3.3.11: the email form, the check-your-email code screen,
// the loading skeleton and the centred status screens (300pt floor). The
// dashboard has its own test (v2_dashboard_content_sized_test.dart).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_components.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_screens.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_strings.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_theme.dart';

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

/// Hosts [child] the way the experience's drawer does: bottom-anchored, loose
/// height (min 0) up to [cap], 393 wide.
Widget _drawer(Widget child, double cap) => MaterialApp(
      home: Material(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: cap, maxWidth: 393),
            child: child,
          ),
        ),
      ),
    );

void main() {
  setUpAll(_loadRealFonts);

  final accent = AvafliV2Accent(null).color;

  Widget capture() => AvafliV2CaptureView(
        accent: accent,
        logoUrl: null,
        rulesUrl: null,
        giveaway: null,
        isSubmitting: false,
        onSubmit: (_, {required ageConfirmed, required marketingConsent}) {},
        onInfo: () {},
        onClose: () {},
      );

  Widget code() => AvafliV2CodeEntryView(
        accent: accent,
        logoUrl: null,
        rulesUrl: null,
        email: 'test@example.com',
        isVerifying: false,
        errorText: null,
        onSubmit: (_) {},
        onResend: () {},
        onInfo: () {},
        onClose: () {},
      );

  group('email capture', () {
    testWidgets(
        'tall screen: the drawer is content height, legal block under the CTA',
        (tester) async {
      tester.view.physicalSize = const Size(393, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_drawer(capture(), 1200));
      await tester.pump();

      final view = tester.getRect(find.byType(AvafliV2CaptureView));
      final cta = tester.getRect(find.byType(AvafliV2PillButton));
      final powered = tester.getRect(find.text(AvafliV2Strings.poweredBy));
      final legal = tester
          .getRect(find.textContaining('Official Rules', findRichText: true));

      expect(view.height, lessThan(1000), reason: 'not the cap');
      expect(view.height, greaterThan(500));
      // Legal sentence sits directly under the CTA (24), Powered by under it,
      // then the 24 bottom spacing — no void.
      expect(legal.top - cta.bottom, closeTo(24, 1));
      expect(powered.bottom, lessThan(view.bottom));
      expect(view.bottom - powered.bottom, closeTo(24, 1));
    });

    testWidgets('short screen: the drawer takes the cap and the body scrolls',
        (tester) async {
      tester.view.physicalSize = const Size(393, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_drawer(capture(), 520));
      await tester.pump();

      final view = tester.getRect(find.byType(AvafliV2CaptureView));
      expect(view.height, closeTo(520, 0.5));
      final scroll =
          tester.state<ScrollableState>(find.byType(Scrollable).first);
      expect(scroll.position.maxScrollExtent, greaterThan(0));
      // The CTA is reachable by scrolling.
      await tester.ensureVisible(find.byType(AvafliV2PillButton));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(AvafliV2PillButton)).bottom,
          lessThanOrEqualTo(view.bottom + 0.5));
    });
  });

  group('check-your-email code screen', () {
    testWidgets(
        'tall screen: the drawer is content height, legal links under "Send a new code"',
        (tester) async {
      tester.view.physicalSize = const Size(393, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_drawer(code(), 1200));
      await tester.pump();

      final view = tester.getRect(find.byType(AvafliV2CodeEntryView));
      final resend = tester
          .getRect(find.textContaining('Send a new code', findRichText: true));
      final links = tester.getRect(find.byType(AvafliV2LegalLinks));
      final powered = tester.getRect(find.text(AvafliV2Strings.poweredBy));

      expect(view.height, lessThan(800), reason: 'not the cap');
      expect(view.height, greaterThan(300));
      // 18 (scroll padding) + 6 under the last line; 24 under Powered by.
      expect(links.top - resend.bottom, closeTo(24, 1));
      expect(view.bottom - powered.bottom, closeTo(24, 1));
    });

    testWidgets('short screen: the drawer takes the cap, VERIFY reachable',
        (tester) async {
      tester.view.physicalSize = const Size(393, 500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_drawer(code(), 360));
      await tester.pump();

      final view = tester.getRect(find.byType(AvafliV2CodeEntryView));
      expect(view.height, closeTo(360, 0.5));
      await tester.ensureVisible(find.text('VERIFY'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('VERIFY')).bottom,
          lessThanOrEqualTo(view.bottom + 0.5));
      // The legal footer stays pinned under the scroll region.
      expect(tester.getRect(find.byType(AvafliV2LegalLinks)).bottom,
          lessThan(view.bottom));
    });
  });

  group('loading skeleton', () {
    testWidgets('is content-sized under a tall cap', (tester) async {
      await tester.pumpWidget(_drawer(const AvafliV2LoadingView(), 1200));
      await tester.pump();
      final view = tester.getRect(find.byType(AvafliV2LoadingView));
      expect(view.height, lessThan(1000));
      expect(view.height, greaterThan(500));
    });
  });

  group('status screens: 300pt floor', () {
    testWidgets(
        'nothing to show / geo-blocked / session expired sit on the floor, centred',
        (tester) async {
      final views = <Widget>[
        AvafliV2EmptyStateView(accent: accent, onClose: () {}),
        AvafliV2GeoBlockedView(accent: accent, onClose: () {}),
        AvafliV2SessionExpiredView(
            accent: accent, onRetry: () {}, onClose: () {}),
      ];
      for (final view in views) {
        await tester.pumpWidget(_drawer(view, 1200));
        await tester.pump();
        final rect = tester.getRect(find.byType(AvafliV2CenterState));
        expect(rect.height, closeTo(AvafliV2CenterState.minHeight, 0.5),
            reason: '${view.runtimeType}');
        final column = tester.getRect(find
            .descendant(
                of: find.byType(AvafliV2CenterState),
                matching: find.byType(Column))
            .first);
        expect(column.center.dy, closeTo(rect.center.dy, 1),
            reason: '${view.runtimeType} centred');
      }
    });
  });
}
