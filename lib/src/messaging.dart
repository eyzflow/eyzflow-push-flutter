import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'models.dart';

/// The answer to the system notification prompt.
enum EYZFlowPushPermission {
  /// Not asked yet.
  notDetermined,

  /// Allowed (on iOS also provisional).
  granted,

  /// Refused, or turned off in the system settings.
  denied,
}

/// What the package needs from the push service. [FirebasePushMessaging] is
/// the real one; tests pass a fake.
abstract interface class EYZFlowPushMessaging {
  /// Prepares the push service (Firebase, iOS foreground presentation).
  Future<void> prepare();

  /// Asks the system for permission to show notifications.
  Future<EYZFlowPushPermission> requestPermission();

  /// The current answer, without asking.
  Future<EYZFlowPushPermission> permission();

  /// The registration token, or null when the service has none.
  Future<String?> getToken();

  /// New tokens when the service rotates them.
  Stream<String> get onTokenRefresh;

  /// Drops this device's token, so the next viewer gets a new one.
  Future<void> deleteToken();

  /// The notification tap that started the app, if any.
  Future<EYZFlowPushMessage?> initialMessage();

  /// Taps that brought the app back from the background.
  Stream<EYZFlowPushMessage> get onMessageOpenedApp;

  /// Messages that arrive while the app is in the foreground.
  Stream<EYZFlowPushMessage> get onForegroundMessage;
}

/// [EYZFlowPushMessaging] on `firebase_messaging`.
class FirebasePushMessaging implements EYZFlowPushMessaging {
  FirebasePushMessaging({FirebaseMessaging? messaging})
    : _messaging = messaging;

  FirebaseMessaging? _messaging;
  FirebaseMessaging get _fm => _messaging ??= FirebaseMessaging.instance;

  @override
  Future<void> prepare() async {
    if (Firebase.apps.isEmpty) {
      // Reads google-services.json / GoogleService-Info.plist. Apps that use
      // generated options call Firebase.initializeApp(options: ...) first.
      await Firebase.initializeApp();
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      // iOS shows the notification itself in the foreground (with the image
      // from a notification service extension) and reports the tap through
      // onMessageOpenedApp, so the package draws nothing there.
      await _fm.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
    }
  }

  static EYZFlowPushPermission _map(AuthorizationStatus status) =>
      switch (status) {
        AuthorizationStatus.authorized ||
        AuthorizationStatus.provisional => EYZFlowPushPermission.granted,
        AuthorizationStatus.denied ||
        AuthorizationStatus.deniedPermanently => EYZFlowPushPermission.denied,
        AuthorizationStatus.notDetermined =>
          EYZFlowPushPermission.notDetermined,
      };

  @override
  Future<EYZFlowPushPermission> requestPermission() async =>
      _map((await _fm.requestPermission()).authorizationStatus);

  @override
  Future<EYZFlowPushPermission> permission() async =>
      _map((await _fm.getNotificationSettings()).authorizationStatus);

  @override
  Future<String?> getToken() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      // FCM needs the APNs token first; it may take a moment after the
      // permission prompt. Simulators get one only on Apple silicon or T2
      // Macs running macOS 13+ with an iOS 16+ runtime.
      for (var attempt = 0; attempt < 5; attempt++) {
        if (await _fm.getAPNSToken() != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
      if (await _fm.getAPNSToken() == null) return null;
    }
    // EYZFlow sends with FCM HTTP v1 `message.token`, which takes the FCM
    // registration token, not the installation id that register() gives.
    // ignore: deprecated_member_use
    return _fm.getToken();
  }

  @override
  // The registration token, as for getToken.
  // ignore: deprecated_member_use
  Stream<String> get onTokenRefresh => _fm.onTokenRefresh;

  @override
  // The registration token, as for getToken.
  // ignore: deprecated_member_use
  Future<void> deleteToken() => _fm.deleteToken();

  @override
  Future<EYZFlowPushMessage?> initialMessage() async {
    final message = await _fm.getInitialMessage();
    return message == null ? null : fromRemoteMessage(message);
  }

  @override
  Stream<EYZFlowPushMessage> get onMessageOpenedApp =>
      FirebaseMessaging.onMessageOpenedApp.map(fromRemoteMessage);

  @override
  Stream<EYZFlowPushMessage> get onForegroundMessage =>
      FirebaseMessaging.onMessage.map(fromRemoteMessage);

  /// The package's view of a Firebase message. Data values that are not
  /// strings are turned into strings.
  static EYZFlowPushMessage fromRemoteMessage(RemoteMessage message) {
    final notification = message.notification;
    final image =
        notification?.android?.imageUrl ?? notification?.apple?.imageUrl;
    return EYZFlowPushMessage(
      messageId: message.messageId,
      title: notification?.title,
      body: notification?.body,
      imageUrl: image == null || image.isEmpty ? null : image,
      data: {
        for (final entry in message.data.entries)
          if (entry.value != null) entry.key: '${entry.value}',
      },
    );
  }
}
