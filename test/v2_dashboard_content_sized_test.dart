// 3.3.5: the dashboard is content-sized — header + card + rail + come-back
// strip + pinned footer — and shrinks (scrolls) under a shorter cap with the
// footer still pinned at the bottom.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_components.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_screens.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_theme.dart';

Future<void> _loadRealFonts() async {
  final inter = FontLoader('packages/avafli_sdk/Inter');
  for (final file in ['inter-v20-latin-regular.ttf', 'inter-v20-latin-700.ttf', 'inter-v20-latin-900.ttf']) {
    inter.addFont(rootBundle.load('assets/fonts/$file'));
  }
  await inter.load();
}

Widget _drawer(double cap) => MaterialApp(
      home: Material(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: cap, maxWidth: 393),
            child: AvafliV2DashboardView(
              accent: AvafliV2Accent(null).color,
              logoUrl: null,
              rulesUrl: null,
              giveaway: null,
              streakDay: 2,
              totalEntries: 1870,
              entriesToday: 20,
              ladder: const [10, 20, 30, 40, 50, 60, 70],
              claimedToday: true,
              onInfo: () {},
              onClose: () {},
            ),
          ),
        ),
      ),
    );

/// The come-back bar arms a toast-hold timer; dispose the tree and let it run out.
Future<void> _flush(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 30));
}

void main() {
  setUpAll(_loadRealFonts);

  testWidgets('tall screen: the dashboard is exactly content height, footer flush at its bottom', (tester) async {
    await tester.pumpWidget(_drawer(1200));
    await tester.pump();
    final view = tester.getRect(find.byType(AvafliV2DashboardView));
    final pill = tester.getRect(find.byType(AvafliV2PillButton));
    expect(view.height, lessThan(1000)); // not the cap
    expect(view.height, greaterThan(500));
    expect(view.bottom - pill.bottom, lessThan(60)); // pill + legal row + 24 only
    await _flush(tester);
  });

  testWidgets('short screen: the dashboard takes the cap, GOT IT still pinned and visible', (tester) async {
    await tester.pumpWidget(_drawer(520));
    await tester.pump();
    final view = tester.getRect(find.byType(AvafliV2DashboardView));
    final pill = tester.getRect(find.byType(AvafliV2PillButton));
    expect(view.height, closeTo(520, 0.5));
    expect(pill.bottom, lessThanOrEqualTo(view.bottom));
    expect(pill.top, greaterThan(view.top));
    await _flush(tester);
  });
}
