import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'device_id.dart';
import 'errors.dart';
import 'link_opener.dart';
import 'messaging.dart';
import 'models.dart';
import 'notifier.dart';

/// Called for every tap on an EYZFlow notification. When the app passes one,
/// the package does not open the link itself: call
/// [EYZFlowPush.openLink] for the default behaviour.
///
/// The tap that started the app reaches it after [EYZFlowPush.init] has
/// returned, so [EYZFlowPush.instance] is set by then.
typedef EYZFlowPushOpenHandler = FutureOr<void> Function(EYZFlowPushOpen open);

/// Called for errors in work the app did not call directly (registering a
/// rotated token, re-registering at start-up).
typedef EYZFlowPushErrorHandler = void Function(EYZFlowPushException error);

/// EYZFlow storefront push notifications for the signed-in viewer.
///
/// ```dart
/// final push = await EYZFlowPush.init(
///   storefrontId: storefrontId,
///   accessToken: () async => session.accessToken,
/// );
/// await push.enable(marketingOptIn: answer);
/// ```
class EYZFlowPush {
  /// Builds the package from its parts. Apps use [init]; tests and apps with
  /// their own push service pass fakes here, then call [start].
  @visibleForTesting
  EYZFlowPush.custom({
    required this.storefrontId,
    required EYZFlowAccessTokenProvider accessToken,
    required EYZFlowPushApi api,
    required EYZFlowPushMessaging messaging,
    EYZFlowPushNotifier? notifier,
    EYZFlowLinkOpener linkOpener = openNotificationLink,
    EYZFlowPushOpenHandler? onOpen,
    EYZFlowPushErrorHandler? onError,
    String? Function()? locale,
    String? platform,
    bool openLinksByDefault = true,
    DateTime Function()? clock,
  }) : _accessToken = accessToken,
       _api = api,
       _messaging = messaging,
       _notifier = notifier,
       _linkOpener = linkOpener,
       _onOpen = onOpen,
       _onError = onError,
       _locale = locale,
       _openLinksByDefault = openLinksByDefault,
       _clock = clock ?? DateTime.now,
       platform = platform ?? _platformName() {
    _opens = StreamController<EYZFlowPushOpen>.broadcast(onListen: _flushOpens);
  }

  static EYZFlowPush? _instance;

  /// Set once the tap that started this process has been routed, so a
  /// second [init] does not route it again: the local notifications plugin
  /// keeps returning the same launch details for the whole process.
  static bool _launchRouted = false;

  /// Forgets that the launch tap was routed. For tests, which run many
  /// set-ups in one process.
  @visibleForTesting
  static void debugResetLaunch() => _launchRouted = false;

  /// The object [init] made.
  static EYZFlowPush get instance =>
      _instance ??
      (throw StateError('Call EYZFlowPush.init before EYZFlowPush.instance.'));

  /// Sets up push for one storefront. Call it once at start-up, after
  /// `WidgetsFlutterBinding.ensureInitialized()`; calling it again replaces
  /// the previous set-up.
  ///
  /// - [accessToken] gives the signed-in viewer's access token, or null. It
  ///   is called before every request, so it may refresh the token.
  /// - [deviceId] replaces the stored `eyzflow.deviceId`; pass the id your
  ///   app already sends to EYZFlow, if it has its own.
  /// - [onOpen] handles taps; without it the package opens the link, unless
  ///   [openLinksByDefault] is false (for apps that route taps from [opens]).
  /// - [locale] gives the language notifications should be in (`de`); without
  ///   it EYZFlow uses the viewer's profile language.
  static Future<EYZFlowPush> init({
    required String storefrontId,
    required EYZFlowAccessTokenProvider accessToken,
    String? apiBaseUrl,
    String? deviceId,
    EYZFlowPushOpenHandler? onOpen,
    EYZFlowPushErrorHandler? onError,
    EYZFlowPushAndroidChannel androidChannel =
        const EYZFlowPushAndroidChannel(),
    String? Function()? locale,
    http.Client? httpClient,
    bool openLinksByDefault = true,
  }) async {
    await _instance?.dispose();
    _instance = null;
    final EYZFlowDeviceIdStore ids = deviceId == null || deviceId.isEmpty
        ? SharedPreferencesDeviceIdStore()
        : MemoryDeviceIdStore(deviceId);
    final push = EYZFlowPush.custom(
      storefrontId: storefrontId,
      accessToken: accessToken,
      api: EYZFlowPushApi(
        storefrontId: storefrontId,
        accessToken: accessToken,
        deviceId: ids.read,
        apiBaseUrl: apiBaseUrl ?? EYZFlowPushApi.defaultApiBaseUrl,
        client: httpClient,
      ),
      messaging: FirebasePushMessaging(),
      notifier: defaultTargetPlatform == TargetPlatform.android
          ? LocalNotificationsNotifier(channel: androidChannel)
          : null,
      onOpen: onOpen,
      onError: onError,
      locale: locale,
      openLinksByDefault: openLinksByDefault,
    );
    return install(push);
  }

