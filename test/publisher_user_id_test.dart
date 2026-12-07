// 3.3.6: `AvafliUser.id` rides on registerDevice as `publisherUserId` so a
// known player on a new device resolves to their existing account. Guests
// and SDK-minted guest ids send nothing, and then the body is exactly what
// 3.3.5 sent.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:avafli_sdk/src/network/api_request.dart';
import 'package:avafli_sdk/src/network/avafli_api.dart';
import 'package:avafli_sdk/src/network/network_client.dart';
import 'package:avafli_sdk/src/storage/secure_storage.dart';
import 'package:avafli_sdk/avafli_sdk.dart';

class _FakeNetworkClient implements NetworkClient {
  final List<ApiRequest<dynamic>> requests = [];

  @override
  Future<T> send<T>(ApiRequest<T> request) async {
    requests.add(request);
    if (request is RegisterDeviceRequest) {
      return const RegisterDeviceResponse(
        token: 'token-1',
        refreshToken: 'refresh-1',
        uuid: 'uuid-1',
      ) as T;
    }
    if (request is SubmitUserProfileRequest) {
      return const SuccessResponse(success: true) as T;
    }
    return Completer<T>().future;
  }

  @override
  void setAuthToken(String? token) {}

  @override
  void setRefreshHandler(Future<String?> Function() handler) {}
}

class _MemorySecureStorage extends SecureStorage {
  final Map<String, String> map = {};
  @override
  Future<void> setString(String key, String value) async => map[key] = value;
  @override
  Future<String?> getString(String key) async => map[key];
  @override
  Future<void> remove(String key) async => map.remove(key);
  @override
  Future<void> clear() async => map.clear();
  @override
  Future<bool> containsKey(String key) async => map.containsKey(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeNetworkClient client;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    Avafli.resetForTesting();
    Avafli.navigatorKey = GlobalKey<NavigatorState>();
    client = _FakeNetworkClient();
    Avafli.networkClientForTesting = client;
    Avafli.secureStorageForTesting = _MemorySecureStorage();
  });

  tearDown(Avafli.resetForTesting);

  /// Registration runs in the background after configure(): pump it through.
  Future<RegisterDeviceRequest> register(WidgetTester tester, AvafliUser user) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: Avafli.navigatorKey,
      home: const Scaffold(body: SizedBox.expand()),
    ));
    await Avafli.configure(AvafliConfiguration(
      apiKey: 'avafli_test_key',
      bundleId: 'com.example.test',
      user: user,
      options: const AvafliOptions(enablePushReminders: false),
      autoOpen: AvafliAutoOpen.never,
    ));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final req = client.requests.whereType<RegisterDeviceRequest>().single;
    await tester.pumpWidget(const SizedBox());
    return req;
  }

  group('AvafliUser.publisherUserId', () {
    test('is the trimmed id for a signed-in user', () {
      expect(const AvafliUser(id: ' user_123 ').publisherUserId, 'user_123');
    });
    test('is null for guest, blank and SDK-minted guest ids', () {
      expect(AvafliUser.guest.publisherUserId, isNull);
      expect(const AvafliUser(id: '   ').publisherUserId, isNull);
      expect(const AvafliUser(id: 'avafli_guest_abc').publisherUserId, isNull);
      expect(const AvafliUser(id: 'winr_guest_abc').publisherUserId, isNull);
    });
  });

  group('registerDevice', () {
    testWidgets('sends publisherUserId for a signed-in user', (tester) async {
      final req = await register(tester, const AvafliUser(id: 'user_123'));
      expect(req.body['publisherUserId'], 'user_123');
      expect(req.body['sdkVersion'], Avafli.sdkVersion);
    });

    testWidgets('omits the field entirely for a guest', (tester) async {
      final req = await register(tester, AvafliUser.guest);
      expect(req.body.containsKey('publisherUserId'), isFalse);
    });

    testWidgets('omits the field for an SDK-minted guest id passed back in', (tester) async {
      final req = await register(tester, const AvafliUser(id: 'avafli_guest_xyz'));
      expect(req.body.containsKey('publisherUserId'), isFalse);
    });
  });

  test('AvafliRequestDefaults.sdkVersion matches the package version', () {
    expect(AvafliRequestDefaults.sdkVersion, Avafli.sdkVersion);
  });
}
