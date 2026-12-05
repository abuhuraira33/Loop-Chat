import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'chat_models.dart';
import 'preferences.dart';
import 'services/errors.dart';
import 'services/firestore_chat.dart';
import 'services/phone_auth.dart';

class Contact {
  Contact(this.profile);

  Profile profile;
  Conversation? conversation;

  String get id => profile.uid;
  String get name => profile.name;
  String get bio => profile.bio;
  Color get color => const Color(0xFFCFE5DE);
}

class ChatStore extends ChangeNotifier {
  ChatStore({
    required this.session,
    required PhoneAuth auth,
    required Profiles profiles,
    required Messaging messaging,
    required this.preferences,
  }) : _auth = auth,
       _profiles = profiles,
       _messaging = messaging {
    unawaited(connect());
  }

  final PhoneSession session;
  final PhoneAuth _auth;
  final Profiles _profiles;
  final Messaging _messaging;
  final LoopPreferences preferences;
  final _contacts = <String, Contact>{};
  final _peerSubscriptions = <String, StreamSubscription<Profile>>{};
  StreamSubscription<Profile>? _ownSubscription;
  StreamSubscription<List<Conversation>>? _chatsSubscription;
  List<Conversation> _conversations = [];
  bool _disposed = false;
  bool ready = false;
  bool needsProfileSetup = false;
  bool connecting = false;
  bool chatsLoading = true;
  bool signingOut = false;
  String? connectionError;
  String? chatsError;
  Profile? _ownProfile;

  String get uid => session.uid;
  String get phoneNumber => session.phoneNumber;
  String get name => _ownProfile?.name ?? 'Loop Chat user';
  String get bio => _ownProfile?.bio ?? '';
  late Uint8List? profilePhoto = preferences.profilePhoto(uid);
  ImageProvider? get profilePhotoImage {
    final bytes = profilePhoto;
    return bytes == null ? null : MemoryImage(bytes);
  }

  List<Contact> get contacts =>
      _contacts.values.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  List<Contact> get chats => [
    for (final conversation in _conversations)
      if (preferences.isAfterClear(uid, conversation.peerId, conversation.time))
        _contacts[conversation.peerId]!,
  ];

  String chatPreview(Conversation conversation) {
    if (!isVisible(
      conversation.peerId,
      conversation.lastMessageId,
      conversation.time,
    )) {
      return 'Message hidden on this device';
    }
    final prefix = conversation.lastSenderId == uid ? 'You: ' : '';
    return '$prefix${conversation.lastMessage}';
  }

  bool hasUnread(Contact contact) {
    final chat = contact.conversation;
    return chat != null &&
        chat.lastSenderId != uid &&
        !chat.isRead &&
        isVisible(contact.id, chat.lastMessageId, chat.time);
  }

  int get unreadCount => chats.where(hasUnread).length;

  Future<void> connect() async {
    if (connecting || ready || needsProfileSetup) return;
    connecting = true;
    connectionError = null;
    _changed();
    try {
      final profile = await _profiles.register(session);
      if (_disposed) return;
      if (profile == null) {
        needsProfileSetup = true;
      } else {
        _openProfile(profile);
      }
    } catch (error) {
      connectionError = serviceError(
        error,
        'Could not set up your profile. Try again.',
      );
    } finally {
      connecting = false;
      _changed();
    }
  }

  Future<void> completeProfile(
    String name,
    String bio,
    Uint8List? photo,
  ) async {
    if (!needsProfileSetup) return;
    if (photo != null || profilePhoto != null) {
      await preferences.saveProfilePhoto(uid, photo);
      if (_disposed) return;
      profilePhoto = photo;
    }
    final profile = await _profiles.createProfile(session, name, bio);
    if (_disposed) return;
    _openProfile(profile);
  }

  void _openProfile(Profile profile) {
    _ownProfile = profile;
    needsProfileSetup = false;
    ready = true;
    _ownSubscription = _profiles
        .watchProfile(uid)
        .listen(
          (profile) {
            _ownProfile = profile;
            _changed();
          },
          onError: (Object error) {
            connectionError = serviceError(
              error,
              'Could not load your profile.',
            );
            _changed();
          },
        );
    retryChats();
  }

  void retryChats() {
    unawaited(_chatsSubscription?.cancel());
    chatsLoading = true;
    chatsError = null;
    _chatsSubscription = _messaging
        .watchConversations(uid)
        .listen(
          (items) {
            for (final contact in _contacts.values) {
              contact.conversation = null;
            }
            _conversations = items;
            for (final chat in items) {
              final contact = _contacts.putIfAbsent(
                chat.peerId,
                () =>
                    Contact(Profile(uid: chat.peerId, name: 'Loop Chat user')),
              );
              contact.conversation = chat;
              _peerSubscriptions.putIfAbsent(
                contact.id,
                () => _profiles.watchProfile(contact.id).listen((profile) {
                  contact.profile = profile;
                  _changed();
                }, onError: (Object _) {}),
              );
            }
            chatsLoading = false;
            chatsError = null;
            _changed();
          },
          onError: (Object error) {
            chatsLoading = false;
            chatsError = serviceError(error, 'Could not load conversations.');
            _changed();
          },
        );
    _changed();
  }

  Future<Contact?> findContact(String number) async {
    final profile = await _profiles.findByPhone(number);
    if (profile == null || _disposed) return null;
    if (profile.uid == uid) throw StateError('This is your own number.');
    final contact = _contacts.putIfAbsent(profile.uid, () => Contact(profile));
    if (contact.conversation == null) contact.profile = profile;
    _changed();
    return contact;
  }

  Stream<List<Message>> watchMessages(Contact contact) =>
      _messaging.watchMessages(uid, contact.id);

  Future<void> send(Contact contact, String text) =>
      _messaging.send(uid, contact.id, text);

  Future<void> markRead(Contact contact, List<String> ids) =>
      _messaging.markRead(uid, contact.id, ids);

  bool isFavorite(Contact contact) => preferences.isFavorite(uid, contact.id);

  void toggleFavorite(Contact contact) {
    preferences.toggleFavorite(uid, contact.id);
    _changed();
  }

  bool isVisible(String peer, String messageId, DateTime time) =>
      preferences.isVisible(uid, peer, messageId, time);

  void hideMessage(Contact contact, Message message) {
    preferences.hideMessage(uid, contact.id, message.id);
    _changed();
  }

  void clearChat(Contact contact, DateTime through) {
    preferences.clearChat(uid, contact.id, through);
    _changed();
  }

  Future<void> updateProfile(String name, String bio) =>
      _profiles.updateProfile(session, name, bio);

  Future<void> signOut() async {
    if (signingOut) return;
    signingOut = true;
    _changed();
    try {
      await _auth.signOut();
    } finally {
      signingOut = false;
      _changed();
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_ownSubscription?.cancel());
    unawaited(_chatsSubscription?.cancel());
    for (final subscription in _peerSubscriptions.values) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
