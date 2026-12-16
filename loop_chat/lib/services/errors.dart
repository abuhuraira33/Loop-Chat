import 'package:supabase_flutter/supabase_flutter.dart';

String serviceError(Object error, String fallback) {
  if (error is AuthException) {
    final msg = error.message.toLowerCase();
    if (msg.contains('invalid') && msg.contains('phone')) return 'Enter a valid mobile number.';
    if (msg.contains('otp') || msg.contains('token') || msg.contains('code')) {
      return 'That code is incorrect or expired. Request a new code.';
    }
    if (msg.contains('rate') || msg.contains('too many')) {
      return 'Too many attempts. Wait before trying again.';
    }
    return error.message.isEmpty ? fallback : error.message;
  }
  if (error is PostgrestException) {
    if (error.code == '42501') return 'You don’t have permission to perform this action.';
    if (error.code == '23505') return 'That already exists.';
    return error.message.isEmpty ? fallback : error.message;
  }
  if (error is StorageException) {
    final msg = error.message.toLowerCase();
    if (msg.contains('permission') || msg.contains('unauthorized')) {
      return 'Storage denied the upload. Check your Supabase storage policies.';
    }
    if (msg.contains('size') || msg.contains('large')) {
      return 'That file is too large to upload.';
    }
    return error.message.isEmpty ? fallback : error.message;
  }
  final text = error.toString().toLowerCase();
  if (text.contains('socket') || text.contains('network') || text.contains('failed host lookup')) {
    return 'Could not connect. Check your internet connection and try again.';
  }
  return fallback;
}

String voiceMessageError(Object error) {
  if (error is StorageException) {
    return serviceError(error, 'Could not upload the voice message.');
  }
  if (error is PostgrestException) {
    return serviceError(error, 'Could not send your voice message.');
  }
  return serviceError(error, 'Could not send your voice message. Try again.');
}
