// 3.4.0: the verification code screen.
//
//   * Clipboard code extraction (pure).
//   * "Paste code" is offered only when the clipboard holds text; tapping it
//     reads the clipboard, fills the field with the 6 digits found and
//     submits; nothing usable shows a short inline note.
//   * The busy state: VERIFY dims, shows a spinner beside "CHECKING…" and
//     ignores taps; the field takes no edits but keeps focus; "Send a new
//     code" is locked while a check or a resend is in flight.
//   * Typing: digits only, one auto-submit at six digits, a pasted "123 456"
//     lands as 123456 and submits, a wrong code clears the digits (the error
//     copy stays) and buzzes.
//   * The screen stays content-sized with the paste button in it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_haptics.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_components.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_screens.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_strings.dart';
import 'package:avafli_sdk/src/ui/v2/avafli_v2_theme.dart';

Future<void> _loadRealFonts() async {
  final inter = FontLoader('packages/avafli_sdk/Inter');
  for (final file in [
    'inter-v20-latin-regular.ttf',
    'inter-v20-latin-700.ttf',
    'inter-v20-latin-800.ttf',
    'inter-v20-latin-900.ttf',
  ]) {
    inter.addFont(rootBundle.load('assets/fonts/$file'));
  }
  await inter.load();
}

/// Hosts [child] the way the experience's drawer does: bottom-anchored, loose
/// height up to [cap], 393 wide.
Widget _drawer(Widget child, {double cap = 1200}) => MaterialApp(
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

/// Answers the platform clipboard calls the screen makes.
void _mockClipboard(WidgetTester tester, {required String? text}) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      switch (call.method) {
        case 'Clipboard.hasStrings':
          return <String, dynamic>{'value': text != null && text.isNotEmpty};
        case 'Clipboard.getData':
          return text == null ? null : <String, dynamic>{'text': text};
      }
      return null;
    },
  );
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));
}

