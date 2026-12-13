# eyzflow_push

Push notifications from an EYZFlow storefront, for Flutter apps on iOS and
Android.

The package:

- registers the signed-in viewer's FCM token with EYZFlow, and again whenever
  Firebase rotates it;
- keeps the viewer's answer to "Get news and offers as notifications?"
  (marketing consent), separate from the system permission prompt;
- shows notifications that arrive while the app is open (Android: with the
  campaign image; iOS: the system shows them);
- routes taps to your app, or opens the campaign link;
- reports each opened notification to EYZFlow, so campaigns and journeys get
  revenue credit;
- removes the token when the viewer signs out or turns notifications off.

It never registers anonymous visitors: without a viewer access token it makes
no request.

## Requirements

- Flutter 3.44 or later, Dart 3.12 or later.
- Android 7.0 (API 24) or later; the app compiles against SDK 37 and enables
  core library desugaring (see Android setup).
- iOS: the minimum version `firebase_messaging` sets. Simulators get an APNs
  token only on Apple silicon or T2 Macs with macOS 13 or later, Xcode 14 or
  later and an iOS 16 or later runtime; a real device is still the reliable
  test for delivery.
- A Firebase project for the storefront, connected in the EYZFlow dashboard.

## Install

```sh
flutter pub add eyzflow_push
```

or in `pubspec.yaml`:

```yaml
dependencies:
  eyzflow_push: ^0.2.0
```

From git, pinned to the release:

```yaml
dependencies:
  eyzflow_push:
    git:
      url: https://github.com/eyzflow/eyzflow-push-flutter.git
      ref: v0.2.0
```

## Storefront setup

Push needs a few things on the storefront side first. Do them once per
storefront.

1. **Firebase project.** Use one Firebase project per storefront. Add your
   Android app (package name) and iOS app (bundle id) to it.
2. **App config files.** Download `google-services.json` into
   `android/app/` and `GoogleService-Info.plist` into `ios/Runner/` (add it to
   the Runner target in Xcode). Or run `flutterfire configure` and call
   `Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform)`
   before `EYZFlowPush.init`. Never commit these files to a public repo.
3. **APNs key.** In the Apple Developer account, create an APNs auth key
   (.p8). Upload it in Firebase: Project settings, Cloud Messaging, Apple app
   configuration.
4. **Dashboard.** In the EYZFlow dashboard, open the storefront's Push
   settings and paste the Firebase service account JSON (Firebase: Project
   settings, Service accounts, Generate new private key). The website's Web
   Push (VAPID) keys are made there too; apps do not need them.

`EYZFlowPush.instance.config()` tells you whether the storefront sends to apps
(`fcmEnabled`).

### Android setup

In `android/app/build.gradle.kts`:

```kotlin
plugins {
    id("com.android.application")
    id("com.google.gms.google-services")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    compileSdk = 37
    compileOptions {
        isCoreLibraryDesugaringEnabled = true
    }
    defaultConfig {
        minSdk = 24
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
```

Add `id("com.google.gms.google-services") version "4.4.4" apply false` to the
plugins in `android/settings.gradle.kts`.

In `AndroidManifest.xml`, inside `<application>`, point Firebase's background
notifications at the channel the package creates, so all EYZFlow
notifications share one channel:

```xml
<meta-data
    android:name="com.google.firebase.messaging.default_notification_channel_id"
    android:value="eyzflow_push" />
```

And outside `<application>`:

```xml
<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
```

### iOS setup

- In Xcode, Runner target, Signing & Capabilities: add **Push
  Notifications** and **Background Modes** with **Remote notifications**.
- Images in iOS notifications need a Notification Service Extension that
  downloads `fcm_options.image` (EYZFlow sends `mutable-content: 1`). Follow
  Firebase's "Send an image in the notification payload" guide for iOS; the
  package itself does not add one. Without it, iOS shows the text only.

## Quick start

```dart
import 'package:eyzflow_push/eyzflow_push.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EYZFlowPush.init(
    storefrontId: 'your-storefront-id',
    accessToken: () async => auth.currentViewerAccessToken(), // or null
  );
  runApp(const MyApp());
}
```

After the viewer signs in, and at a moment that makes sense to them:

