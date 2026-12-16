import 'dart:async';

import 'package:flutter/material.dart';

import '../chat_models.dart';
import '../chat_store.dart';
import '../services/errors.dart';
import '../services/phone_auth.dart';
import '../widgets/friend_request_actions.dart';
import '../widgets/shared.dart';

enum _PeopleView {
  find('Find People'),
  requests('Requests'),
  friends('Friends');

  const _PeopleView(this.label);
  final String label;
}

class PeopleScreen extends StatefulWidget {
  const PeopleScreen({
    super.key,
    required this.store,
    required this.onMessage,
    required this.onProfile,
  });

  final ChatStore store;
  final ValueChanged<Contact> onMessage;
  final VoidCallback onProfile;

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  final _search = TextEditingController();
  final _busyPeers = <String>{};
  _PeopleView _view = _PeopleView.find;
  Contact? _result;
  bool _lookingUp = false;
  String? _searchError;
  Timer? _cooldownTimer;

  ChatStore get _store => widget.store;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _findByPhone() async {
    if (_lookingUp) return;
    final number = normalizePhone(_search.text);
    if (number == null || number == _store.phoneNumber) {
      setState(
        () => _searchError = number == null
            ? 'Enter a mobile number with its country code.'
            : 'This is your own number.',
      );
      return;
    }
    setState(() {
      _lookingUp = true;
      _result = null;
      _searchError = null;
    });
    try {
      final contact = await _store.findContact(number);
      if (!mounted) return;
      setState(() {
        _result = contact;
        if (contact == null) {
          _searchError = 'No Loop Chat user was found for that number.';
        }
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _searchError = serviceError(
            error,
            'Could not look up this number. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
  }

  Future<void> _runContactAction(
    String peer,
    Future<void> Function() action, {
    String failureMessage = 'Could not update the friend request. Try again.',
  }) async {
    if (!_busyPeers.add(peer)) return;
    setState(() {});
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(serviceError(error, failureMessage))),
        );
      }
    } finally {
      if (mounted) setState(() => _busyPeers.remove(peer));
    }
  }

