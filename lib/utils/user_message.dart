import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';

import '../models/api_error.dart';
import '../models/user_error.dart';
import '../services/crash_reporting.dart';

/// What to tell a person about [error]: [what] ("Could not save the song.")
/// and one plain sentence about why. No exception text ever gets through; the
/// original goes to the log and crash reporting.
String userMessage(Object error, {String? what, StackTrace? stackTrace}) {
  // A build method may ask about the same error on every frame.
  if (!identical(error, _lastRecorded)) {
    _lastRecorded = error;
    CrashReporting.record(error, stackTrace);
  }
  final written = _written(error);
  if (written != null) return _join(what, written);
  return _join(what, switch (_kind(error)) {
    ErrorType.network =>
      _isTimeout(error)
          ? 'It took too long. Please try again.'
          : 'Check your internet connection and try again.',
    ErrorType.permission => 'You do not have permission to do this.',
    ErrorType.notFound => 'It could not be found. It may have been deleted.',
    ErrorType.auth => 'Please sign in again.',
    _ =>
      what == null
          ? 'Something went wrong. Please try again.'
          : 'Please try again.',
  });
}

Object? _lastRecorded;

String _join(String? what, String reason) =>
    what == null ? reason : '$what $reason';

/// Texts that were written for people and stay as they are.
String? _written(Object error) => switch (error) {
  UserException(:final message) => message,
  UserStateError(:final message) => message,
  ApiError(type: != ErrorType.unknown, :final message) => message,
  // Our callables refuse with a sentence meant for the person.
  FirebaseFunctionsException(
    code: 'failed-precondition' || 'already-exists' || 'resource-exhausted',
    :final message?,
  )
      when message.contains(' ') =>
    message,
  _ => null,
};

bool _isTimeout(Object error) =>
    error is TimeoutException ||
    (error is FirebaseException && error.code == 'deadline-exceeded') ||
    error.toString().toLowerCase().contains('timeout');

ErrorType _kind(Object error) {
  if (error is TimeoutException) return ErrorType.network;
  if (error is FirebaseException) {
    switch (error.code) {
      case 'unavailable' || 'network-request-failed' || 'deadline-exceeded':
        return ErrorType.network;
      case 'permission-denied' || 'unauthorized':
        return ErrorType.permission;
      case 'not-found' || 'object-not-found':
        return ErrorType.notFound;
      case 'unauthenticated' || 'requires-recent-login' || 'user-token-expired':
        return ErrorType.auth;
    }
  }
  final text = error.toString().toLowerCase();
  bool has(List<String> words) => words.any(text.contains);
  if (has([
    'socketexception',
    'failed host lookup',
    'clientexception',
    'network',
    'offline',
    'unavailable]',
    'timeout',
  ])) {
    return ErrorType.network;
  }
  if (has(['permission-denied', 'permission_denied', 'permission denied'])) {
    return ErrorType.permission;
  }
  if (has(['not-found', 'not found', 'no document'])) return ErrorType.notFound;
  if (has(['unauthenticated'])) return ErrorType.auth;
  return ErrorType.unknown;
}
