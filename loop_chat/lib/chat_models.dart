class Profile {
  const Profile({required this.uid, required this.name, this.bio = ''});

  final String uid;
  final String name;
  final String bio;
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
  });

  final String id;
  final String text;
  final String senderId;
  final DateTime time;
  final bool isRead;
}

const maxMessageLength = 4000;

String directChatId(String first, String second) {
  if (first == second) {
    throw ArgumentError('A conversation requires two people.');
  }
  return first.compareTo(second) < 0 ? '$first~$second' : '$second~$first';
}
