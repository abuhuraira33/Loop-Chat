import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:just_audio/just_audio.dart';
import 'package:record/record.dart';
import '../chat_models.dart';
import '../chat_store.dart';
import '../services/errors.dart';
import '../widgets/shared.dart';
import '../platform/delete_file.dart';
import '../platform/temp_path.dart';
import '../platform/read_file.dart';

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
  final _recorder = AudioRecorder();

  bool _isSearching = false;
  bool _sending = false;
  bool _sendingImage = false;
  bool _sendingVideo = false;
  bool _recording = false;
  bool _stoppingRecording = false;
  DateTime? _recordingStartedAt;
  Duration _recordingDuration = Duration.zero;
  Timer? _recordingTimer;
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
    _recordingTimer?.cancel();
    unawaited(_recorder.dispose());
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
    // apply the write to the local UI immediately, so the bubble appears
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

  Future<void> _startVoiceRecording() async {
    if (_sending || _recording) return;
    try {
      if (!await _recorder.hasPermission()) {
        if (mounted) {
          setState(
            () => _sendError =
                'Allow microphone access to record voice messages.',
          );
        }
        return;
      }
      final path = tempVoicePath('loop_${DateTime.now().microsecondsSinceEpoch}.m4a');
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );
      if (!mounted) return;
      setState(() {
        _sendError = null;
        _recording = true;
        _recordingStartedAt = DateTime.now();
        _recordingDuration = Duration.zero;
      });
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        final started = _recordingStartedAt;
        if (!mounted || started == null) return;
        final elapsed = DateTime.now().difference(started);
        if (elapsed >= const Duration(seconds: 120)) {
          unawaited(_finishVoiceRecording());
        } else {
          setState(() => _recordingDuration = elapsed);
        }
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _sendError = serviceError(error, 'Could not start recording.'),
        );
      }
    }
  }

  Future<void> _cancelVoiceRecording() async {
    _recordingTimer?.cancel();
    _recordingTimer = null;
    try {
      await _recorder.cancel();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _recording = false;
        _recordingStartedAt = null;
        _recordingDuration = Duration.zero;
      });
    }
  }

  Future<void> _finishVoiceRecording() async {
    if (!_recording || _stoppingRecording || _sending) return;
    _stoppingRecording = true;
    _recordingTimer?.cancel();
    _recordingTimer = null;
    final started = _recordingStartedAt;
    final elapsed = started == null
        ? _recordingDuration
        : DateTime.now().difference(started);
    final duration = elapsed > const Duration(seconds: 120)
        ? const Duration(seconds: 120)
        : elapsed;
    String? path;
    try {
      path = await _recorder.stop();
      if (mounted) {
        setState(() {
          _recording = false;
          _recordingStartedAt = null;
          _recordingDuration = duration;
          _sending = true;
          _sendError = null;
        });
      }
      if (path == null || duration < const Duration(milliseconds: 500)) {
        throw StateError('Record at least half a second of audio.');
      }
      final audio = await readLocalFileBytes(path);
      await widget.store.sendVoice(
        widget.contact,
        audio,
        duration.inMilliseconds,
      );
      if (mounted) _scrollToBottom();
    } catch (error) {
      if (mounted) {
        setState(() => _sendError = voiceMessageError(error));
      }
    } finally {
      if (path != null) {
        await deleteLocalFile(path);
      }
      _stoppingRecording = false;
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickAndSendImage(ImageSource source) async {
    if (_sending || _sendingImage || _sendingVideo || _recording) return;
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        imageQuality: 82,
        maxWidth: 1920,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _sendingImage = true;
        _sendError = null;
      });
      await widget.store.sendImage(widget.contact, bytes);
      if (mounted) _scrollToBottom();
    } catch (error) {
      if (mounted) {
        setState(() => _sendError = serviceError(error, 'Could not send image. Try again.'));
      }
    } finally {
      if (mounted) setState(() => _sendingImage = false);
    }
  }

  Future<void> _pickAndSendVideo(ImageSource source) async {
    if (_sending || _sendingImage || _sendingVideo || _recording) return;
    try {
      final file = await ImagePicker().pickVideo(
        source: source,
        maxDuration: const Duration(minutes: 2),
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _sendingVideo = true;
        _sendError = null;
      });
      final name = file.name.toLowerCase();
      final ext = name.contains('.') ? name.split('.').last : 'mp4';
      final mime = (file.mimeType != null && file.mimeType!.startsWith('video/'))
          ? file.mimeType!
          : (ext == 'mov' ? 'video/quicktime' : ext == 'webm' ? 'video/webm' : 'video/mp4');
      await widget.store.sendVideo(
        widget.contact,
        bytes,
        contentType: mime,
        fileExtension: ext,
      );
      if (mounted) _scrollToBottom();
    } catch (error) {
      if (mounted) {
        setState(() => _sendError = serviceError(error, 'Could not send video. Try again.'));
      }
    } finally {
      if (mounted) setState(() => _sendingVideo = false);
    }
  }

  Future<void> _showAttachmentSheet() async {
    if (_sending || _sendingImage || _sendingVideo || _recording) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photo from gallery'),
              onTap: () {
                Navigator.pop(context);
                _pickAndSendImage(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take photo'),
              onTap: () {
                Navigator.pop(context);
                _pickAndSendImage(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.video_library_outlined),
              title: const Text('Video from gallery'),
              onTap: () {
                Navigator.pop(context);
                _pickAndSendVideo(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam_outlined),
              title: const Text('Record video'),
              onTap: () {
                Navigator.pop(context);
                _pickAndSendVideo(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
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

  void _info() => showPersonProfileSheet(
    context,
    name: widget.contact.name,
    color: widget.contact.color,
    bio: widget.contact.bio,
    phoneNumber: widget.contact.phoneNumber,
    photo: widget.contact.photo,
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
      final visible = _messages
          .where((message) => store.isVisible(c.id, message.id, message.time))
          .toList()
        ..sort((a, b) => a.time.compareTo(b.time));
      var messages = visible.reversed.toList(); // newest-first for reverse:true (latest at bottom)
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
                      PersonAvatar(name: c.name, color: c.color, radius: 20, photo: c.photo),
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
                                        if (message.isVoice)
                                          _VoiceMessagePlayer(
                                            key: ValueKey('voice-${message.id}'),
                                            url: message.audioUrl,
                                            durationMs: message.durationMs,
                                            foreground: mine ? colors.onPrimary : colors.onSurface,
                                          )
                                        else if (message.isImage)
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              ClipRRect(
                                                borderRadius: BorderRadius.circular(12),
                                                child: Image.network(
                                                  message.imageUrl,
                                                  width: 240,
                                                  height: 240,
                                                  fit: BoxFit.cover,
                                                  cacheWidth: 480,
                                                  gaplessPlayback: true,
                                                  loadingBuilder: (context, child, progress) {
                                                    if (progress == null) return child;
                                                    return SizedBox(
                                                      width: 240,
                                                      height: 180,
                                                      child: Center(
                                                        child: CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                          color: mine ? colors.onPrimary : colors.primary,
                                                        ),
                                                      ),
                                                    );
                                                  },
                                                  errorBuilder: (context, error, stackTrace) => SizedBox(
                                                    width: 240,
                                                    child: Text(
                                                      'Photo unavailable',
                                                      style: TextStyle(color: mine ? colors.onPrimary : colors.onSurface),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              if (message.text.isNotEmpty && message.text != 'Photo') ...[
                                                const SizedBox(height: 6),
                                                Text(
                                                  message.text,
                                                  style: TextStyle(fontSize: 15, height: 1.45, color: mine ? colors.onPrimary : colors.onSurface),
                                                ),
                                              ],
                                            ],
                                          )
                                        else if (message.isVideo)
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              _VideoMessagePlayer(
                                                key: ValueKey('video-${message.id}'),
                                                url: message.videoUrl,
                                                foreground: mine ? colors.onPrimary : colors.onSurface,
                                              ),
                                              if (message.text.isNotEmpty && message.text != 'Video') ...[
                                                const SizedBox(height: 6),
                                                Text(
                                                  message.text,
                                                  style: TextStyle(fontSize: 15, height: 1.45, color: mine ? colors.onPrimary : colors.onSurface),
                                                ),
                                              ],
                                            ],
                                          )
                                        else
                                          Text(
                                            message.text,
                                            style: TextStyle(
                                              fontSize: 15,
                                              height: 1.45,
                                              color: mine ? colors.onPrimary : colors.onSurface,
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
                        if (_recording) ...[
                          IconButton(
                            tooltip: 'Cancel recording',
                            onPressed: _cancelVoiceRecording,
                            icon: const Icon(Icons.close_rounded),
                          ),
                          Expanded(
                            child: Text(
                              'Recording  ${_formatVoiceDuration(_recordingDuration)}',
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                          IconButton.filled(
                            tooltip: 'Send voice message',
                            onPressed: _finishVoiceRecording,
                            icon: const Icon(Icons.send_rounded),
                          ),
                        ] else ...[
                          IconButton(
                            tooltip: 'Add photo or video',
                            onPressed: (_sending || _sendingImage || _sendingVideo) ? null : _showAttachmentSheet,
                            icon: (_sendingImage || _sendingVideo)
                                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.attach_file_rounded),
                          ),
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
                          const SizedBox(width: 6),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _input,
                            builder: (context, value, _) {
                              final hasText = value.text.trim().isNotEmpty;
                              if (!hasText) {
                                return IconButton(
                                  tooltip: 'Record voice message',
                                  onPressed: _sending
                                      ? null
                                      : _startVoiceRecording,
                                  icon: const Icon(Icons.mic_rounded),
                                );
                              }
                              return IconButton.filled(
                                key: const Key('send-message'),
                                tooltip: 'Send message',
                                onPressed: _sending ? null : _send,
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
                              );
                            },
                          ),
                        ],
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

class _VoiceMessagePlayer extends StatefulWidget {
  const _VoiceMessagePlayer({
    super.key,
    required this.url,
    required this.durationMs,
    required this.foreground,
  });

  final String url;
  final int durationMs;
  final Color foreground;

  @override
  State<_VoiceMessagePlayer> createState() => _VoiceMessagePlayerState();
}

class _VoiceMessagePlayerState extends State<_VoiceMessagePlayer> {
  final _player = AudioPlayer();
  StreamSubscription<PlayerState>? _stateSubscription;
  StreamSubscription<Duration>? _positionSubscription;
  bool _loaded = false;
  bool _playing = false;
  bool _loading = false;
  String? _error;
  Duration _position = Duration.zero;

  @override
  void initState() {
    super.initState();
    _stateSubscription = _player.playerStateStream.listen((state) {
      if (!mounted) return;
      setState(() {
        _playing = state.playing;
        if (state.processingState == ProcessingState.completed) {
          _position = Duration.zero;
        }
      });
    });
    _positionSubscription = _player.positionStream.listen((position) {
      if (mounted) setState(() => _position = position);
    });
  }

  Future<void> _toggle() async {
    if (_playing) {
      await _player.pause();
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (!_loaded) {
        await _player.setUrl(widget.url);
        _loaded = true;
      }
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero);
      }
      unawaited(
        _player.play().catchError((Object _) {
          if (mounted) setState(() => _error = 'Playback failed');
        }),
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'Playback failed');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    unawaited(_stateSubscription?.cancel());
    unawaited(_positionSubscription?.cancel());
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = Duration(milliseconds: widget.durationMs);
    final progress = duration.inMilliseconds == 0
        ? 0.0
        : (_position.inMilliseconds / duration.inMilliseconds)
              .clamp(0.0, 1.0)
              .toDouble();
    return SizedBox(
      width: 210,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: _loading ? null : _toggle,
            color: widget.foreground,
            icon: _loading
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: widget.foreground,
                    ),
                  )
                : Icon(
                    _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 3,
                  color: widget.foreground,
                  backgroundColor: widget.foreground.withValues(alpha: .25),
                ),
                const SizedBox(height: 5),
                Text(
                  _error ??
                      _formatVoiceDuration(_loaded ? _position : duration),
                  style: TextStyle(fontSize: 11, color: widget.foreground),
                ),
              ],
            ),
          ),
          const SizedBox(width: 7),
          Icon(Icons.graphic_eq_rounded, size: 20, color: widget.foreground),
        ],
      ),
    );
  }
}

String _formatVoiceDuration(Duration duration) {
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

class _VideoMessagePlayer extends StatefulWidget {
  const _VideoMessagePlayer({super.key, required this.url, required this.foreground});
  final String url;
  final Color foreground;

  @override
  State<_VideoMessagePlayer> createState() => _VideoMessagePlayerState();
}

class _VideoMessagePlayerState extends State<_VideoMessagePlayer> {
  VideoPlayerController? _controller;
  bool _loading = false;
  bool _initialized = false;
  String? _error;

  Future<void> _initAndPlay() async {
    if (_loading) return;
    final url = widget.url.trim();
    if (url.isEmpty) {
      setState(() => _error = 'Video unavailable');
      return;
    }
    final existing = _controller;
    if (existing != null && _initialized) {
      if (existing.value.isPlaying) {
        await existing.pause();
      } else {
        await existing.play();
      }
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(url),
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await controller.initialize();
      controller.setLooping(false);
      controller.addListener(_onChanged);
      if (!mounted) {
        controller.removeListener(_onChanged);
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _initialized = true;
        _loading = false;
      });
      await controller.play();
    } catch (e) {
      debugPrint('Video load failed: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _initialized = false;
          _error = 'Video unavailable';
        });
      }
    }
  }

  void _onChanged() {
    if (!mounted) return;
    // Avoid rebuilding the whole screen every frame; play/pause/buffering changes are enough.
    setState(() {});
  }

  Future<void> _retry() async {
    final old = _controller;
    _controller = null;
    _initialized = false;
    old?.removeListener(_onChanged);
    await old?.dispose();
    if (!mounted) return;
    setState(() => _error = null);
    await _initAndPlay();
  }

  @override
  void dispose() {
    _controller?.removeListener(_onChanged);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return SizedBox(
        width: 240,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_error!, style: TextStyle(color: widget.foreground)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _retry,
                  icon: Icon(Icons.refresh_rounded, color: widget.foreground),
                  label: Text('Retry', style: TextStyle(color: widget.foreground)),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final uri = Uri.tryParse(widget.url);
                    if (uri != null) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                  },
                  icon: Icon(Icons.open_in_new_rounded, color: widget.foreground),
                  label: Text('Open', style: TextStyle(color: widget.foreground)),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final c = _controller;
    if (!_initialized || c == null) {
      return InkWell(
        onTap: _loading ? null : _initAndPlay,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 240,
          height: 160,
          decoration: BoxDecoration(
            color: Colors.black12,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: _loading
                ? CircularProgressIndicator(color: widget.foreground)
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                        padding: const EdgeInsets.all(10),
                        child: const Icon(Icons.play_arrow_rounded, size: 36, color: Colors.white),
                      ),
                      const SizedBox(height: 8),
                      Text('Tap to play video', style: TextStyle(color: widget.foreground, fontSize: 12)),
                    ],
                  ),
          ),
        ),
      );
    }

    return SizedBox(
      width: 240,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: AspectRatio(
          aspectRatio: c.value.aspectRatio == 0 ? 16 / 9 : c.value.aspectRatio,
          child: Stack(
            alignment: Alignment.center,
            children: [
              VideoPlayer(c),
              Positioned.fill(
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () async {
                      if (c.value.isPlaying) {
                        await c.pause();
                      } else {
                        await c.play();
                      }
                    },
                    child: Center(
                      child: AnimatedOpacity(
                        opacity: c.value.isPlaying ? 0.0 : 1.0,
                        duration: const Duration(milliseconds: 150),
                        child: Container(
                          decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            c.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            size: 36,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (c.value.isBuffering)
                const Positioned(left: 0, right: 0, bottom: 0, child: LinearProgressIndicator(minHeight: 2)),
            ],
          ),
        ),
      ),
    );
  }
}
