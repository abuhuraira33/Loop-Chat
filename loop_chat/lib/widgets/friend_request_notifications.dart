import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../chat_models.dart';
import '../chat_store.dart';
import 'friend_request_actions.dart';
import 'shared.dart';

class FriendRequestNotifications extends StatefulWidget {
  const FriendRequestNotifications({
    super.key,
    required this.store,
    required this.peopleVisible,
    required this.child,
  });

  final ChatStore store;
  final ValueListenable<bool> peopleVisible;
  final Widget child;

  @override
  State<FriendRequestNotifications> createState() =>
      _FriendRequestNotificationsState();
}

class _FriendRequestNotificationsState
    extends State<FriendRequestNotifications> {
  final _dismissed = <(String, DateTime?)>{};

  FriendRequest? _nextRequest() {
    final store = widget.store;
    // People already presents these requests with actions at the top of the view.
    if (!store.ready ||
        store.signingOut ||
        store.friendsLoading ||
        store.friendsError != null ||
        widget.peopleVisible.value) {
      return null;
    }
    final pending =
        store.pendingIncomingRequests
            .where((request) => !_dismissed.contains(request.attemptKey))
            .toList()
          ..sort((a, b) {
            final age = (a.createdAt?.microsecondsSinceEpoch ?? 0).compareTo(
              b.createdAt?.microsecondsSinceEpoch ?? 0,
            );
            return age == 0 ? a.senderId.compareTo(b.senderId) : age;
          });
    return pending.firstOrNull;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.store, widget.peopleVisible]),
    builder: (context, _) {
      final request = _nextRequest();
      return Column(
        children: [
          if (request != null)
            _RequestBanner(
              key: ValueKey(request.attemptKey),
              store: widget.store,
              request: request,
              onDismiss: () =>
                  setState(() => _dismissed.add(request.attemptKey)),
            ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: request != null,
              child: widget.child,
            ),
          ),
        ],
      );
    },
  );
}

class _RequestBanner extends StatelessWidget {
  const _RequestBanner({
    super.key,
    required this.store,
    required this.request,
    required this.onDismiss,
  });

  final ChatStore store;
  final FriendRequest request;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      key: const Key('friend-request-banner'),
      color: theme.colorScheme.surfaceContainerHigh,
      elevation: 2,
      child: SafeArea(
        bottom: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PersonAvatar(
                        name: request.senderName,
                        color: const Color(0xFFCFE5DE),
                        photo: store.requestSenderPhoto(request),
                        radius: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Incoming Friend Request',
                                style: theme.textTheme.labelLarge,
                              ),
                              Text(
                                request.senderName,
                                style: theme.textTheme.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Semantics(
                        label: 'Dismiss notification',
                        child: IconButton(
                          key: const Key('dismiss-friend-request-banner'),
                          onPressed: onDismiss,
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FriendRequestActions(store: store, request: request),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
