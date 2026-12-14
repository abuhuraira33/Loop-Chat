import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../chat_models.dart';
import 'phone_auth.dart';

abstract interface class Profiles {
  Future<Profile?> register(PhoneSession session);
  Future<Profile> createProfile(PhoneSession session, String name, String bio);
  Stream<Profile> watchProfile(String uid);
  Future<Profile?> findByPhone(String number);
  Future<void> updateProfile(PhoneSession session, String name, String bio);
}

abstract interface class Messaging {
  Stream<List<Conversation>> watchConversations(String uid);
  Stream<List<Message>> watchMessages(String uid, String peer);

  /// Writes a message without a prior server read. When [createChat] is true
  /// the conversation summary is created too; otherwise it is only updated.
  Future<void> send(
    String uid,
    String peer,
    String text, {
    bool createChat = false,
  });

  /// Marks messages as read. [lastMessageId] lets the conversation summary be
  /// updated in the same batch so the unread badge clears immediately.
  Future<void> markRead(
    String uid,
    String peer,
    List<String> ids, {
    String? lastMessageId,
  });
}

class FirestoreProfiles implements Profiles {
  FirestoreProfiles(this._db);

  final FirebaseFirestore _db;
  CollectionReference<Map<String, dynamic>> get _users =>
      _db.collection('users');
  CollectionReference<Map<String, dynamic>> get _profiles =>
      _db.collection('profiles');
  CollectionReference<Map<String, dynamic>> get _directory =>
      _db.collection('phoneDirectory');

