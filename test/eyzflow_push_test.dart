import 'dart:async';
import 'dart:convert';

import 'package:eyzflow_push/eyzflow_push.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeMessaging implements EYZFlowPushMessaging {
  EYZFlowPushPermission permissionAnswer = EYZFlowPushPermission.granted;
  String? token = 'fcm-1';
  EYZFlowPushMessage? launch;
  int permissionPrompts = 0;
  int deletedTokens = 0;
  Object? prepareError;

  final refresh = StreamController<String>.broadcast(sync: true);
  final opened = StreamController<EYZFlowPushMessage>.broadcast(sync: true);
  final foreground = StreamController<EYZFlowPushMessage>.broadcast(sync: true);

  @override
  Future<void> prepare() async {
    final error = prepareError;
    if (error != null) throw error;
  }

  @override
  Future<EYZFlowPushPermission> requestPermission() async {
    permissionPrompts++;
    return permissionAnswer;
  }

  @override
  Future<EYZFlowPushPermission> permission() async => permissionAnswer;

  @override
  Future<String?> getToken() async => token;

  @override
  Stream<String> get onTokenRefresh => refresh.stream;

  @override
  Future<void> deleteToken() async => deletedTokens++;

  @override
  Future<EYZFlowPushMessage?> initialMessage() async => launch;

  @override
  Stream<EYZFlowPushMessage> get onMessageOpenedApp => opened.stream;

  @override
  Stream<EYZFlowPushMessage> get onForegroundMessage => foreground.stream;
}

class FakeNotifier implements EYZFlowPushNotifier {
  EYZFlowLocalTap? onTap;
  EYZFlowPushMessage? launch;
  final shown = <EYZFlowPushMessage>[];

  @override
  Future<void> init(EYZFlowLocalTap onTap) async => this.onTap = onTap;

  @override
  Future<EYZFlowPushMessage?> launchMessage() async => launch;

  @override
  Future<void> show(EYZFlowPushMessage message) async => shown.add(message);
}

class Harness {
  Harness({
    this.accessToken = 'viewer-token',
    this.onOpen,
    this.openLinksByDefault = true,
    http.Response Function(http.Request request)? respond,
  }) : respond =
           respond ??
           ((request) => request.method == 'DELETE' || request.method == 'POST'
               ? http.Response('', 204)
               : http.Response(
                   jsonEncode({'registered': true, 'marketing_opt_in': false}),
                   200,
                 ));

  String? accessToken;
  EYZFlowPushOpenHandler? onOpen;
  final bool openLinksByDefault;
  final http.Response Function(http.Request request) respond;
  final requests = <http.Request>[];
  final messaging = FakeMessaging();
  final notifier = FakeNotifier();
  final openedLinks = <Uri>[];
  final errors = <EYZFlowPushException>[];
  DateTime now = DateTime.utc(2026, 12, 13, 12);

  List<http.Request> get opensSent =>
      requests.where((r) => r.url.path.endsWith('/push-opens')).toList();

  Future<EYZFlowPush> build({bool install = false}) async {
    final push = EYZFlowPush.custom(
      storefrontId: 'sf-1',
      accessToken: () async => accessToken,
      api: EYZFlowPushApi(
        storefrontId: 'sf-1',
        accessToken: () async => accessToken,
        deviceId: () async => 'device-1',
        client: MockClient((request) async {
          requests.add(request);
          return respond(request);
        }),
      ),
      messaging: messaging,
      notifier: notifier,
      linkOpener: (uri) async {
        openedLinks.add(uri);
        return true;
      },
      onOpen: onOpen,
      onError: errors.add,
      locale: () => 'de',
      platform: 'android',
      openLinksByDefault: openLinksByDefault,
      clock: () => now,
    );
    if (install) return EYZFlowPush.install(push);
    await push.start();
    return push;
  }
}

