import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:loop_chat/app.dart';
import 'package:loop_chat/chat_models.dart';
import 'package:loop_chat/preferences.dart';
import 'package:loop_chat/services/firestore_chat.dart';
import 'package:loop_chat/services/firestore_friend_requests.dart';
import 'package:loop_chat/services/phone_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

const owner = PhoneSession('owner', '+923001234567');
const ownerProfile = Profile(
  uid: 'owner',
  name: 'Existing Loop User',
  bio: 'Already set up',
);
const friend = Profile(
  uid: 'friend',
  name: 'Abdul Ahad',
  bio: 'Building something good.',
);
const other = Profile(uid: 'other', name: 'Zain Malik');
const friendNumber = '+923001234568';
const otherNumber = '+923001234569';

class TestAuth implements PhoneAuth {
  TestAuth(this.session);
  PhoneSession? session;
  final _changes = StreamController<PhoneSession?>.broadcast();
  String? requestedNumber;
  int requests = 0;
  int? sentToken;
  bool autoVerify = false;
  FirebaseAuthException? sendError;

  @override
  Stream<PhoneSession?> get sessions async* {
    yield session;
    yield* _changes.stream;
  }

  @override
  Future<void> requestCode(
    String number, {
    int? resendToken,
    required void Function(VerifyCode verify, int? nextResendToken) codeSent,
    required void Function(Future<void> Function() verify) autoVerified,
    required void Function(FirebaseAuthException error) failed,
  }) async {
    requests++;
    requestedNumber = number;
    sentToken = resendToken;
    if (sendError case final error?) {
      failed(error);
      return;
    }
    Future<void> signIn() async {
      session = PhoneSession(owner.uid, number);
      _changes.add(session);
    }

    if (autoVerify) {
      autoVerified(signIn);
      return;
    }
    codeSent((code) async {
      if (code != '654321') {
        throw FirebaseAuthException(code: 'invalid-verification-code');
      }
      await signIn();
    }, 42);
  }

  @override
  Future<void> signOut() async {
    session = null;
    _changes.add(null);
  }
}

class TestBackend implements Profiles, Messaging, FriendRequests {
  TestBackend({bool hasProfile = true}) {
    if (hasProfile) {
      _profiles[owner.uid] = ownerProfile;
    }
  }

  final _profiles = {friend.uid: friend, other.uid: other};
  final _numbers = {friendNumber: friend.uid, otherNumber: other.uid};
  final _profileChanges = StreamController<Profile>.broadcast();
  final _chatsChanged = StreamController<void>.broadcast();
  final _friendChanges = StreamController<void>.broadcast();
  final _requests = <String, FriendRequest>{};
  DateTime Function() requestClock = DateTime.now;
  Completer<void>? friendResponseGate;
  int friendResponses = 0;
  int activeFriendListeners = 0;
  final _messages = <String, List<Message>>{
    directChatId(owner.uid, friend.uid): [
      Message(
        id: '1',
        text: 'Nice to see you.',
        senderId: friend.uid,
        time: DateTime.utc(2026, 1, 1),
        isRead: true,
      ),
    ],
  };
  bool failSend = false;
  bool failProfileSave = false;
  bool? lastSendCreatedChat;
  String? lastMarkReadLastId;
  Completer<void>? profileSaveGate;
  int profileSaves = 0;

  @override
  Future<Profile?> register(PhoneSession session) async {
    final profile = _profiles[session.uid];
    if (profile != null) _numbers[session.phoneNumber] = session.uid;
    return profile;
  }

  @override
  Future<Profile> createProfile(
    PhoneSession session,
    String name,
    String bio,
  ) async {
    profileSaves++;
    await profileSaveGate?.future;
    if (failProfileSave) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    _numbers[session.phoneNumber] = session.uid;
    return _profiles.putIfAbsent(
      session.uid,
      () => Profile(uid: session.uid, name: name.trim(), bio: bio.trim()),
    );
  }

  @override
  Stream<Profile> watchProfile(String uid) async* {
    yield _profiles[uid]!;
    yield* _profileChanges.stream.where((profile) => profile.uid == uid);
  }

  @override
  Future<Profile?> findByPhone(String number) async =>
      _profiles[_numbers[number]];

  @override
  Future<void> updateProfile(
    PhoneSession session,
    String name,
    String bio,
  ) async {
    final profile = Profile(uid: session.uid, name: name, bio: bio);
    _profiles[session.uid] = profile;
    _profileChanges.add(profile);
  }

