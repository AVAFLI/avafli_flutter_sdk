// 3.4.0: haptic feedback — the one switch, and which kind fires for which
// gesture or outcome. Tests capture through AvafliHaptics.sink; the platform
// channel is never reached (the sink takes the call, and off iOS/Android the
// module is a no-op anyway).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:avafli_sdk/avafli_sdk.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_haptics.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_components.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_svg_icon.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_screens.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_theme.dart';

const String _ageLabel = 'I confirm I am 18 years of age or older';

Future<void> _loadRealFonts() async {
  final inter = FontLoader('packages/avafli_sdk/Inter');
  for (final file in [
    'inter-v20-latin-regular.ttf',
    'inter-v20-latin-500.ttf',
    'inter-v20-latin-600.ttf',
    'inter-v20-latin-700.ttf',
    'inter-v20-latin-800.ttf',
    'inter-v20-latin-900.ttf',
  ]) {
    inter.addFont(rootBundle.load('assets/fonts/$file'));
  }
  await inter.load();
}

Widget _host(Widget child) => MaterialApp(
      home: Material(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 1200, maxWidth: 393),
            child: child,
          ),
        ),
      ),
    );

void main() {
  setUpAll(_loadRealFonts);

  final accent = AvafliV2Accent(null).color;
  late List<AvafliHapticKind> fired;
  late List<MethodCall> platformCalls;

  setUp(() {
    fired = [];
    platformCalls = [];
    AvafliHaptics.enabled = true;
    AvafliHaptics.sink = fired.add;
  });
  tearDown(() {
    AvafliHaptics.sink = null;
    AvafliHaptics.enabled = true;
  });

  /// Records any HapticFeedback.* call that would reach the platform.
  void watchPlatform(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
  }

  group('AvafliOptions.hapticsEnabled', () {
    test('defaults to true and copies', () {
      expect(const AvafliOptions().hapticsEnabled, isTrue);
      expect(
          const AvafliOptions(hapticsEnabled: false).hapticsEnabled, isFalse);
      expect(
          const AvafliOptions().copyWith(hapticsEnabled: false).hapticsEnabled,
          isFalse);
      expect(
          const AvafliOptions(hapticsEnabled: false).copyWith().hapticsEnabled,
          isFalse);
    });
  });

  group('AvafliHaptics', () {
    test('every kind reaches the sink', () {
      for (final kind in AvafliHapticKind.values) {
        AvafliHaptics.perform(kind);
      }
      expect(fired, AvafliHapticKind.values);
    });

    test('enabled == false silences everything, sink included', () {
      AvafliHaptics.enabled = false;
      for (final kind in AvafliHapticKind.values) {
        AvafliHaptics.perform(kind);
      }
      expect(fired, isEmpty);
    });

    test('tapping wraps a handler: haptic first, then the handler', () {
      final order = <String>[];
      AvafliHaptics.sink = (k) => order.add('haptic:$k');
      final wrapped = AvafliHaptics.tapping(() => order.add('handler'));
      wrapped!();
      expect(order, ['haptic:AvafliHapticKind.tap', 'handler']);
      expect(AvafliHaptics.tapping(null), isNull,
          reason: 'a disabled gesture stays disabled');
      final select = AvafliHaptics.tapping(() {}, AvafliHapticKind.select)!
        ..call();
      expect(select, isNotNull);
      expect(order.last, 'haptic:AvafliHapticKind.select');
    });

    testWidgets('with a sink the platform channel is never touched',
        (tester) async {
      watchPlatform(tester);
      AvafliHaptics.perform(AvafliHapticKind.celebrate);
      await tester.pump(AvafliHaptics.celebrateGap * 2);
      expect(fired, [AvafliHapticKind.celebrate]);
      expect(platformCalls, isEmpty);
    });

    testWidgets('without a sink, off iOS/Android, still no platform call',
        (tester) async {
      // The test VM runs on the host OS, where there is no haptic engine —
      // the module must not reach for the channel there.
      watchPlatform(tester);
      AvafliHaptics.sink = null;
      AvafliHaptics.perform(AvafliHapticKind.tap);
      await tester.pump();
      expect(platformCalls, isEmpty);
    });
  });

  group('kinds per gesture', () {
    testWidgets('a pill tap is a tap; a disabled or busy pill is silent',
        (tester) async {
      var taps = 0;
      Widget pill({bool enabled = true, bool loading = false}) => _host(
            AvafliV2PillButton(
              accent: accent,
              title: 'GO',
              enabled: enabled,
              isLoading: loading,
              onTap: () => taps++,
            ),
          );
      await tester.pumpWidget(pill());
      await tester.tap(find.byType(AvafliV2PillButton));
      expect(taps, 1);
      expect(fired, [AvafliHapticKind.tap]);

      await tester.pumpWidget(pill(enabled: false));
      await tester.tap(find.byType(AvafliV2PillButton), warnIfMissed: false);
      await tester.pumpWidget(pill(loading: true));
      await tester.tap(find.byType(AvafliV2PillButton), warnIfMissed: false);
      expect(taps, 1);
      expect(fired, [AvafliHapticKind.tap]);
    });

    testWidgets('the header icon buttons (?, close, back) are taps',
        (tester) async {
      var info = 0, close = 0, back = 0;
      await tester.pumpWidget(_host(AvafliV2Header(
        logoUrl: null,
        onInfo: () => info++,
        onClose: () => close++,
      )));
      await tester.tap(find.text('?'));
      await tester.tap(find.byType(AvafliV2BrandIcon));
      expect(info, 1);
      expect(close, 1);
      expect(fired, [AvafliHapticKind.tap, AvafliHapticKind.tap]);

      fired.clear();
      await tester.pumpWidget(_host(AvafliV2Header(
        logoUrl: null,
        showsBack: true,
        onBack: () => back++,
        onInfo: () => info++,
        onClose: () => close++,
      )));
      await tester.tap(find.byIcon(Icons.chevron_left));
      expect(back, 1);
      expect(fired, [AvafliHapticKind.tap]);
    });

    testWidgets('consent checkboxes click (select)', (tester) async {
      await tester.pumpWidget(_host(AvafliV2CaptureView(
        accent: accent,
        logoUrl: null,
        rulesUrl: null,
        giveaway: null,
        isSubmitting: false,
        onSubmit: (_, {required ageConfirmed, required marketingConsent}) {},
        onInfo: () {},
        onClose: () {},
      )));
      await tester.tap(find.text(_ageLabel));
      await tester.pump();
      expect(fired, [AvafliHapticKind.select]);
    });

    testWidgets(
        'code screen: resend and paste are taps, a failed check is an error',
        (tester) async {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.hasStrings') return {'value': true};
        if (call.method == 'Clipboard.getData') return {'text': '654321'};
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      Widget code({bool verifying = false, String? error}) =>
          _host(AvafliV2CodeEntryView(
            accent: accent,
            logoUrl: null,
            rulesUrl: null,
            email: 'a@b.c',
            isVerifying: verifying,
            errorText: error,
            onSubmit: (_) {},
            onResend: () {},
            onInfo: () {},
            onClose: () {},
          ));
      await tester.pumpWidget(code());
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('code-resend')));
      expect(fired, [AvafliHapticKind.tap]);
      await tester.tap(find.byKey(const ValueKey('code-paste')));
      await tester.pump();
      expect(fired, [AvafliHapticKind.tap, AvafliHapticKind.tap]);

      fired.clear();
      await tester.pumpWidget(code(verifying: true));
      await tester.pumpWidget(code(error: 'Wrong code'));
      await tester.pump();
      expect(fired, [AvafliHapticKind.error]);
    });

    testWidgets('haptics still reach the sink under disableAnimations',
        (tester) async {
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: _host(AvafliV2PillButton(
          accent: accent,
          title: 'GO',
          onTap: () {},
        )),
      ));
      await tester.tap(find.byType(AvafliV2PillButton));
      expect(fired, [AvafliHapticKind.tap]);
    });
  });
}
