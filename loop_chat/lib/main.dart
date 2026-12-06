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
import 'services/phone_auth.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final preferences = LoopPreferences(await SharedPreferences.getInstance());
    final db = FirebaseFirestore.instance;
    runApp(
      LoopChatApp(
        auth: FirebasePhoneAuth(FirebaseAuth.instance),
        preferences: preferences,
        profiles: FirestoreProfiles(db),
        messaging: FirestoreMessaging(db),
        friendRequests: FirestoreFriendRequests(db),
      ),
    );
  } catch (_) {
    runApp(const StartupFailure());
  }
}