  List<Conversation> _conversations(String uid) => [
    for (final entry in _messages.entries)
      if (entry.key.split('~').contains(uid))
        Conversation(
          peerId: entry.key.split('~').firstWhere((id) => id != uid),
          lastMessageId: entry.value.last.id,
          lastMessage: entry.value.last.text,
          lastSenderId: entry.value.last.senderId,
          time: entry.value.last.time,
          isRead: entry.value.last.isRead,
        ),
  ]..sort((a, b) => b.time.compareTo(a.time));

  @override
  Stream<List<Conversation>> watchConversations(String uid) async* {
    yield _conversations(uid);
    yield* _chatsChanged.stream.map((_) => _conversations(uid));
  }

  @override
  Stream<List<Message>> watchMessages(String uid, String peer) async* {
    final id = directChatId(uid, peer);
    List<Message> messages() => List.of(_messages[id] ?? []);
    yield messages();
    yield* _chatsChanged.stream.map((_) => messages());
  }

  @override
  Future<void> send(
    String uid,
    String peer,
    String text, {
    bool createChat = false,
  }) async {
    lastSendCreatedChat = createChat;
    if (failSend) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    final id = directChatId(uid, peer);
    final items = _messages.putIfAbsent(id, () => []);
    items.add(
      Message(
        id: '${items.length + 1}',
        text: text.trim(),
        senderId: uid,
        time: DateTime.now(),
        isRead: false,
      ),
    );
    _chatsChanged.add(null);
  }

  @override
  Future<void> markRead(
    String uid,
    String peer,
    List<String> ids, {
    String? lastMessageId,
  }) async {
    lastMarkReadLastId = lastMessageId;
    final id = directChatId(uid, peer);
    _messages[id] = [
      for (final message in _messages[id] ?? <Message>[])
        if (ids.contains(message.id))
          Message(
            id: message.id,
            text: message.text,
            senderId: message.senderId,
            time: message.time,
            isRead: true,
          )
        else
          message,
    ];
    _chatsChanged.add(null);
  }

  List<FriendRequest> requestsFor(String uid) => _requests.values
      .where((request) => request.senderId == uid || request.receiverId == uid)
      .toList();

  @override
  Stream<List<FriendRequest>> watchRequests(String uid) =>
      Stream.multi((controller) {
        activeFriendListeners++;
        final subscription = _friendChanges.stream.listen(
          (_) => controller.addSync(requestsFor(uid)),
        );
        controller.onCancel = () {
          activeFriendListeners--;
          return subscription.cancel();
        };
        controller.add(requestsFor(uid));
      });

  @override
  Future<void> sendRequest(Profile sender, Profile receiver) async {
    final id = directChatId(sender.uid, receiver.uid);
    final now = requestClock();
    final previous = _requests[id];
    if (previous != null && !previous.canRetryAt(now)) return;
    _requests[id] = FriendRequest(
      senderId: sender.uid,
      receiverId: receiver.uid,
      senderName: sender.name,
      receiverName: receiver.name,
      senderPhotoUrl: sender.photoUrl,
      status: FriendRequestStatus.pending,
      createdAt: now,
    );
    _friendChanges.add(null);
  }

  @override
  Future<void> respond(
    String uid,
    String peerId,
    FriendRequestStatus status, {
    DateTime? expectedCreatedAt,
  }) async {
    friendResponses++;
    await friendResponseGate?.future;
    final id = directChatId(uid, peerId);
    final request = _requests[id];
    if (request == null || request.receiverId != uid) {
      throw StateError('Not the receiver.');
    }
    if (request.status != FriendRequestStatus.pending) return;
    if (expectedCreatedAt != null && request.createdAt != expectedCreatedAt) {
      throw StateError('This request has changed.');
    }
    _requests[id] = FriendRequest(
      senderId: request.senderId,
      receiverId: request.receiverId,
      senderName: request.senderName,
      receiverName: request.receiverName,
      senderPhotoUrl: request.senderPhotoUrl,
      status: status,
      createdAt: request.createdAt,
      respondedAt: requestClock(),
    );
    _friendChanges.add(null);
  }
}

Future<Widget> testApp({TestAuth? auth, TestBackend? backend}) async {
  final data = backend ?? TestBackend();
  return LoopChatApp(
    auth: auth ?? TestAuth(owner),
    preferences: LoopPreferences(await SharedPreferences.getInstance()),
    profiles: data,
    messaging: data,
    friendRequests: data,
  );
}
