import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

typedef VerifyCode = Future<void> Function(String code);

class PhoneSession {
  const PhoneSession(this.uid, this.phoneNumber);

  final String uid;
  final String phoneNumber;
}

abstract interface class PhoneAuth {
  Stream<PhoneSession?> get sessions;

  Future<void> requestCode(
    String number, {
    int? resendToken,
    required void Function(VerifyCode verify, int? nextResendToken) codeSent,
    required void Function(Future<void> Function() verify) autoVerified,
    required void Function(FirebaseAuthException error) failed,
  });

  Future<void> signOut();
}

class FirebasePhoneAuth implements PhoneAuth {
  FirebasePhoneAuth(this._auth);

  final FirebaseAuth _auth;

  @override
  Stream<PhoneSession?> get sessions => _auth.authStateChanges().map((user) {
    final number = user?.phoneNumber;
    return user == null || number == null
        ? null
        : PhoneSession(user.uid, number);
  });

  @override
  Future<void> requestCode(
    String number, {
    int? resendToken,
    required void Function(VerifyCode verify, int? nextResendToken) codeSent,
    required void Function(Future<void> Function() verify) autoVerified,
    required void Function(FirebaseAuthException error) failed,
  }) async {
    if (kIsWeb) {
      final challenge = await _auth.signInWithPhoneNumber(number);
      codeSent((code) async {
        await challenge.confirm(code);
      }, null);
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.macOS) {
      throw FirebaseAuthException(
        code: 'operation-not-supported-in-this-environment',
      );
    }
    await _auth.verifyPhoneNumber(
      phoneNumber: number,
      forceResendingToken: resendToken,
      verificationCompleted: (credential) => autoVerified(() async {
        await _auth.signInWithCredential(credential);
      }),
      verificationFailed: failed,
      codeSent: (verificationId, token) => codeSent((code) async {
        await _auth.signInWithCredential(
          PhoneAuthProvider.credential(
            verificationId: verificationId,
            smsCode: code,
          ),
        );
      }, token),
      codeAutoRetrievalTimeout: (_) {},
    );
  }

  @override
  Future<void> signOut() => _auth.signOut();
}

class Country {
  const Country(
    this.name,
    this.code,
    this.flag,
    this.digits, {
    this.trunk = false,
  });

  final String name;
  final String code;
  final String flag;
  final int digits;
  final bool trunk;
}

const countries = [
  Country('Pakistan', '+92', '🇵🇰', 10, trunk: true),
  Country('United States', '+1', '🇺🇸', 10),
  Country('United Kingdom', '+44', '🇬🇧', 10, trunk: true),
  Country('India', '+91', '🇮🇳', 10, trunk: true),
  Country('United Arab Emirates', '+971', '🇦🇪', 9, trunk: true),
  Country('Saudi Arabia', '+966', '🇸🇦', 9, trunk: true),
  Country('Canada', '+1', '🇨🇦', 10),
  Country('Australia', '+61', '🇦🇺', 9, trunk: true),
];

String? normalizePhone(String value, {Country? country}) {
  final compact = value.replaceAll(RegExp(r'[\s().-]'), '');
  if (compact.startsWith('+')) {
    if (!RegExp(r'^\+[1-9][0-9]{6,14}$').hasMatch(compact)) return null;
    if (compact.startsWith('+92') &&
        !RegExp(r'^\+923[0-9]{9}$').hasMatch(compact)) {
      return null;
    }
    return compact;
  }
  country ??= countries.first;
  var national = compact;
  if (country.trunk &&
      national.length == country.digits + 1 &&
      national.startsWith('0')) {
    national = national.substring(1);
  }
  if (national.length != country.digits ||
      !RegExp(r'^[1-9][0-9]+$').hasMatch(national)) {
    return null;
  }
  if (country.code == '+92' && !national.startsWith('3')) return null;
  return '${country.code}$national';
}
