# Firebase integration validation

The Android app uses Firebase project `loop-chat-e9f8e` and package `com.ibad.loopchat`. The package and project ID were verified against the existing FlutterFire options, Google Services JSON, and Android configuration.

## Files reviewed

- Flutter entry point and state in `lib/main.dart`, `lib/app.dart`, the former `lib/demo_store.dart`, and `lib/theme.dart`.
- Every existing screen in `lib/screens`, reusable widgets in `lib/widgets/shared.dart`, and the generated `lib/firebase_options.dart`.
- `pubspec.yaml`, `pubspec.lock`, `firebase.json`, the Android manifests, Gradle Kotlin DSL build and settings files, Gradle properties, and the wrapper version.
- The existing store, widget, and preview tests and `test/flutter_test_config.dart`.

## Files and behavior changed

- Added `lib/services/phone_auth.dart` for Firebase SMS verification, session observation, and sign-out. It normalizes Pakistani numbers and accepts international E.164 input. The auth screen handles a 30-second resend cooldown, automatic Android verification, invalid or expired codes, sending failures, and submission state.
- Added `lib/services/firestore_chat.dart` for account registration, profile edits, exact phone lookup, conversation and message streams, transactional sends, and read receipts. Added `lib/services/errors.dart` for user-facing error messages.
- Added `lib/chat_models.dart`, `lib/chat_store.dart`, and `lib/preferences.dart`. They replace `lib/demo_store.dart`. The store lives for the lifetime of the signed-in navigator. Firebase UID changes dispose the old session and listeners. Favorites and local message hiding are isolated by account.
- Updated `lib/main.dart`, `lib/app.dart`, and the five screens in `lib/screens`. The sign-in screen now fits a compact Android viewport, and the People tab finds registered accounts. The chat screen keeps search, copying, favorites, the responsive layout, and per-device Delete for me and Clear for me.
- Added `firestore.rules` and registered it in `firebase.json`. Rules restrict conversations and messages to their members and prevent unauthorized profile updates, collection-wide phone lookup, sender spoofing, and writes that bypass the atomic latest-message update.
- Updated `android/settings.gradle.kts`, `android/app/build.gradle.kts`, `android/.gitignore`, `android/app/src/main/AndroidManifest.xml`, and the package description in `pubspec.yaml`. The Gradle changes align Kotlin with the installed Firebase Auth SDK. The app uses the existing Firebase core, auth, and Firestore plugins and the existing SharedPreferences plugin.
- Updated `test/widget_test.dart` and `test/preview_test.dart`. Replaced the obsolete demo store tests with `test/chat_models_test.dart` and added test doubles in `test/support.dart`. Added the local emulator rules suite in `test/firestore_rules_test.mjs`.

## Verification

| Command | Result |
| --- | --- |
| `flutter pub get` | Passed. |
| `dart format` | Passed on the changed Dart files. |
| `flutter analyze --no-pub` | No issues found. |
| `flutter test --no-pub --reporter expanded` | 10 passed. The preview harness ran with screenshot capture disabled. |
| `flutter build apk --debug --no-pub` | Passed. Built [app-debug.apk](../build/app/outputs/flutter-apk/app-debug.apk) with Kotlin 2.4.0. Flutter emitted future compatibility warnings for Gradle 8.14.3 and AGP 8.11.1. |
| `firebase emulators:exec --only firestore --project demo-loop-chat 'node --test test/firestore_rules_test.mjs'` | Passed. Two test identities exchanged messages and a read receipt. The rules denied a third identity, phone directory listing, private profile access, and invalid writes. |
| `firebase firestore:databases:list --project loop-chat-e9f8e --non-interactive` | 403. The live Firestore API is disabled or has never been enabled in this project. |

APK verification confirmed the signature, package `com.ibad.loopchat`, and Internet permission. The public fingerprints for this debug APK are:

- SHA-1 `8C:48:5E:01:C5:9F:62:80:5E:AD:78:53:0F:0E:CB:46:A2:4E:4A:10`
- SHA-256 `59:DA:6A:CB:48:CE:53:2E:70:CA:8F:8F:CB:2F:A6:6E:4F:62:B1:D5:92:2A:D6:4E:5E:D6:49:B6:28:58:39:B1`

The Flutter tests use fake authentication and messaging services. The Firestore emulator uses an isolated demo project. Live SMS and an Android-to-Android conversation against the production project require the [Firebase Console setup](../README.md#firebase-setup) and [two-account check](../README.md#verify-with-two-accounts).
