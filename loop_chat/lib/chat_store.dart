import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'chat_models.dart';
import 'preferences.dart';
import 'services/errors.dart';
import 'services/supabase_chat.dart';
import 'services/supabase_friend_requests.dart';
import 'services/notifications.dart';
import 'services/phone_auth.dart';

class Contact {
  Contact(this.profile);

  Profile profile;
  Conversation? conversation;

  String get id => profile.uid;
  String get name => profile.name;
  String get bio => profile.bio;
  String get phoneNumber => profile.phoneNumber;
  ImageProvider? get photo => photoFromUrl(profile.photoUrl);

  static ImageProvider? photoFromUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? NetworkImage(uri.toString())
        : null;
  }

  Color get color => const Color(0xFFCFE5DE);
}

class ChatStore extends ChangeNotifier {
  ChatStore({
    required this.session,
    required PhoneAuth auth,
    required Profiles profiles,
    required Messaging messaging,
    required FriendRequests friendRequests,
    required this.preferences,
    this.notifications,
  }) : _auth = auth,
       _profiles = profiles,
       _messaging = messaging,
       _friendService = friendRequests {
    unawaited(connect());
  }

  final PhoneSession session;
  final PhoneAuth _auth;
  final Profiles _profiles;
  final Messaging _messaging;
  final FriendRequests _friendService;
  final LoopPreferences preferences;
  final Notifications? notifications;
  final _contacts = <String, Contact>{};
  final _peerSubscriptions = <String, StreamSubscription<Profile>>{};
  StreamSubscription<Profile>? _ownSubscription;
  StreamSubscription<List<Conversation>>? _chatsSubscription;
  StreamSubscription<List<FriendRequest>>? _friendSubscription;
  Map<String, FriendRequest> _requests = {};
  final _respondingTo = <(String, DateTime?)>{};
  bool friendsLoading = true;
  String? friendsError;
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
  bool _profilePhotoMigrationStarted = false;

  /// Whether the app is currently in the foreground (updated by the app shell).
  bool appInForeground = true;

  /// Chat currently on screen, used to suppress notifications for that chat.
  String? activePeerId;

  /// Set when a notification is tapped; the home screen opens this chat.
  String? pendingOpenPeerId;

  bool _chatsPrimed = false;
  final _knownLastMessages = <String, String>{};

  /// Message ids already announced on this device, so realtime updates
  /// and an FCM push for the same message never produce two banners.
  final _notifiedMessageIds = <String>{};

  bool _markNotified(String messageId) {
    if (messageId.isEmpty) return true;
    if (!_notifiedMessageIds.add(messageId)) return false;
    if (_notifiedMessageIds.length > 200) {
      _notifiedMessageIds.remove(_notifiedMessageIds.first);
    }
    return true;
  }

