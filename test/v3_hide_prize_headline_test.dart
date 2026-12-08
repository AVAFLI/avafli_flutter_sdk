// 3.3.9: `hidePrizeHeadline` — art flagged in the admin as already carrying
// the prize text drops the headline band on the dashboard prize card (stats
// strip + whole 3:1 art only). Mirrors web SDK 3.3.8.
//
// The flag only ever arrives as `true`, only with a prizeImageUrl, and the
// caller must keep the headline whenever a sponsor-of-record line has to show.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:avafli_sdk/src/domain/giveaway.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_components.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_screens.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_theme.dart';

Map<String, dynamic> _json({bool? hide}) => {
      'id': 'g1',
      'title': 'Test',
      'period': 'monthly',
      'maxDailyBaseEntries': 300,
      'doublingEnabled': false,
      'streakConfig': <String, dynamic>{},
      'prizeDescription': '25,000 GEMS',
      'prizeValue': 300,
      'prizeImageUrl': 'https://example.com/prize.png',
      if (hide != null) 'hidePrizeHeadline': hide,
    };

Widget _card({
  String? url = 'https://example.com/prize.png',
  bool hideHeadline = false,
  String? disclosure,
  String description = '25,000 GEMS',
}) =>
    MaterialApp(
      home: Material(
        child: Center(
          child: SizedBox(
            width: 331,
            child: AvafliV2PrizeCard(
              accent: AvafliV2Accent(null).color,
              streakDay: 3,
              totalEntries: 1850,
              prizeImageUrl: url,
              prizeValue: 300,
              prizeDescription: description,
              sponsorDisclosure: disclosure,
              hideHeadline: hideHeadline,
            ),
          ),
        ),
      ),
    );

/// Real Inter faces so the stats strip measures like production (the Ahem
/// test font is far wider and overflows the strip at 331pt).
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

void main() {
  setUpAll(_loadRealFonts);

  group('Giveaway.hidePrizeHeadline', () {
    test('true when the backend sends true', () {
      expect(Giveaway.fromJson(_json(hide: true)).hidePrizeHeadline, isTrue);
    });

    test('false when absent (every pre-3.3.9 payload)', () {
      expect(Giveaway.fromJson(_json()).hidePrizeHeadline, isFalse);
    });

    test('false for anything that is not the boolean true', () {
      expect(Giveaway.fromJson(_json(hide: false)).hidePrizeHeadline, isFalse);
      final j = _json()..['hidePrizeHeadline'] = 'true';
      expect(Giveaway.fromJson(j).hidePrizeHeadline, isFalse);
    });

    test('round-trips through toJson/fromJson (the on-device cache)', () {
      final on = Giveaway.fromJson(_json(hide: true));
      final onAgain =
          Giveaway.fromJson(jsonDecode(jsonEncode(on.toJson())));
      expect(onAgain.hidePrizeHeadline, isTrue);

      final off = Giveaway.fromJson(_json());
      final offJson = off.toJson();
      expect(offJson.containsKey('hidePrizeHeadline'), isFalse);
      expect(Giveaway.fromJson(jsonDecode(jsonEncode(offJson)))
          .hidePrizeHeadline, isFalse);
    });
  });

  group('AvafliV2PrizeCard.hideHeadline', () {
    testWidgets('art + hideHeadline: stats strip and whole art, no headline',
        (tester) async {
      await tester.pumpWidget(_card(hideHeadline: true));
      expect(find.text('Win 25,000 GEMS'), findsNothing);
      expect(find.text('\$300.00 VALUE!'), findsNothing);
      expect(find.text('3 DAY STREAK'), findsOneWidget);
      expect(find.text('Total Entries'), findsOneWidget);
      // The card is exactly the 46pt strip plus the 3:1 art.
      final card = tester.getRect(find.byType(AvafliV2PrizeCard));
      final art = tester.getRect(find.byType(AspectRatio));
      expect(art.top - card.top, closeTo(46, 0.01));
      expect(art.height, closeTo(card.width / 3, 0.5));
      expect(card.bottom, closeTo(art.bottom, 0.5));
    });

    testWidgets('cash prize + hideHeadline drops the cash lockup too',
        (tester) async {
      await tester.pumpWidget(_card(hideHeadline: true, description: 'Cash'));
      expect(find.text('CASH PRIZE'), findsNothing);
      expect(find.textContaining('WIN \$'), findsNothing);
    });

    testWidgets('art without the flag keeps the headline band',
        (tester) async {
      await tester.pumpWidget(_card());
      expect(find.text('Win 25,000 GEMS'), findsOneWidget);
      expect(find.text('\$300.00 VALUE!'), findsOneWidget);
    });

    testWidgets('a sponsor line keeps the headline (the line rides in it)',
        (tester) async {
      // The dashboard never passes hideHeadline with a disclosure; the card
      // itself also renders the line whenever the headline is shown.
      await tester.pumpWidget(_card(disclosure: 'Sponsored by Avafli LLC'));
      expect(find.text('Win 25,000 GEMS'), findsOneWidget);
      expect(find.text('Sponsored by Avafli LLC'), findsOneWidget);
    });

    testWidgets('bundled default art never hides the headline',
        (tester) async {
      await tester.pumpWidget(_card(url: null, hideHeadline: true));
      expect(find.text('Win 25,000 GEMS'), findsOneWidget);
      expect(tester.getSize(find.byType(AvafliV2PrizeCard)).height, 200);
    });
  });

  group('dashboard caller', () {
    Widget dashboard({String? disclosure}) => MaterialApp(
          home: Material(
            child: AvafliV2DashboardView(
              accent: AvafliV2Accent(null).color,
              logoUrl: null,
              rulesUrl: null,
              giveaway: Giveaway.fromJson({
                ..._json(hide: true),
                if (disclosure != null) 'sponsorDisclosure': disclosure,
              }),
              streakDay: 3,
              totalEntries: 100,
              entriesToday: 60,
              ladder: const [10, 30, 60, 130, 240, 300, 500],
              claimedToday: true,
              onInfo: () {},
              onClose: () {},
            ),
          ),
        );

    testWidgets('flag alone drops the headline', (tester) async {
      await tester.pumpWidget(dashboard());
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Win 25,000 GEMS'), findsNothing);
      expect(find.text('3 DAY STREAK'), findsOneWidget);
    });

    testWidgets('flag + sponsor line: the headline (and the line) stay',
        (tester) async {
      await tester.pumpWidget(dashboard(disclosure: 'Sponsored by Avafli LLC'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Win 25,000 GEMS'), findsOneWidget);
      expect(find.text('Sponsored by Avafli LLC'), findsOneWidget);
    });
  });
}
