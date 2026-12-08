import 'package:avafli_sdk/src/ui/v2/avafli_v2_components.dart';
import 'package:flutter_test/flutter_test.dart';

/// 3.4.1: the winner splash ("You've won: …") and the share line
/// ("I just won … in …!") take the prize NAME, not the capture strip's
/// "Win a …" headline.
void main() {
  group('avafliV2PrizeName', () {
    test('strips a leading "Win " only', () {
      expect(avafliV2PrizeName('Win a Trip to Italy'), 'a Trip to Italy');
      expect(avafliV2PrizeName('WIN 15,000 GEMS'), '15,000 GEMS');
      expect(avafliV2PrizeName('  Trip to Italy  '), 'Trip to Italy');
      expect(avafliV2PrizeName('Winter Jacket'), 'Winter Jacket');
    });
  });

  group('avafliV2WonHeadline', () {
    test('counts keep their own text', () {
      expect(avafliV2WonHeadline('15,000 GEMS', 0), '15,000 GEMS');
    });
    test('capitalised article before a name', () {
      expect(avafliV2WonHeadline('Trip to Italy', 0), 'A Trip to Italy');
      expect(avafliV2WonHeadline('iPhone 16', 0), 'An iPhone 16');
      expect(avafliV2WonHeadline(r'$500 Amazon Gift Card', 500),
          r'A $500 Amazon Gift Card');
    });
    test('a name that already carries an article is kept as-is', () {
      expect(avafliV2WonHeadline('A Trip to Italy', 0), 'A Trip to Italy');
    });
    test('a leading "Win " is dropped, never doubled', () {
      expect(avafliV2WonHeadline('Win a Trip to Italy', 0), 'A Trip to Italy');
      expect(avafliV2WonHeadline('Win 15,000 GEMS', 0), '15,000 GEMS');
    });
    test('cash keeps the lockup', () {
      expect(avafliV2WonHeadline('', 1000), r'$1,000.00 CASH PRIZE');
      expect(avafliV2WonHeadline('Cash Prize', 250), r'$250.00 CASH PRIZE');
    });
  });

  group('avafliV2WonShareText', () {
    test('lowercase article before a name', () {
      expect(avafliV2WonShareText(r'$500 Amazon Gift Card', 500),
          r'a $500 Amazon Gift Card');
      expect(avafliV2WonShareText('iPhone 16', 0), 'an iPhone 16');
    });
    test('counts keep their own text', () {
      expect(avafliV2WonShareText('15,000 GEMS', 0), '15,000 GEMS');
    });
    test('an existing leading article is lowercased', () {
      expect(avafliV2WonShareText('A Trip to Italy', 0), 'a Trip to Italy');
      expect(avafliV2WonShareText('The Grand Prize', 0), 'the Grand Prize');
    });
    test('cash reads "in cash"', () {
      expect(avafliV2WonShareText('', 1000), r'$1,000.00 in cash');
    });
  });

  group('avafliV2WinText (capture strip)', () {
    test('a description that already starts with "Win" is not doubled', () {
      expect(avafliV2WinText('Win a Trip'), 'Win a Trip');
      expect(avafliV2WinText('Trip'), 'Win a Trip');
      expect(avafliV2WinText('5,000 GEMS'), 'Win 5,000 GEMS');
    });
  });
}
