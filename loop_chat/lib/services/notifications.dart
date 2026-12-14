import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Shows a system notification (heads-up banner + sound) when a new message
/// arrives. Implementations must be safe to call without awaiting.
abstract interface class Notifications {
  /// Initialises the platform notification channel and permission prompt.
  /// [onOpen] is called with the sender's uid when a notification is tapped,
  /// including when the tap launched the app from a terminated state.
  Future<void> initialize(void Function(String peerId) onOpen);

  Future<void> showMessage({
    required String peerId,
    required String title,
    required String body,
  });

  Future<void> cancel(String peerId);
}

class LoopNotifications implements Notifications {
  static const _channelId = 'loop_chat_messages';
  static const _channelName = 'Messages';
  static const _channelDescription = 'New chat messages';

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  void Function(String peerId)? _onOpen;

  @override
  Future<void> initialize(void Function(String peerId) onOpen) async {
    // Keep the newest callback even after initialisation (e.g. after signing
    // out and back in).
    _onOpen = onOpen;
    if (_ready) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_notification'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: true,
            requestBadgePermission: true,
            requestSoundPermission: true,
          ),
          macOS: DarwinInitializationSettings(
            requestAlertPermission: true,
            requestBadgePermission: true,
            requestSoundPermission: true,
          ),
        ),
        onDidReceiveNotificationResponse: (response) {
          final peerId = response.payload;
          if (peerId != null && peerId.isNotEmpty) _onOpen?.call(peerId);
        },
      );

      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        await android.createNotificationChannel(
          const AndroidNotificationChannel(
            _channelId,
            _channelName,
            description: _channelDescription,
            importance: Importance.high,
            playSound: true,
            enableVibration: true,
          ),
        );
        // Android 13+ shows the runtime permission dialog the first time.
        await android.requestNotificationsPermission();
      }

      // Handles the case where tapping a notification launched the app.
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        final peerId = launch?.notificationResponse?.payload;
        if (peerId != null && peerId.isNotEmpty) _onOpen?.call(peerId);
      }
      _ready = true;
    } catch (error) {
      // Notifications are an enhancement: never break the app over them.
      debugPrint('Loop Chat notifications unavailable: $error');
    }
  }

  @override
  Future<void> showMessage({
    required String peerId,
    required String title,
    required String body,
  }) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: _idFor(peerId),
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            channelDescription: _channelDescription,
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
            styleInformation: BigTextStyleInformation(body),
            ticker: title,
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
          macOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        payload: peerId,
      );
    } catch (error) {
      debugPrint('Loop Chat could not show a notification: $error');
    }
  }

  @override
  Future<void> cancel(String peerId) async {
    if (!_ready) return;
    try {
      await _plugin.cancel(id: _idFor(peerId));
    } catch (_) {
      // Nothing to cancel.
    }
  }

  /// Stable, non-random id so re-notifying a chat replaces the old banner.
  static int _idFor(String peerId) {
    var hash = 0x811c9dc5;
    for (final unit in peerId.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }
}
