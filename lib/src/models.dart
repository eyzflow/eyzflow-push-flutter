import 'package:meta/meta.dart';

/// The storefront's push setup, from `GET .../push-config`.
@immutable
final class EYZFlowPushConfig {
  const EYZFlowPushConfig({
    required this.fcmEnabled,
    required this.webPushPublicKey,
  });

  factory EYZFlowPushConfig.fromJson(Map<String, Object?> json) {
    final key = json['web_push_public_key'];
    return EYZFlowPushConfig(
      fcmEnabled: json['fcm_enabled'] == true,
      webPushPublicKey: key is String && key.isNotEmpty ? key : null,
    );
  }

  /// Whether the storefront sends to app FCM tokens.
  final bool fcmEnabled;

  /// The website's VAPID public key; apps do not need it.
  final String? webPushPublicKey;

  @override
  bool operator ==(Object other) =>
      other is EYZFlowPushConfig &&
      other.fcmEnabled == fcmEnabled &&
      other.webPushPublicKey == webPushPublicKey;

  @override
  int get hashCode => Object.hash(fcmEnabled, webPushPublicKey);

  @override
  String toString() => 'EYZFlowPushConfig(fcmEnabled: $fcmEnabled)';
}

/// This device's push state for the signed-in viewer.
@immutable
final class EYZFlowPushState {
  const EYZFlowPushState({
    required this.registered,
    required this.marketingOptIn,
  });

  factory EYZFlowPushState.fromJson(Map<String, Object?> json) =>
      EYZFlowPushState(
        registered: json['registered'] == true,
        marketingOptIn: json['marketing_opt_in'] == true,
      );

  /// No token on the API for this device and viewer.
  static const none = EYZFlowPushState(
    registered: false,
    marketingOptIn: false,
  );

  /// The device has a push token for this viewer.
  final bool registered;

  /// The viewer agreed to news and offers as notifications on this device.
  final bool marketingOptIn;

  @override
  bool operator ==(Object other) =>
      other is EYZFlowPushState &&
      other.registered == registered &&
      other.marketingOptIn == marketingOptIn;

  @override
  int get hashCode => Object.hash(registered, marketingOptIn);

  @override
  String toString() =>
      'EYZFlowPushState(registered: $registered, '
      'marketingOptIn: $marketingOptIn)';
}

/// A push message as the package sees it, whatever the platform.
@immutable
final class EYZFlowPushMessage {
  const EYZFlowPushMessage({
    this.messageId,
    this.title,
    this.body,
    this.imageUrl,
    this.data = const {},
  });

  final String? messageId;
  final String? title;
  final String? body;
  final String? imageUrl;

  /// The message's data; EYZFlow sends `campaign_id` and `link`.
  final Map<String, String> data;
}

/// Where a tap on a notification came from.
enum EYZFlowPushOpenSource {
  /// The tap started the app.
  launch,

  /// The tap brought the app back from the background.
  background,

  /// The tap was on a notification the package showed while the app was in
  /// the foreground.
  foreground,
}

/// A tap on an EYZFlow notification.
@immutable
final class EYZFlowPushOpen {
  const EYZFlowPushOpen({
    required this.campaignId,
    required this.link,
    required this.data,
    required this.source,
    this.messageId,
  });

  /// Builds an open from a message's data. An empty `link` becomes null.
  factory EYZFlowPushOpen.fromData(
    Map<String, String> data, {
    required EYZFlowPushOpenSource source,
    String? messageId,
  }) {
    String? nonEmpty(String? value) {
      final trimmed = value?.trim();
      return trimmed == null || trimmed.isEmpty ? null : trimmed;
    }

    return EYZFlowPushOpen(
      campaignId: nonEmpty(data['campaign_id']),
      link: nonEmpty(data['link']),
      data: Map.unmodifiable(data),
      source: source,
      messageId: messageId,
    );
  }

  /// The campaign that sent the notification.
  final String? campaignId;

  /// An https URL or the app's own deep link; null when the campaign has none.
  final String? link;

  /// The raw data of the message.
  final Map<String, String> data;

  final EYZFlowPushOpenSource source;

  final String? messageId;

  @override
  String toString() =>
      'EYZFlowPushOpen(campaignId: $campaignId, link: $link, '
      'source: ${source.name})';
}
