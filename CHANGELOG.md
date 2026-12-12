## 0.1.0 (unreleased)

First version.

- `EYZFlowPush.init`: one storefront, the viewer's access token through an
  async provider, optional API base URL and device id.
- `enable({marketingOptIn})`: asks the system for notification permission,
  gets the FCM token and registers it with `PUT .../push-token`.
- `setConsent`, `state`, `config`, `disable`, `signOut`.
- Rotated FCM tokens are registered again; at start-up the token is sent again
  when push was on in an earlier run.
- Foreground notifications on Android through `flutter_local_notifications`,
  with the campaign image when it loads within 5 seconds; on iOS the system
  shows them.
- Taps from a cold start, from the background and on foreground notifications
  reach `onOpen` and the `opens` stream once each; without `onOpen` the link
  opens, unless `openLinksByDefault: false` leaves taps to the `opens`
  stream.
- The tap that started the app reaches `onOpen` after `init` has returned
  (`EYZFlowPush.instance` is set), and is routed once per process even when
  `init` is called again.
- Device id shared with the EYZFlow Flutter player (`eyzflow.deviceId` in
  shared preferences).
- Pure Dart API client (`EYZFlowPushApi`) with an injectable `http.Client`.
