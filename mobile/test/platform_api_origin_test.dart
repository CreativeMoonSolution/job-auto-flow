import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:job_auto_flow/platform_api.dart';

void main() {
  test('debug client sends its token to an IPv4 loopback tunnel', () async {
    final api = LiveApi(
      _TestUser(),
      origin: Uri.parse('http://127.0.0.1:18417'),
      client: MockClient((request) async {
        expect(request.url.path, '/api/v1/profile');
        expect(request.headers['Authorization'], 'Bearer test-token');
        expect(request.followRedirects, isFalse);
        return http.Response('{"profile":null}', 200);
      }),
    );
    addTearDown(api.close);

    expect(await api.profile(), isNull);
  });

  test('debug client rejects cleartext to an external host', () async {
    final api = LiveApi(
      _TestUser(),
      origin: Uri.parse('http://example.com'),
      client: MockClient((_) async => fail('Unexpected request')),
    );
    addTearDown(api.close);

    await expectLater(api.profile(), throwsA(isA<ApiFailure>()));
  });
}

class _TestUser extends Fake implements User {
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async => 'test-token';
}