  /// Makes [push] the [instance] and starts it. The instance is set before
  /// [start], so tap handlers can use it; if [start] fails it is disposed
  /// and [instance] is cleared again. [init] calls it.
  @visibleForTesting
  static Future<EYZFlowPush> install(EYZFlowPush push) async {
    final previous = _instance;
    if (previous != null && !identical(previous, push)) {
      await previous.dispose();
    }
    _instance = push;
    try {
      await push.start();
    } on Object {
      if (identical(_instance, push)) _instance = null;
      await push.dispose();
      rethrow;
    }
    return push;
  }

  final String storefrontId;

  /// The platform sent with the token (`android`, `ios`).
  final String? platform;

  final EYZFlowAccessTokenProvider _accessToken;
  final EYZFlowPushApi _api;
  final EYZFlowPushMessaging _messaging;
  final EYZFlowPushNotifier? _notifier;
  final EYZFlowLinkOpener _linkOpener;
  final EYZFlowPushOpenHandler? _onOpen;
  final EYZFlowPushErrorHandler? _onError;
  final String? Function()? _locale;
  final bool _openLinksByDefault;
  final DateTime Function() _clock;

  /// How long an open waits for a signed-in viewer before it is dropped.
  static const pendingOpenLifetime = Duration(hours: 24);

  /// Attempts per open that fail on the API's side; then it is dropped.
  static const _maxOpenAttempts = 2;

  /// The least time between the failed attempt and the one more try.
  static const _openRetryAfter = Duration(minutes: 1);

  late final StreamController<EYZFlowPushOpen> _opens;
  final _errors = StreamController<EYZFlowPushException>.broadcast();
  final _pendingOpens = <EYZFlowPushOpen>[];
  final _seenMessageIds = <String>{};
  final _subscriptions = <StreamSubscription<Object?>>[];
  SharedPreferences? _prefs;
  bool _enabled = false;
  String? _registeredToken;
  bool _started = false;
  bool _disposed = false;
  List<_PendingOpen> _pendingReports = [];
  Future<void> _reporting = Future<void>.value();
  AppLifecycleListener? _lifecycle;

  String get _enabledKey => 'eyzflow.push.enabled.$storefrontId';
  String get _pendingOpensKey => 'eyzflow.push.pendingOpens.$storefrontId';

