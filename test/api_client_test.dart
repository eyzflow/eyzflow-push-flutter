import 'dart:convert';

import 'package:eyzflow_push/eyzflow_push.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _storefront = 'sf-123';
const _device = 'device-abc';

/// Records every request and answers with [respond].
class _Recorder {
  _Recorder(this.respond);

  final http.Response Function(http.Request request) respond;
  final requests = <http.Request>[];

  late final client = MockClient((request) async {
    requests.add(request);
    return respond(request);
  });
}

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

EYZFlowPushApi _api(
  _Recorder recorder, {
  String? token = 'viewer-token',
  String base = 'https://api.example.test',
}) => EYZFlowPushApi(
  storefrontId: _storefront,
  accessToken: () async => token,
  deviceId: () async => _device,
  apiBaseUrl: base,
  client: recorder.client,
);

Map<String, Object?> _body(http.Request request) =>
    jsonDecode(request.body) as Map<String, Object?>;

void main() {
  const state = {'registered': true, 'marketing_opt_in': false};

  group('push-config', () {
    test('GET without auth or device headers', () async {
      final recorder = _Recorder(
        (_) => _json({'web_push_public_key': 'BKey', 'fcm_enabled': true}),
      );
      final config = await _api(recorder).config();

      expect(config.fcmEnabled, isTrue);
      expect(config.webPushPublicKey, 'BKey');
      final request = recorder.requests.single;
      expect(request.method, 'GET');
      expect(
        request.url.toString(),
        'https://api.example.test/v1/content/storefront/sf-123/push-config',
      );
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.headers.containsKey('x-device-id'), isFalse);
    });

    test('works without a signed-in viewer', () async {
      final recorder = _Recorder(
        (_) => _json({'web_push_public_key': null, 'fcm_enabled': false}),
      );
      final config = await _api(recorder, token: null).config();
      expect(config.fcmEnabled, isFalse);
      expect(config.webPushPublicKey, isNull);
    });

    test('a trailing slash on the base URL is dropped', () async {
      final recorder = _Recorder((_) => _json({'fcm_enabled': true}));
      await _api(recorder, base: 'https://api.example.test//').config();
      expect(
        recorder.requests.single.url.path,
        '/v1/content/storefront/sf-123/push-config',
      );
    });

    test('defaults to https://api.eyzflow.com', () {
      expect(EYZFlowPushApi.defaultApiBaseUrl, 'https://api.eyzflow.com');
    });
  });

  group('register (PUT push-token)', () {
    test('sends the viewer token, device id and the fcm body', () async {
      final recorder = _Recorder(
        (_) => _json({'registered': true, 'marketing_opt_in': true}),
      );
      final result = await _api(recorder).registerFcmToken(
        token: 'fcm-1',
        locale: 'de',
        platform: 'android',
        marketingOptIn: true,
      );

      expect(
        result,
        const EYZFlowPushState(registered: true, marketingOptIn: true),
      );
      final request = recorder.requests.single;
      expect(request.method, 'PUT');
      expect(
        request.url.toString(),
        'https://api.example.test/v1/content/storefront/sf-123/push-token',
      );
      expect(request.headers['Authorization'], 'Bearer viewer-token');
      expect(request.headers['x-device-id'], _device);
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(_body(request), {
        'provider': 'fcm',
        'token': 'fcm-1',
        'locale': 'de',
        'platform': 'android',
        'marketing_opt_in': true,
      });
    });

    test('leaves marketing_opt_in out when it is not given', () async {
      final recorder = _Recorder((_) => _json(state));
      await _api(recorder).registerFcmToken(token: 'fcm-1');
      final body = _body(recorder.requests.single);
      expect(body, {'provider': 'fcm', 'token': 'fcm-1'});
      expect(body.containsKey('marketing_opt_in'), isFalse);
    });

    test('sends false when the viewer said no', () async {
      final recorder = _Recorder((_) => _json(state));
      await _api(
        recorder,
      ).registerFcmToken(token: 'fcm-1', marketingOptIn: false);
      expect(_body(recorder.requests.single)['marketing_opt_in'], isFalse);
    });

    test('no access token: no request at all', () async {
      final recorder = _Recorder((_) => _json(state));
      await expectLater(
        _api(recorder, token: null).registerFcmToken(token: 'fcm-1'),
        throwsA(isA<EYZFlowPushNotSignedInException>()),
      );
      await expectLater(
        _api(recorder, token: '  ').registerFcmToken(token: 'fcm-1'),
        throwsA(isA<EYZFlowPushNotSignedInException>()),
      );
      expect(recorder.requests, isEmpty);
    });

    test('401 is an auth error, asked once', () async {
      final recorder = _Recorder(
        (_) => _json({'statusCode': 401, 'message': 'Unauthorized'}, 401),
      );
      await expectLater(
        _api(recorder).registerFcmToken(token: 'fcm-1'),
        throwsA(
          isA<EYZFlowPushAuthException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.code, 'code', EYZFlowPushErrorCode.unauthorized),
        ),
      );
      expect(recorder.requests, hasLength(1));
    });

    for (final code in [
      EYZFlowPushErrorCode.pushNotConfigured,
      EYZFlowPushErrorCode.invalidEndpoint,
      EYZFlowPushErrorCode.unknownPushService,
      EYZFlowPushErrorCode.invalidSubscriptionKeys,
      EYZFlowPushErrorCode.tokenRequired,
    ]) {
      test('400 $code is parsed', () async {
        final recorder = _Recorder(
          (_) => _json({'code': code, 'message': 'Refused.'}, 400),
        );
        await expectLater(
          _api(recorder).registerFcmToken(token: 'fcm-1'),
          throwsA(
            isA<EYZFlowPushApiException>()
                .having((e) => e.code, 'code', code)
                .having((e) => e.statusCode, 'statusCode', 400)
                .having((e) => e.message, 'message', 'Refused.'),
          ),
        );
      });
    }

    test('a validation 400 without a code falls back to http', () async {
      final recorder = _Recorder(
        (_) => _json({
          'statusCode': 400,
          'message': ['token must be a string', 'provider must be one of'],
          'error': 'Bad Request',
        }, 400),
      );
      await expectLater(
        _api(recorder).registerFcmToken(token: 'fcm-1'),
        throwsA(
          isA<EYZFlowPushApiException>()
              .having((e) => e.code, 'code', EYZFlowPushErrorCode.http)
              .having(
                (e) => e.message,
                'message',
                'token must be a string; provider must be one of',
              ),
        ),
      );
    });

    test('a non-JSON error page still gives the status', () async {
      final recorder = _Recorder((_) => http.Response('<html>bad</html>', 502));
      await expectLater(
        _api(recorder).registerFcmToken(token: 'fcm-1'),
        throwsA(
          isA<EYZFlowPushApiException>()
              .having((e) => e.statusCode, 'statusCode', 502)
              .having((e) => e.code, 'code', EYZFlowPushErrorCode.http),
        ),
      );
    });

    test('errors never carry the tokens', () async {
      final recorder = _Recorder(
        (_) => _json({'code': 'token_required', 'message': 'Nope.'}, 400),
      );
      try {
        await _api(recorder).registerFcmToken(token: 'secret-fcm');
        fail('expected an error');
      } on EYZFlowPushException catch (error) {
        expect(error.toString(), isNot(contains('secret-fcm')));
        expect(error.toString(), isNot(contains('viewer-token')));
      }
    });

    test('a network failure is a network error', () async {
      final client = MockClient(
        (_) async => throw http.ClientException('no route'),
      );
      final api = EYZFlowPushApi(
        storefrontId: _storefront,
        accessToken: () async => 'viewer-token',
        deviceId: () async => _device,
        client: client,
      );
      await expectLater(
        api.registerFcmToken(token: 'fcm-1'),
        throwsA(isA<EYZFlowPushNetworkException>()),
      );
    });
  });

  group('consent (PUT push-token/consent)', () {
    test('sends the answer with auth and device headers', () async {
      final recorder = _Recorder(
        (_) => _json({'registered': true, 'marketing_opt_in': true}),
      );
      final result = await _api(recorder).setConsent(true);

      expect(result.marketingOptIn, isTrue);
      final request = recorder.requests.single;
      expect(request.method, 'PUT');
      expect(
        request.url.path,
        '/v1/content/storefront/sf-123/push-token/consent',
      );
      expect(request.headers['Authorization'], 'Bearer viewer-token');
      expect(request.headers['x-device-id'], _device);
      expect(_body(request), {'marketing_opt_in': true});
    });

    test('404 no_push_token: register first', () async {
      final recorder = _Recorder(
        (_) => _json({
          'code': 'no_push_token',
          'message': 'This device has no push token. Register one first.',
        }, 404),
      );
      await expectLater(
        _api(recorder).setConsent(false),
        throwsA(
          isA<EYZFlowPushApiException>()
              .having((e) => e.code, 'code', EYZFlowPushErrorCode.noPushToken)
              .having((e) => e.statusCode, 'statusCode', 404),
        ),
      );
    });
  });

  group('state (GET push-token)', () {
    test('reads the state with auth and device headers', () async {
      final recorder = _Recorder((_) => _json(state));
      final result = await _api(recorder).state();

      expect(
        result,
        const EYZFlowPushState(registered: true, marketingOptIn: false),
      );
      final request = recorder.requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/v1/content/storefront/sf-123/push-token');
      expect(request.headers['Authorization'], 'Bearer viewer-token');
      expect(request.headers['x-device-id'], _device);
    });

    test('no access token: no request', () async {
      final recorder = _Recorder((_) => _json(state));
      await expectLater(
        _api(recorder, token: '').state(),
        throwsA(isA<EYZFlowPushNotSignedInException>()),
      );
      expect(recorder.requests, isEmpty);
    });
  });

  group('remove (DELETE push-token)', () {
    test('204 completes', () async {
      final recorder = _Recorder((_) => http.Response('', 204));
      await _api(recorder).removeToken();

      final request = recorder.requests.single;
      expect(request.method, 'DELETE');
      expect(request.url.path, '/v1/content/storefront/sf-123/push-token');
      expect(request.headers['Authorization'], 'Bearer viewer-token');
      expect(request.headers['x-device-id'], _device);
    });

    test('401 is an auth error', () async {
      final recorder = _Recorder((_) => http.Response('', 401));
      await expectLater(
        _api(recorder).removeToken(),
        throwsA(isA<EYZFlowPushAuthException>()),
      );
    });
  });

  test('the access token provider is asked before every request', () async {
    var calls = 0;
    final recorder = _Recorder((_) => _json(state));
    final api = EYZFlowPushApi(
      storefrontId: _storefront,
      accessToken: () async => 'token-${++calls}',
      deviceId: () async => _device,
      client: recorder.client,
    );
    await api.state();
    await api.state();
    expect(recorder.requests.map((r) => r.headers['Authorization']), [
      'Bearer token-1',
      'Bearer token-2',
    ]);
  });

  group('opens (POST push-opens)', () {
    test('a campaign open sends only the campaign id', () async {
      final recorder = _Recorder((_) => http.Response('', 204));
      await _api(
        recorder,
      ).reportOpen(campaignId: 'c-1', journeyId: 'j-1', journeyStepId: 's-1');
      final request = recorder.requests.single;
      expect(request.method, 'POST');
      expect(
        request.url.toString(),
        'https://api.example.test/v1/content/storefront/sf-123/push-opens',
      );
      expect(request.headers['Authorization'], 'Bearer viewer-token');
      expect(request.headers['x-device-id'], _device);
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(_body(request), {'campaign_id': 'c-1'});
    });

    test('a journey open sends the journey and its step', () async {
      final recorder = _Recorder((_) => http.Response('', 204));
      await _api(recorder).reportOpen(journeyId: 'j-1', journeyStepId: 's-1');
      expect(_body(recorder.requests.single), {
        'journey_id': 'j-1',
        'journey_step_id': 's-1',
      });
    });

    test('without a full reference: no request', () async {
      final recorder = _Recorder((_) => http.Response('', 204));
      final api = _api(recorder);
      expect(() => api.reportOpen(), throwsArgumentError);
      expect(() => api.reportOpen(journeyId: 'j-1'), throwsArgumentError);
      expect(() => api.reportOpen(campaignId: ''), throwsArgumentError);
      expect(recorder.requests, isEmpty);
    });

    test('no access token: no request', () async {
      final recorder = _Recorder((_) => http.Response('', 204));
      await expectLater(
        _api(recorder, token: null).reportOpen(campaignId: 'c-1'),
        throwsA(isA<EYZFlowPushNotSignedInException>()),
      );
      expect(recorder.requests, isEmpty);
    });

    test('400 push_ref_required is parsed', () async {
      final recorder = _Recorder(
        (_) => _json({'code': 'push_ref_required', 'message': 'x'}, 400),
      );
      await expectLater(
        _api(recorder).reportOpen(campaignId: 'c-1'),
        throwsA(
          isA<EYZFlowPushApiException>().having(
            (e) => e.code,
            'code',
            'push_ref_required',
          ),
        ),
      );
    });
  });
}
