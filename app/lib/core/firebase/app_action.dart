import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

/// A user-facing error from a save. [message] is safe to show as-is.
class AppActionError implements Exception {
  const AppActionError(this.message, {this.code});
  final String message;
  final String? code;

  @override
  String toString() => message;
}

const _offline = 'Could not reach the server. Check your internet connection and try again.';

/// Runs a write that must be confirmed by the server (Security Rules are the backend on the
/// free plan). Turns Firestore errors into plain language. [denied] is the message shown when
/// the rules refuse the write.
Future<T> runAction<T>(
  Future<T> Function() action, {
  String denied = 'You are not allowed to do this, or the details are not valid.',
  Duration timeout = const Duration(seconds: 20),
}) async {
  try {
    return await action().timeout(timeout);
  } on TimeoutException {
    throw const AppActionError(_offline, code: 'timeout');
  } on FirebaseException catch (e) {
    switch (e.code) {
      case 'permission-denied':
        throw AppActionError(denied, code: e.code);
      case 'unavailable':
      case 'deadline-exceeded':
        throw AppActionError(_offline, code: e.code);
      case 'unauthenticated':
        throw AppActionError('Please sign in again.', code: e.code);
      default:
        throw AppActionError('Something went wrong. Please try again.', code: e.code);
    }
  }
}
