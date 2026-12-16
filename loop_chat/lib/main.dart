import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'preferences.dart';
import 'services/notifications.dart';
import 'services/supabase_auth.dart';
import 'services/supabase_chat.dart';
import 'services/supabase_friend_requests.dart';
import 'supabase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final sharedPreferences = SharedPreferences.getInstance();
    if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) {
      throw StateError('SUPABASE_URL and SUPABASE_ANON_KEY are required.');
    }
    await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey); // ignore: deprecated_member_use
    final preferences = LoopPreferences(await sharedPreferences);
    final client = Supabase.instance.client;
    runApp(
      LoopChatApp(
        auth: SupabasePhoneAuth(client),
        preferences: preferences,
        profiles: SupabaseProfiles(client),
        messaging: SupabaseMessaging(client),
        friendRequests: SupabaseFriendRequests(client),
        notifications: LoopNotifications(),
      ),
    );
  } catch (e, st) {
    debugPrint('LoopChat startup failed: $e\n$st');
    runApp(StartupFailure(message: '$e'));
  }
}
