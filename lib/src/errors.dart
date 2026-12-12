/// The error codes the EYZFlow API answers with, and the ones this package
/// adds for failures that never reach the API.
abstract final class EYZFlowPushErrorCode {
  /// The storefront has no FCM set up in the dashboard (400).
  static const pushNotConfigured = 'push_not_configured';

  /// A Web Push endpoint the API does not accept (400).
  static const invalidEndpoint = 'invalid_endpoint';

  /// A Web Push endpoint of an unknown push service (400).
  static const unknownPushService = 'unknown_push_service';

  /// Web Push keys the API cannot read (400).
  static const invalidSubscriptionKeys = 'invalid_subscription_keys';

  /// The FCM token was empty or malformed (400).
  static const tokenRequired = 'token_required';

  /// The consent was sent before the device registered a token (404).
  static const noPushToken = 'no_push_token';

  /// The app gave no viewer access token. No request was made.
  static const notSignedIn = 'not_signed_in';

  /// The API refused the viewer access token (401).
  static const unauthorized = 'unauthorized';

  /// The viewer did not allow notifications in the system prompt.
  static const permissionDenied = 'permission_denied';

  /// Firebase gave no registration token (on iOS: no APNs token yet, for
  /// example on a simulator or without the Push Notifications capability).
  static const tokenUnavailable = 'token_unavailable';

  /// The request did not reach the API, or timed out.
  static const network = 'network';

  /// Any other answer from the API.
  static const http = 'http';
}

/// Every error this package reports. Messages never contain access tokens,
/// FCM tokens or request bodies.
sealed class EYZFlowPushException implements Exception {
  const EYZFlowPushException(this.code, this.message, {this.statusCode});

  /// One of [EYZFlowPushErrorCode], or a code the API added later.
  final String code;

  /// A sentence for logs, safe to show to developers.
  final String message;

  /// The HTTP status, when the API answered.
  final int? statusCode;

  @override
  String toString() {
    final status = statusCode == null ? '' : ' $statusCode';
    return 'EYZFlowPushException($code$status): $message';
  }
}

/// No viewer access token: the package never registers anonymous devices.
final class EYZFlowPushNotSignedInException extends EYZFlowPushException {
  const EYZFlowPushNotSignedInException()
    : super(
        EYZFlowPushErrorCode.notSignedIn,
        'No viewer access token: sign the viewer in first.',
      );
}

/// The API answered 401: the access token expired or is not for this
/// storefront. The package does not retry; refresh the session and call
/// again.
final class EYZFlowPushAuthException extends EYZFlowPushException {
  const EYZFlowPushAuthException([String? message])
    : super(
        EYZFlowPushErrorCode.unauthorized,
        message ?? 'The viewer access token was refused.',
        statusCode: 401,
      );
}

/// The API answered with an error other than 401.
final class EYZFlowPushApiException extends EYZFlowPushException {
  const EYZFlowPushApiException(
    super.code,
    super.message, {
    required int super.statusCode,
  });
}

/// The viewer said no to the system notification prompt.
final class EYZFlowPushPermissionDeniedException extends EYZFlowPushException {
  const EYZFlowPushPermissionDeniedException()
    : super(
        EYZFlowPushErrorCode.permissionDenied,
        'Notifications are not allowed on this device.',
      );
}

/// Firebase gave no registration token.
final class EYZFlowPushTokenUnavailableException extends EYZFlowPushException {
  const EYZFlowPushTokenUnavailableException([String? message])
    : super(
        EYZFlowPushErrorCode.tokenUnavailable,
        message ?? 'Firebase gave no registration token for this device.',
      );
}

/// The request did not reach the API.
final class EYZFlowPushNetworkException extends EYZFlowPushException {
  const EYZFlowPushNetworkException(String message)
    : super(EYZFlowPushErrorCode.network, message);
}
