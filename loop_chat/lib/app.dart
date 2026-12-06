import 'package:flutter/material.dart';

import 'chat_store.dart';
import 'preferences.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'screens/profile_setup_screen.dart';
import 'services/errors.dart';
import 'services/firestore_chat.dart';
import 'services/firestore_friend_requests.dart';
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
  });

  final PhoneAuth auth;
  final LoopPreferences preferences;
  final Profiles profiles;
  final Messaging messaging;
  final FriendRequests friendRequests;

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
        return widget._themedApp(
          const Scaffold(body: Center(child: CircularProgressIndicator())),
        );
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

class _SignedInState extends State<_SignedIn> {
  final _peopleVisible = ValueNotifier(false);

  late final store = ChatStore(
    session: widget.session,
    auth: widget.app.auth,
    profiles: widget.app.profiles,
    messaging: widget.app.messaging,
    friendRequests: widget.app.friendRequests,
    preferences: widget.app.preferences,
  );

  @override
  void dispose() {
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
          return HomeScreen(
            store: store,
            onPeopleVisibilityChanged: (visible) =>
                _peopleVisible.value = visible,
          );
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
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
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
  const StartupFailure({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Loop Chat',
    debugShowCheckedModeBanner: false,
    theme: LoopTheme.light(),
    home: const _Problem(
      title: 'Could not start Loop Chat',
      message:
          'Firebase could not initialize. Check this app’s Firebase configuration and restart.',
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