  static String? _platformName() {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => null,
    };
  }

  /// Taps on EYZFlow notifications. A tap that happens before anything
  /// listens (the one that started the app) is kept until the first
  /// listener.
  ///
  /// Listening does not stop the default tap behaviour: without `onOpen` the
  /// package still opens the link. An app that routes taps from this stream
  /// passes `openLinksByDefault: false` to [init].
  Stream<EYZFlowPushOpen> get opens => _opens.stream;

  /// Errors from background work: a rotated token that could not be
  /// registered, a 401 at start-up. Also given to `onError`.
  Stream<EYZFlowPushException> get errors => _errors.stream;

  /// Whether this device registered with [enable] and has not been turned
  /// off with [disable] or [signOut]. Kept across app starts.
  bool get isEnabled => _enabled;

  /// Wires the push service, the tap routes and the token refresh, and
  /// re-registers the token when push was enabled in an earlier run.
  @visibleForTesting
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _prefs = await _loadPrefs();
    _enabled = _prefs?.getBool(_enabledKey) ?? false;
    _pendingReports = _loadPendingOpens();

    await _messaging.prepare();
    await _notifier?.init(
      (message) => _handleOpen(message, EYZFlowPushOpenSource.foreground),
    );

    _subscriptions
      ..add(
        _messaging.onMessageOpenedApp.listen(
          (message) => _handleOpen(message, EYZFlowPushOpenSource.background),
        ),
      )
      ..add(_messaging.onForegroundMessage.listen(_showForeground))
      ..add(_messaging.onTokenRefresh.listen(_onTokenRefresh));

    if (!_launchRouted) {
      final launch = await _messaging.initialMessage();
      if (launch != null) _handleOpen(launch, EYZFlowPushOpenSource.launch);
      final localLaunch = await _notifier?.launchMessage();
      if (localLaunch != null) {
        _handleOpen(localLaunch, EYZFlowPushOpenSource.launch);
      }
    }

    try {
      _lifecycle = AppLifecycleListener(
        onResume: () => unawaited(reportPendingOpens()),
      );
    } on Object catch (error) {
      debugPrint('[eyzflow-push] app lifecycle unavailable: $error');
    }

    if (_enabled) unawaited(_resync());
    unawaited(reportPendingOpens());
  }

  static Future<SharedPreferences?> _loadPrefs() async {
    try {
      return await SharedPreferences.getInstance();
    } on Object catch (error) {
      debugPrint('[eyzflow-push] preferences unavailable: $error');
      return null;
    }
  }

  /// Asks for notification permission, gets the FCM token and registers it
  /// for the signed-in viewer. [marketingOptIn] is the viewer's answer to
  /// "Get news and offers as notifications?"; leave it null to keep the
  /// answer on the API as it is (false for a new device).
  ///
  /// Throws [EYZFlowPushNotSignedInException] (before any prompt or request)
  /// when there is no access token, [EYZFlowPushPermissionDeniedException]
  /// when the viewer refuses, [EYZFlowPushTokenUnavailableException] when
  /// Firebase gives no token, and the API's errors.
  Future<EYZFlowPushState> enable({bool? marketingOptIn}) async {
    await _requireSignedIn();
    final permission = await _messaging.requestPermission();
    if (permission != EYZFlowPushPermission.granted) {
      throw const EYZFlowPushPermissionDeniedException();
    }
    final token = await _messaging.getToken();
    if (token == null || token.isEmpty) {
      throw const EYZFlowPushTokenUnavailableException();
    }
    final state = await _register(token, marketingOptIn: marketingOptIn);
    await _setEnabled(true);
    unawaited(reportPendingOpens());
    return state;
  }

  /// Saves the viewer's answer to news and offers on this device. Call
  /// [enable] first: the API answers 404 `no_push_token` otherwise.
  Future<EYZFlowPushState> setConsent(bool marketingOptIn) =>
      _api.setConsent(marketingOptIn);

  /// This device's push state on the API for the signed-in viewer.
  Future<EYZFlowPushState> state() => _api.state();

  /// The storefront's push setup; [EYZFlowPushConfig.fcmEnabled] says
  /// whether it sends to apps at all.
  Future<EYZFlowPushConfig> config() => _api.config();

  /// The answer to the system prompt, without asking.
  Future<EYZFlowPushPermission> permission() => _messaging.permission();

  /// Removes this device's token from EYZFlow: the viewer turned
  /// notifications off. Stops re-registering at once, even when the request
  /// fails; call it again to retry.
  Future<void> disable() async {
    await _setEnabled(false);
    _registeredToken = null;
    await _api.removeToken();
  }

  /// Call it before your app drops the viewer's session: it needs the access
  /// token. Removes the token from EYZFlow and deletes the FCM token so the
  /// next viewer on this device starts fresh. Local clean-up happens even if
  /// the request fails; the request's error is then rethrown.
  Future<void> signOut() async {
    Object? failure;
    StackTrace? failureStack;
    try {
      await disable();
    } on Object catch (error, stack) {
      failure = error;
      failureStack = stack;
    }
    try {
      await _messaging.deleteToken();
    } on Object catch (error) {
      debugPrint('[eyzflow-push] FCM token not deleted: $error');
    }
    if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
  }

  /// The default tap behaviour: opens [link] if it is an https URL or a deep
  /// link. Returns whether something opened it.
  Future<bool> openLink(String? link) async {
    final uri = parseNotificationLink(link);
    if (uri == null) return false;
    return _linkOpener(uri);
  }

  /// Sends the notification opens that waited for a signed-in viewer. The
  /// package calls it at start-up, after [enable], when the app comes back
  /// to the foreground and on every tap; call it after the viewer signs in
  /// to send them at once. Never throws.
  ///
  /// Opens older than [pendingOpenLifetime] are dropped unsent. An open the
  /// API could not take is tried once more later, then dropped.
  Future<void> reportPendingOpens() {
    final next = _reporting.then((_) => _sendPendingOpens());
    _reporting = next.catchError((Object error) {
      debugPrint('[eyzflow-push] opens not reported: $error');
    });
    return _reporting;
  }

  /// How many opens wait to be reported to EYZFlow. For tests.
  @visibleForTesting
  int get debugPendingOpenCount => _pendingReports.length;

  /// Stops listening. [init] calls it on the previous object.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    _lifecycle?.dispose();
    _lifecycle = null;
    await _opens.close();
    await _errors.close();
    _api.close();
    if (identical(_instance, this)) _instance = null;
  }

  Future<void> _requireSignedIn() async {
    final token = (await _accessToken())?.trim();
    if (token == null || token.isEmpty) {
      throw const EYZFlowPushNotSignedInException();
    }
  }

  Future<EYZFlowPushState> _register(String token, {bool? marketingOptIn}) {
    return _api
        .registerFcmToken(
          token: token,
          locale: _locale?.call(),
          platform: platform,
          marketingOptIn: marketingOptIn,
        )
        .then((state) {
          _registeredToken = token;
          return state;
        });
  }

  Future<void> _setEnabled(bool enabled) async {
    _enabled = enabled;
    try {
      await _prefs?.setBool(_enabledKey, enabled);
    } on Object catch (error) {
      debugPrint('[eyzflow-push] preference not saved: $error');
    }
  }

  /// At start-up: the token may have rotated while the app was closed.
  Future<void> _resync() async {
    try {
      if (await _messaging.permission() != EYZFlowPushPermission.granted) {
        return;
      }
      final token = await _messaging.getToken();
      if (token == null || token.isEmpty || !_enabled) return;
      await _register(token);
      unawaited(reportPendingOpens());
    } on EYZFlowPushNotSignedInException {
      // Nobody signed in: nothing to register until the app calls enable.
    } on EYZFlowPushException catch (error) {
      _report(error);
    } on Object catch (error) {
      debugPrint('[eyzflow-push] start-up registration failed: $error');
    }
  }

  Future<void> _onTokenRefresh(String token) async {
    if (!_enabled || token.isEmpty || token == _registeredToken) return;
    try {
      await _register(token);
    } on EYZFlowPushException catch (error) {
      _report(error);
    } on Object catch (error) {
      debugPrint('[eyzflow-push] rotated token not registered: $error');
    }
  }

  void _report(EYZFlowPushException error) {
    if (!_errors.isClosed) _errors.add(error);
    final handler = _onError;
    if (handler != null) {
      handler(error);
    } else {
      debugPrint('[eyzflow-push] $error');
    }
  }

  Future<void> _showForeground(EYZFlowPushMessage message) async {
    final notifier = _notifier;
    if (notifier == null) return;
    try {
      await notifier.show(message);
    } on Object catch (error) {
      debugPrint('[eyzflow-push] notification not shown: $error');
    }
  }

  void _handleOpen(EYZFlowPushMessage message, EYZFlowPushOpenSource source) {
    final id = message.messageId;
    if (id != null && !_seenMessageIds.add(id)) return;
    final open = EYZFlowPushOpen.fromData(
      message.data,
      source: source,
      messageId: id,
    );
    if (_opens.hasListener) {
      _opens.add(open);
    } else if (!_opens.isClosed) {
      _pendingOpens.add(open);
    }
    if (source == EYZFlowPushOpenSource.launch) {
      // The launch tap comes during start(), inside init(). Route it on a
      // later turn of the event loop, after init() has returned to the app,
      // so the handler can use EYZFlowPush.instance and what init's caller
      // set up next.
      Timer.run(() {
        if (_disposed) return;
        _launchRouted = true;
        unawaited(_route(open));
        unawaited(_reportOpen(open));
      });
    } else {
      unawaited(_route(open));
      unawaited(_reportOpen(open));
    }
  }

  /// Keeps the open until a signed-in viewer can report it, then reports
  /// it. Never throws and never delays the tap's routing.
  Future<void> _reportOpen(EYZFlowPushOpen open) async {
    try {
      if (!open.hasSender) return;
      final pending = _PendingOpen.of(open, _clock());
      _pendingReports
        ..removeWhere((entry) => entry.sameSender(pending))
        ..add(pending);
      await _savePendingOpens();
      await reportPendingOpens();
    } on Object catch (error) {
      debugPrint('[eyzflow-push] open not reported: $error');
    }
  }

  Future<void> _sendPendingOpens() async {
    if (_disposed) return;
    final now = _clock();
    final before = _pendingReports.length;
    _pendingReports.removeWhere(
      (entry) => now.difference(entry.at) > pendingOpenLifetime,
    );
    var changed = _pendingReports.length != before;
    try {
      if (_pendingReports.isEmpty) return;
      final token = (await _accessToken())?.trim();
      if (token == null || token.isEmpty) return;
      for (final entry in List.of(_pendingReports)) {
        if (_disposed) return;
        final tried = entry.triedAt;
        if (tried != null && now.difference(tried) < _openRetryAfter) continue;
        bool keep;
        try {
          await _api.reportOpen(
            campaignId: entry.campaignId,
            journeyId: entry.journeyId,
            journeyStepId: entry.journeyStepId,
          );
          keep = false;
        } on EYZFlowPushNotSignedInException {
          // Signed out in the meantime: keep the rest for the next viewer
          // session.
          return;
        } on Object catch (error) {
          entry
            ..attempts += 1
            ..triedAt = now;
          keep = _retryable(error) && entry.attempts < _maxOpenAttempts;
          debugPrint(
            '[eyzflow-push] open not reported'
            '${keep ? ', trying once more later' : ''}: $error',
          );
        }
        if (!keep) _pendingReports.remove(entry);
        changed = true;
      }
    } finally {
      if (changed) await _savePendingOpens();
    }
  }

  /// Network errors, server errors and the answers that may pass are worth
  /// one more try; any other 4xx (a bad push reference) is not.
  static bool _retryable(Object error) {
    if (error is EYZFlowPushNetworkException) return true;
    if (error is EYZFlowPushAuthException) return true;
    if (error is EYZFlowPushApiException) {
      final status = error.statusCode;
      return status == null || status >= 500 || status == 408 || status == 429;
    }
    return error is! ArgumentError;
  }

  List<_PendingOpen> _loadPendingOpens() {
    try {
      final raw = _prefs?.getString(_pendingOpensKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return [for (final item in decoded) ?_PendingOpen.fromJson(item)];
    } on Object catch (error) {
      debugPrint('[eyzflow-push] pending opens unreadable: $error');
      return [];
    }
  }

  Future<void> _savePendingOpens() async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      if (_pendingReports.isEmpty) {
        await prefs.remove(_pendingOpensKey);
      } else {
        await prefs.setString(
          _pendingOpensKey,
          jsonEncode([for (final entry in _pendingReports) entry.toJson()]),
        );
      }
    } on Object catch (error) {
      debugPrint('[eyzflow-push] pending opens not saved: $error');
    }
  }

  Future<void> _route(EYZFlowPushOpen open) async {
    try {
      final handler = _onOpen;
      if (handler != null) {
        await handler(open);
      } else if (_openLinksByDefault) {
        await openLink(open.link);
      }
    } on Object catch (error) {
      debugPrint('[eyzflow-push] tap handler failed: $error');
    }
  }

  void _flushOpens() {
    final pending = List.of(_pendingOpens);
    _pendingOpens.clear();
    // After the listener is attached: the stream delivers asynchronously.
    pending.forEach(_opens.add);
  }
}

