import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'errors.dart';
import 'models.dart';

/// Gives the signed-in viewer's access token, or null when nobody is signed
/// in. Called before every request, so it may refresh the token.
typedef EYZFlowAccessTokenProvider = Future<String?> Function();

/// The EYZFlow storefront push endpoints. Pure Dart: pass your own
/// [http.Client] to test it or to add logging (never log the headers).
class EYZFlowPushApi {
  EYZFlowPushApi({
    required this.storefrontId,
    required EYZFlowAccessTokenProvider accessToken,
    required Future<String> Function() deviceId,
    String apiBaseUrl = defaultApiBaseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _accessToken = accessToken,
       _deviceId = deviceId,
       _base = _trimSlash(apiBaseUrl),
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  static const defaultApiBaseUrl = 'https://api.eyzflow.com';

  final String storefrontId;
  final Duration timeout;
  final EYZFlowAccessTokenProvider _accessToken;
  final Future<String> Function() _deviceId;
  final String _base;
  final http.Client _client;
  final bool _ownsClient;

  static String _trimSlash(String url) {
    var out = url.trim();
    while (out.endsWith('/')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  Uri _uri(String suffix) => Uri.parse(
    '$_base/v1/content/storefront/'
    '${Uri.encodeComponent(storefrontId)}/$suffix',
  );

  /// `GET .../push-config`: no viewer needed.
  Future<EYZFlowPushConfig> config() async {
    final response = await _send(
      () => _client.get(
        _uri('push-config'),
        headers: const {'Accept': 'application/json'},
      ),
    );
    return EYZFlowPushConfig.fromJson(_json(response));
  }

  /// `PUT .../push-token` with an FCM registration token. Leave
  /// [marketingOptIn] null to keep the viewer's answer as it is (false for a
  /// new token). Call again whenever FCM rotates the token.
  Future<EYZFlowPushState> registerFcmToken({
    required String token,
    String? locale,
    String? platform,
    bool? marketingOptIn,
  }) async {
    final body = <String, Object>{
      'provider': 'fcm',
      'token': token,
      if (locale != null && locale.isNotEmpty) 'locale': locale,
      if (platform != null && platform.isNotEmpty) 'platform': platform,
      'marketing_opt_in': ?marketingOptIn,
    };
    final headers = await _viewerHeaders(json: true);
    final response = await _send(
      () => _client.put(
        _uri('push-token'),
        headers: headers,
        body: jsonEncode(body),
      ),
    );
    return EYZFlowPushState.fromJson(_json(response));
  }

  /// `PUT .../push-token/consent`. 404 `no_push_token` when the device has
  /// not registered yet.
  Future<EYZFlowPushState> setConsent(bool marketingOptIn) async {
    final headers = await _viewerHeaders(json: true);
    final response = await _send(
      () => _client.put(
        _uri('push-token/consent'),
        headers: headers,
        body: jsonEncode({'marketing_opt_in': marketingOptIn}),
      ),
    );
    return EYZFlowPushState.fromJson(_json(response));
  }

  /// `GET .../push-token`: whether this device has a token and the answer.
  Future<EYZFlowPushState> state() async {
    final headers = await _viewerHeaders();
    final response = await _send(
      () => _client.get(_uri('push-token'), headers: headers),
    );
    return EYZFlowPushState.fromJson(_json(response));
  }

  /// `DELETE .../push-token`: on sign-out, or when the viewer turns
  /// notifications off.
  Future<void> removeToken() async {
    final headers = await _viewerHeaders();
    await _send(() => _client.delete(_uri('push-token'), headers: headers));
  }

  /// `POST .../push-opens`: the viewer opened a push, so the campaign or
  /// journey that sent it gets credit for what the viewer buys next. Pass
  /// [campaignId] for a campaign push, or [journeyId] and [journeyStepId]
  /// for a journey push; with a campaign id the journey ids are not sent.
  /// Safe to repeat: a repeat only moves the last-opened time.
  ///
  /// Throws [ArgumentError] when neither a campaign id nor both journey ids
  /// are given; no request is made then.
  Future<void> reportOpen({
    String? campaignId,
    String? journeyId,
    String? journeyStepId,
  }) async {
    final Map<String, String> body;
    if (campaignId != null && campaignId.isNotEmpty) {
      body = {'campaign_id': campaignId};
    } else if (journeyId != null &&
        journeyId.isNotEmpty &&
        journeyStepId != null &&
        journeyStepId.isNotEmpty) {
      body = {'journey_id': journeyId, 'journey_step_id': journeyStepId};
    } else {
      throw ArgumentError(
        'Pass a campaign id, or a journey id and a journey step id.',
      );
    }
    final headers = await _viewerHeaders(json: true);
    await _send(
      () => _client.post(
        _uri('push-opens'),
        headers: headers,
        body: jsonEncode(body),
      ),
    );
  }

  /// Closes the HTTP client when this object made it.
  void close() {
    if (_ownsClient) _client.close();
  }

  Future<Map<String, String>> _viewerHeaders({bool json = false}) async {
    final token = (await _accessToken())?.trim();
    if (token == null || token.isEmpty) {
      throw const EYZFlowPushNotSignedInException();
    }
    final deviceId = await _deviceId();
    return {
      'Accept': 'application/json',
      'Authorization': 'Bearer $token',
      'x-device-id': deviceId,
      if (json) 'Content-Type': 'application/json',
    };
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    final http.Response response;
    try {
      response = await request().timeout(timeout);
    } on TimeoutException {
      throw const EYZFlowPushNetworkException('The EYZFlow API timed out.');
    } on http.ClientException catch (error) {
      throw EYZFlowPushNetworkException(
        'The EYZFlow API could not be reached: ${error.message}',
      );
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response;
    }
    throw _error(response);
  }

  static EYZFlowPushException _error(http.Response response) {
    final status = response.statusCode;
    String? code;
    String? message;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, Object?>) {
        final rawCode = decoded['code'] ?? decoded['errorCode'];
        if (rawCode is String && rawCode.isNotEmpty) code = rawCode;
        final rawMessage = decoded['message'];
        if (rawMessage is String) {
          message = rawMessage;
        } else if (rawMessage is List) {
          message = rawMessage.whereType<String>().join('; ');
        }
      }
    } on FormatException {
      // Not JSON (a proxy's page): the status says enough.
    }
    if (status == 401) return EYZFlowPushAuthException(message);
    return EYZFlowPushApiException(
      code ?? EYZFlowPushErrorCode.http,
      (message == null || message.isEmpty)
          ? 'The EYZFlow API answered $status.'
          : message,
      statusCode: status,
    );
  }

  static Map<String, Object?> _json(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, Object?>) return decoded;
    } on FormatException {
      // Falls through.
    }
    throw EYZFlowPushApiException(
      EYZFlowPushErrorCode.http,
      'The EYZFlow API answered with something other than JSON.',
      statusCode: response.statusCode,
    );
  }
}
