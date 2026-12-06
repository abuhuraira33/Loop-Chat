import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme.dart';

class LoopPreferences extends ChangeNotifier {
  LoopPreferences(this._prefs);

  final SharedPreferences _prefs;
  final _hiddenRejectedContacts = <String, bool>{};

  ThemeMode get themeMode => ThemeMode.values.firstWhere(
    (mode) => mode.index == _prefs.getInt('theme_mode'),
    orElse: () => ThemeMode.system,
  );

  AppThemeColor get accentColor => AppThemeColor.values.firstWhere(
    (accent) => accent.index == _prefs.getInt('accent_color'),
    orElse: () => AppThemeColor.teal,
  );

  Uint8List? profilePhoto(String uid) {
    final value = _prefs.getString('profile_photo:$uid');
    if (value == null) return null;
    try {
      return base64Decode(value);
    } on FormatException {
      return null;
    }
  }

  Future<void> saveProfilePhoto(String uid, Uint8List? bytes) async {
    final key = 'profile_photo:$uid';
    final saved = bytes == null
        ? await _prefs.remove(key)
        : await _prefs.setString(key, base64Encode(bytes));
    if (!saved) throw StateError('Could not save the profile photo.');
  }

  void setDarkMode(bool value) {
    unawaited(
      _prefs.setInt(
        'theme_mode',
        (value ? ThemeMode.dark : ThemeMode.light).index,
      ),
    );
    notifyListeners();
  }

  void setAccentColor(AppThemeColor color) {
    unawaited(_prefs.setInt('accent_color', color.index));
    notifyListeners();
  }

  bool isFavorite(String uid, String peer) =>
      _ids('favorites:$uid').contains(peer);

  void toggleFavorite(String uid, String peer) {
    final key = 'favorites:$uid';
    final ids = _ids(key);
    if (!ids.remove(peer)) ids.add(peer);
    unawaited(_prefs.setStringList(key, ids.toList()));
  }

  bool isRejectedContactHidden(String uid, String peer) {
    final key = 'hidden_rejected_contact:$uid:$peer';
    return _hiddenRejectedContacts.putIfAbsent(
      key,
      () => _prefs.getBool(key) ?? false,
    );
  }

  Future<void> hideRejectedContact(String uid, String peer) async {
    if (isRejectedContactHidden(uid, peer)) return;
    final key = 'hidden_rejected_contact:$uid:$peer';
    if (!await _prefs.setBool(key, true)) {
      throw StateError('Could not remove this user from the list.');
    }
    _hiddenRejectedContacts[key] = true;
  }

  bool isAfterClear(String uid, String peer, DateTime time) {
    final cleared = _prefs.getInt('cleared:$uid:$peer');
    return cleared == null || time.microsecondsSinceEpoch > cleared;
  }

  bool isVisible(String uid, String peer, String messageId, DateTime time) =>
      isAfterClear(uid, peer, time) &&
      !_ids('hidden:$uid:$peer').contains(messageId);

  void hideMessage(String uid, String peer, String messageId) {
    final key = 'hidden:$uid:$peer';
    unawaited(_prefs.setStringList(key, (_ids(key)..add(messageId)).toList()));
  }

  void clearChat(String uid, String peer, DateTime through) {
    unawaited(
      _prefs.setInt('cleared:$uid:$peer', through.microsecondsSinceEpoch),
    );
    unawaited(_prefs.remove('hidden:$uid:$peer'));
  }

  Set<String> _ids(String key) => _prefs.getStringList(key)?.toSet() ?? {};
}
