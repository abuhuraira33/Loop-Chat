import 'package:firebase_core/firebase_core.dart';

String serviceError(Object error, String fallback) {
  final code = error is FirebaseException ? error.code : '';
  return switch (code) {
    'invalid-phone-number' => 'Enter a valid mobile number.',
    'invalid-verification-code' => 'That code is incorrect. Try again.',
    'session-expired' ||
    'code-expired' ||
    'invalid-verification-id' => 'That code expired. Request a new code.',
    'quota-exceeded' => 'SMS quota was reached. Try again later.',
    'too-many-requests' => 'Too many attempts. Wait before trying again.',
    'network-request-failed' || 'unavailable' || 'deadline-exceeded' =>
      'Could not connect. Check your internet connection and try again.',
    'permission-denied' => 'You don’t have permission to perform this action.',
    'operation-not-allowed' =>
      'Phone sign-in is unavailable for this app or region.',
    'operation-not-supported-in-this-environment' =>
      'Phone sign-in is unavailable on this platform. Use Android or the web.',
    'app-not-authorized' ||
    'missing-client-identifier' ||
    'invalid-app-credential' =>
      'Phone verification is unavailable for this app installation.',
    _ => fallback,
  };
}
