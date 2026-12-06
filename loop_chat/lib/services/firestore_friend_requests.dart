import 'package:cloud_firestore/cloud_firestore.dart';

import '../chat_models.dart';

abstract interface class FriendRequests {
  Stream<List<FriendRequest>> watchRequests(String uid);
  Future<void> sendRequest(Profile sender, Profile receiver);
  Future<void> respond(String uid, String peerId, FriendRequestStatus status);
}

class FirestoreFriendRequests implements FriendRequests {
  FirestoreFriendRequests(this._db);

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _requests =>
      _db.collection('friendRequests');

  @override
  Stream<List<FriendRequest>> watchRequests(String uid) => _requests
      .where('participants', arrayContains: uid)
      .snapshots()
      .map((snapshot) {
        final requests = snapshot.docs.map((document) {
          final data = document.data();
          return FriendRequest(
            senderId: data['senderId'] as String,
            receiverId: data['receiverId'] as String,
            status: FriendRequestStatus.values.byName(data['status'] as String),
            senderName: data['senderName'] as String,
            receiverName: data['receiverName'] as String,
            createdAt: (data['createdAt'] as Timestamp?)?.toDate(),
            respondedAt: (data['respondedAt'] as Timestamp?)?.toDate(),
          );
        }).toList();
        requests.sort(
          (a, b) => (b.createdAt?.microsecondsSinceEpoch ?? 0).compareTo(
            a.createdAt?.microsecondsSinceEpoch ?? 0,
          ),
        );
        return requests;
      });

  @override
  Future<void> sendRequest(Profile sender, Profile receiver) {
    final request = _requests.doc(directChatId(sender.uid, receiver.uid));
    final participants = [sender.uid, receiver.uid]..sort();
    return _db.runTransaction((transaction) async {
      if ((await transaction.get(request)).exists) return;
      transaction.set(request, {
        'participants': participants,
        'senderId': sender.uid,
        'receiverId': receiver.uid,
        'status': FriendRequestStatus.pending.name,
        'senderName': sender.name,
        'receiverName': receiver.name,
        'createdAt': FieldValue.serverTimestamp(),
        'respondedAt': null,
      });
    });
  }

  @override
  Future<void> respond(String uid, String peerId, FriendRequestStatus status) {
    if (status == FriendRequestStatus.pending) {
      throw ArgumentError.value(
        status,
        'status',
        'Expected an accept or reject response.',
      );
    }
    final request = _requests.doc(directChatId(uid, peerId));
    return _db.runTransaction((transaction) async {
      final data = (await transaction.get(request)).data();
      if (data == null || data['receiverId'] != uid) {
        throw StateError('Only the recipient can respond to this request.');
      }
      if (data['status'] != FriendRequestStatus.pending.name) return;
      transaction.update(request, {
        'status': status.name,
        'respondedAt': FieldValue.serverTimestamp(),
      });
    });
  }
}
