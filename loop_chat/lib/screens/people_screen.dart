import 'package:flutter/material.dart';

import '../chat_models.dart';
import '../chat_store.dart';
import '../services/errors.dart';
import '../services/phone_auth.dart';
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

  ChatStore get _store => widget.store;

  @override
  void dispose() {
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

  Future<void> _changeRequest(
    String peer,
    Future<void> Function() action,
  ) async {
    if (!_busyPeers.add(peer)) return;
    setState(() {});
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              serviceError(
                error,
                'Could not update the friend request. Try again.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyPeers.remove(peer));
    }
  }

  List<Widget> _responseActions(FriendRequest request) {
    final peer = request.senderId;
    return [
      FilledButton(
        onPressed: _busyPeers.contains(peer)
            ? null
            : () => _changeRequest(
                peer,
                () => _store.respondToFriendRequest(
                  request,
                  FriendRequestStatus.accepted,
                ),
              ),
        child: const Text('Accept'),
      ),
      OutlinedButton(
        onPressed: _busyPeers.contains(peer)
            ? null
            : () => _changeRequest(
                peer,
                () => _store.respondToFriendRequest(
                  request,
                  FriendRequestStatus.rejected,
                ),
              ),
        child: const Text('Reject'),
      ),
    ];
  }

  Widget _card({
    required String name,
    String? status,
    Contact? contact,
    required List<Widget> actions,
  }) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PersonAvatar(
                name: name,
                color: contact?.color ?? const Color(0xFFCFE5DE),
                photo: contact?.photo,
                radius: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: Theme.of(context).textTheme.titleMedium),
                    if (status != null) Text(status),
                  ],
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

  Widget _foundContact(Contact contact) {
    final request = _store.requestFor(contact.id);
    return _card(
      name: contact.name,
      status: request?.status == FriendRequestStatus.accepted
          ? 'Friends'
          : request?.status.label,
      contact: contact,
      actions: [
        if (request == null)
          FilledButton(
            onPressed:
                _store.friendsLoading ||
                    _store.friendsError != null ||
                    _busyPeers.contains(contact.id)
                ? null
                : () => _changeRequest(
                    contact.id,
                    () => _store.sendFriendRequest(contact),
                  ),
            child: const Text('Add Friend'),
          )
        else if (request.status == FriendRequestStatus.pending &&
            request.receiverId == _store.uid)
          ..._responseActions(request),
        TextButton(
          onPressed: () => widget.onMessage(contact),
          child: const Text('Message'),
        ),
      ],
    );
  }

  List<Widget> _findPeople() {
    final query = _search.text.trim().toLowerCase();
    final known = _store.contacts.where(
      (contact) => contact.name.toLowerCase().contains(query),
    );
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
      if (_result case final result?)
        _foundContact(result)
      else
        for (final contact in known) _foundContact(contact),
    ];
  }

  List<Widget> _requests() => [
    Text('Incoming', style: Theme.of(context).textTheme.titleMedium),
    if (_store.incomingRequests.isEmpty) const Text('No incoming requests.'),
    for (final request in _store.incomingRequests)
      _card(
        name: request.senderName,
        status: request.status.label,
        actions: request.status == FriendRequestStatus.pending
            ? _responseActions(request)
            : [],
      ),
    const SizedBox(height: 16),
    Text('Outgoing', style: Theme.of(context).textTheme.titleMedium),
    if (_store.outgoingRequests.isEmpty) const Text('No outgoing requests.'),
    for (final request in _store.outgoingRequests)
      _card(
        name: request.receiverName,
        status: request.status.label,
        actions: [],
      ),
  ];

  List<Widget> _friends() => [
    if (_store.friends.isEmpty)
      const Text('Accepted friends will appear here.'),
    for (final contact in _store.friends)
      _card(
        name: contact.name,
        contact: contact,
        actions: [
          FilledButton(
            onPressed: () => widget.onMessage(contact),
            child: const Text('Message'),
          ),
        ],
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final pending = _store.incomingRequests
        .where((request) => request.status == FriendRequestStatus.pending)
        .length;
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
        Wrap(
          spacing: 8,
          children: [
            for (final view in _PeopleView.values)
              ChoiceChip(
                label: Text(view.label),
                avatar: view == _PeopleView.requests && pending > 0
                    ? Text('$pending')
                    : null,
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
        if (_view == _PeopleView.find) ..._findPeople(),
        if (!_store.friendsLoading && _store.friendsError == null)
          ...switch (_view) {
            _PeopleView.find => <Widget>[],
            _PeopleView.requests => _requests(),
            _PeopleView.friends => _friends(),
          },
      ],
    );
  }
}
