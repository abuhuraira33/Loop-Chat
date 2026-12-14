import 'package:flutter_test/flutter_test.dart';
import 'package:loop_chat/chat_store.dart';
import 'package:loop_chat/preferences.dart';
import 'package:loop_chat/services/notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

class FakeNotifications implements Notifications {
  void Function(String peerId)? onOpen;
  final shown = <({String peerId, String title, String body})>[];
  final cancelled = <String>[];

  @override
  Future<void> initialize(void Function(String peerId) onOpen) async {
    this.onOpen = onOpen;
  }

  @override
  Future<void> showMessage({
    required String peerId,
    required String title,
    required String body,
  }) async {
    shown.add((peerId: peerId, title: title, body: body));
  }

  @override
  Future<void> cancel(String peerId) async {
    cancelled.add(peerId);
  }
}

Future<ChatStore> connectedStore(
  TestBackend backend,
  FakeNotifications notifications,
) async {
  final store = ChatStore(
    session: owner,
    auth: TestAuth(owner),
    profiles: backend,
    messaging: backend,
    friendRequests: backend,
    preferences: LoopPreferences(await SharedPreferences.getInstance()),
    notifications: notifications,
  );
  await pumpEventQueue();
  return store;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('announces only new incoming messages, not the initial unread list', () async {
    final backend = TestBackend();
    final notifications = FakeNotifications();
    final store = await connectedStore(backend, notifications);
    addTearDown(store.dispose);

    expect(store.ready, isTrue);
    expect(notifications.shown, isEmpty);

    await backend.send(friend.uid, owner.uid, 'Hello there');
    await pumpEventQueue();
    expect(notifications.shown.single.peerId, friend.uid);
    expect(notifications.shown.single.title, friend.name);
    expect(notifications.shown.single.body, 'Hello there');

    // A snapshot that does not carry a new last message stays quiet.
    await pumpEventQueue();
    expect(notifications.shown, hasLength(1));
  });

  test('suppresses notifications for the open chat while in the foreground', () async {
    final backend = TestBackend();
    final notifications = FakeNotifications();
    final store = await connectedStore(backend, notifications);
    addTearDown(store.dispose);

    store.setActiveChat(friend.uid);
    expect(notifications.cancelled, contains(friend.uid));
    await backend.send(friend.uid, owner.uid, 'While you are reading');
    await pumpEventQueue();
    expect(notifications.shown, isEmpty);

    store.appInForeground = false;
    await backend.send(friend.uid, owner.uid, 'While the app is in the background');
    await pumpEventQueue();
    expect(notifications.shown.single.body, 'While the app is in the background');
  });

  test('routes a tapped notification to the sender and keeps write hints', () async {
    final backend = TestBackend();
    final notifications = FakeNotifications();
    final store = await connectedStore(backend, notifications);
    addTearDown(store.dispose);
    await notifications.initialize((peerId) => store.openFromNotification(peerId));

    notifications.onOpen!(friend.uid);
    expect(store.pendingOpenPeerId, friend.uid);
    store.clearPendingOpen();
    expect(store.pendingOpenPeerId, isNull);

    final friendContact = store.contacts.firstWhere((c) => c.id == friend.uid);
    await store.send(friendContact, 'Hey');
    expect(backend.lastSendCreatedChat, isFalse);

    await store.markRead(friendContact, ['1']);
    expect(backend.lastMarkReadLastId, friendContact.conversation?.lastMessageId);

    final newContact = await store.findContact(otherNumber);
    await store.send(newContact!, 'First message');
    expect(backend.lastSendCreatedChat, isTrue);
  });
}