  @override
  Future<Profile?> register(PhoneSession session) async {
    // Startup path: take the profile straight from the on-device cache when it
    // is available. This avoids a server round trip (and the old transaction)
    // before the home screen can appear. The live profile stream keeps the
    // cached copy up to date afterwards.
    final cached = await _cachedProfile(session.uid);
    if (cached != null) {
      unawaited(_touchLastSeen(session));
      return cached;
    }

    final user = _users.doc(session.uid);
    final profile = _profiles.doc(session.uid);
    final phone = _directory.doc(session.phoneNumber);
    return _db.runTransaction((transaction) async {
      final current = await transaction.get(user);
      final saved = (await transaction.get(profile)).data();
      transaction.set(user, {
        'uid': session.uid,
        'phoneNumber': session.phoneNumber,
        if (!current.exists) 'createdAt': FieldValue.serverTimestamp(),
        'lastSeen': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (saved == null) return null;
      final existing = _readProfile(session.uid, saved);
      transaction.set(phone, {
        'uid': session.uid,
        'displayName': existing.name,
        if (existing.photoUrl.isNotEmpty) 'photoUrl': existing.photoUrl,
      });
      return existing;
    });
  }

  Future<Profile?> _cachedProfile(String uid) async {
    try {
      final snapshot = await _profiles
          .doc(uid)
          .get(const GetOptions(source: Source.cache));
      final data = snapshot.data();
      return data == null ? null : _readProfile(uid, data);
    } catch (_) {
      // No local cache (first launch, cache cleared, or persistence off).
      return null;
    }
  }

  /// Fire-and-forget presence update; never blocks startup.
  Future<void> _touchLastSeen(PhoneSession session) async {
    try {
      await _users.doc(session.uid).update({
        'lastSeen': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      // Offline or a missing document: the live streams still keep working.
    }
  }

  @override
  Future<Profile> createProfile(
    PhoneSession session,
    String name,
    String bio,
  ) async {
    final profile = _profiles.doc(session.uid);
    final existing = (await profile.get(
      const GetOptions(source: Source.server),
    )).data();
    if (existing != null) return _readProfile(session.uid, existing);

    final result = Profile(
      uid: session.uid,
      name: name.trim(),
      bio: bio.trim(),
    );
    final batch = _db.batch();
    batch.set(profile, {
      'displayName': result.name,
      'bio': result.bio,
      'photoUrl': '',
    });
    batch.set(_directory.doc(session.phoneNumber), {
      'uid': result.uid,
      'displayName': result.name,
    });
    await batch.commit();
    return result;
  }

  @override
  Stream<Profile> watchProfile(String uid) => _profiles
      .doc(uid)
      .snapshots()
      .where((snapshot) => snapshot.exists)
      .map((snapshot) => _readProfile(uid, snapshot.data()!));

  Profile _readProfile(String uid, Map<String, dynamic> data) => Profile(
    uid: uid,
    name: data['displayName'] as String? ?? 'Loop Chat user',
    bio: data['bio'] as String? ?? '',
    photoUrl: data['photoUrl'] as String? ?? '',
  );

  @override
  Future<Profile?> findByPhone(String number) async {
    final snapshot = await _directory
        .doc(number)
        .get(const GetOptions(source: Source.server));
    final value = snapshot.data();
    return value == null
        ? null
        : Profile(
            uid: value['uid'] as String,
            name: value['displayName'] as String,
            photoUrl: value['photoUrl'] as String? ?? '',
          );
  }

  @override
  Future<void> updateProfile(PhoneSession session, String name, String bio) {
    final batch = _db.batch();
    batch.update(_profiles.doc(session.uid), {
      'displayName': name.trim(),
      'bio': bio.trim(),
    });
    batch.update(_directory.doc(session.phoneNumber), {
      'displayName': name.trim(),
    });
    return batch.commit();
  }
}

class FirestoreMessaging implements Messaging {
  FirestoreMessaging(this._db);

  final FirebaseFirestore _db;
  CollectionReference<Map<String, dynamic>> get _chats =>
      _db.collection('chats');

  @override
  Stream<List<Conversation>> watchConversations(String uid) => _chats
      .where('participants', arrayContains: uid)
      .snapshots()
      .map(
        (snapshot) =>
            snapshot.docs.map((doc) {
              final data = doc.data();
              final participants = (data['participants'] as List)
                  .cast<String>();
              return Conversation(
                peerId: participants.firstWhere((id) => id != uid),
                lastMessageId: data['lastMessageId'] as String,
                lastMessage: data['lastMessage'] as String,
                lastSenderId: data['lastSenderId'] as String,
                time: _time(data['lastMessageTime']),
                isRead: data['lastMessageRead'] as bool,
              );
            }).toList()..sort((a, b) {
              final byTime = b.time.compareTo(a.time);
              return byTime == 0 ? a.peerId.compareTo(b.peerId) : byTime;
            }),
      );

  /// Stable local times for writes whose server timestamp has not arrived yet.
  final _pendingTimes = <String, DateTime>{};

  @override
  Stream<List<Message>> watchMessages(String uid, String peer) => _chats
      .doc(directChatId(uid, peer))
      .collection('messages')
      .orderBy('createdAt')
      .orderBy(FieldPath.documentId)
      .snapshots()
      .map((snapshot) {
        final ids = {for (final doc in snapshot.docs) doc.id};
        _pendingTimes.removeWhere((id, _) => !ids.contains(id));
        var hasPending = false;
        final messages = snapshot.docs.map((doc) {
          final value = doc.data();
          final createdAt = value['createdAt'];
          final DateTime time;
          if (createdAt is Timestamp) {
            time = createdAt.toDate();
            _pendingTimes.remove(doc.id);
          } else {
            // Optimistic write: show it now with a stable local time instead
            // of the epoch, then swap in the server time once it lands.
            hasPending = true;
            time = _pendingTimes.putIfAbsent(doc.id, DateTime.now);
          }
          return Message(
            id: doc.id,
            text: value['text'] as String,
            senderId: value['senderId'] as String,
            time: time,
            isRead: value['isRead'] as bool,
          );
        }).toList();
        if (hasPending) {
          messages.sort((a, b) {
            final byTime = a.time.compareTo(b.time);
            return byTime == 0 ? a.id.compareTo(b.id) : byTime;
          });
        }
        return messages;
      });

  @override
  Future<void> send(
    String uid,
    String peer,
    String text, {
    bool createChat = false,
  }) async {
    final body = text.trim();
    if (body.isEmpty || body.length > maxMessageLength) {
      throw ArgumentError(
        'Enter a message between 1 and $maxMessageLength characters.',
      );
    }
    final chat = _chats.doc(directChatId(uid, peer));
    final message = chat.collection('messages').doc();
    final participants = [uid, peer]..sort();

    Future<void> commit({required bool create}) {
      final timestamp = FieldValue.serverTimestamp();
      final batch = _db.batch();
      batch.set(message, {
        'senderId': uid,
        'receiverId': peer,
        'text': body,
        'messageType': 'text',
        'createdAt': timestamp,
        'isRead': false,
      });
      final latest = {
        'updatedAt': timestamp,
        'lastMessageId': message.id,
        'lastMessage': body,
        'lastMessageTime': timestamp,
        'lastSenderId': uid,
        'lastMessageRead': false,
      };
      if (create) {
        batch.set(chat, {
          ...latest,
          'participants': participants,
          'createdAt': timestamp,
        });
      } else {
        batch.update(chat, latest);
      }
      // A batch is a single atomic write with no preliminary read. Firestore
      // applies it to the local cache immediately, so the message shows up
      // before the server acknowledges it.
      return batch.commit();
    }

    try {
      await commit(create: createChat);
    } on FirebaseException catch (error) {
      // Another device may have changed the conversation between our snapshot
      // and this write. Retry once with the other write shape instead of
      // failing the send.
      final retryAsUpdate =
          createChat && error.code == 'permission-denied';
      final retryAsCreate = !createChat && error.code == 'not-found';
      if (!retryAsUpdate && !retryAsCreate) rethrow;
      await commit(create: retryAsCreate);
    }
  }

  @override
  Future<void> markRead(
    String uid,
    String peer,
    List<String> ids, {
    String? lastMessageId,
  }) async {
    if (ids.isEmpty) return;
    final chat = _chats.doc(directChatId(uid, peer));
    for (var start = 0; start < ids.length; start += 100) {
      final batchIds = ids.skip(start).take(100).toList();
      final batch = _db.batch();
      for (final id in batchIds) {
        batch.update(chat.collection('messages').doc(id), {'isRead': true});
      }
      if (lastMessageId != null && batchIds.contains(lastMessageId)) {
        batch.update(chat, {'lastMessageRead': true});
      }
      await batch.commit();
    }
  }

  static DateTime _time(Object? value) => value is Timestamp
      ? value.toDate()
      : DateTime.fromMillisecondsSinceEpoch(0);
}