void main() {
  setUpAll(_loadRealFonts);

  final accent = AvafliV2Accent(null).color;
  late List<AvafliHapticKind> haptics;

  setUp(() {
    haptics = [];
    AvafliHaptics.enabled = true;
    AvafliHaptics.sink = haptics.add;
  });
  tearDown(() {
    AvafliHaptics.sink = null;
    AvafliHaptics.enabled = true;
  });

  Widget code({
    bool isVerifying = false,
    bool isResendingCode = false,
    String? errorText,
    void Function(String)? onSubmit,
    VoidCallback? onResend,
  }) =>
      AvafliV2CodeEntryView(
        accent: accent,
        logoUrl: null,
        rulesUrl: null,
        email: 'test@example.com',
        isVerifying: isVerifying,
        isResendingCode: isResendingCode,
        errorText: errorText,
        onSubmit: onSubmit ?? (_) {},
        onResend: onResend ?? () {},
        onInfo: () {},
        onClose: () {},
      );

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(393, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_drawer(child));
    await tester.pump(); // clipboard answer
  }

  group('avafliExtractVerificationCode', () {
    test('a bare six-digit run', () {
      expect(avafliExtractVerificationCode('482913'), '482913');
      expect(avafliExtractVerificationCode('Your code is 482913.'), '482913');
    });

    test('spaces or dashes between digit groups are joined', () {
      expect(avafliExtractVerificationCode('Your code is 123 456'), '123456');
      expect(avafliExtractVerificationCode('123-456'), '123456');
      expect(avafliExtractVerificationCode('12 34 56'), '123456');
    });

    test('the first six-digit run wins', () {
      expect(avafliExtractVerificationCode('ref 111111 then 222222'), '111111');
    });

    test('longer numbers, short numbers and empty text yield nothing', () {
      expect(avafliExtractVerificationCode('call 555-123-4567'), isNull);
      expect(avafliExtractVerificationCode('1234567'), isNull);
      expect(avafliExtractVerificationCode('12345'), isNull);
      expect(avafliExtractVerificationCode('no digits here'), isNull);
      expect(avafliExtractVerificationCode(''), isNull);
      expect(avafliExtractVerificationCode(null), isNull);
    });
  });

  group('paste code', () {
    testWidgets('hidden when the clipboard has no text', (tester) async {
      _mockClipboard(tester, text: null);
      await pump(tester, code());
      expect(find.byKey(const ValueKey('code-paste')), findsNothing);
    });

    testWidgets('shown when the clipboard has text; tap fills and submits',
        (tester) async {
      _mockClipboard(tester, text: 'Your code is 123 456');
      final submitted = <String>[];
      await pump(tester, code(onSubmit: submitted.add));

      final paste = find.byKey(const ValueKey('code-paste'));
      expect(paste, findsOneWidget);
      expect(find.text(AvafliV2Strings.codePaste), findsOneWidget);

      await tester.tap(paste);
      await tester.pump();

      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '123456');
      expect(submitted, ['123456']);
      expect(haptics, [AvafliHapticKind.tap],
          reason: 'tap fires on the gesture');
    });

    testWidgets('clipboard text without a code shows the note for a moment',
        (tester) async {
      _mockClipboard(tester, text: 'see you at 5');
      final submitted = <String>[];
      await pump(tester, code(onSubmit: submitted.add));

      await tester.tap(find.byKey(const ValueKey('code-paste')));
      await tester.pump();

      expect(find.byKey(const ValueKey('code-clipboard-note')), findsOneWidget);
      expect(find.text(AvafliV2Strings.codeClipboardEmpty), findsOneWidget);
      expect(find.byKey(const ValueKey('code-paste')), findsNothing,
          reason: 'the note takes the paste slot');
      expect(submitted, isEmpty);

      await tester.pump(
          avafliV2CodeClipboardNoteHold + const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('code-clipboard-note')), findsNothing);
      expect(find.byKey(const ValueKey('code-paste')), findsOneWidget);
    });

    testWidgets('the screen is still content-sized with the paste button',
        (tester) async {
      _mockClipboard(tester, text: '123456');
      await pump(tester, code());

      final view = tester.getRect(find.byType(AvafliV2CodeEntryView));
      final field = tester.getRect(find.byType(TextField));
      final paste = tester.getRect(find.byKey(const ValueKey('code-paste')));
      final pill = tester.getRect(find.byType(AvafliV2PillButton));
      final resend = tester
          .getRect(find.textContaining('Send a new code', findRichText: true));
      final links = tester.getRect(find.byType(AvafliV2LegalLinks));
      final powered = tester.getRect(find.text(AvafliV2Strings.poweredBy));

      expect(view.height, lessThan(800), reason: 'not the cap');
      expect(paste.top, greaterThan(field.bottom));
      expect(pill.top, greaterThan(paste.bottom));
      expect(links.top - resend.bottom, closeTo(24, 1));
      expect(view.bottom - powered.bottom, closeTo(24, 1));
    });
  });

  group('busy state', () {
    testWidgets(
        'VERIFY dims, shows a spinner beside CHECKING… and ignores taps; '
        'the field takes no edits; resend is locked', (tester) async {
      _mockClipboard(tester, text: '123456');
      final submitted = <String>[];
      var resends = 0;
      Widget build(bool busy) => code(
            isVerifying: busy,
            onSubmit: submitted.add,
            onResend: () => resends++,
          );
      await pump(tester, build(false));
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pump();
      expect(submitted, ['123456']);
      haptics.clear();

      await tester.pumpWidget(_drawer(build(true)));
      await tester.pump();

      final pill =
          tester.widget<AvafliV2PillButton>(find.byType(AvafliV2PillButton));
      expect(pill.isInert, isTrue);
      expect(pill.isLoading, isTrue);
      expect(
          find.descendant(
              of: find.byType(AvafliV2PillButton),
              matching: find.byType(CircularProgressIndicator)),
          findsOneWidget);
      expect(find.text(AvafliV2Strings.codeChecking), findsOneWidget);
      expect(find.text('VERIFY'), findsNothing);
      final dim = tester.widget<Opacity>(find
          .ancestor(
              of: find.text(AvafliV2Strings.codeChecking),
              matching: find.byType(Opacity))
          .first);
      expect(dim.opacity, lessThan(1));

      await tester.tap(find.byType(AvafliV2PillButton), warnIfMissed: false);
      await tester.pump();
      expect(submitted, ['123456'], reason: 'a busy pill ignores taps');

      // Edits are refused; focus stays.
      final field = find.byType(TextField);
      await tester.enterText(field, '9');
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, '123456');
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);

      // Resend and paste are locked.
      await tester.tap(find.byKey(const ValueKey('code-resend')),
          warnIfMissed: false);
      await tester.tap(find.byKey(const ValueKey('code-paste')),
          warnIfMissed: false);
      await tester.pump();
      expect(resends, 0);
      expect(haptics, isEmpty, reason: 'locked controls make no sound');
    });

    testWidgets('"Send a new code" is locked while a resend is in flight',
        (tester) async {
      _mockClipboard(tester, text: null);
      var resends = 0;
      await pump(
          tester, code(isResendingCode: true, onResend: () => resends++));
      await tester.tap(find.byKey(const ValueKey('code-resend')));
      await tester.pump();
      expect(resends, 0);

      await tester.pumpWidget(_drawer(code(onResend: () => resends++)));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('code-resend')));
      await tester.pump();
      expect(resends, 1);
      expect(haptics, [AvafliHapticKind.tap]);
    });
  });

  group('typing', () {
    testWidgets('digits only, numeric keyboard, done action, autofocus',
        (tester) async {
      _mockClipboard(tester, text: null);
      await pump(tester, code());
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.keyboardType, TextInputType.number);
      expect(field.textInputAction, TextInputAction.done);
      expect(field.autofocus, isTrue);
      expect(field.autofillHints, contains(AutofillHints.oneTimeCode));
      expect(find.byType(AutofillGroup), findsOneWidget);
      expect(field.focusNode!.hasFocus, isTrue);

      await tester.enterText(find.byType(TextField), '12a3');
      await tester.pump();
      expect(field.controller!.text, '123');
    });

    testWidgets('auto-submits once at six digits; re-arms after an edit',
        (tester) async {
      _mockClipboard(tester, text: null);
      final submitted = <String>[];
      await pump(tester, code(onSubmit: submitted.add));
      final field = find.byType(TextField);

      await tester.enterText(field, '12345');
      await tester.pump();
      expect(submitted, isEmpty);
      await tester.enterText(field, '123456');
      await tester.pump();
      expect(submitted, ['123456']);

      // Same six digits again (an IME echo) — no second submit.
      await tester.enterText(field, '123456');
      await tester.pump();
      expect(submitted, ['123456']);

      // Edit and complete again — submits again.
      await tester.enterText(field, '12345');
      await tester.enterText(field, '123457');
      await tester.pump();
      expect(submitted, ['123456', '123457']);
    });

    testWidgets('a pasted "123 456" lands as 123456 and submits',
        (tester) async {
      _mockClipboard(tester, text: null);
      final submitted = <String>[];
      await pump(tester, code(onSubmit: submitted.add));
      await tester.enterText(find.byType(TextField), '123 456');
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '123456');
      expect(submitted, ['123456']);
    });

    testWidgets('a wrong code clears the digits, keeps the error and buzzes',
        (tester) async {
      _mockClipboard(tester, text: null);
      await pump(tester, code());
      await tester.enterText(find.byType(TextField), '123456');
      await tester.pump();

      await tester.pumpWidget(_drawer(code(isVerifying: true)));
      await tester.pump();
      expect(haptics, isEmpty);

      await tester
          .pumpWidget(_drawer(code(errorText: AvafliV2Strings.codeIncorrect)));
      await tester.pump();

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '');
      expect(field.focusNode!.hasFocus, isTrue);
      expect(find.text(AvafliV2Strings.codeIncorrect), findsOneWidget);
      expect(haptics, [AvafliHapticKind.error]);
    });

    testWidgets('a resend failure (no check in flight) keeps the digits',
        (tester) async {
      _mockClipboard(tester, text: null);
      await pump(tester, code());
      await tester.enterText(find.byType(TextField), '1234');
      await tester.pump();
      await tester.pumpWidget(
          _drawer(code(errorText: AvafliV2Strings.codeResendFailed)));
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '1234');
      expect(haptics, isEmpty);
    });
  });
}
