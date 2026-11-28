import 'dart:convert';

import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/relay_dsh.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const server = 'https://relay.example.test/base';
  const qrId = 'test-authorization-id-12345';

  String listBody() => jsonEncode({
    'items': [
      {
        'id': 'test',
        'displayName': 'OAuth Test',
        'qrStartUrl': '/api/v1/auth/oauth/qr/start?provider=test',
      },
      {
        'id': 'bad',
        'displayName': 'Bad',
        'qrStartUrl': '/api/v1/auth/%2e%2e/devices',
      },
    ],
  });

  test(
    'server-discovered OAuth authorizes once and loads account hosts',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      var poll = 0;
      final client = RelayDshClient(
        MockClient((request) async {
          expect(request.url.host, 'relay.example.test');
          expect(request.followRedirects, isFalse);
          switch (request.url.path) {
            case '/base/api/v1/auth/oauth/providers':
              return http.Response(listBody(), 200);
            case '/base/api/v1/auth/oauth/qr/start':
              expect(request.url.queryParameters['provider'], 'test');
              expect(request.method, 'POST');
              expect(request.body, '{}');
              return http.Response(
                jsonEncode({
                  'qrId': qrId,
                  'expiresIn': 600,
                  'provider': 'test',
                  'scanUrl': '$server/api/v1/auth/q/$qrId',
                }),
                200,
              );
            case '/base/api/v1/auth/oauth/qr/$qrId':
              poll++;
              return http.Response(
                poll == 1
                    ? '{"status":"pending"}'
                    : '{"status":"complete","token":"sample-account-token"}',
                200,
              );
            case '/base/api/v1/auth/me':
              expect(
                request.headers['authorization'],
                'Bearer sample-account-token',
              );
              return http.Response('{"account":"test@example.test"}', 200);
            case '/base/api/v1/devices/register':
              expect(
                request.headers['authorization'],
                'Bearer sample-account-token',
              );
              final device = (jsonDecode(request.body) as Map)['device'] as Map;
              expect(device['role'], 'client');
              expect(device['identityKey'], isA<String>());
              return http.Response('{"accessToken":"sample-access"}', 200);
            case '/base/api/v1/devices':
              expect(request.headers['authorization'], 'Bearer sample-access');
              return http.Response(
                '{"items":[{"role":"host","deviceId":"test-host","name":"Test Host"}]}',
                200,
              );
            default:
              throw StateError('Unexpected endpoint ${request.url.path}');
          }
        }),
        const FlutterSecureStorage(),
      );
      final providers = await client.loginProviders(server);
      expect(providers.single.name, 'OAuth Test');
      final session = await client.beginAuthorization(server, providers.single);
      expect(
        await client.pollAuthorization(session, active: () => false),
        isNull,
      );
      expect(poll, 0);
      expect(
        await client.pollAuthorization(session, active: () => true),
        isNull,
      );
      final account = await client.pollAuthorization(
        session,
        active: () => true,
      );
      expect(account?.devices.single.name, 'Test Host');
      expect(poll, 2);
    },
  );

  test('OAuth blocks authorization links on a different origin', () async {
    final client = RelayDshClient(
      MockClient(
        (request) async => http.Response(
          request.url.path.endsWith('/providers')
              ? listBody()
              : jsonEncode({
                  'qrId': qrId,
                  'expiresIn': 600,
                  'scanUrl':
                      'https://other.example.test/base/api/v1/auth/q/$qrId',
                }),
          200,
        ),
      ),
      const FlutterSecureStorage(),
    );
    final providers = await client.loginProviders(server);
    await expectLater(
      client.beginAuthorization(server, providers.single),
      throwsA(isA<DshException>()),
    );
  });
}