  String get uid => session.uid;
  String get phoneNumber => session.phoneNumber;
  String get name => _ownProfile?.name ?? 'Loop Chat user';
  String get bio => _ownProfile?.bio ?? '';
  String get profilePhotoUrl => _ownProfile?.photoUrl ?? '';
  late Uint8List? profilePhoto = preferences.profilePhoto(uid);
  ImageProvider? get profilePhotoImage {
    final bytes = profilePhoto;
    if (bytes != null) return MemoryImage(bytes);
    return Contact.photoFromUrl(profilePhotoUrl);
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

  FriendRequest? requestFor(String peerId) => _requests[peerId];

  List<FriendRequest> get incomingRequests =>
      _requests.values.where((request) => request.receiverId == uid).toList();

  Iterable<FriendRequest> get pendingIncomingRequests => _requests.values.where(
    (request) =>
        request.receiverId == uid &&
        request.status == FriendRequestStatus.pending,
  );

  bool isRespondingTo(FriendRequest request) =>
      _respondingTo.contains(request.attemptKey);

  List<FriendRequest> get outgoingRequests =>
      _requests.values.where((request) => request.senderId == uid).toList();

  ImageProvider? requestSenderPhoto(FriendRequest request) =>
      _contacts[request.senderId]?.photo ??
      Contact.photoFromUrl(request.senderPhotoUrl);

  List<Contact> get friends => [
    for (final entry in _requests.entries)
      if (entry.value.status == FriendRequestStatus.accepted)
        _contacts[entry.key]!,
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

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
    if (photo != null) {
      await _profiles.updateProfile(
        session,
        name,
        bio,
        photo: photo,
        photoChanged: true,
      );
    }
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
            final localPhoto = profilePhoto;
            if (!_profilePhotoMigrationStarted &&
                profile.photoUrl.isEmpty &&
                localPhoto != null) {
              _profilePhotoMigrationStarted = true;
              unawaited(
                _profiles
                    .updateProfile(
                      session,
                      profile.name,
                      profile.bio,
                      photo: localPhoto,
                      photoChanged: true,
                    )
                    .catchError((Object _) {}),
              );
            }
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
    retryFriends();
  }

  void retryFriends() {
    if (_disposed || signingOut || !ready) return;
    _stopFriends();
    friendsLoading = true;
    friendsError = null;
    _friendSubscription = _friendService
        .watchRequests(uid)
        .listen(
          (requests) {
            _requests = {
              for (final request in requests) request.peerId(uid): request,
            };
            _respondingTo.retainAll(
              pendingIncomingRequests.map((request) => request.attemptKey),
            );
            for (final entry in _requests.entries) {
              final request = entry.value;
              if (request.status == FriendRequestStatus.pending) continue;
              final peer = _contacts.putIfAbsent(
                entry.key,
                () => Contact(
                  Profile(
                    uid: entry.key,
                    name: request.senderId == uid
                        ? request.receiverName
                        : request.senderName,
                    photoUrl: request.senderId == uid
                        ? ''
                        : request.senderPhotoUrl,
                  ),
                ),
              );
              if (request.status == FriendRequestStatus.accepted) {
                _watchPeer(peer);
              }
            }
            friendsLoading = false;
            friendsError = null;
            _changed();
          },
          onError: (Object error) {
            friendsLoading = false;
            friendsError = serviceError(
              error,
              'Could not load friend requests.',
            );
            _changed();
          },
        );
    _changed();
  }

  void _stopFriends() {
    final subscription = _friendSubscription;
    _friendSubscription = null;
    unawaited(subscription?.cancel());
  }

  Future<void> sendFriendRequest(Contact contact) async {
    if (contact.id == uid) throw ArgumentError('You cannot add yourself.');
    final profile = _ownProfile;
    if (profile == null || signingOut) {
      throw StateError('Your profile is unavailable.');
    }
    final request = requestFor(contact.id);
    if (request != null && !request.canRetryAt(DateTime.now())) return;
    await _friendService.sendRequest(profile, contact.profile);
  }

  Future<void> respondToFriendRequest(
    FriendRequest request,
    FriendRequestStatus status,
  ) async {
    if (request.receiverId != uid || signingOut) {
      throw StateError('Only the recipient can respond to this request.');
    }
    final current = requestFor(request.senderId);
    if (current == null ||
        current.receiverId != uid ||
        current.status != FriendRequestStatus.pending ||
        current.attemptKey != request.attemptKey ||
        !_respondingTo.add(request.attemptKey)) {
      return;
    }
    _changed();
    try {
      await _friendService.respond(
        uid,
        request.senderId,
        status,
        expectedCreatedAt: request.createdAt,
      );
      // Keep both surfaces disabled until the request stream reflects the response.
    } catch (_) {
      _respondingTo.remove(request.attemptKey);
      _changed();
      rethrow;
    }
  }

  void retryChats() {
    unawaited(_chatsSubscription?.cancel());
    chatsLoading = true;
    chatsError = null;
    _chatsPrimed = false;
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
              _watchPeer(contact);
            }
            _notifyNewMessages(items);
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

  /// Compares each conversation with the last state we saw and raises a system
  /// notification for genuinely new incoming messages. The first snapshot after
  /// connecting only seeds the baseline so old unread chats do not spam.
  void _notifyNewMessages(List<Conversation> items) {
    if (!_chatsPrimed) {
      _chatsPrimed = true;
      for (final chat in items) {
        _knownLastMessages[chat.peerId] = chat.lastMessageId;
      }
      return;
    }
    for (final chat in items) {
      final previous = _knownLastMessages[chat.peerId];
      _knownLastMessages[chat.peerId] = chat.lastMessageId;
      if (previous == chat.lastMessageId) continue;
      if (chat.lastSenderId == uid || chat.isRead) continue;
      // While the app is not visible the operating system displays the FCM
      // push. Keeping this path foreground-only avoids a second banner for the
      // same message while the app is in the background.
      if (!appInForeground) continue;
      // No banner for the conversation the user is actively looking at.
      if (activePeerId == chat.peerId) continue;
      if (!preferences.isVisible(
        uid,
        chat.peerId,
        chat.lastMessageId,
        chat.time,
      )) {
        continue;
      }
      if (!_markNotified(chat.lastMessageId)) continue;
      unawaited(
        notifications?.showMessage(
          peerId: chat.peerId,
          title: _contacts[chat.peerId]?.name ?? 'Loop Chat',
          body: chat.lastMessage,
        ),
      );
    }
  }


  void setActiveChat(String? peerId) {
    activePeerId = peerId;
    if (peerId != null) unawaited(notifications?.cancel(peerId));
  }

  void openFromNotification(String peerId) {
    pendingOpenPeerId = peerId;
    _changed();
  }

  void clearPendingOpen() {
    pendingOpenPeerId = null;
  }

  void _watchPeer(Contact contact) {
    _peerSubscriptions.putIfAbsent(
      contact.id,
      () => _profiles.watchProfile(contact.id).listen((profile) {
        contact.profile = profile;
        _changed();
      }, onError: (Object _) {}),
    );
  }

  Future<Contact?> findContact(String number) async {
    final profile = await _profiles.findByPhone(number);
    if (profile == null || _disposed) return null;
    if (profile.uid == uid) throw StateError('This is your own number.');
    final contact = _contacts.putIfAbsent(profile.uid, () => Contact(profile));
    if (contact.conversation == null &&
        requestFor(contact.id)?.status != FriendRequestStatus.accepted) {
      contact.profile = profile;
    }
    _changed();
    return contact;
  }

  Stream<List<Message>> watchMessages(Contact contact) =>
      _messaging.watchMessages(uid, contact.id);

  Future<void> send(Contact contact, String text) => _messaging.send(
    uid,
    contact.id,
    text,
    createChat: contact.conversation == null,
  );

  Future<void> sendVoice(Contact contact, Uint8List audio, int durationMs) =>
      _messaging.sendVoice(
        uid,
        contact.id,
        audio,
        durationMs,
        createChat: contact.conversation == null,
      );

  Future<void> sendImage(Contact contact, Uint8List image, {String caption = ''}) =>
      _messaging.sendImage(
        uid,
        contact.id,
        image,
        caption: caption,
        createChat: contact.conversation == null,
      );

  Future<void> sendVideo(
    Contact contact,
    Uint8List video, {
    String caption = '',
    String contentType = 'video/mp4',
    String fileExtension = 'mp4',
  }) =>
      _messaging.sendVideo(
        uid,
        contact.id,
        video,
        caption: caption,
        contentType: contentType,
        fileExtension: fileExtension,
        createChat: contact.conversation == null,
      );

  Future<void> markRead(Contact contact, List<String> ids) =>
      _messaging.markRead(
        uid,
        contact.id,
        ids,
        lastMessageId: contact.conversation?.lastMessageId,
      );

  bool isFavorite(Contact contact) => preferences.isFavorite(uid, contact.id);

  bool isRejectedContactHidden(Contact contact) =>
      requestFor(contact.id)?.status == FriendRequestStatus.rejected &&
      preferences.isRejectedContactHidden(uid, contact.id);

  Future<void> hideRejectedContact(Contact contact) async {
    if (requestFor(contact.id)?.status != FriendRequestStatus.rejected) return;
    await preferences.hideRejectedContact(uid, contact.id);
    _changed();
  }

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

  Future<void> updateProfile(
    String name,
    String bio, {
    Uint8List? photo,
    bool photoChanged = false,
  }) async {
    await _profiles.updateProfile(
      session,
      name,
      bio,
      photo: photo,
      photoChanged: photoChanged,
    );
    if (photoChanged) {
      await preferences.saveProfilePhoto(uid, photo);
      profilePhoto = photo;
      _changed();
    }
  }

  Future<void> signOut() async {
    if (signingOut) return;
    signingOut = true;
    _changed();
    var signedOut = false;
    try {
      _stopFriends();
      await _auth.signOut();
      signedOut = true;
    } finally {
      signingOut = false;
      if (!signedOut) retryFriends();
      _changed();
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopFriends();
    unawaited(_ownSubscription?.cancel());
    unawaited(_chatsSubscription?.cancel());
    for (final subscription in _peerSubscriptions.values) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
