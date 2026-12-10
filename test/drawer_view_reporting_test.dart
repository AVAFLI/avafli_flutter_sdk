// 3.4.2: the drawer-on-screen report. Day gate is pure; the request is a
// plain authed callable with an empty body; the mark clears on rejoin with the
// other daily marks (covered by the key list in Avafli.clearSessionForRejoin).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:avafli_sdk/src/network/avafli_api.dart';
import 'package:avafli_sdk/avafli_sdk.dart';

void main() {
  test('report is due with no mark or another day, not twice a day', () {
    expect(Avafli.drawerViewReportDue(null, '2026-12-10'), isTrue);
    expect(Avafli.drawerViewReportDue('2026-12-09', '2026-12-10'), isTrue);
    expect(Avafli.drawerViewReportDue('2026-12-10', '2026-12-10'), isFalse);
  });

  test('request is the recordDrawerView callable with an empty body', () {
    final request = RecordDrawerViewRequest();
    expect(request.endpoint, '/recordDrawerView');
    expect(request.body, isEmpty);
    expect(request.requiresAuth, isTrue);
  });

  test('response fields are optional so an older or newer server cannot break it', () {
    final request = RecordDrawerViewRequest();
    final full = request.parseResponse(http.Response(
        jsonEncode({'result': {'recorded': true, 'day': '2026-12-10'}}), 200));
    expect(full.recorded, isTrue);
    expect(full.day, '2026-12-10');
    final empty = request.parseResponse(http.Response(jsonEncode({'result': {}}), 200));
    expect(empty.recorded, isFalse);
    expect(empty.day, isNull);
  });
}
