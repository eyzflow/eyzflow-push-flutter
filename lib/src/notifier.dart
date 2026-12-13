import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import 'models.dart';

/// The Android notification channel EYZFlow notifications are shown in.
///
/// Notifications that arrive while the app is in the background are shown by
/// Firebase in the app's default channel; point
/// `com.google.firebase.messaging.default_notification_channel_id` in the
/// AndroidManifest at the same [id] so both land in one channel.
@immutable
final class EYZFlowPushAndroidChannel {
  const EYZFlowPushAndroidChannel({
    this.id = 'eyzflow_push',
    this.name = 'News and offers',
    this.description,
    this.icon = '@mipmap/ic_launcher',
  });

  final String id;

  /// The name the viewer sees in the system settings.
  final String name;
  final String? description;

  /// The small icon, as an Android resource (`@drawable/ic_notification`).
  final String icon;
}

/// A tap on a notification the notifier showed, with its message data.
typedef EYZFlowLocalTap = void Function(EYZFlowPushMessage message);

/// Shows notifications that arrive in the foreground and reports taps on
/// them. [LocalNotificationsNotifier] is the real one.
abstract interface class EYZFlowPushNotifier {
  /// Sets up the channel and the tap callback.
  Future<void> init(EYZFlowLocalTap onTap);

  /// The notification tap that started the app, if it was one of ours.
  Future<EYZFlowPushMessage?> launchMessage();

  /// Shows [message] now.
  Future<void> show(EYZFlowPushMessage message);
}

/// [EYZFlowPushNotifier] on `flutter_local_notifications`, for Android.
/// iOS shows foreground notifications itself, so the package does not use
/// this there.
class LocalNotificationsNotifier implements EYZFlowPushNotifier {
  LocalNotificationsNotifier({
    this.channel = const EYZFlowPushAndroidChannel(),
    FlutterLocalNotificationsPlugin? plugin,
    http.Client? imageClient,
    this.imageTimeout = const Duration(seconds: 5),
    this.maxImageBytes = 5 * 1024 * 1024,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _imageClient = imageClient;

  final EYZFlowPushAndroidChannel channel;
  final Duration imageTimeout;
  final int maxImageBytes;
  final FlutterLocalNotificationsPlugin _plugin;
  final http.Client? _imageClient;

  static const _idKey = '_eyzflow_message_id';

  @override
  Future<void> init(EYZFlowLocalTap onTap) async {
    await _plugin.initialize(
      settings: InitializationSettings(
        android: AndroidInitializationSettings(channel.icon),
      ),
      onDidReceiveNotificationResponse: (response) {
        final message = decodePayload(response.payload);
        if (message != null) onTap(message);
      },
    );
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(
          AndroidNotificationChannel(
            channel.id,
            channel.name,
            description: channel.description,
            importance: Importance.high,
          ),
        );
  }

  @override
  Future<EYZFlowPushMessage?> launchMessage() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return decodePayload(details.notificationResponse?.payload);
  }

  @override
  Future<void> show(EYZFlowPushMessage message) async {
    if (message.title == null && message.body == null) return;
    final picture = await _image(message.imageUrl);
    final android = AndroidNotificationDetails(
      channel.id,
      channel.name,
      channelDescription: channel.description,
      importance: Importance.high,
      priority: Priority.high,
      largeIcon: picture == null ? null : ByteArrayAndroidBitmap(picture),
      styleInformation: picture == null
          ? BigTextStyleInformation(message.body ?? '')
          : BigPictureStyleInformation(
              ByteArrayAndroidBitmap(picture),
              hideExpandedLargeIcon: true,
            ),
    );
    await _plugin.show(
      id: notificationId(message),
      title: message.title,
      body: message.body,
      notificationDetails: NotificationDetails(android: android),
      payload: encodePayload(message),
    );
  }

  /// The image bytes, or null when there is none or it cannot be fetched in
  /// time: the notification is then shown without it.
  Future<Uint8List?> _image(String? url) async {
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return null;
    final client = _imageClient ?? http.Client();
    try {
      final response = await client.get(uri).timeout(imageTimeout);
      final type = response.headers['content-type'] ?? '';
      if (response.statusCode != 200 ||
          !type.startsWith('image/') ||
          response.bodyBytes.length > maxImageBytes) {
        return null;
      }
      return response.bodyBytes;
    } on Object {
      return null;
    } finally {
      if (_imageClient == null) client.close();
    }
  }

  /// A positive 31-bit id, stable for one message.
  @visibleForTesting
  static int notificationId(EYZFlowPushMessage message) {
    final seed =
        message.messageId ??
        message.data['campaign_id'] ??
        message.data['journey_step_id'] ??
        DateTime.now().microsecondsSinceEpoch.toString();
    return seed.hashCode & 0x7fffffff;
  }

  @visibleForTesting
  static String encodePayload(EYZFlowPushMessage message) => jsonEncode({
    ...message.data,
    if (message.messageId != null) _idKey: message.messageId,
  });

  @visibleForTesting
  static EYZFlowPushMessage? decodePayload(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map<String, Object?>) return null;
      final data = <String, String>{
        for (final entry in decoded.entries)
          if (entry.value is String && entry.key != _idKey)
            entry.key: entry.value! as String,
      };
      final id = decoded[_idKey];
      return EYZFlowPushMessage(
        messageId: id is String ? id : null,
        data: data,
      );
    } on FormatException {
      return null;
    }
  }
}