```dart
try {
  final state = await EYZFlowPush.instance.enable(marketingOptIn: agreed);
} on EYZFlowPushPermissionDeniedException {
  // The viewer said no in the system prompt.
} on EYZFlowPushException catch (error) {
  // error.code: see the API reference.
}
```

`enable` asks the system for permission, gets the FCM token and registers it.
Call it again any time; it is safe to repeat.

## Consent

Marketing consent is its own question. Ask it in your own words, then send the
answer. The package never assumes yes.

```dart
final agreed = await showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Get news and offers as notifications?'),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No thanks')),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes')),
    ],
  ),
);
await EYZFlowPush.instance.enable(marketingOptIn: agreed ?? false);

// Later, from a settings screen:
await EYZFlowPush.instance.setConsent(false);
final state = await EYZFlowPush.instance.state(); // registered, marketingOptIn
```

Leave `marketingOptIn` out of `enable` to keep the answer EYZFlow already has
(a new device starts at false). `setConsent` before `enable` fails with
`no_push_token`.

## Sign-out and turning notifications off

Call `signOut` **before** your app clears the viewer's session: removing the
token needs the access token.

```dart
await EYZFlowPush.instance.signOut(); // removes the token, deletes the FCM token
await auth.signOut();
```

When the viewer turns notifications off in your app, call `disable()`. Both
stop re-registering at once, even if the request fails; the error is still
thrown so you can retry.

## Tap handling

A tap on an EYZFlow notification gives an `EYZFlowPushOpen`: `campaignId`
for a campaign push, or `journeyId` and `journeyStepId` for a journey push,
`link` (an https URL or your app's deep link, null when the campaign has
none), the raw `data`, and where it came from (`launch`, `background`,
`foreground`).

Each tap has one owner:

1. `onOpen`, when you pass one;
2. otherwise the package, which opens the link: https links in the app that
   claims them or the browser, deep links through the platform;
3. nobody, when you pass `openLinksByDefault: false`: route taps from the
   `opens` stream yourself.

With `onOpen`, your app decides:

```dart
await EYZFlowPush.init(
  storefrontId: storefrontId,
  accessToken: tokenProvider,
  onOpen: (open) async {
    if (!await appRouter.tryOpen(open.link)) {
      await EYZFlowPush.instance.openLink(open.link); // the default
    }
  },
);
```

The tap that started the app reaches `onOpen` after `init` has returned, so
`EYZFlowPush.instance` is set. It comes on the next turn of the event loop,
which can be before `runApp` has built your router. If your router is built
later, route taps from the stream instead.

`EYZFlowPush.instance.opens` is a stream of the same taps. The tap that started
the app is kept until the first listener, so a listener added after `init`
still gets it. Listening does not turn off the default: an app that routes
from the stream passes `openLinksByDefault: false`, or each tap is handled
twice.

```dart
final push = await EYZFlowPush.init(
  storefrontId: storefrontId,
  accessToken: tokenProvider,
  openLinksByDefault: false,
);
push.opens.listen((open) => appRouter.go(open.link));
```

Each message is delivered once, whichever route reported it, and the tap that
started the app is routed once per process, even if you call `init` again.

## Opens and revenue

Opens are reported automatically. When the viewer taps an EYZFlow
notification, the package tells EYZFlow which campaign, or which journey and
step, sent it (`POST .../push-opens`). EYZFlow then gives that campaign or
journey revenue credit for what the viewer buys next. Your app does nothing for it, whichever route
handles the tap (`onOpen`, the `opens` stream or the default link).

- Each tap is reported once, and reporting never delays or blocks the tap:
  the link opens even when EYZFlow cannot be reached.
- A tap while nobody is signed in is kept on the device, also across
  restarts, and sent once a viewer is signed in: at start-up, after
  `enable`, when the app comes back to the foreground and on the next tap.
  Call `EYZFlowPush.instance.reportPendingOpens()` right after sign-in to
  send it at once. A kept open is dropped after 24 hours.
- When EYZFlow cannot take it (no network, a server error), it is tried once
  more a minute or more later, then dropped. These failures are logged in
  debug builds, never thrown or sent to `onError`.

## API reference

`EYZFlowPush.init({...})` sets up push and returns the instance (also
`EYZFlowPush.instance`). Calling it again replaces the previous set-up.