/// A tap on a campaign or journey push, not yet reported to EYZFlow.
final class _PendingOpen {
  _PendingOpen({
    required this.at,
    this.campaignId,
    this.journeyId,
    this.journeyStepId,
    this.attempts = 0,
    this.triedAt,
  });

  factory _PendingOpen.of(EYZFlowPushOpen open, DateTime at) {
    final campaignId = open.campaignId;
    return campaignId != null
        ? _PendingOpen(at: at, campaignId: campaignId)
        : _PendingOpen(
            at: at,
            journeyId: open.journeyId,
            journeyStepId: open.journeyStepId,
          );
  }

  static _PendingOpen? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = json['at'];
    if (at is! int) return null;
    String? text(String key) {
      final value = json[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    final attempts = json['attempts'];
    final triedAt = json['tried_at'];
    final entry = _PendingOpen(
      at: DateTime.fromMillisecondsSinceEpoch(at),
      campaignId: text('campaign_id'),
      journeyId: text('journey_id'),
      journeyStepId: text('journey_step_id'),
      attempts: attempts is int ? attempts : 0,
      triedAt: triedAt is int
          ? DateTime.fromMillisecondsSinceEpoch(triedAt)
          : null,
    );
    final valid =
        entry.campaignId != null ||
        (entry.journeyId != null && entry.journeyStepId != null);
    return valid ? entry : null;
  }

  final DateTime at;
  final String? campaignId;
  final String? journeyId;
  final String? journeyStepId;
  int attempts;

  /// When the last failed attempt was made.
  DateTime? triedAt;

  bool sameSender(_PendingOpen other) =>
      other.campaignId == campaignId &&
      other.journeyId == journeyId &&
      other.journeyStepId == journeyStepId;

  Map<String, Object> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'campaign_id': ?campaignId,
    'journey_id': ?journeyId,
    'journey_step_id': ?journeyStepId,
    'attempts': attempts,
    'tried_at': ?triedAt?.millisecondsSinceEpoch,
  };
}
