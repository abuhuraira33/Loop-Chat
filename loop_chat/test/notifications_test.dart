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

    store.setActiveChat(null);
    store.appInForeground = false;
    await backend.send(friend.uid, owner.uid, 'While the app is in the background');
    await pumpEventQueue();
    expect(notifications.shown, isEmpty);

    store.appInForeground = true;
    await backend.send(friend.uid, owner.uid, 'Now visible');
    await pumpEventQueue();
    expect(notifications.shown.last.body, 'Now visible');
  });
}
