import 'package:eyzflow_push/eyzflow_push.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseNotificationLink', () {
    test('accepts https and app deep links', () {
      expect(
        parseNotificationLink(' https://www.example.com/a ').toString(),
        'https://www.example.com/a',
      );
      expect(parseNotificationLink('myapp://title/1')?.scheme, 'myapp');
    });

    test('refuses empty, relative and unsafe links', () {
      for (final link in [
        null,
        '',
        '   ',
        '/title/1',
        'https://',
        'javascript:alert(1)',
        'file:///etc/hosts',
        'data:text/html,hi',
        'content://x/y',
      ]) {
        expect(parseNotificationLink(link), isNull, reason: '$link');
      }
    });
  });

  group('local notification payload', () {
    test('round-trips the data and the message id', () {
      const message = EYZFlowPushMessage(
        messageId: 'm-1',
        data: {'campaign_id': 'c-1', 'link': 'https://x.test/'},
      );
      final decoded = LocalNotificationsNotifier.decodePayload(
        LocalNotificationsNotifier.encodePayload(message),
      )!;
      expect(decoded.messageId, 'm-1');
      expect(decoded.data, {'campaign_id': 'c-1', 'link': 'https://x.test/'});
    });

    test('round-trips journey ids', () {
      const message = EYZFlowPushMessage(
        messageId: 'm-2',
        data: {'journey_id': 'j-1', 'journey_step_id': 's-1'},
      );
      final decoded = LocalNotificationsNotifier.decodePayload(
        LocalNotificationsNotifier.encodePayload(message),
      )!;
      final open = EYZFlowPushOpen.fromData(
        decoded.data,
        source: EYZFlowPushOpenSource.foreground,
      );
      expect(open.journeyId, 'j-1');
      expect(open.journeyStepId, 's-1');
      expect(open.campaignId, isNull);
      expect(open.hasSender, isTrue);
    });

    test('ignores payloads that are not ours', () {
      expect(LocalNotificationsNotifier.decodePayload(null), isNull);
      expect(LocalNotificationsNotifier.decodePayload('not json'), isNull);
      expect(LocalNotificationsNotifier.decodePayload('[1]'), isNull);
    });

    test('notification ids are positive and stable per message', () {
      const message = EYZFlowPushMessage(messageId: 'm-1');
      final id = LocalNotificationsNotifier.notificationId(message);
      expect(id, greaterThanOrEqualTo(0));
      expect(LocalNotificationsNotifier.notificationId(message), id);
    });
  });

  test('EYZFlowPushOpen.fromData trims and drops an empty link', () {
    final open = EYZFlowPushOpen.fromData(const {
      'campaign_id': ' c-1 ',
      'link': '  ',
    }, source: EYZFlowPushOpenSource.background);
    expect(open.campaignId, 'c-1');
    expect(open.link, isNull);
  });

  test('state and config parse the API JSON', () {
    expect(
      EYZFlowPushState.fromJson(const {
        'registered': true,
        'marketing_opt_in': true,
      }),
      const EYZFlowPushState(registered: true, marketingOptIn: true),
    );
    expect(
      EYZFlowPushConfig.fromJson(const {
        'web_push_public_key': '',
        'fcm_enabled': true,
      }),
      const EYZFlowPushConfig(fcmEnabled: true, webPushPublicKey: null),
    );
  });
}