  Future<void> _removeRejectedContact(Contact contact) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove this user from your list?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final search = _search.text;
    final result = _result;
    await _runContactAction(contact.id, () async {
      await _store.hideRejectedContact(contact);
      if (!mounted ||
          _search.text != search ||
          _result != result ||
          !_store.isRejectedContactHidden(contact)) {
        return;
      }
      setState(() {
        _search.clear();
        _result = null;
        _searchError = null;
      });
    }, failureMessage: 'Could not remove this user. Try again.');
  }

  Widget _card({
    required String name,
    String? status,
    Contact? contact,
    ImageProvider? photo,
    String bio = '',
    required List<Widget> actions,
  }) {
    final avatarPhoto = photo ?? contact?.photo;
    final openProfile = contact == null
        ? null
        : () => showPersonProfileSheet(
              context,
              name: contact.name,
              color: contact.color,
              bio: contact.bio,
              phoneNumber: contact.phoneNumber,
              photo: contact.photo,
            );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                InkWell(
                  onTap: openProfile,
                  borderRadius: BorderRadius.circular(24),
                  child: PersonAvatar(
                    name: name,
                    color: contact?.color ?? const Color(0xFFCFE5DE),
                    photo: avatarPhoto,
                    radius: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: InkWell(
                    onTap: openProfile,
                    borderRadius: BorderRadius.circular(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: Theme.of(context).textTheme.titleMedium),
                        if (status != null) Text(status),
                        if (contact != null && bio.isNotEmpty)
                          Text(
                            bio,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                ),
                if (contact != null)
                  IconButton(
                    tooltip: _store.isFavorite(contact)
                        ? 'Remove favorite'
                        : 'Add favorite',
                    onPressed: () => _store.toggleFavorite(contact),
                    icon: Icon(
                      _store.isFavorite(contact)
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                    ),
                  ),
              ],
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 4, children: actions),
            ],
          ],
        ),
      ),
    );
  }

  String _requestStatus(FriendRequest request, DateTime now) {
    if (request.status != FriendRequestStatus.rejected) {
      return request.status.label;
    }
    final deadline = request.retryAt;
    if (deadline == null) return 'Request rejected';
    final remaining = deadline.difference(now);
    if (remaining <= Duration.zero) {
      return 'Request rejected · You can send a new request';
    }

    final minutes = Duration(minutes: remaining.inMinutes);
    final period = [
      if (minutes.inDays > 0) '${minutes.inDays}d',
      if (minutes.inHours % 24 > 0) '${minutes.inHours % 24}h',
      if (minutes.inMinutes % 60 > 0) '${minutes.inMinutes % 60}m',
    ].join(' ');
    return 'Request rejected · Try again in ${period.isEmpty ? 'less than a minute' : period}';
  }

  void _scheduleCooldownRefresh(
    DateTime now,
    Iterable<FriendRequest> requests,
  ) {
    _cooldownTimer?.cancel();
    Duration? next;
    for (final request in requests) {
      final remaining = request.retryAt?.difference(now);
      if (remaining != null &&
          remaining > Duration.zero &&
          (next == null || remaining < next)) {
        next = remaining;
      }
    }
    if (next == null) return;
    const interval = Duration(minutes: 1);
    _cooldownTimer = Timer(
      next < interval ? next : interval,
      () => setState(() {}),
    );
  }

  Widget _foundContact(Contact contact, DateTime now) {
    final request = _store.requestFor(contact.id);
    final incoming =
        request?.status == FriendRequestStatus.pending &&
            request?.receiverId == _store.uid
        ? request
        : null;
    return _card(
      name: contact.name,
      bio: contact.bio,
      status: incoming != null
          ? 'Incoming Friend Request'
          : request == null
          ? null
          : request.status == FriendRequestStatus.accepted
          ? 'Friends'
          : _requestStatus(request, now),
      contact: contact,
      photo: incoming == null ? null : _store.requestSenderPhoto(incoming),
      actions: [
        if (incoming != null)
          FriendRequestActions(store: _store, request: incoming),
        if (request == null || request.canRetryAt(now))
          FilledButton(
            onPressed:
                _store.friendsLoading ||
                    _store.friendsError != null ||
                    _busyPeers.contains(contact.id)
                ? null
                : () => _runContactAction(
                    contact.id,
                    () => _store.sendFriendRequest(contact),
                  ),
            child: const Text('Add Friend'),
          ),
        TextButton(
          onPressed: () => widget.onMessage(contact),
          child: const Text('Message'),
        ),
        TextButton(
          onPressed: () => showPersonProfileSheet(
            context,
            name: contact.name,
            color: contact.color,
            bio: contact.bio,
            phoneNumber: contact.phoneNumber,
            photo: contact.photo,
          ),
          child: const Text('View profile'),
        ),
        if (request?.status == FriendRequestStatus.rejected &&
            !_store.isRejectedContactHidden(contact))
          TextButton.icon(
            onPressed: _busyPeers.contains(contact.id)
                ? null
                : () => _removeRejectedContact(contact),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Delete'),
          ),
      ],
    );
  }

  List<Contact> _searchResults(Set<String> pendingSenders) {
    if (_view != _PeopleView.find) return [];
    if (_result case final result?) return [result];
    final query = _search.text.trim().toLowerCase();
    return _store.contacts
        .where(
          (contact) => query.isEmpty
              ? !pendingSenders.contains(contact.id) &&
                    !_store.isRejectedContactHidden(contact)
              : contact.name.toLowerCase().contains(query),
        )
        .toList();
  }

  List<Widget> _findPeople(DateTime now, List<Contact> results) {
    return [
      TextField(
        key: const Key('search'),
        controller: _search,
        enabled: !_lookingUp,
        onChanged: (_) => setState(() {
          _result = null;
          _searchError = null;
        }),
        onSubmitted: (_) => _findByPhone(),
        decoration: InputDecoration(
          hintText: 'Search name or phone number',
          prefixIcon: const Icon(Icons.search_rounded),
          errorText: _searchError,
          errorMaxLines: 3,
        ),
      ),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.tonalIcon(
          key: const Key('find-by-phone'),
          onPressed: _lookingUp ? null : _findByPhone,
          icon: const Icon(Icons.person_search_outlined),
          label: Text(_lookingUp ? 'Looking up…' : 'Find by phone'),
        ),
      ),
      const SizedBox(height: 8),
      for (final contact in results) _foundContact(contact, now),
    ];
  }

  List<Widget> _requests(
    List<FriendRequest> incoming,
    List<FriendRequest> outgoing,
    DateTime now,
  ) {
    final previous = incoming.where(
      (request) => request.status != FriendRequestStatus.pending,
    );
    final titleStyle = Theme.of(context).textTheme.titleMedium;
    return [
      if (incoming.isEmpty) const Text('No incoming requests.'),
      if (previous.isNotEmpty) ...[
        Text('Previous incoming requests', style: titleStyle),
        for (final request in previous)
          _card(
            name: request.senderName,
            photo: _store.requestSenderPhoto(request),
            status: _requestStatus(request, now),
            actions: [],
          ),
      ],
      const SizedBox(height: 16),
      Text('Outgoing', style: titleStyle),
      if (outgoing.isEmpty) const Text('No outgoing requests.'),
      for (final request in outgoing)
        _card(
          name: request.receiverName,
          status: _requestStatus(request, now),
          actions: [],
        ),
    ];
  }

  List<Widget> _friends() => [
    if (_store.friends.isEmpty)
      const Text('Accepted friends will appear here.'),
    for (final contact in _store.friends)
      _card(
        name: contact.name,
        bio: contact.bio,
        contact: contact,
        actions: [
          FilledButton(
            onPressed: () => widget.onMessage(contact),
            child: const Text('Message'),
          ),
          TextButton(
            onPressed: () => showPersonProfileSheet(
              context,
              name: contact.name,
              color: contact.color,
              bio: contact.bio,
              phoneNumber: contact.phoneNumber,
              photo: contact.photo,
            ),
            child: const Text('View profile'),
          ),
        ],
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final incoming = _store.incomingRequests;
    final outgoing = _store.outgoingRequests;
    final pending = _store.pendingIncomingRequests.toList();
    final searchResults = _searchResults({
      for (final request in pending) request.senderId,
    });
    final displayedInSearch = {for (final contact in searchResults) contact.id};
    _scheduleCooldownRefresh(now, [...incoming, ...outgoing]);
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Your people',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
            IconButton(
              tooltip: 'Your profile',
              onPressed: widget.onProfile,
              icon: PersonAvatar(
                name: _store.name,
                photo: _store.profilePhotoImage,
                color: const Color(0xFFCFE5DE),
                radius: 19,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (pending.isNotEmpty && _store.friendsError == null) ...[
          Row(
            children: [
              Text(
                'Incoming requests',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(width: 8),
              Badge.count(
                key: const Key('pending-request-count'),
                count: pending.length,
                largeSize: 22,
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final request in pending)
            if (!displayedInSearch.contains(request.senderId))
              _card(
                name: request.senderName,
                photo: _store.requestSenderPhoto(request),
                actions: [
                  FriendRequestActions(store: _store, request: request),
                ],
              ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          children: [
            for (final view in _PeopleView.values)
              ChoiceChip(
                label: Text(view.label),
                selected: _view == view,
                showCheckmark: false,
                onSelected: (_) => setState(() => _view = view),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (_store.friendsError case final error?) ...[
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _store.retryFriends,
              child: const Text('Try again'),
            ),
          ),
        ],
        if (_store.friendsLoading) const LinearProgressIndicator(),
        if (_view == _PeopleView.find) ..._findPeople(now, searchResults),
        if (!_store.friendsLoading && _store.friendsError == null)
          ...switch (_view) {
            _PeopleView.find => <Widget>[],
            _PeopleView.requests => _requests(incoming, outgoing, now),
            _PeopleView.friends => _friends(),
          },
      ],
    );
  }
}
