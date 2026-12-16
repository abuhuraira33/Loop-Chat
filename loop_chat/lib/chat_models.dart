class Profile {
  const Profile({
    required this.uid,
    required this.name,
    this.bio = '',
    this.photoUrl = '',
    this.phoneNumber = '',
  });

  final String uid;
  final String name;
  final String bio;
  final String photoUrl;
  final String phoneNumber;
}

enum FriendRequestStatus {
  pending('Pending'),
  accepted('Accepted'),
  rejected('Rejected');

  const FriendRequestStatus(this.label);
  final String label;
}

const friendRequestCooldown = Duration(days: 7);

class FriendRequest {
  const FriendRequest({
    required this.senderId,
    required this.receiverId,
    required this.status,
    required this.senderName,
    required this.receiverName,
    required this.createdAt,
    this.senderPhotoUrl = '',
    this.respondedAt,
  });

  final String senderId;
  final String receiverId;
  final FriendRequestStatus status;
  final String senderName;
  final String receiverName;
  final String senderPhotoUrl;
  final DateTime? createdAt;
  final DateTime? respondedAt;

  String peerId(String uid) => uid == senderId ? receiverId : senderId;

  (String, DateTime?) get attemptKey => (senderId, createdAt);

  DateTime? get retryAt => status == FriendRequestStatus.rejected
      ? respondedAt?.toUtc().add(friendRequestCooldown)
      : null;

  bool canRetryAt(DateTime now) {
    final deadline = retryAt;
    return deadline != null && !now.isBefore(deadline);
  }
}

class Conversation {
  const Conversation({
    required this.peerId,
    required this.lastMessageId,
    required this.lastMessage,
    required this.lastSenderId,
    required this.time,
    required this.isRead,
  });

  final String peerId;
  final String lastMessageId;
  final String lastMessage;
  final String lastSenderId;
  final DateTime time;
  final bool isRead;
}

class Message {
  const Message({
    required this.id,
    required this.text,
    required this.senderId,
    required this.time,
    required this.isRead,
    this.messageType = 'text',
    this.audioUrl = '',
    this.durationMs = 0,
    this.imageUrl = '',
    this.videoUrl = '',
  });

  final String id;
  final String text;
  final String senderId;
  final DateTime time;
  final bool isRead;
  final String messageType;
  final String audioUrl;
  final int durationMs;
  final String imageUrl;
  final String videoUrl;

  bool get isVoice => messageType == 'audio';
  bool get isImage => messageType == 'image';
  bool get isVideo => messageType == 'video';
}

const maxMessageLength = 4000;

String directChatId(String first, String second) {
  if (first == second) {
    throw ArgumentError('A conversation requires two people.');
  }
  return first.compareTo(second) < 0 ? '$first~$second' : '$second~$first';
}
