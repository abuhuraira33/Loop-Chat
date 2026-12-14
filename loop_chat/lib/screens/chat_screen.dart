import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../chat_models.dart';
import '../chat_store.dart';
import '../services/errors.dart';
import '../widgets/shared.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.store,
    required this.contact,
    this.isEmbedded = false,
  });

  final ChatStore store;
  final Contact contact;
  final bool isEmbedded;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  final _searchController = TextEditingController();

  bool _isSearching = false;
  bool _sending = false;
  bool _loading = false;
  bool _reading = false;
  bool _readScheduled = false;
  String _searchQuery = '';
  String? _loadError;
  String? _receiptError;
  String? _sendError;
  List<Message> _messages = [];
  final _submittedReads = <String>{};
  StreamSubscription<List<Message>>? _subscription;

  @override
  void initState() {
    super.initState();
    widget.store.setActiveChat(widget.contact.id);
    widget.store.addListener(_subscribe);
    _subscribe();
  }

  void _subscribe() {
    if (widget.contact.conversation == null || _subscription != null) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    _subscription = widget.store
        .watchMessages(widget.contact)
        .listen(
          (messages) {
            if (!mounted) return;
            final latest = messages.lastOrNull;
            final hasNewMessage =
                latest != null && latest.id != _messages.lastOrNull?.id;
            final nearBottom =
                !_scroll.hasClients || _scroll.position.pixels <= 120;
            setState(() {
              _messages = messages;
              _loading = false;
            });
            _submittedReads.retainAll({
              for (final message in messages)
                if (!message.isRead) message.id,
            });
            if (hasNewMessage && nearBottom) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _scrollToBottom();
              });
            }
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() {
              _loading = false;
              _loadError = serviceError(error, 'Could not load messages.');
            });
          },
        );
  }

  Future<void> _retryMessages() async {
    await _subscription?.cancel();
    if (!mounted) return;
    _subscription = null;
    _subscribe();
  }

  void _queueReadReceipts() {
    if (_readScheduled ||
        _reading ||
        _receiptError != null ||
        !_messages.any(
          (message) =>
              message.senderId != widget.store.uid &&
              !message.isRead &&
              !_submittedReads.contains(message.id),
        )) {
      return;
    }
    _readScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readScheduled = false;
      if (mounted &&
          ModalRoute.isCurrentOf(context) != false &&
          TickerMode.valuesOf(context).enabled) {
        unawaited(_markRead());
      }
    });
  }

  Future<void> _markRead() async {
    final ids = [
      for (final message in _messages)
        if (message.senderId != widget.store.uid &&
            !message.isRead &&
            !_submittedReads.contains(message.id))
          message.id,
    ];
    if (ids.isEmpty || _reading) return;
    _reading = true;
    _submittedReads.addAll(ids);
    try {
      await widget.store.markRead(widget.contact, ids);
    } catch (error) {
      _submittedReads.removeAll(ids);
      _receiptError = serviceError(error, 'Could not update read receipts.');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  void dispose() {
    if (widget.store.activePeerId == widget.contact.id) {
      widget.store.setActiveChat(null);
    }
    widget.store.removeListener(_subscribe);
    unawaited(_subscription?.cancel());
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final draft = _input.text;
    if (_sending || draft.trim().isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      _sending = true;
      _sendError = null;
    });
    // Clear the composer straight away and keep the keyboard up: Firestore
    // applies the write to the local cache immediately, so the bubble appears
    // without waiting for the network. Restore the draft if it really fails.
    _input.clear();
    try {
      await widget.store.send(widget.contact, draft);
      if (!mounted) return;
      _scrollToBottom();
      _focus.requestFocus();
    } catch (error) {
      if (!mounted) return;
      if (_input.text.isEmpty) _input.text = draft;
      setState(() {
        _sendError = serviceError(
          error,
          'Could not send your message. Try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollToBottom() {
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  void _showMessageOptions(Message message) {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Copy message'),
              onTap: () {
                Navigator.pop(context);
                Clipboard.setData(ClipboardData(text: message.text));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Message copied to clipboard'),
                    duration: Duration(seconds: 2),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline_rounded,
                color: Colors.red,
              ),
              title: const Text(
                'Delete for me',
                style: TextStyle(color: Colors.red),
              ),
              onTap: () {
                Navigator.pop(context);
                HapticFeedback.lightImpact();
                widget.store.hideMessage(widget.contact, message);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _clear() async {
    final latest = _messages.lastOrNull;
    if (latest == null) return;
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear conversation?'),
        content: const Text('This hides the current messages on this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (clear == true && mounted) {
      widget.store.clearChat(widget.contact, latest.time);
    }
  }

  void _info() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PersonAvatar(
              name: widget.contact.name,
              color: widget.contact.color,
              radius: 42,
            ),
            const SizedBox(height: 16),
            Text(
              widget.contact.name,
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(widget.contact.bio, textAlign: TextAlign.center),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) {
      final c = widget.contact;
      final colors = Theme.of(context).colorScheme;
      final store = widget.store;
      if (ModalRoute.isCurrentOf(context) != false &&
          TickerMode.valuesOf(context).enabled) {
        _queueReadReceipts();
      }
      var messages = _messages.reversed
          .where((message) => store.isVisible(c.id, message.id, message.time))
          .toList();
      if (_searchQuery.trim().isNotEmpty) {
        messages = messages
            .where(
              (m) => m.text.toLowerCase().contains(_searchQuery.toLowerCase()),
            )
            .toList();
      }
      return Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !widget.isEmbedded,
          titleSpacing: widget.isEmbedded ? 16 : 0,
          title: _isSearching
              ? TextField(
                  controller: _searchController,
                  autofocus: true,
                  onChanged: (val) => setState(() => _searchQuery = val),
                  decoration: InputDecoration(
                    hintText: 'Search in conversation…',
                    border: InputBorder.none,
                    filled: false,
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        setState(() {
                          _isSearching = false;
                          _searchQuery = '';
                          _searchController.clear();
                        });
                      },
                    ),
                  ),
                )
              : InkWell(
                  onTap: _info,
                  borderRadius: BorderRadius.circular(16),
                  child: Row(
                    children: [
                      PersonAvatar(name: c.name, color: c.color, radius: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                              ),
                            ),
                            if (c.bio.isNotEmpty)
                              Text(
                                c.bio,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colors.primary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
          actions: [
            if (!_isSearching)
              IconButton(
                tooltip: 'Search in chat',
                icon: const Icon(Icons.search_rounded),
                onPressed: () => setState(() => _isSearching = true),
              ),
            PopupMenuButton<String>(
              tooltip: 'Conversation options',
              onSelected: (value) {
                if (value == 'favorite') widget.store.toggleFavorite(c);
                if (value == 'clear') _clear();
                if (value == 'info') _info();
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'info', child: const Text('Contact info')),
                PopupMenuItem(
                  value: 'favorite',
                  child: Text(
                    store.isFavorite(c)
                        ? 'Remove favorite'
                        : 'Add to favorites',
                  ),
                ),
                PopupMenuItem(
                  enabled: messages.isNotEmpty,
                  value: 'clear',
                  child: const Text('Clear for me'),
                ),
              ],
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: Column(
              children: [
                if (_receiptError case final error?)
                  ListTile(
                    dense: true,
                    title: Text(error),
                    trailing: TextButton(
                      onPressed: () => setState(() => _receiptError = null),
                      child: const Text('Retry'),
                    ),
                  ),
                Expanded(
                  child: _loadError != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              EmptyState(
                                title: 'Could not load messages',
                                message: _loadError!,
                              ),
                              TextButton(
                                onPressed: _retryMessages,
                                child: const Text('Try again'),
                              ),
                            ],
                          ),
                        )
                      : _loading ||
                            (store.chatsLoading && c.conversation == null)
                      ? const Center(child: CircularProgressIndicator())
                      : messages.isEmpty
                      ? EmptyState(
                          title: _searchQuery.isNotEmpty
                              ? 'No matching messages'
                              : 'Start a little conversation',
                          message: _searchQuery.isNotEmpty
                              ? 'Try searching for something else.'
                              : 'Send a message to say hello.',
                        )
                      : ListView.builder(
                          controller: _scroll,
                          reverse: true,
                          padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
                          itemCount: messages.length,
                          itemBuilder: (context, index) {
                            final message = messages[index];
                            final mine = message.senderId == store.uid;
                            return Reveal(
                              key: ValueKey(message.id),
                              child: GestureDetector(
                                onLongPress: () => _showMessageOptions(message),
                                child: Align(
                                  alignment: mine
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: Container(
                                    constraints: BoxConstraints(
                                      maxWidth:
                                          MediaQuery.sizeOf(context).width < 500
                                          ? MediaQuery.sizeOf(context).width *
                                                .78
                                          : 500,
                                    ),
                                    margin: const EdgeInsets.only(bottom: 12),
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      12,
                                      14,
                                      9,
                                    ),
                                    decoration: BoxDecoration(
                                      color: mine
                                          ? colors.primary
                                          : colors.surfaceContainerHighest
                                                .withValues(alpha: .6),
                                      borderRadius: BorderRadius.only(
                                        topLeft: const Radius.circular(20),
                                        topRight: const Radius.circular(20),
                                        bottomLeft: Radius.circular(
                                          mine ? 20 : 5,
                                        ),
                                        bottomRight: Radius.circular(
                                          mine ? 5 : 20,
                                        ),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          message.text,
                                          style: TextStyle(
                                            fontSize: 15,
                                            height: 1.45,
                                            color: mine
                                                ? colors.onPrimary
                                                : colors.onSurface,
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              timeLabel(message.time),
                                              style: TextStyle(
                                                fontSize: 9,
                                                color:
                                                    (mine
                                                            ? colors.onPrimary
                                                            : colors
                                                                  .onSurfaceVariant)
                                                        .withValues(alpha: .7),
                                              ),
                                            ),
                                            if (mine) ...[
                                              const SizedBox(width: 5),
                                              Icon(
                                                message.isRead
                                                    ? Icons.done_all_rounded
                                                    : Icons.check_rounded,
                                                semanticLabel: message.isRead
                                                    ? 'Read'
                                                    : 'Sent',
                                                size: 12,
                                                color: colors.onPrimary
                                                    .withValues(alpha: .7),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
                if (_sendError case final error?)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(error, style: TextStyle(color: colors.error)),
                    ),
                  ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('message-input'),
                            controller: _input,
                            focusNode: _focus,
                            textCapitalization: TextCapitalization.sentences,
                            minLines: 1,
                            maxLines: 4,
                            maxLength: maxMessageLength,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _send(),
                            decoration: const InputDecoration(
                              hintText: 'Write a message…',
                              counterText: '',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _input,
                          builder: (context, value, _) => IconButton.filled(
                            key: const Key('send-message'),
                            tooltip: 'Send message',
                            onPressed: _sending || value.text.trim().isEmpty
                                ? null
                                : _send,
                            style: IconButton.styleFrom(
                              minimumSize: const Size(52, 54),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                            icon: _sending
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.arrow_upward_rounded),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