Map<String, Object?> _body(http.Request request) =>
    jsonDecode(request.body) as Map<String, Object?>;

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    EYZFlowPush.debugResetLaunch();
  });

  group('enable', () {
    test('asks permission, gets the token and registers it', () async {
      final h = Harness();
      final push = await h.build();

      final state = await push.enable(marketingOptIn: true);

      expect(state.registered, isTrue);
      expect(h.messaging.permissionPrompts, 1);
      final request = h.requests.single;
      expect(request.method, 'PUT');
      expect(request.url.path, '/v1/content/storefront/sf-1/push-token');
      expect(request.headers['Authorization'], 'Bearer viewer-token');
      expect(request.headers['x-device-id'], 'device-1');
      expect(_body(request), {
        'provider': 'fcm',
        'token': 'fcm-1',
        'locale': 'de',
        'platform': 'android',
        'marketing_opt_in': true,
      });
      expect(push.isEnabled, isTrue);
      await push.dispose();
    });

    test('without marketingOptIn the answer is left out', () async {
      final h = Harness();
      final push = await h.build();
      await push.enable();
      expect(_body(h.requests.single).containsKey('marketing_opt_in'), isFalse);
      await push.dispose();
    });

    test('no access token: no prompt and no request', () async {
      final h = Harness(accessToken: null);
      final push = await h.build();

      await expectLater(
        push.enable(marketingOptIn: true),
        throwsA(isA<EYZFlowPushNotSignedInException>()),
      );
      expect(h.messaging.permissionPrompts, 0);
      expect(h.requests, isEmpty);
      expect(push.isEnabled, isFalse);
      await push.dispose();
    });

    test('permission refused: no request', () async {
      final h = Harness();
      h.messaging.permissionAnswer = EYZFlowPushPermission.denied;
      final push = await h.build();

      await expectLater(
        push.enable(),
        throwsA(isA<EYZFlowPushPermissionDeniedException>()),
      );
      expect(h.requests, isEmpty);
      await push.dispose();
    });

    test('no FCM token: a clear error', () async {
      final h = Harness();
      h.messaging.token = null;
      final push = await h.build();

      await expectLater(
        push.enable(),
        throwsA(isA<EYZFlowPushTokenUnavailableException>()),
      );
      expect(h.requests, isEmpty);
      await push.dispose();
    });

    test('401 is thrown once and push stays off', () async {
      final h = Harness(respond: (_) => http.Response('', 401));
      final push = await h.build();

      await expectLater(
        push.enable(),
        throwsA(isA<EYZFlowPushAuthException>()),
      );
      expect(h.requests, hasLength(1));
      expect(push.isEnabled, isFalse);
      await push.dispose();
    });
  });

  group('token rotation', () {
    test('a new token is registered again, consent unchanged', () async {
      final h = Harness();
      final push = await h.build();
      await push.enable(marketingOptIn: true);

      h.messaging.refresh.add('fcm-2');
      await _settle();

      expect(h.requests, hasLength(2));
      expect(_body(h.requests.last), {
        'provider': 'fcm',
        'token': 'fcm-2',
        'locale': 'de',
        'platform': 'android',
      });
      expect(h.requests.last.headers['Authorization'], 'Bearer viewer-token');
      await push.dispose();
    });

    test('the same token is not sent twice', () async {
      final h = Harness();
      final push = await h.build();
      await push.enable();

      h.messaging.refresh.add('fcm-1');
      await _settle();

      expect(h.requests, hasLength(1));
      await push.dispose();
    });

    test('nothing is sent while push is off', () async {
      final h = Harness();
      final push = await h.build();

      h.messaging.refresh.add('fcm-2');
      await _settle();

      expect(h.requests, isEmpty);
      await push.dispose();
    });

    test('401 on rotation is reported once, not retried', () async {
      var status = 200;
      final h = Harness(
        respond: (_) => http.Response(
          jsonEncode({'registered': true, 'marketing_opt_in': false}),
          status,
        ),
      );
      final push = await h.build();
      final streamed = <EYZFlowPushException>[];
      final sub = push.errors.listen(streamed.add);
      await push.enable();

      status = 401;
      h.messaging.refresh.add('fcm-2');
      await _settle();
      await _settle();

      expect(h.requests, hasLength(2));
      expect(h.errors.single, isA<EYZFlowPushAuthException>());
      expect(streamed.single, isA<EYZFlowPushAuthException>());
      await sub.cancel();
      await push.dispose();
    });

    test('signed out: a rotated token is reported, no request', () async {
      final h = Harness();
      final push = await h.build();
      await push.enable();

      h.accessToken = null;
      h.messaging.refresh.add('fcm-2');
      await _settle();

      expect(h.requests, hasLength(1));
      expect(h.errors.single, isA<EYZFlowPushNotSignedInException>());
      await push.dispose();
    });

    test('at start-up the token is registered again if push was on', () async {
      SharedPreferences.setMockInitialValues({
        'eyzflow.push.enabled.sf-1': true,
      });
      final h = Harness();
      h.messaging.token = 'fcm-new';
      final push = await h.build();
      await _settle();
      await _settle();

      expect(push.isEnabled, isTrue);
      expect(h.requests, hasLength(1));
      expect(_body(h.requests.single), {
        'provider': 'fcm',
        'token': 'fcm-new',
        'locale': 'de',
        'platform': 'android',
      });
      await push.dispose();
    });

    test('at start-up nothing is sent without a viewer', () async {
      SharedPreferences.setMockInitialValues({
        'eyzflow.push.enabled.sf-1': true,
      });
      final h = Harness(accessToken: null);
      final push = await h.build();
      await _settle();
      await _settle();

      expect(h.requests, isEmpty);
      expect(h.errors, isEmpty);
      await push.dispose();
    });
  });

  group('consent, state, disable, sign-out', () {
    test('setConsent and state call the API', () async {
      final h = Harness();
      final push = await h.build();

      await push.setConsent(true);
      await push.state();

      expect(h.requests.map((r) => '${r.method} ${r.url.path}'), [
        'PUT /v1/content/storefront/sf-1/push-token/consent',
        'GET /v1/content/storefront/sf-1/push-token',
      ]);
      expect(_body(h.requests.first), {'marketing_opt_in': true});
      await push.dispose();
    });

    test('disable removes the token and stops re-registering', () async {
      final h = Harness();
      final push = await h.build();
      await push.enable();

      await push.disable();
      h.messaging.refresh.add('fcm-2');
      await _settle();

      expect(h.requests.map((r) => r.method), ['PUT', 'DELETE']);
      expect(h.requests.last.headers['x-device-id'], 'device-1');
      expect(push.isEnabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('eyzflow.push.enabled.sf-1'), isFalse);
      await push.dispose();
    });

    test('signOut removes the token and deletes the FCM token', () async {
      final h = Harness();
      final push = await h.build();
      await push.enable();

      await push.signOut();

      expect(h.requests.last.method, 'DELETE');
      expect(h.messaging.deletedTokens, 1);
      expect(push.isEnabled, isFalse);
      await push.dispose();
    });

    test('signOut cleans up locally and rethrows a failed request', () async {
      final h = Harness(
        respond: (request) => request.method == 'DELETE'
            ? http.Response('', 401)
            : http.Response(
                jsonEncode({'registered': true, 'marketing_opt_in': false}),
                200,
              ),
      );
      final push = await h.build();
      await push.enable();

      await expectLater(
        push.signOut(),
        throwsA(isA<EYZFlowPushAuthException>()),
      );
      expect(h.messaging.deletedTokens, 1);
      expect(push.isEnabled, isFalse);
      await push.dispose();
    });
  });

  group('taps', () {
    const message = EYZFlowPushMessage(
      messageId: 'm-1',
      title: 'New in December',
      body: 'Five films to watch.',
      data: {'campaign_id': 'c-1', 'link': 'https://www.example.com/title/1'},
    );

    test('a background tap is streamed and opens the link', () async {
      final h = Harness();
      final push = await h.build();
      final opens = <EYZFlowPushOpen>[];
      final sub = push.opens.listen(opens.add);

      h.messaging.opened.add(message);
      await _settle();

      expect(opens.single.campaignId, 'c-1');
      expect(opens.single.link, 'https://www.example.com/title/1');
      expect(opens.single.source, EYZFlowPushOpenSource.background);
      expect(opens.single.data['campaign_id'], 'c-1');
      expect(
        h.openedLinks.single.toString(),
        'https://www.example.com/title/1',
      );
      await sub.cancel();
      await push.dispose();
    });

    test('openLinksByDefault false: the listener owns the tap', () async {
      final h = Harness(openLinksByDefault: false);
      final push = await h.build();
      final opens = <EYZFlowPushOpen>[];
      final sub = push.opens.listen(opens.add);

      h.messaging.opened.add(message);
      await _settle();

      expect(opens.single.campaignId, 'c-1');
      expect(h.openedLinks, isEmpty);
      await sub.cancel();
      await push.dispose();
    });

    test('a listener that opens the link itself opens it once', () async {
      final h = Harness(openLinksByDefault: false);
      final push = await h.build();
      final sub = push.opens.listen((open) => push.openLink(open.link));

      h.messaging.opened.add(message);
      await _settle();

      expect(h.openedLinks, hasLength(1));
      await sub.cancel();
      await push.dispose();
    });

    test(
      'openLinksByDefault false: the launch tap goes to the stream only',
      () async {
        final h = Harness(openLinksByDefault: false);
        h.messaging.launch = message;
        final push = await h.build();

        final open = await push.opens.first;
        await _settle();
        expect(open.source, EYZFlowPushOpenSource.launch);
        expect(h.openedLinks, isEmpty);
        await push.dispose();
      },
    );

    test(
      'the launch tap reaches onOpen after install, with the instance set',
      () async {
        final seen = <EYZFlowPush>[];
        final h = Harness();
        h.onOpen = (open) async {
          seen.add(EYZFlowPush.instance);
          await EYZFlowPush.instance.openLink(open.link);
        };
        h.messaging.launch = message;
        final push = await h.build(install: true);
        expect(seen, isEmpty, reason: 'not routed inside install');

        await _settle();
        expect(seen.single, same(push));
        expect(
          h.openedLinks.single.toString(),
          'https://www.example.com/title/1',
        );
        await push.dispose();
      },
    );

    test('install clears the instance when start fails', () async {
      final h = Harness();
      h.messaging.prepareError = StateError('no Firebase');

      await expectLater(h.build(install: true), throwsStateError);
      expect(() => EYZFlowPush.instance, throwsStateError);
    });

    test('a second set-up does not route the launch tap again', () async {
      const local = EYZFlowPushMessage(
        messageId: 'm-9',
        data: {'campaign_id': 'c-9', 'link': 'myapp://title/9'},
      );
      final first = Harness();
      first.notifier.launch = local;
      final push1 = await first.build(install: true);
      await _settle();
      expect(first.openedLinks, hasLength(1));

      final second = Harness();
      second.notifier.launch = local;
      final push2 = await second.build(install: true);
      await _settle();
      expect(second.openedLinks, isEmpty);
      await push1.dispose();
      await push2.dispose();
    });

    test('a launch tap without a message id is not routed twice', () async {
      const local = EYZFlowPushMessage(
        data: {'campaign_id': 'c-8', 'link': 'myapp://title/8'},
      );
      final first = Harness()..notifier.launch = local;
      final push1 = await first.build(install: true);
      await _settle();
      final second = Harness()..notifier.launch = local;
      final push2 = await second.build(install: true);
      await _settle();

      expect(first.openedLinks, hasLength(1));
      expect(second.openedLinks, isEmpty);
      await push1.dispose();
      await push2.dispose();
    });

    test('with onOpen the app decides and the link is not opened', () async {
      final handled = <EYZFlowPushOpen>[];
      final h = Harness(onOpen: handled.add);
      final push = await h.build();

      h.messaging.opened.add(message);
      await _settle();

      expect(handled.single.campaignId, 'c-1');
      expect(h.openedLinks, isEmpty);
      await push.dispose();
    });

    test('the launch tap waits for the first listener', () async {
      final h = Harness();
      h.messaging.launch = message;
      final push = await h.build();

      final open = await push.opens.first;
      expect(open.source, EYZFlowPushOpenSource.launch);
      expect(open.campaignId, 'c-1');
      await push.dispose();
    });

    test('a launch from a local notification is routed too', () async {
      final h = Harness();
      h.notifier.launch = const EYZFlowPushMessage(
        messageId: 'm-9',
        data: {'campaign_id': 'c-9', 'link': 'myapp://title/9'},
      );
      final push = await h.build();
      await _settle();

      expect(h.openedLinks.single.toString(), 'myapp://title/9');
      await push.dispose();
    });

    test('the same message is routed once', () async {
      final h = Harness();
      h.messaging.launch = message;
      final push = await h.build();
      h.messaging.opened.add(message);
      h.notifier.onTap!(message);
      await _settle();

      expect(h.openedLinks, hasLength(1));
      await push.dispose();
    });

    test('an empty link opens nothing', () async {
      final h = Harness();
      final push = await h.build();
      final opens = <EYZFlowPushOpen>[];
      final sub = push.opens.listen(opens.add);

      h.messaging.opened.add(
        const EYZFlowPushMessage(
          messageId: 'm-2',
          data: {'campaign_id': 'c-2', 'link': ''},
        ),
      );
      await _settle();

      expect(opens.single.link, isNull);
      expect(h.openedLinks, isEmpty);
      await sub.cancel();
      await push.dispose();
    });

    test('foreground messages are shown by the notifier', () async {
      final h = Harness();
      final push = await h.build();

      h.messaging.foreground.add(message);
      await _settle();

      expect(h.notifier.shown.single.title, 'New in December');
      await push.dispose();
    });

    test('a tap on a shown notification is a foreground open', () async {
      final h = Harness();
      final push = await h.build();
      final opens = <EYZFlowPushOpen>[];
      final sub = push.opens.listen(opens.add);

      h.notifier.onTap!(message);
      await _settle();

      expect(opens.single.source, EYZFlowPushOpenSource.foreground);
      await sub.cancel();
      await push.dispose();
    });
  });

  group('opens', () {
    EYZFlowPushMessage campaignPush(String id) => EYZFlowPushMessage(
      messageId: 'm-$id',
      data: {'campaign_id': 'c-$id', 'link': 'https://x.test/$id'},
    );
    EYZFlowPushMessage journeyPush(String id) => EYZFlowPushMessage(
      messageId: 'j-$id',
      data: {
        'journey_id': 'journey-$id',
        'journey_step_id': 'step-$id',
        'link': 'https://x.test/j/$id',
      },
    );

    test('a campaign tap is reported once with the campaign id', () async {
      final h = Harness();
      final push = await h.build();
      h.messaging.opened.add(campaignPush('1'));
      h.messaging.opened.add(campaignPush('1'));
      await _settle();
      await push.reportPendingOpens();

      final request = h.opensSent.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/content/storefront/sf-1/push-opens');
      expect(request.headers['Authorization'], 'Bearer viewer-token');
      expect(request.headers['x-device-id'], 'device-1');
      expect(_body(request), {'campaign_id': 'c-1'});
      expect(push.debugPendingOpenCount, 0);
      await push.dispose();
    });

    test('a journey tap sends the journey and its step', () async {
      final h = Harness();
      EYZFlowPushOpen? seen;
      h.onOpen = (open) => seen = open;
      final push = await h.build();
      h.messaging.opened.add(journeyPush('1'));
      await _settle();
      await push.reportPendingOpens();

      expect(_body(h.opensSent.single), {
        'journey_id': 'journey-1',
        'journey_step_id': 'step-1',
      });
      expect(seen?.campaignId, isNull);
      expect(seen?.journeyId, 'journey-1');
      expect(seen?.journeyStepId, 'step-1');
      await push.dispose();
    });

    test('no campaign and no full journey pair: no call', () async {
      final h = Harness();
      final push = await h.build();
      h.messaging.opened
        ..add(
          const EYZFlowPushMessage(
            messageId: 'a',
            data: {'link': 'https://x.test/'},
          ),
        )
        ..add(
          const EYZFlowPushMessage(
            messageId: 'b',
            data: {'journey_id': 'journey-1'},
          ),
        );
      await _settle();
      await push.reportPendingOpens();
      expect(h.opensSent, isEmpty);
      expect(h.openedLinks, hasLength(1));
      await push.dispose();
    });

    test('the launch tap is reported', () async {
      final h = Harness();
      h.messaging.launch = campaignPush('launch');
      final push = await h.build();
      await _settle();
      await push.reportPendingOpens();
      expect(_body(h.opensSent.single), {'campaign_id': 'c-launch'});
      await push.dispose();
    });

    test('signed out: kept, then sent after sign-in', () async {
      final h = Harness(accessToken: null);
      final push = await h.build();
      h.messaging.opened.add(campaignPush('1'));
      await _settle();
      await push.reportPendingOpens();
      expect(h.requests, isEmpty);
      expect(push.debugPendingOpenCount, 1);
      expect(h.openedLinks, hasLength(1), reason: 'the link still opens');

      h.accessToken = 'viewer-token';
      await push.reportPendingOpens();
      expect(_body(h.opensSent.single), {'campaign_id': 'c-1'});
      expect(push.debugPendingOpenCount, 0);
      await push.reportPendingOpens();
      expect(h.opensSent, hasLength(1));
      await push.dispose();
    });

    test(
      'a kept open survives a restart and is sent by the next run',
      () async {
        final h = Harness(accessToken: null);
        final first = await h.build();
        h.messaging.opened.add(journeyPush('1'));
        await _settle();
        await first.reportPendingOpens();
        await first.dispose();

        h.accessToken = 'viewer-token';
        final second = await h.build();
        await second.reportPendingOpens();
        expect(_body(h.opensSent.single), {
          'journey_id': 'journey-1',
          'journey_step_id': 'step-1',
        });
        await second.dispose();
      },
    );

    test('dropped unsent after 24 hours', () async {
      final h = Harness(accessToken: null);
      final push = await h.build();
      h.messaging.opened.add(campaignPush('1'));
      await _settle();
      await push.reportPendingOpens();

      h.now = h.now.add(const Duration(hours: 24, minutes: 1));
      h.accessToken = 'viewer-token';
      await push.reportPendingOpens();
      expect(h.opensSent, isEmpty);
      expect(push.debugPendingOpenCount, 0);
      await push.dispose();
    });

    test('still sent just before 24 hours', () async {
      final h = Harness(accessToken: null);
      final push = await h.build();
      h.messaging.opened.add(campaignPush('1'));
      await _settle();
      await push.reportPendingOpens();

      h.now = h.now.add(const Duration(hours: 23, minutes: 59));
      h.accessToken = 'viewer-token';
      await push.reportPendingOpens();
      expect(h.opensSent, hasLength(1));
      await push.dispose();
    });

    test('a server error is retried once later, then dropped', () async {
      var calls = 0;
      final h = Harness(
        respond: (request) {
          if (request.url.path.endsWith('/push-opens')) {
            calls++;
            return http.Response('{"message":"down"}', 503);
          }
          return http.Response('{}', 200);
        },
      );
      final push = await h.build();
      h.messaging.opened.add(campaignPush('1'));
      await _settle();
      await push.reportPendingOpens();
      expect(calls, 1);
      expect(push.debugPendingOpenCount, 1);
      expect(h.openedLinks, hasLength(1), reason: 'the link still opens');
      expect(h.errors, isEmpty, reason: 'not reported to the app');

      await push.reportPendingOpens();
      expect(calls, 1, reason: 'not tried again at once');

      h.now = h.now.add(const Duration(minutes: 2));
      await push.reportPendingOpens();
      expect(calls, 2);
      expect(push.debugPendingOpenCount, 0);
      await push.reportPendingOpens();
      expect(calls, 2);
      await push.dispose();
    });

    test('a 400 is dropped at once', () async {
      final h = Harness(
        respond: (request) =>
            http.Response('{"code":"push_ref_required","message":"x"}', 400),
      );
      final push = await h.build();
      h.messaging.opened.add(campaignPush('1'));
      await _settle();
      await push.reportPendingOpens();
      expect(h.opensSent, hasLength(1));
      expect(push.debugPendingOpenCount, 0);
      await push.dispose();
    });

    test('a failing report does not delay the tap handler', () async {
      final gate = Completer<http.Response>();
      final opened = <EYZFlowPushOpen>[];
      final h = Harness(onOpen: opened.add);
      final push = EYZFlowPush.custom(
        storefrontId: 'sf-1',
        accessToken: () async => 'viewer-token',
        api: EYZFlowPushApi(
          storefrontId: 'sf-1',
          accessToken: () async => 'viewer-token',
          deviceId: () async => 'device-1',
          client: MockClient((_) => gate.future),
        ),
        messaging: h.messaging,
        onOpen: opened.add,
        platform: 'android',
      );
      await push.start();
      h.messaging.opened.add(campaignPush('1'));
      await _settle();
      expect(opened, hasLength(1));
      gate.completeError(http.ClientException('offline'));
      await push.reportPendingOpens();
      await push.dispose();
    });
  });
}
