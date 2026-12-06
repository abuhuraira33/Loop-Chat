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
  Future<void> send(String uid, String peer, String text);
  Future<void> markRead(String uid, String peer, List<String> ids);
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
  Future<Profile?> register(PhoneSession session) {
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
    name: data['displayName'] as String,
    bio: data['bio'] as String,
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

  @override
  Stream<List<Message>> watchMessages(String uid, String peer) => _chats
      .doc(directChatId(uid, peer))
      .collection('messages')
      .orderBy('createdAt')
      .orderBy(FieldPath.documentId)
      .snapshots()
      .map(
        (snapshot) => snapshot.docs.map((doc) {
          final value = doc.data();
          return Message(
            id: doc.id,
            text: value['text'] as String,
            senderId: value['senderId'] as String,
            time: _time(value['createdAt']),
            isRead: value['isRead'] as bool,
          );
        }).toList(),
      );

  @override
  Future<void> send(String uid, String peer, String text) async {
    final body = text.trim();
    if (body.isEmpty || body.length > maxMessageLength) {
      throw ArgumentError(
        'Enter a message between 1 and $maxMessageLength characters.',
      );
    }
    final chat = _chats.doc(directChatId(uid, peer));
    final message = chat.collection('messages').doc();
    final participants = [uid, peer]..sort();
    await _db.runTransaction((transaction) async {
      final existing = await transaction.get(chat);
      final timestamp = FieldValue.serverTimestamp();
      transaction.set(message, {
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
      if (existing.exists) {
        transaction.update(chat, latest);
      } else {
        transaction.set(chat, {
          ...latest,
          'participants': participants,
          'createdAt': timestamp,
        });
      }
    });
  }

  @override
  Future<void> markRead(String uid, String peer, List<String> ids) async {
    final chat = _chats.doc(directChatId(uid, peer));
    for (var start = 0; start < ids.length; start += 100) {
      final batchIds = ids.skip(start).take(100).toSet();
      await _db.runTransaction((transaction) async {
        final snapshot = await transaction.get(chat);
        for (final id in batchIds) {
          transaction.update(chat.collection('messages').doc(id), {
            'isRead': true,
          });
        }
        final summary = snapshot.data();
        if (summary != null &&
            summary['lastSenderId'] != uid &&
            summary['lastMessageRead'] == false &&
            batchIds.contains(summary['lastMessageId'])) {
          transaction.update(chat, {'lastMessageRead': true});
        }
      });
    }
  }

  static DateTime _time(Object? value) => value is Timestamp
      ? value.toDate()
      : DateTime.fromMillisecondsSinceEpoch(0);
}
