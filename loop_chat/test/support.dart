import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:loop_chat/app.dart';
import 'package:loop_chat/chat_models.dart';
import 'package:loop_chat/preferences.dart';
import 'package:loop_chat/services/phone_auth.dart';
import 'package:loop_chat/services/supabase_chat.dart';
import 'package:loop_chat/services/supabase_friend_requests.dart';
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
  bool fail = false;

  @override
  Stream<PhoneSession?> get sessions async* {
    yield session;
    yield* _changes.stream;
  }

  @override
  Future<void> requestCode(
    String number, {
    required void Function(VerifyCode verify) codeSent,
    required void Function(Object error) failed,
  }) async {
    requests++;
    requestedNumber = number;
    if (fail) {
      failed(StateError('send failed'));
      return;
    }
    codeSent((code) async {
      if (code != '654321') throw StateError('Invalid OTP.');
      session = PhoneSession(owner.uid, number);
      _changes.add(session);
    });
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
    return profile == null ? null : Profile(uid: profile.uid, name: profile.name, bio: profile.bio, photoUrl: profile.photoUrl);
  }

  @override
  Future<Profile> createProfile(PhoneSession session, String name, String bio) async {
    profileSaves++;
    await profileSaveGate?.future;
    if (failProfileSave) throw StateError('Could not save profile');
    final profile = Profile(uid: session.uid, name: name.trim(), bio: bio.trim());
    _profiles[session.uid] = profile;
    _profileChanges.add(profile);
    return profile;
  }

  @override
  Stream<Profile> watchProfile(String uid) async* {
    final initial = _profiles[uid];
    if (initial != null) yield initial;
    yield* _profileChanges.stream.where((p) => p.uid == uid);
  }

  @override
  Future<Profile?> findByPhone(String number) async => _profiles[_numbers[number]];

  @override
  Future<void> updateProfile(PhoneSession session, String name, String bio, {Uint8List? photo, bool photoChanged = false}) async {
    final existing = _profiles[session.uid];
    final next = Profile(uid: session.uid, name: name.trim(), bio: bio.trim(), photoUrl: existing?.photoUrl ?? '');
    _profiles[session.uid] = next;
    _profileChanges.add(next);
  }

  @override
  Stream<List<Conversation>> watchConversations(String uid) async* {
    yield _conversationList(uid);
    await for (final _ in _chatsChanged.stream) {
      yield _conversationList(uid);
    }
  }

  List<Conversation> _conversationList(String uid) {
    final items = <Conversation>[];
    for (final entry in _messages.entries) {
      final ids = entry.key.split('~');
      if (!ids.contains(uid)) continue;
      final last = entry.value.lastOrNull;
      if (last == null) continue;
      items.add(Conversation(
        peerId: ids.firstWhere((id) => id != uid),
        lastMessageId: last.id,
        lastMessage: last.text,
        lastSenderId: last.senderId,
        time: last.time,
        isRead: last.isRead,
      ));
    }
    return items;
  }

  @override
  Stream<List<Message>> watchMessages(String uid, String peer) async* {
    final id = directChatId(uid, peer);
    yield List<Message>.from(_messages[id] ?? const []);
    await for (final _ in _chatsChanged.stream) {
      yield List<Message>.from(_messages[id] ?? const []);
    }
  }

  @override
  Future<void> send(String uid, String peer, String text, {bool createChat = false}) async {
    lastSendCreatedChat = createChat;
    if (failSend) throw StateError('send failed');
    final id = directChatId(uid, peer);
    final list = _messages.putIfAbsent(id, () => []);
    list.add(Message(id: '${list.length + 1}', text: text.trim(), senderId: uid, time: DateTime.now().toUtc(), isRead: false));
    _chatsChanged.add(null);
  }

  @override
  Future<void> sendVoice(String uid, String peer, Uint8List audio, int durationMs, {bool createChat = false}) async {
    await send(uid, peer, 'Voice message', createChat: createChat);
  }

  @override
  Future<void> sendImage(String uid, String peer, Uint8List image, {String caption = '', bool createChat = false}) async {
    await send(uid, peer, caption.trim().isEmpty ? 'Photo' : caption.trim(), createChat: createChat);
  }

  @override
  Future<void> sendVideo(String uid, String peer, Uint8List video, {String caption = '', String contentType = 'video/mp4', String fileExtension = 'mp4', bool createChat = false}) async {
    await send(uid, peer, caption.trim().isEmpty ? 'Video' : caption.trim(), createChat: createChat);
  }

  @override
  Future<void> markRead(String uid, String peer, List<String> ids, {String? lastMessageId}) async {
    lastMarkReadLastId = lastMessageId;
    final id = directChatId(uid, peer);
    final list = _messages[id] ?? const <Message>[];
    _messages[id] = [for (final m in list) ids.contains(m.id) ? Message(id: m.id, text: m.text, senderId: m.senderId, time: m.time, isRead: true, messageType: m.messageType, audioUrl: m.audioUrl, durationMs: m.durationMs, imageUrl: m.imageUrl) : m];
    _chatsChanged.add(null);
  }

  @override
  Stream<List<FriendRequest>> watchRequests(String uid) async* {
    activeFriendListeners++;
    try {
      yield _requestList(uid);
      await for (final _ in _friendChanges.stream) {
        yield _requestList(uid);
      }
    } finally {
      activeFriendListeners--;
    }
  }

  List<FriendRequest> _requestList(String uid) => _requests.values.where((r) => r.senderId == uid || r.receiverId == uid).toList();

  List<FriendRequest> requestsFor(String uid) => _requestList(uid);

  @override
  Future<void> sendRequest(Profile sender, Profile receiver) async {
    final id = directChatId(sender.uid, receiver.uid);
    _requests[id] = FriendRequest(
      senderId: sender.uid,
      receiverId: receiver.uid,
      status: FriendRequestStatus.pending,
      senderName: sender.name,
      receiverName: receiver.name,
      createdAt: requestClock(),
    );
    _friendChanges.add(null);
  }

  @override
  Future<void> respond(String uid, String peerId, FriendRequestStatus status, {DateTime? expectedCreatedAt}) async {
    friendResponses++;
    await friendResponseGate?.future;
    final id = directChatId(uid, peerId);
    final existing = _requests[id];
    if (existing == null) return;
    _requests[id] = FriendRequest(
      senderId: existing.senderId,
      receiverId: existing.receiverId,
      status: status,
      senderName: existing.senderName,
      receiverName: existing.receiverName,
      senderPhotoUrl: existing.senderPhotoUrl,
      createdAt: existing.createdAt,
      respondedAt: requestClock(),
    );
    _friendChanges.add(null);
  }
}

Future<Widget> testApp({TestAuth? auth, TestBackend? backend}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = LoopPreferences(await SharedPreferences.getInstance());
  final resolvedBackend = backend ?? TestBackend();
  return LoopChatApp(
    auth: auth ?? TestAuth(owner),
    preferences: preferences,
    profiles: resolvedBackend,
    messaging: resolvedBackend,
    friendRequests: resolvedBackend,
  );
}
