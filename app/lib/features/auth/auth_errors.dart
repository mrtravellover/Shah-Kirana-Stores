import 'package:firebase_auth/firebase_auth.dart';

/// Plain-language messages for sign-in errors.
String authErrorMessage(Object e) {
  if (e is FirebaseAuthException) {
    switch (e.code) {
      case 'invalid-credential':
      case 'wrong-password':
      case 'user-not-found':
      case 'INVALID_LOGIN_CREDENTIALS':
        return 'Email or password is wrong.';
      case 'email-already-in-use':
        return 'An account with this email already exists. Sign in instead.';
      case 'weak-password':
        return 'Use a password of at least 8 characters.';
      case 'invalid-email':
        return 'This email address does not look right.';
      case 'user-disabled':
        return 'This account has been turned off.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a few minutes and try again.';
      case 'network-request-failed':
        return 'No internet connection. Please try again.';
      case 'requires-recent-login':
        return 'Please enter your password again to continue.';
    }
    return e.message ?? 'Sign-in failed. Please try again.';
  }
  return 'Something went wrong. Please try again.';
}
