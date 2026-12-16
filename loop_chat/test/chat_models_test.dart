import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:loop_chat/chat_models.dart';
import 'package:loop_chat/preferences.dart';
import 'package:loop_chat/services/phone_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'removed rejected contacts are stored per account and contact',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final preferences = LoopPreferences(prefs);
      addTearDown(preferences.dispose);
      expect(preferences.isRejectedContactHidden('alice', 'bob'), isFalse);
      await preferences.hideRejectedContact('alice', 'bob');

      final restored = LoopPreferences(prefs);
      addTearDown(restored.dispose);
      expect(restored.isRejectedContactHidden('alice', 'bob'), isTrue);
      expect(restored.isRejectedContactHidden('bob', 'alice'), isFalse);
      expect(restored.isRejectedContactHidden('alice', 'eve'), isFalse);
    },
  );

  test('normalizes national or international Pakistani mobile formats', () {
    for (final number in [
      '03001234567',
      '3001234567',
      '+923001234567',
      '0300 123-4567',
    ]) {
      expect(normalizePhone(number), '+923001234567');
    }
    // Pakistan numbers with an extra trunk 0 after +92 are accepted and normalized.
    expect(normalizePhone('+9203001234567'), '+923001234567');
    for (final number in [
      '2201234567',
      '12345',
      '+00',
      '03001abc4567',
    ]) {
      expect(normalizePhone(number), isNull);
    }
    expect(
      normalizePhone('415 555 1234', country: countries[1]),
      '+14155551234',
    );
    expect(normalizePhone('+447911123456'), '+447911123456');
  });

  test('direct messages use the same conversation ID on both devices', () {
    expect(directChatId('z', 'A'), 'A~z');
    expect(directChatId('A', 'z'), 'A~z');
    expect(() => directChatId('z', 'z'), throwsArgumentError);
  });

  test('friend retry unlocks at seven elapsed days in UTC', () {
    final rejectedAt = DateTime.utc(2026, 3, 7, 12);
    final request = FriendRequest(
      senderId: 'sender',
      receiverId: 'receiver',
      senderName: 'Sender',
      receiverName: 'Receiver',
      status: FriendRequestStatus.rejected,
      createdAt: rejectedAt.subtract(const Duration(hours: 1)),
      respondedAt: rejectedAt.toLocal(),
    );
    final deadline = DateTime.utc(2026, 3, 14, 12);
    expect(request.retryAt, deadline);
    expect(
      request.canRetryAt(deadline.subtract(const Duration(microseconds: 1))),
      isFalse,
    );
    expect(request.canRetryAt(deadline), isTrue);
  });

  test(
    'profile photo persists only for the account that selected it',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = LoopPreferences(
        await SharedPreferences.getInstance(),
      );
      addTearDown(preferences.dispose);
      await preferences.saveProfilePhoto(
        'owner',
        Uint8List.fromList([1, 2, 3]),
      );

      final restored = LoopPreferences(await SharedPreferences.getInstance());
      addTearDown(restored.dispose);
      expect(restored.profilePhoto('owner'), orderedEquals([1, 2, 3]));
      expect(restored.profilePhoto('other'), isNull);
      await restored.saveProfilePhoto('owner', null);
      expect(restored.profilePhoto('owner'), isNull);
    },
  );

  test(
    'favorites and clear/delete preferences are local and account scoped',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = LoopPreferences(
        await SharedPreferences.getInstance(),
      );
      addTearDown(preferences.dispose);
      final time = DateTime.utc(2026);
      preferences.toggleFavorite('a', 'b');
      preferences.hideMessage('a', 'b', 'first');
      expect(preferences.isFavorite('a', 'b'), isTrue);
      expect(preferences.isFavorite('other', 'b'), isFalse);
      expect(preferences.isVisible('a', 'b', 'first', time), isFalse);
      expect(preferences.isVisible('other', 'b', 'first', time), isTrue);
      preferences.clearChat('a', 'b', time);
      expect(preferences.isVisible('a', 'b', 'second', time), isFalse);
      expect(
        preferences.isVisible(
          'a',
          'b',
          'third',
          time.add(const Duration(seconds: 1)),
        ),
        isTrue,
      );
    },
  );
}
