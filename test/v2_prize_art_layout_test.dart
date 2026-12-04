// Publisher prize art is shown WHOLE (mirrors web SDK 3.3.3): stats strip
// above it, the art at 3:1 with nothing over it, the headline in a band below.
// The bundled default art keeps the 200pt full-bleed overlay card.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_components.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_theme.dart';

Widget _card(String? url) => MaterialApp(
      home: Material(
        child: Center(
          child: SizedBox(
            width: 331,
            child: AvafliV2PrizeCard(
              accent: AvafliV2Accent(null).color,
              streakDay: 1,
              totalEntries: 1850,
              prizeImageUrl: url,
              prizeValue: 300,
              prizeDescription: '25,000 GEMS',
            ),
          ),
        ),
      ),
    );

Future<void> _loadRealFonts() async {
  final inter = FontLoader('packages/avafli_sdk/Inter');
  for (final file in ['inter-v20-latin-regular.ttf', 'inter-v20-latin-700.ttf', 'inter-v20-latin-900.ttf']) {
    inter.addFont(rootBundle.load('assets/fonts/$file'));
  }
  await inter.load();
}

void main() {
  setUpAll(_loadRealFonts);

  testWidgets('publisher art sits whole between the stats strip and the headline band', (tester) async {
    await tester.pumpWidget(_card('https://example.com/prize.png'));
    final card = tester.getRect(find.byType(AvafliV2PrizeCard));
    final art = tester.getRect(find.byType(AspectRatio));
    expect(art.width, card.width);
    expect(art.height, closeTo(card.width / 3, 0.5));
    expect(art.top - card.top, 46); // directly under the stats strip
    final title = tester.getRect(find.text('Win 25,000 GEMS'));
    expect(title.top, greaterThanOrEqualTo(art.bottom)); // headline never over the art
    expect(card.bottom, greaterThan(title.bottom));
  });

  testWidgets('default art keeps the 200pt full-bleed card', (tester) async {
    await tester.pumpWidget(_card(null));
    expect(tester.getSize(find.byType(AvafliV2PrizeCard)).height, 200);
    expect(find.byType(AspectRatio), findsNothing);
  });
}
