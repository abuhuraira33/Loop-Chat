# Loop Chat

Loop Chat is a Flutter app for real-time one-to-one messaging on Android. Sign in with a phone number, find another registered user by their exact number, and start a conversation. The app keeps the original responsive layout, themes, conversation search, and profile editor.

## Run on Android

Use Flutter 3.47 or later with Dart 3.13 or later, the Android SDK, and a supported JDK. From this directory:

```powershell
flutter pub get
flutter run
```

The Android package is `com.ibad.loopchat`. Firebase is configured for `loop-chat-e9f8e` through FlutterFire's `lib/firebase_options.dart` and `android/app/google-services.json`.

## Firebase setup

1. In [Firebase Authentication](https://console.firebase.google.com/project/loop-chat-e9f8e/authentication/providers), enable the **Phone** sign-in provider. For testing, add two distinct fictional numbers and six-digit codes under **Phone numbers for testing**. This exercises sign-in without sending an SMS.
2. In [Cloud Firestore](https://console.firebase.google.com/project/loop-chat-e9f8e/firestore), choose **Create database**, use the default database in Standard edition, and select the location for the project. If the Cloud Firestore API is still disabled, [enable it for this project](https://console.developers.google.com/apis/api/firestore.googleapis.com/overview?project=loop-chat-e9f8e).
3. Cloud Storage for Firebase requires the Blaze pay-as-you-go plan. Create the default bucket under **Databases & Storage → Storage**; its name should match `loop-chat-e9f8e.firebasestorage.app` in `firebase_options.dart`. Publish repository rules with `firebase deploy --only firestore:rules,storage --project loop-chat-e9f8e`.
4. From `android`, run `.\gradlew.bat signingReport`. Add the debug signing certificate's **SHA-1** and **SHA-256** in [Project settings → Your apps → Android](https://console.firebase.google.com/project/loop-chat-e9f8e/settings/general). Add the fingerprints for the production signing certificate before distributing a production build. SHA-256 is used for Play Integrity and SHA-1 for reCAPTCHA fallback.
5. For real SMS, set the SMS region policy in Authentication to allow the destinations you need, including Pakistan if applicable. Real verification SMS requires the Blaze plan and is subject to Firebase SMS quotas. If you run the web app, configure your hosted domain under Authentication → Settings → Authorized domains for the web reCAPTCHA flow.

[Firebase Phone Authentication for Flutter](https://firebase.google.com/docs/auth/flutter/phone-auth) · [Android verification and test numbers](https://firebase.google.com/docs/auth/android/phone-auth) · [Firebase Authentication limits](https://firebase.google.com/docs/auth/limits)

## Verify with two accounts

1. Run the debug build on two Android devices or emulator instances. On the first, sign in as account A. On the second, sign in as account B. For a test-number run, use the numbers and codes configured in the Console.
2. For each new account, enter a name on **Profile Setup** and save. Returning accounts open **Chats** directly. To distinguish existing accounts during the test, change their names in **You → Edit profile**.
3. On A, select **People → Find People**, enter B's full number, and choose **Find by phone**. Tap **Add Friend** and check **Requests → Outgoing** for **Pending**. On B, open **People** and accept the request shown at the top. Confirm both accounts appear in each other's **Friends** view.
4. On A, choose **Message** from **Friends** and send a message. Confirm the conversation appears under **Chats** on B without a refresh. Open it on B and reply. Confirm the reply and read receipt arrive on A.
5. Fully close and reopen both apps. Verify that each session is restored and the conversation and messages are still present. Sign out from **You** and verify that sign-in is required again.

## Data and access

| Firestore path | Purpose and access |
| --- | --- |
| `users/{uid}` | Private UID, verified phone number, and server timestamps. Only the account owner can read it. |
| `profiles/{uid}` | Display name, bio, and photo URL. The owner edits it. The owner and existing conversation partners can read it. |
| `phoneDirectory/{number}` | Exact lookup with the verified E.164 number. Returns the UID, display name, and published photo URL when available. Collection listing is denied. |
| `friendRequests/{pairId}` | One document per sorted UID pair. Both participants can see its status. Only the recipient can accept or reject a pending request. Accepted requests supply both friends lists. After rejection either participant can send again once seven days have elapsed on the Firestore clock. |
| `chats/{chatId}` | The two sorted UIDs, latest-message summary, and server timestamps. Creation is atomic with the first message. |
| `chats/{chatId}/messages/{messageId}` | Sender, recipient, text or voice-message URL and duration, timestamp, and read status. Access is restricted to participants. Only the recipient can set the read receipt. |

Authentication, profile lookup, and messaging use Firebase. Theme, accent, favorites, **Delete for me**, and **Clear for me** use local preferences. They are scoped to the Firebase account where applicable. Legacy demo users and messages are outside the Firestore data model.

Profile photos are uploaded to Cloud Storage at `profile_photos/{uid}.jpg`; their download URL is published in `profiles/{uid}.photoUrl` and the phone directory. Voice messages are stored at `voice_messages/{chatId}/{uid}/{messageId}.m4a`, with their download URL and duration saved in Firestore. Cloud Storage requires the Blaze plan, a provisioned default bucket, and the published `storage.rules`. Storage rules limit profile images to 256 KB and audio clips to 2 MB.

Publish the current Firestore rules before using friend requests against a live project. The requests query uses Firestore's single-field array index on `participants`.

## Local checks

```powershell
flutter analyze
flutter test
flutter build apk --debug
firebase emulators:exec --only firestore --project demo-loop-chat 'node --test test/firestore_rules_test.mjs'
```

The widget suite uses fake services. The rules suite uses the local Firestore emulator and simulated identities. Neither sends an SMS or writes to the live project. Use the two-account procedure above to verify the live Firebase project.

Existing screenshots are in [docs/screenshots](docs/screenshots). Run `flutter test test/preview_test.dart --dart-define=CAPTURE_PREVIEWS=true` to regenerate them with test data.
