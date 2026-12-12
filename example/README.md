# eyzflow_push example

A small app to try `eyzflow_push`: set up push for a storefront, turn
notifications on with the consent question, check the state, turn them off,
sign out, and see taps in the log.

## Firebase config (not in this repo)

The app needs the storefront's own Firebase config files. They are ignored by
git; never commit them.

1. In the storefront's Firebase project, add an Android app with package
   `com.eyzflow.push.example` and an iOS app with bundle id
   `com.eyzflow.push.example` (or change the ids to ones you own).
2. Put `google-services.json` in `android/app/`.
3. Put `GoogleService-Info.plist` in `ios/Runner/` and add it to the Runner
   target in Xcode.
4. iOS: set your team in Signing & Capabilities and add the **Push
   Notifications** capability. Upload your APNs key in Firebase.

Without `google-services.json` the Android app still builds (the Google
Services Gradle plugin is applied only when the file exists), but "Set up"
reports that Firebase is not set up.

## Run

```sh
flutter run \
  --dart-define=EYZFLOW_STOREFRONT_ID=<storefront id> \
  --dart-define=EYZFLOW_API_BASE_URL=https://api.eyzflow.com
```

Type a viewer access token from your sign-in into the app (it is not stored),
tap **Set up**, then **Turn on notifications**. Send a test campaign from the
dashboard to that viewer and tap the notification.

Tap **Sign out** before you throw the access token away: removing the token
needs it.
