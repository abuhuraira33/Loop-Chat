import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loop_chat/chat_models.dart';
import 'package:loop_chat/screens/chat_screen.dart';
import 'package:loop_chat/screens/home_screen.dart';
import 'package:loop_chat/widgets/shared.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

Future<void> openApp(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  TestBackend? backend,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(await testApp(backend: backend));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'compact sign-in validates number, rejects bad code and follows auth session',
    (tester) async {
      final auth = TestAuth(null);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        await testApp(auth: auth, backend: TestBackend(hasProfile: false)),
      );
      await tester.pumpAndSettle();
      final send = find.byKey(const Key('generate-otp'));
      final phone = find.byKey(const Key('phone-input'));
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.text('Please enter your phone number.'), findsOneWidget);
      await tester.enterText(phone, '12345');
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid mobile number.'), findsOneWidget);
      await tester.enterText(phone, '03001234567');
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(auth.requestedNumber, '+923001234567');
      expect(auth.requests, 1);
      expect(find.text('Verify phone number'), findsOneWidget);
      final resend = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Resend code in 30s'),
      );
      expect(resend.onPressed, isNull);

      final verify = find.byKey(const Key('verify-otp'));
      final input = find.byKey(const Key('otp-input'));
      await tester.tap(verify);
      await tester.pumpAndSettle();
      expect(find.text('Please enter the OTP code.'), findsOneWidget);
      await tester.enterText(input, '1234');
      await tester.tap(verify);
      await tester.pumpAndSettle();
      expect(find.text('Enter the six-digit code.'), findsOneWidget);
      await tester.enterText(input, '123456');
      await tester.tap(verify);
      await tester.pumpAndSettle();
      expect(find.text('That code is incorrect. Try again.'), findsOneWidget);
      expect(auth.session, isNull);
      await tester.enterText(input, '654321');
      await tester.tap(verify);
      await tester.pumpAndSettle();
      expect(find.text('Profile Setup'), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows SMS failure and handles automatic verification', (
    tester,
  ) async {
    final auth = TestAuth(null)
      ..sendError = FirebaseAuthException(code: 'quota-exceeded');
    await tester.pumpWidget(await testApp(auth: auth));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('phone-input')),
      '+923001234567',
    );
    await tester.tap(find.byKey(const Key('generate-otp')));
    await tester.pumpAndSettle();
    expect(
      find.text('SMS quota was reached. Try again later.'),
      findsOneWidget,
    );
    auth.sendError = null;
    auth.autoVerify = true;
    await tester.tap(find.byKey(const Key('generate-otp')));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('Profile Setup'), findsNothing);
    await tester.tap(find.text('You'));
    await tester.pumpAndSettle();
    expect(find.text('Existing Loop User'), findsOneWidget);
    expect(find.text('Already set up'), findsOneWidget);
  });

  testWidgets(
    'profile setup validates, keeps its draft on failure and waits for save',
    (tester) async {
      final backend = TestBackend(hasProfile: false)..failProfileSave = true;
      await openApp(tester, size: const Size(320, 640), backend: backend);
      final name = find.byKey(const Key('profile-name'));
      final bio = find.byKey(const Key('profile-bio'));
      final save = find.byKey(const Key('save-profile'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Please enter a name.'), findsOneWidget);
      expect(backend.profileSaves, 0);

      await tester.enterText(name, '  New Loop User  ');
      await tester.enterText(bio, 'First profile');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Could not connect. Check your internet connection and try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('  New Loop User  '), findsOneWidget);
      expect(find.text('First profile'), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
      expect(await backend.findByPhone(owner.phoneNumber), isNull);

      final gate = Completer<void>();
      backend
        ..failProfileSave = false
        ..profileSaveGate = gate;
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pump();
      expect(find.byType(HomeScreen), findsNothing);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      final profile = await backend.findByPhone(owner.phoneNumber);
      expect(profile?.name, 'New Loop User');
      expect(profile?.bio, 'First profile');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'restored session resumes incomplete setup and skips it after save',
    (tester) async {
      final backend = TestBackend(hasProfile: false);
      await openApp(tester, backend: backend);
      expect(find.text('Profile Setup'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(await testApp(backend: backend));
      await tester.pumpAndSettle();
      expect(find.text('Profile Setup'), findsOneWidget);
      expect(find.byKey(const Key('phone-input')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('profile-name')),
        'Setup complete',
      );
      final save = find.byKey(const Key('save-profile'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(await testApp(backend: backend));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('Profile Setup'), findsNothing);
      expect(backend.profileSaves, 1);
    },
  );

  testWidgets('search, send error with retained draft, live reply and back', (
    tester,
  ) async {
    final backend = TestBackend();
    await openApp(tester, backend: backend);
    await tester.enterText(find.byKey(const Key('search')), 'no such contact');
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('search')), 'Abdul');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abdul Ahad'));
    await tester.pumpAndSettle();
    final input = find.byKey(const Key('message-input'));
    final send = find.byKey(const Key('send-message'));
    await tester.enterText(input, 'Hello from Loop');
    await tester.pump();
    backend.failSend = true;
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, 'Hello from Loop');
    expect(
      find.text(
        'Could not connect. Check your internet connection and try again.',
      ),
      findsOneWidget,
    );
    backend.failSend = false;
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    expect(find.text('Hello from Loop'), findsOneWidget);
    await backend.send(friend.uid, owner.uid, 'Live reply');
    await tester.pumpAndSettle();
    expect(find.text('Live reply'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Loop Chat'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile editing, theme, exact number discovery and sign out', (
    tester,
  ) async {
    final backend = TestBackend();
    await openApp(tester, backend: backend);
    expect(backend.activeFriendListeners, 1);
    await tester.tap(find.text('You'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit profile'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('profile-name')), 'Loop User');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Loop User'), findsOneWidget);
    await tester.tap(find.text('Dark appearance'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );

    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('search'));
    final lookup = find.byKey(const Key('find-by-phone'));
    await tester.enterText(search, owner.phoneNumber);
    await tester.tap(lookup);
    await tester.pumpAndSettle();
    expect(find.text('This is your own number.'), findsOneWidget);
    await tester.enterText(search, otherNumber);
    await tester.tap(lookup);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Message'));
    await tester.pumpAndSettle();
    expect(find.text('Start a little conversation'), findsOneWidget);
    expect(find.text('Zain Malik'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('You'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('phone-input')), findsOneWidget);
    expect(backend.activeFriendListeners, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a sent request appears in Outgoing and acceptance updates Friends live',
    (tester) async {
      final backend = TestBackend();
      await openApp(tester, backend: backend);
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('search')), otherNumber);
      await tester.tap(find.byKey(const Key('find-by-phone')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Friend'));
      await tester.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Add Friend'), findsNothing);
      expect(
        (await backend.watchConversations(owner.uid).first).any(
          (chat) => chat.peerId == other.uid,
        ),
        isFalse,
      );
      await tester.tap(find.text('Requests'));
      await tester.pumpAndSettle();
      expect(find.text('Outgoing'), findsOneWidget);
      expect(find.text(other.name), findsOneWidget);
      expect(find.text('Accept'), findsNothing);

      await tester.tap(find.text('Friends'));
      await tester.pumpAndSettle();
      expect(find.text('Accepted friends will appear here.'), findsOneWidget);
      await backend.respond(other.uid, owner.uid, FriendRequestStatus.accepted);
      await tester.pumpAndSettle();
      expect(find.text(other.name), findsOneWidget);
      await tester.tap(find.text('Message'));
      await tester.pumpAndSettle();
      expect(find.text('Start a little conversation'), findsOneWidget);
    },
  );

  testWidgets('incoming requests update live and can be accepted or rejected', (
    tester,
  ) async {
    final backend = TestBackend();
    await openApp(tester, backend: backend);
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    final count = find.byKey(const Key('pending-request-count'));
    expect(count, findsNothing);

    const url = 'https://example.test/sender.png';
    await backend.sendRequest(
      Profile(uid: other.uid, name: other.name, photoUrl: url),
      ownerProfile,
    );
    await tester.pumpAndSettle();
    expect(find.text('Incoming requests'), findsOneWidget);
    expect(find.text(other.name), findsOneWidget);
    expect(
      tester.widget<Badge>(count).label,
      isA<Text>().having((text) => text.data, 'data', '1'),
    );
    final avatar = tester
        .widgetList<PersonAvatar>(find.byType(PersonAvatar))
        .firstWhere((avatar) => avatar.name == other.name);
    expect(
      avatar.photo,
      isA<NetworkImage>().having((image) => image.url, 'url', url),
    );
    expect(
      tester.getTopLeft(find.text('Incoming requests')).dy,
      lessThan(tester.getTopLeft(find.text('Find People')).dy),
    );
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(count, findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Friends'));
    await tester.pumpAndSettle();
    expect(find.text(other.name), findsOneWidget);

    await backend.sendRequest(friend, ownerProfile);
    await tester.pumpAndSettle();
    expect(count, findsOneWidget);
    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(count, findsNothing);
    expect(find.text('Accept'), findsNothing);
    expect(find.text(friend.name), findsNothing);
    await tester.tap(find.text('Requests'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Request rejected · Try again in'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(backend.activeFriendListeners, 0);
  });

  testWidgets(
    'Find People hides Add Friend during cooldown and permits a new request after expiry',
    (tester) async {
      final backend = TestBackend();
      await backend.sendRequest(other, ownerProfile);
      await backend.respond(owner.uid, other.uid, FriendRequestStatus.rejected);

      backend.requestClock = () =>
          DateTime.now().subtract(const Duration(days: 8));
      await backend.sendRequest(ownerProfile, friend);
      await backend.respond(
        friend.uid,
        owner.uid,
        FriendRequestStatus.rejected,
      );
      backend.requestClock = DateTime.now;

      await openApp(tester, backend: backend);
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      final search = find.byKey(const Key('search'));
      final lookup = find.byKey(const Key('find-by-phone'));
      await tester.enterText(search, otherNumber);
      await tester.tap(lookup);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Request rejected · Try again in'),
        findsOneWidget,
      );
      expect(find.text('Add Friend'), findsNothing);
      expect(find.text('Message'), findsOneWidget);

      await tester.enterText(search, friendNumber);
      await tester.tap(lookup);
      await tester.pumpAndSettle();
      expect(
        find.text('Request rejected · You can send a new request'),
        findsOneWidget,
      );
      await tester.tap(find.text('Add Friend'));
      await tester.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);
      final retries = backend
          .requestsFor(owner.uid)
          .where((request) => request.peerId(owner.uid) == friend.uid);
      expect(retries.single.respondedAt, isNull);
      expect(retries.single.status, FriendRequestStatus.pending);
    },
  );

  testWidgets(
    'rejected contacts appear by default and Cancel keeps them visible',
    (tester) async {
      final backend = TestBackend();
      await backend.sendRequest(other, ownerProfile);
      await backend.respond(owner.uid, other.uid, FriendRequestStatus.rejected);
      await openApp(tester, backend: backend);
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();

      expect(find.text(other.name), findsOneWidget);
      expect(
        find.textContaining('Request rejected · Try again in'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Delete'));
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Remove this user from your list?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(other.name), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(
        backend.requestsFor(owner.uid).single.status,
        FriendRequestStatus.rejected,
      );
    },
  );

  testWidgets(
    'Delete hides a rejected contact from Find People and preserves cooldown',
    (tester) async {
      final backend = TestBackend();
      await backend.sendRequest(other, ownerProfile);
      await backend.respond(owner.uid, other.uid, FriendRequestStatus.rejected);
      final rejected = backend.requestsFor(owner.uid).single;

      await openApp(tester, backend: backend);
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      expect(find.text(other.name), findsOneWidget);

      final search = find.byKey(const Key('search'));
      final lookup = find.byKey(const Key('find-by-phone'));
      await tester.enterText(search, otherNumber);
      await tester.tap(lookup);
      await tester.pumpAndSettle();
      expect(find.text(other.name), findsOneWidget);
      await tester.ensureVisible(find.text('Delete'));
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Delete'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(other.name), findsNothing);
      expect(find.text(friend.name), findsOneWidget);
      expect(backend.requestsFor(owner.uid).single, same(rejected));

      await tester.tap(find.widgetWithText(ChoiceChip, 'Requests'));
      await tester.pumpAndSettle();
      expect(find.text(other.name), findsOneWidget);
      expect(
        find.textContaining('Request rejected · Try again in'),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await openApp(tester, backend: backend);
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      expect(find.text(other.name), findsNothing);

      await tester.enterText(search, otherNumber);
      await tester.tap(lookup);
      await tester.pumpAndSettle();
      expect(find.text(other.name), findsOneWidget);
      expect(
        find.textContaining('Request rejected · Try again in'),
        findsOneWidget,
      );
      expect(find.text('Add Friend'), findsNothing);
      expect(find.text('Message'), findsOneWidget);
      expect(backend.requestsFor(owner.uid).single, same(rejected));
    },
  );

  testWidgets('sending a direct message leaves friend requests empty', (
    tester,
  ) async {
    final backend = TestBackend();
    await openApp(tester, backend: backend);
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('search')), otherNumber);
    await tester.tap(find.byKey(const Key('find-by-phone')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Message'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('message-input')),
      'Hello from People',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('send-message')));
    await tester.pumpAndSettle();
    expect(find.text('Hello from People'), findsOneWidget);
    expect(backend.requestsFor(owner.uid), isEmpty);
  });

  testWidgets(
    'active chat queues incoming requests and accepts or rejects in place',
    (tester) async {
      final backend = TestBackend();
      await openApp(tester, backend: backend);
      await tester.tap(find.text(friend.name));
      await tester.pumpAndSettle();
      final chat = find.byType(ChatScreen);
      final input = find.byKey(const Key('message-input'));
      final banner = find.byKey(const Key('friend-request-banner'));
      Finder inBanner(String label) =>
          find.descendant(of: banner, matching: find.text(label));
      await tester.enterText(input, 'Unsent chat draft');
      await tester.pump();

      final now = DateTime.now();
      backend.requestClock = () => now;
      await backend.sendRequest(friend, ownerProfile);
      await tester.pumpAndSettle();
      expect(banner, findsOneWidget);
      expect(inBanner(friend.name), findsOneWidget);
      expect(
        tester.getBottomLeft(banner).dy,
        lessThanOrEqualTo(tester.getTopLeft(chat).dy),
      );
      expect(
        tester.widget<TextField>(input).controller!.text,
        'Unsent chat draft',
      );

      backend.requestClock = () => now.add(const Duration(seconds: 1));
      await backend.sendRequest(other, ownerProfile);
      await tester.pumpAndSettle();
      expect(inBanner(friend.name), findsOneWidget);
      expect(inBanner(other.name), findsNothing);

      final gate = Completer<void>();
      backend.friendResponseGate = gate;
      await tester.tap(inBanner('Accept'));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.descendant(
                of: banner,
                matching: find.widgetWithText(FilledButton, 'Accept'),
              ),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.descendant(
                of: banner,
                matching: find.widgetWithText(OutlinedButton, 'Reject'),
              ),
            )
            .onPressed,
        isNull,
      );
      expect(backend.friendResponses, 1);
      gate.complete();
      backend.friendResponseGate = null;
      await tester.pumpAndSettle();
      expect(inBanner(other.name), findsOneWidget);
      expect(inBanner(friend.name), findsNothing);
      expect(chat, findsOneWidget);

      await tester.tap(inBanner('Reject'));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(chat, findsOneWidget);
      expect(
        tester.widget<TextField>(input).controller!.text,
        'Unsent chat draft',
      );
      final requests = backend.requestsFor(owner.uid);
      expect(
        requests.firstWhere((request) => request.senderId == friend.uid).status,
        FriendRequestStatus.accepted,
      );
      final rejected = requests.firstWhere(
        (request) => request.senderId == other.uid,
      );
      expect(rejected.status, FriendRequestStatus.rejected);
      expect(rejected.retryAt, isNotNull);
      expect(backend.friendResponses, 2);
    },
  );

  testWidgets(
    'People search shows one actionable incoming card and a separate Message action',
    (tester) async {
      final backend = TestBackend();
      await openApp(tester, backend: backend);
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      await backend.sendRequest(other, ownerProfile);
      await tester.pumpAndSettle();
      final banner = find.byKey(const Key('friend-request-banner'));
      expect(banner, findsNothing);
      expect(find.text('Incoming requests'), findsOneWidget);
      expect(find.text(other.name), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);

      final search = find.byKey(const Key('search'));
      final lookup = find.byKey(const Key('find-by-phone'));
      await tester.ensureVisible(search);
      await tester.enterText(search, otherNumber);
      await tester.ensureVisible(lookup);
      await tester.tap(lookup);
      await tester.pumpAndSettle();
      expect(find.text('Incoming Friend Request'), findsOneWidget);
      expect(find.text('Pending'), findsNothing);
      expect(find.text('Add Friend'), findsNothing);
      expect(find.text(other.name), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Reject'), findsOneWidget);
      expect(find.text('Message'), findsOneWidget);

      await tester.ensureVisible(find.text('Message'));
      await tester.tap(find.text('Message'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(banner, findsOneWidget);
      expect(
        backend.requestsFor(owner.uid).single.status,
        FriendRequestStatus.pending,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(find.text('Incoming Friend Request'), findsOneWidget);
      await tester.ensureVisible(find.text('Accept'));
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(find.text('Incoming Friend Request'), findsNothing);
      expect(find.byKey(const Key('pending-request-count')), findsNothing);
      expect(
        backend.requestsFor(owner.uid).single.status,
        FriendRequestStatus.accepted,
      );
    },
  );

  testWidgets(
    'dismissed requests stay quiet across chat navigation and later snapshots',
    (tester) async {
      final backend = TestBackend();
      await openApp(tester, backend: backend);
      final banner = find.byKey(const Key('friend-request-banner'));
      await backend.sendRequest(friend, ownerProfile);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dismiss-friend-request-banner')));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      await tester.tap(find.text(friend.name));
      await tester.pumpAndSettle();
      expect(banner, findsNothing);

      await backend.sendRequest(other, ownerProfile);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: banner, matching: find.text(other.name)),
        findsOneWidget,
      );
      await backend.respond(owner.uid, other.uid, FriendRequestStatus.accepted);
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
      expect(
        backend
            .requestsFor(owner.uid)
            .firstWhere((request) => request.senderId == friend.uid)
            .status,
        FriendRequestStatus.pending,
      );
    },
  );

  testWidgets('desktop uses a navigation rail', (tester) async {
    await openApp(tester, size: const Size(1200, 900));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact phone conversation has no overflow', (tester) async {
    await openApp(tester, size: const Size(320, 640));
    await tester.tap(find.text('Abdul Ahad'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
