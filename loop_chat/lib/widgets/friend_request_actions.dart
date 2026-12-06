import 'package:flutter/material.dart';

import '../chat_models.dart';
import '../chat_store.dart';
import '../services/errors.dart';

class FriendRequestActions extends StatelessWidget {
  const FriendRequestActions({
    super.key,
    required this.store,
    required this.request,
  });

  final ChatStore store;
  final FriendRequest request;

  Future<void> _respond(
    BuildContext context,
    FriendRequestStatus status,
  ) async {
    try {
      await store.respondToFriendRequest(request, status);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            serviceError(
              error,
              'Could not respond to the friend request. Try again.',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled =
        store.signingOut ||
        store.friendsLoading ||
        store.friendsError != null ||
        store.isRespondingTo(request);
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        FilledButton(
          onPressed: disabled
              ? null
              : () => _respond(context, FriendRequestStatus.accepted),
          child: const Text('Accept'),
        ),
        OutlinedButton(
          onPressed: disabled
              ? null
              : () => _respond(context, FriendRequestStatus.rejected),
          child: const Text('Reject'),
        ),
      ],
    );
  }
}