| Parameter | |
|---|---|
| `storefrontId` | Required. The storefront's id. |
| `accessToken` | Required. `Future<String?> Function()`: the viewer's access token, or null. Called before every request. |
| `apiBaseUrl` | Default `https://api.eyzflow.com`. |
| `deviceId` | Your own device id. Default: `eyzflow.deviceId` in shared preferences, the id the EYZFlow Flutter player uses, created as a UUID v4 when missing. |
| `onOpen` | Tap handler. Without it the link opens. |
| `openLinksByDefault` | Default `true`. `false`: without `onOpen`, nothing opens the link; route taps from `opens`. |
| `onError` | Errors from background work (rotated token, start-up). Also on `errors`. |
| `androidChannel` | `EYZFlowPushAndroidChannel(id, name, description, icon)`. Default id `eyzflow_push`, name "News and offers", icon `@mipmap/ic_launcher`. |
| `locale` | `String? Function()`: the language for notifications (`de`). Default: the viewer's profile language. |
| `httpClient` | Your own `http.Client`. |

| Member | |
|---|---|
| `enable({bool? marketingOptIn})` | Permission, token, register. Returns `EYZFlowPushState`. |
| `setConsent(bool)` | Saves the consent answer. |
| `state()` | `EYZFlowPushState(registered, marketingOptIn)` from EYZFlow. |
| `config()` | `EYZFlowPushConfig(fcmEnabled, webPushPublicKey)`. |
| `permission()` | The system answer, without asking. |
| `disable()` | Removes this device's token from EYZFlow. |
| `signOut()` | `disable()` plus deleting the FCM token. |
| `openLink(String?)` | The default tap behaviour. |
| `reportPendingOpens()` | Sends opens kept while nobody was signed in. Call it after sign-in; never throws. |
| `opens` | Stream of `EYZFlowPushOpen`. |
| `errors` | Stream of `EYZFlowPushException` from background work. |
| `isEnabled` | Whether push is on for this device (kept across starts). |
| `dispose()` | Stops listening. |

Errors are `EYZFlowPushException` subclasses with a `code`:

| Code | When |
|---|---|
| `not_signed_in` | No access token. No request was made. |
| `unauthorized` | 401: the token expired or is for another storefront. Not retried. |
| `permission_denied` | The viewer refused notifications. |
| `token_unavailable` | Firebase gave no token (iOS: no APNs token). |
| `push_not_configured` | The storefront has no FCM set up in the dashboard. |
| `token_required` | The FCM token was empty. |
| `no_push_token` | `setConsent` before `enable`. |
| `network` | No answer from the API, or a timeout (15 s). |
| `http` | Any other API error. |

`EYZFlowPushApi` is the pure Dart client underneath (`config`,
`registerFcmToken`, `setConsent`, `state`, `removeToken`, `reportOpen`), for apps that drive
Firebase themselves.

The package never logs access tokens, FCM tokens or request bodies.

## Troubleshooting

- **`Firebase is not set up` / `No Firebase App`**: the config files are
  missing, or `Firebase.initializeApp(options: ...)` was not called first.
- **`token_unavailable` on iOS**: check the Push Notifications capability
  and the APNs key uploaded to Firebase. On a simulator, it needs an Apple
  silicon or T2 Mac with macOS 13+, Xcode 14+ and an iOS 16+ runtime;
  otherwise run on a device.
- **A tap opens the link twice, or opens the browser over your own
  routing**: you listen to `opens` without `onOpen`. Pass
  `openLinksByDefault: false`.
- **`push_not_configured`**: paste the service account JSON in the
  dashboard's Push settings for this storefront.
- **`unauthorized`**: refresh the viewer's session and call again. The
  package does not retry on its own.
- **Nothing shows on Android 13+**: the viewer must allow notifications; call
  `enable` to ask.
- **Background notifications land in a "Miscellaneous" channel**: add the
  `default_notification_channel_id` meta-data above.
- **No image on iOS**: add a Notification Service Extension.
- **A device counts twice in the dashboard**: pass the same `deviceId` your
  app sends to EYZFlow elsewhere, or let the package and the player share
  `eyzflow.deviceId`.

## Example

[`example/`](example) is a small app to try it: enter a storefront id and a
viewer access token, turn notifications on, answer the consent question, and
see taps. It needs the storefront's own Firebase config files; see
[example/README.md](example/README.md).

## License

MIT. See [LICENSE](LICENSE).
