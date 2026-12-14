import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'firebase_options.dart';
import 'preferences.dart';
import 'services/firestore_chat.dart';
import 'services/firestore_friend_requests.dart';
import 'services/notifications.dart';
import 'services/phone_auth.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    // Start both initialisations together instead of one after the other.
    final firebase = Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final sharedPreferences = SharedPreferences.getInstance();
    await firebase;
    final preferences = LoopPreferences(await sharedPreferences);
    final db = FirebaseFirestore.instance;
    runApp(
      LoopChatApp(
        auth: FirebasePhoneAuth(FirebaseAuth.instance),
        preferences: preferences,
        profiles: FirestoreProfiles(db),
        messaging: FirestoreMessaging(db),
        friendRequests: FirestoreFriendRequests(db),
        notifications: LoopNotifications(),
      ),
    );
  } catch (_) {
    runApp(const StartupFailure());
  }
}
