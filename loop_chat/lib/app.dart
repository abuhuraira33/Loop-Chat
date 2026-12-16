import 'dart:async';

import 'package:flutter/material.dart';

import 'chat_store.dart';
import 'preferences.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'screens/profile_setup_screen.dart';
import 'screens/splash_screen.dart';
import 'services/errors.dart';
import 'services/supabase_chat.dart';
import 'services/supabase_friend_requests.dart';
import 'services/notifications.dart';
import 'services/phone_auth.dart';
import 'theme.dart';
import 'widgets/friend_request_notifications.dart';
import 'widgets/shared.dart';

class LoopChatApp extends StatefulWidget {
  const LoopChatApp({
    super.key,
    required this.auth,
    required this.preferences,
    required this.profiles,
    required this.messaging,
    required this.friendRequests,
    this.notifications,
  });

  final PhoneAuth auth;
  final LoopPreferences preferences;
  final Profiles profiles;
  final Messaging messaging;
  final FriendRequests friendRequests;
  final Notifications? notifications;

  Widget _themedApp(Widget home, {TransitionBuilder? builder}) =>
      AnimatedBuilder(
        animation: preferences,
        builder: (context, _) => MaterialApp(
          title: 'Loop Chat',
          debugShowCheckedModeBanner: false,
          theme: LoopTheme.light(preferences.accentColor),
          darkTheme: LoopTheme.dark(preferences.accentColor),
          themeMode: preferences.themeMode,
          home: home,
          builder: builder,
        ),
      );

  @override
  State<LoopChatApp> createState() => _LoopChatAppState();
}

class _LoopChatAppState extends State<LoopChatApp> {
  late Stream<PhoneSession?> _sessions = widget.auth.sessions;

  @override
  Widget build(BuildContext context) => StreamBuilder<PhoneSession?>(
    stream: _sessions,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return widget._themedApp(
          _Problem(
            title: 'Could not restore your session',
            message: serviceError(snapshot.error!, 'Try connecting again.'),
            retry: () => setState(() => _sessions = widget.auth.sessions),
          ),
        );
      }
      if (snapshot.connectionState == ConnectionState.waiting) {
        return widget._themedApp(const SplashScreen());
      }
      final session = snapshot.data;
      return session == null
          ? widget._themedApp(AuthScreen(auth: widget.auth))
          : _SignedIn(
              key: ValueKey(session.uid),
              app: widget,
              session: session,
            );
    },
  );
}

class _SignedIn extends StatefulWidget {
  const _SignedIn({super.key, required this.app, required this.session});

  final LoopChatApp app;
  final PhoneSession session;

  @override
  State<_SignedIn> createState() => _SignedInState();
}

class _SignedInState extends State<_SignedIn> with WidgetsBindingObserver {
  final _peopleVisible = ValueNotifier(false);
  Timer? _splashTimer;
  bool _splashDone = false;

  late final store = ChatStore(
    session: widget.session,
    auth: widget.app.auth,
    profiles: widget.app.profiles,
    messaging: widget.app.messaging,
    friendRequests: widget.app.friendRequests,
    preferences: widget.app.preferences,
    notifications: widget.app.notifications,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.appInForeground = true;
    // Keep the logo up while the first conversation snapshot arrives, but never
    // block the UI for more than a couple of seconds on a slow connection.
    _splashTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _splashDone = true);
    });
    final notifications = widget.app.notifications;
    if (notifications != null) {
      // Initialise after sign-in so it costs nothing during startup, and route
      // a notification tap (including a cold launch) to the right chat.
      unawaited(
        notifications.initialize((peerId) => store.openFromNotification(peerId)),
      );
    }

  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    store.appInForeground = state == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _splashTimer?.cancel();
    _peopleVisible.dispose();
    store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.app._themedApp(
    AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        if (store.ready) {
          final waitingForChats =
              !_splashDone && store.chatsLoading && store.chats.isEmpty;
          if (!waitingForChats) {
            return HomeScreen(
              store: store,
              onPeopleVisibilityChanged: (visible) =>
                  _peopleVisible.value = visible,
            );
          }
          return const SplashScreen();
        }
        if (store.needsProfileSetup) return ProfileSetupScreen(store: store);
        if (store.connectionError case final error?) {
          return _Problem(
            title: 'Could not load your account',
            message: error,
            retry: store.connect,
            signOut: store.signingOut
                ? null
                : () async {
                    try {
                      await store.signOut();
                    } catch (error) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            serviceError(
                              error,
                              'Could not sign out. Try again.',
                            ),
                          ),
                        ),
                      );
                    }
                  },
          );
        }
        return const SplashScreen();
      },
    ),
    builder: (_, navigator) => FriendRequestNotifications(
      store: store,
      peopleVisible: _peopleVisible,
      child: navigator!,
    ),
  );
}

class StartupFailure extends StatelessWidget {
  const StartupFailure({super.key, this.message});

  final String? message;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Loop Chat',
    debugShowCheckedModeBanner: false,
    theme: LoopTheme.light(),
    home: _Problem(
      title: 'Could not start Loop Chat',
      message:
          message ?? 'Supabase could not initialize. Check SUPABASE_URL / SUPABASE_ANON_KEY and restart.',
    ),
  );
}

class _Problem extends StatelessWidget {
  const _Problem({
    required this.title,
    required this.message,
    this.retry,
    this.signOut,
  });

  final String title;
  final String message;
  final VoidCallback? retry;
  final VoidCallback? signOut;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyState(
              title: title,
              message: message,
              icon: Icons.error_outline,
            ),
            if (retry != null)
              FilledButton(onPressed: retry, child: const Text('Try again')),
            if (signOut != null)
              TextButton(onPressed: signOut, child: const Text('Sign out')),
          ],
        ),
      ),
    ),
  );
}
